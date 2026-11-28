/* Phase 12.1 playbook (presentation only — sim stays authoritative).
   Composable possession choreography: ENTRY -> PRIMARY -> RESPONSE/COUNTER
   -> SECONDARY -> DELIVERY -> authoritative engine event (SHOOT/etc).

   Pure functions, no DOM, no sim writes, no Math.random. All variety comes
   from deterministic h01 hashes of (seq, salt) plus roster archetypes,
   coaching state, authoritative shot context, and per-team recent history.
   Callers (sim-viz-adapter) resolve ids to markers and own timing/queue.

   Coordinate convention: canonical attack-left; callers mirror via zonePos.
   Beat format: { moves: [{id, to, delay}], pass: {from, to} | null }
   where `to` is a zone NAME (resolved by the adapter) so plans stay
   testable without importing court geometry. */

import { h01, archOf } from "./choreo.js";
import { menuForTeam, menuWeight, coverageForTeam, schemeForTeam, offPhilOf } from "./team-menus.js";

// ---- families (stable ids used for history + tests + debug) ----
export const FAMILIES = [
  "H_PNR", "SIDE_PNR", "POP", "SLIP", "RESCREEN",
  "HORNS", "SPAIN", "FLOPPY", "HAMMER", "DELAY", "WEDGE",
  "POST_ENTRY", "POST_ISO", "HIGH_LOW", "DUCKIN", "POST_SPLIT", "INSIDE_OUT",
  "DRIVE", "KICK", "EXTRA", "SWING", "HANDOFF", "GIVE_GO",
  "PINDOWN", "FLARE", "CURL", "STAGGER",
  "BACKDOOR", "BASELINE_CUT", "CUT45", "PASS_CUT", "SCREEN_AWAY", "WEAK_EXCHANGE",
  "TOP_ISO", "WING_ISO", "MISMATCH",
  "RIM_RUN", "TRAIL", "SEAL", "HIGH_FLASH", "DUNKER_RELOC",
  "CORNER_RELOC", "WING_LIFT", "DRIFT", "DEEP_SPACE",
];

// Secondary compatibility: what may legally follow a primary. Narrow on
// purpose — avoids nonsense chains (post -> stagger, etc).
const COMPAT = {
  H_PNR: ["ROLL_FINISH", "KICK", "EXTRA", "RESCREEN", "POP", "DRIVE"],
  SIDE_PNR: ["ROLL_FINISH", "KICK", "EXTRA", "DRIVE"],
  POP: ["KICK", "EXTRA", "SWING", "DRIVE"],
  SLIP: ["ROLL_FINISH", "KICK", "CUT_FINISH"],
  RESCREEN: ["ROLL_FINISH", "KICK", "DRIVE"],
  HORNS: ["ROLL_FINISH", "KICK", "EXTRA", "HIGH_LOW", "POP"],
  SPAIN: ["ROLL_FINISH", "KICK", "EXTRA", "CUT_FINISH"],
  FLOPPY: ["CUT_FINISH", "KICK", "EXTRA", "SWING", "DRIVE"],
  HAMMER: ["CUT_FINISH", "KICK", "EXTRA", "DRIFT"],
  DELAY: ["HANDOFF", "KICK", "EXTRA", "SWING", "DRIVE"],
  WEDGE: ["ROLL_FINISH", "KICK", "EXTRA", "CUT_FINISH"],
  POST_ENTRY: ["POST_ISO", "POST_SPLIT", "INSIDE_OUT", "HIGH_LOW", "KICK", "EXTRA"],
  POST_ISO: ["KICK", "EXTRA", "CUT_FINISH"],
  HIGH_LOW: ["ROLL_FINISH", "KICK", "CUT_FINISH"],
  DUCKIN: ["ROLL_FINISH", "POST_ISO", "KICK"],
  POST_SPLIT: ["KICK", "EXTRA", "CUT_FINISH", "SWING"],
  INSIDE_OUT: ["KICK", "EXTRA", "SWING", "DRIVE"],
  DRIVE: ["KICK", "EXTRA", "DUMP_FINISH", "CUT_FINISH"],
  KICK: ["EXTRA", "SWING", "DRIVE", "CUT_FINISH"],
  EXTRA: ["SWING", "DRIVE", "CUT_FINISH"],
  SWING: ["DRIVE", "POST_ENTRY", "PINDOWN", "HANDOFF", "CUT_FINISH"],
  HANDOFF: ["DRIVE", "ROLL_FINISH", "KICK", "CUT_FINISH"],
  GIVE_GO: ["CUT_FINISH", "KICK", "EXTRA"],
  PINDOWN: ["CUT_FINISH", "KICK", "EXTRA", "SWING", "DRIVE"],
  FLARE: ["CUT_FINISH", "KICK", "EXTRA", "SWING"],
  CURL: ["CUT_FINISH", "DRIVE", "KICK"],
  STAGGER: ["CUT_FINISH", "KICK", "EXTRA"],
  BACKDOOR: ["CUT_FINISH", "KICK"],
  BASELINE_CUT: ["CUT_FINISH", "KICK", "EXTRA"],
  CUT45: ["CUT_FINISH", "KICK", "DRIVE"],
  PASS_CUT: ["CUT_FINISH", "KICK", "EXTRA"],
  SCREEN_AWAY: ["CUT_FINISH", "PINDOWN", "FLARE"],
  WEAK_EXCHANGE: ["PINDOWN", "FLARE", "SWING", "POST_ENTRY", "DRIVE"],
  TOP_ISO: ["DRIVE", "KICK", "CUT_FINISH"],
  WING_ISO: ["DRIVE", "KICK", "CUT_FINISH"],
  MISMATCH: ["DRIVE", "POST_ISO", "KICK", "CUT_FINISH"],
  SEAL: ["ROLL_FINISH", "CUT_FINISH", "KICK"],
  HIGH_FLASH: ["POST_ENTRY", "INSIDE_OUT", "KICK", "EXTRA"],
  DUNKER_RELOC: ["KICK", "EXTRA", "DRIVE"],
  CORNER_RELOC: ["CUT_FINISH", "KICK", "EXTRA"],
  WING_LIFT: ["KICK", "EXTRA", "SWING"],
  DRIFT: ["CUT_FINISH", "KICK", "EXTRA"],
  DEEP_SPACE: ["CUT_FINISH", "KICK", "EXTRA"],
  RIM_RUN: ["ROLL_FINISH", "KICK", "POST_ENTRY"],
  TRAIL: ["POP", "KICK", "EXTRA", "SWING"],
};
// Delivery finishers (not separate history families — they ride the primary).
const FINISH = new Set(["ROLL_FINISH", "CUT_FINISH", "DUMP_FINISH"]);

// Phase 13B creation → viz family map (sim authorship, viz stages it).
const CREATION_FAMS = {
  pnr: ["H_PNR", "SIDE_PNR", "SPAIN", "RESCREEN", "POP", "ROLL_FINISH"],
  post: ["POST_ENTRY", "POST_ISO", "HIGH_LOW", "DUCKIN", "SEAL", "WEDGE", "HIGH_FLASH", "POST_SPLIT"],
  screen: ["PINDOWN", "FLARE", "STAGGER", "CURL", "FLOPPY", "HAMMER", "CORNER_RELOC", "SCREEN_AWAY"],
  drive: ["DRIVE", "KICK", "EXTRA", "HANDOFF", "GIVE_GO", "CUT45", "BASELINE_CUT", "DUNKER_RELOC"],
  iso: ["TOP_ISO", "WING_ISO", "MISMATCH"],
};

// ---- role picking (ids only, deterministic, fallback-safe) ----
function bySlotPri(a, b) {
  const pri = { PG: 0, SG: 1, SF: 2, PF: 3, C: 4 };
  return (pri[a.slot] ?? 9) - (pri[b.slot] ?? 9) || (a.id < b.id ? -1 : 1);
}
function pickRoles(five, arch, featId, shooterId) {
  const ps = (five || []).slice();
  const A = (p) => arch[p.id] || archOf(p);
  const excl = new Set();
  const take = (pool, score, extraOk) => {
    const c = pool.filter((p) => !excl.has(p.id)).sort((a, b) =>
      score(b) - score(a) || bySlotPri(a, b));
    const p = c[0] || null;
    if (p && !extraOk) excl.add(p.id);
    return p;
  };
  const handler = take(ps, (p) => A(p).handle + (p.id === featId ? 25 : 0) + (p.id === shooterId ? -100 : 0));
  const screenerRim = take(ps, (p) => A(p).rim + (A(p).big ? 20 : -30) + (p.id === shooterId ? -100 : 0));
  const stretch = take(ps, (p) => A(p).space + (A(p).big ? 15 : 0));
  const post = take(ps, (p) => A(p).rim + (A(p).big ? 25 : -40));
  const shooter = ps.includes(ps.find((x) => x.id === shooterId))
    ? ps.find((x) => x.id === shooterId)
    : take(ps, (p) => A(p).space + (A(p).primary === "SHOOTER" ? 30 : 0) + (p.id === featId ? 20 : 0), true);
  // slasher + second wing for off-ball actions (non-exclusive reads)
  const sorted = (fn) => ps.slice().sort((a, b) => fn(b) - fn(a) || bySlotPri(a, b));
  const slasher = sorted((p) => (A(p).primary === "SLASHER" ? 100 : 0) + A(p).rim * 0.1 + (p.id === shooterId ? -200 : 0))[0] || null;
  return { handler, screenerRim, stretch, post, shooter, slasher, all: ps, shooterId };
}

// ---- lineup composition (for archetype weighting) ----
function compOf(five, arch) {
  const c = { creator: 0, shooter: 0, rim: 0, stretch: 0, slasher: 0, big: 0, glass: 0 };
  for (const p of five) {
    const a = arch[p.id] || archOf(p);
    if (a.primary === "CREATOR") c.creator++;
    if (a.primary === "SHOOTER") c.shooter++;
    if (a.primary === "RIM") c.rim++;
    if (a.primary === "STRETCH") c.stretch++;
    if (a.primary === "SLASHER") c.slasher++;
    if (a.big) c.big++;
    if ((a.tags || []).includes("GLASS")) c.glass++;
  }
  c.perim = c.creator + c.shooter + c.slasher;
  c.interior = c.rim + c.big;
  return c;
}

// ---- weight model: base * archetype * coach * featured * event * history ----
function baseWeights() {
  return {
    H_PNR: 10, SIDE_PNR: 7, POP: 5, SLIP: 4, RESCREEN: 2,
    HORNS: 5, SPAIN: 4, FLOPPY: 5, HAMMER: 4, DELAY: 4.5, WEDGE: 4,
    POST_ENTRY: 8, POST_ISO: 4, HIGH_LOW: 3, DUCKIN: 3, POST_SPLIT: 3, INSIDE_OUT: 5,
    DRIVE: 9, KICK: 6, EXTRA: 4, SWING: 7, HANDOFF: 5, GIVE_GO: 4,
    PINDOWN: 5, FLARE: 4, CURL: 3, STAGGER: 2.5,
    BACKDOOR: 4, BASELINE_CUT: 3, CUT45: 3.5, PASS_CUT: 4, SCREEN_AWAY: 3, WEAK_EXCHANGE: 5,
    TOP_ISO: 3.5, WING_ISO: 3.5, MISMATCH: 2.5,
    SEAL: 3, HIGH_FLASH: 3.5, DUNKER_RELOC: 2.5,
    CORNER_RELOC: 3.5, WING_LIFT: 3, DRIFT: 3, DEEP_SPACE: 2.5,
    RIM_RUN: 2, TRAIL: 2.5,
  };
}
function weightFor(fam, ctx, comp, featArch) {
  let w = baseWeights()[fam] ?? 3;
  const { offCoach, defCoach, shot, coverage, scheme, adj } = ctx;
  const feat = featArch ? featArch.primary : null;
  // archetype tendencies (weighted, never exclusive)
  if (fam === "H_PNR" || fam === "SIDE_PNR" || fam === "RESCREEN") w *= 1 + 0.35 * comp.creator + 0.2 * comp.rim;
  if (fam === "HORNS" || fam === "SPAIN") w *= 1 + 0.3 * comp.creator + 0.3 * comp.rim + 0.15 * comp.big;
  if (fam === "FLOPPY" || fam === "HAMMER") w *= 1 + 0.45 * comp.shooter + 0.1 * comp.creator;
  if (fam === "DELAY") w *= 1 + 0.25 * comp.creator + 0.25 * comp.stretch + 0.15 * comp.perim;
  if (fam === "WEDGE") w *= 1 + 0.4 * comp.rim + 0.15 * comp.shooter;
  if (fam === "POP" || fam === "TRAIL") w *= 1 + 0.5 * comp.stretch + 0.15 * comp.creator;
  if (fam === "SLIP") w *= 1 + 0.25 * comp.rim + 0.15 * comp.slasher;
  if (fam === "POST_ENTRY" || fam === "POST_ISO" || fam === "HIGH_LOW" || fam === "DUCKIN" || fam === "SEAL") w *= 1 + 0.45 * comp.rim + 0.15 * comp.glass;
  if (fam === "POST_SPLIT" || fam === "INSIDE_OUT" || fam === "HIGH_FLASH") w *= 1 + 0.3 * comp.rim + 0.2 * comp.creator;
  if (fam === "PINDOWN" || fam === "FLARE" || fam === "STAGGER" || fam === "CORNER_RELOC" || fam === "WING_LIFT" || fam === "DRIFT" || fam === "DEEP_SPACE") w *= 1 + 0.45 * comp.shooter;
  if (fam === "BACKDOOR" || fam === "CUT45" || fam === "BASELINE_CUT" || fam === "GIVE_GO") w *= 1 + 0.35 * comp.slasher;
  if (fam === "DRIVE" || fam === "TOP_ISO" || fam === "WING_ISO") w *= 1 + 0.3 * comp.creator + 0.15 * comp.slasher;
  if (fam === "SWING" || fam === "EXTRA" || fam === "KICK" || fam === "WEAK_EXCHANGE" || fam === "PASS_CUT" || fam === "SCREEN_AWAY") w *= 1 + 0.12 * comp.perim;
  if (fam === "MISMATCH") w *= 1 + 0.2 * comp.creator + 0.2 * comp.rim;
  if (fam === "CURL") w *= 1 + 0.2 * comp.shooter + 0.15 * comp.slasher;
  if (fam === "HANDOFF") w *= 1 + 0.2 * comp.creator + 0.15 * comp.rim;
  // coaching (visual weights only — math untouched)
  if (offCoach === "bombs") {
    if (["DRIVE", "KICK", "EXTRA", "SWING", "POP", "FLARE", "PINDOWN", "STAGGER", "CORNER_RELOC", "WING_LIFT", "DRIFT", "DEEP_SPACE", "TRAIL", "HANDOFF", "FLOPPY", "HAMMER", "DELAY"].includes(fam)) w *= 1.6;
    else if (["POST_ENTRY", "POST_ISO", "HIGH_LOW", "DUCKIN", "SEAL", "WEDGE"].includes(fam)) w *= 0.55;
  } else if (offCoach === "paint") {
    if (["POST_ENTRY", "POST_ISO", "HIGH_LOW", "DUCKIN", "SEAL", "H_PNR", "SIDE_PNR", "SLIP", "CUT45", "BACKDOOR", "BASELINE_CUT", "HIGH_FLASH", "RIM_RUN", "HORNS", "SPAIN", "WEDGE"].includes(fam)) w *= 1.6;
    else if (["DEEP_SPACE", "STAGGER", "FLARE", "POP", "TRAIL", "FLOPPY", "HAMMER"].includes(fam)) w *= 0.6;
  }
  // defensive visual counters (never outcomes)
  if (defCoach === "perim") {
    if (["BACKDOOR", "SLIP", "CUT45", "BASELINE_CUT", "GIVE_GO", "DUCKIN", "SPAIN"].includes(fam)) w *= 1.7;
    else if (["POP", "FLARE", "DEEP_SPACE", "STAGGER", "FLOPPY"].includes(fam)) w *= 0.7;
  } else if (defCoach === "prop") {
    if (["KICK", "EXTRA", "SWING", "POP", "FLARE", "CORNER_RELOC", "WING_LIFT", "DRIFT", "DEEP_SPACE", "INSIDE_OUT", "TRAIL", "HAMMER", "FLOPPY", "DELAY"].includes(fam)) w *= 1.5;
    else if (["H_PNR", "DRIVE", "DUCKIN", "SEAL", "WEDGE"].includes(fam)) w *= 0.75;
  }
  // pick-and-roll coverage counters (visual only): switch springs slips/pops,
  // drop invites pops/trails, hedge invites slips/rolls, ice funnels drives.
  if (coverage === "switch") {
    if (["SLIP", "POP", "FLOPPY"].includes(fam)) w *= 1.5;
    else if (["RESCREEN", "DELAY"].includes(fam)) w *= 0.7;
  } else if (coverage === "drop") {
    if (["POP", "TRAIL", "DELAY", "HAMMER"].includes(fam)) w *= 1.4;
    else if (["SLIP", "DUCKIN"].includes(fam)) w *= 0.75;
  } else if (coverage === "hedge") {
    if (["SLIP", "ROLL_FINISH", "SPAIN", "HORNS"].includes(fam)) w *= 1.4;
  } else if (coverage === "ice") {
    if (["DRIVE", "WING_ISO", "HAMMER", "BASELINE_CUT"].includes(fam)) w *= 1.35;
    else if (["SIDE_PNR", "SPAIN"].includes(fam)) w *= 0.8;
  }
  // Phase 13C: base scheme bends the viz menu (visual only) — zones invite
  // perimeter families and blunt interior ones; switching invites mismatch
  // hunting and blunts the screen game.
  if (scheme === "zone23") {
    if (["PINDOWN", "FLARE", "STAGGER", "KICK", "EXTRA", "SWING", "POP", "CORNER_RELOC", "WING_LIFT", "DRIFT", "DEEP_SPACE", "FLOPPY", "HAMMER"].includes(fam)) w *= 1.4;
    else if (["POST_ENTRY", "POST_ISO", "HIGH_LOW", "DUCKIN", "SEAL", "WEDGE", "H_PNR", "SIDE_PNR", "SPAIN", "RIM_RUN"].includes(fam)) w *= 0.7;
  } else if (scheme === "switch") {
    if (["MISMATCH", "POST_ISO", "WING_ISO", "TOP_ISO"].includes(fam)) w *= 1.8;
    else if (["H_PNR", "SIDE_PNR", "SPAIN", "RESCREEN"].includes(fam)) w *= 0.75;
  }
  // Phase 14: HC exotic drawer bends the viz menu (visual only, same scale).
  // Loud arcade looks: blitz traps the ball, drop-deep packs, top-lock denies,
  // switch-all hunts, zone-131 floods the arc, box-and-1 shadows the star.
  if (adj === "BLITZ") {
    if (["SLIP", "POP", "KICK", "EXTRA"].includes(fam)) w *= 1.4;
    else if (["RESCREEN", "DELAY", "POST_ENTRY"].includes(fam)) w *= 0.75;
  } else if (adj === "DROP_DEEP") {
    if (["POP", "TRAIL", "DELAY", "HAMMER", "KICK"].includes(fam)) w *= 1.35;
    else if (["SLIP", "DUCKIN", "CUT45"].includes(fam)) w *= 0.8;
  } else if (adj === "TOP_LOCK") {
    if (["BACKDOOR", "CUT45", "SLIP", "DRIVE"].includes(fam)) w *= 1.4;
    else if (["POP", "FLARE", "STAGGER", "FLOPPY"].includes(fam)) w *= 0.75;
  } else if (adj === "SWITCH_ALL") {
    if (["MISMATCH", "POST_ISO", "SLIP", "POP"].includes(fam)) w *= 1.5;
    else if (["RESCREEN", "SPAIN", "HORNS"].includes(fam)) w *= 0.8;
  } else if (adj === "ZONE_131") {
    if (["KICK", "EXTRA", "SWING", "POP", "DRIFT", "TRAIL"].includes(fam)) w *= 1.4;
    else if (["POST_ENTRY", "H_PNR", "DRIVE", "DUCKIN"].includes(fam)) w *= 0.7;
  } else if (adj === "BOX_AND_1") {
    if (["KICK", "EXTRA", "SWING", "MISMATCH"].includes(fam)) w *= 1.35;
    else if (["H_PNR", "TOP_ISO", "WING_ISO"].includes(fam)) w *= 0.8;
  }
  // featured player archetype bends the menu
  if (feat === "CREATOR" && ["H_PNR", "SIDE_PNR", "DRIVE", "TOP_ISO", "WING_ISO", "HANDOFF", "MISMATCH", "HORNS", "SPAIN", "DELAY"].includes(fam)) w *= 1.8;
  if (feat === "SHOOTER" && ["PINDOWN", "FLARE", "STAGGER", "CORNER_RELOC", "WING_LIFT", "DRIFT", "DEEP_SPACE", "CURL", "POP", "FLOPPY", "HAMMER"].includes(fam)) w *= 1.8;
  if (feat === "RIM" && ["POST_ENTRY", "POST_ISO", "HIGH_LOW", "SEAL", "DUCKIN", "H_PNR", "SIDE_PNR", "RIM_RUN", "HIGH_FLASH", "HORNS", "SPAIN", "WEDGE"].includes(fam)) w *= 2.4;
  if (feat === "RIM" && ["POP", "FLARE", "DEEP_SPACE", "STAGGER", "PINDOWN", "CORNER_RELOC", "DRIFT", "FLOPPY", "HAMMER"].includes(fam)) w *= 0.6;
  if (feat === "STRETCH" && ["POP", "TRAIL", "HIGH_FLASH", "SWING", "EXTRA", "HORNS", "DELAY"].includes(fam)) w *= 1.8;
  if (feat === "SLASHER" && ["BACKDOOR", "CUT45", "BASELINE_CUT", "GIVE_GO", "HANDOFF", "DRIVE", "CURL", "HAMMER"].includes(fam)) w *= 1.8;
  // authoritative event compatibility (endings must be plausible)
  if (shot.isThree) {
    if (["KICK", "EXTRA", "SWING", "POP", "FLARE", "PINDOWN", "STAGGER", "CORNER_RELOC", "WING_LIFT", "DRIFT", "DEEP_SPACE", "TRAIL", "INSIDE_OUT", "HANDOFF", "SCREEN_AWAY", "WEAK_EXCHANGE", "FLOPPY", "HAMMER", "DELAY"].includes(fam)) w *= 1.7;
    else if (["POST_ENTRY", "POST_ISO", "HIGH_LOW", "DUCKIN", "SEAL", "RIM_RUN", "WEDGE", "HORNS", "SPAIN"].includes(fam)) w *= 0.35;
  } else if (shot.isRim) {
    if (["H_PNR", "SIDE_PNR", "SLIP", "RESCREEN", "POST_ENTRY", "HIGH_LOW", "DUCKIN", "SEAL", "DRIVE", "CUT45", "BACKDOOR", "BASELINE_CUT", "GIVE_GO", "CURL", "HIGH_FLASH", "RIM_RUN", "HORNS", "SPAIN", "WEDGE"].includes(fam)) w *= 1.7;
    else if (["POP", "FLARE", "DEEP_SPACE", "STAGGER", "PINDOWN", "FLOPPY", "HAMMER"].includes(fam)) w *= 0.45;
  }
  // team menu identity (soft: bends, never bans)
  if (ctx.menu) w *= menuWeight(fam, ctx.menu);
  // Phase 13B: sim-authored creation boosts the matching viz families
  // (soft — bends, never bans; absent without a creation tag).
  if (ctx.creation) {
    const set = CREATION_FAMS[ctx.creation];
    if (set) w *= set.includes(fam) ? 1.6 : 0.85;
  }
  // history repetition penalty (soft, never a ban)
  const hist = ctx.hist || [];
  const recent2 = hist.slice(-2), recent5 = hist.slice(-5);
  if (recent2.includes(fam)) w *= 0.22;
  else if (recent5.includes(fam)) w *= 0.5;
  return Math.max(w, 0.05);
}
function wpickFam(cands, weights, r) {
  let s = 0;
  for (const w of weights) s += w;
  let x = r * s;
  for (let i = 0; i < cands.length; i++) { x -= weights[i]; if (x <= 0) return cands[i]; }
  return cands[cands.length - 1];
}

// ---- action builders: each returns { beats, holder, involved } or null ----
function mv(id, to, delay) { return { id, to, delay }; }
function beat(moves, pass) { return { moves, pass: pass || null }; }

const Z = {
  top: "TOP", slotL: "LEFT_SLOT", slotR: "RIGHT_SLOT", wingL: "LEFT_WING", wingR: "RIGHT_WING",
  corL: "LEFT_CORNER", corR: "RIGHT_CORNER", elL: "LEFT_ELBOW", elR: "RIGHT_ELBOW",
  lowL: "LEFT_LOW_POST", lowR: "RIGHT_LOW_POST", high: "HIGH_POST", paint: "PAINT",
  ft: "FT_LINE", midL: "LEFT_MID", midR: "RIGHT_MID", baseL: "LEFT_BASELINE", baseR: "RIGHT_BASELINE",
  dunkL: "LEFT_DUNKER", dunkR: "RIGHT_DUNKER",
};

function need(ids) { return ids.every(Boolean); }

const BUILDERS = {
  H_PNR(R, holder) {
    if (!need([R.handler, R.screenerRim])) return null;
    const sc = R.screenerRim, h = R.handler;
    return {
      beats: [
        beat([mv(sc.id, Z.elR, 0), mv(h.id, Z.top, 0)]),
        beat([mv(h.id, Z.slotL, 80), mv(sc.id, Z.paint, 120)]),
      ], holder, involved: [h.id, sc.id],
    };
  },
  SIDE_PNR(R, holder) {
    if (!need([R.handler, R.screenerRim])) return null;
    return {
      beats: [beat([mv(R.screenerRim.id, Z.elL, 0), mv(R.handler.id, Z.wingR, 0)]),
        beat([mv(R.handler.id, Z.midR, 90), mv(R.screenerRim.id, Z.lowR, 130)])],
      holder, involved: [R.handler.id, R.screenerRim.id],
    };
  },
  POP(R, holder) {
    if (!need([R.handler, R.stretch])) return null;
    return {
      beats: [beat([mv(R.stretch.id, Z.elR, 0), mv(R.handler.id, Z.top, 0)]),
        beat([mv(R.handler.id, Z.slotR, 90), mv(R.stretch.id, Z.slotL, 130)])],
      holder, involved: [R.handler.id, R.stretch.id],
    };
  },
  SLIP(R, holder) {
    if (!need([R.handler, R.screenerRim])) return null;
    return {
      beats: [beat([mv(R.screenerRim.id, Z.high, 0)]),
        beat([mv(R.handler.id, Z.slotR, 60), mv(R.screenerRim.id, Z.paint, 60)])],
      holder, involved: [R.handler.id, R.screenerRim.id],
    };
  },
  RESCREEN(R, holder) {
    if (!need([R.handler, R.screenerRim])) return null;
    return {
      beats: [beat([mv(R.screenerRim.id, Z.elR, 0), mv(R.handler.id, Z.top, 0)]),
        beat([mv(R.handler.id, Z.slotL, 80)]),
        beat([mv(R.screenerRim.id, Z.elL, 60), mv(R.handler.id, Z.slotR, 100)])],
      holder, involved: [R.handler.id, R.screenerRim.id],
    };
  },
  HORNS(R, holder) {
    // Two bigs at the elbows, handler up top — pick a side visually.
    const big2 = (R.post && R.post.id !== R.screenerRim?.id) ? R.post : R.stretch;
    if (!need([R.handler, R.screenerRim, big2])) return null;
    if (R.screenerRim.id === big2.id) return null;
    return {
      beats: [beat([mv(R.screenerRim.id, Z.elR, 0), mv(big2.id, Z.elL, 0), mv(R.handler.id, Z.top, 0)]),
        beat([mv(R.handler.id, Z.slotR, 90), mv(R.screenerRim.id, Z.lowR, 120)])],
      holder, involved: [R.handler.id, R.screenerRim.id, big2.id],
    };
  },
  SPAIN(R, holder) {
    // Classic PNR + back-screen on the roller: needs handler + roller + screener.
    const back = R.slasher || R.stretch;
    if (!need([R.handler, R.screenerRim, back])) return null;
    if (back.id === R.handler.id || back.id === R.screenerRim.id) return null;
    return {
      beats: [beat([mv(R.screenerRim.id, Z.elR, 0), mv(R.handler.id, Z.top, 0), mv(back.id, Z.wingL, 20)]),
        beat([mv(R.handler.id, Z.slotL, 90), mv(back.id, Z.high, 110), mv(R.screenerRim.id, Z.paint, 130)])],
      holder, involved: [R.handler.id, R.screenerRim.id, back.id],
    };
  },
  FLOPPY(R, holder) {
    // Shooter sprints baseline-to-baseline through two screens, catches on the wing.
    const bigs = R.all.filter((p) => p.slot === "PF" || p.slot === "C").slice(0, 2);
    const runner = (R.shooter && R.shooter.id !== holder) ? R.shooter : R.slasher;
    if (!bigs.length || !runner) return null;
    return {
      beats: [beat([mv(bigs[0].id, Z.baseR, 0), mv((bigs[1] || bigs[0]).id, Z.baseL, 0), mv(runner.id, Z.corR, 20)]),
        beat([mv(runner.id, Z.wingL, 95)])],
      holder, involved: [runner.id, bigs[0].id],
    };
  },
  HAMMER(R, holder) {
    // Baseline drive + weak-corner drift: handler to the paint, shooter to the corner.
    const d = R.handler || R.slasher;
    const spot = R.all.find((p) => p.id !== holder && p.slot !== "C" && p.slot !== "PF" && p.id !== (d && d.id));
    if (!d || !spot) return null;
    return {
      beats: [beat([mv(d.id, Z.high, 0), mv(spot.id, Z.wingL, 20)]),
        beat([mv(d.id, Z.paint, 90), mv(spot.id, Z.corL, 110)])],
      holder: d.id, involved: [d.id, spot.id],
    };
  },
  DELAY(R, holder) {
    // 5-out delay: big catches at the top, handler comes for the handoff.
    const big = R.post || R.stretch || R.screenerRim;
    if (!need([big, R.handler]) || big.id === R.handler.id) return null;
    return {
      beats: [beat([mv(big.id, Z.top, 0), mv(R.handler.id, Z.wingR, 20)]),
        beat([mv(R.handler.id, Z.top, 90)], { from: big.id, to: R.handler.id })],
      holder: R.handler.id, involved: [big.id, R.handler.id],
    };
  },
  WEDGE(R, holder) {
    // Wedge/box look: two bigs wedge low, shooter works over the top.
    const bigs = R.all.filter((p) => p.slot === "PF" || p.slot === "C").slice(0, 2);
    const over = R.all.find((p) => p.id !== holder && p.slot !== "C" && p.slot !== "PF");
    if (bigs.length < 1 || !over) return null;
    return {
      beats: [beat([mv(bigs[0].id, Z.lowR, 0), mv((bigs[1] || bigs[0]).id, Z.lowL, 0), mv(over.id, Z.top, 20)]),
        beat([mv(over.id, Z.elL, 90)])],
      holder, involved: [bigs[0].id, over.id],
    };
  },
  POST_ENTRY(R, holder) {
    if (!need([R.post, R.handler])) return null;
    const entryFrom = holder && holder !== R.post.id ? holder : R.handler.id;
    return {
      beats: [beat([mv(R.post.id, Z.lowR, 0)]),
        beat([mv(R.post.id, Z.lowR, 40)], { from: entryFrom, to: R.post.id })],
      holder: R.post.id, involved: [R.post.id, entryFrom],
    };
  },
  POST_ISO(R, holder) {
    if (!need([R.post])) return null;
    const mates = R.all.filter((p) => p.id !== R.post.id).slice(0, 3);
    const spots = [Z.corL, Z.wingR, Z.top];
    return {
      beats: [beat([mv(R.post.id, Z.lowL, 0), ...mates.map((m, i) => mv(m.id, spots[i % 3], 60 + i * 40))])],
      holder, involved: [R.post.id],
    };
  },
  HIGH_LOW(R, holder) {
    const bigs = R.all.filter((p) => p.id !== R.shooterId && (p.slot === "C" || p.slot === "PF"));
    if (bigs.length < 2 || !R.handler) return null;
    const [hi, lo] = bigs.slice(0, 2);
    return {
      beats: [beat([mv(hi.id, Z.high, 0), mv(lo.id, Z.lowR, 40)]),
        beat([], { from: R.handler.id, to: hi.id })],
      holder: hi.id, involved: [hi.id, lo.id, R.handler.id],
    };
  },
  DUCKIN(R, holder) {
    if (!need([R.post, R.handler])) return null;
    return {
      beats: [beat([mv(R.post.id, Z.elL, 0)]),
        beat([mv(R.post.id, Z.lowL, 90)])],
      holder, involved: [R.post.id],
    };
  },
  POST_SPLIT(R, holder) {
    if (!need([R.post])) return null;
    const wings = R.all.filter((p) => p.id !== R.post.id && !((p.slot === "C" || p.slot === "PF"))).slice(0, 2);
    if (wings.length < 2) return null;
    return {
      beats: [beat([mv(wings[0].id, Z.high, 0), mv(wings[1].id, Z.corR, 70)]),
        beat([mv(wings[0].id, Z.corL, 80), mv(wings[1].id, Z.wingL, 110)])],
      holder, involved: [R.post.id, wings[0].id, wings[1].id],
    };
  },
  INSIDE_OUT(R, holder) {
    if (!need([R.post])) return null;
    const kickTo = R.all.find((p) => p.id !== R.shooterId && p.id !== R.post.id && p.slot !== "C" && p.slot !== "PF") || R.handler;
    if (!kickTo || kickTo.id === R.shooterId) return null;
    if (!kickTo) return null;
    return {
      beats: [beat([mv(R.post.id, Z.lowR, 0)]),
        beat([mv(kickTo.id, Z.wingL, 60)], { from: R.post.id, to: kickTo.id })],
      holder: kickTo.id, involved: [R.post.id, kickTo.id],
    };
  },
  DRIVE(R, holder) {
    const d = R.handler || R.slasher;
    if (!d) return null;
    return {
      beats: [beat([mv(d.id, Z.high, 0)]),
        beat([mv(d.id, Z.paint, 80)])],
      holder: d.id, involved: [d.id],
    };
  },
  KICK(R, holder) {
    const out = R.all.find((p) => p.id !== holder && p.id !== R.shooterId && (p.slot === "SG" || p.slot === "SF" || p.slot === "PG")) || R.all.find((p) => p.id !== holder && p.id !== R.shooterId);
    if (!holder || !out) return null;
    return {
      beats: [beat([mv(out.id, Z.corR, 0)], { from: holder, to: out.id })],
      holder: out.id, involved: [holder, out.id],
    };
  },
  EXTRA(R, holder) {
    const mates = R.all.filter((p) => p.id !== holder && p.id !== R.shooterId && p.slot !== "C" && p.slot !== "PF").slice(0, 2);
    if (!holder || mates.length < 2) return null;
    return {
      beats: [beat([], { from: holder, to: mates[0].id }),
        beat([mv(mates[1].id, Z.wingL, 40)], { from: mates[0].id, to: mates[1].id })],
      holder: mates[1].id, involved: [holder, mates[0].id, mates[1].id],
    };
  },
  SWING(R, holder) {
    const wings = R.all.filter((p) => p.id !== holder && p.id !== R.shooterId).slice(0, 2);
    if (!holder || wings.length < 2) return null;
    return {
      beats: [beat([mv(wings[0].id, Z.wingR, 0)], { from: holder, to: wings[0].id }),
        beat([mv(wings[1].id, Z.wingL, 50)], { from: wings[0].id, to: wings[1].id })],
      holder: wings[1].id, involved: [holder, wings[0].id, wings[1].id],
    };
  },
  HANDOFF(R, holder) {
    const h = R.handler, s = R.screenerRim || R.post;
    if (!need([h, s]) || h.id === s.id) return null;
    return {
      beats: [beat([mv(h.id, Z.elR, 0), mv(s.id, Z.high, 30)]),
        beat([mv(s.id, Z.slotR, 70)], { from: h.id, to: s.id })],
      holder: s.id, involved: [h.id, s.id],
    };
  },
  GIVE_GO(R, holder) {
    const mates = R.all.filter((p) => p.id !== holder && p.id !== R.shooterId).slice(0, 1);
    if (!holder || !mates.length) return null;
    return {
      beats: [beat([], { from: holder, to: mates[0].id }),
        beat([mv(holder, Z.paint, 70)])],
      holder: mates[0].id, involved: [holder, mates[0].id],
    };
  },
  PINDOWN(R, holder) {
    const screeners = R.all.filter((p) => p.slot === "PF" || p.slot === "C").slice(0, 1);
    const runners = R.all.filter((p) => p.id !== holder && (p.slot === "SG" || p.slot === "SF" || p.slot === "PG")).slice(0, 1);
    if (!screeners.length || !runners.length) return null;
    return {
      beats: [beat([mv(screeners[0].id, Z.baseR, 0), mv(runners[0].id, Z.corR, 20)]),
        beat([mv(runners[0].id, Z.wingR, 90)])],
      holder, involved: [screeners[0].id, runners[0].id],
    };
  },
  FLARE(R, holder) {
    const runners = R.all.filter((p) => p.id !== holder && p.slot !== "C" && p.slot !== "PF").slice(0, 1);
    const screeners = R.all.filter((p) => (p.slot === "PF" || p.slot === "C") && p.id !== holder).slice(0, 1);
    if (!runners.length || !screeners.length) return null;
    return {
      beats: [beat([mv(screeners[0].id, Z.elL, 0), mv(runners[0].id, Z.corL, 20)]),
        beat([mv(runners[0].id, Z.wingL, 90)])],
      holder, involved: [screeners[0].id, runners[0].id],
    };
  },
  CURL(R, holder) {
    const runners = R.all.filter((p) => p.id !== holder && p.slot !== "C" && p.slot !== "PF").slice(0, 1);
    if (!runners.length) return null;
    return {
      beats: [beat([mv(runners[0].id, Z.wingR, 0)]),
        beat([mv(runners[0].id, Z.high, 80)])],
      holder, involved: [runners[0].id],
    };
  },
  STAGGER(R, holder) {
    const bigs = R.all.filter((p) => p.slot === "PF" || p.slot === "C").slice(0, 2);
    const runners = R.all.filter((p) => p.id !== holder && p.slot !== "C" && p.slot !== "PF").slice(0, 1);
    if (bigs.length < 1 || !runners.length) return null;
    return {
      beats: [beat([mv(bigs[0].id, Z.elR, 0), mv(runners[0].id, Z.corR, 20)]),
        beat([mv((bigs[1] || bigs[0]).id, Z.elL, 70), mv(runners[0].id, Z.wingL, 100)])],
      holder, involved: [runners[0].id],
    };
  },
  BACKDOOR(R, holder) {
    const cutters = R.all.filter((p) => p.id !== holder && p.slot !== "C" && p.slot !== "PF").slice(0, 1);
    if (!cutters.length) return null;
    return {
      beats: [beat([mv(cutters[0].id, Z.wingR, 0)]),
        beat([mv(cutters[0].id, Z.paint, 80)])],
      holder, involved: [cutters[0].id],
    };
  },
  BASELINE_CUT(R, holder) {
    const cutters = R.all.filter((p) => p.id !== holder).slice(0, 1);
    if (!cutters.length) return null;
    return {
      beats: [beat([mv(cutters[0].id, Z.corL, 0)]),
        beat([mv(cutters[0].id, Z.corR, 90)])],
      holder, involved: [cutters[0].id],
    };
  },
  CUT45(R, holder) {
    const cutters = R.all.filter((p) => p.id !== holder && p.slot !== "C").slice(0, 1);
    if (!cutters.length) return null;
    return {
      beats: [beat([mv(cutters[0].id, Z.wingL, 0)]),
        beat([mv(cutters[0].id, Z.paint, 85)])],
      holder, involved: [cutters[0].id],
    };
  },
  PASS_CUT(R, holder) {
    const mates = R.all.filter((p) => p.id !== holder && p.id !== R.shooterId).slice(0, 1);
    if (!holder || !mates.length) return null;
    return {
      beats: [beat([], { from: holder, to: mates[0].id }),
        beat([mv(holder, Z.paint, 70)])],
      holder: mates[0].id, involved: [holder, mates[0].id],
    };
  },
  SCREEN_AWAY(R, holder) {
    const mates = R.all.filter((p) => p.id !== holder && p.id !== R.shooterId).slice(0, 2);
    if (!holder || mates.length < 2) return null;
    return {
      beats: [beat([], { from: holder, to: mates[0].id }),
        beat([mv(holder, Z.elL, 60), mv(mates[1].id, Z.wingR, 80)])],
      holder: mates[0].id, involved: [holder, mates[0].id, mates[1].id],
    };
  },
  WEAK_EXCHANGE(R, holder) {
    const weak = R.all.filter((p) => p.id !== holder).slice(0, 2);
    if (weak.length < 2) return null;
    return {
      beats: [beat([mv(weak[0].id, Z.wingL, 0), mv(weak[1].id, Z.wingR, 0)]),
        beat([mv(weak[0].id, Z.wingR, 80), mv(weak[1].id, Z.wingL, 80)])],
      holder, involved: [weak[0].id, weak[1].id],
    };
  },
  TOP_ISO(R, holder) {
    const iso = R.handler;
    if (!iso) return null;
    const mates = R.all.filter((p) => p.id !== iso.id).slice(0, 3);
    return {
      beats: [beat([mv(iso.id, Z.top, 0), ...mates.map((m, i) => mv(m.id, [Z.corL, Z.corR, Z.wingR][i % 3], 60))])],
      holder: iso.id, involved: [iso.id],
    };
  },
  WING_ISO(R, holder) {
    const iso = R.handler || R.slasher;
    if (!iso) return null;
    return {
      beats: [beat([mv(iso.id, Z.wingR, 0)])],
      holder: iso.id, involved: [iso.id],
    };
  },
  MISMATCH(R, holder) {
    const t = R.post || R.handler;
    if (!t) return null;
    return {
      beats: [beat([mv(t.id, Z.midR, 0)]), beat([mv(t.id, Z.lowR, 80)])],
      holder: t.id, involved: [t.id],
    };
  },
  SEAL(R, holder) {
    if (!R.post) return null;
    return { beats: [beat([mv(R.post.id, Z.lowR, 0)])], holder, involved: [R.post.id] };
  },
  HIGH_FLASH(R, holder) {
    const bigs = R.all.filter((p) => p.slot === "PF" || p.slot === "C").slice(0, 1);
    if (!bigs.length) return null;
    return { beats: [beat([mv(bigs[0].id, Z.high, 0)])], holder, involved: [bigs[0].id] };
  },
  DUNKER_RELOC(R, holder) {
    const bigs = R.all.filter((p) => p.slot === "PF" || p.slot === "C").slice(0, 1);
    if (!bigs.length) return null;
    return {
      beats: [beat([mv(bigs[0].id, Z.dunkL, 0)]), beat([mv(bigs[0].id, Z.dunkR, 85)])],
      holder, involved: [bigs[0].id],
    };
  },
  CORNER_RELOC(R, holder) {
    const run = R.all.filter((p) => p.id !== holder && p.slot !== "C" && p.slot !== "PF").slice(0, 1);
    if (!run.length) return null;
    return { beats: [beat([mv(run[0].id, Z.corR, 0)]), beat([mv(run[0].id, Z.corL, 85)])], holder, involved: [run[0].id] };
  },
  WING_LIFT(R, holder) {
    const run = R.all.filter((p) => p.id !== holder && p.slot !== "C" && p.slot !== "PF").slice(0, 1);
    if (!run.length) return null;
    return { beats: [beat([mv(run[0].id, Z.corL, 0)]), beat([mv(run[0].id, Z.wingL, 85)])], holder, involved: [run[0].id] };
  },
  DRIFT(R, holder) {
    const run = R.all.filter((p) => p.id !== holder && p.slot !== "C" && p.slot !== "PF").slice(0, 1);
    if (!run.length) return null;
    return { beats: [beat([mv(run[0].id, Z.wingR, 0)]), beat([mv(run[0].id, Z.corR, 85)])], holder, involved: [run[0].id] };
  },
  DEEP_SPACE(R, holder) {
    const run = R.all.filter((p) => p.id !== holder && p.slot !== "C" && p.slot !== "PF").slice(0, 1);
    if (!run.length) return null;
    return { beats: [beat([mv(run[0].id, Z.top, 60)])], holder, involved: [run[0].id] };
  },
  RIM_RUN(R, holder) {
    if (!R.post) return null;
    return { beats: [beat([mv(R.post.id, Z.paint, 0)])], holder, involved: [R.post.id] };
  },
  TRAIL(R, holder) {
    if (!R.stretch) return null;
    return { beats: [beat([mv(R.stretch.id, Z.top, 40)])], holder, involved: [R.stretch.id] };
  },
};

// Finishers appended at delivery (shooter-relative, holder-aware).
function finishBeats(kind, R, holder, shooterId, attackLeft) {
  void attackLeft;
  const sh = shooterId;
  if (!sh) return { beats: [], holder };
  if (kind === "ROLL_FINISH") {
    const roller = R.screenerRim && R.screenerRim.id !== sh ? R.screenerRim.id : null;
    if (roller) return { beats: [beat([mv(roller, Z.paint, 60)], { from: holder, to: sh })], holder: sh };
    return { beats: [beat([], { from: holder, to: sh })], holder: sh };
  }
  if (kind === "DUMP_FINISH") {
    const big = (R.post && R.post.id !== sh) ? R.post.id : null;
    if (big) return { beats: [beat([mv(big, Z.paint, 50)], { from: holder, to: sh })], holder: sh };
    return { beats: [beat([], { from: holder, to: sh })], holder: sh };
  }
  // CUT_FINISH: cutter is the shooter — run him to the rim then receive.
  return { beats: [beat([mv(sh, Z.paint, 70)]), beat([], { from: holder, to: sh })], holder: sh };
}

// ---- main planner ----
export function planPossession(ctx) {
  const five = ctx.five || [];
  const arch = ctx.archById || {};
  const seq = ctx.seq | 0;
  // Phase 15: plays build through the Head Coach. The staff object (offense
  // HC) is the primary source for menu + philosophy; explicit ctx fields
  // still override (tests, situational calls) and the team hash is the last
  // resort. Defense-side fields stay explicit (adapter threads the D HC).
  const staff = ctx.staff || null;
  const offCoach = ctx.offCoach || offPhilOf(staff) || "balanced";
  const defCoach = ctx.defCoach || "balanced";
  const hist = ctx.hist || [];
  const shooterId = ctx.shooterId || null;
  const shot = ctx.shot || { isThree: false, isRim: false, isTwo: true };
  const assistId = ctx.assistId || null;
  const hasAssist = !!assistId;
  const featId = ctx.featId || null;
  const menu = ctx.menu || (staff && staff.menu) || (ctx.teamAbbr ? menuForTeam(ctx.teamAbbr) : null);
  const coverage = ctx.coverage || (ctx.defAbbr ? coverageForTeam(ctx.defAbbr) : null);
  const scheme = ctx.scheme || (ctx.defAbbr ? schemeForTeam(ctx.defAbbr) : "man");
  const adj = ctx.adj || null;
  const hcStyle = (staff && staff.style) || null;
  const R = pickRoles(five, arch, featId, shooterId);
  const comp = compOf(five, arch);
  const featArch = featId && arch[featId] ? arch[featId] : null;
  let holder = ctx.holderId || (R.handler && R.handler.id) || (five[0] && five[0].id) || null;

  const wctx = { offCoach, defCoach, shot, hist, menu, coverage, creation: ctx.creation || null, scheme, adj };
  const famCands = Object.keys(BUILDERS);
  const wts = famCands.map((f) => weightFor(f, wctx, comp, featArch));
  // Eligibility pre-filter: builders returning null are ineligible.
  const elig = [];
  const eligW = [];
  const builtCache = new Map();
  famCands.forEach((f, i) => {
    const b = BUILDERS[f](R, holder);
    if (b) { elig.push(f); eligW.push(wts[i]); builtCache.set(f, b); }
  });
  if (!elig.length) return { items: [], plan: { families: [], reason: "no-eligible" } };
  const r1 = h01(seq * 131 + 17);
  const primary = wpickFam(elig, eligW, r1);
  let cur = builtCache.get(primary);
  const beats = [];
  const families = [primary];
  const involved = new Set(cur.involved || []);
  holder = cur.holder || holder;
  for (const b of cur.beats) beats.push(normalizeBeat(b, ctx.speed));

  // Response / counter branch (lightweight visual): extended perimeter D can
  // spring a backdoor/slip/cut; packed paint can spring kick/swing/relocation.
  // Budget: total pre-delivery beats stay <= 4 (response/secondary built
  // first, kept only when they fit). Compact (post-inbound) tails skip both:
  // the inbound opener already runs ~6 items, so those tails stay primary +
  // delivery and the whole possession still drains inside the watch gate.
  const r2 = h01(seq * 137 + 71);
  let response = null;
  if (!ctx.compact && beats.length < 4 && r2 < 0.5) {
    if (defCoach === "perim" && ["SWING", "EXTRA", "PINDOWN", "FLARE", "POP", "HANDOFF", "FLOPPY"].includes(primary)) {
      response = ["BACKDOOR", "SLIP", "CUT45", "GIVE_GO"][Math.floor(h01(seq * 149 + 3) * 4) % 4];
    } else if (defCoach === "prop" && ["POST_ENTRY", "H_PNR", "DRIVE", "DUCKIN", "SEAL", "WEDGE"].includes(primary)) {
      response = ["KICK", "EXTRA", "SWING", "CORNER_RELOC"][Math.floor(h01(seq * 149 + 5) * 4) % 4];
    } else if (coverage === "switch" && ["H_PNR", "SIDE_PNR", "HORNS", "SPAIN"].includes(primary)) {
      response = ["SLIP", "POP"][Math.floor(h01(seq * 149 + 9) * 2) % 2];
    } else if (coverage === "drop" && ["H_PNR", "SPAIN", "HORNS"].includes(primary)) {
      response = ["POP", "TRAIL"][Math.floor(h01(seq * 149 + 11) * 2) % 2];
    } else if (scheme === "zone23" && ["POST_ENTRY", "H_PNR", "DRIVE", "DUCKIN", "SEAL", "WEDGE"].includes(primary)) {
      response = ["KICK", "EXTRA", "SWING", "CORNER_RELOC"][Math.floor(h01(seq * 149 + 13) * 4) % 4];
    } else if (scheme === "switch" && ["H_PNR", "SIDE_PNR", "HORNS", "SPAIN"].includes(primary)) {
      response = ["MISMATCH", "SLIP", "POP"][Math.floor(h01(seq * 149 + 15) * 3) % 3];
    } else if (adj === "BLITZ" && ["H_PNR", "SIDE_PNR", "HORNS", "SPAIN"].includes(primary)) {
      response = ["SLIP", "POP"][Math.floor(h01(seq * 149 + 17) * 2) % 2];
    } else if (adj === "DROP_DEEP" && ["H_PNR", "SPAIN", "HORNS"].includes(primary)) {
      response = ["POP", "TRAIL"][Math.floor(h01(seq * 149 + 19) * 2) % 2];
    } else if (adj === "TOP_LOCK" && ["SWING", "EXTRA", "PINDOWN", "HANDOFF", "FLOPPY"].includes(primary)) {
      response = ["BACKDOOR", "CUT45"][Math.floor(h01(seq * 149 + 21) * 2) % 2];
    } else if (adj === "ZONE_131" && ["POST_ENTRY", "H_PNR", "DRIVE"].includes(primary)) {
      response = ["KICK", "EXTRA"][Math.floor(h01(seq * 149 + 23) * 2) % 2];
    } else if (adj === "SWITCH_ALL" && ["H_PNR", "SIDE_PNR", "HORNS", "SPAIN"].includes(primary)) {
      response = ["MISMATCH", "SLIP"][Math.floor(h01(seq * 149 + 25) * 2) % 2];
    }
  }
  if (response && BUILDERS[response]) {
    const rb = BUILDERS[response](R, holder);
    if (rb && beats.length + rb.beats.length <= 4) {
      holder = rb.holder || holder;
      for (const p of rb.involved || []) involved.add(p);
      for (const b of rb.beats) beats.push(normalizeBeat(b, ctx.speed));
      families.push(response);
    }
  }

  // Secondary action from compatibility (bounded: skipped at speed, skipped
  // after inbound openers; kept only when the total pre-delivery beats stay
  // <= 4 so a full possession drains inside the watch gate at 1x).
  const speed = ctx.speed || 1;
  const allowSecondary = !ctx.compact && speed < 3.5 && beats.length < 4;
  if (allowSecondary) {
    const opts = (COMPAT[primary] || []).filter((k) => !FINISH.has(k) && BUILDERS[k]);
    if (opts.length) {
      const ow = opts.map((k) => weightFor(k, wctx, comp, featArch));
      const r3 = h01(seq * 167 + 29);
      if (r3 < 0.5) {
        const second = wpickFam(opts, ow, h01(seq * 173 + 41));
        const sb = BUILDERS[second](R, holder);
        if (sb && families.length < 3 && beats.length + sb.beats.length <= 4) {
          holder = sb.holder || holder;
          for (const p of sb.involved || []) involved.add(p);
          for (const b of sb.beats) beats.push(normalizeBeat(b, ctx.speed));
          families.push(second);
        }
      }
    }
  }

  // Delivery: route the ball to the authoritative shooter compatibly.
  // With a real assist, the FINAL pass is always the genuine assist pair
  // (assister -> shooter); the ball is first routed to the assister when
  // intermediate actions moved it elsewhere. Without an assist the shooter
  // gathers (never an obvious assist pass).
  let delivery = "GATHER";
  if (shooterId && holder !== shooterId) {
    if (hasAssist && assistId) {
      if (holder !== assistId) {
        beats.push(normalizeBeat(beat([], { from: holder, to: assistId }), ctx.speed));
        involved.add(assistId);
        holder = assistId;
      }
      if (shot.isRim && R.screenerRim && R.screenerRim.id !== shooterId) {
        beats.push(normalizeBeat(beat([mv(R.screenerRim.id, Z.paint, 60)], { from: assistId, to: shooterId }), ctx.speed));
        involved.add(R.screenerRim.id);
        holder = shooterId;
        delivery = "ROLL_RECEIVE";
      } else if (!shot.isThree && !shot.isRim && !ctx.compact && h01(seq * 191 + 67) < 0.4) {
        beats.push(normalizeBeat(beat([mv(shooterId, Z.paint, 70)]), ctx.speed));
        beats.push(normalizeBeat(beat([], { from: assistId, to: shooterId }), ctx.speed));
        holder = shooterId;
        delivery = "CUT_RECEIVE";
      } else {
        beats.push(normalizeBeat(beat([], { from: assistId, to: shooterId }), ctx.speed));
        holder = shooterId;
        delivery = shot.isThree ? "KICKOUT_CATCH" : "RECEIVE";
      }
    } else if (hasAssist) {
      // Plausible final pass: prefer finisher kinds compatible with the shot.
      const fin = shot.isRim ? "ROLL_FINISH" : shot.isThree ? null : (h01(seq * 191 + 67) < 0.4 ? "CUT_FINISH" : null);
      if (fin) {
        const fb = finishBeats(fin, R, holder, shooterId);
        for (const b of fb.beats) beats.push(normalizeBeat(b, ctx.speed));
        holder = fb.holder;
        delivery = fin === "ROLL_FINISH" ? "ROLL_RECEIVE" : "CUT_RECEIVE";
      } else {
        beats.push(normalizeBeat(beat([], { from: holder, to: shooterId }), ctx.speed));
        holder = shooterId;
        delivery = shot.isThree ? "KICKOUT_CATCH" : "RECEIVE";
      }
    } else {
      // No assist: shooter gathers (never an obvious assist pass).
      beats.push(normalizeBeat(beat([mv(shooterId, shot.isRim ? Z.paint : Z.wingR, 60)]), ctx.speed));
      delivery = shot.isRim ? "DRIVE_GATHER" : "GATHER";
      holder = shooterId;
    }
  } else if (shooterId) {
    if (hasAssist && assistId && assistId !== shooterId) {
      // Tip-off edge: the ball starts with the shooter, but the sim credits
      // an assist — pitch it out and get it back (give-and-go shape) so the
      // genuine pair still stages visibly instead of vanishing.
      beats.push(normalizeBeat(beat([], { from: shooterId, to: assistId }), ctx.speed));
      beats.push(normalizeBeat(beat([], { from: assistId, to: shooterId }), ctx.speed));
      involved.add(assistId);
      holder = shooterId;
      delivery = "GIVE_AND_GO_BACK";
    } else {
      delivery = "SELF_CREATE";
    }
  }

  return {
    items: beats,
    plan: {
      entry: ctx.entry || "HALFCOURT", primary, response, secondary: families[2] || null,
      tertiary: families[3] || null, delivery, families: families.slice(),
      holder, involved: [...involved], shooterId, hasAssist,
      shot: { ...shot }, offCoach, defCoach, feat: featArch ? featArch.primary : null,
      histTail: hist.slice(-5), menu: menu ? menu.style : null, coverage: coverage || null,
      creation: ctx.creation || null, adj: adj || null, scheme: scheme || null, hc: hcStyle,
    },
  };
}

function normalizeBeat(b, speed) {
  // At high speed, trim decorative stagger so the queue can't backlog.
  const fast = (speed || 1) >= 3.5;
  const moves = (b.moves || []).map((m) => ({
    id: m.id, to: m.to,
    delay: fast ? Math.min(m.delay | 0, 30) : (m.delay | 0),
  }));
  return { moves, pass: b.pass ? { ...b.pass } : null };
}

// ---- transition shape (entry variety; called by adapter's advanceBeat) ----
// Returns { shape, delays, extra } where extra is an optional post-advance
// beat (drag screen / early seal) the adapter may append when time allows.
export function planTransition(ctx) {
  const { seq = 0, speed = 1 } = ctx;
  const comp = ctx.comp || { creator: 1, rim: 1, stretch: 0 };
  const r = h01(seq * 193 + 11);
  let shape = "PUSH";
  if (r < 0.3) shape = "PUSH";
  else if (r < 0.45) shape = "WING";
  else if (r < 0.6) shape = comp.rim >= 1 ? "RIM_RUN" : "PUSH";
  else if (r < 0.72) shape = comp.stretch >= 1 ? "TRAIL" : "SPREAD";
  else if (r < 0.84) shape = "EARLY_PNR";
  else shape = "EARLY_SEAL";
  if (speed >= 3.5 && (shape === "EARLY_PNR" || shape === "EARLY_SEAL")) shape = "PUSH";
  return { shape };
}

// ---- debug helper: why was each family weighted this way? ----
export function explainWeights(ctx) {
  const five = ctx.five || [];
  const arch = ctx.archById || {};
  const comp = compOf(five, arch);
  const featArch = ctx.featId && arch[ctx.featId] ? arch[ctx.featId] : null;
  const staff = ctx.staff || null;
  const menu = ctx.menu || (staff && staff.menu) || (ctx.teamAbbr ? menuForTeam(ctx.teamAbbr) : null);
  const coverage = ctx.coverage || (ctx.defAbbr ? coverageForTeam(ctx.defAbbr) : null);
  const scheme = ctx.scheme || (ctx.defAbbr ? schemeForTeam(ctx.defAbbr) : "man");
  const wctx = { offCoach: ctx.offCoach || offPhilOf(staff) || "balanced", defCoach: ctx.defCoach || "balanced", shot: ctx.shot || {}, hist: ctx.hist || [], menu, coverage, creation: ctx.creation || null, scheme, adj: ctx.adj || null };
  return Object.keys(BUILDERS).map((f) => ({ fam: f, w: +weightFor(f, wctx, comp, featArch).toFixed(3) }))
    .sort((a, b) => b.w - a.w);
}
