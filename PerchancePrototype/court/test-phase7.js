/* Phase 7 development test (dev-only, NOT wired into shipped UI).
   Run from the page console / page_eval:
     await (await import("./src/court/test-phase7.js")).runPhase7Test();
   Deterministic: Math.random is seeded for every scan/setup and restored
   afterwards. The scan runs adapter-free on a throwaway live sim to find
   one chunk index per kind; each test then replays the same seed, pulls
   only its target chunk through a FRESH SimVizAdapter, and asserts:
     A = real steal (real stealer pid, effect/ownership/flip exactly once,
         duplicates ignored)
     B = unforced turnover (real "to" if the sim yields one, else a
         truthful sim-shaped fixture — documented in the result)
     C = real block (deflects to FREE, blocker never gains possession,
         game continues through the existing pipeline)
     D = shooting-foul FT sequence (order kept, +1 only on arrival with
         the authoritative scoreAfter, misses change nothing)
     E = and-one (FG score first, FOUL, then FT — never pre-shown)
     F = 4x torture over real chunks (bounded backlog, convergence)
     G = skip safety mid-STEAL / mid-BLOCK / mid-FREE_THROW
   The sim is never modified: the test only pulls liveNext chunks. */

import { SimVizAdapter } from "./sim-viz-adapter.js";

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function setSeed(s) {
  let x = s >>> 0;
  Math.random = () => ((x = (x * 1664525 + 1013904223) >>> 0), x / 4294967296);
}

function makeFive(tag) {
  const slots = ["PG", "SG", "SF", "PF", "C"];
  return slots.map((s, i) => ({
    id: `${tag}-${s}`, name: `Test ${s} ${tag}`, slot: s,
    ovr: 82, pts: 10 + i, ast: 2 + (i % 3), mp: 30, g: 82,
    tm: "LAL", season: "2026", attr: null,
  }));
}

const hasFgm = (chunk) => chunk.some((e) => e.d && e.d.some((dd) => dd[2] && dd[2].fgm === 1));

// Adapter-free scan: find the first chunk index of each Phase 7 kind.
export function scanOnce(seed) {
  const saved = Math.random;
  setSeed(seed);
  const live = window.POEngine.createLive(
    { abbr: "ATL", players: makeFive("A") },
    { abbr: "BOS", players: makeFive("B") },
    { minutes: 12 }
  );
  const found = {};
  let i = 0, chunk = null;
  while ((chunk = window.POEngine.liveNext(live)) && i < 1200) {
    i++;
    const ks = chunk.map((e) => e.kind);
    const has = (k) => ks.includes(k);
    if (!found.steal && has("steal")) found.steal = i;
    if (!found.to && has("to")) found.to = i;
    if (!found.block && has("block")) found.block = i;
    if (!found.ft && has("foul") && (has("ft") || has("ftmiss")) && !hasFgm(chunk)) found.ft = i;
    if (!found.and1 && hasFgm(chunk) && has("foul") && (has("ft") || has("ftmiss"))) found.and1 = i;
    if (found.steal && found.to && found.block && found.ft && found.and1) break;
  }
  Math.random = saved;
  return found;
}

// Replay the seed, fast-forward past idx-1 chunks (instant, no viz), then
// build a fresh adapter on the live state and return the target chunk.
export function setupAt(stage, seed, idx) {
  setSeed(seed);
  const live = window.POEngine.createLive(
    { abbr: "ATL", players: makeFive("A") },
    { abbr: "BOS", players: makeFive("B") },
    { minutes: 12 }
  );
  for (let k = 1; k < idx; k++) {
    if (!window.POEngine.liveNext(live)) throw new Error("sim ended during fast-forward");
  }
  const target = window.POEngine.liveNext(live);
  if (!target) throw new Error("sim ended at target chunk");
  const adapter = new SimVizAdapter(stage, live, {});
  // Present the honest pre-chunk state: the fast-forward above never
  // visualized, so the fresh display (0-0) would lag the authoritative
  // score the viewer would actually see at this moment. Sync it BEFORE any
  // instrument wrapper attaches, so the post-group reconcile stays a no-op
  // and score-order checks only ever see the target chunk's own commits.
  // (Without this, a scoreless trip at a non-zero score logs a catch-up
  // commit that Test D would misread as a product bug.)
  try { adapter.viz.setDisplayScore(live.score[live.a.abbr] | 0, live.score[live.b.abbr] | 0); } catch {}
  return { live, target, adapter };
}

export async function drain(adapter, paint, timeoutMs = 45000) {
  const t0 = performance.now();
  while (!adapter.ready()) {
    if (paint) paint();
    if (performance.now() - t0 > timeoutMs) throw new Error("adapter drain timeout");
    await sleep(100);
  }
  if (paint) paint();
}

// Count effects by type, score-adoptions in order, and pickup arrivals.
export function instrument(viz) {
  const rec = { effects: [], scores: [], pickups: [] };
  const fx = viz.showCourtEffect.bind(viz);
  viz.showCourtEffect = (e) => { rec.effects.push((e && e.type) || "?"); return fx(e); };
  const sc = viz.setDisplayScore.bind(viz);
  viz.setDisplayScore = (a, b) => { rec.scores.push([a | 0, b | 0]); return sc(a, b); };
  const ball = viz.ball;
  const pk = ball.pickupBy.bind(ball);
  ball.pickupBy = (m, s) => pk(m, s).then((r) => {
    if (r && r.arrived && m) rec.pickups.push(m.id);
    return r;
  });
  return rec;
}

function css() {
  const st = document.createElement("style");
  st.id = "phase7-test-css";
  st.textContent = `
    #phase7-overlay{position:fixed;inset:0;z-index:9999;background:rgba(3,6,12,.96);display:flex;flex-direction:column;align-items:center;padding:18px;overflow:auto}
    #phase7-stage{width:min(1100px,94vw)}
    #phase7-label{font:700 15px/1.4 system-ui;color:#fff;margin:10px 0 2px}
    #phase7-state{font:12px/1.6 ui-monospace,monospace;color:#8fd0ff;background:#0a1220;border:1px solid #22344d;border-radius:8px;padding:8px 10px;margin:6px 0;text-align:left;white-space:pre-wrap}
    #phase7-close{margin-top:10px}`;
  document.head.appendChild(st);
}

export async function runPhase7Test(opts = {}) {
  const savedRandom = Math.random;
  if (document.querySelector("#phase7-overlay")) return window.__phase7;
  css();
  const ov = document.createElement("div");
  ov.id = "phase7-overlay";
  ov.innerHTML = `<div id="phase7-stage"><div class="court" id="phase7-court"></div>
    <div id="phase7-label">Phase 7 test…</div><div id="phase7-state"></div>
    <button class="btn ghost" id="phase7-close">Close test</button></div>`;
  document.body.appendChild(ov);
  const stage = ov.querySelector("#phase7-court");
  const state = (window.__phase7 = { step: "boot", done: false, error: null, log: [], checks: [], fixtureB: false });
  const check = (name, ok, detail = "") => {
    state.checks.push({ name, ok: !!ok, detail });
    console.log(`[phase7] ${ok ? "PASS" : "FAIL"} — ${name}${detail ? " (" + detail + ")" : ""}`);
    if (!ok) throw new Error(`check failed: ${name}${detail ? " — " + detail : ""}`);
  };
  const say = (step) => {
    state.step = step; state.log.push(step);
    ov.querySelector("#phase7-label").textContent = step;
    console.log("[phase7]", step);
  };
  let cur = null;
  const fresh = (build) => {
    try { if (cur) cur.dispose(); } catch {}
    cur = build();
    return cur;
  };
  ov.querySelector("#phase7-close").onclick = () => {
    try { if (cur) cur.dispose(); } catch {}
    ov.remove();
    document.querySelector("#phase7-test-css")?.remove();
  };
  const liveScore = (live) => ({ A: live.score.ATL, B: live.score.BOS });
  const paintFor = (live, adapter) => () => {
    const viz = adapter.viz;
    ov.querySelector("#phase7-state").textContent =
      `sim score : ${live.score.ATL}–${live.score.BOS}  poss:${live.poss} q:${live.q}\n` +
      `viz score : ${viz.score.display.A}–${viz.score.display.B}  poss:${viz.possession.team}@${viz.possession.attackLeft ? "L" : "R"} flips:${viz.possession.flips}\n` +
      `pending   : ${adapter.pending.length} feeding:${adapter.feeding} fed:${adapter.stats.fed} dropped:${adapter.stats.dropped} maxPending:${adapter.stats.maxPending}`;
  };

  try {
    // ---- seed search: first seed yielding all five kinds ----
    say("scanning seeds for steal / to / block / FT / and-one…");
    let seed = 0, found = null;
    for (const s of [11, 7, 42, 1234, 2026, 99, 5, 13, 777, 31337]) {
      const f = scanOnce(s);
      console.log(`[phase7] seed ${s}:`, JSON.stringify(f));
      if (f.steal && f.to && f.block && f.ft && f.and1) { seed = s; found = f; break; }
    }
    if (!found) throw new Error("no seed produced all five kinds (scan more seeds)");
    state.seed = seed; state.found = { ...found };
    say(`seed ${seed} → ${JSON.stringify(found)}`);

    // ---- Test A: real steal ----
    say("Test A — real steal");
    let t = fresh(() => setupAt(stage, seed, found.steal));
    let { live, target, adapter } = t;
    let rec = instrument(adapter.viz);
    const stealEv = target.find((e) => e.kind === "steal");
    const handlerPid = stealEv.d[0][1], stealerPid = stealEv.d[1][1];
    const stealerSide = adapter.sideOf(stealEv.d[1][0]);
    check("real stealer + handler resolve to live markers",
      !!adapter.viz.markerById(handlerPid) && !!adapter.viz.markerById(stealerPid),
      `${handlerPid} → ${stealerPid}`);
    const flips0 = adapter.viz.possession.flips;
    adapter.consume(live, target);
    await drain(adapter, paintFor(live, adapter));
    check("steal group built from the real chunk",
      !!adapter.lastGroup && /STEAL/.test(adapter.lastGroup.summary),
      adapter.lastGroup && adapter.lastGroup.summary);
    adapter.consume(live, target);
    adapter.consume(live, target);
    await drain(adapter, paintFor(live, adapter));
    check("duplicate consume produces no second group", adapter.stats.groups === 1, `groups:${adapter.stats.groups}`);
    const stealFx = rec.effects.filter((x) => x === "STEAL").length;
    check("STEAL effect exactly once", stealFx === 1, rec.effects.join(","));
    check("no fake extra effects on the steal path",
      rec.effects.every((x) => x === "STEAL"), rec.effects.join(","));
    check("ownership transferred to the real stealer exactly once",
      rec.pickups.length === 1 && rec.pickups[0] === stealerPid, rec.pickups.join(","));
    check("ball held by the stealer", adapter.viz.ball.ownerId() === stealerPid,
      String(adapter.viz.ball.ownerId()));
    check("possession flipped exactly once to the stealing side",
      adapter.viz.possession.flips === flips0 + 1 && adapter.viz.possession.team === stealerSide,
      `${adapter.viz.possession.team}@${adapter.viz.possession.attackLeft ? "L" : "R"} flips:${adapter.viz.possession.flips}`);
    check("attacking direction reversed with possession",
      adapter.viz.possession.attackLeft === adapter.attackLeftFor(stealerSide));
    {
      const ls = liveScore(live);
      check("score converged to authoritative", adapter.viz.score.display.A === ls.A && adapter.viz.score.display.B === ls.B,
        `${adapter.viz.score.display.A}–${adapter.viz.score.display.B} vs ${ls.A}–${ls.B}`);
    }

    // ---- Test B: unforced turnover ----
    say("Test B — unforced turnover");
    if (found.to) {
      t = fresh(() => setupAt(stage, seed, found.to));
      ({ live, target, adapter } = t);
      rec = instrument(adapter.viz);
      var toEv = target.find((e) => e.kind === "to");
      var toHandler = toEv.d[0][1];
      var toOffense = adapter.sideOf(toEv.d[0][0]);
      adapter.consume(live, target);
      await drain(adapter, paintFor(live, adapter));
      check("turnover group built from the real chunk",
        !!adapter.lastGroup && /result:TO/.test(adapter.lastGroup.summary),
        adapter.lastGroup && adapter.lastGroup.summary);
    } else {
      // The sim rarely withholds the stealer credit; fall back to a
      // truthful sim-shaped fixture (same kind/d/a/b contract).
      say("Test B — unforced turnover (FIXTURE: scan found no real 'to')");
      state.fixtureB = true;
      setSeed(seed);
      live = window.POEngine.createLive(
        { abbr: "ATL", players: makeFive("A") },
        { abbr: "BOS", players: makeFive("B") },
        { minutes: 12 }
      );
      for (let k = 0; k < 5; k++) window.POEngine.liveNext(live);
      adapter = fresh(() => new SimVizAdapter(stage, live, {}));
      rec = instrument(adapter.viz);
      const O = live.poss % 2 === 0 ? live.a : live.b;
      const hp = O.cur[0];
      toHandler = hp.id;
      toOffense = adapter.sideOf(O.abbr);
      toEv = {
        q: live.q, clock: Math.max(1, Math.round(live.clock)), kind: "to",
        d: [[O.abbr, hp.id, { tov: 1 }]], text: `${hp.name} throws it away! (phase-7 test fixture)`,
        a: live.score[live.a.abbr], b: live.score[live.b.abbr],
      };
      adapter.consume(live, [toEv]);
      await drain(adapter, paintFor(live, adapter));
      check("turnover group built from the sim-shaped fixture",
        !!adapter.lastGroup && /result:TO/.test(adapter.lastGroup.summary),
        adapter.lastGroup && adapter.lastGroup.summary);
    }
    {
      const other = toOffense === "A" ? "B" : "A";
      const flipsB = adapter.viz.possession.flips;
      // Phase 12.3: engine-classified violations take the dead-ball arm
      // (whistle + ref signal + inbound next) instead of the live gather.
      if (toEv.violation) {
        say(`Test B — violation arm (${toEv.violation.signal})`);
        check("WHISTLE + VIOLATION effects shown",
          rec.effects.includes("WHISTLE") &&
          rec.effects.filter((x) => x === "VIOLATION").length === 1, rec.effects.join(","));
        check("no fake stealer credited", !rec.effects.includes("STEAL") &&
          rec.pickups.every((id) => adapter.sideOfPid.get(id) === other),
          `effects:${rec.effects.join(",")} pickups:${rec.pickups.join(",")}`);
        check("ball dead after the call (no live gather)",
          adapter.viz.ball.state !== "HELD" || adapter.sideOfPid.get(adapter.viz.ball.ownerId()) !== other,
          `${adapter.viz.ball.ownerId()}/${adapter.viz.ball.state}`);
        check("group flagged dead-inbound",
          adapter.lastGroup && /VIOLATION_.*dead-inbound/.test(adapter.lastGroup.summary),
          adapter.lastGroup && adapter.lastGroup.summary);
      } else {
      check("TURNOVER effect shown exactly once",
        rec.effects.filter((x) => x === "TURNOVER").length === 1, rec.effects.join(","));
      check("no fake stealer credited", !rec.effects.includes("STEAL") &&
        rec.pickups.every((id) => adapter.sideOfPid.get(id) === other),
        `effects:${rec.effects.join(",")} pickups:${rec.pickups.join(",")}`);
      check("ball secured in-flow by the new offense",
        adapter.viz.ball.state === "HELD" && adapter.sideOfPid.get(adapter.viz.ball.ownerId()) === other,
        `${adapter.viz.ball.ownerId()}/${adapter.viz.ball.state} (expect ${other} HELD)`);
      check("possession changed to the other side",
        adapter.viz.possession.team === other, `${adapter.viz.possession.team} flips:${flipsB}`);
      }
      // The next authoritative possession reconciles (gathers the ball).
      const nxt = window.POEngine.liveNext(live);
      if (nxt) {
        adapter.consume(live, nxt);
        await drain(adapter, paintFor(live, adapter));
      }
      const ls = liveScore(live);
      check("next authoritative state reconciles",
        adapter.viz.score.display.A === ls.A && adapter.viz.score.display.B === ls.B,
        `${adapter.viz.score.display.A}–${adapter.viz.score.display.B} vs ${ls.A}–${ls.B}`);
    }

    // ---- Test C: real block ----
    say("Test C — real block");
    t = fresh(() => setupAt(stage, seed, found.block));
    ({ live, target, adapter } = t);
    rec = instrument(adapter.viz);
    const blockEv = target.find((e) => e.kind === "block");
    const shooterPid = blockEv.d[0][1], blockerPid = blockEv.d[1][1];
    check("real shooter + blocker resolve to live markers",
      !!adapter.viz.markerById(shooterPid) && !!adapter.viz.markerById(blockerPid),
      `${shooterPid} vs ${blockerPid}`);
    const pickupBefore = adapter.viz.ball.lastPickup;
    adapter.consume(live, target);
    await drain(adapter, paintFor(live, adapter));
    check("block group built from the real chunk",
      !!adapter.lastGroup && /BLOCK/.test(adapter.lastGroup.summary),
      adapter.lastGroup && adapter.lastGroup.summary);
    check("BLOCK effect exactly once", rec.effects.filter((x) => x === "BLOCK").length === 1,
      rec.effects.join(","));
    const blockNext = adapter.sideOf(blockEv.d[1][0]); // blocker's side takes over
    check("blocked ball secured in-flow by the incoming offense",
      adapter.viz.ball.state === "HELD" && adapter.sideOfPid.get(adapter.viz.ball.ownerId()) === blockNext,
      `${adapter.viz.ball.ownerId()}/${adapter.viz.ball.state} (expect ${blockNext} HELD)`);
    check("blocker never gains possession from the block itself",
      !adapter.viz.ball.lastPickup || adapter.viz.ball.lastPickup.winnerId !== blockerPid,
      adapter.viz.ball.lastPickup ? adapter.viz.ball.lastPickup.winnerId : "no pickup");
    {
      // The game continues: the next authoritative chunk visualizes fine.
      const nxt = window.POEngine.liveNext(live);
      if (nxt) {
        adapter.consume(live, nxt);
        await drain(adapter, paintFor(live, adapter));
      }
      const ls = liveScore(live);
      check("post-block authoritative state converges",
        adapter.viz.score.display.A === ls.A && adapter.viz.score.display.B === ls.B,
        `${adapter.viz.score.display.A}–${adapter.viz.score.display.B} vs ${ls.A}–${ls.B}`);
    }

    // ---- Test D: free throws (shooting foul) ----
    say("Test D — shooting-foul free throws");
    t = fresh(() => setupAt(stage, seed, found.ft));
    ({ live, target, adapter } = t);
    rec = instrument(adapter.viz);
    const ftEvs = target.filter((e) => e.kind === "ft" || e.kind === "ftmiss");
    const madeEvs = ftEvs.filter((e) => e.kind === "ft");
    check("FT sequence has attempts", ftEvs.length >= 1, `${ftEvs.length} attempts`);
    adapter.consume(live, target);
    await drain(adapter, paintFor(live, adapter));
    check("FT group built from the real chunk",
      !!adapter.lastGroup && /result:FT/.test(adapter.lastGroup.summary),
      adapter.lastGroup && adapter.lastGroup.summary);
    {
      const expected = madeEvs.map((e) => [e.a | 0, e.b | 0]);
      const got = rec.scores;
      const same = got.length === expected.length &&
        got.every((s, i) => s[0] === expected[i][0] && s[1] === expected[i][1]);
      check("authoritative scoreAfter adopted per attempt, in order", same,
        `scores:${JSON.stringify(got)} expected:${JSON.stringify(expected)}`);
      check("+1 feedback once per make, never for a miss",
        rec.effects.filter((x) => x === "FT").length === madeEvs.length,
        `FT fx:${rec.effects.filter((x) => x === "FT").length} makes:${madeEvs.length}`);
      const ls = liveScore(live);
      check("final display equals authoritative score",
        adapter.viz.score.display.A === ls.A && adapter.viz.score.display.B === ls.B,
        `${adapter.viz.score.display.A}–${adapter.viz.score.display.B} vs ${ls.A}–${ls.B}`);
    }

    // ---- Test E: and-one ----
    say("Test E — and-one");
    t = fresh(() => setupAt(stage, seed, found.and1));
    ({ live, target, adapter } = t);
    rec = instrument(adapter.viz);
    const makeEv = target.find((e) => e.d && e.d.some((dd) => dd[2] && dd[2].fgm === 1));
    const ftEv = target.find((e) => e.kind === "ft" || e.kind === "ftmiss");
    const ftMade = ftEv.kind === "ft";
    adapter.consume(live, target);
    await drain(adapter, paintFor(live, adapter));
    check("and-one group built from the real chunk",
      !!adapter.lastGroup && /AND1/.test(adapter.lastGroup.summary),
      adapter.lastGroup && adapter.lastGroup.summary);
    check("FG score committed first (make event's own a/b)",
      rec.scores.length >= 1 && rec.scores[0][0] === (makeEv.a | 0) && rec.scores[0][1] === (makeEv.b | 0),
      JSON.stringify(rec.scores));
    check("FOUL indication shown", rec.effects.filter((x) => x === "FOUL").length === 1,
      rec.effects.join(","));
    if (ftMade) {
      check("FT score committed second (final a/b)",
        rec.scores.length === 2 && rec.scores[1][0] === (ftEv.a | 0) && rec.scores[1][1] === (ftEv.b | 0),
        JSON.stringify(rec.scores));
      check("extra point never pre-shown (make total is exactly one short)",
        rec.scores[0][0] + rec.scores[0][1] === ftEv.a + ftEv.b - 1,
        `make:${rec.scores[0]} final:${ftEv.a}–${ftEv.b}`);
    } else {
      check("missed and-one FT commits nothing further",
        rec.scores.length === 1 && rec.effects.filter((x) => x === "FT").length === 0,
        JSON.stringify(rec.scores));
    }
    {
      const ls = liveScore(live);
      check("and-one display converges",
        adapter.viz.score.display.A === ls.A && adapter.viz.score.display.B === ls.B,
        `${adapter.viz.score.display.A}–${adapter.viz.score.display.B} vs ${ls.A}–${ls.B}`);
    }

    // ---- Test F: 4x torture over real chunks ----
    say("Test F — 4x torture (40 real chunks)");
    t = fresh(() => setupAt(stage, seed, 1));
    ({ live, target, adapter } = t);
    adapter.setSpeed(4);
    adapter.consume(live, target);
    let lastGroup = null;
    for (let k = 0; k < 40; k++) {
      const chunk = window.POEngine.liveNext(live);
      if (!chunk) break;
      adapter.consume(live, chunk);
      await drain(adapter, k % 10 === 0 ? paintFor(live, adapter) : null, 60000);
      if (k % 10 === 0) {
        const ls = liveScore(live);
        check(`4x chunk ${k}: display matches sim`,
          adapter.viz.score.display.A === ls.A && adapter.viz.score.display.B === ls.B,
          `${adapter.viz.score.display.A}–${adapter.viz.score.display.B} vs ${ls.A}–${ls.B}`);
      }
      if (adapter.lastGroup) lastGroup = adapter.lastGroup;
    }
    adapter.setSpeed(1);
    {
      const ls = liveScore(live);
      check("4x: final display equals authoritative score",
        adapter.viz.score.display.A === ls.A && adapter.viz.score.display.B === ls.B,
        `${adapter.viz.score.display.A}–${adapter.viz.score.display.B} vs ${ls.A}–${ls.B}`);
      check("4x: no duplicate groups", adapter.stats.groups === adapter.seenIds.size,
        `groups:${adapter.stats.groups} unique:${adapter.seenIds.size}`);
      // Presentation must track authority — with one legitimate exception:
      // a terminal DREB group is tagged with the shooting side (the depicted
      // possession) while the live ball correctly flips to the rebounding
      // side. Accept the flip when the summary names that side's rebounder.
      // (Calibrated 12.2: the documented opening-tip draw reshuffled seeded
      // games, so seed 11's 40th chunk now ends exactly this way.)
      let okPoss = !!lastGroup && adapter.viz.possession.team === lastGroup.offense;
      let possWhy = `${adapter.viz.possession.team} vs ${lastGroup && lastGroup.offense}`;
      if (!okPoss && lastGroup && /reboundType:DREB/.test(lastGroup.summary || "")) {
        const rm = /rebounder:([AB])-+/.exec(lastGroup.summary || "");
        okPoss = !!rm && adapter.viz.possession.team === rm[1];
        possWhy += ` (DREB flip to ${rm && rm[1]})`;
      }
      check("4x: presentation possession matches last authoritative group", okPoss, possWhy);
      state.torture = {
        maxPending: adapter.stats.maxPending, dropped: adapter.stats.dropped,
        unsupported: adapter.stats.unsupported, fed: adapter.stats.fed,
        final: `${ls.A}–${ls.B}`,
      };
      say(`4x report — fed:${adapter.stats.fed} maxPending:${adapter.stats.maxPending} dropped:${adapter.stats.dropped} unsupported:${adapter.stats.unsupported} final:${ls.A}–${ls.B}`);
    }

    // ---- Test G: skip safety mid-event ----
    say("Test G — skip safety");
    const snapOf = (a) => ({
      score: [a.viz.score.display.A, a.viz.score.display.B],
      owner: a.viz.ball.ownerId(), ballState: a.viz.ball.state,
      team: a.viz.possession.team, flips: a.viz.possession.flips,
      attackLeft: a.viz.possession.attackLeft, fx: a.viz.effects.count,
    });
    async function cancelScenario(label, idx, inFlight) {
      const tt = fresh(() => setupAt(stage, seed, idx));
      const ad = tt.adapter, lv = tt.live;
      instrument(ad.viz);
      ad.consume(lv, tt.target);
      const t0 = performance.now();
      while (!inFlight(ad) && performance.now() - t0 < 20000) await sleep(50);
      check(`${label}: reached the in-flight moment`, inFlight(ad), "state never observed");
      await sleep(120);
      ad.onSkip(lv);
      const snap = snapOf(ad);
      await sleep(800);
      const snap2 = snapOf(ad);
      check(`${label}: no delayed mutation after skip`,
        JSON.stringify(snap) === JSON.stringify(snap2), JSON.stringify(snap2));
      check(`${label}: queue drained, no effects leak`,
        ad.pending.length === 0 && ad.viz.queue.length === 0 &&
        ad.viz.queue.current === null && ad.viz.effects.count === 0,
        `pending:${ad.pending.length} q:${ad.viz.queue.length} fx:${ad.viz.effects.count}`);
      ad.dispose();
      if (cur === ad) cur = null;
    }
    await cancelScenario("G1 STEAL", found.steal, (ad) => !!ad.viz.ball._pickup);
    await cancelScenario("G2 BLOCK", found.block,
      (ad) => ad.viz.ball.state === "SHOOTING" && !!(ad.viz.ball._shot && ad.viz.ball._shot.blocked));
    await cancelScenario("G3 FREE_THROW", found.ft,
      (ad) => ad.viz.ball.state === "SHOOTING" && !!(ad.viz.ball._shot && !ad.viz.ball._shot.blocked));

    say(`PHASE 7 COMPLETE — seed:${seed} fixtureB:${state.fixtureB} ` +
      `torture:${JSON.stringify(state.torture)} ` +
      `checks:${state.checks.filter((c) => c.ok).length}/${state.checks.length} green`);
    state.done = true;
  } catch (e) {
    state.error = String(e);
    say(`ERROR — ${e.message} (sim itself unaffected)`);
  } finally {
    Math.random = savedRandom;
  }
  return { state };
}
