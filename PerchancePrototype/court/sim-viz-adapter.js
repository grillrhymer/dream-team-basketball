/* SimVizAdapter (Phase 7) — integration bridge between the authoritative
   basketball simulation (src/playbyplay.js live mode) and the 2D court
   visualizer (CourtVisualizer + existing event queue).

   GOLDEN RULE: the sim never understands the visualizer, and the visualizer
   never understands the sim. This adapter translates authoritative results
   into the visual events Phases 2–5 already support:
     MOVE / PASS / SHOOT / REBOUND / POSSESSION_CHANGE /
     TURNOVER / STEAL / BLOCK / FOUL / FREE_THROW
   Nothing else is introduced. Unsupported sim events degrade to feed-only
   behavior — they never crash or stall the game.

   SIM OUTPUT AUDIT (what the engine actually exposes per liveNext chunk —
   one chunk == one resolved possession, already ordered by S.poss/S.otPoss):
     offense team      — d[0] tabbr of the shot/turnover event
     shooter/handler   — pid in the miss delta, or the fgm delta on a make
     passer → receiver — assist delta (assMate ast:1) beside the fgm delta
     shot result/value — "miss" kind vs fgm delta (+ pts, tpm for threes)
     shot location     — type only: three (kind/delta) vs rim (dunk kind);
                         mid/post/drive makes carry no location data
     rebounder + type  — "oreb" (OFFENSIVE) / "reb" (DEFENSIVE) event pid
     possession change — next chunk's offense (strict alternation in sim)
     score before/after— event a/b is authoritative POST-score;
                         before = after − pts on the make event itself
     ordering id       — reg:{q}:{poss-1} / ot:{ot}:{otPoss-1} from S state
     lineups           — S.a.cur / S.b.cur (slotorder, rotation-aware)
   Phase 7 ADDS (same translate-never-invent rule): steal = tov-handler
   + stl-stealer pids (stealer shown, never nearest-defender); unforced
   "to" = handler pid only (no thief shown, ever); block = shooter +
   blocker pids with no rebound attached (blocker never gains possession
   from the block itself); shooting-foul "foul" + "ft"/"ftmiss" = shooter
   + fouler pids with each attempt's own authoritative a/b; and-one =
   "foul" + one FT after a make (FG score commits first, +1 only after).
   NOT exposed (adapter must NOT invent): intermediate passes beyond real
   assists, exact shot coordinates, primary handler except the shooter.
   A possession without assist data legitimately looks like: settle →
   shooter gathers → shot. Accuracy over theater.

   PACING: the sim resolves instantly; animations take seconds. The adapter
   buffers translated VisualPossession groups (bounded, drop-oldest +
   reconcile) and the watch loop gates the next liveNext until the adapter
   is idle (bounded wait, then unstick). The sim NEVER depends on animation
   success: every adapter entry is exception-safe and every wait is gen- or
   timeout-bounded. */

import { CourtVisualizer, attackRim, defenderSpot } from "./court-viz.js";
import { zonePos, SLOT_ZONES, inboundSpot as inboundSpotOf } from "./zones.js";
import { archOf, planRoles, halfCourtTargets, developTargets, h01 } from "./choreo.js";
import { planPossession, planTransition } from "./playbook.js";
import { coverageForTeam, schemeForTeam } from "./team-menus.js";
// Phase 12.2: throw-in descriptors + lane geometry come from the rules layer
// (Rule 6/8/9). The adapter interprets them; the sim never sees them.
import { describeThrowIn, lanePositions } from "../rules/spots.js";

const MAX_PENDING = 4;      // §12: conservative backlog bound (drop-oldest)
const GATE_WAIT_MS = 10000;  // §12: longest the game loop waits for the court
const DRAIN_TIMEOUT_MS = 30000;

const vlog = (...a) => console.log("[SIM→VIZ]", ...a);

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// §17: explicit sim shot-type → presentation spot ONLY. Dunk/layup (kind
// "dunk") goes to the paint; everything else keeps the formation spot — mid,
// post and drive makes carry no location data, so no choreography is faked.
function shotSpotFor(shotKind, attackLeft) {
  if (shotKind === "rim") return zonePos("PAINT", attackLeft);
  return null;
}

export class SimVizAdapter {
  constructor(el, S, opts = {}) {
    this.viz = new CourtVisualizer(el);
    this.viz.mountCourt(opts.floor || null);
    this.viz.attachBall();
    this.viz.attachPanel(); // Phase 8 P6/P7: compact selected-player panel
    // Phase 12.3: 3-ref crew (Rule 2: crew chief + referee + umpire). R1
    // tosses jumps, the nearest ref calls fouls/violations. Presentation
    // only — the sim never sees them, and they never enter viz.markers.
    this.viz.addRef("R1");
    this.viz.addRef("R2");
    this.viz.addRef("U");
    // Phase 8 P6: live-data-only player cards (name/pos/ovr/team +
    // box-score fields when present). Missing fields are omitted, never
    // fabricated; benched/off-court pids resolve to null.
    this.viz.dataProvider = (pid) => this.getCard(pid);
    this.viz.start(); // adapter owns the loop; dispose() stops it
    this.live = S || null;
    this.colorA = opts.colorA || "#2f7bff";
    this.colorB = opts.colorB || "#1e6fc8";
    // A-side = S.a.* (teamA attacks left the whole game — presentation
    // convention, documented; attack direction always derives from it).
    this.abbrA = S ? S.a.abbr : null;
    this.abbrB = S ? S.b.abbr : null;
    this.sideOfPid = new Map(); // pid → "A" | "B" (stable-ID mapping, §5)
    this.metaOfPid = new Map(); // pid → { tm, season } (jersey numbers)
    this.nums = null;
    this.pending = [];
    this.feeding = false;
    this.accepting = true;
    this.seenChunks = new WeakSet();
    this.seenIds = new Set();
    this.seq = 0;
    this.lastGroup = null;
    // Phase 12.1: per-team recent primary families for repetition control
    // (visual only — never outcomes). Capped arrays, deterministic penalties.
    this.hist = new Map();
    this.lastPlan = null;
    this.stats = { fed: 0, dropped: 0, maxPending: 0, unsupported: 0, groups: 0 };
    this.syncLineup(S);
    this.viz.setDisplayScore(0, 0);
    // Opening context: possession starts UNKNOWN (team null, no flip
    // counted) until the first authoritative group commits it via its
    // tip opener's metadata-only SET. A parity guess here would book a
    // phantom flip whenever a mid-game build's first chunk belongs to the
    // other side (tests); game-start builds resolve to A on their first
    // group identically (initial state is already team:null / flips:0).
    // Phase 12: continuous-court state. expectDeadBall tracks whether the
    // ball ended the previous group parked dead (made basket / made final
    // FT) vs live (held/loose) — the next opener inbounds or transitions.
    // Set ONLY from authoritative results, never from ball reads (async
    // timing would make translate non-deterministic).
    this.expectDeadBall = false;
    this.placed = false; // opening formation placed on first consume
    this.freshPlace = false;
    try {
      if (typeof window !== "undefined") window.__courtDebug = () => this.viz.debugInfo();
    } catch {}
    vlog(`init ${this.abbrA} vs ${this.abbrB} — possession A attacks left`);
  }

  sideOf(abbr) {
    if (abbr === this.abbrA) return "A";
    if (abbr === this.abbrB) return "B";
    return null;
  }
  attackLeftFor(side) {
    return side !== "B"; // A attacks left, B attacks right — one convention
  }

  // Phase 8 P6: truthful player card for the selection panel. Roster
  // identity (name/slot/ovr/team) comes from the live sim state; counting
  // stats come from the live box. Anything absent stays absent.
  getCard(pid) {
    const side = this.sideOfPid.get(pid);
    if (!side || !this.live) return null;
    const t = side === "A" ? this.live.a : this.live.b;
    const p = (t.ps || []).find((x) => x.id === pid);
    if (!p) return null;
    const card = {
      name: p.name, pos: p.slot || null,
      ovr: p.ovr === undefined || p.ovr === null ? null : p.ovr,
      team: t.abbr,
    };
    const bx = this.live.box && this.live.box[t.abbr] && this.live.box[t.abbr][pid];
    if (bx) {
      card.pts = bx.pts;
      card.reb = (bx.oreb | 0) + (bx.dreb | 0);
      card.ast = bx.ast;
      card.fg = `${bx.fgm}/${bx.fga}`;
      card.tp = `${bx.tpm}/${bx.tpa}`;
      card.pf = bx.pf;
    }
    return card;
  }

  // Keep markers in sync with live units (rotation/OT aware). New faces get
  // markers (stable sim IDs, never surnames/numbers); benched players hide.
  // Idempotent — safe to call on every chunk.
  syncLineup(S) {
    if (!S) return;
    this.live = S;
    for (const [side, t, color] of [["A", S.a, this.colorA], ["B", S.b, this.colorB]]) {
      for (const p of t.ps) {
        this.sideOfPid.set(p.id, side);
        this.metaOfPid.set(p.id, { tm: p.tm, season: p.season });
      }
      for (const p of t.cur) {
        let m = this.viz.markerById(p.id);
        if (!m) {
          m = this.viz.addMarker({ id: p.id, name: p.name, slot: p.slot, team: side }, color);
          this.applyNumber(m);
        }
        m.el.hidden = false;
      }
    }
    const active = new Set([...S.a.cur, ...S.b.cur].map((p) => p.id));
    for (const m of this.viz.markers) {
      if (!active.has(m.id)) m.el.hidden = true;
    }
    // A benched ball-holder would leave an invisible ball — re-home it to
    // the possessing side's on-court PG (quarter breaks cover the cut).
    const b = this.viz.ball;
    if (b && b.owner && b.owner.el.hidden) {
      const team = this.viz.possession.team || "A";
      const pg = this.viz.markers.find((m) => !m.el.hidden && m._team === team && m._slot === "PG")
        || this.viz.markers.find((m) => !m.el.hidden && m._team === team);
      if (pg) {
        b.setOwner(pg);
        b.snapTo({ x: pg.rendered.x + b.offset.x, y: pg.rendered.y + b.offset.y });
        this.viz.countSnap(`ball re-homed to ${pg.id}`);
        vlog("ball re-homed to active unit", pg.id);
      }
    }
  }

  // Phase 12: opening formation — placed (not moved) before tip-off, then
  // the very first group transitions out of it. Pre-game placement is the
  // only uncounted snap; _live flips after so everything later is counted.
  // The formation mirrors the first CONSUMED chunk's offense (read from
  // its own deltas — S.poss has already advanced past it), falling back
  // to next-possession parity only for offense-less openers (info/banner).
  offenseOfChunk(chunk) {
    if (!chunk) return null;
    for (const e of chunk) {
      const t = e && e.d && e.d[0] && e.d[0][0];
      const s = t ? this.sideOf(t) : null;
      if (s) return s;
    }
    return null;
  }
  placeOpening(S, chunk) {
    if (this.placed) return;
    if (!this.viz.markers.length) return;
    // Phase 12.3: park the crew pre-tip (uncounted — _live flips below).
    const _r1 = this.viz.refById("R1"), _r2 = this.viz.refById("R2"), _ru = this.viz.refById("U");
    if (_r1) this.viz.place(_r1, { x: 0.5, y: 0.62 });
    if (_r2) this.viz.place(_r2, { x: 0.5, y: 0.88 });
    if (_ru) this.viz.place(_ru, { x: 0.5, y: 0.12 });
    const arch = this.archMap(S);
    // Formation mirrors the actual next offense (game start: A; a mid-game
    // build opens on whoever owns S.poss) — never a hardcoded side.
    const offSide = this.offenseOfChunk(chunk)
      || (S && (S.poss | 0) % 2 === 1 ? "B" : "A");
    const defSide = offSide === "A" ? "B" : "A";
    const offAbbr = offSide === "A" ? this.abbrA : this.abbrB;
    const defAbbr = defSide === "A" ? this.abbrA : this.abbrB;
    const hc = halfCourtTargets(this.curPlayers(S, offSide), this.curPlayers(S, defSide),
      (S.coach && S.coach[offAbbr]) || null, this.coachWithScheme(S, defAbbr), arch, this.attackLeftFor(offSide));
    for (const [side, targets] of [[offSide, hc.off], [defSide, hc.def]]) {
      for (const id of Object.keys(targets)) {
        const m = this.viz.markerById(id);
        if (m && !m.el.hidden) {
          this.viz.place(m, targets[id].to);
          m._vis = { phase: "HALFCOURT", role: targets[id].role };
        }
      }
    }
    const pg = this.viz.markers.find((m) => m._team === offSide && m._slot === "PG" && !m.el.hidden)
      || this.viz.markers.find((m) => m._team === offSide && !m.el.hidden);
    if (pg && this.viz.ball) {
      this.viz.ball.setOwner(pg);
      this.viz.ball.snapTo({ x: pg.rendered.x + this.viz.ball.offset.x, y: pg.rendered.y + this.viz.ball.offset.y });
    }
    this.placed = true;
    this.freshPlace = true; // first group skips its opener (already set)
    this.viz._live = true;
  }

  // Active (visible) prep'd players for a side, in cur order.
  // Phase 13C: coach state travels with the scheme tag so the viz shell
  // (zone areas / switch-tight) follows the same identity the sim uses.
  coachWithScheme(S, abbr) {
    const c = (S.coach && S.coach[abbr]) || {};
    try { return { ...c, scheme: schemeForTeam(abbr) }; }
    catch { return { ...c, scheme: "man" }; }
  }
  curPlayers(S, side) {
    const t = side === "A" ? S.a : S.b;
    return (t.cur || []).filter((p) => {
      const m = this.viz.markerById(p.id);
      return m && !m.el.hidden;
    });
  }

  archMap(S) {
    const map = {};
    for (const t of [S.a, S.b]) for (const p of (t.cur || [])) map[p.id] = archOf(p);
    return map;
  }

  // Half-court targets for an offense/defense pair (live coach states in).
  halfCourt(S, offAbbr, attackLeft) {
    const offense = this.sideOf(offAbbr);
    const defSide = offense === "A" ? "B" : "A";
    const defAbbr = defSide === "A" ? this.abbrA : this.abbrB;
    const arch = this.archMap(S);
    return {
      arch,
      targets: halfCourtTargets(this.curPlayers(S, offense), this.curPlayers(S, defSide),
        (S.coach && S.coach[offAbbr]) || null, this.coachWithScheme(S, defAbbr), arch, attackLeft),
    };
  }

  // Advance PARALLEL beat: all 10 run to half-court spots (ball trails the
  // advancer via HELD). Staggered delays read as running, not block-sliding.
  // Phase 12.1: transition shape variety (PUSH/WING/RIM_RUN/TRAIL/EARLY_*).
  // Shapes vary stagger rhythm + roles and may append one early-action beat
  // (drag screen / early seal) when speed allows — never outcomes.
  advanceBeat(S, nextAbbr, attackLeft, advancerId, hc) {
    const subs = [];
    let shape = "PUSH";
    try {
      const arch = this.archMap(S);
      const offSide = this.sideOf(nextAbbr);
      const comp = { creator: 0, rim: 0, stretch: 0 };
      for (const p of this.curPlayers(S, offSide)) {
        const a = arch[p.id];
        if (!a) continue;
        if (a.primary === "CREATOR") comp.creator++;
        if (a.big && a.primary === "RIM") comp.rim++;
        if (a.primary === "STRETCH") comp.stretch++;
      }
      shape = planTransition({ seq: this.seq, speed: this.viz.speed || 1, comp }).shape || "PUSH";
    } catch { shape = "PUSH"; }
    this.lastTransitionShape = shape;
    const delayFor = (i, id) => {
      if (shape === "RIM_RUN") return (i % 5) * 55; // pack sprints together
      if (shape === "TRAIL") return (i % 5) * 90; // trailer lags late
      if (shape === "WING") return ((i + 2) % 5) * 70; // different wave
      return (i % 5) * 70;
    };
    let i = 0;
    const push = (id, to, role, phase) => {
      const m = this.viz.markerById(id);
      if (!m || m.el.hidden) return;
      m._vis = { phase, role };
      subs.push({ type: "MOVE", marker: m, to, delayMs: delayFor(i++, id) });
    };
    for (const id of Object.keys(hc.off)) {
      push(id, hc.off[id].to, id === advancerId ? "BALL_HANDLER" : hc.off[id].role, "TRANSITION");
    }
    for (const id of Object.keys(hc.def)) push(id, hc.def[id].to, "RETREAT", "TRANSITION");
    if (!subs.length) return [];
    const items = [{ type: "PARALLEL", events: subs }];
    // Early offense: one quick drag screen / seal after the run (1x only).
    try {
      const spd = this.viz.speed || 1;
      if (spd < 3.5 && (shape === "EARLY_PNR" || shape === "EARLY_SEAL")) {
        const offense = this.sideOf(nextAbbr);
        const five = this.curPlayers(S, offense);
        const arch = this.archMap(S);
        const bigs = five.filter((p) => (arch[p.id] || {}).big);
        const guards = five.filter((p) => !((arch[p.id] || {}).big));
        const sc = bigs[0] || five[0], h = guards[0] || five[0];
        if (sc && h && five.length >= 2) {
          const scM = this.markerOfPid(sc.id), hM = this.markerOfPid(h.id);
          if (scM && hM) {
            if (shape === "EARLY_PNR") items.push({ type: "PARALLEL", events: [
              { type: "MOVE", marker: scM, to: zonePos("RIGHT_SLOT", attackLeft), delayMs: 0 },
              { type: "MOVE", marker: hM, to: zonePos("LEFT_SLOT", attackLeft), delayMs: 60 },
            ]});
            else items.push({ type: "PARALLEL", events: [
              { type: "MOVE", marker: scM, to: zonePos("RIGHT_LOW_POST", attackLeft), delayMs: 0 },
            ]});
          }
        }
      }
    } catch { /* transition extra is decorative — never required */ }
    return items;
  }

  // Phase 12 possession opener: how a new possession VISUALLY begins.
  // Dead-ball (previous group ended parked) → full inbound sequence;
  // live ball → gather + optional advance run; fresh tip → metadata-only
  // SET to the group's real offense (no moves: formation already placed).
  // The SET matters for mid-game builds (tests), where the constructor's
  // next-possession default may differ from this group's offense — it
  // counts exactly one flip on a real change, none when re-asserting.
  // Quick mode (defensive/charity chunks) gathers without the advance run
  // — the action follows at once and the full run comes after. (The GATHER
  // itself smart-skips when a teammate already holds it — 13D-b.)
  // Consumes expectDeadBall.
  openPossession(S, offAbbr, attackLeft, quick) {
    const offense = this.sideOf(offAbbr);
    if (this.freshPlace) {
      this.freshPlace = false;
      return { items: [{ type: "SET_POSSESSION", team: offense, attackLeft }], tag: "tip" };
    }
    if (this.expectDeadBall) {
      this.expectDeadBall = false;
      const inb = this.inboundItems(S, offAbbr, attackLeft);
      if (inb) return { items: inb, tag: `inbound(${offense})` };
      return { items: [{ type: "POSSESSION_CHANGE", team: offense, attackLeft }], tag: `settle-fallback(${offense})` };
    }
    const gt = this.gatherTransition(S, offAbbr, attackLeft);
    if (!gt.items.length || gt.items[0].type !== "SET_POSSESSION") {
      return { items: gt.items, tag: `settle-fallback(${offense})` };
    }
    if (quick) return { items: gt.items.slice(0, 2), tag: `trans(${offense})` }; // SET + GATHER only
    return { items: gt.items, tag: `trans(${offense})` };
  }

  markerOfPid(pid) { return pid ? this.viz.markerById(pid) : null; }

  // Live-ball opener: metadata flip + designated gather + advance.
  // Used at group starts (post-turnover/block/quarter/tip) where the ball's
  // exact holder can't be read at translate time (previous groups may still
  // be animating). GATHER resolves the ball's settled spot at EXECUTION
  // time — deterministic — then secures + advances. Falls back to the
  // legacy settle when the roster can't field the program.
  gatherTransition(S, nextAbbr, attackLeft) {
    const hc = this.halfCourt(S, nextAbbr, attackLeft);
    const offense = this.sideOf(nextAbbr);
    const five = this.curPlayers(S, offense);
    if (five.length < 2) return { items: [{ type: "POSSESSION_CHANGE", team: offense, attackLeft }], hc };
    const feat = (S.coach && S.coach[nextAbbr] && S.coach[nextAbbr].featId) || null;
    const roles = planRoles(five, feat);
    const gatherM = this.markerOfPid(roles.outletId);
    if (!gatherM) return { items: [{ type: "POSSESSION_CHANGE", team: offense, attackLeft }], hc };
    gatherM._vis = { phase: "TRANSITION", role: "BALL_HANDLER" };
    const items = [
      { type: "SET_POSSESSION", team: offense, attackLeft },
      { type: "GATHER", marker: gatherM },
      ...this.advanceBeat(S, nextAbbr, attackLeft, gatherM.id, hc.targets),
    ];
    return { items, hc };
  }

  // Mid-group transition: the ball is JUST secured (REBOUND/STEAL item ran
  // sequentially before), so the holder is statically known — and he just
  // runs it himself. No outlet pitch-back: on a live (non-inbound) change
  // the holder pushes the ball straight up while everyone runs to the new
  // spots — never up-then-back-then-over. Deterministic, no RNG.
  heldTransition(S, nextAbbr, attackLeft, holderId) {
    const hc = this.halfCourt(S, nextAbbr, attackLeft);
    const offense = this.sideOf(nextAbbr);
    const five = this.curPlayers(S, offense);
    const holderM = this.markerOfPid(holderId);
    if (!holderM || five.length < 2) {
      return { items: [{ type: "POSSESSION_CHANGE", team: offense, attackLeft }], hc };
    }
    const items = [{ type: "SET_POSSESSION", team: offense, attackLeft }];
    holderM._vis = { phase: "TRANSITION", role: "BALL_HANDLER" };
    items.push(...this.advanceBeat(S, nextAbbr, attackLeft, holderId, hc.targets));
    return { items, hc };
  }

  // Dead-ball opener (12D): retreat + inbound + receive + advance.
  // Phase 12.2: the spot is rules-driven (Rule 6/8) via describeThrowIn:
  // made baskets / period starts inbound from the endline with baseline
  // privileges (Rule 6 I(c), Rule 8 III(c)); any other dead ball inbounds
  // from the sideline. The descriptor is kept DEV-visible (lastThrowIn).
  // Phase 12.3: violations inbound at the rules spot (Rule 6/10) — 8-sec /
  // backcourt at midcourt, all others at the FT-extended sideline.
  // Returns null when the roster can't field it (caller falls back).
  inboundItems(S, nextAbbr, attackLeft) {
    const hc = this.halfCourt(S, nextAbbr, attackLeft);
    const offense = this.sideOf(nextAbbr);
    const defSide = offense === "A" ? "B" : "A";
    const offFive = this.curPlayers(S, offense);
    const defFive = this.curPlayers(S, defSide);
    if (offFive.length < 2 || !defFive.length) return null;
    const stop = (S.rules && S.rules.stoppage) || {};
    const stopKind = stop.kind || "made-basket";
    let tReason = "made-basket";
    if (stopKind === "violation") tReason = stop.reason || "oob-sideline";
    else if (stopKind !== "made-basket") tReason = "timeout-live-ball";
    let desc = null, inbSpot = null, meet = null;
    try {
      desc = describeThrowIn({ reason: tReason, team: nextAbbr, attackLeft, frontcourt: true, context: stopKind });
      this.lastThrowIn = desc;
      if (tReason === "made-basket") {
        inbSpot = inboundSpotOf("INBOUND", attackLeft);
        meet = inboundSpotOf("INBOUND_MEET", attackLeft);
      } else {
        // Violation / timeout-live-ball: sideline at FT extended, or
        // midcourt for backcourt-area violations (Rule 10 VIII/IX).
        const mid = tReason === "eight-second" || tReason === "backcourt-violation";
        inbSpot = zonePos(mid ? "MIDCOURT_UP" : "SIDELINE_FT_EXT_UP", attackLeft);
        meet = { x: inbSpot.x + (attackLeft ? -0.12 : 0.12), y: 0.5 };
      }
    } catch { /* descriptor never blocks the program */ }
    if (!inbSpot) {
      inbSpot = inboundSpotOf("INBOUND", attackLeft);
      meet = inboundSpotOf("INBOUND_MEET", attackLeft);
    }
    const feat = (S.coach && S.coach[nextAbbr] && S.coach[nextAbbr].featId) || null;
    const roles = planRoles(offFive, feat);
    const inbM = this.markerOfPid(roles.inbId);
    const recM = this.markerOfPid(roles.outletId);
    if (!inbM || !recM) return null;
    const others = offFive.filter((p) => p.id !== roles.inbId && p.id !== roles.outletId);
    const BACK = { PG: "BACK_CENTER", SG: "BACK_RIGHT", SF: "BACK_LEFT", PF: "BACK_CENTER", C: "BACK_CENTER" };
    const parkRim = attackRim(!attackLeft); // where the make parked the ball
    const nearBall = { x: (parkRim.x + inbSpot.x) / 2, y: (parkRim.y + inbSpot.y) / 2 };
    inbM._vis = { phase: "INBOUND", role: "INBOUNDER" };
    recM._vis = { phase: "INBOUND", role: "RECEIVER" };
    const beat1 = [];
    let di = 0;
    for (const id of Object.keys(hc.targets.def)) {
      const m = this.markerOfPid(id);
      if (!m) continue;
      m._vis = { phase: "INBOUND", role: "RETREAT" };
      beat1.push({ type: "MOVE", marker: m, to: hc.targets.def[id].to, delayMs: (di++ % 5) * 70 });
    }
    beat1.push({ type: "MOVE", marker: inbM, to: nearBall, delayMs: 40 });
    beat1.push({ type: "MOVE", marker: recM, to: meet, delayMs: 120 });
    others.forEach((p, i) => {
      const m = this.markerOfPid(p.id);
      if (!m) return;
      m._vis = { phase: "INBOUND", role: p.id === roles.rimId ? "RIM_RUNNER" : p.id === roles.trailId ? "TRAILER" : "WING_RUNNER" };
      beat1.push({ type: "MOVE", marker: m, to: zonePos(BACK[p.slot] || "BACK_CENTER", attackLeft), delayMs: 60 + i * 80 });
    });
    const beat3 = [{ type: "MOVE", marker: inbM, to: inbSpot }];
    for (const p of others) {
      const m = this.markerOfPid(p.id);
      if (m && hc.targets.off[p.id]) beat3.push({ type: "MOVE", marker: m, to: hc.targets.off[p.id].to, delayMs: 60 });
    }
    recM._vis = { phase: "INBOUND", role: "RECEIVER" };
    return [
      { type: "SET_POSSESSION", team: offense, attackLeft },
      { type: "PARALLEL", events: beat1 },
      { type: "GATHER", marker: inbM },
      { type: "PARALLEL", events: beat3 },
      { type: "PASS", from: inbM, to: recM },
      ...this.advanceBeat(S, nextAbbr, attackLeft, recM.id, hc.targets),
    ];
  }

  // Half-court action tail (12F/12I, expanded 12.1): composable possession
  // choreography (ENTRY already ran) -> PRIMARY -> RESPONSE -> SECONDARY ->
  // DELIVERY, then SHOOT. The delivery pair is ALWAYS the authoritative
  // assist-or-gather — choreography never touches outcomes, only the visual
  // path the ball takes to the authoritative shooter. Falls back to the
  // legacy 4-pattern develop on any planning failure.
  actionTail(S, o) {
    try {
      const five = this.curPlayers(S, o.offense);
      const offCoach = (S.coach && S.coach[o.offAbbr] && S.coach[o.offAbbr].off) || "balanced";
      const defAbbr = o.offense === "A" ? this.abbrB : this.abbrA;
      const defCoach = (S.coach && S.coach[defAbbr] && S.coach[defAbbr].def) || "balanced";
      const adj = (S.coach && S.coach[defAbbr] && S.coach[defAbbr].adj) || null;
      const featId = (S.coach && S.coach[o.offAbbr] && S.coach[o.offAbbr].featId) || null;
      const coverage = coverageForTeam(defAbbr);
      const scheme = schemeForTeam(defAbbr);
      const isThree = o.shotKind === "three";
      const isRim = o.shotKind === "rim";
      const hist = this.hist.get(o.offAbbr) || [];
      const holderNow = this.viz.ball && this.viz.ball.owner && !this.viz.ball.owner.el.hidden
        ? this.viz.ball.owner.id : null;
      const plan = planPossession({
        five, archById: o.arch, offCoach, defCoach, featId,
        teamAbbr: o.offAbbr, defAbbr, coverage, scheme, adj,
        staff: (S.coach && S.coach[o.offAbbr] && S.coach[o.offAbbr].hc) || null,
        creation: o.creation || null,
        shooterId: o.shooterId, assistId: o.assistId,
        shot: { isThree, isRim, isTwo: !isThree && !isRim },
        seq: o.seq, hist, holderId: holderNow,
        speed: this.viz.speed || 1, attackLeft: o.attackLeft,
        compact: !!o.compact,
      });
      if (!plan || !plan.items || !plan.items.length) throw new Error("empty plan");
      const items = [];
      const defSide = o.offense === "A" ? "B" : "A";
      const defCur = this.curPlayers(S, defSide);
      const slotOf = (pid) => {
        const p = five.concat(defCur).find((x) => x.id === pid);
        return (p && p.slot) || "SF";
      };
      const rim = attackRim(o.attackLeft);
      // Compact (post-inbound) tails run mildly hot (1.5x move/pass pace) so
      // the longer inbound opener + tail still drain inside the watch gate.
      // Non-compact tails keep true 1x motion quality; 4x always wins.
      const boost = (o.compact && (this.viz.speed || 1) < 3.5) ? 1.5 : 0;
      const spd = boost ? { speed: boost } : {};
      let di = 0;
      for (const b of plan.items) {
        const subs = [];
        for (const mv of (b.moves || [])) {
          const m = this.markerOfPid(mv.id);
          if (!m) continue;
          m._vis = { phase: "HALFCOURT", role: "CUTTER", fam: (plan.plan.families || [])[0] || null };
          const to = (typeof mv.to === "string") ? zonePos(mv.to, o.attackLeft) : mv.to;
          subs.push({ type: "MOVE", marker: m, to, delayMs: mv.delay | 0, ...spd });
          // Defensive reaction: same-slot defender tracks the destination
          // with matchup geometry + coverage-specific bends (visual only —
          // drop sinks, hedge shows high, ice forces sideline, switch
          // cross-matches the PNR pair). Help bend on interior beats kept.
          const mate = defCur.find((x) => x.slot === slotOf(mv.id)) || defCur[di % Math.max(1, defCur.length)];
          di++;
          const dm = mate ? this.markerOfPid(mate.id) : null;
          if (dm && to) {
            const lateral = (di % 2 === 0 ? 1 : -1) * 0.014;
            let dto = defenderSpot(to, rim, lateral);
            const fams = plan.plan.families || [];
            const interior = fams.some((f) => /POST|PNR|DRIVE|SEAL|DUCKIN|ROLL|CUT|SLIP|HORNS|SPAIN|WEDGE/.test(f));
            if (interior && (mate.slot === "C" || mate.slot === "PF")) {
              dto = { x: dto.x + (rim.x - dto.x) * 0.25, y: dto.y + (rim.y - dto.y) * 0.25 };
            }
            // Coverage bends (presentation only, deterministic, no outcomes).
            if (coverage === "drop" && /PNR|HORNS|SPAIN|ROLL/.test(fams[0] || "") && (mate.slot === "C" || mate.slot === "PF")) {
              dto = { x: dto.x + (rim.x - dto.x) * 0.4, y: dto.y + (rim.y - dto.y) * 0.4 };
            } else if (coverage === "hedge" && /PNR|HORNS|SPAIN/.test(fams[0] || "")) {
              const k = 0.05;
              const dx = dto.x - rim.x, dy = (dto.y - rim.y) * (1280 / 691);
              const L = Math.hypot(dx, dy) || 1;
              dto = { x: dto.x + (dx / L) * k, y: dto.y + ((dy / L) * k) / (1280 / 691) };
            } else if (coverage === "ice" && /PNR|SPAIN|DRIVE|HAMMER/.test(fams[0] || "")) {
              dto = { x: dto.x, y: dto.y + (dto.y >= 0.5 ? 0.03 : -0.03) };
            } else if (coverage === "switch" && /H_PNR|SIDE_PNR|HORNS|SPAIN/.test(fams[0] || "")) {
              const tight = defenderSpot(to, rim, 0);
              dto = { x: (dto.x + tight.x) / 2, y: (dto.y + tight.y) / 2 };
            }
            // Phase 14: HC exotic bends (presentation only, deterministic).
            if (adj === "BLITZ" && /PNR|HORNS|SPAIN/.test(fams[0] || "")) {
              dto = { x: dto.x + (to.x - dto.x) * 0.5, y: dto.y + (to.y - dto.y) * 0.5 };
            } else if (adj === "DROP_DEEP" && (mate.slot === "C" || mate.slot === "PF")) {
              dto = { x: dto.x + (rim.x - dto.x) * 0.35, y: dto.y + (rim.y - dto.y) * 0.35 };
            } else if (adj === "TOP_LOCK") {
              const tight = defenderSpot(to, rim, 0);
              dto = { x: (dto.x + tight.x) / 2, y: (dto.y + tight.y) / 2 };
            } else if (adj === "SWITCH_ALL" && /H_PNR|SIDE_PNR|HORNS|SPAIN/.test(fams[0] || "")) {
              const tight = defenderSpot(to, rim, 0);
              dto = { x: (dto.x + tight.x) / 2, y: (dto.y + tight.y) / 2 };
            }
            subs.push({ type: "MOVE", marker: dm, to: dto, delayMs: (mv.delay | 0) + 40, ...spd });
          }
        }
        if (b.pass) {
          const fm = this.markerOfPid(b.pass.from), tm = this.markerOfPid(b.pass.to);
          if (fm && tm) subs.push({ type: "PASS", from: fm, to: tm, ...spd });
          else if (tm) subs.push({ type: "__DELIVER__", to: tm });
        }
        if (!subs.length) continue;
        items.push(subs.length > 1 ? { type: "PARALLEL", events: subs } : subs[0]);
      }
      // Record the primary family for repetition control (visual only).
      try {
        const fam = plan.plan && plan.plan.families && plan.plan.families[0];
        if (fam) {
          const h = this.hist.get(o.offAbbr) || [];
          h.push(fam);
          while (h.length > 8) h.shift();
          this.hist.set(o.offAbbr, h);
        }
        this.lastPlan = plan.plan;
        try {
          if (typeof window !== "undefined") {
            window.__playbookDebug = {
              plan: plan.plan,
              transition: this.lastTransitionShape || null,
              histA: this.hist.get(this.abbrA) || [],
              histB: this.hist.get(this.abbrB) || [],
            };
          }
        } catch { /* debug only */ }
      } catch { /* history never blocks */ }
      if (o.shotKind === "rim" && o.shooterM) {
        // Rim shots finish at the paint (legacy position rule kept).
        items.push({ type: "MOVE", marker: o.shooterM, to: zonePos("PAINT", o.attackLeft) });
      }
      items.push({
        type: "SHOOT", shooter: o.shooterM, attackLeft: o.attackLeft,
        result: o.result, points: o.pts, team: o.team, scoreAfter: o.scoreAfter,
      });
      // Safety bound: a possession tail stays queue-healthy (opener + tail +
      // rebound/transition still drain inside the 10s gate at 1x).
      return items.slice(0, 7);
    } catch (err) {
      console.warn("[SIM→VIZ] playbook fallback — legacy develop", err);
      return this.legacyActionTail(S, o);
    }
  }

  // Legacy 4-pattern develop (Phase 12) — fallback only.
  legacyActionTail(S, o) {
    const items = [];
    const arch = o.arch;
    const five = this.curPlayers(S, o.offense);
    const offCoach = (S.coach && S.coach[o.offAbbr] && S.coach[o.offAbbr].off) || "balanced";
    const dev = developTargets(five, arch, o.shooterId, o.assistId, offCoach, o.seq, o.attackLeft);
    const dsubs = [];
    for (const d of dev) {
      const m = this.markerOfPid(d.id);
      if (!m) continue;
      m._vis = { phase: "HALFCOURT", role: "CUTTER" };
      dsubs.push({ type: "MOVE", marker: m, to: d.to, delayMs: d.delay });
    }
    if (o.assistM) dsubs.push({ type: "PASS", from: o.assistM, to: o.shooterM });
    else dsubs.push({ type: "__DELIVER__", to: o.shooterM });
    items.push(dsubs.length > 1 ? { type: "PARALLEL", events: dsubs } : dsubs[0]);
    if (o.shotKind === "rim") {
      const spot = zonePos("PAINT", o.attackLeft);
      items.push({ type: "MOVE", marker: o.shooterM, to: spot });
    }
    items.push({
      type: "SHOOT", shooter: o.shooterM, attackLeft: o.attackLeft,
      result: o.result, points: o.pts, team: o.team, scoreAfter: o.scoreAfter,
    });
    return items;
  }

  async loadNumbers() {
    if (this.nums) return this.nums;
    try {
      const r = await fetch("src/jersey-numbers.json");
      const j = await r.json();
      this.nums = j.numbers || {};
    } catch {
      this.nums = {};
    }
    return this.nums;
  }
  applyNumber(m) {
    const meta = this.metaOfPid.get(m.id);
    if (!meta || !meta.season || !meta.tm) return;
    this.loadNumbers().then((nums) => {
      const raw = nums[`${meta.season}:${meta.tm}:${m.id}`];
      if (raw) m.setNumber(String(raw).split(",")[0].trim());
    }).catch(() => {});
  }

  // ---- consume: translate one authoritative chunk into a queued group ----
  consume(S, chunk) {
    if (!chunk || !chunk.length) return;
    if (this.seenChunks.has(chunk)) { vlog("duplicate chunk ignored"); return; }
    this.seenChunks.add(chunk);
    try {
      this.syncLineup(S);
      this.placeOpening(S, chunk);
      const first = chunk[0];
      // Phase 12.2: opening tip + OT jumps are real jump-ball procedure
      // (Rule 6 I(a)/V). kind kept for compat; the group stages the
      // center-circle sequence (jumpers, toss, tap, gather, advance).
      if (first.kind === "info") {
        if (first.jb) { this.consumeTip(S, chunk, first.jb, false); return; }
        return; // legacy banner: nothing to stage
      }
      if (first.kind === "quarter") {
        if (first.jb) {
          // OT jump: quarter UI runs its modal; the tip plays underneath.
          this.onQuarterBreak(S, first);
          this.consumeTip(S, chunk, first.jb, true);
          return;
        }
        this.onQuarterBreak(S, first); return;
      }
      if (first.kind === "final") { this.onFinal(S); return; }
      if (!this.accepting) return;
      const g = this.translate(S, chunk);
      if (!g) {
        // Truly unknown chunks (no translatable result event): feed already
        // showed them; reconcile presentation state and move on.
        this.stats.unsupported++;
        vlog(`unsupported (${chunk.map((e) => e.kind).join("+")}) — feed-only, reconciling`);
        this.reconcile(S, "unsupported");
        return;
      }
      if (this.seenIds.has(g.id)) { vlog(`duplicate ${g.id} ignored`); return; }
      this.seenIds.add(g.id);
      this.pending.push(g);
      this.stats.groups++;
      this.stats.maxPending = Math.max(this.stats.maxPending, this.pending.length);
      if (this.pending.length > MAX_PENDING) {
        const d = this.pending.shift();
        this.stats.dropped++;
        vlog(`backlog cap — dropped ${d.id} (reconcile covers score)`);
      }
      vlog(`possession ${g.id} offense:${g.offense} ${g.summary} events:${g.items.map((i) => i.type).join(",")}`);
      this.pump();
    } catch (err) {
      console.warn("[SIM→VIZ] consume failed — sim continues unaffected", err);
    }
  }

  // Phase 12.2: center-jump tip group (Rule 6 I(a) + Sec V).
  // Jumpers are the sim's own centers (eligible participants); the winner
  // is the engine's recorded tip winner (first.jb, never re-decided here).
  // Sequence: whistle/jump cue -> non-jumpers clear outside the circle ->
  // toss, tap to the winner's outlet, advance. Ball is live after the tap.
  consumeTip(S, chunk, jb, isOT) {
    try {
      const winnerAbbr = jb.winner;
      const winnerSide = this.sideOf(winnerAbbr);
      if (!winnerSide) return;
      const attackLeft = this.attackLeftFor(winnerSide);
      const id = isOT ? `tip:ot:${S.ot}` : "tip:reg:0";
      if (this.seenIds.has(id)) return;
      const hc = this.halfCourt(S, winnerAbbr, attackLeft);
      const items = [{ type: "SET_POSSESSION", team: winnerSide, attackLeft }];
      const jA = this.markerOfPid(jb.jumpers && jb.jumpers[0]);
      const jB = this.markerOfPid(jb.jumpers && jb.jumpers[1]);
      const five = this.curPlayers(S, winnerSide);
      const feat = (S.coach && S.coach[winnerAbbr] && S.coach[winnerAbbr].featId) || null;
      const roles = planRoles(five, feat);
      const outlet = this.markerOfPid(roles.outletId);
      const others = [];
      for (const side of [winnerSide, winnerSide === "A" ? "B" : "A"]) {
        for (const p of this.curPlayers(S, side)) {
          const m = this.markerOfPid(p.id);
          if (!m || m === jA || m === jB || m === outlet) continue;
          others.push(m);
        }
      }
      // Non-jumpers hold outside the restraining circle (Rule 6 VII(g)).
      if (others.length) {
        items.push({
          type: "PARALLEL",
          events: others.map((m, i) => ({
            type: "MOVE",
            marker: m,
            to: { x: 0.5 + (i % 2 === 0 ? 0.14 : -0.14), y: 0.5 + (i < 2 ? 0.2 : -0.2) * (i % 2 === 0 ? 1 : -1) },
            delayMs: (i % 5) * 60,
          })),
        });
      }
      if (jA && jB && outlet) {
        items.push({
          type: "JUMP_BALL",
          jumperA: this.sideOfPid.get(jA.id) === "A" ? jA : jB,
          jumperB: this.sideOfPid.get(jA.id) === "A" ? jB : jA,
          spotA: { x: 0.47, y: 0.5 }, spotB: { x: 0.53, y: 0.5 },
          tapTo: outlet,
        });
        items.push(...this.advanceBeat(S, winnerAbbr, attackLeft, outlet.id, hc.targets));
      } else {
        // Fallback: no centers on floor — gather + advance, never stuck.
        const gt = this.gatherTransition(S, winnerAbbr, attackLeft);
        items.push(...gt.items.slice(1));
      }
      this.seenIds.add(id);
      const g = {
        id, seq: this.seq++, offense: winnerSide, attackLeft,
        summary: `tip winner:${winnerAbbr} open:jump(${winnerSide})`,
        items, scoreAfter: { A: chunk[0].a | 0, B: chunk[0].b | 0 },
      };
      this.expectDeadBall = false; // tapped ball is live (Rule 6 III(a)(1))
      this.pending.push(g);
      this.stats.groups++;
      this.stats.maxPending = Math.max(this.stats.maxPending, this.pending.length);
      vlog(`possession ${id} offense:${winnerSide} ${g.summary} events:${items.map((i) => i.type).join(",")}`);
      this.pump();
    } catch (err) {
      console.warn("[SIM→VIZ] tip failed — sim continues unaffected", err);
    }
  }

  // ---- translate: authoritative chunk → VisualPossession group ----
  translate(S, chunk) {
    const fgm = (dd) => dd && dd[2] && dd[2].fgm === 1;
    let madeEv = null, madeDd = null;
    for (const e of chunk) {
      if (!e.d) continue;
      for (const dd of e.d) {
        if (fgm(dd)) { madeEv = e; madeDd = dd; break; }
      }
      if (madeEv) break;
    }
    const missEv = chunk.find((e) => e.kind === "miss") || null;
    const orebEv = chunk.find((e) => e.kind === "oreb") || null;
    const rebEv = chunk.find((e) => e.kind === "reb") || null;
    // Phase 7: authoritative defensive + charity events → visual groups.
    // Every pid below comes from the sim's own deltas (audit in header).
    const stealEv = chunk.find((e) => e.kind === "steal") || null;
    const toEv = chunk.find((e) => e.kind === "to") || null;
    const blockEv = chunk.find((e) => e.kind === "block") || null;
    const foulEv = chunk.find((e) => e.kind === "foul") || null;
    const ftEvs = chunk.filter((e) => e.kind === "ft" || e.kind === "ftmiss");
    // And-ones carry the make AND the foul AND the single FT in one
    // chunk: the FG visualizes first (its own scoreAfter), then FOUL,
    // then the FT — the extra point is never pre-shown.
    if (madeEv && ftEvs.length) return this.groupAndOne(S, chunk, madeEv, madeDd, foulEv, ftEvs);
    if (stealEv) return this.groupSteal(S, chunk, stealEv);
    if (blockEv && !madeEv && !missEv) return this.groupBlock(S, chunk, blockEv);
    if (toEv && !madeEv && !missEv && !stealEv) return this.groupTurnover(S, chunk, toEv);
    if ((foulEv || ftEvs.length) && !madeEv && !missEv) return this.groupFreeThrows(S, chunk, foulEv, ftEvs);
    // Phase 13B: non-shooting personals — offensive charges (foul only) and
    // loose-ball fouls on the glass (foul + miss context). Dedicated groups
    // stage the whistle + FOUL indication with rules-correct continuations.
    if (foulEv && foulEv.foulType === "offensive" && !madeEv && !missEv && !stealEv) {
      return this.groupOffensiveFoul(S, chunk, foulEv);
    }
    if (foulEv && foulEv.foulType && foulEv.foulType.indexOf("loose") === 0) {
      return this.groupLooseFoul(S, chunk, foulEv, ftEvs);
    }
    if (!madeEv && !missEv) return null; // truly unknown: feed-only + reconcile

    const offAbbr = madeEv ? madeDd[0] : missEv.d[0][0];
    const offense = this.sideOf(offAbbr);
    if (!offense) return null;
    const attackLeft = this.attackLeftFor(offense);
    const otherAbbr = offense === "A" ? this.abbrB : this.abbrA;
    const lastEv = chunk[chunk.length - 1];
    const scoreLast = { A: lastEv.a | 0, B: lastEv.b | 0 };
    const id = S.phase === "ot" ? `ot:${S.ot}:${S.otPoss - 1}` : `reg:${S.q}:${S.poss - 1}`;
    const seq = this.seq;

    const items = [];
    const markerOf = (pid) => (pid ? this.viz.markerById(pid) : null);
    const arch = this.archMap(S);
    let summary = "";
    let opened = "";

    // Phase 12 opener: how this possession VISUALLY begins (shared helper —
    // defensive/charity groups below use it in quick mode).
    const op = this.openPossession(S, offAbbr, attackLeft, false);
    items.push(...op.items);
    opened = op.tag;

    if (madeEv && !missEv) {
      // Clean make (mid/drive/three/dunk; and-1 FTs reconcile after).
      const shooter = madeDd[1], pts = madeDd[2].pts | 0;
      const three = !!madeDd[2].tpm;
      const shotKind = madeEv.kind === "dunk" ? "rim" : three ? "three" : "jumper";
      const shootM = markerOf(shooter);
      if (!shootM) return null;
      const assDd = (madeEv.d || []).find((dd) => dd[2] && dd[2].ast === 1 && dd[1] !== shooter);
      const assM = assDd ? markerOf(assDd[1]) : null;
      // Score shown on arrival must be the POST-SHOT authoritative value
      // (and-1 free throws land later via reconcile, never pre-shown).
      const scoreAfter = { A: madeEv.a | 0, B: madeEv.b | 0 };
      items.push(...this.actionTail(S, {
        offense, offAbbr, attackLeft, shooterM: shootM, shooterId: shooter,
        assistM: assM, assistId: assDd ? assDd[1] : null, shotKind,
        result: "MADE", pts, team: offense, scoreAfter, arch, seq,
        compact: opened.startsWith("inbound"), creation: madeEv.creation || null,
      }));
      // Phase 7: a make carrying an authoritative foul but no FT (the
      // engine never emits this today) still shows the indication.
      if (foulEv && !ftEvs.length && foulEv.d && foulEv.d[0]) {
        const fm = markerOf(foulEv.d[0][1]);
        if (fm) items.push({ type: "FOUL", fouler: fm });
      }
      summary = `result:MADE_${pts} shooter:${shooter}${assDd ? ` assist:${assDd[1]}` : ""} open:${opened}`;
      // Dead ball parks at the rim — the next group inbounds.
      this.expectDeadBall = true;
    } else {
      // Miss → rebound battle. Shooter from the miss delta (authoritative).
      // Three-miss detection reads the delta's tpa (engine-authoritative),
      // so perimeter misses get perimeter-compatible choreography.
      const shooter = missEv.d[0][1];
      const shootM = markerOf(shooter);
      if (!shootM) return null;
      const missTpa = missEv.d[0][2] && missEv.d[0][2].tpa ? 1 : 0;
      items.push(...this.actionTail(S, {
        offense, offAbbr, attackLeft, shooterM: shootM, shooterId: shooter,
        assistM: null, assistId: null, shotKind: missTpa ? "three" : "jumper",
        result: "MISSED", pts: 0, team: offense, scoreAfter: null, arch, seq,
        compact: opened.startsWith("inbound"), creation: missEv.creation || null,
      }));
      const rbEv = orebEv || rebEv;
      if (rbEv) {
        const rPid = rbEv.d[0][1];
        const rType = orebEv ? "OFFENSIVE" : "DEFENSIVE";
        const rSide = this.sideOfPid.get(rPid) || (orebEv ? offense : offense === "A" ? "B" : "A");
        const rM = markerOf(rPid);
        let putback = false;
        if (rM) {
          items.push({ type: "REBOUND", rebounder: rM, team: rSide, reboundType: rType });
          summary = `result:MISS rebounder:${rPid} reboundType:${rType === "OFFENSIVE" ? "OREB" : "DREB"} open:${opened}`;
        } else {
          summary = `result:MISS rebounder:${rPid}(off-court — battle skipped) open:${opened}`;
        }
        // OREB putback: the same chunk scores — winner finishes at the rim.
        if (orebEv && madeEv) {
          const obM = markerOf(madeDd[1]);
          if (obM) {
            items.push({
              type: "SHOOT", shooter: obM, attackLeft,
              result: "MADE", points: madeDd[2].pts | 0, team: offense,
              scoreAfter: { A: madeEv.a | 0, B: madeEv.b | 0 },
            });
            summary += " +putback";
            putback = true;
          }
        }
        if (putback) {
          this.expectDeadBall = true; // parked again — inbound next
        } else if (orebEv) {
          // Same team keeps it — reorganize without flipping (live ball).
          items.push({ type: "SPREAD" });
          this.expectDeadBall = false;
        } else if (rM) {
          // Live-ball reversal: outlet/advance, no formation snap.
          const next = offense === "A" ? "B" : "A";
          const ht = this.heldTransition(S, next === "A" ? this.abbrA : this.abbrB, !attackLeft, rPid);
          items.push(...ht.items);
          this.expectDeadBall = false;
        } else {
          this.expectDeadBall = false; // loose ball — next group gathers
        }
      } else {
        summary = `result:MISS (no rebound event?!) open:${opened}`;
        this.expectDeadBall = false;
      }
    }
    void scoreLast;
    void otherAbbr;
    return { id, seq: this.seq++, offense, attackLeft, summary, items, scoreAfter: scoreLast };
  }

  // One scheme for every visual group id (explicit event ownership,
  // Phase 6 principle kept): reg:{q}:{poss-1} / ot:{ot}:{otPoss-1}.
  groupId(S) {
    return S.phase === "ot" ? `ot:${S.ot}:${S.otPoss - 1}` : `reg:${S.q}:${S.poss - 1}`;
  }

  // Phase 7: a REAL steal. The stealer pid is the sim's own stl delta —
  // never the nearest defender, never invented. Phase 12: handler gathers
  // (in flow, no settle) → STEAL (loose beat, the authoritative stealer
  // closes and secures) → live-ball outlet/advance, no formation snap.
  // Effect, ownership and flip happen exactly once per group
  // (group-level duplicate guard in consume).
  groupSteal(S, chunk, stealEv) {
    const hDd = stealEv.d && stealEv.d[0], sDd = stealEv.d && stealEv.d[1];
    const offense = this.sideOf(hDd && hDd[0]);
    const handlerM = hDd ? this.viz.markerById(hDd[1]) : null;
    const stealerM = sDd ? this.viz.markerById(sDd[1]) : null;
    if (!offense || !handlerM || !stealerM) return null;
    const next = offense === "A" ? "B" : "A";
    const nextAbbr = next === "A" ? this.abbrA : this.abbrB;
    const lastEv = chunk[chunk.length - 1];
    const op = this.openPossession(S, hDd[0], this.attackLeftFor(offense), true);
    const ht = this.heldTransition(S, nextAbbr, !this.attackLeftFor(offense), sDd[1]);
    this.expectDeadBall = false;
    return {
      id: this.groupId(S), seq: this.seq++, offense: next, attackLeft: !this.attackLeftFor(offense),
      summary: `result:STEAL handler:${hDd[1]} stealer:${sDd[1]} open:${op.tag}+trans-held`,
      items: [
        ...op.items,
        { type: "__DELIVER__", to: handlerM },
        { type: "STEAL", handler: handlerM, stealer: stealerM },
        ...ht.items,
      ],
      scoreAfter: { A: lastEv.a | 0, B: lastEv.b | 0 },
    };
  }

  // Phase 7: unforced turnover — no thief exists in the sim data, so none
  // is shown. Phase 12: the ball stays loose after TURNOVER; the new
  // offense gathers it in-flow (GATHER at execution time) and transitions
  // — no reset, no settle.
  // Phase 12.3: whistled violations (Rule 7/10, engine-classified) go the
  // dead-ball route instead — whistle cue, ref signals the call, and the
  // NEXT group inbounds at the rules spot (stoppage already booked by the
  // engine's rulesBookChunk). Generic giveaways keep the live route.
  groupTurnover(S, chunk, toEv) {
    const hDd = toEv.d && toEv.d[0];
    const offense = this.sideOf(hDd && hDd[0]);
    const handlerM = hDd ? this.viz.markerById(hDd[1]) : null;
    if (!offense || !handlerM) return null;
    const next = offense === "A" ? "B" : "A";
    const nextAbbr = next === "A" ? this.abbrA : this.abbrB;
    const lastEv = chunk[chunk.length - 1];
    const op = this.openPossession(S, hDd[0], this.attackLeftFor(offense), true);
    if (toEv.violation) {
      this.expectDeadBall = true; // inbound next, at the rules spot
      return {
        id: this.groupId(S), seq: this.seq++, offense: next, attackLeft: !this.attackLeftFor(offense),
        summary: `result:VIOLATION_${toEv.violation.type} handler:${hDd[1]} open:${op.tag}+dead-inbound`,
        items: [
          ...op.items,
          { type: "__DELIVER__", to: handlerM },
          { type: "WHISTLE", kind: "violation", text: toEv.violation.signal },
          { type: "TURNOVER", handler: handlerM, signal: toEv.violation.signal },
        ],
        scoreAfter: { A: lastEv.a | 0, B: lastEv.b | 0 },
      };
    }
    const gt = this.gatherTransition(S, nextAbbr, !this.attackLeftFor(offense));
    this.expectDeadBall = false;
    return {
      id: this.groupId(S), seq: this.seq++, offense: next, attackLeft: !this.attackLeftFor(offense),
      summary: `result:TO handler:${hDd[1]} (unforced, no stealer) open:${op.tag}+trans-gather`,
      items: [
        ...op.items,
        { type: "__DELIVER__", to: handlerM },
        { type: "TURNOVER", handler: handlerM },
        ...gt.items,
      ],
      scoreAfter: { A: lastEv.a | 0, B: lastEv.b | 0 },
    };
  }

  // Phase 7: an AUTHORITATIVE block (shooter + blocker pids are input —
  // the viz never asks whether the defender was close enough). Shooter
  // releases, blocker contests, the ball deflects and ends FREE with no
  // owner. The block never awards possession; Phase 12 gathers the loose
  // ball in-flow and transitions (the REBOUND pipeline handles whatever
  // the sim produces next).
  groupBlock(S, chunk, blockEv) {
    const sDd = blockEv.d && blockEv.d[0], bDd = blockEv.d && blockEv.d[1];
    const offense = this.sideOf(sDd && sDd[0]);
    const shooterM = sDd ? this.viz.markerById(sDd[1]) : null;
    const blockerM = bDd ? this.viz.markerById(bDd[1]) : null;
    if (!offense || !shooterM || !blockerM) return null;
    const attackLeft = this.attackLeftFor(offense);
    const next = offense === "A" ? "B" : "A";
    const nextAbbr = next === "A" ? this.abbrA : this.abbrB;
    const lastEv = chunk[chunk.length - 1];
    const op = this.openPossession(S, sDd[0], attackLeft, true);
    const gt = this.gatherTransition(S, nextAbbr, !attackLeft);
    this.expectDeadBall = false;
    return {
      id: this.groupId(S), seq: this.seq++, offense: next, attackLeft: !attackLeft,
      summary: `result:BLOCK shooter:${sDd[1]} blocker:${bDd[1]} open:${op.tag}+trans-gather`,
      items: [
        ...op.items,
        { type: "__DELIVER__", to: shooterM },
        { type: "BLOCK", shooter: shooterM, blocker: blockerM, attackLeft },
        ...gt.items,
      ],
      scoreAfter: { A: lastEv.a | 0, B: lastEv.b | 0 },
    };
  }

  // Phase 13B: offensive foul (charge) — whistle, FOUL on the offender,
  // dead ball; the defense inbounds at the sideline next (Rule 12B VII(a)(4)).
  // No team foul, no FTs — the authoritative foul delta carries pf + tov.
  groupOffensiveFoul(S, chunk, foulEv) {
    const hDd = foulEv.d && foulEv.d[0];
    const offense = this.sideOf(hDd && hDd[0]);
    const handlerM = hDd ? this.viz.markerById(hDd[1]) : null;
    if (!offense || !handlerM) return null;
    const next = offense === "A" ? "B" : "A";
    const lastEv = chunk[chunk.length - 1];
    const op = this.openPossession(S, hDd[0], this.attackLeftFor(offense), true);
    this.expectDeadBall = true; // sideline inbound next
    return {
      id: this.groupId(S), seq: this.seq++, offense: next, attackLeft: !this.attackLeftFor(offense),
      summary: `result:OFF-FOUL handler:${hDd[1]} open:${op.tag}+dead-inbound`,
      items: [
        ...op.items,
        { type: "__DELIVER__", to: handlerM },
        { type: "WHISTLE", kind: "foul", text: "FOUL — CHARGE" },
        { type: "FOUL", fouler: handlerM },
      ],
      scoreAfter: { A: lastEv.a | 0, B: lastEv.b | 0 },
    };
  }

  // Phase 13B: loose-ball fouls on the glass (Rule 12B VIII). The shot is
  // staged first (actionTail + MISSED finish), then the whistle + FOUL.
  // loose-offensive: no FTs, defense ball sideline (dead). loose-defensive:
  // bonus FTs in penalty (FT-lane tail like shooting fouls), else the foul
  // rides the OREB shape (retain in-flow + putback when authored, live).
  groupLooseFoul(S, chunk, foulEv, ftEvs) {
    const missEv = chunk.find((e) => e.kind === "miss");
    const fam = foulEv.foulType;
    const offAbbr = missEv ? missEv.d[0][0] : (foulEv.d && foulEv.d[0] && foulEv.d[0][0]);
    const offense = this.sideOf(offAbbr);
    if (!offense || !missEv) return null;
    const attackLeft = this.attackLeftFor(offense);
    const shooter = missEv.d[0][1];
    const shootM = this.viz.markerById(shooter);
    if (!shootM) return null;
    const arch = this.archMap(S);
    const missTpa = missEv.d[0][2] && missEv.d[0][2].tpa ? 1 : 0;
    const op = this.openPossession(S, offAbbr, attackLeft, false);
    const items = [...op.items];
    items.push(...this.actionTail(S, {
      offense, offAbbr, attackLeft, shooterM: shootM, shooterId: shooter,
      assistM: null, assistId: null, shotKind: missTpa ? "three" : "jumper",
      result: "MISSED", pts: 0, team: offense, scoreAfter: null, arch, seq: this.seq,
      compact: op.tag.startsWith("inbound"), creation: missEv.creation || null,
    }));
    const foulerM = foulEv.d && foulEv.d[0] ? this.viz.markerById(foulEv.d[0][1]) : null;
    items.push({ type: "WHISTLE", kind: "foul", text: fam === "loose-offensive" ? "FOUL — OVER THE BACK" : "FOUL — LOOSE BALL" });
    if (foulerM) items.push({ type: "FOUL", fouler: foulerM });
    const lastEv = chunk[chunk.length - 1];
    const next = offense === "A" ? "B" : "A";
    const nextAbbr = next === "A" ? this.abbrA : this.abbrB;
    if (fam === "loose-offensive") {
      this.expectDeadBall = true; // defense inbounds sideline next
      return {
        id: this.groupId(S), seq: this.seq++, offense: next, attackLeft: !attackLeft,
        summary: `result:LOOSE-OFF fouler:${foulEv.d[0][1]} open:${op.tag}+dead-inbound`,
        items,
        scoreAfter: { A: lastEv.a | 0, B: lastEv.b | 0 },
      };
    }
    // loose-defensive.
    if (ftEvs.length) {
      const fDd = ftEvs[0].d && ftEvs[0].d[0];
      const ftM = fDd ? this.viz.markerById(fDd[1]) : null;
      if (!ftM) return null;
      const lastIsDead = !(ftEvs.length && ftEvs[ftEvs.length - 1].kind === "ftmiss" && (chunk.find((e) => e.kind === "reb") || chunk.find((e) => e.kind === "oreb")));
      items.push(...this.ftLineupItems(S, offense, attackLeft, ftM, lastIsDead && ftEvs.length > 1));
      for (const fe of ftEvs) {
        const made = fe.kind === "ft";
        items.push({
          type: "FREE_THROW", shooter: ftM, attackLeft,
          result: made ? "MADE" : "MISSED", points: made ? 1 : 0, team: offense,
          scoreAfter: { A: fe.a | 0, B: fe.b | 0 },
        });
      }
      const orebEv = chunk.find((e) => e.kind === "oreb") || null;
      const rebEv = chunk.find((e) => e.kind === "reb") || null;
      const rbEv = orebEv || rebEv;
      if (rbEv && rbEv.d && rbEv.d[0]) {
        const rPid = rbEv.d[0][1];
        const rType = orebEv ? "OFFENSIVE" : "DEFENSIVE";
        const rSide = this.sideOfPid.get(rPid) || (orebEv ? offense : offense === "A" ? "B" : "A");
        const rM = this.viz.markerById(rPid);
        if (rM) {
          items.push({ type: "REBOUND", rebounder: rM, team: rSide, reboundType: rType });
          if (!orebEv) {
            const ht = this.heldTransition(S, nextAbbr, !attackLeft, rPid);
            items.push(...ht.items);
          } else {
            items.push({ type: "SPREAD" });
          }
        } else {
          items.push({ type: "SET_POSSESSION", team: next, attackLeft: !attackLeft });
        }
      } else {
        items.push({ type: "SET_POSSESSION", team: next, attackLeft: !attackLeft });
      }
      const lastMade = ftEvs.length && ftEvs[ftEvs.length - 1].kind === "ft";
      this.expectDeadBall = !!lastMade;
      return {
        id: this.groupId(S), seq: this.seq++, offense: next, attackLeft: !attackLeft,
        summary: `result:LOOSE-D-FT shooter:${fDd[1]} attempts:${ftEvs.map((e) => (e.kind === "ft" ? "M" : "x")).join("")} open:${op.tag}`,
        items,
        scoreAfter: { A: lastEv.a | 0, B: lastEv.b | 0 },
      };
    }
    const orebEv = chunk.find((e) => e.kind === "oreb");
    const putEv = chunk.find((e) => e.kind === "dunk" && e.d && e.d.some((dd) => dd[2] && dd[2].fgm === 1));
    if (orebEv && orebEv.d && orebEv.d[0]) {
      const rM = this.viz.markerById(orebEv.d[0][1]);
      if (rM) {
        items.push({ type: "REBOUND", rebounder: rM, team: offense, reboundType: "OFFENSIVE" });
        if (putEv) {
          const obM = this.viz.markerById(putEv.d.find((dd) => dd[2] && dd[2].fgm === 1)[1]);
          if (obM) {
            items.push({
              type: "SHOOT", shooter: obM, attackLeft,
              result: "MADE", points: 2, team: offense,
              scoreAfter: { A: putEv.a | 0, B: putEv.b | 0 },
            });
          }
        } else {
          items.push({ type: "SPREAD" });
        }
      }
    }
    this.expectDeadBall = !!putEv; // putback parks dead; else retain live
    return {
      id: this.groupId(S), seq: this.seq++, offense: putEv ? next : offense, attackLeft: putEv ? !attackLeft : attackLeft,
      summary: `result:LOOSE-D-RETAIN fouler:${foulEv.d[0][1]}${putEv ? "+putback" : ""} open:${op.tag}`,
      items,
      scoreAfter: { A: lastEv.a | 0, B: lastEv.b | 0 },
    };
  }

  // Phase 7: shooting-foul sequences (foul + 2/3 FTs, no make). Minimum
  // foul presentation, then one FREE_THROW per attempt in sim order —
  // each with its own authoritative scoreAfter. Order is preserved; a
  // miss changes nothing. The engine produces no rebound off a missed FT
  // today; if it ever does, the authoritative result flows through the
  // existing rebound pipeline instead of any visual choice.
  // Phase 12.2: free-throw lane formation (Rule 9 I(d)-(e)).
  // Shooter to the stripe; opponents take the spaces nearest the endline,
  // teammates the next adjacent, one third space to the defense; non-lane
  // players hold behind the arc above the FT line extended. Normalized
  // geometry only (custom courts stay compatible). No stats, no outcomes.
  ftLineupItems(S, offense, attackLeft, shooterM, lastShotDead) {
    const items = [];
    try {
      const lay = lanePositions(attackLeft, { lastShotDead: !!lastShotDead });
      const moves = [];
      moves.push({ type: "MOVE", marker: shooterM, to: lay.shooter });
      const defSide = offense === "A" ? "B" : "A";
      const BigFirst = (a, b) => {
        const ab = ((a.slot === "C" || a.slot === "PF") ? 0 : 1) - ((b.slot === "C" || b.slot === "PF") ? 0 : 1);
        return ab || (a.id < b.id ? -1 : 1);
      };
      const defs = this.curPlayers(S, defSide).slice().sort(BigFirst);
      const mates = this.curPlayers(S, offense).filter((p) => p.id !== (shooterM && shooterM.id)).sort(BigFirst);
      const laneSpots = (lay.lane || []).map((l) => l.pos);
      // opponents nearest, mates next, one third to the defense
      const order = [defs[0], defs[1], mates[0], mates[1], defs[2]].filter(Boolean);
      order.forEach((p, i) => {
        const m = this.markerOfPid(p.id);
        if (m && laneSpots[i]) {
          m._vis = { phase: "FREE_THROW", role: i < 2 ? "LANE_OPP" : i < 4 ? "LANE_MATE" : "LANE_THIRD" };
          moves.push({ type: "MOVE", marker: m, to: laneSpots[i], delayMs: 40 + i * 50 });
        }
      });
      // everyone else: behind the arc above the FT line extended (Rule 9 I(d))
      const used = new Set([shooterM && shooterM.id, ...order.map((p) => p.id)]);
      const rest = [...this.curPlayers(S, offense), ...this.curPlayers(S, defSide)].filter((p) => !used.has(p.id));
      const arc = ["TOP", "LEFT_SLOT", "RIGHT_SLOT", "LEFT_WING", "RIGHT_WING"];
      rest.forEach((p, i) => {
        const m = this.markerOfPid(p.id);
        if (!m) return;
        m._vis = { phase: "FREE_THROW", role: "NON_LANE" };
        moves.push({ type: "MOVE", marker: m, to: zonePos(arc[i % arc.length], attackLeft), delayMs: 60 + i * 40 });
      });
      if (moves.length) items.push({ type: "PARALLEL", events: moves });
    } catch { /* formation never blocks the FT */ }
    return items;
  }

  groupFreeThrows(S, chunk, foulEv, ftEvs) {
    if (!ftEvs.length) return null;
    const fDd = ftEvs[0].d && ftEvs[0].d[0];
    let offense = fDd ? this.sideOf(fDd[0]) : null;
    if (!offense && foulEv && foulEv.d && foulEv.d[0]) {
      const fSide = this.sideOf(foulEv.d[0][0]);
      offense = fSide === "A" ? "B" : fSide === "B" ? "A" : null;
    }
    const shooterM = fDd ? this.viz.markerById(fDd[1]) : null;
    if (!offense || !shooterM) return null;
    const attackLeft = this.attackLeftFor(offense);
    const foulerM = foulEv && foulEv.d && foulEv.d[0] ? this.viz.markerById(foulEv.d[0][1]) : null;
    // Phase 12: no opening settle — the stripe trip continues in flow.
    const op = this.openPossession(S, offense === "A" ? this.abbrA : this.abbrB, attackLeft, true);
    const lastIsDead = !(ftEvs.length && ftEvs[ftEvs.length - 1].kind === "ftmiss" && (chunk.find((e) => e.kind === "reb") || chunk.find((e) => e.kind === "oreb")));
    const items = [
      ...op.items,
      // Phase 12.2: whistle cue + legal FT positioning (Rule 9 I(d)-(e))
      // before the first attempt. Dead-ball procedure, not choreography.
      { type: "WHISTLE", kind: "foul", text: "FOUL — FTs" },
      { type: "__DELIVER__", to: shooterM },
      ...this.ftLineupItems(S, offense, attackLeft, shooterM, lastIsDead && ftEvs.length > 1),
    ];
    if (foulerM) items.push({ type: "FOUL", fouler: foulerM });
    for (const fe of ftEvs) {
      const made = fe.kind === "ft";
      items.push({
        type: "FREE_THROW", shooter: shooterM, attackLeft,
        result: made ? "MADE" : "MISSED", points: made ? 1 : 0, team: offense,
        scoreAfter: { A: fe.a | 0, B: fe.b | 0 },
      });
    }
    const orebEv = chunk.find((e) => e.kind === "oreb") || null;
    const rebEv = chunk.find((e) => e.kind === "reb") || null;
    const rbEv = orebEv || rebEv;
    const next = offense === "A" ? "B" : "A";
    const nextAbbr = next === "A" ? this.abbrA : this.abbrB;
    if (rbEv && rbEv.d && rbEv.d[0]) {
      const rPid = rbEv.d[0][1];
      const rType = orebEv ? "OFFENSIVE" : "DEFENSIVE";
      const rSide = this.sideOfPid.get(rPid) || (orebEv ? offense : offense === "A" ? "B" : "A");
      const rM = this.viz.markerById(rPid);
      if (rM) {
        items.push({ type: "REBOUND", rebounder: rM, team: rSide, reboundType: rType });
        if (!orebEv) {
          // Missed final FT, defense boards — live-ball transition.
          const ht = this.heldTransition(S, nextAbbr, !attackLeft, rPid);
          items.push(...ht.items);
        } else {
          items.push({ type: "SPREAD" });
        }
      }
      this.expectDeadBall = false;
    } else {
      items.push({ type: "SET_POSSESSION", team: next, attackLeft: !attackLeft });
      // Made final FT parks dead → inbound next; a miss leaves it loose.
      const lastMade = ftEvs.length && ftEvs[ftEvs.length - 1].kind === "ft";
      this.expectDeadBall = !!lastMade;
    }
    const lastEv = chunk[chunk.length - 1];
    return {
      id: this.groupId(S), seq: this.seq++, offense: next, attackLeft: !attackLeft,
      summary: `result:FT shooter:${fDd[1]} attempts:${ftEvs.map((e) => (e.kind === "ft" ? "M" : "x")).join("")}${foulerM ? ` foul:${foulEv.d[0][1]}` : ""} open:${op.tag}`,
      items,
      scoreAfter: { A: lastEv.a | 0, B: lastEv.b | 0 },
    };
  }

  // Phase 7: and-one — make + foul + exactly one FT in a single chunk.
  // The FG commits its OWN authoritative score first; FOUL indicates;
  // the FT commits the final score. The potential extra point is never
  // pre-shown: display moves make-score → FT-score, in that order.
  groupAndOne(S, chunk, madeEv, madeDd, foulEv, ftEvs) {
    const shooter = madeDd[1], pts = madeDd[2].pts | 0;
    const three = !!madeDd[2].tpm;
    const offense = this.sideOf(madeDd[0]);
    const shootM = this.viz.markerById(shooter);
    if (!offense || !shootM) return null;
    const attackLeft = this.attackLeftFor(offense);
    const shotKind = madeEv.kind === "dunk" ? "rim" : three ? "three" : "jumper";
    const assDd = (madeEv.d || []).find((dd) => dd[2] && dd[2].ast === 1 && dd[1] !== shooter);
    const assM = assDd ? this.viz.markerById(assDd[1]) : null;
    // Phase 12: the and-one continues in flow — quick opener, no settle.
    const op = this.openPossession(S, madeDd[0], attackLeft, true);
    const items = [...op.items];
    if (assM) items.push({ type: "PASS", from: assM, to: shootM });
    else items.push({ type: "__DELIVER__", to: shootM });
    const spot = shotSpotFor(shotKind, attackLeft);
    if (spot) items.push({ type: "MOVE", marker: shootM, to: spot });
    items.push({
      type: "SHOOT", shooter: shootM, attackLeft,
      result: "MADE", points: pts, team: offense,
      scoreAfter: { A: madeEv.a | 0, B: madeEv.b | 0 },
    });
    const foulerM = foulEv && foulEv.d && foulEv.d[0] ? this.viz.markerById(foulEv.d[0][1]) : null;
    if (foulerM) items.push({ type: "FOUL", fouler: foulerM });
    // Phase 12.2: and-one FT follows the make — lane forms for the live
    // possibility (miss stays live), whistle cadence kept compact.
    items.push({ type: "WHISTLE", kind: "and-one", text: "AND-ONE FT" });
    items.push(...this.ftLineupItems(S, offense, attackLeft, shootM, false));
    for (const fe of ftEvs) {
      const made = fe.kind === "ft";
      items.push({
        type: "FREE_THROW", shooter: shootM, attackLeft,
        result: made ? "MADE" : "MISSED", points: made ? 1 : 0, team: offense,
        scoreAfter: { A: fe.a | 0, B: fe.b | 0 },
      });
    }
    const next = offense === "A" ? "B" : "A";
    const nextAbbr = next === "A" ? this.abbrA : this.abbrB;
    // Phase 12.2: engine rebounds missed final FTs live (Rule 9 I) — the
    // board + live transition stages exactly like the shooting-foul path.
    const orebEv = chunk.find((e) => e.kind === "oreb") || null;
    const rebEv = chunk.find((e) => e.kind === "reb") || null;
    const rbEv = orebEv || rebEv;
    if (rbEv && rbEv.d && rbEv.d[0]) {
      const rPid = rbEv.d[0][1];
      const rType = orebEv ? "OFFENSIVE" : "DEFENSIVE";
      const rSide = this.sideOfPid.get(rPid) || (orebEv ? offense : offense === "A" ? "B" : "A");
      const rM = this.viz.markerById(rPid);
      if (rM) {
        items.push({ type: "REBOUND", rebounder: rM, team: rSide, reboundType: rType });
        if (!orebEv) {
          const ht = this.heldTransition(S, nextAbbr, !attackLeft, rPid);
          items.push(...ht.items);
        } else {
          items.push({ type: "SPREAD" });
        }
      } else {
        items.push({ type: "SET_POSSESSION", team: next, attackLeft: !attackLeft });
      }
    } else {
      items.push({ type: "SET_POSSESSION", team: next, attackLeft: !attackLeft });
    }
    // And-one FT decides: made → dead ball parks → inbound next.
    const lastMade = ftEvs.length && ftEvs[ftEvs.length - 1].kind === "ft";
    this.expectDeadBall = !!lastMade;
    const lastEv = chunk[chunk.length - 1];
    return {
      id: this.groupId(S), seq: this.seq++, offense: next, attackLeft: !attackLeft,
      summary: `result:MADE_${pts}+AND1 shooter:${shooter}${assDd ? ` assist:${assDd[1]}` : ""}${foulerM ? ` foul:${foulEv.d[0][1]}` : ""} ft:${ftEvs.map((e) => (e.kind === "ft" ? "M" : "x")).join("")} open:${op.tag}`,
      items,
      scoreAfter: { A: lastEv.a | 0, B: lastEv.b | 0 },
    };
  }

  // ---- pump: feed groups into the viz queue one at a time ----
  pump() {
    if (this.feeding || !this.pending.length) return;
    this.feeding = true;
    (async () => {
      while (this.pending.length) {
        const g = this.pending.shift();
        try {
          const evs = [];
          for (const it of g.items) {
            if (it.type === "__DELIVER__") evs.push(this.deliverEvent(it.to));
            else evs.push(it);
          }
          this.viz.queue.postAll(evs);
          await this.drainViz();
          this.lastGroup = g;
          this.stats.fed++;
        } catch (err) {
          console.warn(`[SIM→VIZ] group ${g.id} interrupted`, err);
        }
        this.reconcile(this.live, g.id);
      }
      this.feeding = false;
    })().catch(() => { this.feeding = false; });
  }

  // Ball-to-shooter handoff using REAL presentation state: whoever holds it
  // passes; a loose ball is gathered by the shooter. No fake history —
  // the passer/receiver on assisted makes are the authoritative assist pair
  // resolved here, otherwise the shooter gathers it himself.
  deliverEvent(shootM) {
    const ball = this.viz.ball;
    const holder = ball && ball.owner && !ball.owner.el.hidden ? ball.owner : null;
    const fromM = holder || shootM;
    // Real assist pair? The engine folded the assist into the pass itself
    // at translate time is not possible (ball position unknown then), so a
    // genuine assist becomes visible when the holder IS the assister.
    return { type: "PASS", from: fromM, to: shootM };
  }

  drainViz() {
    const viz = this.viz;
    return (async () => {
      const t0 = performance.now();
      for (;;) {
        const q = viz.queue;
        const ball = viz.ball;
        const idle = !q.length && !q.current && viz.allSettled() &&
          ball.state !== "PASSING" && ball.state !== "SHOOTING" && !ball._pickup;
        if (idle) return;
        if (performance.now() - t0 > DRAIN_TIMEOUT_MS) {
          vlog("drain timeout — proceeding (sim unaffected)");
          return;
        }
        await sleep(100);
      }
    })();
  }

  drainedNow() {
    const viz = this.viz, q = viz.queue, ball = viz.ball;
    return !this.feeding && !this.pending.length &&
      !q.length && !q.current && viz.allSettled() &&
      ball.state !== "PASSING" && ball.state !== "SHOOTING" && !ball._pickup;
  }
  ready() {
    return this.drainedNow();
  }
  unstick() {
    vlog("gate timeout — clearing viz queue so the game can advance");
    try { this.viz.queue.clear(); } catch {}
  }

  // ---- reconcile: authoritative state wins, always ----
  reconcile(S, why) {
    if (!S) return;
    try {
      const want = { A: S.score[S.a.abbr] | 0, B: S.score[S.b.abbr] | 0 };
      const got = this.viz.score.display;
      if (got.A !== want.A || got.B !== want.B) {
        this.viz.setDisplayScore(want.A, want.B);
        vlog(`reconcile(${why}): score display → ${want.A}–${want.B}`);
      }
      this.syncLineup(S);
    } catch (err) {
      console.warn("[SIM→VIZ] reconcile failed", err);
    }
  }

  onQuarterBreak(S) {
    // §22: stop taking normal groups, drop pending, sync to authority,
    // let the existing quarter UI run, resume on continue.
    const n = this.pending.length;
    this.pending.length = 0;
    this.stats.dropped += n;
    vlog(`quarter break — flushed ${n} pending, syncing units+score`);
    this.reconcile(S, "quarter");
  }

  onFinal(S) {
    this.accepting = false;
    const n = this.pending.length;
    this.pending.length = 0;
    this.stats.dropped += n;
    vlog(`final — flushed ${n} pending, score ${S.score[S.a.abbr]}–${S.score[S.b.abbr]}, ` +
      `fed:${this.stats.fed} dropped:${this.stats.dropped} maxPending:${this.stats.maxPending} unsupported:${this.stats.unsupported}`);
    this.reconcile(S, "final");
  }

  onSkip(S) {
    // §20: cancel everything visual, freeze, sync to authority.
    this.accepting = false;
    this.pending.length = 0;
    try {
      this.viz.queue.clear();
      const ball = this.viz.ball;
      if (ball) { ball.cancelPass(); ball.cancelShot(); ball.cancelPickup(); }
      for (const m of this.viz.markers) m.cancelMove();
      this.viz.effects.clear();
    } catch {}
    this.reconcile(S, "skip");
    vlog("skip — visual queue cancelled, state reconciled");
  }

  dispose() {
    // §21: no dangling rAF/queue/effects after leaving Watch.
    this.accepting = false;
    this.pending.length = 0;
    try {
      this.viz.queue.clear();
      const ball = this.viz.ball;
      if (ball) { ball.cancelPass(); ball.cancelShot(); ball.cancelPickup(); }
      for (const m of this.viz.markers) m.cancelMove();
      this.viz.effects.clear();
      this.viz.stop();
      // Phase 8: selection is per-view — clear it and remove the panel so
      // a stale card can never survive leaving the game.
      try { this.viz.select(null); } catch {}
      if (this.viz.panelEl) { this.viz.panelEl.remove(); this.viz.panelEl = null; }
    } catch {}
    vlog("disposed");
  }

  setSpeed(mult) {
    this.viz.setSpeed(mult);
  }
}
