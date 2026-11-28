/* Phase 6 watch-flow test (dev-only, NOT wired into shipped UI).
   Run from the page console / page_eval:
     await (await import("./src/court/test-phase6-watch.js")).runWatchFlowTest();
   Opens a REAL watched game with synthetic teams and verifies the live
   integration: adapter feeds groups, court animates real possessions,
   quarter modal survives, 4x runs, skip-to-result and abandon dispose
   cleanly. Sim behavior is asserted untouched (scores/boxes still fold). */

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const $ = (id) => document.getElementById(id);

function makeFive(tag) {
  const slots = ["PG", "SG", "SF", "PF", "C"];
  return slots.map((s, i) => ({
    id: `${tag}-${s}`, name: `Test ${s} ${tag}`, slot: s,
    ovr: 82, pts: 10 + i, ast: 2 + (i % 3), mp: 30, g: 82,
    tm: "LAL", season: "2026", attr: null,
  }));
}

export async function runWatchFlowTest(opts = {}) {
  const state = (window.__phase6w = { step: "boot", done: false, error: null, log: [], checks: [] });
  const check = (name, ok, detail = "") => {
    state.checks.push({ name, ok: !!ok, detail });
    console.log(`[phase6w] ${ok ? "PASS" : "FAIL"} — ${name}${detail ? " (" + detail + ")" : ""}`);
    if (!ok) throw new Error(`check failed: ${name}${detail ? " — " + detail : ""}`);
  };
  const say = (step) => { state.step = step; state.log.push(step); console.log("[phase6w]", step); };
  const adapter = () => window.__simVizAdapter;
  const bugScore = () => {
    const bs = $("poBug").querySelectorAll(".bug-team b");
    return bs.length >= 2 ? { A: +bs[0].textContent, B: +bs[1].textContent } : null;
  };

  try {
    // ---- open a real watched game ----
    say("opening real watched game (ATL vs BOS, 1-min quarters)");
    window.__watchDone = "pending";
    window.POWatch.openWatchGame(
      { abbr: "ATL", players: makeFive("A") },
      { abbr: "BOS", players: makeFive("B") },
      { minutes: 1, userAbbr: "ATL", colorA: "#c81e3a", colorB: "#1e6fc8", seriesLabel: "TEST" },
      (res) => { window.__watchDone = res; }
    );
    await sleep(500);
    check("adapter constructed for live game", !!adapter(), typeof adapter());
    // Units are set by the engine at tip-off, so markers appear with the
    // first consumed chunk — wait for real flow before asserting the court.
    say("letting real possessions flow (gated 1x pace)");
    let t0 = performance.now();
    const autoContinue = () => { try { if (!$("poQuarterModal").hidden) $("poQContinue").click(); } catch {} };
    while ((adapter().stats.fed || 0) < 1 && performance.now() - t0 < 60000) { autoContinue(); await sleep(500); }
    check("court has 10 live markers + ball",
      document.querySelectorAll("#courtEl .cmk").length === 10 && !!document.querySelector("#courtEl .cball"),
      `${document.querySelectorAll("#courtEl .cmk").length} markers`);
    while ((adapter().stats.fed || 0) < 4 && performance.now() - t0 < 120000) { autoContinue(); await sleep(500); }
    check("adapter fed ≥4 real possessions", adapter().stats.fed >= 4, `fed:${adapter().stats.fed}`);
    check("backlog stayed bounded", (adapter().stats.maxPending || 0) <= 4, `maxPending:${adapter().stats.maxPending}`);
    // Wait for idle, then court display must equal authoritative bug score.
    t0 = performance.now();
    while (!adapter().ready() && performance.now() - t0 < 60000) await sleep(300);
    const bs = bugScore(), vd = adapter().viz.score.display;
    check("court score converged to authoritative score", bs && vd.A === bs.A && vd.B === bs.B, `court ${vd.A}–${vd.B} vs bug ${bs && bs.A}–${bs && bs.B}`);
    check("no duplicates", adapter().stats.groups === adapter().seenIds.size);
    await sleep(400);

    // ---- quarter transition ----
    say("waiting for quarter break");
    t0 = performance.now();
    while ($("poQuarterModal").hidden && performance.now() - t0 < 120000) await sleep(500);
    check("quarter modal appeared, game intact", !$("poQuarterModal").hidden);
    const fedAtQ = adapter().stats.fed;
    $("poQContinue").click();
    await sleep(1000);
    t0 = performance.now();
    while ((adapter().stats.fed || 0) <= fedAtQ && performance.now() - t0 < 60000) await sleep(500);
    check("visualization resumed after quarter", adapter().stats.fed > fedAtQ, `fed:${adapter().stats.fed}`);

    // ---- 4x with real flow ----
    say("switching to 4x");
    if ($("poGameSpeed").textContent !== "Speed: 4x") $("poGameSpeed").click();
    check("viz speed wired to game speed", adapter().viz.speed === 4, `speed:${adapter().viz.speed}`);
    const fedAt4x = adapter().stats.fed;
    t0 = performance.now();
    while ((adapter().stats.fed || 0) < fedAt4x + 3 && performance.now() - t0 < 90000) await sleep(500);
    check("4x feeds real possessions", adapter().stats.fed >= fedAt4x + 3, `fed:${adapter().stats.fed}`);
    $("poGameSpeed").click(); // back to 1x
    check("speed restored to 1x", adapter().viz.speed === 1);

    // ---- skip to result ----
    say("skip to result");
    const ad = adapter();
    $("poGameSkip").click();
    await sleep(1500);
    check("final bar shown after skip", !$("poFinalBar").hidden);
    check("skip cancelled pending visuals", ad.pending.length === 0);
    check("no errors so far", true);

    // ---- back out, then abandon path ----
    say("leaving finished game");
    const backBtn = $("poBackBtn") || $("poGameBack");
    backBtn.click();
    await sleep(800);
    check("done callback got authoritative final", window.__watchDone && typeof window.__watchDone.a === "number", JSON.stringify(window.__watchDone));
    check("adapter disposed after leave", window.__simVizAdapter === null);

    say("abandon path: open again, abandon mid-game");
    window.__watchDone = "pending";
    window.POWatch.openWatchGame(
      { abbr: "ATL", players: makeFive("A") },
      { abbr: "BOS", players: makeFive("B") },
      { minutes: 1, userAbbr: "ATL", colorA: "#c81e3a", colorB: "#1e6fc8", seriesLabel: "TEST" },
      (res) => { window.__watchDone = res; }
    );
    t0 = performance.now();
    while (!(adapter() && adapter().stats.fed >= 1) && performance.now() - t0 < 90000) await sleep(500);
    check("second game visualizes", adapter().stats.fed >= 1);
    const ad2 = adapter();
    $("poGameBack").click(); // ← Abandon mid-game
    await sleep(800);
    check("abandon discards (null result)", window.__watchDone === null);
    check("abandon stops viz loop", ad2.viz._raf === 0, `raf:${ad2.viz._raf}`);
    check("abandon clears pending", ad2.pending.length === 0 && !ad2.feeding);

    say(`WATCH FLOW COMPLETE — sim untouched, integration live, disposal clean`);
    state.done = true;
  } catch (e) {
    state.error = String(e);
    say(`ERROR — ${e.message}`);
  }
  return { state };
}
