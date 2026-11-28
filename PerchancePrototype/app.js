import { computeBadges, TIER_NAMES } from "./badges.js";

/* Starting 5 Time Machine — sequential 1-per-team draft + roster room.
   Data: src/nba-data.json (Basketball-Reference per-game 1980-2026 + career Pos index).
   Flow: New game → one random squad is revealed → tap a player to select him,
   then tap an open position slot to draft him there (selecting never places) →
   next squad appears (always a different team) → repeat until PG/SG/SF/PF/C
   are all filled. One player per slot, one player per team, no repeats.
   Every player is shown only with the 5 positions he actually plays
   (e.g. Kobe Bryant plays PG/SG/SF — never PF or C).
*/

const SLOTS = ["PG", "SG", "SF", "PF", "C"];
const ELIG = {
  "G": ["PG", "SG"],
  "G-F": ["PG", "SG", "SF"],
  "F-G": ["SG", "SF", "PF"],
  "F": ["SF", "PF"],
  "F-C": ["SF", "PF", "C"],
  "C-F": ["PF", "C"],
  "C": ["C"],
};
const FALLBACK = { PG: ["PG"], SG: ["SG"], SF: ["SF"], PF: ["PF"], C: ["C"], F: ["SF", "PF"], G: ["PG", "SG"] };

// 2K27 attribute display order: [dataKey, label]
const ATTRS = [
  ["shot-3pt", "3PT"], ["mid-range-shot", "MID"], ["close-shot", "CLOSE"], ["free-throw", "FT"],
  ["shot-iq", "SHOT IQ"], ["offensive-consistency", "CONSIST"], ["layup", "LAYUP"],
  ["driving-dunk", "DRV DNK"], ["standing-dunk", "STD DNK"], ["post-hook", "HOOK"],
  ["post-fade", "FADE"], ["post-control", "POST CTL"], ["draw-foul", "DRAW FL"], ["hands", "HANDS"],
  ["ball-handle", "HANDLE"], ["speed-with-ball", "SPD W/BL"], ["pass-accuracy", "PASS AC"],
  ["pass-vision", "PASS VS"], ["pass-iq", "PASS IQ"], ["interior-defense", "INT DEF"],
  ["perimeter-defense", "PER DEF"], ["steal", "STL"], ["block", "BLK"],
  ["help-defense-iq", "HELP IQ"], ["pass-perception", "PASS PC"], ["defensive-consistency", "DEF CON"],
  ["offensive-rebound", "OREB"], ["defensive-rebound", "DREB"], ["speed", "SPEED"],
  ["strength", "STR"], ["agility", "AGIL"], ["vertical", "VERT"], ["hustle", "HUSTLE"],
  ["stamina", "STAM"], ["intangibles", "INTANG"], ["overall-durability", "DURAB"],
];

const $ = (id) => document.getElementById(id);
const els = {};
["statusEl", "drawBtn", "genBtn", "eraRow", "teamSel", "searchInput", "challengeCard", "teamBadge",
  "teamNameEl", "seasonEl", "rosterMetaEl", "draftEl", "slotsRow", "poolGrid", "poolCountEl",
  "poolTitleEl", "autoBtn", "clearBtn", "rosterBtn", "lockBtn", "msgEl", "revealCard", "revealBody", "streakEl",
  "roundsEl", "bestEl", "howBtn", "howModal", "howClose", "shareBtn", "againBtn",
  "menuOverlay", "playBtn", "playoffBtn", "seasonBtn", "testBtn", "menuHowBtn", "gameView", "rosterView", "rosterBackBtn",
  "rosterList", "rosterDetail", "rosterSub",
  "spotSeason", "spotName", "spotBadges", "spotStats",
  "jerseyImg", "jerseyName", "jerseyNum", "stageSub", "lineupCount"].forEach((id) => (els[id] = $(id)));

let DB = null; // {players, teams, seasons, solvable, meta}
let OVR = {}; // "seasonYear:teamCode:playerId" -> NBA 2K27 overall (2kratings.com)
let ATTR = {}; // "seasonYear:teamCode:playerId" -> {attrKey: value} full 2K27 attributes
let NUMS = {}; // "seasonYear:teamCode:playerId" -> real uniform number (Basketball-Reference)
let POOL = null; // draftable team-season keys: current NBA + classic 2K teams only
let gameActive = false;
let selectedRosterSlot = null;
let CUR = null; // {y, tm, key, roster} — current squad awaiting its 1 pick
let DRAFT = { teams: {} }; // slot -> {y, tm, key} for completed picks
let ROSTERS = {}; // slot -> roster array for completed picks
let USED = []; // team-season keys already drafted from (1 player each)
let PICK_ORDER = []; // slots in the order they were picked
let assign = {}; // slot -> playerId
let selectedId = null; // player card tapped, awaiting slot tap
let locked = false;
let optimalCache = null;

const store = {
  get(k, d) { try { const v = localStorage.getItem("s5tm_" + k); return v == null ? d : JSON.parse(v); } catch { return d; } },
  set(k, v) { try { localStorage.setItem("s5tm_" + k, JSON.stringify(v)); } catch {} },
};
let stats = Object.assign({ rounds: 0, streak: 0, bestStreak: 0, s: 0, a: 0 }, store.get("stats", {}));

function seasonLabel(y) {
  return `${y - 1}–${String(y).slice(2)}`;
}
function shortSeason(y) {
  return `’${String(y).slice(2)}`;
}
function eligFor(ps, coarse) {
  if (coarse && ELIG[coarse]) return ELIG[coarse];
  if (ps && FALLBACK[ps]) return FALLBACK[ps];
  return [...SLOTS];
}
function fmt(n, d = 1) {
  if (n == null || isNaN(n)) return "—";
  return Number(n).toFixed(d);
}
function teamInfo(tm) {
  if (DB && DB.teams[tm]) {
    const [city, name, color] = DB.teams[tm];
    return { city, name, color };
  }
  return { city: "", name: tm, color: "#666" };
}
function slotTeamTag(slot) {
  const t = DRAFT && DRAFT.teams[slot];
  if (!t) return "?";
  return `${t.tm} ${shortSeason(t.y)}`;
}

function toast(msg, kind = "") {
  els.msgEl.textContent = msg;
  els.msgEl.className = "msg show " + kind;
  clearTimeout(toast._t);
  if (msg) toast._t = setTimeout(() => { els.msgEl.className = "msg"; }, 4200);
}

function saveStats() { store.set("stats", stats); renderStats(); }
function renderStats() {
  els.roundsEl.textContent = stats.rounds;
  els.streakEl.textContent = stats.streak;
  els.bestEl.textContent = stats.bestStreak;
}

// ---------- data loading ----------
async function loadData() {
  els.statusEl.hidden = false;
  els.statusEl.textContent = "Loading 47 seasons of real NBA rosters…";
  const res = await fetch("src/nba-data.json");
  if (!res.ok) throw new Error("data fetch failed: " + res.status);
  DB = await res.json();
  try {
    const r2 = await fetch("src/overalls-2k27.json");
    if (r2.ok) OVR = ((await r2.json()).overalls) || {};
  } catch { /* overalls optional — cards just hide the number */ }
  try {
    const r3 = await fetch("src/attrs-2k27.json");
    if (r3.ok) ATTR = ((await r3.json()).attrs) || {};
  } catch { /* attributes optional — detail panel just hides the section */ }
  try {
    const r5 = await fetch("src/jersey-numbers.json");
    if (r5.ok) NUMS = ((await r5.json()).numbers) || {};
  } catch { /* numbers optional — jersey falls back to "?" */ }
  try {
    const r4 = await fetch("src/pool-2k27.json");
    if (r4.ok) POOL = ((await r4.json()).pool) || null;
  } catch { /* pool optional — falls back to every solvable squad */ }
  if (!POOL || !POOL.length) POOL = DB.solvable;
  els.statusEl.hidden = true;
  buildTeamFilter();
}

// ---------- filters ----------
function activeEra() {
  const b = els.eraRow.querySelector("button.on");
  return b ? b.dataset.era : "all";
}
function eraMatch(y, era) {
  if (era === "all") return true;
  const d = Math.floor(y / 10) * 10;
  return String(d) === era;
}
function buildTeamFilter() {
  const codes = new Set();
  for (const k of POOL) codes.add(k.split(":")[1]);
  const opts = [...codes].sort((a, b) => {
    const ia = teamInfo(a), ib = teamInfo(b);
    return (ia.city + ia.name).localeCompare(ib.city + ib.name);
  });
  for (const c of opts) {
    const o = document.createElement("option");
    const t = teamInfo(c);
    o.value = c;
    o.textContent = `${t.city} ${t.name} (${c})`;
    els.teamSel.appendChild(o);
  }
  const savedEra = store.get("era", "all"), savedTeam = store.get("team", "all");
  els.eraRow.querySelectorAll("button").forEach((b) => b.classList.toggle("on", b.dataset.era === savedEra));
  els.teamSel.value = savedTeam;
}

function shuffled(arr) {
  const a = [...arr];
  for (let i = a.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [a[i], a[j]] = [a[j], a[i]];
  }
  return a;
}

// Draw ONE team-season key: never reuses a key, and never reuses a franchise
// (unless a single-team filter forces different seasons of one franchise).
function drawOneTeam() {
  const era = activeEra(), team = els.teamSel.value;
  const eraPool = POOL.filter((k) => eraMatch(Number(k.split(":")[0]), era));
  const base = eraPool.length ? eraPool : POOL;
  const usedKeys = new Set([...USED, CUR ? CUR.key : null]);
  const usedFr = new Set(USED.map((k) => k.split(":")[1]));

  if (team !== "all") {
    const mine = base.filter((k) => k.split(":")[1] === team && !usedKeys.has(k));
    if (mine.length) return mine[Math.floor(Math.random() * mine.length)];
    if (USED.length) toast(`No more ${team} squads left in this era — drafting across teams instead.`, "warn");
  }
  const cands = base.filter((k) => !usedKeys.has(k) && !usedFr.has(k.split(":")[1]));
  const pool = cands.length ? cands : base.filter((k) => !usedKeys.has(k));
  return pool[Math.floor(Math.random() * pool.length)];
}

// ---------- game flow ----------
function rosterFromKey(key) {
  const [yStr, tm] = key.split(":");
  const rows = DB.seasons[yStr][tm]; // [id, ps, g, gs, mp, pts, trb, ast, stl, blk, age]
  return rows.map((r) => {
    const [id, ps, g, gs, mp, pts, trb, ast, stl, blk, age] = r;
    const pl = DB.players[id] || [id, "?"];
    return {
      id, name: pl[0], coarse: pl[1], ps, ovr: OVR[yStr + ":" + tm + ":" + id] ?? null,
      attr: ATTR[yStr + ":" + tm + ":" + id] ?? null,
      num: NUMS[yStr + ":" + tm + ":" + id] ?? null,
      g, gs, mp, pts, trb, ast, stl, blk, age,
      elig: eligFor(ps, pl[1]),
    };
  });
}

function newGame(autoGen) {
  gameActive = true;
  CUR = null;
  DRAFT = { teams: {} };
  ROSTERS = {};
  USED = [];
  PICK_ORDER = [];
  assign = {};
  selectedId = null;
  locked = false;
  optimalCache = null;
  els.searchInput.value = "";
  els.revealCard.hidden = true;
  hideRoster();
  if (autoGen) {
    generateNext(false);
  } else {
    renderAll();
    toast("New game — scouting your first squad…", "");
  }
  setStep(1);
}

function generateNext(quiet) {
  if (!gameActive || locked) return;
  if (CUR) { toast("Take 1 player from this squad first — then generate the next team.", "warn"); return; }
  if (slotsFilled() >= 5) return;
  const key = drawOneTeam();
  const [yStr, tm] = key.split(":");
  CUR = { y: Number(yStr), tm, key, roster: rosterFromKey(key) };
  selectedId = null;
  els.searchInput.value = "";
  renderAll();
  if (!quiet) {
    const t = teamInfo(tm);
    const n = slotsFilled() + 1;
    toast(`Team ${n} of 5: the ${seasonLabel(CUR.y)} ${t.city} ${t.name} — take exactly 1 player.`, "");
  }
}

function openSpotsFor(pid) {
  const p = (CUR.roster || []).find((x) => x.id === pid);
  if (!p) return [];
  return p.elig.filter((s) => !assign[s]);
}

function assignPick(slot, pid) {
  const p = CUR.roster.find((x) => x.id === pid);
  assign[slot] = pid;
  PICK_ORDER.push(slot);
  USED.push(CUR.key);
  DRAFT.teams[slot] = { y: CUR.y, tm: CUR.tm, key: CUR.key };
  ROSTERS[slot] = CUR.roster;
  CUR = null;
  selectedId = null;
  optimalCache = null;
  const n = slotsFilled();
  renderAll();
  if (n >= 5) {
    toast(`${p.name} → ${slot}. Draft complete — lock it in, or go to your roster room.`, "ok");
  } else {
    toast(`${p.name} → ${slot} (1 per team ✓). Scouting the next squad…`, "ok");
    setTimeout(() => {
      if (gameActive && !locked && !CUR && slotsFilled() < 5) generateNext(false);
    }, 1300);
  }
}

function undoLast() {
  if (locked || !PICK_ORDER.length) return;
  const slot = PICK_ORDER.pop();
  const key = USED.pop();
  const [yStr, tm] = key.split(":");
  CUR = { y: Number(yStr), tm, key, roster: rosterFromKey(key) };
  delete DRAFT.teams[slot];
  delete ROSTERS[slot];
  delete assign[slot];
  selectedId = null;
  optimalCache = null;
  els.revealCard.hidden = true;
  renderAll();
  setStep(1);
  toast(`Took back your ${slot} pick — same squad is back. Take 1 player from it.`, "");
}

function autoPick() {
  if (locked || !CUR) return;
  const used = assignedIds();
  const open = SLOTS.filter((s) => !assign[s]);
  const cands = CUR.roster.filter((p) => !used.has(p.id) && p.elig.some((s) => open.includes(s)));
  if (!cands.length) { toast("Nobody left in this squad fits your open spots — Undo to re-open the last squad.", "err"); return; }
  // highest PPG, placed into its most-constrained open slot (fewest alternatives)
  cands.sort((a, b) => b.pts - a.pts);
  const p = cands[0];
  const opts = p.elig.filter((s) => open.includes(s));
  opts.sort((a, b) => cands.filter((x) => x.elig.includes(a)).length - cands.filter((x) => x.elig.includes(b)).length);
  selectedId = null;
  assignPick(opts[0], p.id);
}

function playerIn(slot, pid) { return (ROSTERS[slot] || []).find((p) => p.id === pid); }
function assignedIds() { return new Set(Object.values(assign)); }
function slotsFilled() { return SLOTS.filter((s) => assign[s]).length; }

// ---------- optimal + actual starters (per-squad) ----------
function computeOptimal() {
  if (optimalCache) return optimalCache;
  // max total PTS; each slot drafts only from its own squad, no player id twice.
  const cands = SLOTS.map((s) => (ROSTERS[s] || []).filter((p) => p.elig.includes(s)).sort((a, b) => b.pts - a.pts));
  let best = null, bestScore = -1;
  const used = new Set();
  const cur = {};
  (function rec(i, score) {
    if (i === SLOTS.length) {
      if (score > bestScore) { bestScore = score; best = { ...cur }; }
      return;
    }
    for (const p of cands[i]) {
      if (used.has(p.id)) continue;
      used.add(p.id); cur[SLOTS[i]] = p.id;
      rec(i + 1, score + (p.pts || 0));
      used.delete(p.id); delete cur[SLOTS[i]];
    }
  })(0, 0);
  optimalCache = { map: best, score: bestScore };
  return optimalCache;
}
function actualStarterFor(slot) {
  const elig = (ROSTERS[slot] || []).filter((p) => p.elig.includes(slot));
  elig.sort((a, b) => (b.gs - a.gs) || (b.mp - a.mp));
  return elig[0] || null;
}
function gradeFor(ratio) {
  if (ratio >= 0.985) return ["S", "Front-office material. Practically perfect."];
  if (ratio >= 0.92) return ["A", "Elite drafting."];
  if (ratio >= 0.8) return ["B", "Playoff-caliber. A tweak away from great."];
  if (ratio >= 0.62) return ["C", "Lottery team. It fields five players, technically."];
  return ["D", "The process was not trusted."];
}

// ---------- rendering ----------
function renderAll() {
  renderStats();
  renderChallenge();
  renderDraft();
  renderSlots();
  renderPool();
  renderSpotlight();
  els.lineupCount.textContent = `${slotsFilled()}/5 positions filled`;
  updateButtons();
}

function renderChallenge() {
  if (!gameActive) {
    els.teamBadge.textContent = "???";
    els.teamBadge.style.background = "#666";
    els.teamNameEl.textContent = "Press New game to start";
    els.seasonEl.textContent = "5-team sequential draft";
    els.rosterMetaEl.textContent = "1 player per team • 5 teams • 5 positions";
    els.poolTitleEl.textContent = "No draft yet";
    return;
  }
  if (CUR) {
    const info = teamInfo(CUR.tm);
    els.teamBadge.textContent = CUR.tm;
    els.teamBadge.style.background = info.color;
    els.teamNameEl.textContent = `${info.city} ${info.name}`;
    els.seasonEl.textContent = `${seasonLabel(CUR.y)} season — take 1 player`;
    const open = SLOTS.filter((s) => !assign[s]);
    const avail = CUR.roster.filter((p) => !assignedIds().has(p.id) && p.elig.some((s) => open.includes(s))).length;
    els.rosterMetaEl.textContent = `${CUR.roster.length} players in this squad • ${avail} fit your open spots (${open.join("/")}) • pick ${slotsFilled() + 1} of 5`;
    els.poolTitleEl.textContent = `Take 1 from the ${seasonLabel(CUR.y)} ${info.city} ${info.name} — ${open.join(" / ")} open`;
  } else {
    const n = slotsFilled();
    els.teamBadge.textContent = n >= 5 ? "✓" : `${n}/5`;
    els.teamBadge.style.background = n >= 5 ? "#4caf7d" : "#666";
    if (n >= 5) {
      els.teamNameEl.textContent = "Draft complete";
      els.seasonEl.textContent = "all 5 teams drafted — 1 player each";
      els.rosterMetaEl.textContent = "Lock it in to get your grade.";
      els.poolTitleEl.textContent = "Draft complete";
    } else {
      els.teamNameEl.textContent = n === 0 ? "Warming up…" : `${n} of 5 drafted`;
      els.seasonEl.textContent = "scouting the next squad…";
      els.rosterMetaEl.textContent = "Each pick comes from a different team — 1 player each.";
      els.poolTitleEl.textContent = "Scouting next squad…";
    }
  }
}

function renderDraft() {
  els.draftEl.innerHTML = "";
  for (const s of SLOTS) {
    const d = document.createElement("span");
    const done = !!assign[s];
    d.className = "chip" + (done ? " done" : "");
    d.innerHTML = done ? `<b>${s}</b> · ${escapeHtml(slotTeamTag(s))} ✓` : `<b>${s}</b> · ?`;
    els.draftEl.appendChild(d);
  }
}

function renderSlots() {
  els.slotsRow.innerHTML = "";
  const sel = selectedId && CUR ? CUR.roster.find((p) => p.id === selectedId) : null;
  for (const s of SLOTS) {
    const pid = assign[s];
    const d = document.createElement("button");
    const canTake = !pid && sel && sel.elig.includes(s);
    d.className = "slot" + (pid ? " filled" : "") + (canTake ? " active" : "");
    d.dataset.slot = s;
    if (pid) {
      const p = playerIn(s, pid);
      d.innerHTML = `<span class="slot-pos">${s}</span>
        <span class="slot-team">${escapeHtml(slotTeamTag(s))}</span>
        <span class="slot-name">${escapeHtml(p ? p.name : "???")}</span>
        <span class="slot-sub">${p ? `${p.pts.toFixed(1)} PPG` : ""}</span>
        <span class="slot-x" aria-hidden="true">×</span>`;
    } else if (CUR) {
      d.innerHTML = `<span class="slot-pos">${s}</span>
        <span class="slot-team">${escapeHtml(CUR.tm)} ${shortSeason(CUR.y)}?</span>
        <span class="slot-empty">${canTake ? "tap to draft " + escapeHtml(sel.name) + " here" : "open"}</span>`;
    } else {
      d.innerHTML = `<span class="slot-pos">${s}</span>
        <span class="slot-team">?</span>
        <span class="slot-empty">awaiting squad</span>`;
    }
    d.addEventListener("click", () => onSlotClick(s));
    els.slotsRow.appendChild(d);
  }
}

function renderPool() {
  const q = els.searchInput.value.trim().toLowerCase();
  const used = assignedIds();
  const squad = CUR ? CUR.roster : [];
  const open = SLOTS.filter((s) => !assign[s]);
  const rows = squad
    .filter((p) => !used.has(p.id) && (!q || p.name.toLowerCase().includes(q)))
    .sort((a, b) => (b.ovr ?? -1) - (a.ovr ?? -1) || b.pts - a.pts);
  els.poolGrid.innerHTML = "";
  const avail = squad.filter((p) => !used.has(p.id)).length;
  for (const p of rows) {
    const fits = p.elig.filter((s) => open.includes(s));
    const tr = document.createElement("tr");
    if (selectedId === p.id) tr.className = "sel";
    else if (!fits.length) tr.className = "dimrow";
    if (locked) tr.classList.add("locked");
    tr.dataset.pid = p.id;
    tr.title = `${p.name} — plays ${p.elig.join(", ")}`;
    tr.innerHTML = `
      <td class="rname">${escapeHtml(p.name)}</td>
      <td class="rpos">${escapeHtml(p.elig.join("/"))}</td>
      <td class="rovr">${p.ovr ?? "—"}</td>
      <td class="rppg">${fmt(p.pts)}</td>
      <td class="rfits">${fits.length ? fits.join("·") : "—"}</td>`;
    tr.addEventListener("click", () => onCardClick(p.id));
    els.poolGrid.appendChild(tr);
  }
  els.poolCountEl.textContent = CUR
    ? (rows.length === avail ? `${rows.length} in this squad` : `${rows.length} of ${avail} shown`)
    : "";
}

// ---------- spotlight + jersey stage ----------
function spotlightPlayer() {
  if (CUR) {
    if (selectedId) {
      const p = CUR.roster.find((x) => x.id === selectedId);
      if (p) return { p, tm: CUR.tm, season: seasonLabel(CUR.y) };
    }
    if (PICK_ORDER.length) {
      const s = PICK_ORDER[PICK_ORDER.length - 1];
      return { p: playerIn(s, assign[s]), tm: DRAFT.teams[s].tm, season: seasonLabel(DRAFT.teams[s].y) };
    }
    const avail = CUR.roster.filter((p) => !assignedIds().has(p.id));
    avail.sort((a, b) => (b.ovr ?? -1) - (a.ovr ?? -1) || b.pts - a.pts);
    if (avail[0]) return { p: avail[0], tm: CUR.tm, season: seasonLabel(CUR.y) };
  } else if (PICK_ORDER.length) {
    const s = PICK_ORDER[PICK_ORDER.length - 1];
    return { p: playerIn(s, assign[s]), tm: DRAFT.teams[s].tm, season: seasonLabel(DRAFT.teams[s].y) };
  }
  return null;
}
function renderSpotlight() {
  const s = spotlightPlayer();
  if (!s || !s.p) {
    els.spotSeason.textContent = gameActive ? "No squad on the board" : "Press Play to start";
    els.spotName.textContent = "—";
    els.spotBadges.innerHTML = "";
    els.spotStats.innerHTML = "";
    setJersey(null, "DYNASTY", "?");
    els.stageSub.textContent = "select a player";
    return;
  }
  const { p } = s;
  els.spotSeason.textContent = `${s.season} season`;
  els.spotName.textContent = p.name;
  const badges = computeBadges(p).slice(0, 5);
  els.spotBadges.innerHTML = badges.length
    ? badges.map((x) => `<span class="bchip"><span class="tier t${x.tier}">${x.tier === 4 ? "✨MAGICAL" : TIER_NAMES[x.tier].toUpperCase()}</span>${x.icon} ${escapeHtml(x.name)}</span>`).join("")
    : `<span class="dim">No badges earned</span>`;
  els.spotStats.innerHTML = `
    <div><b>${p.ovr ?? "—"}</b>2K OVR</div><div><b>${fmt(p.pts)}</b>PPG</div><div><b>${fmt(p.trb)}</b>RPG</div>
    <div><b>${fmt(p.ast)}</b>APG</div><div><b>${fmt(p.stl)}</b>SPG</div><div><b>${fmt(p.blk)}</b>BPG</div>`;
  // Arena-showcase jersey art (src/teams/<FRANCHISE>.jpg, blank back view).
  // The name + real uniform number (Basketball-Reference roster tables)
  // are overlaid as HTML on the jersey.
  const last = p.name.trim().split(/\s+/).pop().toUpperCase();
  setJersey(s.tm, last, String(p.num ?? "?"));
  els.stageSub.textContent = `${p.name} • ${p.elig.join(" / ")}`;
}
// Historic pool codes (NJN, CHH, SEA…) share their current franchise's art.
const FRANCHISE_ALIAS = { NJN: "BRK", CHH: "CHA", CHO: "CHA", SEA: "OKC" };
// Overlay ink: dark lettering on the light jerseys, white everywhere else.
const JERSEY_INK = { ATL: "#1b2a5e", LAC: "#12275c", LAL: "#3f1070" };
function jerseyFor(tm) {
  const abbr = FRANCHISE_ALIAS[tm] || tm || "BRK";
  return { src: `src/teams/${abbr}.jpg`, ink: JERSEY_INK[abbr] || "#ffffff" };
}
function setJersey(tm, name, num) {
  const j = jerseyFor(tm);
  if (els.jerseyImg.getAttribute("src") !== j.src) els.jerseyImg.setAttribute("src", j.src);
  els.jerseyImg.alt = tm ? `${tm} arena jersey` : "Draft jersey";
  els.jerseyName.textContent = name;
  els.jerseyName.style.color = j.ink;
  els.jerseyName.setAttribute("fill", j.ink);
  els.jerseyNum.textContent = num;
  els.jerseyNum.style.color = j.ink;
  fitJerseyName();
  fitJerseyNum();
}
function fitJerseyName() {
  // shrink the arched nameplate to fit the jersey shoulders; measured live
  // against the on-screen arc length so any font fits — never clipped.
  const tn = els.jerseyName;
  if (!tn) return;
  tn.setAttribute("font-size", "17");
  try {
    const svg = document.getElementById("jerseyArchSvg");
    const arch = document.getElementById("jerseyArch");
    const max = arch.getTotalLength() * (svg.clientWidth / 200) * 0.94;
    const L = tn.getComputedTextLength();
    if (L > max) tn.setAttribute("font-size", (17 * max / L).toFixed(1));
  } catch {}
}
function fitJerseyNum() {
  const tn = els.jerseyNum;
  if (!tn) return;
  tn.style.fontSize = "";
  if (tn.textContent.length > 2) {
    try {
      const base = parseFloat(getComputedStyle(tn).fontSize);
      tn.style.fontSize = (base * 0.68).toFixed(1) + "px";
    } catch {}
  }
}
function setStep(n) {
  document.querySelectorAll("#stepsBar .step").forEach((el) => {
    el.classList.toggle("on", +el.dataset.step === n);
  });
}

function updateButtons() {
  const n = slotsFilled();
  els.genBtn.disabled = true;
  els.lockBtn.disabled = locked || n < 5;
  els.lockBtn.textContent = locked ? "Locked in ✓" : n < 5 ? `Lock in lineup (${n}/5)` : "Lock in lineup →";
  els.autoBtn.disabled = locked || !CUR;
  els.autoBtn.textContent = "✨ Auto-pick (this squad)";
  els.clearBtn.disabled = locked || !PICK_ORDER.length;
  els.rosterBtn.hidden = !(gameActive && n >= 5);
}

function escapeHtml(s) {
  return String(s == null ? "" : s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

// ---------- interactions ----------
function onCardClick(pid) {
  if (locked || !CUR) return;
  if (assignedIds().has(pid)) return;
  if (selectedId === pid) {
    selectedId = null; // tap again to deselect
    renderSlots(); renderPool(); renderSpotlight();
    return;
  }
  selectedId = pid;
  const spots = openSpotsFor(pid);
  const p = CUR.roster.find((x) => x.id === pid);
  // Selecting a player NEVER drafts him — the user must tap a slot to place him.
  if (!spots.length) {
    toast(`${p.name} plays ${p.elig.join("/")}, but those spots are taken. Pick someone else from this squad.`, "warn");
  } else {
    toast(`${p.name} plays ${spots.join(" / ")} — tap one of those slots to draft him.`, "");
  }
  renderSlots(); renderPool(); renderSpotlight();
}

function onSlotClick(slot) {
  if (locked || !gameActive) return;
  if (assign[slot]) {
    const last = PICK_ORDER[PICK_ORDER.length - 1];
    toast(slot === last
      ? `That ${slot} pick is final — hit Undo last pick to re-draft this squad.`
      : `Picks are final — only your last pick (${last}) can be undone.`, "warn");
    return;
  }
  if (!CUR) {
    toast(slotsFilled() >= 5 ? "Draft complete — lock it in." : "Next squad is on its way — one sec.", "");
    return;
  }
  if (!selectedId) {
    const open = SLOTS.filter((s) => !assign[s]);
    const used = assignedIds();
    const fits = CUR.roster.filter((p) => !used.has(p.id) && p.elig.includes(slot) && open.includes(slot)).length;
    toast(open.includes(slot) ? `Tap a player first — ${fits} in this squad can play ${slot}.` : `${slot} is already filled — tap an open slot (${open.join("/")}).`, "");
    const d = els.slotsRow.querySelector(`[data-slot="${slot}"]`);
    if (d) { d.classList.add("nudge"); setTimeout(() => d.classList.remove("nudge"), 500); }
    return;
  }
  const p = CUR.roster.find((x) => x.id === selectedId);
  if (!p) { selectedId = null; renderSlots(); renderPool(); renderSpotlight(); return; }
  if (!p.elig.includes(slot)) { deny(p, slot); return; }
  assignPick(slot, selectedId);
}

function deny(p, slot) {
  toast(`⛔ ${p.name} plays ${p.elig.join(", ")} — can't play ${slot}.`, "err");
  const d = els.slotsRow.querySelector(`[data-slot="${slot}"]`);
  if (d) { d.classList.add("shake"); setTimeout(() => d.classList.remove("shake"), 550); }
}

function lockIn() {
  if (locked || slotsFilled() < 5) return;
  locked = true;
  selectedId = null;
  const opt = computeOptimal();
  let score = 0;
  for (const s of SLOTS) score += (playerIn(s, assign[s]).pts || 0);
  const ratio = opt.score > 0 ? score / opt.score : 1;
  const [grade, line] = gradeFor(ratio);
  stats.rounds++;
  if (grade === "S" || grade === "A" || grade === "B") stats.streak++;
  else stats.streak = 0;
  stats.bestStreak = Math.max(stats.bestStreak, stats.streak);
  if (grade === "S") stats.s++; else if (grade === "A") stats.a++;
  saveStats();
  renderAll();
  setStep(2);
  renderReveal(score, opt, grade, line, ratio);  els.revealCard.hidden = false;
  els.revealCard.scrollIntoView({ behavior: "smooth", block: "nearest" });
}

function renderReveal(score, opt, grade, line, ratio) {
  const row = (s, pid) => {
    const p = playerIn(s, pid);
    return `<div class="rv-row"><span class="rv-pos">${s}</span><span class="rv-name">${escapeHtml(p.name)}</span><span class="rv-meta">${escapeHtml(slotTeamTag(s))} • ${escapeHtml(p.elig.join("/"))} • ${fmt(p.pts)} PPG${p.ovr ? ` • 2K ${p.ovr}` : ""}</span></div>`;
  };
  const realRow = (s) => {
    const p = actualStarterFor(s);
    if (!p) return `<div class="rv-row"><span class="rv-pos">${s}</span><span class="rv-name">—</span><span class="rv-meta">${escapeHtml(slotTeamTag(s))}</span></div>`;
    return `<div class="rv-row"><span class="rv-pos">${s}</span><span class="rv-name">${escapeHtml(p.name)}</span><span class="rv-meta">${escapeHtml(slotTeamTag(s))} • ${p.gs} GS • ${fmt(p.pts)} PPG</span></div>`;
  };
  els.revealBody.innerHTML = `
    <div class="grade-wrap"><div class="grade ${grade}">Grade: ${grade}</div>
    <div class="grade-sub">${line}<br>Your 5 score <b>${fmt(score)}</b> PPG vs best possible <b>${fmt(opt.score)}</b> (${Math.round(ratio * 100)}%).</div></div>
    <div class="rv-cols">
      <div><h3>Your draft (1 per team)</h3>${SLOTS.map((s) => row(s, assign[s])).join("")}</div>
      <div><h3>Best possible (by PPG)</h3>${SLOTS.map((s) => row(s, opt.map[s])).join("")}</div>
      <div><h3>Real starters <span class="dim">(most GS at each spot)</span></h3>
        ${SLOTS.map((s) => realRow(s)).join("")}</div>
    </div>`;
}

// ---------- roster room (badges computed on demand, only for drafted players) ----------
function showRoster() {
  if (slotsFilled() < 5) return;
  selectedRosterSlot = SLOTS.find((s) => assign[s]) || "PG";
  els.gameView.hidden = true;
  els.rosterView.hidden = false;
  window.scrollTo({ top: 0 });
  renderRoster();
  setStep(3);
}
function hideRoster() {
  if (!els.rosterView) return;
  els.rosterView.hidden = true;
  els.gameView.hidden = false;
  setStep(locked ? 2 : 1);
}
function renderRoster() {
  els.rosterSub.textContent = "1 player × 5 teams — tap a player for stats + badges";
  els.rosterList.innerHTML = "";
  for (const s of SLOTS) {
    const p = playerIn(s, assign[s]);
    const b = document.createElement("button");
    b.className = "rrow" + (selectedRosterSlot === s ? " sel" : "");
    b.innerHTML = `<span class="slot-pos">${s}</span><span class="rname">${escapeHtml(p.name)}</span><span class="rmeta">${escapeHtml(slotTeamTag(s))} • ${fmt(p.pts)} PPG</span>`;
    b.addEventListener("click", () => { selectedRosterSlot = s; renderRoster(); });
    els.rosterList.appendChild(b);
  }
  renderRosterDetail();
}
function renderRosterDetail() {
  const s = selectedRosterSlot, p = playerIn(s, assign[s]);
  const t = DRAFT.teams[s], info = teamInfo(t.tm);
  const badges = computeBadges(p); // earned from this season's stats — only now, on this screen
  els.rosterDetail.innerHTML = `
    <h2>${escapeHtml(p.name)}</h2>
    <div class="rsub">${s} • ${seasonLabel(t.y)} ${escapeHtml(info.city)} ${escapeHtml(info.name)} • ${escapeHtml(p.elig.join(" / "))}</div>
    <div class="statgrid">
      <div><b>${p.ovr ?? "—"}</b>2K OVR</div>
      <div><b>${fmt(p.pts)}</b>PTS</div><div><b>${fmt(p.trb)}</b>REB</div>
      <div><b>${fmt(p.ast)}</b>AST</div><div><b>${fmt(p.stl)}</b>STL</div>
      <div><b>${fmt(p.blk)}</b>BLK</div><div><b>${fmt(p.mp)}</b>MIN</div>
      <div><b>${p.g}</b>G</div><div><b>${p.gs}</b>GS</div>
    </div>
    ${p.attr ? `<h3 style="margin:12px 0 4px;font-size:14px;color:var(--accent2)">2K27 Attributes</h3>
    <div class="attrgrid">${ATTRS.map(([k, lab]) => `<div><b>${p.attr[k] ?? "—"}</b>${lab}</div>`).join("")}</div>` : ""}
    <h3 style="margin:12px 0 4px;font-size:14px;color:var(--accent2)">Badges (${badges.length})</h3>
    <div class="badges">${badges.length ? badges.map((x) => `
      <div class="badge-row"><span class="tier t${x.tier}">${x.tier === 4 ? "✨ MAGICAL" : TIER_NAMES[x.tier].toUpperCase()}</span>
      <span><span class="bname">${x.icon} ${escapeHtml(x.name)}</span><br><span class="bdesc">${escapeHtml(x.desc)}</span></span></div>`).join("")
      : `<div class="badge-row"><span class="bdesc">No badges yet — a quiet role player on this squad.</span></div>`}</div>`;
}

// ---------- wiring ----------
els.drawBtn.addEventListener("click", () => {
  document.querySelectorAll(".poview").forEach((v) => (v.hidden = true));
  store.set("era", activeEra());
  store.set("team", els.teamSel.value);
  newGame(true);
});
els.genBtn.addEventListener("click", () => generateNext(false));
els.eraRow.addEventListener("click", (e) => {
  const b = e.target.closest("button");
  if (!b) return;
  els.eraRow.querySelectorAll("button").forEach((x) => x.classList.toggle("on", x === b));
  store.set("era", b.dataset.era);
});
els.teamSel.addEventListener("change", () => store.set("team", els.teamSel.value));
els.searchInput.addEventListener("input", renderPool);
els.autoBtn.addEventListener("click", autoPick);
els.clearBtn.addEventListener("click", undoLast);
els.lockBtn.addEventListener("click", lockIn);
els.againBtn.addEventListener("click", () => {
  hideRoster();
  newGame(true);
  window.scrollTo({ top: 0, behavior: "smooth" });
});
els.playBtn.addEventListener("click", () => {
  document.querySelectorAll(".poview").forEach((v) => (v.hidden = true));
  els.menuOverlay.hidden = true;
  store.set("era", activeEra());
  store.set("team", els.teamSel.value);
  newGame(true);
});
els.playoffBtn.addEventListener("click", () => {
  window.dispatchEvent(new Event("s5tm:playoff"));
});
els.seasonBtn.addEventListener("click", () => {
  window.dispatchEvent(new Event("s5tm:season"));
});
els.testBtn.addEventListener("click", () => {
  window.dispatchEvent(new Event("s5tm:test"));
});
els.menuHowBtn.addEventListener("click", () => (els.howModal.hidden = false));
els.rosterBtn.addEventListener("click", showRoster);
els.rosterBackBtn.addEventListener("click", hideRoster);
els.shareBtn.addEventListener("click", async () => {
  const txt = `Starting 5 Time Machine (5-team draft) — my lineup: ` +
    SLOTS.map((s) => {
      const t = DRAFT.teams[s];
      return `${s} (${t.tm} ${shortSeason(t.y)}): ${playerIn(s, assign[s]).name}`;
    }).join(", ");
  try {
    await navigator.clipboard.writeText(txt);
    toast("Lineup copied — paste it anywhere to brag.", "ok");
  } catch { toast(txt, ""); }
});
els.howBtn.addEventListener("click", () => (els.howModal.hidden = false));
els.howClose.addEventListener("click", () => (els.howModal.hidden = true));
els.howModal.addEventListener("click", (e) => { if (e.target === els.howModal) els.howModal.hidden = true; });

if (document.fonts && document.fonts.ready) document.fonts.ready.then(() => { try { fitJerseyName(); } catch {} });
(async function boot() {
  renderStats();
  try {
    await loadData();
    els.drawBtn.disabled = false;
    renderAll(); // idle: press New game to start
  } catch (e) {
    console.error(e);
    els.statusEl.hidden = false;
    els.statusEl.textContent = "Couldn't load roster data. Check your connection and reload.";
  }
})();
