/* Playoff Mode — 16-team fantasy draft + best-of-3 bracket.
   Self-contained: loads its own data, renders its own views. Normal mode untouched.
   Flow: pick your franchise → snake draft vs 15 CPU teams (full 2025-26 player pool)
   → bracket → Advance day / Watch live → champion. */
import { openWatchGame } from "./watch.js";
/* Phase 9: persistent game records. Watched games record via watch finish()
   (meta.hist ctx); quick-simmed games record score-only rows here. Sim code
   untouched — only results already produced are stored. */
import * as Hist from "./history/game-history.js";
import { pfaTeam, franchiseCodes, pfaLogo, pfaBackdrop, pickFloor } from "./pfa/league.js";
/* Historic pool codes (NJN, CHH, CHO, SEA…) share their current franchise's art. */
const FRANCHISE_ALIAS = { NJN: "BRK", CHH: "CHA", CHO: "CHA", SEA: "OKC" };
const teamArt = (abbr) => pfaLogo(abbr) || `src/teams/${FRANCHISE_ALIAS[abbr] || abbr || "BRK"}.jpg`;
/* PFA pilot: arena backdrop art for original franchises, legacy jersey panels otherwise. */
const teamBackdrop = (abbr) => pfaBackdrop(abbr) || pfaLogo(abbr) || `src/teams/${FRANCHISE_ALIAS[abbr] || abbr || "BRK"}.jpg`;

const $ = (id) => document.getElementById(id);
const SLOTS = ["PG", "SG", "SF", "PF", "C"];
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

let PDB = null, POVR = {}, PPOOL = [], PATTR = {};
let PO = null;
let cpuTimer = null;

async function ensureData() {
  if (PDB) return;
  const [d, o, pq, at] = await Promise.all([
    fetch("src/nba-data.json").then((r) => { if (!r.ok) throw new Error("data"); return r.json(); }),
    fetch("src/overalls-2k27.json").then((r) => (r.ok ? r.json() : { overalls: {} })).catch(() => ({ overalls: {} })),
    fetch("src/pool-2k27.json").then((r) => (r.ok ? r.json() : { pool: [] })).catch(() => ({ pool: [] })),
    fetch("src/attrs-2k27.json").then((r) => (r.ok ? r.json() : { attrs: {} })).catch(() => ({ attrs: {} })),
  ]);
  PDB = d;
  POVR = o.overalls || {};
  PPOOL = pq.pool || [];
  PATTR = at.attrs || {};
}
function teamInfo(abbr) {
  const p = pfaTeam(abbr);
  if (p) return { city: p.city, name: p.name, color: p.colors[0] };
  const t = PDB.teams[abbr];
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
  // One entry per player: his best-overall stint across the full 2025-26 season
  // plus every classic 2K squad. Ties keep whoever was seen first.
  const best = new Map();
  const consider = (y, tm, r) => {
    const [id, ps, g, gs, mp, pts, trb, ast, stl, blk] = r;
    const pl = PDB.players[id] || [id, "?"];
    const key = `${y}:${tm}:${id}`;
    const ovr = POVR[key] ?? estOvr(pts);
    const cur = best.get(id);
    if (!cur || ovr > cur.ovr) {
      best.set(id, {
        id, name: pl[0], ps, elig: eligFor(ps, pl[1]), ovr,
        pts: pts || 0, trb: trb || 0, ast: ast || 0, stl: stl || 0, blk: blk || 0,
        mp: mp || 20, g: g || 82, tm, season: y, attr: PATTR[key] || null,
      });
    }
  };
  for (const [tm, rows] of Object.entries(PDB.seasons["2026"])) {
    for (const r of rows) consider("2026", tm, r);
  }
  for (const key of PPOOL) {
    const [y, tm] = key.split(":");
    if (y === "2026") continue; // already covered above
    const rows = (PDB.seasons[y] || {})[tm] || [];
    for (const r of rows) consider(y, tm, r);
  }
  const out = [...best.values()];
  out.sort((a, b) => b.ovr - a.ovr || b.pts - a.pts);
  return out;
}

// ---------- views ----------
function poShow(id) {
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
  PO = null;
  endTut(false);
  for (const v of document.querySelectorAll(".poview")) v.hidden = true;
  $("gameView").hidden = false;
  $("menuOverlay").hidden = false;
  window.scrollTo({ top: 0 });
}
function poMsg(t) {
  const m = $("poDraftMsg");
  m.textContent = t;
  m.className = "msg show " + (t ? "warn" : "");
  clearTimeout(poMsg._t);
  if (t) poMsg._t = setTimeout(() => { m.className = "msg"; }, 3500);
}

// ---------- setup: pick your franchise ----------
function renderSetup() {
  const codes = franchiseCodes(Object.keys(PDB.seasons["2026"])).sort((a, b) => teamLabel(a).localeCompare(teamLabel(b)));
  const g = $("poTeamGrid");
  g.innerHTML = "";
  PO.sel = null;
  $("poConfirm").disabled = true;
  for (const c of codes) {
    const b = document.createElement("button");
    b.className = "po-team";
    b.innerHTML = `<img loading="lazy" src="${teamArt(c)}" alt=""><span>${esc(teamLabel(c))}</span>`;
    b.addEventListener("click", () => {
      PO.sel = c;
      g.querySelectorAll(".po-team").forEach((x) => x.classList.toggle("sel", x === b));
      $("poConfirm").disabled = false;
      if (TUT && TUT.step === "choose") showStep("start");
    });
    g.appendChild(b);
  }
}

// ---------- fantasy draft ----------
function startDraft() {
  PO.runId = Hist.newRunId("PLAYOFF"); // Phase 9: fresh universe per run
  Hist.setActiveRun("PLAYOFF", PO.runId);
  const others = shuffle(franchiseCodes(Object.keys(PDB.seasons["2026"])).filter((c) => c !== PO.sel));
  const teams = shuffle([
    { abbr: PO.sel, user: true },
    ...others.slice(0, 15).map((abbr) => ({ abbr, user: false })),
  ]).map((t) => ({ ...t, roster: {} }));
  PO.teams = teams;
  PO.order = teams.map((_, i) => i);
  PO.pick = 0;
  PO.drafted = new Set();
  PO.pool = buildPool();
  PO.selPid = null;
  PO.log = [];
  PO.fPos = "ALL"; PO.fTeam = "ALL"; PO.fSort = "ovr"; PO.fQ = "";
  $("poPosF").value = "ALL"; $("poSort").value = "ovr"; $("poSearch").value = "";
  const tf = $("poTeamF");
  tf.innerHTML = `<option value="ALL">All teams</option>`;
  for (const c of Object.keys(PDB.seasons["2026"]).sort((a, b) => teamLabel(a).localeCompare(teamLabel(b)))) {
    const o = document.createElement("option");
    o.value = c;
    o.textContent = teamLabel(c);
    tf.appendChild(o);
  }
  poShow("povDraft");
  renderDraft();
  maybeCpu();
  if (TUT) { const t0 = currentTeam(); showStep(t0 && t0.user ? "user" : "board"); }
}
function draftRound() {
  return Math.floor(PO.pick / 16);
}
function currentTeam() {
  if (PO.pick >= 80) return null;
  const o = PO.pick % 16;
  return PO.teams[PO.order[draftRound() % 2 === 0 ? o : 15 - o]];
}
function myTeam() {
  return PO.teams.find((t) => t.user);
}
function renderDraft() {
  const t = currentTeam();
  const r = draftRound();
  $("poClock").textContent = PO.pick >= 80 ? "Draft complete" :
    `Round ${r + 1}/5 • Pick ${PO.pick + 1}/80 — ${t.user ? "⭐ YOUR PICK" : "on the clock: " + teamLabel(t.abbr)}`;
  // my slots
  const me = myTeam();
  const filled = SLOTS.filter((s) => me.roster[s]).length;
  $("poMyCount").textContent = `${filled}/5`;
  const sel = PO.selPid ? PO.pool.find((p) => p.id === PO.selPid) : null;
  const box = $("poMySlots");
  box.innerHTML = "";
  for (const s of SLOTS) {
    const p = me.roster[s];
    const d = document.createElement("div");
    const canTake = !p && sel && sel.elig.includes(s) && t && t.user;
    d.className = "slot" + (p ? " filled" : "") + (canTake ? " active" : "");
    d.innerHTML = p
      ? `<span class="slot-pos">${s}</span><span class="slot-name">${esc(p.name)}</span><span class="slot-sub">${p.ovr} OVR</span>`
      : `<span class="slot-pos">${s}</span><span class="slot-empty">${canTake ? "tap to draft" : "open"}</span>`;
    d.addEventListener("click", () => draftIntoSlot(s));
    box.appendChild(d);
  }
  // table
  const rows = filteredPool();
  const tb = $("poDraftBody");
  tb.innerHTML = "";
  const frag = document.createDocumentFragment();
  for (const p of rows) {
    const tr = document.createElement("tr");
    if (p.id === PO.selPid) tr.className = "sel";
    tr.innerHTML = `<td>${esc(p.name)}</td><td class="rpos">${p.elig.join("/")}</td>` +
      `<td class="rpos">${p.tm} ${shortY(p.season)}</td><td class="rovr">${p.ovr}</td><td class="rppg">${fmt(p.pts)}</td>`;
    tr.addEventListener("click", () => selectPlayer(p.id));
    frag.appendChild(tr);
  }
  tb.appendChild(frag);
  $("poAvail").textContent = `${rows.length} available`;
  $("poLog").innerHTML = PO.log.slice(0, 6).map((l) => `<div>${esc(l)}</div>`).join("") || `<span class="dim">No picks yet.</span>`;
  $("poSkip").hidden = !(t && !t.user);
  if (TUT && TUT.step === "board" && PO.pick < 80) { const tu = currentTeam(); if (tu && tu.user) showStep("user"); }
}
function filteredPool() {
  let rows = PO.pool.filter((p) => !PO.drafted.has(p.id));
  if (PO.fPos !== "ALL") rows = rows.filter((p) => p.elig.includes(PO.fPos));
  if (PO.fTeam !== "ALL") rows = rows.filter((p) => p.tm === PO.fTeam);
  if (PO.fQ) rows = rows.filter((p) => p.name.toLowerCase().includes(PO.fQ));
  if (PO.fSort === "pts") rows = [...rows].sort((a, b) => b.pts - a.pts || b.ovr - a.ovr);
  else if (PO.fSort === "name") rows = [...rows].sort((a, b) => a.name.localeCompare(b.name));
  return rows; // default already OVR-sorted
}
function selectPlayer(pid) {
  const t = currentTeam();
  if (!t || !t.user) { poMsg("Wait for your turn — CPU is picking."); return; }
  PO.selPid = PO.selPid === pid ? null : pid;
  const p = PO.pool.find((x) => x.id === pid);
  if (PO.selPid && p) poMsg(`${p.name} — tap an open ${p.elig.join("/")} slot.`);
  else poMsg("");
  renderDraft();
}
function draftIntoSlot(s) {
  const t = currentTeam();
  if (!t || !t.user) return;
  const me = myTeam();
  if (me.roster[s]) return;
  if (!PO.selPid) { poMsg("Tap a player first, then tap a slot."); return; }
  const p = PO.pool.find((x) => x.id === PO.selPid);
  if (!p || PO.drafted.has(p.id)) { PO.selPid = null; renderDraft(); return; }
  if (!p.elig.includes(s)) { poMsg(`⛔ ${p.name} can't play ${s} — plays ${p.elig.join(" / ")}.`, ); return; }
  me.roster[s] = p;
  PO.drafted.add(p.id);
  PO.log.unshift(`YOU → ${p.name} (${s})`);
  PO.selPid = null;
  poMsg("");
  PO.pick++;
  if (TUT && TUT.step === "user") showStep("auto");
  renderDraft();
  maybeCpu();
}
function maybeCpu() {
  if (cpuTimer) { clearTimeout(cpuTimer); cpuTimer = null; }
  if (PO.pick >= 80) { finishDraft(); return; }
  const t = currentTeam();
  if (t && !t.user) {
    cpuTimer = setTimeout(() => {
      cpuPick(t);
      PO.pick++;
      renderDraft();
      maybeCpu();
    }, 450);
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
  if (!open.length) return;
  let best = null;
  for (const p of PO.pool) {
    if (PO.drafted.has(p.id)) continue;
    if (!p.elig.some((e) => open.includes(e))) continue; // fills no empty position — skip
    if (!best || p.ovr > best.ovr || (p.ovr === best.ovr && p.pts > best.pts)) best = p;
  }
  if (!best) return;
  const s = best.elig.find((e) => open.includes(e)); // primary open position first
  t.roster[s] = best;
  PO.drafted.add(best.id);
  PO.log.unshift(`${t.abbr} → ${best.name} (${s})`);
}
function skipToUser() {
  if (cpuTimer) { clearTimeout(cpuTimer); cpuTimer = null; }
  let guard = 0;
  while (PO.pick < 80 && !currentTeam().user && guard++ < 80) {
    cpuPick(currentTeam());
    PO.pick++;
  }
  renderDraft();
  maybeCpu();
}

// ---------- bracket ----------
const ROUND_NAMES = ["Round of 16", "Quarterfinals", "Semifinals", "Final"];
function finishDraft() {
  const idx = PO.teams.map((_, i) => i);
  const m0 = [];
  for (let i = 0; i < 16; i += 2) m0.push({ a: idx[i], b: idx[i + 1], w1: 0, w2: 0, win: null });
  PO.rounds = [m0];
  PO.ri = 0;
  PO.dlog = [];
  renderBracket();
  poShow("povBracket");
  if (TUT) showStep("bracket");
}
function strength(ti) {
  const ps = SLOTS.map((s) => PO.teams[ti].roster[s]).filter(Boolean);
  if (!ps.length) return 70;
  const ovr = ps.reduce((a, p) => a + p.ovr, 0) / ps.length;
  const pts = ps.reduce((a, p) => a + p.pts, 0) / ps.length;
  return ovr + pts * 0.12;
}
function simGame(m) {
  const sA = strength(m.a), sB = strength(m.b);
  const a = Math.max(82, Math.round(106 + (sA - sB) * 1.6 + gauss()));
  const b = Math.max(82, Math.round(106 + (sB - sA) * 1.6 + gauss()));
  if (a === b) return a >= 100 ? [a + 2, b] : [a, b + 2];
  return [a, b];
}
function advanceDay() {
  const R = PO.rounds[PO.ri];
  if (R.every((m) => m.win != null)) return;
  PO.dlog = [];
  for (let mi = 0; mi < R.length; mi++) {
    const m = R[mi];
    if (m.win != null) continue;
    if (m.playedToday) { m.playedToday = false; continue; } // already played (watched) today
    const n = m.w1 + m.w2 + 1; // game number in series BEFORE this game
    const before = { w1: m.w1, w2: m.w2 };
    const [a, b] = simGame(m);
    if (a > b) m.w1++; else m.w2++;
    if (m.w1 === 2) m.win = m.a;
    else if (m.w2 === 2) m.win = m.b;
    const A = PO.teams[m.a], B = PO.teams[m.b];
    // Phase 9: score-only record (quick sims produce no box scores — never invented).
    try {
      Hist.recordGame(Hist.buildQuickGame({
        gameId: Hist.playoffGameId(PO.runId, PO.ri, mi, n),
        mode: "PLAYOFF", runId: PO.runId, teams: { a: A.abbr, b: B.abbr },
        userAbbr: myTeam().abbr, round: PO.ri, roundName: ROUND_NAMES[PO.ri],
        matchup: mi, gameNum: n, seriesBefore: before, seriesAfter: { w1: m.w1, w2: m.w2 },
      }, a, b));
    } catch (err) { console.warn("[history] quick record failed", err); }
    PO.dlog.push(`${A.abbr} ${a} — ${b} ${B.abbr}${m.win != null ? ` → ${PO.teams[m.win].abbr} wins series` : ""}`);
  }
  if (checkRoundComplete()) return;
  renderBracket();
}
// shared round-completion: advance to next round or crown the champion.
// returns true if it handled the ending (caller should stop there).
function checkRoundComplete() {
  const R = PO.rounds[PO.ri];
  if (!R.every((m) => m.win != null)) return false;
  if (PO.ri === 3) {
    renderBracket();
    champion(R[0].win);
    return true;
  }
  const w = R.map((m) => m.win);
  const nx = [];
  for (let i = 0; i < w.length; i += 2) nx.push({ a: w[i], b: w[i + 1], w1: 0, w2: 0, win: null });
  PO.rounds.push(nx);
  PO.ri++;
  PO.dlog.push(`--- ${ROUND_NAMES[PO.ri]} is set ---`);
  return false;
}
function teamWL(ti) {
  let w = 0, l = 0;
  for (const R of PO.rounds) {
    for (const m of R) {
      if (m.a !== ti && m.b !== ti) continue;
      if (m.a === ti) { w += m.w1; l += m.w2; }
      else { w += m.w2; l += m.w1; }
    }
  }
  return [w, l];
}
function renderBracket() {
  $("poRoundTitle").textContent = `🏆 Playoffs — ${ROUND_NAMES[PO.ri]}`;
  const me = myTeam();
  $("poMyTitle").textContent = `Your team — ${teamLabel(me.abbr)}`;
  $("poMyRoster").innerHTML = SLOTS.map((s) => {
    const p = me.roster[s];
    return `<div class="rrow-static"><span class="slot-pos">${s}</span>` +
      `<span class="rname">${p ? esc(p.name) : "—"}</span>` +
      `<span class="rmeta">${p ? `${p.ovr} OVR • ${fmt(p.pts)} PPG` : ""}</span></div>`;
  }).join("");
  const el = $("poBracketEl");
  el.innerHTML = "";
  const sizes = [8, 4, 2, 1];
  for (let r = 0; r < 4; r++) {
    const col = document.createElement("div");
    col.className = "po-round";
    col.innerHTML = `<h3>${ROUND_NAMES[r]}</h3>`;
    const R = PO.rounds[r];
    for (let i = 0; i < sizes[r]; i++) {
      const m = R && R[i];
      const card = document.createElement("div");
      card.className = "po-match";
      if (!m) {
        card.innerHTML = `<div class="po-tbd">TBD</div>`;
      } else {
        card.innerHTML = [0, 1].map((k) => {
          const ti = k === 0 ? m.a : m.b;
          const t = PO.teams[ti];
          const w = k === 0 ? m.w1 : m.w2;
          const won = m.win === ti;
          return `<button class="po-side${t.user ? " me" : ""}${won ? " won" : ""}" data-ti="${ti}">` +
            `<span class="po-tname">${t.user ? "⭐ " : ""}${esc(t.abbr)}</span>` +
            `<span class="po-score">${w}</span></button>`;
        }).join("");
        card.querySelectorAll(".po-side").forEach((b) => b.addEventListener("click", () => openModal(+b.dataset.ti)));
        if (r === PO.ri && m.win == null && (PO.teams[m.a].user || PO.teams[m.b].user)) {
          const wb = document.createElement("button");
          wb.className = "po-watch";
          wb.textContent = "▶ Watch live";
          wb.addEventListener("click", () => watchGame(r, i));
          card.appendChild(wb);
        }
      }
      col.appendChild(card);
    }
    el.appendChild(col);
  }
  const cur = PO.rounds[PO.ri];
  const done = cur.every((m) => m.win != null);
  $("poAdvance").disabled = done;
  $("poAdvance").textContent = done ? "Round complete ✓" : `Advance day — ${ROUND_NAMES[PO.ri]} →`;
  $("poRoundSub").textContent = `${PO.teams.length} teams • best-of-3 every round • tap a team to see its roster`;
  $("poDayLog").innerHTML = PO.dlog.length
    ? PO.dlog.map((l) => `<div>${esc(l)}</div>`).join("")
    : `<span class="dim">No games yet — press Advance day.</span>`;
}
function watchGame(r, i) {
  const m = PO.rounds[r][i];
  if (!m || m.win != null) return;
  const A = PO.teams[m.a], B = PO.teams[m.b];
  const line = (t) => ({ abbr: t.abbr, players: SLOTS.map((s) => ({ ...t.roster[s], slot: s })) });
  const lead = m.w1 === m.w2 ? `Game ${m.w1 + m.w2 + 1} • series tied` :
    `${PO.teams[m.w1 > m.w2 ? m.a : m.b].abbr} leads ${Math.max(m.w1, m.w2)}–${Math.min(m.w1, m.w2)}`;
  // Phase 9: deterministic gameId so the watch record is exactly-once even if
  // completion callbacks ever re-fire; seriesAfter patched in once known.
  const gid = Hist.playoffGameId(PO.runId, r, i, m.w1 + m.w2 + 1);
  const hist = {
    gameId: gid, mode: "PLAYOFF", runId: PO.runId,
    teams: { a: A.abbr, b: B.abbr }, userAbbr: myTeam().abbr, watched: true,
    round: r, roundName: ROUND_NAMES[r], matchup: i, gameNum: m.w1 + m.w2 + 1,
    seriesBefore: { w1: m.w1, w2: m.w2 },
  };
  openWatchGame(line(A), line(B),
    { seriesLabel: `${ROUND_NAMES[r]} • ${lead}`, backdrop: myTeam().abbr, colorA: teamInfo(A.abbr).color, colorB: teamInfo(B.abbr).color, floor: pickFloor(A.abbr, B.abbr), userAbbr: myTeam().abbr, hist },
    (res) => {
      if (!res) { poShow("povBracket"); return; } // abandoned — nothing counts
      if (res.a > res.b) m.w1++; else m.w2++;
      if (m.w1 === 2) m.win = m.a;
      else if (m.w2 === 2) m.win = m.b;
      try { Hist.updateGame(gid, { seriesAfter: { w1: m.w1, w2: m.w2 } }); } catch {}
      m.playedToday = true; // this matchup already played its game today
      PO.dlog.push(`${A.abbr} ${res.a} — ${res.b} ${B.abbr} (watched)${m.win != null ? ` → ${PO.teams[m.win].abbr} wins series` : ""}`);
      if (!checkRoundComplete()) renderBracket();
      poShow("povBracket");
    });
}
function openModal(ti) {
  const t = PO.teams[ti];
  const [w, l] = teamWL(ti);
  $("poTmTitle").textContent = `${t.user ? "⭐ " : ""}${teamLabel(t.abbr)} (${w}–${l})`;
  $("poTmBody").innerHTML = `<img class="po-modal-art" src="${teamArt(t.abbr)}" alt="">` +
    SLOTS.map((s) => {
      const p = t.roster[s];
      return `<div class="rrow-static"><span class="slot-pos">${s}</span>` +
        `<span class="rname">${p ? esc(p.name) : "—"}</span>` +
        `<span class="rmeta">${p ? `${p.ovr} OVR • ${p.tm} ${shortY(p.season)} • ${fmt(p.pts)} PPG` : ""}</span></div>`;
    }).join("");
  $("poTeamModal").hidden = false;
}
function champion(ti) {
  const t = PO.teams[ti];
  $("poChampArt").innerHTML = `<img src="${teamArt(t.abbr)}" alt="">`;
  $("poChampTitle").textContent = t.user
    ? `🏆 ${teamLabel(t.abbr)} — YOU ARE CHAMPIONS!`
    : `🏆 ${teamLabel(t.abbr)} win it all!`;
  $("poChamp").hidden = false;
}

// ---------- wiring ----------
window.addEventListener("s5tm:playoff", async () => {
  poShow("povSetup");
  $("poTeamGrid").innerHTML = `<span class="dim">Loading players…</span>`;
  try {
    await ensureData();
  } catch {
    $("poTeamGrid").innerHTML = `<span class="dim">Couldn't load data — back to menu and retry.</span>`;
    return;
  }
  if (!PO) PO = {};
  renderSetup();
});
document.querySelectorAll("[data-poquit]").forEach((b) => b.addEventListener("click", quitToMenu));
$("poConfirm").addEventListener("click", () => { if (PO && PO.sel) startDraft(); });
$("poSkip").addEventListener("click", skipToUser);
$("poAdvance").addEventListener("click", advanceDay);
$("poTmClose").addEventListener("click", () => ($("poTeamModal").hidden = true));
$("poTeamModal").addEventListener("click", (e) => { if (e.target === $("poTeamModal")) $("poTeamModal").hidden = true; });
$("poAgain").addEventListener("click", () => { $("poChamp").hidden = true; renderSetup(); poShow("povSetup"); });
$("poChampQuit").addEventListener("click", () => { $("poChamp").hidden = true; quitToMenu(); });
$("poPosF").addEventListener("change", (e) => { PO.fPos = e.target.value; renderDraft(); });
$("poTeamF").addEventListener("change", (e) => { PO.fTeam = e.target.value; renderDraft(); });
$("poSort").addEventListener("change", (e) => { PO.fSort = e.target.value; renderDraft(); });
$("poSearch").addEventListener("input", (e) => { PO.fQ = e.target.value.trim().toLowerCase(); renderDraft(); });

// ---------- playoff tutorial: first-run guided tour ----------
const TUT_KEY = "[SECURITY_DATA]";
let TUT = null; // {step}
const tutDone = () => { try { return localStorage.getItem(TUT_KEY) === "1"; } catch { return false; } };
const tutMarkDone = () => { try { localStorage.setItem(TUT_KEY, "1"); } catch {} };
const TUT_TEXT = {
  choose: "① Choose your franchise — tap any team logo. This tour walks you through your first playoff run.",
  start: "② Team locked in! Now hit Start fantasy draft to begin.",
  board: "CPU is choosing now — it fills its empty positions (best fit first, never just the top of the board). You'll get the word when it's your turn.",
  user: "Your turn! Tap a player row, then tap one of your open slots to draft them.",
  auto: "Nice pick! For this first run we'll sim to your next pick automatically.",
  bracket: "Draft complete — here's your bracket. Best-of-3 every round, 4 rounds to the title. Tap any team to peek at its roster.",
  live: "Tap Advance day to sim results, or hit Watch live on your matchup to play the full game yourself. Good luck! 🏆",
};
const TUT_ANCHOR = { choose: "#poTeamGrid", start: "#poConfirm", board: "#poLog", user: "#poMySlots", auto: "#poSkip", bracket: "#poBracketEl", live: "#poAdvance" };
function tutGlow(sel) {
  document.querySelectorAll(".tut-glow").forEach((el) => el.classList.remove("tut-glow"));
  const el = document.querySelector(sel);
  if (el) el.classList.add("tut-glow");
}
function tutPlace(sel) {
  const card = $("tutCard"), el = document.querySelector(sel);
  card.hidden = false;
  if (!el) { card.style.left = "8px"; card.style.top = "8px"; return; }
  try { el.scrollIntoView({ block: "nearest" }); } catch {}
  const r = el.getBoundingClientRect();
  const cw = Math.min(330, window.innerWidth * 0.88), ch = card.offsetHeight || 150;
  const left = Math.max(8, Math.min(r.left, window.innerWidth - cw - 8));
  let top = r.bottom + 10;
  if (top + ch > window.innerHeight - 8) top = Math.max(8, r.top - ch - 10);
  card.style.left = `${left}px`;
  card.style.top = `${top}px`;
}
function showStep(s) {
  TUT = { step: s };
  $("tutText").textContent = TUT_TEXT[s];
  tutGlow(TUT_ANCHOR[s]);
  requestAnimationFrame(() => { if (TUT && TUT.step === s) tutPlace(TUT_ANCHOR[s]); });
}
function endTut(done) {
  TUT = null;
  document.querySelectorAll(".tut-glow").forEach((el) => el.classList.remove("tut-glow"));
  const c = $("tutCard");
  if (c) c.hidden = true;
  if (done) tutMarkDone();
  syncMenuBubble();
}
function startTut() {
  $("tutMenuBubble").hidden = true;
  TUT = { step: "wait" };
  window.dispatchEvent(new Event("s5tm:playoff"));
  let guard = 0;
  const iv = setInterval(() => {
    if (!TUT || TUT.step !== "wait") { clearInterval(iv); return; }
    if (document.querySelector("#poTeamGrid .po-team")) { clearInterval(iv); showStep("choose"); }
    else if (guard++ > 60) { clearInterval(iv); TUT = null; }
  }, 250);
}
function syncMenuBubble() {
  const b = $("tutMenuBubble");
  if (!b) return;
  const menu = $("menuOverlay"), pb = $("playoffBtn");
  const show = menu && pb && !menu.hidden && !tutDone() && !TUT;
  b.hidden = !show;
  if (show) {
    const r = pb.getBoundingClientRect();
    b.style.left = `${Math.max(8, Math.min(r.left + r.width / 2 - 90, window.innerWidth - 190))}px`;
    b.style.top = `${Math.max(8, r.top - 48)}px`;
  }
}
setInterval(syncMenuBubble, 600);
$("tutMenuBubble").addEventListener("click", startTut);
$("tutNo").addEventListener("click", () => endTut(false));
$("tutOk").addEventListener("click", () => {
  if (!TUT) return;
  const s = TUT.step;
  if (s === "start") {
    $("tutCard").hidden = true;
    if (!$("poConfirm").disabled) $("poConfirm").click();
  } else if (s === "auto") {
    $("tutCard").hidden = true;
    document.querySelectorAll(".tut-glow").forEach((el) => el.classList.remove("tut-glow"));
    skipToUser();
    if (TUT && TUT.step === "auto") TUT.step = "quiet";
  } else if (s === "bracket") showStep("live");
  else if (s === "live") endTut(true);
  else if (s === "choose" || s === "board" || s === "user") $("tutCard").hidden = true; // wait for the game event
});
