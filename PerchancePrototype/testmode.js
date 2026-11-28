/* Test mode: pick a home team and an away team, then play a live game with
   FIXED legend rosters (franchise choice only sets floor/colors/logos).
   Home: Stockton/Kobe/Pippen/Duncan/Shaq. Away: J-Will/MJ/LeBron/Draymond/Kareem.
   No history is recorded (meta.hist omitted) — this is a lab, not a universe. */
import { openWatchGame } from "./watch.js";
import { pfaTeam, franchiseCodes, pfaLogo, pfaBackdrop, pickFloor } from "./pfa/league.js";

const $ = (id) => document.getElementById(id);
const HOME_IDS = ["stockjo01", "bryanko01", "pippesc01", "duncati01", "onealsh01"]; // PG SG SF PF C
const AWAY_IDS = ["willija02", "jordami01", "jamesle01", "greendr01", "abdulka01"]; // PG SG SF PF C
const SLOTS5 = ["PG", "SG", "SF", "PF", "C"];
let DB = null, OVR = {}, ATTR = {};
let T = null;

function esc(s) {
  return String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
}
async function ensureData() {
  if (DB) return;
  const [d, o, at] = await Promise.all([
    fetch("src/nba-data.json").then((r) => { if (!r.ok) throw new Error("data"); return r.json(); }),
    fetch("src/overalls-2k27.json").then((r) => (r.ok ? r.json() : { overalls: {} })).catch(() => ({ overalls: {} })),
    fetch("src/attrs-2k27.json").then((r) => (r.ok ? r.json() : { attrs: {} })).catch(() => ({ attrs: {} })),
  ]);
  DB = d;
  OVR = o.overalls || {};
  ATTR = at.attrs || {};
}
function teamInfo(abbr) {
  const p = pfaTeam(abbr);
  if (p) return { city: p.city, name: p.name, color: p.colors[0] };
  const t = DB && DB.teams[abbr];
  if (t) return { city: t[0], name: t[1], color: t[2] };
  return { city: "", name: abbr, color: "#666" };
}
function teamLabel(abbr) {
  const t = teamInfo(abbr);
  return `${t.city} ${t.name}`.trim();
}
const teamArt = (abbr) => pfaLogo(abbr) || `src/teams/${abbr || "BRK"}.jpg`;
const teamBackdrop = (abbr) => pfaBackdrop(abbr) || pfaLogo(abbr) || `src/teams/${abbr || "BRK"}.jpg`;

/* Best-season entry for one player id (same shape as the season draft pool). */
function bestEntry(id) {
  let cur = null;
  const consider = (y, tm, r) => {
    const [rid, ps, g, gs, mp, pts, trb, ast, stl, blk] = r;
    if (rid !== id) return;
    const pl = DB.players[id] || [id, "?"];
    const key = `${y}:${tm}:${id}`;
    const ovr = OVR[key] ?? Math.min(80, Math.round(68 + (pts || 0) * 0.7));
    if (!cur || ovr > cur.ovr) {
      cur = {
        id, name: pl[0], ps, ovr,
        pts: pts || 0, trb: trb || 0, ast: ast || 0, stl: stl || 0, blk: blk || 0,
        mp: mp || 20, g: g || 82, tm, season: y, attr: ATTR[key] || null,
      };
    }
  };
  for (const [tm, rows] of Object.entries(DB.seasons["2026"])) for (const r of rows) consider("2026", tm, r);
  for (const [y, seasons] of Object.entries(DB.seasons)) {
    if (y === "2026") continue;
    for (const [tm, rows] of Object.entries(seasons)) for (const r of rows) consider(y, tm, r);
  }
  return cur;
}
function buildLine(ids) {
  return ids.map((id, i) => ({ ...bestEntry(id), slot: SLOTS5[i] }));
}

function tstShow(id) {
  for (const v of document.querySelectorAll(".poview")) v.hidden = true;
  const m = $("menuOverlay"), g = $("gameView"), r = $("rosterView");
  if (m) m.hidden = true;
  if (g) g.hidden = true;
  if (r) r.hidden = true;
  if (id) $(id).hidden = false;
  window.scrollTo({ top: 0 });
}
function quitToMenu() {
  T = null;
  for (const v of document.querySelectorAll(".poview")) v.hidden = true;
  $("gameView").hidden = false;
  $("menuOverlay").hidden = false;
  window.scrollTo({ top: 0 });
}
function renderSetup() {
  const codes = franchiseCodes(Object.keys(DB.seasons["2026"])).sort((a, b) => teamLabel(a).localeCompare(teamLabel(b)));
  T = { home: null, away: null };
  $("tstPlay").disabled = true;
  for (const [gridId, key] of [["tstHomeGrid", "home"], ["tstAwayGrid", "away"]]) {
    const g = $(gridId);
    g.innerHTML = "";
    for (const c of codes) {
      const b = document.createElement("button");
      b.className = "po-team";
      b.innerHTML = `<img loading="lazy" src="${teamArt(c)}" alt=""><span>${esc(teamLabel(c))}</span>`;
      b.addEventListener("click", () => {
        T[key] = c;
        g.querySelectorAll(".po-team").forEach((x) => x.classList.toggle("sel", x === b));
        $("tstPlay").disabled = !(T.home && T.away);
        $("tstPlay").textContent = (T.home && T.away)
          ? `▶ Play: ${teamLabel(T.home)} (home) vs ${teamLabel(T.away)}`
          : "Pick a home team and an away team →";
      });
      g.appendChild(b);
    }
  }
  // fixed-roster preview (names resolve from data)
  const line = (ids) => ids.map((id) => { const p = DB.players[id]; return `<li>${esc(p ? p[0] : id)}</li>`; }).join("");
  $("tstHomeRoster").innerHTML = `<b>Home</b><ol>${line(HOME_IDS)}</ol>`;
  $("tstAwayRoster").innerHTML = `<b>Away</b><ol>${line(AWAY_IDS)}</ol>`;
}
function playTestGame() {
  if (!T || !T.home || !T.away) return;
  const home = { abbr: T.home, players: buildLine(HOME_IDS) };
  const away = { abbr: T.away, players: buildLine(AWAY_IDS) };
  const colOf = (abbr) => teamInfo(abbr).color || "#888";
  openWatchGame(home, away,
    {
      seriesLabel: `🧪 Test mode — fixed legend rosters`,
      backdrop: T.home, minutes: 12, rotate: true, floor: pickFloor(T.home, T.away),
      colorA: colOf(T.home), colorB: colOf(T.away), userAbbr: T.home,
      // no hist: test games are never recorded
    },
    () => { tstShow("tstSetup"); renderSetup(); });
}

window.addEventListener("s5tm:test", async () => {
  tstShow("tstSetup");
  $("tstHomeGrid").innerHTML = `<span class="dim">Loading players…</span>`;
  $("tstAwayGrid").innerHTML = "";
  try {
    await ensureData();
  } catch {
    $("tstHomeGrid").innerHTML = `<span class="dim">Couldn't load data — back to menu and retry.</span>`;
    return;
  }
  renderSetup();
});
document.querySelectorAll("[data-tstquit]").forEach((b) => b.addEventListener("click", quitToMenu));
$("tstPlay").addEventListener("click", playTestGame);
