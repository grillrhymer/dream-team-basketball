/* Season Mode — 30-team fantasy draft (10-man rosters) + 29-day round-robin
   season with full-length 12-minute-quarter games (starters Q1/Q3, bench Q2/Q4)
   + top-2 best-of-3 championship series. Self-contained like playoff.js. */
import { openWatchGame } from "./watch.js";
/* Phase 9: persistent game records. Watched games record via watch finish()
   (meta.hist ctx); quick-simmed games record score-only rows at the sim
   call sites. Sim code untouched — only results already produced are stored. */
import * as Hist from "./history/game-history.js";
import { pfaTeam, franchiseCodes, pfaLogo, pfaBackdrop, pickFloor } from "./pfa/league.js";
/* Historic pool codes (NJN, CHH, CHO, SEA…) share their current franchise's art. */
const FRANCHISE_ALIAS = { NJN: "BRK", CHH: "CHA", CHO: "CHA", SEA: "OKC" };
const teamArt = (abbr) => pfaLogo(abbr) || `src/teams/${FRANCHISE_ALIAS[abbr] || abbr || "BRK"}.jpg`;
/* PFA pilot: arena backdrop art for original franchises, legacy jersey panels otherwise. */
const teamBackdrop = (abbr) => pfaBackdrop(abbr) || pfaLogo(abbr) || `src/teams/${FRANCHISE_ALIAS[abbr] || abbr || "BRK"}.jpg`;

const $ = (id) => document.getElementById(id);
const SLOTS = ["PG", "SG", "SF", "PF", "C"];
const BENCH = ["B1", "B2", "B3", "B4", "B5"];
const ALL_SLOTS = [...SLOTS, ...BENCH];
const ELIG = {
  "G": ["PG", "SG"], "G-F": ["PG", "SG", "SF"], "F-G": ["SG", "SF", "PF"],
  "F": ["SF", "PF"], "F-C": ["SF", "PF", "C"], "C-F": ["PF", "C"], "C": ["C"],
};
const FALLBACK = { PG: ["PG"], SG: ["SG"], SF: ["SF"], PF: ["PF"], C: ["C"], F: ["SF", "PF"], G: ["PG", "SG"] };
function eligFor(ps, coarse) {
  if (coarse && ELIG[coarse]) return ELIG[coarse];
  if (ps && FALLBACK[ps]) return FALLBACK[ps];
  return [...SLOTS];
}
function esc(s) {
  return String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
}
function fmt(n, d = 1) {
  if (n == null || isNaN(n)) return "—";
  return Number(n).toFixed(d);
}
function shuffle(a) {
  a = [...a];
  for (let i = a.length - 1; i > 0; i--) {
    const j = (Math.random() * (i + 1)) | 0;
    [a[i], a[j]] = [a[j], a[i]];
  }
  return a;
}
function gauss() {
  return ((Math.random() + Math.random() + Math.random()) - 1.5) / 1.5 * 7;
}

let SDB = null, SOVR = {}, SPOOL = [], SATTR = {};
let SN = null;
let cpuTimer = null;

async function ensureData() {
  if (SDB) return;
  const [d, o, pq, at] = await Promise.all([
    fetch("src/nba-data.json").then((r) => { if (!r.ok) throw new Error("data"); return r.json(); }),
    fetch("src/overalls-2k27.json").then((r) => (r.ok ? r.json() : { overalls: {} })).catch(() => ({ overalls: {} })),
    fetch("src/pool-2k27.json").then((r) => (r.ok ? r.json() : { pool: [] })).catch(() => ({ pool: [] })),
    fetch("src/attrs-2k27.json").then((r) => (r.ok ? r.json() : { attrs: {} })).catch(() => ({ attrs: {} })),
  ]);
  SDB = d;
  SOVR = o.overalls || {};
  SPOOL = pq.pool || [];
  SATTR = at.attrs || {};
}
function teamInfo(abbr) {
  const p = pfaTeam(abbr);
  if (p) return { city: p.city, name: p.name, color: p.colors[0] };
  const t = SDB.teams[abbr];
  if (t) return { city: t[0], name: t[1], color: t[2] };
  return { city: "", name: abbr, color: "#666" };
}
function teamLabel(abbr) {
  const t = teamInfo(abbr);
  return `${t.city} ${t.name}`.trim();
}
function estOvr(pts) {
  return Math.min(80, Math.round(68 + (pts || 0) * 0.7));
}
function shortY(y) {
  return `’${String(y).slice(2)}`;
}
function buildPool() {
  const best = new Map();
  const consider = (y, tm, r) => {
    const [id, ps, g, gs, mp, pts, trb, ast, stl, blk] = r;
    const pl = SDB.players[id] || [id, "?"];
    const key = `${y}:${tm}:${id}`;
    const ovr = SOVR[key] ?? estOvr(pts);
    const cur = best.get(id);
    if (!cur || ovr > cur.ovr) {
      best.set(id, {
        id, name: pl[0], ps, elig: eligFor(ps, pl[1]), ovr,
        pts: pts || 0, trb: trb || 0, ast: ast || 0, stl: stl || 0, blk: blk || 0,
        mp: mp || 20, g: g || 82, tm, season: y, attr: SATTR[key] || null,
      });
    }
  };
  for (const [tm, rows] of Object.entries(SDB.seasons["2026"])) {
    for (const r of rows) consider("2026", tm, r);
  }
  for (const key of SPOOL) {
    const [y, tm] = key.split(":");
    if (y === "2026") continue;
    const rows = (SDB.seasons[y] || {})[tm] || [];
    for (const r of rows) consider(y, tm, r);
  }
  const out = [...best.values()];
  out.sort((a, b) => b.ovr - a.ovr || b.pts - a.pts);
  return out;
}

// ---------- views ----------
function snShow(id) {
  for (const v of document.querySelectorAll(".poview")) v.hidden = true;
  const m = $("menuOverlay"), g = $("gameView"), r = $("rosterView");
  if (m) m.hidden = true;
  if (g) g.hidden = true;
  if (r) r.hidden = true;
  if (id) $(id).hidden = false;
  window.scrollTo({ top: 0 });
}
function quitToMenu() {
  if (cpuTimer) { clearTimeout(cpuTimer); cpuTimer = null; }
  SN = null;
  for (const v of document.querySelectorAll(".poview")) v.hidden = true;
  $("gameView").hidden = false;
  $("menuOverlay").hidden = false;
  window.scrollTo({ top: 0 });
}
function snMsg(t) {
  const m = $("snDraftMsg");
  m.textContent = t;
  m.className = "msg show " + (t ? "warn" : "");
  clearTimeout(snMsg._t);
  if (t) snMsg._t = setTimeout(() => { m.className = "msg"; }, 3500);
}

// ---------- setup ----------
function renderSetup() {
  const codes = franchiseCodes(Object.keys(SDB.seasons["2026"])).sort((a, b) => teamLabel(a).localeCompare(teamLabel(b)));
  const g = $("snTeamGrid");
  g.innerHTML = "";
  SN.sel = null;
  $("snConfirm").disabled = true;
  for (const c of codes) {
    const b = document.createElement("button");
    b.className = "po-team";
    b.innerHTML = `<img loading="lazy" src="${teamArt(c)}" alt=""><span>${esc(teamLabel(c))}</span>`;
    b.addEventListener("click", () => {
      SN.sel = c;
      g.querySelectorAll(".po-team").forEach((x) => x.classList.toggle("sel", x === b));
      $("snConfirm").disabled = false;
    });
    g.appendChild(b);
  }
}

// ---------- fantasy draft: 30 teams x 10 rounds ----------
function startDraft() {
  SN.runId = Hist.newRunId("SEASON"); // Phase 9: fresh universe per run
  Hist.setActiveRun("SEASON", SN.runId);
  const others = shuffle(franchiseCodes(Object.keys(SDB.seasons["2026"])).filter((c) => c !== SN.sel));
  const teams = shuffle([
    { abbr: SN.sel, user: true },
    ...others.slice(0, 29).map((abbr) => ({ abbr, user: false })),
  ]).map((t) => ({ ...t, roster: {} }));
  SN.teams = teams;
  SN.order = teams.map((_, i) => i);
  SN.pick = 0;
  SN.drafted = new Set();
  SN.pool = buildPool();
  SN.selPid = null;
  SN.log = [];
  SN.fPos = "ALL"; SN.fTeam = "ALL"; SN.fSort = "ovr"; SN.fQ = "";
  $("snPosF").value = "ALL"; $("snSort").value = "ovr"; $("snSearch").value = "";
  const tf = $("snTeamF");
  tf.innerHTML = `<option value="ALL">All teams</option>`;
  for (const c of Object.keys(SDB.seasons["2026"]).sort((a, b) => teamLabel(a).localeCompare(teamLabel(b)))) {
    const o = document.createElement("option");
    o.value = c;
    o.textContent = teamLabel(c);
    tf.appendChild(o);
  }
  snShow("snDraft");
  renderDraft();
  maybeCpu();
}
function draftRound() {
  return Math.floor(SN.pick / 30);
}
function currentTeam() {
  if (SN.pick >= 300) return null;
  const o = SN.pick % 30;
  return SN.teams[SN.order[draftRound() % 2 === 0 ? o : 29 - o]];
}
function myTeam() {
  return SN.teams.find((t) => t.user);
}
function renderDraft() {
  const t = currentTeam();
  const r = draftRound();
  $("snClock").textContent = SN.pick >= 300 ? "Draft complete" :
    `Round ${r + 1}/10 • Pick ${SN.pick + 1}/300 — ${t.user ? "⭐ YOUR PICK" : "on the clock: " + teamLabel(t.abbr)}`;
  const me = myTeam();
  const filled = ALL_SLOTS.filter((s) => me.roster[s]).length;
  $("snMyCount").textContent = `${filled}/10`;
  const sel = SN.selPid ? SN.pool.find((p) => p.id === SN.selPid) : null;
  const box = $("snMySlots");
  box.innerHTML = "";
  for (const s of ALL_SLOTS) {
    const p = me.roster[s];
    const isBench = BENCH.includes(s);
    const canTake = !p && sel && (isBench || sel.elig.includes(s)) && t && t.user;
    const d = document.createElement("div");
    d.className = "slot" + (p ? " filled" : "") + (canTake ? " active" : "");
    d.innerHTML = p
      ? `<span class="slot-pos">${s}</span><span class="slot-name">${esc(p.name)}</span><span class="slot-sub">${p.ovr} OVR${isBench ? " • bench" : ""}</span>`
      : `<span class="slot-pos">${s}</span><span class="slot-empty">${canTake ? "tap to draft" : isBench ? "bench — any" : "open"}</span>`;
    d.addEventListener("click", () => draftIntoSlot(s));
    box.appendChild(d);
  }
  const rows = filteredPool();
  const tb = $("snDraftBody");
  tb.innerHTML = "";
  const frag = document.createDocumentFragment();
  for (const p of rows) {
    const tr = document.createElement("tr");
    if (p.id === SN.selPid) tr.className = "sel";
    tr.innerHTML = `<td>${esc(p.name)}</td><td class="rpos">${p.elig.join("/")}</td>` +
      `<td class="rpos">${p.tm} ${shortY(p.season)}</td><td class="rovr">${p.ovr}</td><td class="rppg">${fmt(p.pts)}</td>`;
    tr.addEventListener("click", () => selectPlayer(p.id));
    frag.appendChild(tr);
  }
  tb.appendChild(frag);
  $("snAvail").textContent = `${rows.length} available`;
  $("snLog").innerHTML = SN.log.slice(0, 6).map((l) => `<div>${esc(l)}</div>`).join("") || `<span class="dim">No picks yet.</span>`;
  $("snSkip").hidden = !(t && !t.user);
}
function filteredPool() {
  let rows = SN.pool.filter((p) => !SN.drafted.has(p.id));
  if (SN.fPos !== "ALL") rows = rows.filter((p) => p.elig.includes(SN.fPos));
  if (SN.fTeam !== "ALL") rows = rows.filter((p) => p.tm === SN.fTeam);
  if (SN.fQ) rows = rows.filter((p) => p.name.toLowerCase().includes(SN.fQ));
  if (SN.fSort === "pts") rows = [...rows].sort((a, b) => b.pts - a.pts || b.ovr - a.ovr);
  else if (SN.fSort === "name") rows = [...rows].sort((a, b) => a.name.localeCompare(b.name));
  return rows;
}
function selectPlayer(pid) {
  const t = currentTeam();
  if (!t || !t.user) { snMsg("Wait for your turn — CPU is picking."); return; }
  SN.selPid = SN.selPid === pid ? null : pid;
  const p = SN.pool.find((x) => x.id === pid);
  if (SN.selPid && p) snMsg(`${p.name} — tap an open slot (${p.elig.join("/")} start, or any bench).`);
  else snMsg("");
  renderDraft();
}
function draftIntoSlot(s) {
  const t = currentTeam();
  if (!t || !t.user) return;
  const me = myTeam();
  if (me.roster[s]) return;
  if (!SN.selPid) { snMsg("Tap a player first, then tap a slot."); return; }
  const p = SN.pool.find((x) => x.id === SN.selPid);
  if (!p || SN.drafted.has(p.id)) { SN.selPid = null; renderDraft(); return; }
  if (!BENCH.includes(s) && !p.elig.includes(s)) { snMsg(`⛔ ${p.name} can't start at ${s} — plays ${p.elig.join(" / ")}. Try a bench slot.`); return; }
  me.roster[s] = p;
  SN.drafted.add(p.id);
  SN.log.unshift(`YOU → ${p.name} (${s})`);
  SN.selPid = null;
  snMsg("");
  SN.pick++;
  renderDraft();
  maybeCpu();
}
function maybeCpu() {
  if (cpuTimer) { clearTimeout(cpuTimer); cpuTimer = null; }
  if (SN.pick >= 300) { finishDraft(); return; }
  const t = currentTeam();
  if (t && !t.user) {
    cpuTimer = setTimeout(() => {
      cpuPick(t);
      SN.pick++;
      renderDraft();
      maybeCpu();
    }, 120);
  }
}
/* SIM DRAFT RULE — pick for the EMPTY POSITION, never just the first player
   available on the board: look at which starter slots are still open, take the
   best-rated (OVR, then PTS) undrafted player eligible for one of those open
   slots, and seat him in his primary (first-listed eligible) open position.
   (The pool happens to be OVR-sorted so board order agrees, but the rule is
   stated on the open slots — re-sorting/filtering the board can't change it.) */
function cpuPick(t) {
  const open = SLOTS.filter((s) => !t.roster[s]);
  if (open.length) {
    let best = null;
    for (const p of SN.pool) {
      if (SN.drafted.has(p.id)) continue;
      if (!p.elig.some((e) => open.includes(e))) continue; // fills no empty position — skip
      if (!best || p.ovr > best.ovr || (p.ovr === best.ovr && p.pts > best.pts)) best = p;
    }
    if (best) {
      const s = best.elig.find((e) => open.includes(e)); // primary open position first
      t.roster[s] = best;
      SN.drafted.add(best.id);
      SN.log.unshift(`${t.abbr} → ${best.name} (${s})`);
      return;
    }
  }
  // Bench slots are positionless, so top-of-board really is the right pick here.
  for (const p of SN.pool) {
    if (SN.drafted.has(p.id)) continue;
    const s = BENCH.find((s) => !t.roster[s]);
    if (s) {
      t.roster[s] = p;
      SN.drafted.add(p.id);
      SN.log.unshift(`${t.abbr} → ${p.name} (${s})`);
      return;
    }
  }
}
function skipToUser() {
  if (cpuTimer) { clearTimeout(cpuTimer); cpuTimer = null; }
  let guard = 0;
  while (SN.pick < 300 && !currentTeam().user && guard++ < 300) {
    cpuPick(currentTeam());
    SN.pick++;
  }
  renderDraft();
  maybeCpu();
}

// ---------- season: 29-day round-robin ----------
function makeSchedule() {
  const idx = SN.teams.map((_, i) => i);
  const arr = [...idx];
  const rounds = [];
  for (let r = 0; r < 29; r++) {
    const pairs = [];
    for (let i = 0; i < 15; i++) pairs.push([arr[i], arr[29 - i]]);
    rounds.push(pairs);
    arr.splice(1, 0, arr.pop());
  }
  return rounds;
}
function finishDraft() {
  SN.sched = makeSchedule();
  SN.ri = 0;
  SN.st = {};
  SN.teams.forEach((_, i) => (SN.st[i] = { w: 0, l: 0, pf: 0, pa: 0 }));
  SN.done = new Set();
  SN.dlog = [];
  SN.phase = "season";
  SN.fin = null;
  renderSeason();
  snShow("snSeason");
}
function teamStr(t) {
  const s5 = SLOTS.map((s) => t.roster[s]).filter(Boolean);
  const b5 = BENCH.map((k) => t.roster[k]).filter(Boolean);
  if (!s5.length) return 70;
  const o5 = s5.reduce((a, p) => a + p.ovr, 0) / s5.length;
  const p5 = s5.reduce((a, p) => a + p.pts, 0) / s5.length;
  const ob = b5.length ? b5.reduce((a, p) => a + p.ovr, 0) / b5.length : 70;
  return o5 + p5 * 0.12 + (ob - 72) * 0.15;
}
function simQuick(a, b) {
  const d = teamStr(a) - teamStr(b);
  let sa = Math.round(104 + d * 1.5 + gauss() * 4);
  let sb = Math.round(104 - d * 1.5 + gauss() * 4);
  sa = Math.max(sa, 85); sb = Math.max(sb, 85);
  if (sa === sb) sa += 2;
  return [sa, sb];
}
function recordGame(ai, bi, sa, sb, watched) {
  const A = SN.teams[ai], B = SN.teams[bi];
  if (sa > sb) { SN.st[ai].w++; SN.st[bi].l++; }
  else { SN.st[bi].w++; SN.st[ai].l++; }
  SN.st[ai].pf += sa; SN.st[ai].pa += sb;
  SN.st[bi].pf += sb; SN.st[bi].pa += sa;
  SN.dlog.push(`${A.abbr} ${sa} — ${sb} ${B.abbr}${watched ? " (watched)" : ""}`);
}
function gameLine(t) {
  const s = SLOTS.map((s) => ({ ...t.roster[s], slot: s }));
  const b = BENCH.map((k) => ({ ...t.roster[k], slot: t.roster[k].elig[0] }));
  return { abbr: t.abbr, players: [...s, ...b] };
}
function sortedStandings() {
  return SN.teams.map((_, i) => i).sort((x, y) => {
    const a = SN.st[x], b = SN.st[y];
    if (b.w !== a.w) return b.w - a.w;
    return (b.pf - b.pa) - (a.pf - a.pa);
  });
}
function userIdx() {
  return SN.teams.findIndex((t) => t.user);
}
function userPairing() {
  if (SN.phase !== "season") return null;
  const round = SN.sched[SN.ri];
  const me = userIdx();
  for (let i = 0; i < round.length; i++) {
    if (SN.done.has(i)) continue;
    const [a, b] = round[i];
    if (a === me || b === me) return { i, a, b };
  }
  return null;
}
function advanceDay() {
  if (SN.phase !== "season") return;
  const round = SN.sched[SN.ri];
  for (let i = 0; i < round.length; i++) {
    if (SN.done.has(i)) continue;
    const [a, b] = round[i];
    const [sa, sb] = simQuick(SN.teams[a], SN.teams[b]);
    recordGame(a, b, sa, sb, false);
    // Phase 9: score-only record (quick sims produce no box scores — never invented).
    try {
      Hist.recordGame(Hist.buildQuickGame({
        gameId: Hist.seasonGameId(SN.runId, SN.ri + 1, i),
        mode: "SEASON", runId: SN.runId,
        teams: { a: SN.teams[a].abbr, b: SN.teams[b].abbr },
        userAbbr: myTeam().abbr, day: SN.ri + 1,
      }, sa, sb));
    } catch (err) { console.warn("[history] quick record failed", err); }
    SN.done.add(i);
  }
  SN.ri++;
  SN.done = new Set();
  if (SN.ri >= 29) startFinals();
  else renderSeason();
}
function simToEnd() {
  if (SN.phase !== "season") return;
  let guard = 0;
  while (SN.phase === "season" && guard++ < 40) advanceDay();
  renderSeason();
}
function startFinals() {
  const [a, b] = sortedStandings().slice(0, 2);
  SN.phase = "finals";
  SN.fin = { a, b, w1: 0, w2: 0, win: null };
  SN.dlog.push(`--- Championship series: ${SN.teams[a].abbr} vs ${SN.teams[b].abbr} (best-of-3) ---`);
  renderSeason();
}
function finalsGame(watched, sa, sb) {
  const f = SN.fin;
  const n = f.w1 + f.w2 + 1; // championship game number BEFORE this game
  if (!watched) {
    // Phase 9: score-only record for quick-simmed finals games.
    try {
      Hist.recordGame(Hist.buildQuickGame({
        gameId: Hist.finalsGameId(SN.runId, n),
        mode: "SEASON", runId: SN.runId,
        teams: { a: SN.teams[f.a].abbr, b: SN.teams[f.b].abbr },
        userAbbr: myTeam().abbr, finals: true, gameNum: n,
      }, sa, sb));
    } catch (err) { console.warn("[history] quick record failed", err); }
  }
  if (sa > sb) f.w1++; else f.w2++;
  const A = SN.teams[f.a], B = SN.teams[f.b];
  SN.dlog.push(`Finals G${f.w1 + f.w2}: ${A.abbr} ${sa} — ${sb} ${B.abbr}${watched ? " (watched)" : ""}`);
  if (f.w1 === 2) f.win = f.a;
  else if (f.w2 === 2) f.win = f.b;
  if (f.win != null) champion(f.win);
  else renderSeason();
}
function watchGame(ai, bi, label, isFinal) {
  const A = SN.teams[ai], B = SN.teams[bi];
  const me = myTeam();
  const colOf = (abbr) => { const p = pfaTeam(abbr); return p ? p.colors[0] : ((SDB.teams[abbr] || [])[2] || "#888"); };
  // Phase 9: deterministic gameId — the watch finish() records the engine
  // result under this id; quick paths use the same scheme, so exactly-once
  // holds no matter which presentation path completes the game.
  const hist = isFinal
    ? {
      gameId: Hist.finalsGameId(SN.runId, SN.fin.w1 + SN.fin.w2 + 1),
      mode: "SEASON", runId: SN.runId, teams: { a: A.abbr, b: B.abbr },
      userAbbr: me.abbr, watched: true, finals: true, gameNum: SN.fin.w1 + SN.fin.w2 + 1,
    }
    : {
      gameId: Hist.seasonGameId(SN.runId, SN.ri + 1, SN._watchIdx),
      mode: "SEASON", runId: SN.runId, teams: { a: A.abbr, b: B.abbr },
      userAbbr: me.abbr, watched: true, day: SN.ri + 1,
    };
  openWatchGame(gameLine(A), gameLine(B),
    {
      seriesLabel: label, backdrop: me.abbr, minutes: 12, rotate: true, floor: pickFloor(A.abbr, B.abbr),
      colorA: colOf(A.abbr), colorB: colOf(B.abbr), userAbbr: me.abbr, hist,
    },
    (res) => {
      snShow("snSeason");
      if (!res) { renderSeason(); return; } // abandoned — nothing counts
      if (isFinal) finalsGame(true, res.a, res.b);
      else {
        recordGame(ai, bi, res.a, res.b, true);
        SN.done.add(SN._watchIdx);
        renderSeason();
      }
    });
}
function watchUserGame() {
  const p = SN.phase === "finals" ? finalsUserPairing() : userPairing();
  if (!p) return;
  if (SN.phase === "finals") {
    const f = SN.fin;
    watchGame(f.a, f.b, `Championship • Game ${f.w1 + f.w2 + 1} • ${SN.teams[f.w1 > f.w2 ? f.a : f.b].abbr} leads ${Math.max(f.w1, f.w2)}–${Math.min(f.w1, f.w2)}`, true);
  } else {
    SN._watchIdx = p.i;
    watchGame(p.a, p.b, `Day ${SN.ri + 1}/29 • ${SN.teams[p.a].abbr} vs ${SN.teams[p.b].abbr}`, false);
  }
}
function finalsUserPairing() {
  if (SN.phase !== "finals" || !SN.fin || SN.fin.win != null) return null;
  const me = userIdx();
  const f = SN.fin;
  return (f.a === me || f.b === me) ? { a: f.a, b: f.b } : null;
}
function advanceFinalsGame() {
  if (SN.phase !== "finals" || !SN.fin || SN.fin.win != null) return;
  const f = SN.fin;
  const [sa, sb] = simQuick(SN.teams[f.a], SN.teams[f.b]);
  finalsGame(false, sa, sb);
}
/* ---------- Phase 10: Season Hub 2.0 (read-only presentation) ----------
   The hub reads two authoritative sources and never writes either:
     Season state (SN.st / SN.sched / SN.phase) -> record, standings, schedule.
     Phase 9 records (mode SEASON + active runId, regular games only) ->
       streak, recent games, team/league leaders, game detail.
   Leader math re-derives per-game averages from the same record rows the
   Phase 9 aggregate APIs read, filtered to regular-season (non-finals)
   games of the active run — so no finals/playoff leakage by construction,
   and values match the Phase 9 APIs on regular-only data. No qualification
   rule exists in the game, so any player with >=1 recorded box appearance
   ranks (documented in the empty-state copy). Quick-sim rows (players:{})
   contribute to W/L + recent but never to leader math. */
function hubScope() {
  return { mode: "SEASON", runId: SN.runId };
}
function hubRegGames() {
  // Regular-season games only: mode + run filtered by the API, finals
  // excluded locally (the championship series is not regular season).
  try {
    return Hist.getSeasonGames(SN.runId).filter((g) => g && !g.finals);
  } catch { return []; }
}
function hubUserGames(meAbbr) {
  return hubRegGames().filter((g) => g && (g.teams.a === meAbbr || g.teams.b === meAbbr));
}
function hubStreak(meAbbr) {
  const games = hubUserGames(meAbbr);
  if (!games.length) return null;
  const lastWon = games[games.length - 1].winner === meAbbr;
  let n = 0;
  for (let i = games.length - 1; i >= 0; i--) {
    if ((games[i].winner === meAbbr) !== lastWon) break;
    n++;
  }
  return { letter: lastWon ? "W" : "L", n };
}
function hubAggregate(rows) {
  // rows: [{line}] — same fields + safeDiv semantics as Phase 9 aggregates.
  const agg = { gp: 0 };
  for (const f of Hist.STAT_FIELDS) agg[f] = 0;
  for (const r of rows) {
    agg.gp++;
    for (const f of Hist.STAT_FIELDS) {
      const v = r && r.line ? r.line[f] : 0;
      agg[f] += (typeof v === "number" && isFinite(v) ? v : 0);
    }
  }
  const d = (a, b) => (b > 0 ? a / b : 0);
  return {
    gp: agg.gp,
    ppg: d(agg.pts, agg.gp), rpg: d(agg.oreb + agg.dreb, agg.gp),
    apg: d(agg.ast, agg.gp), spg: d(agg.stl, agg.gp),
    bpg: d(agg.blk, agg.gp), tpm: agg.gp ? agg.tpm / agg.gp : 0, tpg: agg.tpm,
  };
}
function hubTeamLeaders(meAbbr) {
  // Per-player aggregates over the user's regular-season detailed rows only.
  const byPid = new Map();
  for (const g of hubUserGames(meAbbr)) {
    for (const pid of Object.keys((g && g.players) || {})) {
      const row = g.players[pid];
      if (!row || row.team !== meAbbr) continue;
      if (!byPid.has(pid)) byPid.set(pid, { pid, name: row.name || pid, rows: [] });
      byPid.get(pid).rows.push(row);
    }
  }
  const all = [...byPid.values()].map((p) => ({ ...p, ...hubAggregate(p.rows) }));
  const top = (key) => all.filter((p) => p.gp > 0 && p[key] > 0).sort((x, y) => y[key] - x[key])[0] || null;
  return {
    pts: top("ppg"), reb: top("rpg"), ast: top("apg"),
    stl: top("spg"), blk: top("bpg"), tpm: top("tpm"),
    detailedPlayers: all.length,
  };
}
function hubLeagueLeaders(limit = 3) {
  const byPid = new Map();
  for (const g of hubRegGames()) {
    for (const pid of Object.keys((g && g.players) || {})) {
      const row = g.players[pid];
      if (!row) continue;
      if (!byPid.has(pid)) byPid.set(pid, { pid, name: row.name || pid, team: row.team, rows: [] });
      byPid.get(pid).rows.push(row);
    }
  }
  const all = [...byPid.values()].map((p) => ({ ...p, ...hubAggregate(p.rows) }));
  const top = (key) => all.filter((p) => p.gp > 0 && p[key] > 0).sort((x, y) => y[key] - x[key]).slice(0, limit)
    .map((p) => ({ ...p, value: p[key] }));
  return { ppg: top("ppg"), rpg: top("rpg"), apg: top("apg"), detailedPlayers: all.length };
}
function hubDetailedCount() {
  return hubRegGames().filter((g) => g.players && Object.keys(g.players).length > 0).length;
}
function renderHubHeader(me, order, myRank) {
  const mine = SN.st[userIdx()];
  const streak = hubStreak(me.abbr);
  $("snHeadArt").src = teamArt(me.abbr);
  $("snHeadArt").alt = teamLabel(me.abbr);
  $("snHeadArt").onerror = function () { this.onerror = null; this.src = teamArt("BRK"); };
  $("snHubTeam").textContent = teamLabel(me.abbr);
  $("snHubRecord").textContent = `${mine.w}–${mine.l}`;
  $("snHubRank").textContent = `#${myRank}/30`;
  $("snHubStreak").textContent = streak ? `${streak.letter}${streak.n}` : "—";
  const done = SN.phase === "finals" ? 29 : Math.min(SN.ri, 29);
  $("snHubDay").textContent = SN.phase === "finals" ? "Regular season complete" : `Day ${Math.min(SN.ri + 1, 29)} of 29`;
  $("snHubPhase").textContent = SN.phase === "finals"
    ? (SN.fin.win != null ? "Season complete" : "Championship series")
    : (SN.ri === 0 ? "Season begins today" : "Regular season");
  $("snHubBar").style.width = `${Math.round((done / 29) * 100)}%`;
}
function renderHubNext() {
  const mu = $("snMatchup");
  const wb = $("snWatch");
  const vs = $("snVs");
  const finals = SN.phase === "finals";
  const showVs = (aAbbr, bAbbr, kick, mid) => {
    vs.innerHTML =
      `<div class="sn-vs-team"><img loading="lazy" src="${teamArt(aAbbr)}" alt="" onerror="this.onerror=null;this.src='${teamArt("BRK")}'"><b>${esc(teamLabel(aAbbr))}</b><span>${esc(aAbbr)}</span></div>` +
      `<div class="sn-vs-mid">VS<small>${esc(kick)}</small><small>${esc(mid)}</small></div>` +
      `<div class="sn-vs-team"><img loading="lazy" src="${teamArt(bAbbr)}" alt="" onerror="this.onerror=null;this.src='${teamArt("BRK")}'"><b>${esc(teamLabel(bAbbr))}</b><span>${esc(bAbbr)}</span></div>`;
  };
  if (finals) {
    const f = SN.fin;
    if (f.win != null) {
      vs.innerHTML = "";
      mu.innerHTML = `🏆 ${esc(teamLabel(SN.teams[f.win].abbr))} win the season!`;
      wb.hidden = true;
    } else {
      showVs(SN.teams[f.a].abbr, SN.teams[f.b].abbr, "Finals", `Game ${f.w1 + f.w2 + 1} • ${f.w1}–${f.w2}`);
      mu.innerHTML = `Finals Game ${f.w1 + f.w2 + 1}: ${esc(SN.teams[f.a].abbr)} (${f.w1}) vs ${esc(SN.teams[f.b].abbr)} (${f.w2})`;
      const up = finalsUserPairing();
      wb.hidden = up == null;
      wb.textContent = "▶ Watch finals game";
    }
    $("snAdvance").textContent = "Advance finals game →";
  } else {
    const p = userPairing();
    if (p) {
      const day = SN.ri + 1;
      showVs(SN.teams[p.a].abbr, SN.teams[p.b].abbr, `Day ${day}`, "Round-robin");
      const opp = SN.teams[p.a].user ? SN.teams[p.b] : SN.teams[p.a];
      mu.innerHTML = `Day ${day} vs ${esc(teamLabel(opp.abbr))} — <span class="dim">your game first, then the rest of the league</span>`;
      wb.hidden = false;
      wb.textContent = "▶ Watch live (full 48-min game)";
    } else {
      const me = myTeam();
      vs.innerHTML =
        `<div class="sn-vs-team"><img loading="lazy" src="${teamArt(me.abbr)}" alt="" onerror="this.onerror=null;this.src='${teamArt("BRK")}'"><b>${esc(teamLabel(me.abbr))}</b><span>${esc(me.abbr)}</span></div>` +
        `<div class="sn-vs-mid">DONE<small>Day ${SN.ri + 1}</small></div>` +
        `<div class="sn-vs-team"><span class="dim">Advance to the next day.</span></div>`;
      mu.innerHTML = `Your Day ${SN.ri + 1} game is done — advance the day.`;
      wb.hidden = true;
    }
    $("snAdvance").textContent = `Advance day ${SN.ri + 1} →`;
  }
  $("snAdvance").disabled = SN.phase === "finals" ? (SN.fin.win != null) : false;
  $("snSimEnd").hidden = SN.phase !== "season";
}
function leaderRow(cat, entry, unit) {
  if (!entry) return "";
  const v = entry[unit === "PPG" ? "ppg" : unit === "RPG" ? "rpg" : unit === "APG" ? "apg" : unit === "SPG" ? "spg" : unit === "BPG" ? "bpg" : "tpm"];
  const val = unit === "3PM" ? fmt(v) : fmt(v);
  return `<div class="sn-lead-row"><span class="sn-lead-cat">${cat}</span>` +
    `<span class="sn-lead-name">${esc(entry.name || entry.pid)}</span>` +
    `<span class="sn-lead-val">${val} <small>${unit}</small></span></div>`;
}
function renderHubTeamLeaders(me) {
  const box = $("snTeamLeaders");
  const L = hubTeamLeaders(me.abbr);
  const played = hubUserGames(me.abbr).length;
  if (played === 0) {
    box.innerHTML = `<p class="sn-empty">No games played yet.<br>Leaders appear after detailed game stats are recorded.</p>`;
    return;
  }
  if (!L.detailedPlayers) {
    box.innerHTML = `<p class="sn-empty">Stats available from detailed (watched) games — none recorded yet.<br>Quick-simmed games don't produce player stats.</p>`;
    return;
  }
  const note = hubDetailedCount() < played
    ? `<p class="sn-lead-sub">Based on ${hubDetailedCount()} detailed game${hubDetailedCount() === 1 ? "" : "s"} — quick-sims don't produce player stats.</p>` : "";
  box.innerHTML = `<div class="sn-lead">` +
    leaderRow("PTS", L.pts, "PPG") + leaderRow("REB", L.reb, "RPG") + leaderRow("AST", L.ast, "APG") +
    (L.stl ? leaderRow("STL", L.stl, "SPG") : "") + (L.blk ? leaderRow("BLK", L.blk, "BPG") : "") +
    (L.tpm ? leaderRow("3PT", L.tpm, "3PM") : "") + `</div>` + note;
}
function renderHubRecent(me) {
  const box = $("snRecentList");
  const games = hubUserGames(me.abbr).slice(-5).reverse();
  if (!games.length) {
    box.innerHTML = `<p class="sn-empty">No games played yet.<br>Your results will show up here.</p>`;
    return;
  }
  box.innerHTML = "";
  for (const g of games) {
    const won = g.winner === me.abbr;
    const mine = g.teams.a === me.abbr ? g.score.a : g.score.b;
    const theirs = g.teams.a === me.abbr ? g.score.b : g.score.a;
    const opp = g.teams.a === me.abbr ? g.teams.b : g.teams.a;
    const detailed = g.players && Object.keys(g.players).length > 0;
    const b = document.createElement("button");
    b.className = "sn-recent-game";
    b.setAttribute("aria-label", `${won ? "Win" : "Loss"} ${mine} to ${theirs} versus ${opp}${detailed ? "" : ", quick sim"}. Show details.`);
    b.innerHTML = `<span class="sn-wl ${won ? "w" : "l"}">${won ? "W" : "L"}</span>` +
      `<span class="sn-recent-score">${esc(me.abbr)} ${mine} – ${theirs} ${esc(opp)}</span>` +
      `<span class="sn-recent-sub">Day ${g.day ?? "?"}${detailed ? "" : " • sim"}</span>`;
    b.addEventListener("click", () => openGameModal(g, me.abbr));
    box.appendChild(b);
  }
}
function renderHubLeague() {
  const box = $("snLeagueLeaders");
  const L = hubLeagueLeaders(3);
  if (!L.detailedPlayers) {
    const anyGames = hubRegGames().length;
    box.innerHTML = anyGames
      ? `<p class="sn-empty">No detailed stats yet — quick-simmed games don't produce player stats.<br>Watch a game to start the leaderboard.</p>`
      : `<p class="sn-empty">No games played yet.<br>League leaders appear after detailed game stats are recorded.</p>`;
    return;
  }
  const group = (title, unit, rows) =>
    `<div class="sn-ll-group"><h3>${title}</h3>` +
    rows.map((p) => `<div class="sn-lead-row"><span class="sn-lead-name">${esc(p.name || p.pid)} <span class="dim">• ${esc(p.team || "")}</span></span><span class="sn-lead-val">${fmt(unit === "3PM" ? p.tpm : p.value)} <small>${unit}</small></span></div>`).join("") +
    `</div>`;
  box.innerHTML = group("Scoring", "PPG", L.ppg) + group("Rebounding", "RPG", L.rpg) + group("Assists", "APG", L.apg) +
    `<p class="sn-lead-sub">Active season only · any player with a recorded box appearance ranks.</p>`;
}
function openGameModal(g, meAbbr) {
  const detailed = g.players && Object.keys(g.players).length > 0;
  const mine = g.teams.a === meAbbr ? g.score.a : g.score.b;
  const theirs = g.teams.a === meAbbr ? g.score.b : g.score.a;
  const opp = g.teams.a === meAbbr ? g.teams.b : g.teams.a;
  const won = g.winner === meAbbr;
  $("snGameTitle").textContent = `${won ? "W" : "L"} ${meAbbr} ${mine} – ${theirs} ${opp} · Day ${g.day ?? "?"}`;
  if (!detailed) {
    $("snGameBody").innerHTML = `<p class="sn-empty">Quick-simmed game — only the score was recorded.<br>No player details were generated.</p>`;
  } else {
    const rows = Object.values(g.players)
      .map((r) => ({ name: r.name, team: r.team, pts: (r.line && r.line.pts) || 0, reb: ((r.line && r.line.oreb) || 0) + ((r.line && r.line.dreb) || 0), ast: (r.line && r.line.ast) || 0 }))
      .sort((x, y) => y.pts - x.pts).slice(0, 5);
    const q = g.quarters ? `<p>Quarters: ${g.quarters.map((r) => `${r[0]}–${r[1]}`).join(" · ")}</p>` : "";
    const potg = g.potg ? `<p>⭐ Player of the game: ${esc(g.potg.name || g.potg.id)}${g.potg.abbr ? ` (${esc(g.potg.abbr)})` : ""}</p>` : "";
    $("snGameBody").innerHTML = q + potg +
      `<table><thead><tr><th>Player</th><th>Team</th><th>PTS</th><th>REB</th><th>AST</th></tr></thead><tbody>` +
      rows.map((r) => `<tr><td>${esc(r.name)}</td><td>${esc(r.team)}</td><td>${r.pts}</td><td>${r.reb}</td><td>${r.ast}</td></tr>`).join("") +
      `</tbody></table>`;
  }
  $("snGameModal").hidden = false;
}
function openPlayerModal(p) {
  $("snPlTitle").textContent = p.name;
  let uni = "";
  try {
    const rows = [];
    for (const g of hubUserGames(myTeam().abbr)) {
      const row = g.players && g.players[p.id];
      if (row && row.team === myTeam().abbr) rows.push(row);
    }
    if (rows.length) {
      const a = hubAggregate(rows);
      uni = `<p><b>THIS SEASON</b> · ${rows.length} game${rows.length === 1 ? "" : "s"}: ` +
        `${fmt(a.ppg)} PPG · ${fmt(a.rpg)} RPG · ${fmt(a.apg)} APG · ${fmt(a.spg)} SPG · ${fmt(a.bpg)} BPG</p>`;
    } else {
      uni = `<p class="sn-empty">No detailed THIS SEASON stats yet — quick-simmed games don't produce player stats.</p>`;
    }
  } catch { uni = ""; }
  $("snPlBody").innerHTML =
    `<p>${esc(p.tm)} ${shortY(p.season)} · ${p.ovr} OVR · ${fmt(p.pts)} career PPG</p>` + uni;
  $("snPlayerModal").hidden = false;
}
function renderSeason() {
  if (!SN) return;
  const me = myTeam();
  const order = sortedStandings();
  const myRank = order.indexOf(userIdx()) + 1;
  renderHubHeader(me, order, myRank);
  $("snRecord").textContent = `Your roster — ${teamLabel(me.abbr)}`;
  $("snMyRoster").innerHTML = [...SLOTS, ...BENCH].map((s) => {
    const p = me.roster[s];
    return `<div class="rrow-static" ${p ? `data-pid="${esc(p.id)}" role="button" tabindex="0"` : ""}><span class="slot-pos">${s}</span>` +
      `<span class="rname">${p ? esc(p.name) : "—"}</span>` +
      `<span class="rmeta">${p ? `${p.ovr} OVR • ${fmt(p.pts)} PPG` : ""}</span></div>`;
  }).join("");
  $("snMyRoster").querySelectorAll("[data-pid]").forEach((el) => {
    const open = () => {
      const p = me.roster[Object.keys(me.roster).find((s) => me.roster[s] && me.roster[s].id === el.dataset.pid)];
      if (p) openPlayerModal(p);
    };
    el.addEventListener("click", open);
    el.addEventListener("keydown", (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); open(); } });
  });
  // standings (authoritative Season state — rank/GB math unchanged)
  const lead = SN.st[order[0]];
  const tb = $("snTable");
  tb.innerHTML = "";
  const frag = document.createDocumentFragment();
  order.forEach((ti, r) => {
    const t = SN.teams[ti], s = SN.st[ti];
    const gb = r === 0 ? "—" : (((lead.w - s.w) + (s.l - lead.l)) / 2).toFixed(1);
    const tr = document.createElement("tr");
    if (t.user) tr.className = "sel";
    tr.innerHTML = `<td>${r + 1}</td><td>${t.user ? "⭐ " : ""}${esc(t.abbr)}</td>` +
      `<td>${s.w}</td><td>${s.l}</td><td>${gb}</td><td>${s.pf - s.pa > 0 ? "+" : ""}${s.pf - s.pa}</td>`;
    tr.addEventListener("click", () => openModal(ti));
    frag.appendChild(tr);
  });
  tb.appendChild(frag);
  renderHubNext();
  renderHubTeamLeaders(me);
  renderHubRecent(me);
  renderHubLeague();
  $("snDayLog").innerHTML = SN.dlog.length
    ? SN.dlog.slice(-30).map((l) => `<div>${esc(l)}</div>`).join("")
    : `<span class="dim">No games yet — press Advance day.</span>`;
}
function openModal(ti) {
  const t = SN.teams[ti];
  const s = SN.st[ti];
  $("snTmTitle").textContent = `${t.user ? "⭐ " : ""}${teamLabel(t.abbr)} (${s.w}–${s.l})`;
  $("snTmBody").innerHTML = `<img class="po-modal-art" src="${teamArt(t.abbr)}" alt="">` +
    [...SLOTS, ...BENCH].map((k) => {
      const p = t.roster[k];
      return `<div class="rrow-static"><span class="slot-pos">${k}</span>` +
        `<span class="rname">${p ? esc(p.name) : "—"}</span>` +
        `<span class="rmeta">${p ? `${p.ovr} OVR • ${p.tm} ${shortY(p.season)} • ${fmt(p.pts)} PPG` : ""}</span></div>`;
    }).join("");
  $("snTeamModal").hidden = false;
}
function champion(ti) {
  const t = SN.teams[ti];
  renderSeason(); // hub behind the modal must already read season-complete
  $("snChampArt").innerHTML = `<img src="${teamArt(t.abbr)}" alt="">`;
  $("snChampTitle").textContent = t.user
    ? `🏆 ${teamLabel(t.abbr)} — YOU ARE SEASON CHAMPIONS!`
    : `🏆 ${teamLabel(t.abbr)} win the season!`;
  $("snChamp").hidden = false;
}

// ---------- wiring ----------
window.addEventListener("s5tm:season", async () => {
  snShow("snSetup");
  $("snTeamGrid").innerHTML = `<span class="dim">Loading players…</span>`;
  try {
    await ensureData();
  } catch {
    $("snTeamGrid").innerHTML = `<span class="dim">Couldn't load data — back to menu and retry.</span>`;
    return;
  }
  if (!SN) SN = {};
  renderSetup();
});
document.querySelectorAll("[data-snquit]").forEach((b) => b.addEventListener("click", quitToMenu));
$("snConfirm").addEventListener("click", () => { if (SN && SN.sel) startDraft(); });
$("snSkip").addEventListener("click", skipToUser);
$("snAdvance").addEventListener("click", () => {
  if (!SN) return;
  if (SN.phase === "finals") advanceFinalsGame();
  else advanceDay();
});
$("snSimEnd").addEventListener("click", simToEnd);
$("snWatch").addEventListener("click", watchUserGame);
$("snGameClose").addEventListener("click", () => ($("snGameModal").hidden = true));
$("snGameModal").addEventListener("click", (e) => { if (e.target === $("snGameModal")) $("snGameModal").hidden = true; });
$("snPlClose").addEventListener("click", () => ($("snPlayerModal").hidden = true));
$("snPlayerModal").addEventListener("click", (e) => { if (e.target === $("snPlayerModal")) $("snPlayerModal").hidden = true; });
$("snTmClose").addEventListener("click", () => ($("snTeamModal").hidden = true));
$("snTeamModal").addEventListener("click", (e) => { if (e.target === $("snTeamModal")) $("snTeamModal").hidden = true; });
$("snAgain").addEventListener("click", () => { $("snChamp").hidden = true; renderSetup(); snShow("snSetup"); });
$("snChampQuit").addEventListener("click", () => { $("snChamp").hidden = true; quitToMenu(); });
$("snPosF").addEventListener("change", (e) => { SN.fPos = e.target.value; renderDraft(); });
$("snTeamF").addEventListener("change", (e) => { SN.fTeam = e.target.value; renderDraft(); });
$("snSort").addEventListener("change", (e) => { SN.fSort = e.target.value; renderDraft(); });
$("snSearch").addEventListener("input", (e) => { SN.fQ = e.target.value.trim().toLowerCase(); renderDraft(); });
