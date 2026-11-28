/* Phase 12 dev-only continuous-court tests (NOT wired into shipped UI).
   Run from the page console / page_eval:
     (await import("./src/court/test-phase12.js")).runPhase12Test()
   Covers: zero-snap inbound sequence, live-ball transitions, all-ten
   movement, archetype derivation, coaching visibility, new queue events.
   Sim/output/viz regressions must stay green alongside. */
import { SimVizAdapter } from "./sim-viz-adapter.js";
import { CourtVisualizer } from "./court-viz.js";
import { archOf, planRoles, halfCourtTargets, developTargets, offSpotFor, defSpotFor } from "./choreo.js";
import { zonePos, inboundSpot } from "./zones.js";

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
function setSeed(s) {
  let x = s >>> 0;
  Math.random = () => ((x = (x * 1664525 + 1013904223) >>> 0), x / 4294967296);
}
const mkA = (tag, attr) => ({ id: `A-${tag}`, name: `A ${tag}`, slot: tag, ovr: 82, pts: 12, ast: 3, mp: 30, g: 82, tm: "LAL", season: "2026", attr: attr || null });
const mkB = (tag, attr) => ({ id: `B-${tag}`, name: `B ${tag}`, slot: tag, ovr: 82, pts: 12, ast: 3, mp: 30, g: 82, tm: "BOS", season: "2026", attr: attr || null });
const TEAMS = () => ([
  { abbr: "ATL", players: ["PG", "SG", "SF", "PF", "C"].map((t) => mkA(t)) },
  { abbr: "BOS", players: ["PG", "SG", "SF", "PF", "C"].map((t) => mkB(t)) },
]);
const SHAQ = { three: 30, dunk: 96, close: 93, layup: 80, hdl: 55, pass: 55, oreb: 90, dreb: 86, stl: 58, blk: 86, perimD: 55 };
const CURRY = { three: 97, dunk: 60, close: 82, layup: 86, hdl: 94, pass: 90, oreb: 55, dreb: 62, stl: 78, blk: 50, perimD: 70 };

function css() {
  if (document.querySelector("#phase12-test-css")) return;
  const st = document.createElement("style");
  st.id = "phase12-test-css";
  st.textContent = `
    #phase12-overlay{position:fixed;inset:0;z-index:9999;background:rgba(3,6,12,.96);display:flex;flex-direction:column;align-items:center;padding:18px;overflow:auto}
    #phase12-stage{width:min(1100px,94vw)}
    #phase12-court{position:relative;width:100%;aspect-ratio:1280/691}
    #phase12-label{font:700 15px/1.4 system-ui;color:#fff;margin:10px 0 2px}
    #phase12-close{margin-top:10px}`;
  document.head.appendChild(st);
}

export async function runPhase12Test(opts = {}) {
  const savedRandom = Math.random;
  const E = window.POEngine;
  if (document.querySelector("#phase12-overlay")) return window.__phase12;
  css();
  const ov = document.createElement("div");
  ov.id = "phase12-overlay";
  ov.innerHTML = `<div id="phase12-stage"><div id="phase12-court"></div>
    <div id="phase12-label">Phase 12 test…</div>
    <button id="phase12-close">Close test</button></div>`;
  document.body.appendChild(ov);
  const state = (window.__phase12 = { step: "boot", done: false, error: null, log: [], checks: [] });
  const check = (name, ok, detail = "") => {
    state.checks.push({ name, ok: !!ok, detail });
    console.log(`[phase12] ${ok ? "PASS" : "FAIL"} — ${name}${detail ? " (" + detail + ")" : ""}`);
    if (!ok) throw new Error(`check failed: ${name}${detail ? " — " + detail : ""}`);
  };
  const say = (step) => {
    state.step = step; state.log.push(step);
    const l = ov.querySelector("#phase12-label"); if (l) l.textContent = step;
    console.log("[phase12]", step);
  };
  const close = () => { try { ad && ad.dispose(); } catch {} try { vizQ && vizQ.stop(); } catch {} ov.remove(); };
  ov.querySelector("#phase12-close").onclick = close;
  let ad = null, vizQ = null;

  // Drain the adapter while sampling continuity. Velocity is measured
  // over a ~300ms rolling window (4 samples), not per-tick: a main-thread
  // stall lets one rAF frame advance ~200ms of tween, which a single
  // 100ms sample would misread as a 2x-velocity teleport. Windowing
  // divides by the full window, so stalls read true while genuine jumps
  // (≥0.3 in one frame) still spike far above the 1.0–1.2 bars.
  // Also tracks ball path, ownership, per-marker travel, concurrency,
  // and (optionally) min distance of given markers to probe spots —
  // proving choreography targets are physically reached, not just assigned.
  async function drainSample(a, capMs, probes) {
    const viz = a.viz;
    const snaps0 = viz.snapCount;
    let maxVel = 0, maxBallVel = 0, maxConc = 0;
    const prev = new Map(), travel = new Map(), prevTick = new Map(), hist = new Map();
    for (const m of viz.markers) { prev.set(m.id, { ...m.rendered }); prevTick.set(m.id, { ...m.rendered, t: performance.now() }); travel.set(m.id, 0); hist.set(m.id, []); }
    let prevBall = { ...viz.ball.rendered, t: performance.now() };
    const ballHist = [];
    const owners = [];
    const minD = {};
    const t0 = performance.now();
    for (;;) {
      await sleep(100);
      const now = performance.now();
      let conc = 0;
      for (const m of viz.markers) {
        if (m.el.hidden) continue;
        const cur = { ...m.rendered };
        const p0 = prev.get(m.id) || cur, pt = prevTick.get(m.id) || { ...cur, t: now };
        let h = hist.get(m.id);
        if (!h) { h = []; hist.set(m.id, h); }
        h.push({ ...cur, t: now });
        if (h.length > 4) h.shift();
        const o = h[0];
        const dt = Math.max(1, now - (o.t || now)) / 1000;
        const d = Math.hypot(cur.x - p0.x, cur.y - p0.y);
        const v = Math.hypot(cur.x - o.x, cur.y - o.y) / dt;
        if (v > maxVel) maxVel = v;
        if (Math.hypot(cur.x - pt.x, cur.y - pt.y) > 0.004) conc++;
        travel.set(m.id, (travel.get(m.id) || 0) + Math.hypot(cur.x - pt.x, cur.y - pt.y));
        prev.set(m.id, cur); prevTick.set(m.id, { ...cur, t: now });
        void d;
      }
      if (conc > maxConc) maxConc = conc;
      if (probes) {
        for (const id of Object.keys(probes)) {
          const m = viz.markerById(id);
          if (!m) continue;
          for (const sp of probes[id]) {
            const d = Math.hypot(m.rendered.x - sp.x, m.rendered.y - sp.y);
            if (!(minD[id] <= d)) minD[id] = d;
          }
        }
      }
      const b = { ...viz.ball.rendered };
      ballHist.push({ ...b, t: now });
      if (ballHist.length > 4) ballHist.shift();
      const bo = ballHist[0];
      const bdt = Math.max(1, now - (bo.t || now)) / 1000;
      const bv = Math.hypot(b.x - bo.x, b.y - bo.y) / bdt;
      if (bv > maxBallVel) maxBallVel = bv;
      prevBall = { ...b, t: now };
      owners.push(viz.ball.ownerId());
      if (a.ready()) break;
      if (performance.now() - t0 > (capMs || 90000)) throw new Error("drain timeout in test");
    }
    const movedCount = [...travel.values()].filter((v) => v > 0.05).length;
    return { maxVel, maxBallVel, maxConc, movedCount, snaps: viz.snapCount - snaps0, owners, minD };
  }

  try {
    // ---- Q: new queue primitives (fast, deterministic, no sim) ----
    say("Test Q — new queue events (SET/SPREAD/GATHER/PARALLEL/snaps)");
    {
      const el = document.createElement("div");
      const vq = (vizQ = new CourtVisualizer(el));
      vq.mountCourt(); vq.attachBall(); vq.start();
      const mk = (id, team, slot, x, y) => {
        const m = vq.addMarker({ id, name: id, slot, team }, team === "A" ? "#2f7bff" : "#e03232");
        m._slot = slot; m._team = team;
        m.setPosition({ x, y });
        return m;
      };
      const aPG = mk("A-PG", "A", "PG", 0.3, 0.5), aC = mk("A-C", "A", "C", 0.1, 0.4);
      const bPG = mk("B-PG", "B", "PG", 0.7, 0.5), bC = mk("B-C", "B", "C", 0.9, 0.4);
      void bPG; void bC;
      vq.setPossession("A", true);
      vq._live = true; // count from here
      // SET flips metadata without moving anyone.
      const before = aPG.logical;
      vq.queue.post({ type: "SET_POSSESSION", team: "B", attackLeft: false });
      for (let i = 0; i < 40 && (vq.queue.length || vq.queue.current); i++) await sleep(50);
      check("SET_POSSESSION flips without moving", vq.possession.team === "B" && aPG.logical === before,
        `${vq.possession.team} moved:${aPG.logical !== before}`);
      check("SET_POSSESSION counts the flip", vq.possession.flips === 1, `flips=${vq.possession.flips}`);
      // SPREAD settles without flipping.
      vq.queue.post({ type: "SPREAD" });
      for (let i = 0; i < 200 && (vq.queue.length || vq.queue.current || !vq.allSettled()); i++) await sleep(50);
      check("SPREAD settles offense to formation", Math.hypot(bPG.logical.x - 0.7, bPG.logical.y - 0.5) < 0.01,
        `B-PG@(${bPG.logical.x.toFixed(2)},${bPG.logical.y.toFixed(2)})`);
      check("SPREAD re-matches the defense (no cross-court snap)", Math.hypot(aPG.logical.x - 0.7, aPG.logical.y - 0.5) < 0.15,
        `A-PG@(${aPG.logical.x.toFixed(2)},${aPG.logical.y.toFixed(2)})`);
      check("SPREAD flips nothing", vq.possession.flips === 1, `flips=${vq.possession.flips}`);
      // GATHER secures a loose ball exactly once.
      vq.ball.setOwner(null); vq.ball.state = "FREE";
      vq.ball.rendered = { x: 0.5, y: 0.5 }; vq.ball._freeTarget = { x: 0.5, y: 0.5 };
      vq.queue.post({ type: "GATHER", marker: aC });
      for (let i = 0; i < 200 && (vq.queue.length || vq.queue.current); i++) await sleep(50);
      check("GATHER secures the loose ball", vq.ball.owner === aC && vq.ball.state === "HELD",
        `owner=${vq.ball.ownerId()} state=${vq.ball.state}`);
      // PARALLEL generalizes: mixed MOVE + WAIT resolve together.
      const t0 = performance.now();
      vq.queue.post({ type: "PARALLEL", events: [
        { type: "MOVE", marker: aPG, to: { x: 0.32, y: 0.52 } },
        { type: "WAIT", ms: 300 },
      ] });
      for (let i = 0; i < 200 && (vq.queue.length || vq.queue.current); i++) await sleep(50);
      check("generalized PARALLEL resolves mixed events", aPG.settled() && performance.now() - t0 >= 250,
        `${Math.round(performance.now() - t0)}ms`);
      check("zero snaps from queue movement", vq.snapCount === 0, `snaps=${vq.snapCount}`);
      vq.place(aPG, { x: 0.3, y: 0.5 });
      check("place() counts live snaps", vq.snapCount === 1, `snaps=${vq.snapCount}`);
      const dbg = vq.debugInfo();
      check("debugInfo exposes choreography state",
        dbg && dbg.ball && dbg.possession && Array.isArray(dbg.markers) && dbg.markers.length === 4 && typeof dbg.snaps === "number",
        `${dbg.markers.length} markers`);
      try { vq.stop(); } catch {}
      vizQ = null;
      check("queue primitives behave (SET/SPREAD/GATHER/PARALLEL/snaps/debug)", true);
    }

    // ---- T1: zero-snap inbound sequence (1x precision) ----
    say("Test T1 — made basket → inbound → advance → establish (1x)");
    {
      setSeed(4242);
      const [A, B] = TEAMS();
      const S = E.createLive(A, B, { minutes: 2 });
      const a2 = (ad = new SimVizAdapter(ov.querySelector("#phase12-court"), S, {}));
      const sums = [];
      let groups = 0, madeIdx = -1;
      let t1sample = null, inboundOwners = null, inboundSummary = "";
      let afterFoulOff = false; // follow-up chunk hands the ball to the defense
      for (;;) {
        const chunk = E.liveNext(S);
        if (!chunk) break;
        const kinds = chunk.map((e) => e.kind).join("+");
        if (kinds.includes("final")) { a2.consume(S, chunk); await drainSample(a2, 60000); break; }
        const fedBefore = a2.stats.fed;
        a2.consume(S, chunk);
        // spot probes for both teams' inbound pairs (cheap; cur is stable) —
        // minD proves the inbounder/receiver physically reach their spots.
        const probes = {};
        for (const side of ["A", "B"]) {
          const t = side === "A" ? S.a : S.b;
          const abbr = side === "A" ? "ATL" : "BOS";
          const feat = (S.coach && S.coach[abbr] && S.coach[abbr].featId) || null;
          const r = planRoles(t.cur.map((p) => ({ id: p.id, slot: p.slot })), feat);
          const al = a2.attackLeftFor(side);
          probes[r.inbId] = [inboundSpot("INBOUND", al)];
          probes[r.outletId] = [inboundSpot("INBOUND_MEET", al)];
        }
        const s = await drainSample(a2, 60000, probes);
        if (a2.stats.fed === fedBefore) continue; // feed-only chunk: no group
        groups++;
        const gsum = a2.lastGroup ? a2.lastGroup.summary : "(unsupported)";
        sums.push(gsum);
        if (/result:MADE/.test(gsum) || /\+putback/.test(gsum)) {
          // latest make restarts the wait: a follow-up make leaves the ball
          // legitimately FREE (through the net), which the HELD check below
          // would misread. (Phase 13B reshuffled seed 4242: groups 1-2 are
          // now back-to-back makes.)
          madeIdx = sums.length - 1;
        } else if (madeIdx >= 0 && sums.length === madeIdx + 2) {
          // group AFTER the make group fully drained — capture its sample
          t1sample = s;
          inboundSummary = gsum;
          inboundOwners = s.owners;
          afterFoulOff = chunk.some((e) => e.kind === "foul" &&
            (e.foulType === "offensive" || (e.foulType || "").indexOf("loose-offensive") === 0));
          break;
        }
        if (groups > 40) break;
      }
      check("a made basket occurred", madeIdx >= 0, `made@${madeIdx}`);
      check("post-make group runs the inbound program", /open:inbound/.test(inboundSummary), inboundSummary);
      check("zero visual snaps across the sequence", t1sample.snaps === 0, `snaps=${t1sample.snaps}`);
      check("no marker teleports (continuous)", t1sample.maxVel < 1.2, `maxVel=${t1sample.maxVel.toFixed(2)}u/s`);
      check("no ball teleports (continuous)", t1sample.maxBallVel < 3.5, `maxBallVel=${t1sample.maxBallVel.toFixed(2)}u/s`);
      // inbounder → receiver handoff visible in ownership. The inbounding
      // side is tagged in the opener (open:inbound(X)) — the team that
      // started this possession, not whoever holds the ball at the end.
      const sideM = /open:(?:inbound|trans)\((\w)\)/.exec(inboundSummary);
      const inbSide = sideM ? sideM[1] : a2.viz.possession.team;
      const newAbbr = inbSide === "A" ? "ATL" : "BOS";
      const cur = (inbSide === "A" ? S.a.cur : S.b.cur);
      const feat = (S.coach && S.coach[newAbbr] && S.coach[newAbbr].featId) || null;
      const roles = planRoles(cur.map((p) => ({ id: p.id, slot: p.slot })), feat);
      const uo = [...new Set(inboundOwners.filter(Boolean))];
      const io = uo.indexOf(roles.inbId), ro = uo.indexOf(roles.outletId);
      check("inbounder secures then receiver receives", io >= 0 && ro > io,
        `owners:${uo.join(">")} inb:${roles.inbId} rec:${roles.outletId}`);
      // Final holder depends on what THIS possession did: a clean
      // inbound→establish ends with the inbounder's side, but a steal/TO
      // mid-possession legitimately hands the ball to the other side — and
      // a missed shot rebounded by the defense does too (the common case:
      // post-make possession ends MISS + DREB, ball held by the rebounder).
      // Calibrated 12.2: the documented opening-tip draw reshuffled seeded
      // games, so seed 4242's post-make possession now ends exactly that
      // way; the old code only exempted steals.
      const stealM = /stealer:([AB]-\S+)/.exec(inboundSummary);
      const rebM = /rebounder:([AB])-+/.exec(inboundSummary);
      // Offensive/loose-offensive fouls (Phase 13B) turn it over: the ball
      // ends with the defense, the opposite of the possessing side.
      const expSide = stealM ? stealM[1].split("-")[0] : rebM ? rebM[1]
        : afterFoulOff ? (inbSide === "A" ? "B" : "A") : inbSide;
      check("ball ends HELD by the right side", a2.viz.ball.state === "HELD" && (a2.sideOfPid.get(a2.viz.ball.ownerId()) === expSide ||
        (a2.viz.ball.owner && a2.viz.ball.owner._team === expSide)),
        `${a2.viz.ball.ownerId()} ${a2.viz.ball.state} (expect ${expSide})`);
      check("at least 8 markers traveled during the sequence", t1sample.movedCount >= 8, `${t1sample.movedCount} moved`);
      check("simultaneous movement (not just the ball)", t1sample.maxConc >= 4, `maxConc=${t1sample.maxConc}`);
      try { a2.dispose(); } catch {}
      ad = null;
    }

    // ---- T2: full-game global invariants (4x pace) ----
    say("Test T2 — full game: openers, continuity, score (4x)");
    {
      setSeed(777);
      const [A, B] = TEAMS();
      const S = E.createLive(A, B, { minutes: 2 });
      const a2 = (ad = new SimVizAdapter(ov.querySelector("#phase12-court"), S, {}));
      a2.setSpeed(4); // full-game invariants at pace; thresholds below are 4x
      let groups = 0, maxVel = 0, maxBallVel = 0;
      const sums = [], deadFlags = [];
      for (;;) {
        const chunk = E.liveNext(S);
        if (!chunk) break;
        const kinds = chunk.map((e) => e.kind).join("+");
        if (kinds.includes("final")) { a2.consume(S, chunk); await drainSample(a2, 60000); break; }
        const fedBefore = a2.stats.fed;
        a2.consume(S, chunk);
        const s = await drainSample(a2, 60000);
        if (s.maxVel > maxVel) maxVel = s.maxVel;
        if (s.maxBallVel > maxBallVel) maxBallVel = s.maxBallVel;
        if (a2.stats.fed === fedBefore) continue; // feed-only chunk: no group
        groups++;
        sums.push(a2.lastGroup ? a2.lastGroup.summary : "(unsupported)");
        deadFlags.push(a2.expectDeadBall); // what this group leaves for the next
        if (groups > 60) break;
      }
      const tagged = sums.filter((s) => /open:(tip|jump|inbound|trans|trans-held|trans-gather|settle-fallback)/.test(s));
      const fallbacks = sums.filter((s) => /settle-fallback/.test(s));
      check("every possession group carries an opener tag", tagged.length === sums.length,
        `${tagged.length}/${sums.length}`);
      check("no emergency settle fallbacks in a full game", fallbacks.length === 0, fallbacks.slice(0, 3).join(" | "));
      // every group after a dead-ball group inbounds
      let bad = 0;
      for (let i = 0; i + 1 < sums.length; i++) if (deadFlags[i] && !/open:inbound/.test(sums[i + 1])) bad++;
      check("every post-make possession inbounds", bad === 0, `${bad} non-inbound`);
      check("zero snaps over the full game", a2.viz.snapCount === 0, `snaps=${a2.viz.snapCount}`);
      check("no teleports over the full game (4x)", maxVel < 5.5, `maxVel=${maxVel.toFixed(2)}u/s`);
      check("ball path continuous (4x)", maxBallVel < 12, `maxBallVel=${maxBallVel.toFixed(2)}u/s`);
      check("displayed score matches the sim", a2.viz.score.display.A === S.score.ATL && a2.viz.score.display.B === S.score.BOS,
        `${a2.viz.score.display.A}–${a2.viz.score.display.B} vs ${S.score.ATL}–${S.score.BOS}`);
      check("nothing dropped in a full game", a2.stats.dropped === 0, `dropped=${a2.stats.dropped}`);
      try { a2.dispose(); } catch {}
      ad = null;
    }

    // ---- T4: archetypes from data ----
    say("Test T4 — archetypes emerge from attributes");
    {
      const shaq = archOf({ id: "x", slot: "C", ...SHAQ, usage: 1.0 });
      const curry = archOf({ id: "y", slot: "PG", ...CURRY, usage: 1.1 });
      const allen = archOf({ id: "z", slot: "SG", three: 93, dunk: 62, close: 78, layup: 80, hdl: 75, pass: 70, oreb: 55, dreb: 66, usage: 0.7 });
      check("interior force reads RIM", shaq.primary === "RIM", shaq.primary);
      check("rim protector tagged", shaq.tags.includes("RIMPROT") && shaq.tags.includes("GLASS"), shaq.tags.join(","));
      check("perimeter creator reads CREATOR", curry.primary === "CREATOR", curry.primary);
      check("pure shooter reads SHOOTER", allen.primary === "SHOOTER", allen.primary);
      const five = ["PG", "SG", "SF", "PF", "C"].map((s) => ({ id: `T-${s}`, slot: s, usage: s === "PG" ? 1.2 : 0.7 }));
      const roles = planRoles(five, null);
      check("big inbounds, guard receives (slot priority)", roles.inbId === "T-C" && roles.outletId === "T-PG",
        `inb:${roles.inbId} rec:${roles.outletId}`);
      check("rim runner is the big", roles.rimId === "T-C" || roles.rimId === "T-PF", roles.rimId);
      // paint coach plants the big deep; bombs coach stretches the floor
      const arch = {};
      for (const p of five) arch[p.id] = archOf({ ...p, three: 70, dunk: 70, close: 70, layup: 70, hdl: 70, pass: 70, oreb: 65, dreb: 68, usage: 0.7 });
      const hcB = halfCourtTargets(five, five, { off: "balanced" }, { def: "balanced" }, arch, true);
      const hcP = halfCourtTargets(five, five, { off: "paint" }, { def: "balanced" }, arch, true);
      const deepCount = (hc) => Object.values(hc.off).filter((o) => o.to.x < 0.12).length;
      check("paint offense plants bigs deep (vs balanced spacing)", deepCount(hcP) > deepCount(hcB),
        `${deepCount(hcP)} vs ${deepCount(hcB)} deep spots`);
    }

    // ---- T5: coaching visibility ----
    say("Test T5 — Phase 11 state bends visual spacing");
    {
      const five = ["PG", "SG", "SF", "PF", "C"].map((s) => ({ id: `V-${s}`, slot: s }));
      const arch = {};
      for (const p of five) arch[p.id] = archOf({ ...p, three: 75, dunk: 72, close: 72, layup: 72, hdl: 72, pass: 72, oreb: 65, dreb: 68, usage: 0.7 });
      const rim = { x: 0.032, y: 0.467 };
      const rimD = (s) => Math.hypot(s.x - rim.x, s.y - rim.y);
      const hcBal = halfCourtTargets(five, five, { off: "balanced" }, { def: "balanced" }, arch, true);
      const hcBom = halfCourtTargets(five, five, { off: "bombs" }, { def: "balanced" }, arch, true);
      const mD = (hc) => Object.values(hc.off).reduce((a, o) => a + rimD(o.to), 0) / 5;
      check("bombs away spaces wider than balanced", mD(hcBom) > mD(hcBal) + 0.02,
        `${mD(hcBom).toFixed(3)} vs ${mD(hcBal).toFixed(3)}`);
      const dD = (hc) => Object.values(hc.def).reduce((a, o) => a + rimD(o.to), 0) / 5;
      const hcProp = halfCourtTargets(five, five, { off: "balanced" }, { def: "prop" }, arch, true);
      const hcPer = halfCourtTargets(five, five, { off: "balanced" }, { def: "perim" }, arch, true);
      check("protect paint shades inward", dD(hcProp) < dD(hcBal) - 0.02,
        `${dD(hcProp).toFixed(3)} vs ${dD(hcBal).toFixed(3)}`);
      check("guard perimeter extends outward", dD(hcPer) > dD(hcBal) + 0.01,
        `${dD(hcPer).toFixed(3)} vs ${dD(hcBal).toFixed(3)}`);
      // featured hub: featured PG seeks the top receive spot
      const featSpot = offSpotFor({ id: "V-PG", slot: "PG" }, arch["V-PG"], "balanced", "V-PG", true);
      const top = zonePos("TOP", true);
      check("featured guard seeks the hub", Math.hypot(featSpot.x - top.x, featSpot.y - top.y) < 1e-9,
        `(${featSpot.x.toFixed(2)},${featSpot.y.toFixed(2)})`);
      // focus bends help toward the target
      const anchor = zonePos("RIGHT_WING", true);
      const noF = defSpotFor({ id: "V-C", slot: "C" }, 0, anchor, rim, "balanced", null);
      const focusSpot = zonePos("LEFT_WING", true);
      const withF = defSpotFor({ id: "V-C", slot: "C" }, 0, anchor, rim, "balanced", focusSpot);
      const dNo = Math.hypot(noF.x - focusSpot.x, noF.y - focusSpot.y);
      const dYes = Math.hypot(withF.x - focusSpot.x, withF.y - focusSpot.y);
      check("defensive focus bends help toward the target", dYes < dNo, `${dNo.toFixed(3)} → ${dYes.toFixed(3)}`);
      // develop never moves the shooter, always moves mates
      const dev = developTargets(five, arch, "V-SG", "V-PG", "balanced", 3, true);
      check("develop moves off-ball mates only",
        dev.length > 0 && dev.every((d) => d.id !== "V-SG"),
        dev.map((d) => d.id).join(","));
      // teammate de-collision: every half-court target pair stays ≥0.05
      // apart (aspect-corrected) across the coach matrix, so no two
      // markers ever stack — the visual readability floor.
      {
        const cfgs = [
          [{ off: "balanced" }, { def: "balanced" }],
          [{ off: "paint" }, { def: "prop" }],
          [{ off: "bombs" }, { def: "perim" }],
          [{ off: "balanced", featId: "V-PG" }, { def: "balanced", focusId: "V-SG" }],
          [{ off: "balanced", featId: "V-SG" }, { def: "prop", focusId: "V-C" }],
          [{ off: "paint", featId: "V-C" }, { def: "perim", focusId: "V-PF" }],
        ];
        let worst = 99, worstAt = "";
        for (const [oc, dc] of cfgs) {
          const hc = halfCourtTargets(five, five, oc, dc, arch, true);
          for (const grp of [hc.off, hc.def]) {
            const ids = Object.keys(grp);
            for (let i = 0; i < ids.length; i++) for (let j = i + 1; j < ids.length; j++) {
              const GA = grp[ids[i]].to, GB = grp[ids[j]].to;
              const d = Math.hypot(GA.x - GB.x, (GA.y - GB.y) * (1280 / 691));
              if (d < worst) { worst = d; worstAt = `${JSON.stringify(oc)}${JSON.stringify(dc)} ${ids[i]}-${ids[j]}`; }
            }
          }
        }
        check("half-court teammates never stack (coach matrix)", worst >= 0.05,
          `worst=${worst.toFixed(3)} at ${worstAt}`);
      }
    }

    say(`PHASE 12 COMPLETE — checks:${state.checks.filter((c) => c.ok).length}/${state.checks.length} green`);
    state.done = true;
  } catch (e) {
    state.error = String(e);
    say(`ERROR — ${e.message} (sim itself unaffected)`);
  } finally {
    Math.random = savedRandom;
  }
  return { state };
}
