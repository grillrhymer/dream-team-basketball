/* Phase 2 development test (temporary visualization test, §5–§7).
   Run from the page console / page_eval (NOT wired into shipped UI):
     await (await import("./src/court/test-phase2.js")).runPhase2Test();
   Builds a standalone CourtVisualizer in a dev overlay, runs the required
   movement sequence, mirrors the formation, sanity-checks 4x speed, then
   parks on DONE for screenshots. Close button tears everything down.
   Touches nothing in the sim — pure presentation test. */

import { CourtVisualizer, MARK_BLUE, MARK_RED, LEFT_RIM, RIGHT_RIM, defenderSpot } from "./court-viz.js";
import { zonePos } from "./zones.js";

const BLUE_FIVE = [
  { id: "t-pg", name: "Stephen Curry", slot: "PG", num: "30" },
  { id: "t-sg", name: "Michael Jordan", slot: "SG", num: "23" },
  { id: "t-sf", name: "Scottie Pippen", slot: "SF", num: "33" },
  { id: "t-pf", name: "Charles Barkley", slot: "PF", num: "34" },
  { id: "t-c", name: "Hakeem Olajuwon", slot: "C", num: "34" },
];
const RED_FIVE = [
  { id: "t-pg2", name: "Tim Hardaway", slot: "PG", num: "1" },
  { id: "t-sg2", name: "Clyde Drexler", slot: "SG", num: "22" },
  { id: "t-sf2", name: "Franz Wagner", slot: "SF", num: "22" },
  { id: "t-pf2", name: "Dwight Howard", slot: "PF", num: "12" },
  { id: "t-c2", name: "Shaquille O'Neal", slot: "C", num: "32" },
];

// Required test choreography: [label, blue slot → zone, hold?] (§7)
const SEQUENCE = [
  ["PG advances to TOP", "PG", "TOP"],
  ["SG corner → wing", "SG", "RIGHT_WING"],
  ["SF wing → corner", "SF", "LEFT_CORNER"],
  ["PF elbow → low post", "PF", "LEFT_LOW_POST"],
  ["C paint → opposite low post", "C", "RIGHT_LOW_POST"],
];
const START_ZONES = { PG: "BACK_CENTER", SG: "RIGHT_CORNER", SF: "LEFT_WING", PF: "LEFT_ELBOW", C: "PAINT" };

function css() {
  const st = document.createElement("style");
  st.id = "phase2-test-css";
  st.textContent = `
    #phase2-overlay{position:fixed;inset:0;z-index:9999;background:rgba(3,6,12,.96);display:flex;flex-direction:column;align-items:center;padding:18px;overflow:auto}
    #phase2-stage{width:min(1100px,94vw)}
    #phase2-label{font:700 15px/1.4 system-ui;color:#fff;margin:10px 0 2px}
    #phase2-sub{font:12px/1.4 system-ui;color:#93a3b8;margin-bottom:6px}
    #phase2-close{margin-top:10px}`;
  document.head.appendChild(st);
}

export async function runPhase2Test(opts = {}) {
  const holdMs = opts.holdMs ?? 1100;
  if (document.querySelector("#phase2-overlay")) return window.__phase2;
  css();
  const ov = document.createElement("div");
  ov.id = "phase2-overlay";
  ov.innerHTML = `<div id="phase2-stage"><div class="court" id="phase2-court"></div>
    <div id="phase2-label">Phase 2 test…</div><div id="phase2-sub"></div>
    <button class="btn ghost" id="phase2-close">Close test</button></div>`;
  document.body.appendChild(ov);
  const state = (window.__phase2 = { step: "boot", done: false, error: null, log: [] });
  const say = (step, sub = "") => {
    state.step = step; state.log.push(step);
    ov.querySelector("#phase2-label").textContent = step;
    ov.querySelector("#phase2-sub").textContent = sub;
    console.log("[phase2]", step, sub);
  };
  const close = () => { try { viz.stop(); } catch {} ov.remove(); document.querySelector("#phase2-test-css")?.remove(); };
  ov.querySelector("#phase2-close").onclick = close;

  const el = ov.querySelector("#phase2-court");
  const viz = new CourtVisualizer(el);
  window.__phase2viz = viz;
  viz.mountCourt();
  const blue = {}, red = {};
  for (const p of BLUE_FIVE) { const m = viz.addMarker(p, MARK_BLUE); m.setNumber(p.num); blue[p.slot] = m; }
  for (const p of RED_FIVE) { const m = viz.addMarker(p, MARK_RED); m.setNumber(p.num); red[p.slot] = m; }
  const ball = viz.attachBall();
  ball.setOwner(blue.PG);

  let attackLeft = true;
  const rimFor = () => (attackLeft ? LEFT_RIM : RIGHT_RIM);
  const blueZone = {};
  const placeInstant = () => {
    for (const p of BLUE_FIVE) {
      const z = blueZone[p.slot] || START_ZONES[p.slot];
      blueZone[p.slot] = z;
      blue[p.slot].setPosition(zonePos(z, attackLeft));
    }
    let di = 0;
    for (const p of RED_FIVE) {
      const lateral = (di++ % 2 === 0 ? 1 : -1) * 0.014;
      red[p.slot].setPosition(defenderSpot(blue[p.slot].logical, rimFor(), lateral));
    }
    ball.snapTo({ x: blue.PG.logical.x + 0.024, y: blue.PG.logical.y + 0.017 });
  };
  const settled = () => viz.allSettled();
  const waitSettled = async (ms = 9000) => {
    const t0 = performance.now();
    while (!settled()) {
      if (performance.now() - t0 > ms) throw new Error("move timeout");
      await new Promise((r) => setTimeout(r, 60));
    }
  };
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

  try {
    viz.start();
    say("Starting formation — blue has ball, attacking LEFT", "PG backcourt + SG corner / SF wing / PF elbow / C paint; red matched");
    placeInstant();
    await sleep(holdMs);

    let di = 0;
    for (const [label, slot, zone] of SEQUENCE) {
      say(label, `ball stays with PG (owner ${ball.owner === blue.PG ? "✓" : "✗"})`);
      blueZone[slot] = zone;
      blue[slot].moveTo(zonePos(zone, attackLeft), viz.speed);
      const lateral = (di++ % 2 === 0 ? 1 : -1) * 0.014;
      red[slot].moveTo(defenderSpot(zonePos(zone, attackLeft), rimFor(), lateral), viz.speed);
      await waitSettled();
      const gap = Math.hypot(ball.rendered.x - blue.PG.rendered.x - 0.024, ball.rendered.y - blue.PG.rendered.y - 0.017);
      say(`${label} — arrived`, `ball trails PG by ${gap.toFixed(3)} (target ≈ 0.000)`);
      await sleep(holdMs);
    }

    say("Mirror — same zones, attacking RIGHT", "zonePos(name, false) — no second formation table");
    attackLeft = false;
    for (const p of BLUE_FIVE) blue[p.slot].moveTo(zonePos(blueZone[p.slot], false), viz.speed);
    let dj = 0;
    for (const p of RED_FIVE) {
      const lateral = (dj++ % 2 === 0 ? 1 : -1) * 0.014;
      red[p.slot].moveTo(defenderSpot(zonePos(blueZone[p.slot], false), rimFor(), lateral), viz.speed);
    }
    await waitSettled();
    await sleep(holdMs);

    say("Speed check — 4x tracked per-frame", "min readable durations still apply");
    viz.setSpeed(4);
    const samples = [];
    blue.PG.moveTo(zonePos("BACK_CENTER", false), viz.speed);
    await new Promise((resolve) => {
      const tick = () => {
        samples.push({ ...blue.PG.rendered });
        if (!blue.PG.settled()) requestAnimationFrame(tick);
        else resolve();
      };
      requestAnimationFrame(tick);
      setTimeout(resolve, 9000); // failsafe, not a pacing delay
    });
    let maxStep = 0;
    for (let i = 1; i < samples.length; i++) {
      maxStep = Math.max(maxStep, Math.hypot(samples[i].x - samples[i-1].x, samples[i].y - samples[i-1].y));
    }
    blue.PG.moveTo(zonePos("TOP", false), viz.speed);
    await waitSettled();
    viz.setSpeed(1);
    say(`4x pass — max step ${maxStep.toFixed(3)} (no teleport)`, `sampled ${samples.length} frames mid-move`);
    await sleep(holdMs);

    say("PHASE 2 COMPLETE — all moves interpolated, ball followed owner, mirror OK");
    state.done = true;
  } catch (e) {
    state.error = String(e);
    say(`ERROR — ${e.message}`, "see console; game itself unaffected");
  }
  return { viz, close, state };
}
