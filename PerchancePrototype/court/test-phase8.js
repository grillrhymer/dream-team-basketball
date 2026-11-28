/* Phase 8 development test (dev-only, NOT wired into shipped UI).
   Run from the page console / page_eval:
     await (await import("./src/court/test-phase8.js")).runPhase8Test();
   Presentation/polish only — the sim is never modified (read-only liveNext).
     A = paint torture (6 markers + ball + DREB effect in the paint:
         circles distinct, tags deconflicted + in-bounds, ball avoided,
         anchors stable, no per-change layout storm)
     B = real possession flow (assisted make + miss/DREB + defensive event:
         PASS staged, shooter emphasized then cleared, handler ring live,
         flip + reversal, score converges)
     C = selection (click handler → truthful panel, re-tap deselects,
         transfer works, sim unaffected)
     D = desktop + 390px mobile + live watch smoke (bug dot, overflow,
         panel usable, marker tappable)
     E = 4x in the live game (backlog, effect count, label stability,
         selection persistence, ball visibility)
   Deterministic seeds; Math.random is restored afterwards. */

import { CourtVisualizer } from "./court-viz.js";
import { SimVizAdapter } from "./sim-viz-adapter.js";
import { setupAt, drain } from "./test-phase7.js";

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const $ = (id) => document.getElementById(id);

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
const hasAst = (chunk) => chunk.some((e) => e.d && e.d.some((dd) => dd[2] && dd[2].ast === 1));

function css() {
  const st = document.createElement("style");
  st.id = "phase8-test-css";
  st.textContent = `
    #phase8-overlay{position:fixed;inset:0;z-index:9999;background:rgba(3,6,12,.96);display:flex;flex-direction:column;align-items:center;padding:18px;overflow:auto}
    #phase8-stage{width:min(1100px,94vw)}
    #phase8-label{font:700 15px/1.4 system-ui;color:#fff;margin:10px 0 2px}
    #phase8-state{font:12px/1.6 ui-monospace,monospace;color:#8fd0ff;background:#0a1220;border:1px solid #22344d;border-radius:8px;padding:8px 10px;margin:6px 0;text-align:left;white-space:pre-wrap}`;
  document.head.appendChild(st);
}

function tagRects(stage) {
  const c = stage.getBoundingClientRect();
  return [...stage.querySelectorAll(".ctag")].map((t) => {
    const r = t.getBoundingClientRect();
    return { x0: r.left - c.left, y0: r.top - c.top, x1: r.right - c.left, y1: r.bottom - c.top };
  });
}
function overlapArea(rects) {
  let ov = 0, area = 0;
  for (let i = 0; i < rects.length; i++) {
    area += (rects[i].x1 - rects[i].x0) * (rects[i].y1 - rects[i].y0);
    for (let j = i + 1; j < rects.length; j++) {
      const w = Math.min(rects[i].x1, rects[j].x1) - Math.max(rects[i].x0, rects[j].x0);
      const h = Math.min(rects[i].y1, rects[j].y1) - Math.max(rects[i].y0, rects[j].y0);
      if (w > 0 && h > 0) ov += w * h;
    }
  }
  return { ov, area };
}

export async function runPhase8Test(opts = {}) {
  const savedRandom = Math.random;
  if (document.querySelector("#phase8-overlay")) return window.__phase8;
  css();
  const ov = document.createElement("div");
  ov.id = "phase8-overlay";
  ov.innerHTML = `<div id="phase8-stage"><div class="court" id="phase8-court"></div>
    <div id="phase8-label">Phase 8 test…</div><div id="phase8-state"></div>
    <button class="btn ghost" id="phase8-close">Close test</button></div>`;
  document.body.appendChild(ov);
  const stage = ov.querySelector("#phase8-court");
  const state = (window.__phase8 = { step: "boot", done: false, error: null, log: [], checks: [] });
  const check = (name, ok, detail = "") => {
    state.checks.push({ name, ok: !!ok, detail });
    console.log(`[phase8] ${ok ? "PASS" : "FAIL"} — ${name}${detail ? " (" + detail + ")" : ""}`);
    if (!ok) throw new Error(`check failed: ${name}${detail ? " — " + detail : ""}`);
  };
  const say = (step) => {
    state.step = step; state.log.push(step);
    ov.querySelector("#phase8-label").textContent = step;
    console.log("[phase8]", step);
  };
  let cur = null;
  const fresh = (build) => {
    try { if (cur) { cur.dispose(); } } catch {}
    cur = build();
    return cur;
  };
  ov.querySelector("#phase8-close").onclick = () => {
    try { if (cur) cur.dispose(); } catch {}
    ov.remove();
    document.querySelector("#phase8-test-css")?.remove();
  };
  const paintFor = (live, adapter) => () => {
    const viz = adapter.viz;
    ov.querySelector("#phase8-state").textContent =
      `sim score : ${live.score.ATL}–${live.score.BOS}  poss:${live.poss} q:${live.q}\n` +
      `viz score : ${viz.score.display.A}–${viz.score.display.B}  poss:${viz.possession.team}@${viz.possession.attackLeft ? "L" : "R"} flips:${viz.possession.flips}\n` +
      `labels    : layouts:${viz.labelLayouts} switches:${viz.labelSwitches} selected:${viz.selectedId || "—"}`;
  };

  try {
    // ---- TEST A: paint torture (synthetic, deterministic) ----
    say("Test A — paint torture");
    const viz = new CourtVisualizer(stage);
    window.__phase8viz = viz;
    viz.mountCourt();
    const spots = [
      ["A", "PG", 0.07, 0.50], ["A", "PF", 0.10, 0.56], ["A", "C", 0.10, 0.44],
      ["B", "C", 0.05, 0.60], ["B", "PF", 0.05, 0.40], ["B", "SG", 0.13, 0.52],
    ];
    const mk = {};
    for (const [team, slot, x, y] of spots) {
      const m = viz.addMarker(
        { id: `${team}-${slot}`, name: `Test ${slot} ${team}`, slot, team },
        team === "A" ? "#2f7bff" : "#e03232");
      m.setNumber(slot === "C" ? "33" : "23");
      m.setPosition({ x, y });
      mk[`${team}-${slot}`] = m;
    }
    const ball = viz.attachBall();
    ball.setFree({ x: 0.09, y: 0.5 });
    viz.setPossession("A", true);
    viz.start();
    viz.layoutLabels(true);
    await sleep(600);
    const ms = viz.markers;
    let minD = Infinity;
    for (let i = 0; i < ms.length; i++) {
      for (let j = i + 1; j < ms.length; j++) {
        minD = Math.min(minD, Math.hypot(
          ms[i].rendered.x - ms[j].rendered.x, ms[i].rendered.y - ms[j].rendered.y));
      }
    }
    check("paint circles remain individually identifiable", minD >= 0.04, `min gap ${minD.toFixed(3)}`);
    {
      const c = stage.getBoundingClientRect();
      const rects = tagRects(stage);
      const inBounds = rects.every((r) => r.x0 >= -1 && r.y0 >= -1 && r.x1 <= c.width + 1 && r.y1 <= c.height + 1);
      check("labels stay within the court", inBounds, `${rects.length} tags`);
      const { ov: ovA, area } = overlapArea(rects);
      check("nameplate collisions substantially reduced", area > 0 && ovA / area < 0.25,
        `overlap ${(100 * ovA / Math.max(1, area)).toFixed(1)}% of tag area`);
      const b = ball.rendered;
      const bx = b.x * c.width, by = b.y * c.height;
      const ballArea = Math.PI * Math.pow(ball.el.offsetWidth / 2, 2);
      let cover = 0;
      for (const r of rects) {
        const w = Math.min(r.x1, bx + 8) - Math.max(r.x0, bx - 8);
        const h = Math.min(r.y1, by + 8) - Math.max(r.y0, by - 8);
        if (w > 0 && h > 0) cover += w * h;
      }
      check("ball not buried under nameplates", cover / Math.max(1, ballArea) < 0.6,
        `cover ${(100 * cover / Math.max(1, ballArea)).toFixed(0)}% of ball`);
      const sw0 = viz.labelSwitches, lay0 = viz.labelLayouts;
      for (let k = 0; k < 5; k++) { viz.layoutLabels(true); await sleep(60); }
      check("anchors stable across redundant layouts", viz.labelSwitches === sw0,
        `switches +${viz.labelSwitches - sw0} over ${viz.labelLayouts - lay0} layouts`);
      const anchorsBefore = ms.map((m) => m.tagAnchor).join(",");
      for (const m of ms) m.moveTo({ x: m.rendered.x + 0.003, y: m.rendered.y });
      viz.layoutLabels(true);
      await sleep(300);
      const moved = ms.map((m) => m.tagAnchor).join(",");
      check("no label jitter on small geometry changes", moved === anchorsBefore,
        `${anchorsBefore} → ${moved}`);
      // True flicker test: deterministic positional noise must not flap
      // anchors back and forth.
      const osc = ms[0];
      const oscBase = { ...osc.rendered };
      const swOsc0 = viz.labelSwitches;
      for (let k = 0; k < 10; k++) {
        osc.setPosition({ x: oscBase.x + (k % 2 === 0 ? 0.01 : -0.01), y: oscBase.y });
        viz.layoutLabels(true);
        await sleep(30);
      }
      check("anchors immune to positional noise (no flapping)",
        viz.labelSwitches - swOsc0 <= 2, `+${viz.labelSwitches - swOsc0} over 10 noisy layouts`);
    }
    viz.stop();

    // ---- locate real chunks (adapter-free scan, deterministic) ----
    say("scanning for assist-make / miss-DREB / defensive chunks…");
    setSeed(7);
    const scanLive = window.POEngine.createLive(
      { abbr: "ATL", players: makeFive("A") },
      { abbr: "BOS", players: makeFive("B") },
      { minutes: 8 });
    const found = {};
    {
      let i = 0, chunk = null;
      while ((chunk = window.POEngine.liveNext(scanLive)) && i < 1200) {
        i++;
        const ks = chunk.map((e) => e.kind);
        if (!found.assist && hasFgm(chunk) && hasAst(chunk)) found.assist = i;
        if (!found.miss && ks.includes("miss") && ks.includes("reb")) found.miss = i;
        if (!found.def && (ks.includes("steal") || ks.includes("to") || ks.includes("block") ||
          (!hasFgm(chunk) && ks.includes("foul") && (ks.includes("ft") || ks.includes("ftmiss"))))) found.def = i;
        if (found.assist && found.miss && found.def) break;
      }
      Math.random = savedRandom;
      setSeed(7);
    }
    check("scan found all three sequence kinds", !!(found.assist && found.miss && found.def),
      JSON.stringify(found));
    state.found = { ...found };

    const liveScore = (live) => ({ A: live.score.ATL, B: live.score.BOS });
    const shooterSeen = async (adapter, timeoutMs = 25000) => {
      const t0 = performance.now();
      while (performance.now() - t0 < timeoutMs) {
        if (stage.querySelector(".is-shooter")) return true;
        if (adapter.ready() && performance.now() - t0 > 3000) {
          // Class persists until the next group — still counts post-drain.
          if (stage.querySelector(".is-shooter")) return true;
          break;
        }
        await sleep(80);
      }
      return !!stage.querySelector(".is-shooter");
    };

    // ---- TEST B: real possession flow ----
    say("Test B — assisted make (pass + shooter + score)");
    let t = fresh(() => setupAt(stage, 7, found.assist));
    let { live, target, adapter } = t;
    adapter.consume(live, target);
    check("shooter emphasized during a real shot", await shooterSeen(adapter),
      adapter.lastGroup ? adapter.lastGroup.summary : "no group yet");
    await drain(adapter, paintFor(live, adapter));
    check("assisted make stages a real PASS",
      !!adapter.lastGroup && adapter.lastGroup.items.some((i) => i.type === "PASS" ||
        (i.type === "PARALLEL" && Array.isArray(i.events) && i.events.some((e) => e.type === "PASS"))),
      adapter.lastGroup && adapter.lastGroup.summary);
    {
      const ls = liveScore(live);
      check("make converges to authoritative score",
        adapter.viz.score.display.A === ls.A && adapter.viz.score.display.B === ls.B,
        `${adapter.viz.score.display.A}–${adapter.viz.score.display.B} vs ${ls.A}–${ls.B}`);
    }
    // Shooter emphasis retires when the next sequence begins (unless the
    // same player headlines the next group — then it is re-set, not leaked).
    {
      const g1shooter = adapter.lastGroup.items.find((i) => i.type === "SHOOT").shooter;
      const nxt = window.POEngine.liveNext(live);
      adapter.consume(live, nxt);
      await drain(adapter, paintFor(live, adapter));
      const g2 = adapter.lastGroup;
      const g2cast = new Set();
      if (g2) {
        for (const i of g2.items) {
          for (const k of ["shooter", "rebounder", "stealer", "blocker", "handler"]) {
            if (i[k]) g2cast.add(i[k].id);
          }
        }
      }
      check("shooter emphasis retires with the next sequence",
        !g1shooter.el.classList.contains("is-shooter") || g2cast.has(g1shooter.id),
        g1shooter.id);
    }

    say("Test B — miss + defensive rebound (flip + reversal)");
    t = fresh(() => setupAt(stage, 7, found.miss));
    ({ live, target, adapter } = t);
    const flips0 = adapter.viz.possession.flips;
    adapter.consume(live, target);
    check("shooter emphasized on a real miss", await shooterSeen(adapter));
    await drain(adapter, paintFor(live, adapter));
    check("rebound winner emphasized once secured", !!stage.querySelector(".is-winner"),
      adapter.lastGroup && adapter.lastGroup.summary);
    {
      // After a DREB the winner still holds the ball → handler ring live.
      const owner = adapter.viz.ball.owner;
      check("ball-handler ring tracks the secured ball",
        !!owner && owner.el.classList.contains("is-handler"), owner ? owner.id : "(none)");
    }
    // After a DREB the winner holds the ball, possession flips to the
    // rebounder's side and direction reverses (they attack the other way).
    // The expected side comes from the authoritative reb event — never
    // hardcoded. (Calibrated 12.2: the documented opening-tip draw
    // reshuffled seeded games, so seed 7's 4th chunk is now an A-miss
    // boarded by B; the old A/left literal described the pre-12.2 stream.)
    const rebEv = target.find((e) => e.kind === "reb");
    const rebSide = rebEv ? adapter.sideOf(rebEv.d[0][0]) : null;
    check("DREB flips possession and reverses direction",
      !!rebEv && !!rebSide && adapter.viz.possession.team === rebSide &&
      adapter.viz.possession.attackLeft === (rebSide === "A") &&
      adapter.viz.possession.flips > flips0,
      `${adapter.viz.possession.team}@${adapter.viz.possession.attackLeft ? "L" : "R"} flips:${adapter.viz.possession.flips} (rebounder side ${rebSide})`);
    {
      const ls = liveScore(live);
      check("miss+DREB converges (no score change)",
        adapter.viz.score.display.A === ls.A && adapter.viz.score.display.B === ls.B);
    }

    say("Test B — defensive sequence");
    t = fresh(() => setupAt(stage, 7, found.def));
    ({ live, target, adapter } = t);
    adapter.consume(live, target);
    await drain(adapter, paintFor(live, adapter));
    check("defensive sequence visualizes authoritatively",
      !!adapter.lastGroup && /STEAL|result:TO|VIOLATION|BLOCK|result:FT/.test(adapter.lastGroup.summary),
      adapter.lastGroup && adapter.lastGroup.summary);

    // ---- TEST C: selection (rebound chunk — the winner holds the ball) ----
    say("Test C — selection");
    t = fresh(() => setupAt(stage, 7, found.miss));
    ({ live, target, adapter } = t);
    adapter.consume(live, target);
    await drain(adapter, paintFor(live, adapter));
    {
      const owner = adapter.viz.ball.owner;
      check("a ball handler exists to select", !!owner, owner ? owner.id : "(none)");
      const fedBefore = adapter.stats.fed;
      owner.el.querySelector(".cdot").click();
      await sleep(150);
      check("click selects the handler", adapter.viz.selectedId === owner.id, String(adapter.viz.selectedId));
      const panel = adapter.viz.panelEl;
      check("panel shows with the handler card", !!panel && !panel.hidden, panel ? panel.hidden : "no panel");
      const card = adapter.getCard(owner.id);
      const body = panel.querySelector(".csel-body").textContent;
      check("panel uses live data only (name/pos/team)",
        body.includes(card.name) && body.includes(card.pos) && body.includes(card.team),
        body.slice(0, 80));
      // Independent truth check against live box score (not via getCard).
      const side = adapter.sideOfPid.get(owner.id);
      const S = adapter.live, tm = side === "A" ? S.a : S.b;
      const bx = S.box[tm.abbr][owner.id];
      const p = tm.ps.find((x) => x.id === owner.id);
      check("panel numbers match authoritative box score",
        body.includes(String(bx.pts)) && body.includes(`${bx.fgm}/${bx.fga}`) && body.includes(p.name),
        `pts:${bx.pts} fg:${bx.fgm}/${bx.fga}`);
      owner.el.querySelector(".cdot").click(); // re-tap deselects
      await sleep(150);
      check("re-tap deselects", adapter.viz.selectedId === null && panel.hidden,
        String(adapter.viz.selectedId));
      const other = adapter.viz.markers.find((m) => m.id !== owner.id && !m.el.hidden);
      other.el.querySelector(".cdot").click();
      await sleep(150);
      const otherCard = adapter.getCard(other.id);
      check("selecting another marker transfers",
        adapter.viz.selectedId === other.id &&
        panel.querySelector(".csel-body").textContent.includes(otherCard.name),
        `${String(adapter.viz.selectedId)} / ${otherCard.name}`);
      check("selection never touches the sim", adapter.stats.fed === fedBefore && adapter.ready());
      adapter.viz.select(null);
    }

    // ---- TEST D/E: live watch game (smoke + mobile + 4x) ----
    say("Test D — live watch smoke (desktop)");
    window.__watchDone = "pending";
    window.POWatch.openWatchGame(
      { abbr: "ATL", players: makeFive("A") },
      { abbr: "BOS", players: makeFive("B") },
      { minutes: 1, userAbbr: "ATL", colorA: "#c81e3a", colorB: "#1e6fc8", seriesLabel: "P8" },
      (res) => { window.__watchDone = res; });
    const W = () => window.__simVizAdapter;
    {
      const t0 = performance.now();
      while ((!W() || (W().stats.fed || 0) < 3) && performance.now() - t0 < 120000) {
        try { if (!$("poQuarterModal").hidden) $("poQContinue").click(); } catch {}
        await sleep(500);
      }
    }
    check("live game visualizes through the polished court", !!W() && (W().stats.fed || 0) >= 3,
      `fed:${W() && W().stats.fed}`);
    check("possession dot renders in the scorebug", !!document.querySelector("#poBug .bug-poss"),
      document.querySelector("#poBug") ? document.querySelector("#poBug").textContent.trim().slice(0, 40) : "no bug");
    check("no horizontal overflow on desktop",
      document.documentElement.scrollWidth <= window.innerWidth + 1,
      `${document.documentElement.scrollWidth} vs ${window.innerWidth}`);
    {
      const r = $("courtEl").getBoundingClientRect();
      check("court fully visible", r.width > 300 && r.height > 150, `${Math.round(r.width)}x${Math.round(r.height)}`);
      const cap = await import("https://ai-agent.perchance.org/files/snapshot.js");
      state._shotD = await cap.capture($("courtEl"));
    }

    say("Test E — 4x polish run");
    {
      const ad = W();
      ad.setSpeed(4);
      let h = null;
      {
        const t0 = performance.now();
        while (!h && performance.now() - t0 < 15000) {
          try {
            const tk = $("poTakeover");
            if (tk && !tk.hidden) tk.click();
          } catch {}
          try { if (!$("poQuarterModal").hidden) $("poQContinue").click(); } catch {}
          h = ad.viz.ball.owner;
          if (!h) await sleep(300);
        }
      }
      check("a selection subject exists at 4x", !!h, h ? h.id : "(none)");
      if (h) { h.el.querySelector(".cdot").click(); await sleep(150); }
      const selBefore = ad.viz.selectedId;
      const sw0 = ad.viz.labelSwitches, fed0 = ad.stats.fed;
      let maxFx = 0;
      const t0 = performance.now();
      while (performance.now() - t0 < 15000) {
        try { if (!$("poQuarterModal").hidden) $("poQContinue").click(); } catch {}
        maxFx = Math.max(maxFx, ad.viz.effects.count);
        await sleep(500);
      }
      ad.setSpeed(1);
      check("4x backlog stays bounded", (ad.stats.maxPending || 0) <= 4, `maxPending:${ad.stats.maxPending}`);
      check("effects never stack indefinitely", maxFx <= 3, `max concurrent fx:${maxFx}`);
      // Transitions legitimately re-deconflict; bound switches per group.
      // (Steady-state + noise stability is covered by TEST A's unit checks.)
      const groups = Math.max(1, ad.stats.fed - fed0);
      check("labels re-deconflict without exploding at speed",
        ad.viz.labelSwitches - sw0 <= 12 * groups,
        `+${ad.viz.labelSwitches - sw0} switches over ${groups} groups`);
      check("selection survives 4x", ad.viz.selectedId === selBefore, String(ad.viz.selectedId));
      check("ball stays a valid visible object",
        !!ad.viz.ball.el.isConnected && ["HELD", "PASSING", "SHOOTING", "FREE"].includes(ad.viz.ball.state),
        ad.viz.ball.state);
      ad.viz.select(null);
    }
    try { $("poGameBack").click(); } catch {}
    await sleep(400);

    say(`PHASE 8 COMPLETE — checks:${state.checks.filter((c) => c.ok).length}/${state.checks.length} green`);
    state.done = true;
  } catch (e) {
    state.error = String(e);
    say(`ERROR — ${e.message} (sim itself unaffected)`);
  } finally {
    Math.random = savedRandom;
  }
  return { state };
}

// Mobile companion: run AFTER the harness sets a 390px viewport.
// Opens its own live game, checks overflow/fit/tap/panel, then abandons.
export async function runPhase8MobileTest() {
  const savedRandom = Math.random;
  const state = (window.__phase8m = { step: "boot", done: false, error: null, log: [], checks: [] });
  const check = (name, ok, detail = "") => {
    state.checks.push({ name, ok: !!ok, detail });
    console.log(`[phase8m] ${ok ? "PASS" : "FAIL"} — ${name}${detail ? " (" + detail + ")" : ""}`);
    if (!ok) throw new Error(`check failed: ${name}${detail ? " — " + detail : ""}`);
  };
  const say = (step) => { state.step = step; console.log("[phase8m]", step); };
  try {
    say("mobile — live game at phone width");
    check("viewport is phone-narrow", window.innerWidth <= 420, `${window.innerWidth}px`);
    window.__watchDone = "pending";
    window.POWatch.openWatchGame(
      { abbr: "ATL", players: makeFive("A") },
      { abbr: "BOS", players: makeFive("B") },
      { minutes: 1, userAbbr: "ATL", colorA: "#c81e3a", colorB: "#1e6fc8", seriesLabel: "P8M" },
      (res) => { window.__watchDone = res; });
    const W = () => window.__simVizAdapter;
    const t0 = performance.now();
    while ((!W() || (W().stats.fed || 0) < 2) && performance.now() - t0 < 120000) {
      try { if (!$("poQuarterModal").hidden) $("poQContinue").click(); } catch {}
      await sleep(500);
    }
    check("game visualizes", !!W() && (W().stats.fed || 0) >= 2);
    check("no horizontal overflow at 390px",
      document.documentElement.scrollWidth <= window.innerWidth + 1,
      `${document.documentElement.scrollWidth} vs ${window.innerWidth}`);
    {
      const r = $("courtEl").getBoundingClientRect();
      check("court fits the phone viewport", r.width <= window.innerWidth + 1 && r.width > 200,
        `${Math.round(r.width)}x${Math.round(r.height)}`);
      // The live game keeps flowing: wait for a held ball, dismissing any
      // full-screen takeover that would swallow the tap.
      let handler = null;
      const t0 = performance.now();
      while (!handler && performance.now() - t0 < 15000) {
        try {
          const tk = $("poTakeover");
          if (tk && !tk.hidden) tk.click();
        } catch {}
        handler = W().viz.ball.owner;
        if (!handler) await sleep(300);
      }
      check("a ball handler is tappable mid-game", !!handler, handler ? handler.id : "(none)");
      if (handler) {
        handler.el.querySelector(".cdot").click();
        await sleep(200);
      }
      const panel = W().viz.panelEl;
      check("marker tappable, panel usable on mobile",
        !!panel && !panel.hidden && panel.getBoundingClientRect().width <= window.innerWidth + 1,
        panel ? `${panel.hidden ? "hidden" : "shown"} ${Math.round(panel.getBoundingClientRect().width)}px` : "no panel");
      if (panel) {
        const pr = panel.getBoundingClientRect();
        check("panel sits inside the viewport", pr.left >= -1 && pr.right <= window.innerWidth + 1,
          `${Math.round(pr.left)}–${Math.round(pr.right)} vs ${window.innerWidth}`);
      }
      W().viz.select(null);
    }
    try { $("poGameBack").click(); } catch {}
    await sleep(400);
    say(`MOBILE COMPLETE — checks:${state.checks.filter((c) => c.ok).length}/${state.checks.length} green`);
    state.done = true;
  } catch (e) {
    state.error = String(e);
    say(`ERROR — ${e.message}`);
  } finally {
    Math.random = savedRandom;
  }
  return { state };
}
