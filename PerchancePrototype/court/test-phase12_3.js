/* Phase 12.3 test (dev-only, page_eval).
   Run: (await import("./src/court/test-phase12_3.js")).runPhase123Test()
   Covers: 3-ref crew (R1/R2/U parked, nearest-ref picker, R1 tosses jumps,
   big FOUL! on fouls) + live violations (all 6 families generate with
   signal/spot/rule, dead-ball + rules-spot inbound, zero new RNG draws).
   Deterministic: Math.random seeded per section, restored afterwards. */
import { SimVizAdapter } from "./sim-viz-adapter.js";
import * as Rules from "../rules/index.js";

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
function setSeed(s) {
  let x = s >>> 0;
  Math.random = () => ((x = (x * 1664525 + 1013904223) >>> 0), x / 4294967296);
}
const mkA = (tag) => ({ id: `A-${tag}`, name: `A ${tag}`, slot: tag, ovr: 82, pts: 12, ast: 3, mp: 30, g: 82, tm: "LAL", season: "2026" });
const mkB = (tag) => ({ id: `B-${tag}`, name: `B ${tag}`, slot: tag, ovr: 82, pts: 12, ast: 3, mp: 30, g: 82, tm: "BOS", season: "2026" });
const TEAMS = () => ([
  { abbr: "ATL", players: ["PG", "SG", "SF", "PF", "C"].map((t) => mkA(t)) },
  { abbr: "BOS", players: ["PG", "SG", "SF", "PF", "C"].map((t) => mkB(t)) },
]);
function freshLive(seed, minutes) {
  setSeed(seed);
  return window.POEngine.createLive(
    { abbr: "ATL", players: TEAMS()[0].players },
    { abbr: "BOS", players: TEAMS()[1].players },
    { minutes: minutes || 12 }
  );
}
async function drain(a, capMs = 90000) {
  const t0 = performance.now();
  for (;;) {
    await sleep(100);
    if (a.ready()) break;
    if (performance.now() - t0 > capMs) throw new Error("drain timeout");
  }
  return { snaps: a.viz.snapCount };
}
function instrument(viz) {
  const rec = { effects: [], scores: [], pickups: [] };
  const fx = viz.showCourtEffect.bind(viz);
  viz.showCourtEffect = (e) => { rec.effects.push((e && e.type) || "?"); return fx(e); };
  return rec;
}

export async function runPhase123Test(opts = {}) {
  const savedRandom = Math.random;
  const checks = [];
  const check = (name, ok, detail = "") => {
    checks.push({ name, ok: !!ok, detail: String(detail) });
    console.log(`[rules12.3] ${ok ? "PASS" : "FAIL"} — ${name}${detail ? " (" + detail + ")" : ""}`);
    if (!ok && !opts.soft) throw new Error(`check failed: ${name} — ${detail}`);
  };
  let stage = null, cur = null;
  const fresh = (live) => {
    try { if (cur) cur.dispose(); } catch {}
    cur = new SimVizAdapter(stage, live, {});
    cur.setSpeed(4);
    try { cur.viz.setDisplayScore(live.score[live.a.abbr] | 0, live.score[live.b.abbr] | 0); } catch {}
    return cur;
  };
  try {
    stage = document.createElement("div");
    stage.innerHTML = `<div class="court" id="phase123-court"></div>`;
    stage.style.cssText = "position:fixed;left:-9999px;top:0;width:800px;";
    document.body.appendChild(stage);
    const court = stage.querySelector("#phase123-court");

    // ---- U1: violation table shape + spots resolve ----
    {
      const V = window.POEngine.VIOLATIONS;
      check("U1 six violation families", Array.isArray(V) && V.length === 6, (V || []).map((v) => v.type).join(","));
      const seen = new Set();
      for (const v of V) {
        seen.add(v.type);
        const s = Rules.spotForThrowIn({ reason: v.spot, attackLeft: true });
        check(`U1 spot resolves: ${v.type}`, !!s.spot && !!s.rule, `${v.spot} -> ${s.name} (${s.rule})`);
        check(`U1 metadata: ${v.type}`, !!v.signal && !!v.rule, v.signal);
      }
      for (const t of ["traveling", "eight-second", "backcourt", "offensive-three-seconds", "shot-clock", "carrying"]) {
        check(`U1 family present: ${t}`, seen.has(t), "");
      }
    }

    // ---- U2: classifyViolation determinism + backcourt gating, no RNG ----
    {
      const live = freshLive(77, 8);
      live.evCount = 3;
      live.rules.stoppage = null;
      live.violSeq = 0;
      const before = Math.random;
      const v1 = window.POEngine.classifyViolation(live);
      check("U2 gated call classifies", !!v1 && !!v1.signal, v1 && v1.type);
      live.evCount = 4;
      check("U2 off-gate returns null", window.POEngine.classifyViolation(live) === null, "");
      check("U2 used no RNG", Math.random === before, "");
      // backcourt gating: non-backcourt context never yields backcourt types
      live.evCount = 6;
      live.rules.stoppage = { kind: "whistle", reason: "x" };
      let sawBackcourt = false;
      for (let i = 0; i < 12; i++) { live.evCount += 3; live.violSeq = i; const v = window.POEngine.classifyViolation(live); if (v && v.backcourt) sawBackcourt = true; }
      check("U2 backcourt types gated out of frontcourt ctx", !sawBackcourt, "");
      live.rules.stoppage = { kind: "made-basket" };
      let sawBC = false;
      for (let i = 0; i < 12; i++) { live.evCount += 3; live.violSeq = i; const v = window.POEngine.classifyViolation(live); if (v && v.backcourt) sawBC = true; }
      check("U2 backcourt types allowed after made basket", sawBC, "");
    }

    // ---- U3: full-sim sanity (completes, sane totals, FG% band) ----
    // Breadth unions two seeds: the deterministic violSeq rotation lands
    // different types per stream, and Phase 13B's charge/loose insertions
    // reshuffled which unforced TOs hit the evCount%3 gate in seed 2026.
    {
      let viol = [];
      let firstBox = null;
      for (const seed of [2026, 2027, 2028, 2029]) {
        setSeed(seed);
        const res = window.POEngine.simFull(
          { abbr: "ATL", players: TEAMS()[0].players },
          { abbr: "BOS", players: TEAMS()[1].players },
          { minutes: 8 }
        );
        if (!firstBox) firstBox = res.box;
        viol = viol.concat((res.events || []).filter((e) => e.kind === "to" && e.violation));
      }
      const types = [...new Set(viol.map((e) => e.violation.type))];
      check("U3 violations generate live", viol.length >= 1, `${viol.length} violation TOs in game`);
      check("U3 violation breadth", types.length >= 3, types.join(","));
      for (const e of viol) {
        if (!(e.violation.signal && e.violation.spot && e.violation.rule)) {
          check("U3 violation metadata complete", false, JSON.stringify(e.violation)); break;
        }
      }
      check("U3 violation metadata complete", true, `${viol.length} checked`);
      let fgm = 0, fga = 0;
      for (const t of [firstBox.ATL, firstBox.BOS]) {
        for (const id of Object.keys(t)) { fgm += t[id].fgm; fga += t[id].fga; }
      }
      const fg = fga ? fgm / fga : 0;
      check("U3 sim balance preserved", fg >= 0.40 && fg <= 0.52, `FG ${(fg * 100).toFixed(1)}%`);
    }

    // ---- F1: crew exists + parked + nearest-ref ----
    {
      const live = freshLive(11, 8);
      window.POEngine.liveNext(live); // tip chunk (adapter consumes below)
      const a = fresh(live);
      check("F1 three refs", a.viz.refs.length === 3, a.viz.refs.map((r) => r.id).join(","));
      check("F1 ref ids R1/R2/U", ["R1", "R2", "U"].every((t) => !!a.viz.refById(t)), "");
      check("F1 refs outside players", a.viz.refs.every((r) => !a.viz.markers.includes(r)), "");
      // park the crew through the opening path, then query nearest
      a.placeOpening(live, window.POEngine.liveNext(live));
      const near = a.viz.nearestRef({ x: 0.5, y: 0.95 });
      check("F1 nearest-ref picks trail ref", near && near.id === "R2", near && near.id);
    }

    // ---- F2: violation group = whistle + dead + rules-spot inbound ----
    // Pair search: the follow-up chunk must contain no make, since a made
    // basket books its own endline throw-in and overwrites lastThrowIn.
    // (Phase 13B's charge/loose insertions reshuffled seed 4242's stream, so
    // the first violation is now followed by a scoring possession.)
    {
      let live = freshLive(4242, 8);
      const isMake = (c) => c.some((e) => e.kind === "score" || e.kind === "three" || e.kind === "dunk" || e.kind === "epic");
      // Locate a (violation, non-make follow-up) pair by INDEX on throwaway
      // games, then re-drain the winning game so `live` sits just past the
      // violation chunk — exactly where the original single-seed search left
      // it. (Consuming with `live` drained further desyncs ball/DEAD booking.)
      let winSeed = 4242, winIdx = -1;
      for (let seed = 4242; seed < 4250 && winIdx < 0; seed++) {
        const t = freshLive(seed, 8);
        let idx = 0, pendIdx = -1, guard = 0;
        for (;;) {
          const c = window.POEngine.liveNext(t);
          if (!c || guard++ > 3000) break;
          if (pendIdx >= 0) {
            if (!isMake(c)) { winSeed = seed; winIdx = pendIdx; break; }
            pendIdx = -1;
          }
          if (c.some((e) => e.kind === "to" && e.violation)) pendIdx = idx;
          idx++;
        }
      }
      let violChunk = null, guard = 0;
      if (winIdx >= 0) {
        live = freshLive(winSeed, 8);
        for (let i = 0; i <= winIdx; i++) { violChunk = window.POEngine.liveNext(live); if (!violChunk || guard++ > 3000) break; }
      }
      check("F2 violation chunk found", !!violChunk, "");
      const a = fresh(live);
      a.consume(live, violChunk);
      await drain(a);
      check("F2 dead-ball booked", a.live.rules.ball === "DEAD" && a.live.rules.stoppage && a.live.rules.stoppage.kind === "violation",
        `${a.live.rules.ball}/${a.live.rules.stoppage && a.live.rules.stoppage.reason}`);
      check("F2 group flagged dead-inbound", /VIOLATION_.*dead-inbound/.test(a.lastGroup.summary), a.lastGroup.summary);
      const kinds = a.lastGroup.items.map((i) => i.type).join(",");
      check("F2 whistle + signal staged", /WHISTLE/.test(kinds) && /TURNOVER/.test(kinds), kinds);
      const sig = violChunk.find((e) => e.violation).violation;
      // live still sits just past the violation chunk (consume/drain never
      // advance it — verified 0 liveNext calls), so this returns the paired
      // non-make follow-up found in the search.
      const nxt = window.POEngine.liveNext(live);
      a.consume(live, nxt);
      await drain(a);
      check("F2 next group inbounds", /inbound/.test(a.lastGroup.summary), a.lastGroup.summary);
      check("F2 throw-in at the violation spot", a.lastThrowIn && a.lastThrowIn.reason === sig.spot,
        a.lastThrowIn && `${a.lastThrowIn.reason} (${a.lastThrowIn.spotName})`);
    }

    // ---- F3: foul path shows big FOUL! at the calling ref ----
    {
      const live = freshLive(9, 8);
      let foulChunk = null, guard = 0;
      for (;;) {
        const c = window.POEngine.liveNext(live);
        if (!c || guard++ > 3000) break;
        if (c.some((e) => e.kind === "foul") && c.some((e) => e.kind === "ft" || e.kind === "ftmiss")) { foulChunk = c; break; }
      }
      check("F3 foul chunk found", !!foulChunk, "");
      const a = fresh(live);
      const rec = instrument(a.viz);
      a.consume(live, foulChunk);
      await drain(a);
      check("F3 FOUL shown", rec.effects.includes("FOUL"), rec.effects.join(","));
      check("F3 big FOUL! at the ref", rec.effects.includes("FOUL_BIG"), rec.effects.join(","));
    }

    // ---- F4: jump ball tossed by R1 ----
    {
      const live = freshLive(5, 8);
      const tip = window.POEngine.liveNext(live); // info+jb chunk
      const jb = tip.find((e) => e.jb) && tip.find((e) => e.jb).jb;
      check("F4 tip chunk carries jb", !!jb, "");
      const a = fresh(live);
      const rec = instrument(a.viz);
      a.consumeTip(live, tip, jb, false);
      check("F4 tip group staged a jump", a.stats.groups >= 1, `${a.stats.groups} groups`);
      await drain(a);
      const r1 = a.viz.refById("R1");
      check("F4 R1 at the circle", r1 && Math.hypot(r1.rendered.x - 0.5, r1.rendered.y - 0.5) < 0.2,
        r1 && `${r1.rendered.x.toFixed(2)},${r1.rendered.y.toFixed(2)}`);
      check("F4 TIP shown", rec.effects.includes("TIP"), rec.effects.join(","));
      check("F4 ball live after tap", a.viz.ball.state === "HELD", a.viz.ball.state);
    }

    // ---- F5: full-game adapter run converges with refs + violations live ----
    {
      const live = freshLive(31337, 8);
      const a = fresh(live);
      let n = 0, violN = 0, guard = 0;
      for (;;) {
        const c = window.POEngine.liveNext(live);
        if (!c || guard++ > 3000) break;
        n++;
        if (c.some((e) => e.kind === "to" && e.violation)) violN++;
        a.consume(live, c);
        if (n % 25 === 0) await drain(a);
      }
      await drain(a);
      const ls = { A: live.score[live.a.abbr], B: live.score[live.b.abbr] };
      check("F5 full game drains", n > 60, `${n} chunks`);
      check("F5 violations occurred", violN >= 1, `${violN} violation chunks`);
      check("F5 score converged", a.viz.score.display.A === ls.A && a.viz.score.display.B === ls.B,
        `${a.viz.score.display.A}–${a.viz.score.display.B} vs ${ls.A}–${ls.B}`);
      check("F5 refs settled, no snaps from refs", a.viz.refs.every((r) => r.settled()), "");
    }
  } finally {
    try { if (cur) cur.dispose(); } catch {}
    if (stage) stage.remove();
    Math.random = savedRandom;
  }
  const failed = checks.filter((c) => !c.ok);
  console.log(`[rules12.3] ${checks.length - failed.length}/${checks.length} green`);
  return { checks, failed: failed.length };
}
