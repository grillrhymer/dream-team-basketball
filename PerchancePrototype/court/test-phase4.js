/* Phase 4 development test (dev-only, NOT wired into shipped UI).
   Run from the page console / page_eval:
     await (await import("./src/court/test-phase4.js")).runPhase4Test();
   Verifies the first visual possession end-to-end: MOVE → PASS → SHOOT →
   ball-to-rim → MADE/MISS → score → reset. Result/points/team arrive as
   INPUT event data (as they will from the sim); the viz only presents them.
   Sim untouched — pure presentation test. */

import { CourtVisualizer, MARK_BLUE, MARK_RED, LEFT_RIM, RIGHT_RIM, attackRim, defenderSpot } from "./court-viz.js";
import { zonePos } from "./zones.js";

const BLUE_FIVE = [
  { id: "p4-pg", name: "Stephen Curry", slot: "PG", num: "30" },
  { id: "p4-sg", name: "Michael Jordan", slot: "SG", num: "23" },
  { id: "p4-sf", name: "Scottie Pippen", slot: "SF", num: "33" },
  { id: "p4-pf", name: "Charles Barkley", slot: "PF", num: "34" },
  { id: "p4-c", name: "Hakeem Olajuwon", slot: "C", num: "34" },
];
const RED_FIVE = [
  { id: "p4-pg2", name: "Tim Hardaway", slot: "PG", num: "1" },
  { id: "p4-sg2", name: "Clyde Drexler", slot: "SG", num: "22" },
  { id: "p4-sf2", name: "Franz Wagner", slot: "SF", num: "22" },
  { id: "p4-pf2", name: "Dwight Howard", slot: "PF", num: "12" },
  { id: "p4-c2", name: "Shaquille O'Neal", slot: "C", num: "32" },
];

function css() {
  const st = document.createElement("style");
  st.id = "phase4-test-css";
  st.textContent = `
    #phase4-overlay{position:fixed;inset:0;z-index:9999;background:rgba(3,6,12,.96);display:flex;flex-direction:column;align-items:center;padding:18px;overflow:auto}
    #phase4-stage{width:min(1100px,94vw)}
    #phase4-score{font:800 22px/1.4 system-ui;color:#fff;margin:8px 0 2px}
    #phase4-score b{color:#ffd75e}
    #phase4-label{font:700 15px/1.4 system-ui;color:#fff;margin:6px 0 2px}
    #phase4-state{font:12px/1.6 ui-monospace,monospace;color:#8fd0ff;background:#0a1220;border:1px solid #22344d;border-radius:8px;padding:8px 10px;margin:6px 0;text-align:left;white-space:pre-wrap}
    #phase4-close{margin-top:10px}`;
  document.head.appendChild(st);
}

const dist = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);

export async function runPhase4Test(opts = {}) {
  const holdMs = opts.holdMs ?? 350;
  if (document.querySelector("#phase4-overlay")) return window.__phase4;
  css();
  const ov = document.createElement("div");
  ov.id = "phase4-overlay";
  ov.innerHTML = `<div id="phase4-stage"><div class="court" id="phase4-court"></div>
    <div id="phase4-score"></div><div id="phase4-label">Phase 4 test…</div><div id="phase4-state"></div>
    <button class="btn ghost" id="phase4-close">Close test</button></div>`;
  document.body.appendChild(ov);
  const state = (window.__phase4 = { step: "boot", done: false, error: null, log: [], checks: [] });
  const check = (name, ok, detail = "") => {
    state.checks.push({ name, ok: !!ok, detail });
    console.log(`[phase4] ${ok ? "PASS" : "FAIL"} — ${name}${detail ? " (" + detail + ")" : ""}`);
    if (!ok) throw new Error(`check failed: ${name}${detail ? " — " + detail : ""}`);
  };
  const say = (step) => {
    state.step = step; state.log.push(step);
    ov.querySelector("#phase4-label").textContent = step;
    console.log("[phase4]", step);
  };
  const paint = () => {
    const q = viz.queue;
    const cur = q.current ? q.current.type : "—";
    ov.querySelector("#phase4-score").innerHTML =
      `YOU <b>${viz.score.display.A}</b> — <b>${viz.score.display.B}</b> OPP &nbsp;<span style="color:#8fd0ff">commits:${viz.score.commits}</span>`;
    ov.querySelector("#phase4-state").textContent =
      `BallState : ${viz.ball.state}\nballOwner : ${ownerName()}\ncurrent   : ${cur}\nremaining : ${q.length}\neffects   : ${viz.effects.count}`;
    state.ballState = viz.ball.state;
    state.owner = ownerName();
  };
  const slotOf = (m) => { const p = [...BLUE_FIVE, ...RED_FIVE].find((p) => p.id === (m && m.id)); return p ? p.slot : "?"; };
  const nameOf = (m) => { const p = [...BLUE_FIVE, ...RED_FIVE].find((p) => p.id === (m && m.id)); return p ? p.name : "(none)"; };
  const ownerName = () => (viz.ball.owner ? nameOf(viz.ball.owner) : "(none)");

  const el = ov.querySelector("#phase4-court");
  const viz = new CourtVisualizer(el);
  window.__phase4viz = viz;
  viz.mountCourt();
  const blue = {}, red = {};
  for (const p of BLUE_FIVE) { const m = viz.addMarker(p, MARK_BLUE); m.setNumber(p.num); blue[p.slot] = m; }
  for (const p of RED_FIVE) { const m = viz.addMarker(p, MARK_RED); m.setNumber(p.num); red[p.slot] = m; }
  const ball = viz.attachBall();
  const scoreHistory = [];
  viz.score.onUpdate = (d, commits) => scoreHistory.push({ ...d, commits });

  let attackLeft = true;
  const placeFormation = () => {
    const homes = { PG: "BACK_CENTER", SG: "RIGHT_CORNER", SF: "LEFT_WING", PF: "LEFT_ELBOW", C: "PAINT" };
    for (const slot of ["PG", "SG", "SF", "PF", "C"]) {
      blue[slot].setPosition(zonePos(homes[slot], attackLeft));
    }
    const rim = attackRim(attackLeft);
    let di = 0;
    for (const slot of ["PG", "SG", "SF", "PF", "C"]) {
      const lateral = (di++ % 2 === 0 ? 1 : -1) * 0.014;
      red[slot].setPosition(defenderSpot(blue[slot].logical, rim, lateral));
    }
    ball.setOwner(blue.PG);
    ball.snapTo({ x: blue.PG.logical.x + 0.024, y: blue.PG.logical.y + 0.017 });
  };
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const drain = async (ms = 30000) => {
    const t0 = performance.now();
    for (;;) {
      paint();
      const q = viz.queue;
      if (!q.length && !q.current && viz.allSettled() && ball.state !== "PASSING" && ball.state !== "SHOOTING") return;
      if (performance.now() - t0 > ms) throw new Error("queue drain timeout");
      await sleep(60);
    }
  };
  // Post a SHOOT and observe the whole flight: states, ownership, scale arc,
  // and that the displayed score does NOT move until visual arrival.
  const shootAndObserve = async (ev) => {
    // Let any previous effect expire so assertions read THIS shot's effect.
    const t00 = performance.now();
    while (viz.effects.count && performance.now() - t00 < 5000) await sleep(50);
    const scoreBefore = { ...viz.score.display };
    const commitsBefore = viz.score.commits;
    const obs = { sawShooting: false, ownerNullDuring: true, maxScale: 1, scoreMovedDuring: false };
    viz.queue.post(ev);
    const t0 = performance.now();
    for (;;) {
      paint();
      if (ball.state === "SHOOTING") {
        obs.sawShooting = true;
        if (ball.owner !== null) obs.ownerNullDuring = false;
        const m = /scale\(([\d.]+)\)/.exec(ball.el.style.transform || "");
        if (m) obs.maxScale = Math.max(obs.maxScale, parseFloat(m[1]));
        const d = viz.score.display;
        if (d.A !== scoreBefore.A || d.B !== scoreBefore.B) obs.scoreMovedDuring = true;
      }
      const q = viz.queue;
      if (!q.length && !q.current && ball.state !== "SHOOTING" && ball.state !== "PASSING") break;
      if (performance.now() - t0 > 30000) throw new Error("shot drain timeout");
      await sleep(16);
    }
    paint();
    obs.commitsAfter = viz.score.commits;
    obs.scoreAfter = { ...viz.score.display };
    obs.newCommits = viz.score.commits - commitsBefore;
    obs.effectPresent = viz.effects.count > 0;
    const texts = [...el.querySelectorAll(".ceff-text")];
    obs.effectText = texts.length ? texts[texts.length - 1].textContent : null;
    return obs;
  };
  const close = () => { try { viz.stop(); } catch {} ov.remove(); document.querySelector("#phase4-test-css")?.remove(); };
  ov.querySelector("#phase4-close").onclick = close;
  const statusTimer = setInterval(() => { try { paint(); } catch {} }, 150);

  try {
    viz.start();
    viz.setSpeed(1);

    // ---- §13 primary possession: MADE 3, attack LEFT ----
    say("Primary possession @1x — PG has ball, display 25–23 (attack LEFT)");
    attackLeft = true;
    placeFormation();
    viz.setDisplayScore(25, 23);
    paint();
    await sleep(holdMs);
    check("rim resolver is a single code path", attackRim(true) === LEFT_RIM && attackRim(false) === RIGHT_RIM);
    viz.queue.postAll([
      { type: "MOVE", marker: blue.PG, to: zonePos("TOP", attackLeft) },
      { type: "PASS", from: blue.PG, to: blue.SG },
      { type: "MOVE", marker: blue.SG, to: zonePos("RIGHT_WING", attackLeft) },
      { type: "PASS", from: blue.SG, to: blue.SF },
      { type: "MOVE", marker: blue.SF, to: zonePos("LEFT_CORNER", attackLeft) },
      { type: "MOVE", marker: blue.SG, to: zonePos("RIGHT_SLOT", attackLeft) },
      { type: "PASS", from: blue.SF, to: blue.SG },
    ]);
    await drain();
    check("ownership chain ends on final shooter", ball.owner === blue.SG && ball.state === "HELD", ownerName());
    const releaseSpot = { ...blue.SG.rendered };
    say("SHOOT — Jordan launches a 3 (result/points are INPUT, viz presents)");
    const obs3 = await shootAndObserve({ type: "SHOOT", shooter: blue.SG, attackLeft, result: "MADE", points: 3, team: "A" });
    check("shot flew as SHOOTING with no owner", obs3.sawShooting && obs3.ownerNullDuring);
    check("shot left from shooter's rendered spot (no snap)", dist(ball.lastShot.from, releaseSpot) < 0.06, `gap ${dist(ball.lastShot.from, releaseSpot).toFixed(3)}`);
    check("correct attacking rim resolved", dist(ball.lastShot.rim, LEFT_RIM) < 1e-9);
    check("fake-height arc visible (scale 1→~1.3→1)", obs3.maxScale > 1.15, `peak ${obs3.maxScale.toFixed(2)}`);
    check("score untouched during flight", !obs3.scoreMovedDuring);
    check("made 3 commits +3 exactly once, on arrival", obs3.newCommits === 1 && obs3.scoreAfter.A === 28, `A=${obs3.scoreAfter.A} commits+${obs3.newCommits}`);
    check("+3 effect shown at rim", obs3.effectPresent && obs3.effectText === "+3", obs3.effectText);
    check("made shot ends ownerless at rim", ball.owner === null && dist(ball.rendered, LEFT_RIM) < 1e-9, ownerName());
    await sleep(holdMs);

    // ---- §14 two-point test ----
    say("Two-point test — Barkley elbow jumper, MADE 2");
    ball.setOwner(blue.SG);
    ball.snapTo({ x: blue.SG.rendered.x + 0.024, y: blue.SG.rendered.y + 0.017 });
    viz.queue.postAll([
      { type: "MOVE", marker: blue.PF, to: zonePos("LEFT_ELBOW", attackLeft) },
      { type: "PASS", from: blue.SG, to: blue.PF },
    ]);
    await drain();
    const obs2 = await shootAndObserve({ type: "SHOOT", shooter: blue.PF, attackLeft, result: "MADE", points: 2, team: "A" });
    check("made 2 flew SHOOTING ownerless", obs2.sawShooting && obs2.ownerNullDuring);
    check("made 2 hits the attacking rim", dist(ball.lastShot.rim, LEFT_RIM) < 1e-9);
    check("made 2 commits +2 exactly once", obs2.newCommits === 1 && obs2.scoreAfter.A === 30, `A=${obs2.scoreAfter.A}`);
    check("+2 effect shown (green, not gold)", obs2.effectPresent && obs2.effectText === "+2" && !el.querySelector(".ceff-gold"), obs2.effectText);
    await sleep(holdMs);

    // ---- §15 miss test (deterministic fallback endpoint) ----
    say("Miss test — Pippen misses, deterministic fallback endpoint");
    ball.setOwner(blue.PF);
    ball.snapTo({ x: blue.PF.rendered.x + 0.024, y: blue.PF.rendered.y + 0.017 });
    viz.queue.postAll([
      { type: "MOVE", marker: blue.SF, to: zonePos("LEFT_SLOT", attackLeft) },
      { type: "PASS", from: blue.PF, to: blue.SF },
    ]);
    await drain();
    const commitsBeforeMiss = viz.score.commits;
    const obsM = await shootAndObserve({ type: "SHOOT", shooter: blue.SF, attackLeft, result: "MISSED", points: 0, team: "A" });
    const fallback = { x: LEFT_RIM.x + 0.055, y: LEFT_RIM.y + 0.045 };
    check("miss still travels to the rim first", obsM.sawShooting && dist(ball.lastShot.rim, LEFT_RIM) < 1e-9);
    check("miss deflects to deterministic fallback", dist(ball.lastShot.end, fallback) < 1e-9, JSON.stringify(ball.lastShot.end));
    check("miss ends FREE with no owner", ball.state === "FREE" && ball.owner === null, `${ball.state}/${ownerName()}`);
    check("miss leaves score untouched", viz.score.commits === commitsBeforeMiss && viz.score.display.A === 30);
    check("miss shows no score effect", !obsM.effectPresent);
    check("loose ball rests near the rim/rebound area", dist(ball.rendered, LEFT_RIM) < 0.13, `gap ${dist(ball.rendered, LEFT_RIM).toFixed(3)}`);
    check("no rebounder assigned", ball.owner === null);
    await sleep(holdMs);

    // ---- §16 mirrored attack: made + missed attacking RIGHT ----
    say("Mirror — attacking RIGHT: same SHOOT logic, right rim");
    attackLeft = false;
    placeFormation();
    paint();
    await sleep(holdMs);
    viz.queue.postAll([
      { type: "MOVE", marker: blue.PG, to: zonePos("TOP", attackLeft) },
      { type: "PASS", from: blue.PG, to: blue.SG },
      { type: "MOVE", marker: blue.SG, to: zonePos("RIGHT_WING", attackLeft) },
    ]);
    await drain();
    const obsR3 = await shootAndObserve({ type: "SHOOT", shooter: blue.SG, attackLeft, result: "MADE", points: 3, team: "A" });
    check("mirror made-3 uses right rim", dist(ball.lastShot.rim, RIGHT_RIM) < 1e-9);
    check("mirror made-3 commits once", obsR3.newCommits === 1 && obsR3.scoreAfter.A === 33, `A=${obsR3.scoreAfter.A}`);
    check("mirror shot arcs too", obsR3.maxScale > 1.15, `peak ${obsR3.maxScale.toFixed(2)}`);
    const explicitMiss = { x: RIGHT_RIM.x - 0.07, y: RIGHT_RIM.y - 0.04 };
    ball.setOwner(blue.SG);
    ball.snapTo({ x: blue.SG.rendered.x + 0.024, y: blue.SG.rendered.y + 0.017 });
    const commitsBeforeRM = viz.score.commits;
    const obsRM = await shootAndObserve({ type: "SHOOT", shooter: blue.SG, attackLeft, result: "MISSED", points: 0, team: "A", missTo: explicitMiss });
    check("mirror miss honors explicit endpoint", dist(ball.lastShot.end, explicitMiss) < 1e-9);
    check("mirror miss ends FREE ownerless, no score", ball.state === "FREE" && ball.owner === null && viz.score.commits === commitsBeforeRM);
    check("miss repeatability — same input, same endpoint", dist(ball.rendered, explicitMiss) < 1e-9);
    await sleep(holdMs);

    // ---- §17 moving shooter test ----
    say("Moving shooter — Curry shoots mid-move, release from live position");
    ball.setOwner(blue.PG);
    ball.snapTo({ x: blue.PG.rendered.x + 0.024, y: blue.PG.rendered.y + 0.017 });
    const moveTarget = zonePos("LEFT_CORNER", attackLeft);
    blue.PG.moveTo(moveTarget, viz.speed);
    await sleep(250); // PG is mid-flight…
    const preRelease = { ...blue.PG.rendered };
    check("shooter is actually mid-move", dist(preRelease, moveTarget) > 0.08, `gap ${dist(preRelease, moveTarget).toFixed(3)}`);
    const obsMove = await shootAndObserve({ type: "SHOOT", shooter: blue.PG, attackLeft, result: "MADE", points: 2, team: "A" });
    check("shot released from live position (no zone snap)", dist(ball.lastShot.from, preRelease) < 0.08, `gap ${dist(ball.lastShot.from, preRelease).toFixed(3)}`);
    check("release point is not the move target", dist(ball.lastShot.from, moveTarget) > 0.05);
    check("moving shot still commits once", obsMove.newCommits === 1, `A=${obsMove.scoreAfter.A}`);
    await sleep(holdMs);

    // ---- §18 speed tests: 2x and 4x ----
    for (const sp of [2, 4]) {
      say(`Speed test @${sp}x — made 2 must stay visible, readable, exact`);
      viz.setSpeed(sp);
      ball.setOwner(blue.SG);
      ball.snapTo({ x: blue.SG.rendered.x + 0.024, y: blue.SG.rendered.y + 0.017 });
      const before = viz.score.display.A;
      const obs = await shootAndObserve({ type: "SHOOT", shooter: blue.SG, attackLeft, result: "MADE", points: 2, team: "A" });
      check(`@${sp}x trajectory visible`, obs.maxScale > 1.1, `peak ${obs.maxScale.toFixed(2)}`);
      check(`@${sp}x effect readable`, obs.effectPresent && obs.effectText === "+2", obs.effectText);
      check(`@${sp}x score commits exactly once`, obs.newCommits === 1 && obs.scoreAfter.A === before + 2, `A=${obs.scoreAfter.A}`);
      check(`@${sp}x ball states correct`, ball.owner === null && ball.state === "FREE");
      await sleep(Math.max(150, holdMs / sp));
    }
    viz.setSpeed(1);

    // ---- §19 cancellation safety ----
    say("Cancellation — reset mid-shot must kill shot + score + effect");
    ball.setOwner(blue.PG);
    ball.snapTo({ x: blue.PG.rendered.x + 0.024, y: blue.PG.rendered.y + 0.017 });
    const scoreBeforeCancel = { ...viz.score.display };
    const commitsBeforeCancel = viz.score.commits;
    viz.queue.post({ type: "SHOOT", shooter: blue.PG, attackLeft, result: "MADE", points: 3, team: "A" });
    await sleep(150);
    check("shot is in flight before cancel", ball.state === "SHOOTING", ball.state);
    viz.reset(blue.PG);
    await sleep(1200); // past any full shot duration — nothing may leak through
    check("cancelled shot commits no score", viz.score.commits === commitsBeforeCancel &&
      viz.score.display.A === scoreBeforeCancel.A, `A=${viz.score.display.A}`);
    check("cancelled shot leaves no effect", viz.effects.count === 0 && !el.querySelector(".ceff"));
    check("reset restores HELD on PG, queue empty", ball.state === "HELD" && ball.owner === blue.PG && viz.queue.length === 0,
      `${ball.state}/${ownerName()}`);
    viz.queue.post({ type: "MOVE", marker: blue.PG, to: zonePos("TOP", attackLeft) });
    await drain();
    check("queue survives cancellation", blue.PG.settled() && !viz.queue.length);
    await sleep(holdMs);

    say(`PHASE 4 COMPLETE — final display ${viz.score.display.A}–${viz.score.display.B}, ${viz.score.commits} commits, all green`);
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
