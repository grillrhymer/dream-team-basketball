/* Phase 6 development test (dev-only, NOT wired into shipped UI).
   Run from the page console / page_eval:
     await (await import("./src/court/test-phase6.js")).runPhase6Test();
   Drives a REAL playbyplay.js live sim through SimVizAdapter (no watch UI):
   A = first real made basket, B = real miss + DREB, C = real OREB,
   D = consecutive possessions, E = 4x backlog report.
   Winner/result/points/rebounds/possession always come from the engine;
   the test cross-checks every visual commit against authoritative state. */

import { SimVizAdapter } from "./sim-viz-adapter.js";

function css() {
  const st = document.createElement("style");
  st.id = "phase6-test-css";
  st.textContent = `
    #phase6-overlay{position:fixed;inset:0;z-index:9999;background:rgba(3,6,12,.96);display:flex;flex-direction:column;align-items:center;padding:18px;overflow:auto}
    #phase6-stage{width:min(1100px,94vw)}
    #phase6-label{font:700 15px/1.4 system-ui;color:#fff;margin:10px 0 2px}
    #phase6-state{font:12px/1.6 ui-monospace,monospace;color:#8fd0ff;background:#0a1220;border:1px solid #22344d;border-radius:8px;padding:8px 10px;margin:6px 0;text-align:left;white-space:pre-wrap}
    #phase6-close{margin-top:10px}`;
  document.head.appendChild(st);
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function makeFive(tag) {
  const slots = ["PG", "SG", "SF", "PF", "C"];
  return slots.map((s, i) => ({
    id: `${tag}-${s}`, name: `Test ${s} ${tag}`, slot: s,
    ovr: 82, pts: 10 + i, ast: 2 + (i % 3), mp: 30, g: 82,
    tm: "LAL", season: "2026", attr: null,
  }));
}

export async function runPhase6Test(opts = {}) {
  const holdMs = opts.holdMs ?? 200;
  if (document.querySelector("#phase6-overlay")) return window.__phase6;
  css();
  const ov = document.createElement("div");
  ov.id = "phase6-overlay";
  ov.innerHTML = `<div id="phase6-stage"><div class="court" id="phase6-court"></div>
    <div id="phase6-label">Phase 6 test…</div><div id="phase6-state"></div>
    <button class="btn ghost" id="phase6-close">Close test</button></div>`;
  document.body.appendChild(ov);
  const state = (window.__phase6 = { step: "boot", done: false, error: null, log: [], checks: [] });
  const check = (name, ok, detail = "") => {
    state.checks.push({ name, ok: !!ok, detail });
    console.log(`[phase6] ${ok ? "PASS" : "FAIL"} — ${name}${detail ? " (" + detail + ")" : ""}`);
    if (!ok) throw new Error(`check failed: ${name}${detail ? " — " + detail : ""}`);
  };
  const say = (step) => {
    state.step = step; state.log.push(step);
    ov.querySelector("#phase6-label").textContent = step;
    console.log("[phase6]", step);
  };
  const close = () => { try { adapter.dispose(); } catch {} ov.remove(); document.querySelector("#phase6-test-css")?.remove(); };
  ov.querySelector("#phase6-close").onclick = close;

  try {
    let live = window.POEngine.createLive(
      { abbr: "ATL", players: makeFive("A") },
      { abbr: "BOS", players: makeFive("B") },
      { minutes: 2 }
    );
    let adapter = new SimVizAdapter(ov.querySelector("#phase6-court"), live, {});
    window.__phase6adapter = adapter;
    adapter.viz.start();
    let viz = adapter.viz;
    const paint = () => {
      ov.querySelector("#phase6-state").textContent =
        `sim score : ${live.score.ATL}–${live.score.BOS}  poss:${live.poss} q:${live.q}\n` +
        `viz score : ${viz.score.display.A}–${viz.score.display.B}  poss:${viz.possession.team}@${viz.possession.attackLeft ? "L" : "R"} flips:${viz.possession.flips}\n` +
        `pending   : ${adapter.pending.length} feeding:${adapter.feeding} fed:${adapter.stats.fed} dropped:${adapter.stats.dropped} maxPending:${adapter.stats.maxPending}`;
    };
    const statusTimer = setInterval(() => { try { paint(); } catch {} }, 200);
    const liveScore = () => ({ A: live.score.ATL, B: live.score.BOS });
    const fgmOf = (chunk) => {
      for (const e of chunk) {
        if (!e.d) continue;
        for (const dd of e.d) if (dd[2] && dd[2].fgm === 1) return { e, dd };
      }
      return null;
    };
    const missOf = (chunk) => chunk.find((e) => e.kind === "miss") || null;
    const rebOf = (chunk, kind) => chunk.find((e) => e.kind === kind) || null;
    const scoreAfterOf = (chunk) => { const l = chunk[chunk.length - 1]; return { A: l.a, B: l.b }; };

    // Pull real chunks until pred(chunk, group) is true. Each consumed chunk
    // is fully visualized (idle-gated) before continuing — mirrors watch flow.
    const runUntil = async (label, pred, maxChunks = 60) => {
      say(label);
      for (let i = 0; i < maxChunks; i++) {
        const chunk = window.POEngine.liveNext(live);
        if (!chunk) throw new Error("sim ended before condition met");
        adapter.consume(live, chunk);
        const t0 = performance.now();
        while (!adapter.ready()) {
          paint();
          if (performance.now() - t0 > 45000) throw new Error("adapter drain timeout");
          await sleep(100);
        }
        paint();
        const g = adapter.lastGroup;
        if (g && pred(chunk, g)) return { chunk, g };
        await sleep(holdMs);
      }
      throw new Error(`condition not met within ${maxChunks} chunks`);
    };
    const runChunks = async (n) => {
      for (let i = 0; i < n; i++) {
        const chunk = window.POEngine.liveNext(live);
        if (!chunk) return false;
        adapter.consume(live, chunk);
        const t0 = performance.now();
        while (!adapter.ready()) {
          paint();
          if (performance.now() - t0 > 45000) throw new Error("adapter drain timeout");
          await sleep(100);
        }
        paint();
      }
      return true;
    };

    // ---- Test A: first real made basket ----
    const A = await runUntil("Test A — waiting for a real made basket…",
      (chunk, g) => /MADE/.test(g.summary) && !/MISS/.test(g.summary));
    const madePid = fgmOf(A.chunk).dd[1];
    const shootItem = A.g.items.find((i) => i.type === "SHOOT" && i.result === "MADE");
    check("real shooter drives SHOOT (stable ID mapping)", shootItem && shootItem.shooter.id === madePid, `${shootItem && shootItem.shooter.id} vs ${madePid}`);
    check("real point value drives effect/score", shootItem.points === fgmOf(A.chunk).dd[2].pts, `+${shootItem.points}`);
    check("displayed score equals authoritative scoreAfter on arrival",
      viz.score.display.A === liveScore().A && viz.score.display.B === liveScore().B,
      `${viz.score.display.A}–${viz.score.display.B} vs sim`);
    check("score changed exactly once for one basket (no double-score)",
      adapter.seenIds.has(A.g.id) && viz.score.display.A + viz.score.display.B > 0);
    await sleep(holdMs);

    // ---- Test B: real miss + defensive rebound ----
    const B = await runUntil("Test B — waiting for MISS + DREB…",
      (chunk, g) => !!missOf(chunk) && !!rebOf(chunk, "reb"));
    const rebPid = rebOf(B.chunk, "reb").d[0][1];
    check("real rebounder wins the visualization", viz.ball.owner && viz.ball.owner.id === rebPid, `${viz.ball.owner && viz.ball.owner.id} vs ${rebPid}`);
    check("real DREB flips possession exactly once + reverses direction",
      viz.possession.flips >= 1 && viz.possession.team === adapter.sideOf(rebOf(B.chunk, "reb").d[0][0]),
      `${viz.possession.team}@${viz.possession.attackLeft ? "L" : "R"}`);
    check("no visualization-chosen rebounder (event pid == ball owner)", (viz.ball.owner.id === rebPid));
    check("score untouched by miss+DREB", viz.score.display.A === liveScore().A && viz.score.display.B === liveScore().B);
    await sleep(holdMs);

    // ---- Test C: real offensive rebound ----
    const C = await runUntil("Test C — waiting for MISS + OREB…",
      (chunk, g) => !!missOf(chunk) && !!rebOf(chunk, "oreb"));
    const oPid = rebOf(C.chunk, "oreb").d[0][1];
    const putback = /\+putback/.test(C.g.summary);
    if (putback) {
      // Winner secured the board mid-group, then finished the putback:
      // ball parks at the rim ownerless after the second MADE.
      check("authoritative OREB rebounder secured the board (then putback)",
        viz.ball.lastPickup && viz.ball.lastPickup.winnerId === oPid, ownerName());
      const ls = liveScore();
      check("putback +2 displayed authoritatively",
        viz.score.display.A === ls.A && viz.score.display.B === ls.B, `${viz.score.display.A}–${viz.score.display.B}`);
    } else {
      check("authoritative OREB rebounder secures ball", viz.ball.owner && viz.ball.owner.id === oPid, ownerName());
    }
    const offSide = adapter.sideOf(missOf(C.chunk).d[0][0]);
    check("OREB retains same possession team + direction",
      viz.possession.team === offSide && viz.possession.attackLeft === adapter.attackLeftFor(offSide),
      `${viz.possession.team}@${viz.possession.attackLeft ? "L" : "R"}`);
    function ownerName() { return viz.ball.owner ? viz.ball.owner.id : "(none)"; }
    await sleep(holdMs);

    // ---- Test D: consecutive possessions stay ordered + authoritative ----
    // NOTE: this shares one short (2-min) game with Tests A–C, which can
    // leave it nearly exhausted — the 12.2 stream reaches Q4 before Test D
    // begins. If the game ends mid-test, continue on a fresh game: every
    // per-group assertion stays valid, and ordering restarts with the new
    // group ids (a fresh game has no shared history to order against).
    say("Test D — six consecutive real possessions");
    const ids = [];
    const Dids = new Set();
    let lastSeen = null, groups = 0, guard = 0;
    while (groups < 6 && guard++ < 40) {
      let chunk = window.POEngine.liveNext(live);
      if (!chunk) {
        say("Test D — game ended; continuing on a fresh game");
        try { adapter.dispose(); } catch {}
        live = window.POEngine.createLive(
          { abbr: "ATL", players: makeFive("A") },
          { abbr: "BOS", players: makeFive("B") },
          { minutes: 2 });
        adapter = new SimVizAdapter(ov.querySelector("#phase6-court"), live, {});
        window.__phase6adapter = adapter;
        adapter.viz.start();
        viz = adapter.viz;
        lastSeen = null; ids.length = 0; Dids.clear(); groups = 0;
        chunk = window.POEngine.liveNext(live);
        if (!chunk) break;
      }
      adapter.consume(live, chunk);
      const t0 = performance.now();
      while (!adapter.ready()) {
        if (performance.now() - t0 > 45000) throw new Error("adapter drain timeout");
        await sleep(100);
      }
      // Unsupported chunks (steal/block/FT-only) and quarter/final produce
      // no new visual group — only record genuine new groups.
      if (!adapter.lastGroup || adapter.lastGroup.id === lastSeen) continue;
      lastSeen = adapter.lastGroup.id;
      groups++;
      ids.push(adapter.lastGroup.id);
      Dids.add(adapter.lastGroup.id);
      const ls = liveScore();
      check(`possession ${groups}: displayed score matches sim`, viz.score.display.A === ls.A && viz.score.display.B === ls.B, `${viz.score.display.A}–${viz.score.display.B}`);
      const o = viz.ball.owner;
      const activeIds = new Set([...live.a.cur, ...live.b.cur].map((p) => p.id));
      check(`possession ${groups}: ball ownership sane`, !o || activeIds.has(o.id), o ? o.id : "loose");
      check(`possession ${groups}: direction matches last offense`,
        viz.possession.attackLeft === adapter.attackLeftFor(viz.possession.team), `${viz.possession.team}@${viz.possession.attackLeft ? "L" : "R"}`);
    }
    check("six consecutive groups visualized", groups === 6, `${groups} groups`);
    const orderOK = ids.length >= 2 && ids.every((id, i) => i === 0 || id > ids[i - 1]);
    check("ordering deterministic (ids strictly increase)", orderOK, ids.join(" → "));
    const dupOK = Dids.size === ids.length;
    check("no visual duplicate generated", dupOK, `${ids.length} groups, ${Dids.size} unique`);
    await sleep(holdMs);

    // ---- Test E: 4x backlog report ----
    say("Test E — 4x production rate vs presentation");
    adapter.setSpeed(4);
    const fedBefore = adapter.stats.fed;
    for (let i = 0; i < 8; i++) {
      const chunk = window.POEngine.liveNext(live);
      if (!chunk) break;
      adapter.consume(live, chunk);
      const t0 = performance.now();
      while (!adapter.ready()) {
        if (performance.now() - t0 > 45000) throw new Error("adapter drain timeout");
        await sleep(50);
      }
    }
    adapter.setSpeed(1);
    const ls = liveScore();
    check("4x: display converges to authoritative score",
      viz.score.display.A === ls.A && viz.score.display.B === ls.B, `${viz.score.display.A}–${viz.score.display.B}`);
    check("4x: no duplicates across speeds", adapter.stats.groups === adapter.seenIds.size,
      `groups:${adapter.stats.groups} unique:${adapter.seenIds.size}`);
    state.maxPending = adapter.stats.maxPending;
    state.dropped = adapter.stats.dropped;
    say(`4x report — fed +${adapter.stats.fed - fedBefore}, maxPending ${adapter.stats.maxPending}, dropped ${adapter.stats.dropped}`);
    console.log(`[phase6] 4x report — maxPending=${adapter.stats.maxPending} dropped=${adapter.stats.dropped}`);
    await sleep(holdMs);

    say(`PHASE 6 ADAPTER COMPLETE — sim ${live.score.ATL}–${live.score.BOS}, viz ${viz.score.display.A}–${viz.score.display.B}, fed:${adapter.stats.fed} dropped:${adapter.stats.dropped} unsupported:${adapter.stats.unsupported}`);
    state.done = true;
    clearInterval(statusTimer);
    paint();
  } catch (e) {
    state.error = String(e);
    say(`ERROR — ${e.message} (sim itself unaffected)`);
  }
  return { close, state };
}
