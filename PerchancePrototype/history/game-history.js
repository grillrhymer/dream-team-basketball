/* Phase 9 — Persistent game records + universe statistics.
   Golden rule: the simulation is authoritative. This module stores and
   aggregates results the sim already produced. It never recalculates
   outcomes, never simulates games, never touches attributes or history.

   Pipeline: SIM -> FINAL RESULT -> GAME RECORD -> UNIVERSE AGGREGATES.

   Two statistical identities stay separate:
     HISTORICAL profile (pool player: id, tm/season stint, ovr, hist PPG...)
       lives on the roster/player objects, owned by app/playoff/season.
     UNIVERSE record (what that player did in THIS run/mode) lives here,
       derived only from completed-game records.

   Identities:
     - Player human identity = pool `id` (Basketball-Reference id, stable).
     - Historical version identity = (id, tm, season) — the source stint
       (e.g. 2000-01 LAL Kobe vs 2005-06 LAL Kobe are separate versions of
       one human; playoff/season pools keep best-OVR stint per id).
       Records store the stint alongside each box line for display; all
       aggregation keys on the stable `id`.
     - Universe identity = runId, minted fresh at every startDraft
       ("PO-<base36time>-<rand>" / "SN-..."). One active run per mode;
       new runs never merge into old ones (queries filter by runId).

   Persistence: localStorage "s5tm_history_v1" (same mechanism as the
   existing s5tm_ store in app.js), with in-memory fallback if storage is
   unavailable. Aggregates are ALWAYS derived from records on demand, so a
   record can never double-count and totals can always be rebuilt. */

const HIST_KEY = "s5tm_history_v1";
const SCHEMA_V = 1;
const MAX_GAMES = 2000; // archive cap; oldest pruned first (documented)

export const STAT_FIELDS = ["pts", "oreb", "dreb", "ast", "stl", "blk", "tov", "pf",
  "fgm", "fga", "tpm", "tpa", "ftm", "fta"];

const emptyStore = () => ({ v: SCHEMA_V, activeRuns: {}, games: {}, order: [] });

let C = null; // parsed store cache
let memOnly = false;

function readStorage() {
  try {
    const raw = localStorage.getItem(HIST_KEY);
    if (raw == null) return { store: emptyStore(), migrated: true };
    const s = JSON.parse(raw);
    if (!s || typeof s !== "object" || !s.games || typeof s.games !== "object" ||
        !Array.isArray(s.order)) {
      return { store: emptyStore(), migrated: true }; // legacy/corrupt: start clean
    }
    s.v = SCHEMA_V;
    if (!s.activeRuns || typeof s.activeRuns !== "object") s.activeRuns = {};
    return { store: s, migrated: false };
  } catch {
    return { store: emptyStore(), migrated: true };
  }
}

function load() {
  if (C) return C;
  try {
    const { store, migrated } = readStorage();
    C = store;
    if (migrated) persist();
    return C;
  } catch {
    memOnly = true;
    C = emptyStore();
    return C;
  }
}

function persist() {
  if (memOnly) return;
  try {
    localStorage.setItem(HIST_KEY, JSON.stringify(C));
  } catch {
    memOnly = true; // storage full/blocked: keep serving from memory
  }
}

const num = (v) => (typeof v === "number" && isFinite(v) ? v : 0);
const safeDiv = (a, b) => (b > 0 ? a / b : 0);

/* ---------- universe identity ---------- */
export function newRunId(mode) {
  const tag = mode === "PLAYOFF" ? "PO" : mode === "SEASON" ? "SN" : "XR";
  const rand = Math.floor(Math.random() * 1296).toString(36).padStart(2, "0") +
    Math.floor(Math.random() * 1296).toString(36).padStart(2, "0");
  return `${tag}-${Date.now().toString(36)}-${rand}`.toUpperCase();
}
export function setActiveRun(mode, runId) {
  const s = load();
  s.activeRuns[mode] = runId;
  persist();
}
export function getActiveRun(mode) {
  return load().activeRuns[mode] || null;
}

/* ---------- deterministic game ids (from authoritative context only) ---------- */
export const seasonGameId = (runId, day, pairIdx) => `${runId}::D${day}::G${pairIdx}`;
export const finalsGameId = (runId, n) => `${runId}::F::G${n}`;
export const playoffGameId = (runId, round, matchup, n) => `${runId}::R${round}::M${matchup}::G${n}`;

/* ---------- record builders ---------- */
// ctx: {gameId, mode:"SEASON"|"PLAYOFF", runId, teams:{a,b}, userAbbr?, watched,
//       day?, finals?, round?, roundName?, matchup?, gameNum?,
//       seriesBefore?, seriesAfter?}
// S: drained live sim (S.done, S.result, S.box, S.qscore, S.score).
// rosters: {abbr: [poolPlayer...]} for stint lookup (tm/season/slot).
export function buildEngineGame(ctx, S, rosters) {
  const box = (S && S.box) || {};
  const q = (S && S.qscore) || null;
  const res = (S && S.result) || {};
  const score = S && S.score ? { a: num(S.score[ctx.teams.a]), b: num(S.score[ctx.teams.b]) } : { a: 0, b: 0 };
  const stintOf = (abbr, pid) => {
    const r = (rosters && rosters[abbr]) || [];
    const p = r.find((x) => x && x.id === pid);
    return { tm: (p && p.tm) || "?", season: (p && p.season) || "?", slot: (p && p.slot) || null };
  };
  const players = {};
  for (const abbr of [ctx.teams.a, ctx.teams.b]) {
    const tb = box[abbr] || {};
    for (const pid of Object.keys(tb)) {
      const bx = tb[pid] || {};
      const line = {};
      for (const f of STAT_FIELDS) line[f] = num(bx[f]);
      const st = stintOf(abbr, pid);
      players[pid] = {
        name: (bx.name != null ? String(bx.name) : null) ||
          (((rosters || {})[abbr] || []).find((x) => x && x.id === pid) || {}).name || pid,
        team: abbr, stint: { tm: st.tm, season: st.season }, slot: st.slot, line,
      };
    }
  }
  const teamTotals = {};
  if (res.totals) {
    for (const abbr of [ctx.teams.a, ctx.teams.b]) {
      const t = res.totals[abbr] || {};
      const row = {};
      for (const f of STAT_FIELDS) row[f] = num(t[f]);
      teamTotals[abbr] = row;
    }
  }
  const potg = res.potg && res.potg.id ? { id: res.potg.id, name: res.potg.name || null, abbr: res.potg.abbr || null } : null;
  return freezeRecord({
    gameId: ctx.gameId, mode: ctx.mode, runId: ctx.runId,
    teams: { a: ctx.teams.a, b: ctx.teams.b },
    score, winner: res.winner || (score.a > score.b ? ctx.teams.a : score.b > score.a ? ctx.teams.b : null),
    quarters: q ? q.map((r) => [num(r[0]), num(r[1])]) : null,
    day: ctx.day ?? null, finals: !!ctx.finals,
    round: ctx.round ?? null, roundName: ctx.roundName || null,
    matchup: ctx.matchup ?? null, gameNum: ctx.gameNum ?? null,
    seriesBefore: ctx.seriesBefore ? { ...ctx.seriesBefore } : null,
    seriesAfter: ctx.seriesAfter ? { ...ctx.seriesAfter } : null,
    players, teamTotals: Object.keys(teamTotals).length ? teamTotals : null,
    potg, userAbbr: ctx.userAbbr || null, watched: !!ctx.watched,
  });
}

// Score-only record for quick-simmed games (no box exists — never invented).
export function buildQuickGame(ctx, a, b) {
  return freezeRecord({
    gameId: ctx.gameId, mode: ctx.mode, runId: ctx.runId,
    teams: { a: ctx.teams.a, b: ctx.teams.b },
    score: { a: num(a), b: num(b) },
    winner: a > b ? ctx.teams.a : b > a ? ctx.teams.b : null,
    quarters: null,
    day: ctx.day ?? null, finals: !!ctx.finals,
    round: ctx.round ?? null, roundName: ctx.roundName || null,
    matchup: ctx.matchup ?? null, gameNum: ctx.gameNum ?? null,
    seriesBefore: ctx.seriesBefore ? { ...ctx.seriesBefore } : null,
    seriesAfter: ctx.seriesAfter ? { ...ctx.seriesAfter } : null,
    players: {}, teamTotals: null, potg: null,
    userAbbr: ctx.userAbbr || null, watched: false,
  });
}

function freezeRecord(rec) {
  rec.v = SCHEMA_V;
  rec.createdAt = Date.now();
  return JSON.parse(JSON.stringify(rec)); // detach from live sim refs
}

/* ---------- write path: exactly-once by gameId ---------- */
function validRecord(rec) {
  return rec && typeof rec.gameId === "string" && rec.gameId.length > 0 &&
    (rec.mode === "SEASON" || rec.mode === "PLAYOFF") &&
    typeof rec.runId === "string" && rec.teams && rec.teams.a && rec.teams.b &&
    rec.score && isFinite(num(rec.score.a)) && isFinite(num(rec.score.b));
}

// One completed game -> one record. Replays of the same gameId are ignored.
export function recordGame(rec) {
  if (!validRecord(rec)) return { inserted: false, reason: "invalid" };
  const s = load();
  if (s.games[rec.gameId]) return { inserted: false, reason: "duplicate", game: s.games[rec.gameId] };
  s.games[rec.gameId] = rec;
  s.order.push(rec.gameId);
  while (s.order.length > MAX_GAMES) {
    const drop = s.order.shift();
    if (drop !== rec.gameId) delete s.games[drop];
  }
  persist();
  return { inserted: true, game: rec };
}

// Merge a small whitelist of context fields (e.g. seriesAfter once the
// series update lands). Never touches score/box/potg.
const PATCHABLE = ["seriesAfter", "seriesBefore", "roundName", "gameNum", "userAbbr"];
export function updateGame(gameId, patch) {
  const s = load();
  const g = s.games[gameId];
  if (!g || !patch || typeof patch !== "object") return false;
  let changed = false;
  for (const k of PATCHABLE) {
    if (patch[k] !== undefined) { g[k] = patch[k]; changed = true; }
  }
  if (changed) persist();
  return changed;
}

/* ---------- read API (UI must use these, not raw store) ---------- */
export function getGame(gameId) {
  return load().games[gameId] || null;
}
export function countGames() {
  return load().order.length;
}
function inScope(g, f) {
  f = f || {};
  if (f.mode && g.mode !== f.mode) return false;
  if (f.runId && g.runId !== f.runId) return false;
  return true;
}
export function getSeasonGames(runId) {
  const s = load();
  return s.order.map((id) => s.games[id]).filter((g) => g && g.mode === "SEASON" && (!runId || g.runId === runId));
}
export function getPlayoffGames(runId) {
  const s = load();
  return s.order.map((id) => s.games[id]).filter((g) => g && g.mode === "PLAYOFF" && (!runId || g.runId === runId));
}
export function getGamesForTeam(abbr, f) {
  const s = load();
  return s.order.map((id) => s.games[id])
    .filter((g) => g && inScope(g, f) && (g.teams.a === abbr || g.teams.b === abbr));
}
export function getGamesForPlayer(pid, f) {
  const s = load();
  return s.order.map((id) => s.games[id])
    .filter((g) => g && inScope(g, f) && g.players && g.players[pid]);
}
export function getRecentGames(n, f) {
  const s = load();
  const out = [];
  for (let i = s.order.length - 1; i >= 0 && out.length < n; i--) {
    const g = s.games[s.order[i]];
    if (g && inScope(g, f)) out.push(g);
  }
  return out;
}
export function listRuns(mode) {
  const seen = new Set();
  const s = load();
  for (const id of s.order) {
    const g = s.games[id];
    if (g && (!mode || g.mode === mode)) seen.add(g.runId);
  }
  return [...seen];
}

/* ---------- universe aggregates (always derived from records) ---------- */
export function emptyAggregate() {
  const a = { gp: 0 };
  for (const f of STAT_FIELDS) a[f] = 0;
  return a;
}

// Cumulative raw totals for one player across matching games + safe derived.
export function getPlayerUniverseStats(pid, f) {
  const agg = emptyAggregate();
  let name = null, team = null, stint = null;
  for (const g of getGamesForPlayer(pid, f)) {
    const row = g.players[pid];
    if (!row) continue;
    agg.gp++;
    for (const k of STAT_FIELDS) agg[k] += num(row.line[k]);
    if (name == null && row.name) name = row.name;
    team = row.team || team; // most recent team last wins below; keep first-seen stint
    if (stint == null && row.stint) stint = { ...row.stint };
  }
  const d = {
    ppg: safeDiv(agg.pts, agg.gp),
    rpg: safeDiv(agg.oreb + agg.dreb, agg.gp),
    apg: safeDiv(agg.ast, agg.gp),
    spg: safeDiv(agg.stl, agg.gp),
    bpg: safeDiv(agg.blk, agg.gp),
    fgp: safeDiv(agg.fgm, agg.fga),
    tp3p: safeDiv(agg.tpm, agg.tpa),
    ftp: safeDiv(agg.ftm, agg.fta),
    tpg: safeDiv(agg.tov, agg.gp),
  };
  return { pid, name, team, stint, ...agg, derived: d };
}

export function getPlayersOfTeam(teamAbbr, f) {
  const ids = new Set();
  for (const g of getGamesForTeam(teamAbbr, f)) {
    for (const pid of Object.keys(g.players || {})) {
      if (g.players[pid].team === teamAbbr) ids.add(pid);
    }
  }
  return [...ids].map((pid) => getPlayerUniverseStats(pid, f));
}

// League-leader readiness: single-stat ranking over universe aggregates.
const LEADER_STATS = {
  pts: (a) => safeDiv(a.pts, a.gp), reb: (a) => safeDiv(a.oreb + a.dreb, a.gp),
  ast: (a) => safeDiv(a.ast, a.gp), stl: (a) => safeDiv(a.stl, a.gp),
  blk: (a) => safeDiv(a.blk, a.gp), tpm: (a) => a.tpm,
  ppg: (a) => safeDiv(a.pts, a.gp), rpg: (a) => safeDiv(a.oreb + a.dreb, a.gp),
  apg: (a) => safeDiv(a.ast, a.gp), spg: (a) => safeDiv(a.stl, a.gp),
  bpg: (a) => safeDiv(a.blk, a.gp), fgp: (a) => safeDiv(a.fgm, a.fga),
};
export function getTeamLeaders(teamAbbr, stat, f, limit = 5, minGP = 1) {
  const fn = LEADER_STATS[stat];
  if (!fn) return [];
  return getPlayersOfTeam(teamAbbr, f)
    .filter((a) => a.gp >= minGP)
    .map((a) => ({ ...a, value: fn(a) }))
    .sort((x, y) => y.value - x.value)
    .slice(0, limit);
}
export function getLeagueLeaders(stat, f, limit = 10, minGP = 1) {
  const fn = LEADER_STATS[stat];
  if (!fn) return [];
  const s = load();
  const ids = new Set();
  for (const id of s.order) {
    const g = s.games[id];
    if (!g || !inScope(g, f) || !g.players) continue;
    for (const pid of Object.keys(g.players)) ids.add(pid);
  }
  return [...ids].map((pid) => ({ ...getPlayerUniverseStats(pid, f), value: 0 }))
    .filter((a) => a.gp >= minGP)
    .map((a) => ({ ...a, value: fn(a) }))
    .sort((x, y) => y.value - x.value)
    .slice(0, limit);
}

/* ---------- dev/test hooks (not wired into UI) ---------- */
export function __reload() { C = null; return load(); } // simulate app reload
export function __removeGames(ids) {
  const s = load();
  let n = 0;
  for (const id of ids || []) {
    if (s.games[id]) { delete s.games[id]; n++; }
  }
  s.order = s.order.filter((id) => s.games[id]);
  if (n) persist();
  return n;
}
export function __inspectStore() { return load(); }
