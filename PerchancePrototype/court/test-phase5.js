/* Phase 5 development test (dev-only, NOT wired into shipped UI).
   Run from the page console / page_eval:
     await (await import("./src/court/test-phase5.js")).runPhase5Test();
   Verifies miss → rebound battle → winner → possession change: DREB flips
   possession + direction exactly once, OREB retains both, pickup is smooth
   (no teleport), DREB/OREB show once secured, cancellation is safe.
   Winner/type/possession arrive as INPUT event data (as they will from the
   sim); the viz only presents them. Sim untouched — pure presentation test. */

import { CourtVisualizer, MARK_BLUE, MARK_RED, LEFT_RIM, RIGHT_RIM, attackRim, defenderSpot } from "./court-viz.js";
import { zonePos, SLOT_ZONES } from "./zones.js";

const SLOTS = ["PG", "SG", "SF", "PF", "C"];
const BLUE_FIVE = [
  { id: "p5-pg", name: "Stephen Curry", slot: "PG", team: "A", num: "30" },
  { id: "p5-sg", name: "Michael Jordan", slot: "SG", team: "A", num: "23" },
  { id: "p5-sf", name: "Scottie Pippen", slot: "SF", team: "A", num: "33" },
  { id: "p5-pf", name: "Charles Barkley", slot: "PF", team: "A", num: "34" },
  { id: "p5-c", name: "Hakeem Olajuwon", slot: "C", team: "A", num: "34" },
];
const RED_FIVE = [
  { id: "p5-pg2", name: "Tim Hardaway", slot: "PG", team: "B", num: "1" },
  { id: "p5-sg2", name: "Clyde Drexler", slot: "SG", team: "B", num: "22" },
  { id: "p5-sf2", name: "Franz Wagner", slot: "SF", team: "B", num: "22" },
  { id: "p5-pf2", name: "Dwight Howard", slot: "PF", team: "B", num: "12" },
  { id: "p5-c2", name: "Shaquille O'Neal", slot: "C", team: "B", num: "32" },
];

function css() {
  const st = document.createElement("style");
  st.id = "phase5-test-css";
  st.textContent = `
    #phase5-overlay{position:fixed;inset:0;z-index:9999;background:rgba(3,6,12,.96);display:flex;flex-direction:column;align-items:center;padding:18px;overflow:auto}
    #phase5-stage{width:min(1100px,94vw)}
    #phase5-score{font:800 22px/1.4 system-ui;color:#fff;margin:8px 0 2px}
    #phase5-score b{color:#ffd75e}
    #phase5-label{font:700 15px/1.4 system-ui;color:#fff;margin:6px 0 2px}
    #phase5-state{font:12px/1.6 ui-monospace,monospace;color:#8fd0ff;background:#0a1220;border:1px solid #22344d;border-radius:8px;padding:8px 10px;margin:6px 0;text-align:left;white-space:pre-wrap}
    #phase5-close{margin-top:10px}`;
  document.head.appendChild(st);
}

const dist = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);

export async function runPhase5Test(opts = {}) {
  const holdMs = opts.holdMs ?? 250;
  if (document.querySelector("#phase5-overlay")) return window.__phase5;
  css();
  const ov = document.createElement("div");
  ov.id = "phase5-overlay";
  ov.innerHTML = `<div id="phase5-stage"><div class="court" id="phase5-court"></div>
    <div id="phase5-score"></div><div id="phase5-label">Phase 5 test…</div><div id="phase5-state"></div>
    <button class="btn ghost" id="phase5-close">Close test</button></div>`;
  document.body.appendChild(ov);
  const state = (window.__phase5 = { step: "boot", done: false, error: null, log: [], checks: [] });
  const check = (name, ok, detail = "") => {
    state.checks.push({ name, ok: !!ok, detail });
    console.log(`[phase5] ${ok ? "PASS" : "FAIL"} — ${name}${detail ? " (" + detail + ")" : ""}`);
    if (!ok) throw new Error(`check failed: ${name}${detail ? " — " + detail : ""}`);
  };
  const say = (step) => {
    state.step = step; state.log.push(step);
    ov.querySelector("#phase5-label").textContent = step;
    console.log("[phase5]", step);
  };
  const paint = () => {
    const q = viz.queue;
    ov.querySelector("#phase5-score").innerHTML =
      `YOU <b>${viz.score.display.A}</b> — <b>${viz.score.display.B}</b> OPP &nbsp;` +
      `<span style="color:#8fd0ff">poss:${viz.possession.team || "—"}@${viz.possession.attackLeft ? "L" : "R"} flips:${viz.possession.flips}</span>`;
    ov.querySelector("#phase5-state").textContent =
      `BallState : ${viz.ball.state}\nballOwner : ${ownerName()}\ncurrent   : ${q.current ? q.current.type : "—"}\nremaining : ${q.length}\neffects   : ${viz.effects.count}`;
    state.ballState = viz.ball.state;
    state.owner = ownerName();
  };
  const nameOf = (m) => { const p = [...BLUE_FIVE, ...RED_FIVE].find((p) => p.id === (m && m.id)); return p ? p.name : "(none)"; };
  const ownerName = () => (viz.ball.owner ? nameOf(viz.ball.owner) : "(none)");

  const el = ov.querySelector("#phase5-court");
  const viz = new CourtVisualizer(el);
  window.__phase5viz = viz;
  viz.mountCourt();
  const blue = {}, red = {};
  for (const p of BLUE_FIVE) { const m = viz.addMarker(p, MARK_BLUE); m.setNumber(p.num); blue[p.slot] = m; }
  for (const p of RED_FIVE) { const m = viz.addMarker(p, MARK_RED); m.setNumber(p.num); red[p.slot] = m; }
  const ball = viz.attachBall();

  let attackLeft = true;
  const placeFormation = () => {
    for (const slot of SLOTS) blue[slot].setPosition(zonePos(SLOT_ZONES[slot], attackLeft));
    const rim = attackRim(attackLeft);
    let di = 0;
    for (const slot of SLOTS) {
      const lateral = (di++ % 2 === 0 ? 1 : -1) * 0.014;
      red[slot].setPosition(defenderSpot(blue[slot].logical, rim, lateral));
    }
    ball.setOwner(blue.PG);
    ball.snapTo({ x: blue.PG.logical.x + 0.024, y: blue.PG.logical.y + 0.017 });
  };
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const drained = () => {
    const q = viz.queue;
    return !q.length && !q.current && viz.allSettled() &&
      ball.state !== "PASSING" && ball.state !== "SHOOTING" && !ball._pickup;
  };
  const drain = async (ms = 30000) => {
    const t0 = performance.now();
    for (;;) {
      paint();
      if (drained()) return;
      if (performance.now() - t0 > ms) throw new Error("queue drain timeout");
      await sleep(60);
    }
  };
  // Post a SHOOT-MISS and wait for the loose ball.
  const shootMiss = async (shooter) => {
    viz.queue.post({ type: "SHOOT", shooter, attackLeft, result: "MISSED", points: 0, team: viz.possession.team });
    await drain();
    check("miss ends FREE with no owner, score untouched",
      ball.state === "FREE" && ball.owner === null, `${ball.state}/${ownerName()}`);
  };
  // Post a REBOUND and observe the whole battle: crash convergence, pickup
  // continuity, owner transitions, effect, possession delta.
  const reboundAndObserve = async (ev) => {
    const t00 = performance.now();
    while (viz.effects.count && performance.now() - t00 < 5000) await sleep(50);
    const center = ev.position ? { ...ev.position }
      : ev.zone ? zonePos(ev.zone, ball.rendered.x < 0.5)
      : { ...ball.rendered };
    const flipsBefore = viz.possession.flips;
    const scoreBefore = { ...viz.score.display };
    const ownerSeq = [];
    let lastOwner = ball.owner ? ball.owner.id : null;
    let maxJump = 0;
    let prevBall = { ...ball.rendered };
    let sawEffect = false;
    let sawEffectText = null;
    const minDist = new Map(viz.markers.map((m) => [m.id, Infinity]));
    viz.queue.post(ev);
    const t0 = performance.now();
    for (;;) {
      paint();
      const o = ball.owner ? ball.owner.id : null;
      if (o !== lastOwner) { ownerSeq.push(o); lastOwner = o; }
      maxJump = Math.max(maxJump, dist(ball.rendered, prevBall));
      prevBall = { ...ball.rendered };
      for (const m of viz.markers) minDist.set(m.id, Math.min(minDist.get(m.id), dist(m.rendered, center)));
      if (viz.effects.count > 0) {
        sawEffect = true;
        const texts = [...el.querySelectorAll(".ceff-text")];
        if (texts.length) sawEffectText = texts[texts.length - 1].textContent;
      }
      if (drained()) break;
      if (performance.now() - t0 > 30000) throw new Error("rebound drain timeout");
      await sleep(16);
    }
    paint();
    const texts = [...el.querySelectorAll(".ceff-text")];
    return {
      center, flipsDelta: viz.possession.flips - flipsBefore,
      scoreAfter: { ...viz.score.display }, scoreMoved:
        viz.score.display.A !== scoreBefore.A || viz.score.display.B !== scoreBefore.B,
      ownerSeq, maxJump, minDist,
      effectPresent: sawEffect || viz.effects.count > 0,
      effectText: sawEffectText || (texts.length ? texts[texts.length - 1].textContent : null),
    };
  };
  const collapsedCount = (obs, radius) => [...obs.minDist.values()].filter((d) => d < radius).length;
  const close = () => { try { viz.stop(); } catch {} ov.remove(); document.querySelector("#phase5-test-css")?.remove(); };
  ov.querySelector("#phase5-close").onclick = close;
  const statusTimer = setInterval(() => { try { paint(); } catch {} }, 150);

  try {
    viz.start();
    viz.setSpeed(1);

    // ---- Test A: defensive rebound, attack LEFT ----
    say("Test A — Blue attacks left: PASS, SF shoots, MISS, Red C boards");
    attackLeft = true;
    placeFormation();
    viz.setPossession("A", true);
    viz.setDisplayScore(25, 23);
    paint();
    await sleep(holdMs);
    viz.queue.postAll([
      { type: "PASS", from: blue.PG, to: blue.SF },
      { type: "MOVE", marker: blue.SF, to: zonePos("LEFT_MID", attackLeft) },
    ]);
    await drain();
    await shootMiss(blue.SF);
    const freePosA = { ...ball.rendered };
    check("miss fell near the attacked (left) rim", dist(ball.rendered, LEFT_RIM) < 0.14, `gap ${dist(ball.rendered, LEFT_RIM).toFixed(3)}`);
    const obsA = await reboundAndObserve({ type: "REBOUND", rebounder: red.C, team: "B", reboundType: "DEFENSIVE" });
    check("winner takes no input from distance — Red C secures from event input",
      ball.owner === red.C && ball.state === "HELD", ownerName());
    check("nearby players crashed (≥3 within 0.15 of loose ball)", collapsedCount(obsA, 0.15) >= 3, `${collapsedCount(obsA, 0.15)} converged`);
    check("winner closed closest to the ball", (obsA.minDist.get(red.C.id) ?? 9) < 0.05,
      `winner min ${(obsA.minDist.get(red.C.id) ?? 9).toFixed(3)}`);
    check("pickup starts where the ball lay (no snap)", dist(ball.lastPickup.from, freePosA) < 0.04,
      `gap ${dist(ball.lastPickup.from, freePosA).toFixed(3)}`);
    check("pickup is continuous (no teleport)", dist(ball.lastPickup.from, ball.lastPickup.end) < 0.12 && obsA.maxJump < 0.08,
      `leg ${dist(ball.lastPickup.from, ball.lastPickup.end).toFixed(3)}, jump ${obsA.maxJump.toFixed(3)}`);
    check("ownership transfers exactly once (null → winner)",
      obsA.ownerSeq.length === 1 && obsA.ownerSeq[0] === red.C.id, JSON.stringify(obsA.ownerSeq));
    check("DREB effect shown once secured", obsA.effectPresent && obsA.effectText === "DREB", obsA.effectText);
    check("defensive rebound flips possession exactly once, reverses direction",
      obsA.flipsDelta === 1 && viz.possession.team === "B" && viz.possession.attackLeft === false,
      `${viz.possession.team}@${viz.possession.attackLeft ? "L" : "R"} +${obsA.flipsDelta}`);
    check("Blue score unchanged by the whole sequence", !obsA.scoreMoved && viz.score.display.A === 25);
    check("no rebound statistics calculated by viz", viz.score.commits === 0 && viz.reb === undefined && viz.stat === undefined);
    check("new offense organizes at opposite basket",
      dist(red.PG.logical, zonePos("TOP", false)) < 0.01 && dist(red.C.logical, zonePos("RIGHT_LOW_POST", false)) < 0.01,
      `PG ${dist(red.PG.logical, zonePos("TOP", false)).toFixed(3)} / C ${dist(red.C.logical, zonePos("RIGHT_LOW_POST", false)).toFixed(3)}`);
    check("old offense retreats (defense re-matched)",
      dist(blue.PG.logical, zonePos("TOP", true)) > 0.05, `PG moved ${dist(blue.PG.logical, zonePos("TOP", true)).toFixed(3)}`);
    await sleep(holdMs);

    // ---- Test B: offensive rebound, attack LEFT ----
    say("Test B — Blue PF shoots, MISS, Blue C keeps it (OREB)");
    attackLeft = true;
    placeFormation();
    const flipsPreB = viz.possession.flips;
    viz.setPossession("A", true); // re-assert context (B→A counts once, outside the rebound)
    check("possession context re-asserted", viz.possession.team === "A" && viz.possession.attackLeft === true);
    viz.queue.postAll([
      { type: "PASS", from: blue.PG, to: blue.PF },
      { type: "MOVE", marker: blue.PF, to: zonePos("LEFT_ELBOW", attackLeft) },
    ]);
    await drain();
    await shootMiss(blue.PF);
    const obsB = await reboundAndObserve({ type: "REBOUND", rebounder: blue.C, team: "A", reboundType: "OFFENSIVE", zone: "PAINT" });
    check("OREB winner secures (Blue C, HELD)", ball.owner === blue.C && ball.state === "HELD", ownerName());
    check("OREB effect shown", obsB.effectPresent && obsB.effectText === "OREB", obsB.effectText);
    check("offensive rebound retains possession + direction, no extra flip",
      viz.possession.team === "A" && viz.possession.attackLeft === true && obsB.flipsDelta === 0,
      `${viz.possession.team}@${viz.possession.attackLeft ? "L" : "R"} +${obsB.flipsDelta}`);
    check("no score change on OREB", !obsB.scoreMoved && viz.score.display.A === 25);
    check("offense settles around the same basket",
      dist(blue.PG.logical, zonePos("TOP", true)) < 0.01, `PG ${dist(blue.PG.logical, zonePos("TOP", true)).toFixed(3)}`);
    check("rebound-zone input honored (crash at PAINT)",
      dist(obsB.center, zonePos("PAINT", true)) < 1e-9, JSON.stringify(obsB.center));
    void flipsPreB;
    await sleep(holdMs);

    // ---- Test C: mirrored defensive rebound, attack RIGHT ----
    say("Test C — mirror: Blue attacks right, MISS, Red C boards, explicit spot");
    attackLeft = false;
    placeFormation();
    viz.setPossession("A", false);
    paint();
    await sleep(holdMs);
    viz.queue.postAll([
      { type: "PASS", from: blue.PG, to: blue.SG },
      { type: "MOVE", marker: blue.SG, to: zonePos("RIGHT_WING", attackLeft) },
    ]);
    await drain();
    await shootMiss(blue.SG);
    check("mirror miss falls near the right rim", ball.rendered.x > 0.85, `x=${ball.rendered.x.toFixed(3)}`);
    const explicit = { x: 0.93, y: 0.5 };
    const obsC = await reboundAndObserve({ type: "REBOUND", rebounder: red.C, team: "B", reboundType: "DEFENSIVE", position: explicit });
    check("mirror winner secures", ball.owner === red.C && ball.state === "HELD", ownerName());
    check("mirror flips possession exactly once, now attacks left",
      obsC.flipsDelta === 1 && viz.possession.team === "B" && viz.possession.attackLeft === true,
      `${viz.possession.team}@${viz.possession.attackLeft ? "L" : "R"}`);
    check("explicit rebound position honored", dist(obsC.center, explicit) < 1e-9);
    check("mirror crash collapses (same code, no left/right dup)", collapsedCount(obsC, 0.15) >= 3);
    check("mirror shows DREB, no score", obsC.effectText === "DREB" && !obsC.scoreMoved, obsC.effectText);
    await sleep(holdMs);

    // ---- Speed tests: compact DREB at 2x and 4x ----
    for (const sp of [2, 4]) {
      say(`Speed test @${sp}x — miss → crash → winner → flip must stay exact`);
      attackLeft = true;
      viz.setSpeed(sp);
      placeFormation();
      viz.setPossession("A", true);
      viz.queue.post({ type: "PASS", from: blue.PG, to: blue.SG });
      await drain();
      const shotP = viz.queue.post({ type: "SHOOT", shooter: blue.SG, attackLeft, result: "MISSED", points: 0, team: "A" });
      void shotP;
      let sawShooting = false;
      const t0 = performance.now();
      for (;;) {
        if (ball.state === "SHOOTING") sawShooting = true;
        if (drained()) break;
        if (performance.now() - t0 > 30000) throw new Error("shot drain timeout");
        await sleep(16);
      }
      check(`@${sp}x miss remains visible`, sawShooting);
      const obs = await reboundAndObserve({ type: "REBOUND", rebounder: red.C, team: "B", reboundType: "DEFENSIVE" });
      check(`@${sp}x crash stays understandable`, collapsedCount(obs, 0.15) >= 3, `${collapsedCount(obs, 0.15)} converged`);
      check(`@${sp}x winner remains obvious`, ball.owner === red.C && ball.state === "HELD", ownerName());
      check(`@${sp}x DREB remains readable`, obs.effectPresent && obs.effectText === "DREB", obs.effectText);
      check(`@${sp}x ownership transfers exactly once`, obs.ownerSeq.length === 1 && obs.ownerSeq[0] === red.C.id);
      check(`@${sp}x possession flips exactly once`, obs.flipsDelta === 1 && viz.possession.attackLeft === false);
      await sleep(Math.max(120, holdMs / sp));
    }
    viz.setSpeed(1);

    // ---- Cancellation: reset mid-rebound kills everything pending ----
    say("Cancellation — reset mid-crash must stop battle, pickup, flip, effect");
    attackLeft = true;
    placeFormation();
    viz.setPossession("A", true);
    viz.queue.post({ type: "PASS", from: blue.PG, to: blue.SF });
    await drain();
    await shootMiss(blue.SF);
    const flipsBeforeCancel = viz.possession.flips;
    viz.queue.post({ type: "REBOUND", rebounder: red.C, team: "B", reboundType: "DEFENSIVE" });
    await sleep(150);
    check("rebound battle is in flight before cancel", !drained(), `ball=${viz.ball.state}`);
    const frozen = viz.markers.map((m) => ({ m, at: { ...m.rendered } }));
    viz.reset(blue.PG);
    await sleep(1000); // past any crash leg, pickup, or pending flip
    check("cancelled rebound flips no possession",
      viz.possession.flips === flipsBeforeCancel && viz.possession.team === "A" && viz.possession.attackLeft === true,
      `${viz.possession.team}@${viz.possession.attackLeft ? "L" : "R"}`);
    check("cancelled rebound leaves no DREB/OREB effect",
      viz.effects.count === 0 && !el.querySelector(".ceff-DREB") && !el.querySelector(".ceff-OREB"));
    check("reset restores HELD on PG, queue empty",
      ball.state === "HELD" && ball.owner === blue.PG && !viz.queue.length, `${ball.state}/${ownerName()}`);
    check("rebound movement stopped (markers frozen)",
      frozen.every((f) => dist(f.m.rendered, f.at) < 1e-9));
    viz.queue.post({ type: "MOVE", marker: blue.PG, to: zonePos("TOP", attackLeft) });
    await drain();
    check("queue survives cancellation", blue.PG.settled() && !viz.queue.length);
    await sleep(holdMs);

    say(`PHASE 5 COMPLETE — poss ${viz.possession.team}@${viz.possession.attackLeft ? "L" : "R"}, ${viz.possession.flips} flips, score ${viz.score.display.A}–${viz.score.display.B}, all green`);
    state.done = true;
  } catch (e) {
    state.error = String(e);
    say(`ERROR — ${e.message} (game itself unaffected)`);
  } finally {
    clearInterval(statusTimer);
    paint();
  }
  return { viz, close, state };
}
