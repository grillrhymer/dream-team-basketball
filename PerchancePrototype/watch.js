/* Watch-a-game view: LIVE replay of a playbyplay.js live sim with a broadcast
   package (score bug, feed, running box, full-screen team-color takeovers),
   plus sideline coaching: timeouts, play calls (your team only), and an
   end-of-quarter coaching report with strengths/weaknesses.
   playoff.js opens it via openWatchGame() and gets the final score back. */
import { initStaticCourt, MARK_BLUE, MARK_RED } from "./court/court-viz.js";
import { SimVizAdapter } from "./court/sim-viz-adapter.js";
/* Phase 9: persistent game records. finish() records the frozen final via
   W.histCtx (set from meta.hist by playoff/season); quick-sim paths record
   score-only games through the same module. Never touches sim behavior. */
import * as Hist from "./history/game-history.js";
import { pfaLogo, pfaBackdrop } from "./pfa/league.js";
import { acForTeam, schemeForTeam, styleForTeam, offPhilForTeam } from "./court/team-menus.js";

/* Historic pool codes (NJN, CHH, CHO, SEA…) share their current franchise's art. */
const FRANCHISE_ALIAS = { NJN: "BRK", CHH: "CHA", CHO: "CHA", SEA: "OKC" };
const teamArt = (abbr) => pfaLogo(abbr) || `src/teams/${FRANCHISE_ALIAS[abbr] || abbr || "BRK"}.jpg`;
/* PFA pilot: arena backdrop for original franchises, legacy art otherwise. */
const teamBackdrop = (abbr) => pfaBackdrop(abbr) || pfaLogo(abbr) || `src/teams/${FRANCHISE_ALIAS[abbr] || abbr || "BRK"}.jpg`;

const $ = (id) => document.getElementById(id);
const QL = ["Q1", "Q2", "Q3", "Q4", "OT"];
let W = null;

function fmtClock(c) {
  c = Math.max(0, Math.round(c));
  return `${Math.floor(c / 60)}:${String(c % 60).padStart(2, "0")}`;
}
function esc(s) {
  return String(s).replace(/[&<>"]/g, (ch) => ({ "&": "&amp;", "<": "<", ">": "&gt;", '"': "&quot;" }[ch]));
}

export function openWatchGame(teamA, teamB, meta, onDone) {
  meta = meta || {};
  const userAbbr = meta.userAbbr || teamA.abbr;
  const oppAbbr = userAbbr === teamA.abbr ? teamB.abbr : teamA.abbr;
  const live = window.POEngine.createLive(
    { abbr: teamA.abbr, players: teamA.players },
    { abbr: teamB.abbr, players: teamB.players },
    { minutes: meta.minutes || 8, rotate: !!meta.rotate, cpu: oppAbbr } // CPU reacts; quick sims stay neutral
  );
  const rbox = {};
  for (const t of [teamA, teamB]) {
    rbox[t.abbr] = {};
    for (const p of t.players) {
      rbox[t.abbr][p.id] = { name: p.name, pts: 0, oreb: 0, dreb: 0, ast: 0, stl: 0, blk: 0, tov: 0, pf: 0, fgm: 0, fga: 0, tpm: 0, tpa: 0, ftm: 0, fta: 0 };
    }
  }
  W = {
    live, queue: [], timer: null, delay: 750, onDone, done: false, paused: false,
    A: teamA.abbr, B: teamB.abbr, rbox,
    names: { [teamA.abbr]: Object.fromEntries(teamA.players.map((p) => [p.id, p.name])), [teamB.abbr]: Object.fromEntries(teamB.players.map((p) => [p.id, p.name])) },
    rosters: { [teamA.abbr]: teamA.players, [teamB.abbr]: teamB.players },
    userAbbr, oppAbbr,
    colorA: meta.colorA || "#c81e3a", colorB: meta.colorB || "#1e6fc8",
    histCtx: meta.hist || null, // Phase 9: game-history context (mode/run/gameId)
    // Phase 12.2: NBA timeout allowances (Rule 5 VI(a)-(b)): 7/reg, max 4 in
    // 4th, max 2 after the 3:00/2nd-mandatory mark, 2 per OT. Was 3 flat.
    to: { reg: 0, fourth: 0, lateFourth: 0, ot: 0 },
    timeouts: 7, hype: 2,
    // Phase 15: the coach bar opens on the user's Head Coach gameplan
    // (seeded engine state), not a blank slate — same levers as before.
    coachUI: (() => {
      const c = (live.coach && live.coach[userAbbr]) || {};
      return {
        off: c.off || "balanced", def: c.def || "balanced", pace: c.pace || "normal",
        featId: c.featId || null, focusId: c.focusId || null, crash: false, care: false,
      };
    })(),
    boxTab: userAbbr, // which team's box score is displayed
    qSnap: null, qBoxSnap: null,
    takeTO: null,
  };
  applyCoachToEngine();
  W.qSnap = snapTotals();
  W.qBoxSnap = snapBox();
  // show view
  for (const v of document.querySelectorAll(".poview")) v.hidden = true;
  $("menuOverlay").hidden = true;
  $("gameView").hidden = true;
  $("rosterView").hidden = true;
  $("povGame").hidden = false;
  window.scrollTo({ top: 0 });
  $("poGameTitle").textContent = `📺 ${teamA.abbr} vs ${teamB.abbr}`;
  $("poGameSub").textContent = (meta.seriesLabel || "") + ` • you coach ${userAbbr}`;
  $("poGameWrap").style.backgroundImage = `linear-gradient(rgba(4,8,14,0.88), rgba(4,8,14,0.94)), url("${teamBackdrop(meta.backdrop)}")`;
  $("poFeed").innerHTML = "";
  $("poFinalBar").hidden = true;
  $("poQuarterModal").hidden = true;
  $("poTimeoutModal").hidden = true;
  $("poTakeover").hidden = true;
  $("poGameBack").textContent = "← Abandon";
  $("poGameSkip").hidden = false;
  $("poGameSpeed").textContent = "Speed: 1x";
  buildCoachBar();
  updateTimeoutBtn();
  updateBug({ a: 0, b: 0, q: 0, clock: 480 });
  renderBox();
  renderTeamStats();
  // Phase 6: live court driven by the real sim through the adapter
  // (presentation only — the sim never depends on it). Falls back to the
  // static court if integration ever fails to construct.
  try {
    W.adapter = new SimVizAdapter($("courtEl"), live, { colorA: W.colorA, colorB: W.colorB, floor: meta.floor || null });
    W.adapter.setSpeed(1);
    window.__simVizAdapter = W.adapter; // dev/test hook (read-only use)
    // Phase 8 P8: the possession dot follows viz flips even between feed
    // events (presentation only — score/clock still come from the event).
    try {
      W.adapter.viz.onPossession = () => {
        if (W && !W.done && W.lastEvent) { try { updateBug(W.lastEvent); } catch {} }
      };
    } catch {}
  } catch (err) {
    console.warn("[SIM→VIZ] adapter init failed — static court fallback", err);
    W.adapter = null;
    try {
      initStaticCourt($("courtEl"), [
        { key: "home", color: MARK_BLUE, hasBall: true, attackLeft: true, five: teamA.players.slice(0, 5) },
        { key: "away", color: MARK_RED, hasBall: false, attackLeft: false, five: teamB.players.slice(0, 5) },
      ], meta.floor || null).catch(() => {});
    } catch { /* §38: court must never break the game */ }
  }
  schedule();
}

function schedule() {
  if (!W || W.done || W.paused) return;
  clearTimeout(W.timer);
  W.timer = setTimeout(step, W.delay);
}
function step() {
  if (!W || W.done || W.paused) return;
  if (!W.queue.length) {
    // Phase 6 §12: don't outrun the court — wait (bounded) for the adapter
    // to finish the current visual possession before resolving the next one.
    // Feed text keeps flowing from the buffer meanwhile; the sim itself is
    // never gated on animation success, only paced, with a hard timeout.
    if (W.adapter && !W.adapter.ready()) {
      if (!W.vizWaitStart) W.vizWaitStart = performance.now();
      // Phase 12.1: multi-action tails run ~5-9s at 1x (real-basketball pace);
      // the bound only catches genuine stalls, never healthy choreography.
      if (performance.now() - W.vizWaitStart < 14000) {
        clearTimeout(W.timer);
        W.timer = setTimeout(step, 150);
        return;
      }
      try { W.adapter.unstick(); } catch {}
    }
    W.vizWaitStart = 0;
    const chunk = window.POEngine.liveNext(W.live);
    if (!chunk) { finish(); return; }
    // Hand the authoritative chunk to the adapter first (exception-safe —
    // the sim result below applies no matter what the court does).
    try { if (W.adapter) W.adapter.consume(W.live, chunk); } catch (err) { console.warn("[SIM→VIZ] consume threw — sim continues", err); }
    W.queue.push(...chunk);
    if (!W.queue.length) { schedule(); return; }
  }
  const e = W.queue.shift();
  applyEvent(e);
  if (!W || W.done || W.paused) return;
  if (e.kind === "epic") {
    W.paused = true;
    clearTimeout(W.timer);
    showTakeover(e, () => { if (!W) return; W.paused = false; schedule(); });
    return;
  }
  if (e.kind === "quarter" && e.q >= 1 && e.q <= 4) {
    W.paused = true;
    clearTimeout(W.timer);
    showQuarterReport(e.q, () => { if (!W) return; W.paused = false; schedule(); });
    return;
  }
  if (e.kind === "final") { finish(); return; }
  const pause = e.kind === "quarter" ? W.delay + 900 : W.delay;
  clearTimeout(W.timer);
  W.timer = setTimeout(step, pause);
}

function applyEvent(e) {
  if (e.d) {
    for (const [tabbr, pid, delta] of e.d) {
      const bx = W.rbox[tabbr] && W.rbox[tabbr][pid];
      if (!bx) continue;
      for (const k of Object.keys(delta)) bx[k] = (bx[k] || 0) + delta[k];
    }
    renderBox();
    renderTeamStats();
  }
  updateBug(e);
  const feed = $("poFeed");
  const line = document.createElement("div");
  const q = QL[e.q] || "";
  // Phase 12.2: rules-aware feed language. Whistle prefix for stoppages;
  // jump balls, foul types, team-foul counts and penalty state use only
  // engine-authored facts (no fabricated narrative).
  const rulesPrefix = (() => {
    if (e.jb) return "◉ JUMP BALL — ";
    if (e.kind === "foul") {
      const fam = e.foulType === "and-one" ? "AND-ONE" : e.foulType === "offensive" ? "OFFENSIVE FOUL" :
        e.foulType === "loose-defensive" || e.foulType === "loose-offensive" ? "LOOSE-BALL FOUL" : "SHOOTING FOUL";
      const tf = e.teamFoulN != null ? ` (team foul #${e.teamFoulN}${e.penaltyInEffect ? ", penalty" : ""})` : "";
      return `🚨 ${fam}${tf} — `;
    }
    // Phase 12.3: whistled violations carry the ref's signal.
    if (e.violation) return `🚨 ${e.violation.signal} — `;
    if (e.kind === "steal" || e.kind === "block" || e.kind === "to") return "🚨 ";
    return "";
  })();
  if (["quarter", "run", "lead", "moment", "final", "timeout", "coach"].includes(e.kind) || e.jb) {
    line.className = "ev-banner ev-" + e.kind;
    line.textContent = rulesPrefix + e.text;
  } else {
    line.className = "ev ev-" + e.kind;
    line.innerHTML = `<span class="ev-meta">${q} ${fmtClock(e.clock)}</span><span>${esc(rulesPrefix + e.text)}</span>`;
  }
  feed.appendChild(line);
  feed.scrollTop = feed.scrollHeight;
}

function updateBug(e) {
  W.lastEvent = e; // Phase 8: repainted on possession flips without new feed
  const poss = W.adapter ? W.adapter.viz.possession.team : null;
  const dotA = poss === "A" ? `<span class="bug-poss" title="Possession">●</span>` : "";
  const dotB = poss === "B" ? `<span class="bug-poss" title="Possession">●</span>` : "";
  // Phase 12.2: rules-driven clocks in the bug. Game clock is game logic
  // (never animation); shot clock + team fouls read the rules layer.
  let scTxt = "", tfTitle = "";
  try {
    const R = W.live && W.live.rules;
    if (R && R.shotClock) scTxt = ` <span class="bug-sc" title="Shot clock (Rule 7)">SC ${Math.max(0, Math.ceil(R.shotClock.remaining))}</span>`;
    if (R && R.fouls) {
      const q = W.live.phase === "ot" ? 0 : Math.min(3, W.live.q);
      const isOT = W.live.phase === "ot";
      const qi = isOT ? Math.max(0, W.live.ot - 1) : q;
      const fa = (R.fouls.team[W.A] ? (isOT ? (R.fouls.team[W.A].ot[qi] || 0) : R.fouls.team[W.A].reg[qi]) : 0) || 0;
      const fb = (R.fouls.team[W.B] ? (isOT ? (R.fouls.team[W.B].ot[qi] || 0) : R.fouls.team[W.B].reg[qi]) : 0) || 0;
      tfTitle = `Team fouls: ${W.A} ${fa}, ${W.B} ${fb} (penalty at ${isOT ? 4 : 5}, Rule 12B V)`;
    }
  } catch {}
  // Phase 14: sideline staff chips (C + AC per team, flanking the clock).
  // Off the court but never off screen: they live in the sticky scorebug bar.
  // Team colors only, letters only (C / AC), no numbers — the HC owns the
  // exotic drawer call, the AC owns the rotation-chain detail. Titles name the
  // live call for broadcast flavor without adding numbers to the chips.
  let staffA = "", staffB = "";
  try {
    const mk = (abbr, color) => {
      let adj = null, ac = null, sch = null;
      try { adj = (W.live && W.live.coach && W.live.coach[abbr] && W.live.coach[abbr].adj) || null; } catch { adj = null; }
      try { ac = acForTeam(abbr); } catch { ac = "STUNT"; }
      try { sch = schemeForTeam(abbr); } catch { sch = "man"; }
      const title = `${abbr} HC ${adj ? "· " + adj : "· " + sch} — AC ${ac}`;
      return `<span class="bug-staff" title="${esc(title)}">` +
        `<span class="staff-chip" style="background:${color}">C</span>` +
        `<span class="staff-chip ac" style="background:${color}">AC</span></span>`;
    };
    staffA = mk(W.A, teamColor(W.A));
    staffB = mk(W.B, teamColor(W.B));
  } catch { staffA = ""; staffB = ""; }
  $("poBug").innerHTML =
    `<span class="bug-team">${dotA}${esc(W.A)} <b>${e.a}</b></span>` +
    `<span class="bug-center">` + staffA +
    `<span class="bug-mid" title="${esc(tfTitle)}">${e.q <= 3 ? QL[e.q] + " " + fmtClock(e.clock) : "FINAL"}${scTxt}</span>` +
    staffB + `</span>` +
    `<span class="bug-team"><b>${e.b}</b> ${esc(W.B)}${dotB}</span>`;
}

// Phase 12.2 DEV inspector: window.__rules() — flow state, ball legality,
// clocks, fouls/penalty, stoppage, pending restart, tip/period facts.
if (typeof window !== "undefined") {
  window.__rules = () => {
    if (!W || !W.live) return { loaded: false };
    const S = W.live;
    const R = S.rules || {};
    const isOT = S.phase === "ot";
    const qi = isOT ? Math.max(0, S.ot - 1) : Math.min(3, S.q);
    const tf = (abbr) => {
      const t = R.fouls && R.fouls.team[abbr];
      if (!t) return 0;
      return isOT ? (t.ot[qi] || 0) : t.reg[qi];
    };
    return {
      loaded: true,
      flow: R.flow, ball: R.ball, stoppage: R.stoppage,
      period: S.q, ot: S.ot, phase: S.phase,
      gameClock: Math.round(S.clock), otClock: Math.round(S.otClock),
      clockRunning: R.ball === "LIVE",
      shotClock: R.shotClock ? { ...R.shotClock } : null,
      teamFouls: { [S.a.abbr]: tf(S.a.abbr), [S.b.abbr]: tf(S.b.abbr) },
      penaltyAt: isOT ? 4 : 5,
      disqualified: R.fouls ? Object.keys(R.fouls.disqualified) : [],
      timeoutsLeft: timeoutLeft(), timeoutsUsed: { ...W.to },
      firstPoss: R.firstPoss, qStarter: R.qStarter, otWinners: R.otWinners,
      lastThrowIn: (W.adapter && W.adapter.lastThrowIn) || null,
      lastGroup: (W.adapter && W.adapter.lastGroup && W.adapter.lastGroup.summary) || null,
      rulebook: "2026-27 Official NBA Playing Rules",
    };
  };
}

function renderBox() {
  // tabbed: both team names up top, clicked team displayed
  const ta = teamTotals(W.A), tb = teamTotals(W.B);
  const tabs = $("poBoxTabs");
  if (tabs) {
    tabs.innerHTML = [W.A, W.B].map((t) => {
      const s = t === W.A ? ta : tb;
      const on = W.boxTab === t;
      const tc = teamColor(t);
      return `<button class="po-boxtab${on ? " on" : ""}" data-t="${esc(t)}"` +
        (on ? ` style="border-color:${tc};box-shadow:0 0 8px ${tc}66;color:#fff"` : "") +
        `>${t === W.userAbbr ? "⭐ " : ""}${esc(t)} · ${t === W.A ? ta.pts : tb.pts}</button>`;
    }).join("");
  }
  for (const t of [W.A, W.B]) {
    const el = t === W.A ? $("poBoxA") : $("poBoxB");
    const rows = Object.values(W.rbox[t]);
    const hot = topScorerId(t);
    const tot = t === W.A ? ta : tb;
    el.innerHTML = `<table class="rostertable po-box"><thead><tr>` +
      `<th>Player</th><th>PTS</th><th>R</th><th>A</th><th>S</th><th>B</th><th>TO</th><th>FG</th><th>3PT</th><th>FT</th></tr></thead><tbody>` +
      rows.map((r) => `<tr><td title="${esc(r.name)}">${esc(r.name)}${r.name === (W.names[t][hot] || "") && r.pts > 0 ? " 🔥" : ""}</td><td class="rovr">${r.pts}</td><td>${r.oreb + r.dreb}</td>` +
        `<td>${r.ast}</td><td>${r.stl}</td><td>${r.blk}</td><td>${r.tov}</td>` +
        `<td>${r.fgm}/${r.fga}</td><td>${r.tpm}/${r.tpa}</td><td>${r.ftm}/${r.fta}</td></tr>`).join("") +
      `</tbody><tfoot><tr><td><b>TOTAL</b></td><td class="rovr">${tot.pts}</td><td>${tot.oreb + tot.dreb}</td>` +
        `<td>${tot.ast}</td><td>${tot.stl}</td><td>${tot.blk}</td><td>${tot.tov}</td>` +
        `<td>${tot.fgm}/${tot.fga}</td><td>${tot.tpm}/${tot.tpa}</td><td>${tot.ftm}/${tot.fta}</td></tr></tfoot></table>`;
    el.hidden = t !== W.boxTab;
  }
}
function teamTotalsAbbr(rbox, t) {
  const tb = { pts: 0, oreb: 0, dreb: 0, ast: 0, stl: 0, blk: 0, tov: 0, pf: 0, fgm: 0, fga: 0, tpm: 0, tpa: 0, ftm: 0, fta: 0 };
  for (const r of Object.values(rbox[t])) for (const k of Object.keys(tb)) tb[k] += r[k];
  return tb;
}
function teamTotals(t) { return teamTotalsAbbr(W.rbox, t); }
function renderTeamStats() {
  const a = teamTotals(W.A), b = teamTotals(W.B);
  const pct = (m, n) => (n ? Math.round(100 * m / n) : 0);
  $("poTeamStats").innerHTML = `<table class="rostertable po-box"><thead><tr><th></th><th>${esc(W.A)}${W.A === W.userAbbr ? " ⭐" : ""}</th><th>${esc(W.B)}${W.B === W.userAbbr ? " ⭐" : ""}</th></tr></thead><tbody>` +
    `<tr><td>FG</td><td>${a.fgm}/${a.fga} (${pct(a.fgm, a.fga)}%)</td><td>${b.fgm}/${b.fga} (${pct(b.fgm, b.fga)}%)</td></tr>` +
    `<tr><td>3PT</td><td>${a.tpm}/${a.tpa} (${pct(a.tpm, a.tpa)}%)</td><td>${b.tpm}/${b.tpa} (${pct(b.tpm, b.tpa)}%)</td></tr>` +
    `<tr><td>FT</td><td>${a.ftm}/${a.fta} (${pct(a.ftm, a.fta)}%)</td><td>${b.ftm}/${b.fta} (${pct(b.ftm, b.fta)}%)</td></tr>` +
    `<tr><td>REB</td><td>${a.oreb + a.dreb} (${a.oreb} off)</td><td>${b.oreb + b.dreb} (${b.oreb} off)</td></tr>` +
    `<tr><td>AST / TO</td><td>${a.ast} / ${a.tov}</td><td>${b.ast} / ${b.tov}</td></tr>` +
    `<tr><td>STL / BLK</td><td>${a.stl} / ${a.blk}</td><td>${b.stl} / ${b.blk}</td></tr></tbody></table>`;
}

// ---------- full-screen team-color takeover ----------
function teamColor(abbr) { return abbr === W.A ? W.colorA : W.colorB; }
function showTakeover(e, done) {
  const tabbr = e.tabbr || W.A;
  const color = teamColor(tabbr);
  const el = $("poTakeover");
  const star = (e.star || tabbr || "").toUpperCase();
  const scoreLine = `${W.A} ${e.a} — ${e.b} ${W.B}`;
  el.style.background = `radial-gradient(900px 480px at 50% 30%, ${color}55 0%, transparent 65%), linear-gradient(160deg, ${color} 0%, #04070d 78%)`;
  el.style.boxShadow = `inset 0 0 180px ${color}`;
  el.innerHTML =
    `<div class="take-kicker">🚨 MAJOR PLAY — ${esc(tabbr)}</div>` +
    `<div class="take-star">${esc(star)}</div>` +
    `<div class="take-text">${esc(e.text)}</div>` +
    `<div class="take-score">${esc(scoreLine)}</div>` +
    `<div class="take-hint">tap to continue</div>`;
  el.hidden = false;
  el.classList.remove("pop");
  void el.offsetWidth;
  el.classList.add("pop");
  clearTimeout(W.takeTO);
  let finished = false;
  const go = () => {
    if (finished) return;
    finished = true;
    el.hidden = true;
    clearTimeout(W.takeTO);
    done();
  };
  el.onclick = go;
  W.takeTO = setTimeout(go, 2300);
}

// ---------- timeouts (your team only; Phase 12.2: NBA procedure) ----------
// Allowances per Rule 5 VI(a)-(b) with 4th-period + late-4th caps; validity
// per VI(d) (dead ball or in-control — a paused-between-chunks request is a
// dead-ball request, always valid unless capped). Clock freezes (VI(g)):
// no liveNext runs while the modal is up. Advance option (VI(g)) is surfaced
// as an eligibility note; positional advancement is NOT representable (the
// sim models no backcourt/frontcourt ball position — see coverage manifest),
// so the timeout preserves clock/state and retains possession.
function timeoutLeft() {
  if (!W) return 0;
  const isOT = W.live.phase === "ot";
  if (isOT) return Math.max(0, 2 - W.to.ot);
  return Math.max(0, 7 - W.to.reg);
}
function updateTimeoutBtn() {
  const b = $("poTimeoutBtn");
  b.textContent = `⏸ Timeout (${W ? timeoutLeft() : 7})`;
  if (W) b.disabled = W.done || timeoutLeft() <= 0;
}
function callTimeout() {
  if (!W || W.done || W.paused || timeoutLeft() <= 0) return;
  if (!$("poTimeoutModal").hidden) return;
  const S = W.live;
  const isOT = S.phase === "ot";
  const q = S.q, clock = Math.max(0, Math.round(S.clock));
  // validity check against the rules layer (caps only — dead-ball valid)
  const lateFourth = (q === 3 && clock <= 180);
  if (!isOT) {
    W.to.reg++;
    if (q === 3) { W.to.fourth++; if (lateFourth) W.to.lateFourth++; }
  } else W.to.ot++;
  updateTimeoutBtn();
  S.runTeam = null; S.runN = 0; // ice the other team's run (the huddle's real value)
  const e = W.lastEvent || { q: 0, clock: 0 };
  // Last-2-min advance eligibility (Rule 5 VI(g)): surfaced, documented.
  let advNote = "";
  try {
    const late = isOT ? clock <= 120 : (q === 3 && clock <= 120);
    if (late) advNote = `<div class="dim" style="margin:6px 0">Last-2-min backcourt advance (Rule 5 VI(g)): eligible in the NBA here — ball-position state isn't modeled by the sim, so the timeout preserves clock and possession instead. No inventing positions.</div>`;
  } catch {}
  $("poTOTitle").textContent = `⏸ Timeout — ${W.userAbbr} ${S.score[W.A]}–${S.score[W.B]} ${W.oppAbbr}`;
  $("poTOBody").innerHTML =
    `<div class="po-qscore">${esc(describeGameState())}</div>` +
    `<div class="dim" style="margin-bottom:8px">Adjust the scheme while the clock is stopped (Rule 5 VI(g): clocks frozen). Resume when ready — the timeout itself grants no boost.</div>` + advNote;
  renderCoachPanel($("poTOPanel"));
  $("poTimeoutModal").hidden = false;
  W.paused = true;
  clearTimeout(W.timer);
  coachLine(`⏸ TIMEOUT — ${W.userAbbr} huddles (charged ${isOT ? "OT" : "regulation"} timeout, ${timeoutLeft()} left). Run iced. Adjust, then resume.`);
  $("poTOResume").onclick = () => {
    if (!W) return;
    $("poTimeoutModal").hidden = true;
    W.paused = false;
    schedule();
  };
}
function describeGameState() {
  const q = W.live.q <= 3 ? W.live.q + 1 : "OT";
  const c = Math.max(0, Math.round(W.lastEvent && W.lastEvent.clock != null ? W.lastEvent.clock : W.live.clock));
  return `${W.userAbbr} ${W.live.score[W.A]} – ${W.live.score[W.B]} ${W.oppAbbr} • Q${q} ${fmtClock(c)}`;
}

// ---------- coaching (your team only): one shared panel, three hosts ----------
// Hosts: live coach bar (#poCoachPanel), timeout modal (#poTOPanel), quarter
// modal (added by showQuarterReport). Same setters everywhere, so a change in
// any host is the same coaching decision. Stable lists (not moving markers):
// reliable at 4x, usable on phones.
const OFF_LABEL = { balanced: "Balanced", bombs: "Bombs away", paint: "Pound paint" };
function oppPlayers() { return (W && W.rosters[W.oppAbbr]) || []; }
function userPlayers() { return (W && W.rosters[W.userAbbr]) || []; }
function topScorerId(abbr) {
  let best = null, bs = -1;
  for (const [pid, bx] of Object.entries(W.rbox[abbr])) {
    if (bx.pts > bs) { bs = bx.pts; best = pid; }
  }
  return best;
}
const DEF_LABEL = { balanced: "Balanced", prop: "Protect paint", perim: "Guard perimeter" };
const PACE_LABEL = { slow: "Slow", normal: "Normal", fast: "Fast" };
function coachName(abbr, pid) {
  if (!pid) return "None";
  return (W.names[abbr] && W.names[abbr][pid]) || pid;
}
function renderCoachPanel(host) {
  if (!W || !host) return;
  host.innerHTML = "";
  const ui = W.coachUI;
  const mkSeg = (kind, options, current) => {
    const wrap = document.createElement("div");
    wrap.className = "seg";
    wrap.setAttribute("role", "group");
    for (const [val, label] of options) {
      const b = document.createElement("button");
      b.type = "button";
      b.textContent = label;
      b.dataset.seg = kind;
      b.dataset.val = val;
      if (val === current) b.classList.add("on");
      b.addEventListener("click", () => setCoach(kind, val));
      wrap.appendChild(b);
    }
    return wrap;
  };
  const row1 = document.createElement("div");
  row1.className = "po-coach-row";
  const lab = (t) => { const s = document.createElement("span"); s.className = "po-coach-lab"; s.textContent = t; return s; };
  row1.append(lab("Offense"), mkSeg("off", Object.entries(OFF_LABEL), ui.off),
    lab("Defense"), mkSeg("def", Object.entries(DEF_LABEL), ui.def),
    lab("Pace"), mkSeg("pace", Object.entries(PACE_LABEL), ui.pace));
  const row2 = document.createElement("div");
  row2.className = "po-coach-row";
  row2.append(lab("Feature"));
  const feat = document.createElement("select");
  feat.setAttribute("aria-label", "Featured offensive player");
  feat.innerHTML = `<option value="">None</option>` + userPlayers().map((p) => `<option value="${esc(p.id)}"${ui.featId === p.id ? " selected" : ""}>${esc(p.name)}</option>`).join("");
  feat.addEventListener("change", () => setCoach("feat", feat.value || null));
  const focus = document.createElement("select");
  focus.setAttribute("aria-label", "Defensive focus opponent");
  focus.innerHTML = `<option value="">None</option>` + oppPlayers().map((p) => `<option value="${esc(p.id)}"${ui.focusId === p.id ? " selected" : ""}>${esc(p.name)}</option>`).join("");
  focus.addEventListener("change", () => setCoach("focus", focus.value || null));
  row2.append(feat, lab("Focus"), focus);
  const crash = document.createElement("button");
  crash.type = "button"; crash.className = "btn ghost"; crash.dataset.tog = "crash";
  crash.textContent = "📦 Crash glass";
  crash.addEventListener("click", () => setCoach("crash", !W.coachUI.crash));
  const care = document.createElement("button");
  care.type = "button"; care.className = "btn ghost"; care.dataset.tog = "care";
  care.textContent = "🧤 Value ball";
  care.addEventListener("click", () => setCoach("care", !W.coachUI.care));
  const hype = document.createElement("button");
  hype.type = "button"; hype.className = "btn ghost"; hype.id = ""; hype.dataset.hype = "1";
  hype.addEventListener("click", hypeCrowd);
  row2.append(crash, care, hype);
  host.append(row1, row2);
  refreshCoachUI();
}
function setCoach(kind, val) {
  if (!W || W.done) return;
  const ui = W.coachUI;
  if (kind === "off") {
    if (!OFF_LABEL[val]) return;
    ui.off = val;
    coachLine(`OFFENSE → ${OFF_LABEL[val].toUpperCase()}${val === "balanced" ? " — base scheme." : val === "bombs" ? " — spacing for threes; your shooters decide." : " — pound it inside; spacing tightens."}`);
  } else if (kind === "def") {
    if (!DEF_LABEL[val]) return;
    ui.def = val;
    coachLine(`DEFENSE → ${DEF_LABEL[val].toUpperCase()}${val === "balanced" ? " — straight up." : val === "prop" ? " — wall off the paint; the arc loosens." : " — chase shooters; the lane loosens."}`);
  } else if (kind === "pace") {
    if (!PACE_LABEL[val]) return;
    ui.pace = val;
    coachLine(`PACE → ${PACE_LABEL[val].toUpperCase()}${val === "normal" ? " — our tempo." : val === "fast" ? " — push it; more trips both ways." : " — bleed the clock; fewer trips."}`);
  } else if (kind === "feat") {
    ui.featId = val || null;
    coachLine(ui.featId ? `FEATURE → ${coachName(W.userAbbr, ui.featId).toUpperCase()} — more touches, same percentages.` : "FEATURE → NONE — spread it around.");
  } else if (kind === "focus") {
    ui.focusId = val || null;
    coachLine(ui.focusId ? `DEFENSIVE FOCUS → ${coachName(W.oppAbbr, ui.focusId).toUpperCase()} — tilt the D his way; his teammates eat easier.` : "FOCUS → NONE — guard everyone straight up.");
  } else if (kind === "crash") {
    ui.crash = !!val;
    coachLine(`CRASH THE GLASS — ${ui.crash ? "ON, send bodies." : "off."}`);
  } else if (kind === "care") {
    ui.care = !!val;
    coachLine(`VALUE THE BALL — ${ui.care ? "ON, no hero passes." : "off."}`);
  }
  applyCoachToEngine();
  refreshCoachUI();
}
function refreshCoachUI() {
  if (!W) return;
  document.querySelectorAll("#poCoachPanel [data-seg], #poTOPanel [data-seg], #poQCoachPanel [data-seg]").forEach((b) => {
    b.classList.toggle("on", W.coachUI[b.dataset.seg] === b.dataset.val);
  });
  document.querySelectorAll("#poCoachPanel [data-tog], #poTOPanel [data-tog], #poQCoachPanel [data-tog]").forEach((b) => {
    b.classList.toggle("on", !!W.coachUI[b.dataset.tog]);
  });
  updateTimeoutBtn();
  const hypeBtns = document.querySelectorAll("[data-hype]");
  hypeBtns.forEach((h) => { h.textContent = `📣 Hype crowd (${W.hype})`; h.disabled = W.hype <= 0 || W.done; });
}
function applyCoachToEngine() {
  const c = W.live.coach[W.userAbbr];
  const ui = W.coachUI;
  c.off = ui.off; c.def = ui.def; c.pace = ui.pace;
  c.crash = ui.crash ? 1 : 0; c.care = ui.care ? 1 : 0;
  c.featId = ui.featId; c.focusId = ui.focusId;
}
function coachLine(msg) {
  const last = { a: W.live.score[W.A], b: W.live.score[W.B] };
  applyEvent({ q: W.live.q <= 3 ? W.live.q : 3, clock: 0, kind: "coach", text: `🎙 COACH (${W.userAbbr}): ${msg}`, ...last });
}
function buildCoachBar() {
  // Phase 15: name the user's Head Coach identity in the bar header.
  let hcLabel = W.userAbbr;
  try {
    const st = styleForTeam(W.userAbbr).name;
    const phil = offPhilForTeam(W.userAbbr);
    hcLabel = `${W.userAbbr} · ${st}${phil !== "balanced" ? " · " + phil : ""}`;
  } catch { hcLabel = W.userAbbr; }
  $("poCoachTeam").textContent = hcLabel;
  renderCoachPanel($("poCoachPanel"));
}
function hypeCrowd() {
  if (!W || W.done || W.hype <= 0) return;
  W.hype--;
  W.live.coach[W.userAbbr].hypeLeft = 6;
  coachLine("HYPE THE CROWD — the building is shaking! Shooting lifts for a few trips.");
  refreshCoachUI();
}

// ---------- quarter snapshots + coaching report ----------
function snapTotals() {
  return { [W.A]: { ...teamTotals(W.A) }, [W.B]: { ...teamTotals(W.B) } };
}
function snapBox() {
  const out = {};
  for (const t of [W.A, W.B]) {
    out[t] = {};
    for (const [pid, bx] of Object.entries(W.rbox[t])) out[t][pid] = { ...bx };
  }
  return out;
}
function diffBox() {
  // per-player quarter deltas from W.qBoxSnap
  const out = {};
  for (const t of [W.A, W.B]) {
    out[t] = {};
    for (const [pid, bx] of Object.entries(W.rbox[t])) {
      const prev = (W.qBoxSnap[t] && W.qBoxSnap[t][pid]) || {};
      const d = {};
      for (const k of Object.keys(bx)) d[k] = bx[k] - (prev[k] || 0);
      out[t][pid] = d;
    }
  }
  return out;
}
function showQuarterReport(qHeaderIdx, resume) {
  const q = qHeaderIdx === 4 ? 3 : qHeaderIdx - 1; // just-finished quarter index
  const cur = snapTotals();
  const u = cur[W.userAbbr], o = cur[W.oppAbbr];
  const pu = W.qSnap[W.userAbbr], po = W.qSnap[W.oppAbbr];
  const qd = (tb, prev) => {
    const d = {};
    for (const k of Object.keys(tb)) d[k] = tb[k] - (prev[k] || 0);
    return d;
  };
  const U = qd(u, pu), O = qd(o, po);
  const pct = (m, n) => (n ? Math.round(100 * m / n) : 0);
  const uFG = pct(U.fgm, U.fga), oFG = pct(O.fgm, O.fga);
  const u3 = pct(U.tpm, U.tpa), o3 = pct(O.tpm, O.tpa);
  const uREB = U.oreb + U.dreb, oREB = O.oreb + O.dreb;
  const uSTK = U.stl + U.blk, oSTK = O.stl + O.blk;
  const rows = [
    ["PTS", U.pts, O.pts, "pts"],
    ["FG", `${U.fgm}/${U.fga} (${uFG}%)`, `${O.fgm}/${O.fga} (${oFG}%)`, "fg", uFG - oFG],
    ["3PT", `${U.tpm}/${U.tpa} (${u3}%)`, `${O.tpm}/${O.tpa} (${o3}%)`, "3p", u3 - o3],
    ["REB", `${uREB} (${U.oreb} off)`, `${oREB} (${O.oreb} off)`, "reb", uREB - oREB],
    ["AST", U.ast, O.ast, "ast", U.ast - O.ast],
    ["TO", U.tov, O.tov, "to", O.tov - U.tov],
    ["STL+BLK", uSTK, oSTK, "stk", uSTK - oSTK],
  ];
  // strengths = biggest positive margins, weaknesses = biggest negative
  const scored = [
    { label: "Scoring (+PTS)", m: U.pts - O.pts, fix: "three" },
    { label: "Shooting (FG%)", m: uFG - oFG, fix: "paint" },
    { label: "Outside shot (3P%)", m: u3 - o3, fix: "three" },
    { label: "Glass (REB)", m: uREB - oREB, fix: "crash" },
    { label: "Ball movement (AST)", m: U.ast - O.ast, fix: "hot" },
    { label: "Ball security (TO)", m: (O.tov - U.tov) * 2, fix: "care" },
    { label: "Disruption (STL+BLK)", m: (uSTK - oSTK) * 2, fix: "def" },
  ].sort((x, y) => y.m - x.m);
  const strengths = scored.filter((s) => s.m > 0).slice(0, 2);
  const weaknesses = scored.filter((s) => s.m < 0).slice(-2).reverse();
  // quarter top dog + opp threat
  const qbox = diffBox();
  const topU = Object.entries(qbox[W.userAbbr]).map(([pid, d]) => ({ pid, d })).sort((x, y) => y.d.pts - x.d.pts)[0];
  const topO = Object.entries(qbox[W.oppAbbr]).map(([pid, d]) => ({ pid, d })).sort((x, y) => y.d.pts - x.d.pts)[0];
  const topUName = topU ? W.names[W.userAbbr][topU.pid] : "—";
  const topOName = topO ? W.names[W.oppAbbr][topO.pid] : "—";
  const qName = QL[q] || `Q${q + 1}`;
  $("poQTitle").textContent = `⏸ End of ${qName} — Coach ${W.userAbbr}`;
  $("poQBody").innerHTML =
    `<div class="po-qscore">${esc(W.userAbbr)} ${U.pts} — ${O.pts} ${esc(W.oppAbbr)} <span class="dim">this quarter</span></div>` +
    `<table class="rostertable po-box"><thead><tr><th></th><th>${esc(W.userAbbr)} ⭐</th><th>${esc(W.oppAbbr)}</th></tr></thead><tbody>` +
    rows.map((r) => `<tr><td>${r[0]}</td><td>${r[1]}</td><td>${r[2]}</td></tr>`).join("") +
    `</tbody></table>` +
    `<div class="po-qcols"><div class="po-qgood"><h4>✅ Strengths</h4>${strengths.length ? strengths.map((s) => `<div>• ${esc(s.label)} (+${s.m})</div>`).join("") : "<div>None — tighten up.</div>"}</div>` +
    `<div class="po-qbad"><h4>🚨 Weaknesses</h4>${weaknesses.length ? weaknesses.map((s) => `<div>• ${esc(s.label)} (${s.m})</div>`).join("") : "<div>None — keep rolling.</div>"}</div></div>` +
    `<div class="po-qstars">🔥 Your best: <b>${esc(topUName)}${topU ? ` (${topU.d.pts} PTS)` : ""}</b> &nbsp;•&nbsp; 😤 Their threat: <b>${esc(topOName)}${topO ? ` (${topO.d.pts} PTS)` : ""}</b></div>`;
  const acts = $("poQActions");
  acts.innerHTML = "";
  // weakness-driven one-tap suggestions (informational; coach decides via these or the panel)
  const seen = new Set();
  for (const w of weaknesses.slice(0, 2)) {
    const key = w.fix;
    if (seen.has(key)) continue;
    seen.add(key);
    const b = document.createElement("button");
    b.className = "btn ghost";
    if (key === "three" || key === "paint") {
      b.textContent = `Fix it: ${key === "three" ? "🎯 Bombs away" : "🏀 Pound the paint"}`;
      b.addEventListener("click", () => { setCoach("off", key === "three" ? "bombs" : "paint"); b.disabled = true; });
    } else if (key === "crash" || key === "care") {
      b.textContent = `Fix it: ${key === "crash" ? "📦 Crash the glass" : "🧤 Value the ball"}`;
      b.addEventListener("click", () => { setCoach(key, true); b.disabled = true; });
    } else if (key === "hot") {
      b.textContent = topU ? `Fix it: 🔥 Feature ${topUName}` : "Fix it: 🔥 Feature best";
      b.addEventListener("click", () => { if (topU) setCoach("feat", topU.pid); b.disabled = true; });
    } else { // def: scheme answers the specific leak
      const scheme = w.key === "3p" ? "perim" : "prop";
      b.textContent = `Fix it: ${scheme === "perim" ? "🛡 Guard perimeter" : "🛡 Protect paint"}`;
      b.addEventListener("click", () => { setCoach("def", scheme); b.disabled = true; });
    }
    acts.appendChild(b);
  }
  if (topO && topO.d.pts >= 6) {
    const b = document.createElement("button");
    b.className = "btn ghost";
    b.textContent = `🎯 Focus ${topOName}`;
    b.addEventListener("click", () => { setCoach("focus", topO.pid); b.disabled = true; });
    acts.appendChild(b);
  }
  if (!acts.children.length) {
    const b = document.createElement("button");
    b.className = "btn ghost";
    b.textContent = "Keep the scheme — no changes";
    b.addEventListener("click", () => { coachLine("Stay the course — same scheme."); b.disabled = true; });
    acts.appendChild(b);
  }
  // full coaching checkpoint: same panel as the live bar + timeout
  let qpanel = $("poQCoachPanel");
  if (!qpanel) {
    qpanel = document.createElement("div");
    qpanel.id = "poQCoachPanel";
    qpanel.style.marginTop = "10px";
    $("poQuarterModal").querySelector(".modal").insertBefore(qpanel, $("poQContinue").parentElement);
  }
  renderCoachPanel(qpanel);
  $("poQuarterModal").hidden = false;
  $("poQContinue").onclick = () => {
    $("poQuarterModal").hidden = true;
    W.qSnap = snapTotals();
    W.qBoxSnap = snapBox();
    resume();
  };
}

// ---------- finish / skip / abandon ----------
function gameCoachingNote() {
  const u = teamTotals(W.userAbbr), o = teamTotals(W.oppAbbr);
  const pct = (m, n) => (n ? Math.round(100 * m / n) : 0);
  const bits = [];
  if (u.pts >= o.pts) bits.push(`outscored them ${u.pts}–${o.pts}`);
  if (pct(u.fgm, u.fga) >= pct(o.fgm, o.fga)) bits.push(`shot it better (${pct(u.fgm, u.fga)}% FG)`);
  if (u.oreb + u.dreb >= o.oreb + o.dreb) bits.push(`won the glass (${u.oreb + u.dreb} REB)`);
  if (u.ast >= o.ast) bits.push(`moved it (${u.ast} AST)`);
  if (u.tov <= o.tov) bits.push(`took care of it (${u.tov} TO)`);
  if (!bits.length) bits.push("fought to the end — check the tape, run it back");
  return `🎙 Coach's note (${W.userAbbr}): you ${bits.join(" • ")}.`;
}

function finish() {
  if (!W || W.done) return;
  W.done = true;
  clearTimeout(W.timer);
  const g = W.live;
  // Phase 9: SIM COMPLETE -> FINAL FROZEN -> GAME RECORD -> aggregates -> UI.
  // finish() is the single watch-path boundary: live-watch and Skip-to-Result
  // both drain liveNext into the same authoritative S, so both persist the
  // identical record. Abandon never reaches here (backOut bypasses finish).
  // Exactly-once: W.done guard above + recordGame dedupes by gameId.
  if (W.histCtx) {
    try {
      Hist.recordGame(Hist.buildEngineGame(W.histCtx, g, W.rosters));
    } catch (err) { console.warn("[history] record failed — game continues", err); }
  }
  try { if (W.adapter) W.adapter.onFinal(g); } catch {} // settle court, report
  const last = g.finalEmitted ? { a: g.score[g.a.abbr], b: g.score[g.b.abbr], q: 4, clock: 0 } : { a: g.score[W.A], b: g.score[W.B], q: 4, clock: 0 };
  updateBug(last);
  renderBox();
  renderTeamStats();
  const QN = ["Q1", "Q2", "Q3", "Q4"];
  const p = g.result && g.result.potg;
  const pLine = p ? `${esc(p.name)} (${esc(p.abbr)}) — ${p.bx.pts} PTS, ${p.bx.oreb + p.bx.dreb} REB, ${p.bx.ast} AST` : "";
  $("poFinalBar").innerHTML =
    `<div class="po-final-score">FINAL — ${esc(W.A)} ${g.score[W.A]} • ${g.score[W.B]} ${esc(W.B)}</div>` +
    `<div class="po-quarters">${QN.map((qn, i) => `<span>${qn}: ${g.qscore[i][0]}–${g.qscore[i][1]}</span>`).join(" ")}</div>` +
    (pLine ? `<div class="po-potg">⭐ Player of the game: ${pLine}</div>` : "") +
    `<div class="po-coachnote">${esc(gameCoachingNote())}</div>` +
    `<div class="actions"><button class="btn" id="poBackBtn">Back to bracket →</button></div>`;
  $("poFinalBar").hidden = false;
  $("poQuarterModal").hidden = true;
  $("poTimeoutModal").hidden = true;
  $("poTakeover").hidden = true;
  $("poGameSkip").hidden = true;
  $("poGameBack").textContent = "Back to bracket →";
  updateTimeoutBtn();
  $("poFeed").scrollTop = $("poFeed").scrollHeight;
}

function skipToEnd() {
  if (!W || W.done) return;
  clearTimeout(W.timer);
  const g = W.live;
  let chunk;
  let guard = 0;
  while ((chunk = window.POEngine.liveNext(g)) !== null && guard++ < 5000) {
    for (const e of chunk) {
      if (e.d) {
        for (const [tabbr, pid, delta] of e.d) {
          const bx = W.rbox[tabbr] && W.rbox[tabbr][pid];
          if (!bx) continue;
          for (const k of Object.keys(delta)) bx[k] = (bx[k] || 0) + delta[k];
        }
      }
      updateBug(e);
      const feed = $("poFeed");
      const line = document.createElement("div");
      const pre = e.jb ? "◉ JUMP BALL — " : e.kind === "foul" ? `🚨 ${e.foulType === "and-one" ? "AND-ONE" : e.foulType === "offensive" ? "OFFENSIVE FOUL" : e.foulType === "loose-defensive" || e.foulType === "loose-offensive" ? "LOOSE-BALL FOUL" : "SHOOTING FOUL"}${e.teamFoulN != null ? ` (team foul #${e.teamFoulN}${e.penaltyInEffect ? ", penalty" : ""})` : ""} — ` : "";
      if (["quarter", "run", "lead", "moment", "final", "timeout", "coach"].includes(e.kind) || e.jb) {
        line.className = "ev-banner ev-" + e.kind;
        line.textContent = pre + e.text;
      } else {
        line.className = "ev ev-" + e.kind;
        line.innerHTML = `<span class="ev-meta">${QL[e.q] || ""} ${fmtClock(e.clock)}</span><span>${esc(pre + e.text)}</span>`;
      }
      feed.appendChild(line);
    }
  }
  $("poFeed").scrollTop = $("poFeed").scrollHeight;
  // Phase 6 §20: sim already drained above — cancel visuals, reconcile.
  try { if (W.adapter) W.adapter.onSkip(g); } catch {}
  finish();
}

function disposeAdapter() {
  // Phase 6 §21: leaving Watch — no dangling rAF/queue/effects.
  try { if (W && W.adapter) W.adapter.dispose(); } catch {}
  if (typeof window !== "undefined") window.__simVizAdapter = null;
}

function backOut() {
  if (!W) return;
  clearTimeout(W.timer);
  clearTimeout(W.takeTO);
  const cb = W.onDone;
  disposeAdapter();
  W = null;
  $("poTakeover").hidden = true;
  $("poQuarterModal").hidden = true;
  cb(null); // abandoned mid-game: nothing counts
}

$("poGameSpeed").addEventListener("click", () => {
  if (!W || W.done) return;
  W.delay = W.delay === 750 ? 180 : 750;
  $("poGameSpeed").textContent = W.delay === 750 ? "Speed: 1x" : "Speed: 4x";
  try { if (W.adapter) W.adapter.setSpeed(W.delay === 750 ? 1 : 4); } catch {} // §23
  schedule();
});
$("poGameSkip").addEventListener("click", skipToEnd);
$("poTimeoutBtn").addEventListener("click", callTimeout);
$("poBoxTabs").addEventListener("click", (e) => {
  const b = e.target.closest("[data-t]");
  if (!b || !W || W.done) return;
  if (W.boxTab !== b.dataset.t) { W.boxTab = b.dataset.t; renderBox(); }
});
$("poGameBack").addEventListener("click", () => {
  if (!W) return;
  if (W.done) {
    const cb = W.onDone;
    disposeAdapter();
    const res = { a: W.live.score[W.A], b: W.live.score[W.B] };
    W = null;
    cb(res);
  } else backOut();
});
document.addEventListener("click", (e) => {
  if (e.target && e.target.id === "poBackBtn") {
    if (!W) return;
    const cb = W.onDone;
    disposeAdapter();
    const res = { a: W.live.score[W.A], b: W.live.score[W.B] };
    W = null;
    cb(res);
  }
});

if (typeof window !== "undefined") window.POWatch = { openWatchGame };
