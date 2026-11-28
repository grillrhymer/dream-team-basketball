/* Phase 3 development test (dev-only, NOT wired into shipped UI).
   Run from the page console / page_eval:
     await (await import("./src/court/test-phase3.js")).runPhase3Test();
   Exercises the visual event queue end-to-end: formation → MOVE/PASS chain
   (§11), moving receiver (§12), mirrored attack (§13), 1x/2x/4x speeds (§14),
   FREE + interruption reset (§15). Sim untouched — pure presentation test. */

import { CourtVisualizer, MARK_BLUE, MARK_RED, LEFT_RIM, RIGHT_RIM, defenderSpot } from "./court-viz.js";
import { zonePos } from "./zones.js";

const BLUE_FIVE = [
  { id: "p3-pg", name: "Stephen Curry", slot: "PG", num: "30" },
  { id: "p3-sg", name: "Michael Jordan", slot: "SG", num: "23" },
  { id: "p3-sf", name: "Scottie Pippen", slot: "SF", num: "33" },
  { id: "p3-pf", name: "Charles Barkley", slot: "PF", num: "34" },
  { id: "p3-c", name: "Hakeem Olajuwon", slot: "C", num: "34" },
];
const RED_FIVE = [
  { id: "p3-pg2", name: "Tim Hardaway", slot: "PG", num: "1" },
  { id: "p3-sg2", name: "Clyde Drexler", slot: "SG", num: "22" },
  { id: "p3-sf2", name: "Franz Wagner", slot: "SF", num: "22" },
  { id: "p3-pf2", name: "Dwight Howard", slot: "PF", num: "12" },
  { id: "p3-c2", name: "Shaquille O'Neal", slot: "C", num: "32" },
];

// §11 required chain (zone names only — resolved per attack direction).
const CHAIN = [
  ["PG", "TOP"],
  ["PASS", "PG", "SG"],
  ["SG", "RIGHT_SLOT"],
  ["PASS", "SG", "SF"],
  ["SF", "LEFT_CORNER"],
  ["PASS", "SF", "PF"],
  ["PASS", "PF", "C"],
];

function css() {
  const st = document.createElement("style");
  st.id = "phase3-test-css";
  st.textContent = `
    #phase3-overlay{position:fixed;inset:0;z-index:9999;background:rgba(3,6,12,.96);display:flex;flex-direction:column;align-items:center;padding:18px;overflow:auto}
    #phase3-stage{width:min(1100px,94vw)}
    #phase3-label{font:700 15px/1.4 system-ui;color:#fff;margin:10px 0 2px}
    #phase3-state{font:12px/1.6 ui-monospace,monospace;color:#8fd0ff;background:#0a1220;border:1px solid #22344d;border-radius:8px;padding:8px 10px;margin:6px 0;text-align:left;white-space:pre-wrap}
    #phase3-close{margin-top:10px}`;
  document.head.appendChild(st);
}

export async function runPhase3Test(opts = {}) {
  const holdMs = opts.holdMs ?? 900;
  if (document.querySelector("#phase3-overlay")) return window.__phase3;
  css();
  const ov = document.createElement("div");
  ov.id = "phase3-overlay";
  ov.innerHTML = `<div id="phase3-stage"><div class="court" id="phase3-court"></div>
    <div id="phase3-label">Phase 3 test…</div><div id="phase3-state"></div>
    <button class="btn ghost" id="phase3-close">Close test</button></div>`;
  document.body.appendChild(ov);
  const state = (window.__phase3 = { step: "boot", done: false, error: null, log: [] });
  const say = (step) => {
    state.step = step; state.log.push(step);
    ov.querySelector("#phase3-label").textContent = step;
    console.log("[phase3]", step);
  };
  const paint = () => {
    const q = viz.queue;
    const cur = q.current
      ? `${q.current.type}${q.current.type === "MOVE" ? " " + slotOf(q.current.marker) + "→" + q.current.zone : q.current.type === "PASS" ? " " + slotOf(q.current.from) + "→" + slotOf(q.current.to) : ""}`
      : "—";
    ov.querySelector("#phase3-state").textContent =
      `BallState : ${viz.ball.state}\nballOwner : ${ownerName()}\ncurrent   : ${cur}\nremaining : ${q.length}`;
    state.ballState = viz.ball.state;
    state.owner = ownerName();
    state.remaining = q.length;
  };
  const slotOf = (m) => { const p = [...BLUE_FIVE, ...RED_FIVE].find((p) => p.id === (m && m.id)); return p ? p.slot : "?"; };
  const nameOf = (m) => { const p = [...BLUE_FIVE, ...RED_FIVE].find((p) => p.id === (m && m.id)); return p ? p.name : "—"; };
  const ownerName = () => (viz.ball.owner ? nameOf(viz.ball.owner) : "(none)");

  const el = ov.querySelector("#phase3-court");
  const viz = new CourtVisualizer(el);
  window.__phase3viz = viz;
  viz.mountCourt();
  const blue = {}, red = {};
  for (const p of BLUE_FIVE) { const m = viz.addMarker(p, MARK_BLUE); m.setNumber(p.num); blue[p.slot] = m; }
  for (const p of RED_FIVE) { const m = viz.addMarker(p, MARK_RED); m.setNumber(p.num); red[p.slot] = m; }
  const ball = viz.attachBall();

  let attackLeft = true;
  const rimFor = () => (attackLeft ? LEFT_RIM : RIGHT_RIM);
  const matchDefense = (instant) => {
    let di = 0;
    for (const slot of ["PG", "SG", "SF", "PG", "PF", "C"].filter((s, i, a) => a.indexOf(s) === i)) {
      const lateral = (di++ % 2 === 0 ? 1 : -1) * 0.014;
      const spot = defenderSpot(blue[slot].logical, rimFor(), lateral);
      if (instant) red[slot].setPosition(spot);
      else red[slot].moveTo(spot, viz.speed);
    }
  };
  const placeFormation = () => {
    for (const slot of ["PG", "SG", "SF", "PF", "C"]) {
      const home = { PG: "BACK_CENTER", SG: "RIGHT_CORNER", SF: "LEFT_WING", PF: "LEFT_ELBOW", C: "PAINT" }[slot];
      blue[slot].setPosition(zonePos(home, attackLeft));
    }
    matchDefense(true);
    ball.setOwner(blue.PG);
    ball.snapTo({ x: blue.PG.logical.x + 0.024, y: blue.PG.logical.y + 0.017 });
  };
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const drain = async (ms = 30000) => {
    const t0 = performance.now();
    for (;;) {
      paint();
      const q = viz.queue;
      if (!q.length && !q.current && viz.allSettled() && ball.state !== "PASSING") return;
      if (performance.now() - t0 > ms) throw new Error("queue drain timeout");
      await sleep(80);
    }
  };
  const close = () => { try { viz.stop(); } catch {} ov.remove(); document.querySelector("#phase3-test-css")?.remove(); };
  ov.querySelector("#phase3-close").onclick = close;
  const statusTimer = setInterval(() => { try { paint(); } catch {} }, 150);

  try {
    viz.start();
    // ---- main chain at 1x, attack-left ----
    viz.setSpeed(1);
    say("Phase 3 @1x — formation, PG has ball (attack LEFT)");
    placeFormation();
    paint();
    await sleep(holdMs);
    const evs = [];
    for (const step of CHAIN) {
      if (step[0] === "PASS") evs.push({ type: "PASS", from: blue[step[1]], to: blue[step[2]] });
      else evs.push({ type: "MOVE", marker: blue[step[0]], to: zonePos(step[1], attackLeft), zone: step[0] + "→" + step[1] });
    }
    evs.push({ type: "PARALLEL", events: [
      { type: "MOVE", marker: blue.SG, to: zonePos("RIGHT_WING", attackLeft) },
      { type: "MOVE", marker: blue.SF, to: zonePos("LEFT_WING", attackLeft) },
      { type: "WAIT", ms: 250 },
    ]});
    say("Queueing 7-event chain + PARALLEL reshape — watch state panel");
    viz.queue.postAll(evs);
    // shadow defense along: re-match each defender after its assignment settles
    (async () => {
      for (const slot of ["PG", "SG", "SF", "PF", "C"]) {
        for (let i = 0; i < 100 && !blue[slot].settled(); i++) await sleep(60);
        const lateral = (slot === "SG" || slot === "PF" ? -1 : 1) * 0.014;
        red[slot].moveTo(defenderSpot(blue[slot].logical, rimFor(), lateral), viz.speed);
        for (let i = 0; i < 100 && !red[slot].settled(); i++) await sleep(60);
      }
    })();
    await drain();
    say(`Chain complete — owner=${ownerName()} state=${ball.state} (expect Olajuwon/HELD)`);
    if (ball.owner !== blue.C || ball.state !== "HELD") throw new Error("ownership mismatch after chain");
    await sleep(holdMs);

    // ---- §12 moving receiver ----
    say("Moving-receiver test — SG breaks to wing, PG passes mid-move");
    viz.setSpeed(1);
    blue.PG.setPosition(zonePos("TOP", attackLeft));
    blue.SG.setPosition(zonePos("RIGHT_CORNER", attackLeft));
    ball.setOwner(blue.PG);
    ball.snapTo({ x: blue.PG.logical.x + 0.024, y: blue.PG.logical.y + 0.017 });
    await sleep(400);
    blue.SG.moveTo(zonePos("RIGHT_WING", attackLeft), viz.speed);
    await sleep(350); // SG is mid-flight…
    const track = [];
    const tracker = setInterval(() => track.push({ ...ball.rendered }), 16);
    viz.queue.post({ type: "PASS", from: blue.PG, to: blue.SG });
    await drain();
    clearInterval(tracker);
    let maxJump = 0;
    for (let i = 1; i < track.length; i++) {
      maxJump = Math.max(maxJump, Math.hypot(track[i].x - track[i-1].x, track[i].y - track[i-1].y));
    }
    const landGap = Math.hypot(ball.rendered.x - blue.SG.rendered.x, ball.rendered.y - blue.SG.rendered.y);
    say(`Moving receiver — max frame jump ${maxJump.toFixed(3)}, landing gap ${landGap.toFixed(3)}, owner=${ownerName()}`);
    if (ball.owner !== blue.SG || landGap > 0.03 || maxJump > 0.15) throw new Error("moving-receiver miss");
    await sleep(holdMs);

    // ---- §13 mirror at 2x ----
    say("Mirror @2x — same zone names, attacking RIGHT");
    viz.setSpeed(2);
    attackLeft = false;
    placeFormation();
    await sleep(holdMs);
    const evs2 = [];
    for (const step of CHAIN) {
      if (step[0] === "PASS") evs2.push({ type: "PASS", from: blue[step[1]], to: blue[step[2]] });
      else evs2.push({ type: "MOVE", marker: blue[step[0]], to: zonePos(step[1], attackLeft), zone: step[0] + "→" + step[1] });
    }
    viz.queue.postAll(evs2);
    (async () => {
      for (const slot of ["PG", "SG", "SF", "PF", "C"]) {
        for (let i = 0; i < 100 && !blue[slot].settled(); i++) await sleep(60);
        red[slot].moveTo(defenderSpot(blue[slot].logical, rimFor(), (slot === "SG" || slot === "PF" ? -1 : 1) * 0.014), viz.speed);
        for (let i = 0; i < 100 && !red[slot].settled(); i++) await sleep(60);
      }
    })();
    await drain();
    say(`Mirror complete — owner=${ownerName()} state=${ball.state} (expect Olajuwon/HELD)`);
    if (ball.owner !== blue.C || ball.state !== "HELD") throw new Error("ownership mismatch after mirror");
    await sleep(holdMs);

    // ---- §14 4x pair + §1 FREE + §15 reset ----
    say("4x pair — C→PG→SG, ownership must stay exact");
    viz.setSpeed(4);
    viz.queue.postAll([
      { type: "PASS", from: blue.C, to: blue.PG },
      { type: "PASS", from: blue.PG, to: blue.SG },
    ]);
    await drain(20000);
    say(`4x pair — owner=${ownerName()} state=${ball.state} (expect Jordan/HELD)`);
    if (ball.owner !== blue.SG || ball.state !== "HELD") throw new Error("ownership mismatch at 4x");
    await sleep(600);

    say("FREE state — ball to explicit spot, no owner");
    ball.setFree({ x: 0.5, y: 0.5 });
    await sleep(900);
    paint();
    if (ball.state !== "FREE" || ball.owner !== null) throw new Error("FREE failed");
    say(`FREE ok (state=${ball.state}, owner=(none)) — now reset → HELD on PG`);
    viz.reset(blue.PG);
    await sleep(400);
    paint();
    if (ball.state !== "HELD" || ball.owner !== blue.PG || viz.queue.length !== 0) throw new Error("reset failed");
    say("Reset ok — queue empty, HELD on Curry. Viz still live: one more MOVE");
    viz.queue.post({ type: "MOVE", marker: blue.PG, to: zonePos("TOP", attackLeft), zone: "PG→TOP" });
    await drain();
    await sleep(holdMs);

    say("PHASE 3 COMPLETE — queue, passes, mirror, speeds, FREE, reset all green");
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
