/* Phase 9 dev test (NOT wired into shipped UI).
   Run from the page console / page_eval:
     await (await import("./src/history/test-phase9.js")).runPhase9Test();
   Uses real deterministic sim output (seeded Math.random, real createLive +
   liveNext drain through the production buildEngineGame/recordGame path).
   Cleans up its test games afterwards, restores Math.random, and leaves no
   UI behind. Also exports printUniverse(runId) — the Phase 9 dev inspector. */

import * as H from "./game-history.js";

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let __savedRandom = null;
function setSeed(s) {
  if (__savedRandom == null) __savedRandom = Math.random;
  let x = s >>> 0;
  Math.random = () => ((x = (x * 1664525 + 1013904223) >>> 0), x / 4294967296);
}
function restoreRandom() {
  if (__savedRandom != null) { Math.random = __savedRandom; __savedRandom = null; }
}

function makeFive(tag, stint) {
  const slots = ["PG", "SG", "SF", "PF", "C"];
  return slots.map((s, i) => ({
    id: `p9-${tag}-${s}`, name: `P9 ${tag} ${s}`, slot: s,
    ovr: 80 + i, pts: 10 + i, ast: 2 + (i % 3), mp: 30, g: 82,
    tm: (stint && stint.tm) || "LAL", season: (stint && stint.season) || "2026",
    attr: null,
  }));
}

// Drain a full deterministic game, return the frozen S.
function playGame(seed, fiveA, fiveB, minutes = 1) {
  setSeed(seed);
  const S = window.POEngine.createLive(
    { abbr: "ATL", players: fiveA },
    { abbr: "BOS", players: fiveB },
    { minutes }
  );
  let guard = 0;
  while (window.POEngine.liveNext(S) !== null && guard++ < 5000) {}
  return S;
}

// Drain while folding e.d deltas into a watch-style mirror box (what the
// live-watch UI accumulates in W.rbox), then compare against S.box.
function playGameMirrored(seed, fiveA, fiveB, minutes = 1) {
  setSeed(seed);
  const S = window.POEngine.createLive(
    { abbr: "ATL", players: fiveA },
    { abbr: "BOS", players: fiveB },
    { minutes }
  );
  const mirror = { ATL: {}, BOS: {} };
  for (const p of fiveA) mirror.ATL[p.id] = { name: p.name, pts: 0, oreb: 0, dreb: 0, ast: 0, stl: 0, blk: 0, tov: 0, pf: 0, fgm: 0, fga: 0, tpm: 0, tpa: 0, ftm: 0, fta: 0 };
  for (const p of fiveB) mirror.BOS[p.id] = { name: p.name, pts: 0, oreb: 0, dreb: 0, ast: 0, stl: 0, blk: 0, tov: 0, pf: 0, fgm: 0, fga: 0, tpm: 0, tpa: 0, ftm: 0, fta: 0 };
  let guard = 0, chunk;
  while ((chunk = window.POEngine.liveNext(S)) !== null && guard++ < 5000) {
    for (const e of chunk) {
      if (e.d) for (const [tabbr, pid, delta] of e.d) {
        const bx = mirror[tabbr] && mirror[tabbr][pid];
        if (bx) for (const k of Object.keys(delta)) bx[k] = (bx[k] || 0) + delta[k];
      }
    }
  }
  return { S, mirror };
}

const TEST_RUN = "TEST-P9";
const madeIds = [];
const track = (id) => { madeIds.push(id); return id; };

export function printUniverse(runId, mode) {
  const games = (mode === "PLAYOFF" ? H.getPlayoffGames(runId) : H.getSeasonGames(runId));
  console.log(`UNIVERSE ${runId}${mode ? " " + mode : ""}`);
  console.log(`GAMES: ${games.length}`);
  for (const g of games) {
    console.log(`GAME ${g.teams.a} ${g.score.a} - ${g.teams.b} ${g.score.b}` +
      (g.potg ? `  POTG:${g.potg.name}` : "") +
      (g.roundName ? `  [${g.roundName} G${g.gameNum}]` : g.day ? `  [Day ${g.day}]` : ""));
  }
  const seen = new Set();
  for (const g of games) for (const pid of Object.keys(g.players || {})) seen.add(pid);
  for (const pid of [...seen].slice(0, 12)) {
    const a = H.getPlayerUniverseStats(pid, { runId, mode });
    console.log(`PLAYER ${a.name} GP:${a.gp} PTS:${a.pts} REB:${a.oreb + a.dreb} AST:${a.ast} ` +
      `PPG:${a.derived.ppg.toFixed(1)} FG%:${(a.derived.fgp * 100).toFixed(1)}`);
  }
  return { games: games.length, players: seen.size };
}

export async function runPhase9Test() {
  const checks = [];
  const check = (name, ok, detail = "") => {
    checks.push({ name, ok: !!ok });
    console.log(`[phase9] ${ok ? "PASS" : "FAIL"} — ${name}${detail ? " (" + detail + ")" : ""}`);
    if (!ok) throw new Error(`check failed: ${name}${detail ? " — " + detail : ""}`);
  };
  const fiveA = makeFive("A", { tm: "LAL", season: "2026" });
  const fiveB = makeFive("B", { tm: "BOS", season: "2026" });
  const rosters = { ATL: fiveA, BOS: fiveB };
  const histBefore = JSON.stringify(fiveA[0]);
  try {
    // ---------- TEST A: one completed game ----------
    const S1 = playGame(11, fiveA, fiveB);
    check("game drained to final", S1.done && !!S1.result, `score ${S1.score.ATL}-${S1.score.BOS}`);
    const ctxA = {
      gameId: track(`${TEST_RUN}-A`), mode: "SEASON", runId: TEST_RUN,
      teams: { a: "ATL", b: "BOS" }, userAbbr: "ATL", watched: true, day: 1,
    };
    const recA = H.buildEngineGame(ctxA, S1, rosters);
    const r1 = H.recordGame(recA);
    check("exactly one record inserted", r1.inserted === true);
    const g = H.getGame(ctxA.gameId);
    check("correct teams", g.teams.a === "ATL" && g.teams.b === "BOS");
    check("correct final score", g.score.a === S1.score.ATL && g.score.b === S1.score.BOS, `${g.score.a}-${g.score.b}`);
    check("correct winner", g.winner === S1.result.winner);
    check("correct player rows", Object.keys(g.players).length === 10, `${Object.keys(g.players).length} rows`);
    let boxSum = 0, boxFga = 0;
    for (const pid of Object.keys(g.players)) { boxSum += g.players[pid].line.pts; boxFga += g.players[pid].line.fga; }
    check("team totals match box sums",
      g.teamTotals.ATL.pts + g.teamTotals.BOS.pts === boxSum &&
      g.teamTotals.ATL.pts === g.score.a && g.teamTotals.BOS.pts === g.score.b,
      `box ${boxSum} vs score ${g.score.a}-${g.score.b}`);
    check("quarters preserved", Array.isArray(g.quarters) && g.quarters.length === 4);
    check("mode/context", g.mode === "SEASON" && g.runId === TEST_RUN && g.day === 1 && g.watched === true);
    check("potg stored with stable id", !!g.potg && typeof g.potg.id === "string" && g.potg.id === S1.result.potg.id, g.potg && g.potg.id);
    check("no NaN in derived zero-shot lines", (() => {
      for (const pid of Object.keys(g.players)) {
        const a = H.getPlayerUniverseStats(pid, { runId: TEST_RUN });
        for (const k of ["ppg", "rpg", "apg", "spg", "bpg", "fgp", "tp3p", "ftp"]) {
          if (!isFinite(a.derived[k])) return false;
        }
      }
      return true;
    })());

    // ---------- TEST B: player aggregation across two games ----------
    const pid0 = fiveA[0].id;
    const box1 = S1.box.ATL[pid0];
    let agg = H.getPlayerUniverseStats(pid0, { runId: TEST_RUN });
    check("GP=1 after game 1", agg.gp === 1);
    check("totals equal box after game 1",
      agg.pts === box1.pts && agg.reb === undefined && agg.ast === box1.ast &&
      agg.fgm === box1.fgm && agg.tpm === box1.tpm && agg.ftm === box1.ftm,
      `pts ${agg.pts}/${box1.pts}`);
    const S2 = playGame(77, fiveA, fiveB);
    const ctxB = { ...ctxA, gameId: track(`${TEST_RUN}-B`), day: 2 };
    H.recordGame(H.buildEngineGame(ctxB, S2, rosters));
    const box2 = S2.box.ATL[pid0];
    agg = H.getPlayerUniverseStats(pid0, { runId: TEST_RUN });
    check("GP=2 after game 2", agg.gp === 2);
    check("raw totals exactly game1+game2",
      agg.pts === box1.pts + box2.pts && agg.reb === undefined &&
      agg.ast === box1.ast + box2.ast && agg.fga === box1.fga + box2.fga &&
      agg.tpa === box1.tpa + box2.tpa && agg.fta === box1.fta + box2.fta,
      `pts ${agg.pts}=${box1.pts}+${box2.pts}`);
    check("averages derive from totals",
      Math.abs(agg.derived.ppg - agg.pts / 2) < 1e-9 &&
      Math.abs(agg.derived.rpg - (agg.oreb + agg.dreb) / 2) < 1e-9);

    // ---------- TEST C: idempotency ----------
    const nBefore = H.countGames();
    const dup = H.recordGame(H.buildEngineGame(ctxB, S2, rosters));
    check("duplicate rejected without error", dup.inserted === false && dup.reason === "duplicate");
    check("game count unchanged", H.countGames() === nBefore);
    const aggDup = H.getPlayerUniverseStats(pid0, { runId: TEST_RUN });
    check("stats unchanged after duplicate", aggDup.gp === 2 && aggDup.pts === agg.pts);

    // ---------- TEST D: watch-mirror vs skip-equivalence ----------
    const { S: S3, mirror } = playGameMirrored(1234, fiveA, fiveB);
    const recWatch = H.buildEngineGame({ ...ctxA, gameId: track(`${TEST_RUN}-D1`), day: 3 }, { ...S3, box: mirror }, rosters);
    const recSkip = H.buildEngineGame({ ...ctxA, gameId: track(`${TEST_RUN}-D2`), day: 4 }, S3, rosters);
    check("mirror box equals engine box",
      JSON.stringify(recWatch.players) === JSON.stringify(recSkip.players));
    check("skip/watch records structurally equivalent",
      recWatch.score.a === recSkip.score.a && recWatch.score.b === recSkip.score.b &&
      recWatch.winner === recSkip.winner &&
      JSON.stringify(recWatch.teamTotals) === JSON.stringify(recSkip.teamTotals) &&
      recWatch.potg.id === recSkip.potg.id);
    H.recordGame(recWatch);
    H.recordGame(recSkip);

    // ---------- TEST E: playoff game + separation ----------
    const SP = playGame(999, fiveA, fiveB);
    const gidP = track(`${TEST_RUN}-PO::R0::M0::G1`);
    H.recordGame(H.buildEngineGame({
      gameId: gidP, mode: "PLAYOFF", runId: TEST_RUN,
      teams: { a: "ATL", b: "BOS" }, userAbbr: "ATL", watched: true,
      round: 0, roundName: "Round of 16", matchup: 0, gameNum: 1,
      seriesBefore: { w1: 0, w2: 0 },
    }, SP, rosters));
    H.updateGame(gidP, { seriesAfter: { w1: 1, w2: 0 } });
    const gp = H.getGame(gidP);
    check("playoff mode/round context", gp.mode === "PLAYOFF" && gp.round === 0 &&
      gp.roundName === "Round of 16" && gp.matchup === 0 && gp.gameNum === 1);
    check("series state preserved", gp.seriesBefore.w1 === 0 && gp.seriesAfter.w1 === 1);
    check("playoff aggregate separated from season",
      H.getPlayerUniverseStats(pid0, { runId: TEST_RUN, mode: "PLAYOFF" }).gp === 1 &&
      H.getPlayerUniverseStats(pid0, { runId: TEST_RUN, mode: "SEASON" }).gp === 4);
    check("playoff query scoping",
      H.getPlayoffGames(TEST_RUN).length === 1 && H.getSeasonGames(TEST_RUN).length === 4);
    check("team/player/recent queries",
      H.getGamesForTeam("ATL", { runId: TEST_RUN }).length === 5 &&
      H.getGamesForPlayer(pid0, { runId: TEST_RUN }).length === 5 &&
      H.getRecentGames(2, { runId: TEST_RUN }).length === 2 &&
      H.getRecentGames(2, { runId: TEST_RUN })[0].gameId === gidP);

    // ---------- TEST F: new universe isolation ----------
    const RUN2 = `${TEST_RUN}-2`;
    const S4 = playGame(4242, fiveA, fiveB);
    H.recordGame(H.buildEngineGame({
      gameId: track(`${RUN2}-1`), mode: "SEASON", runId: RUN2,
      teams: { a: "ATL", b: "BOS" }, userAbbr: "ATL", watched: true, day: 1,
    }, S4, rosters));
    check("new run isolated",
      H.getPlayerUniverseStats(pid0, { runId: RUN2 }).gp === 1 &&
      H.getPlayerUniverseStats(pid0, { runId: TEST_RUN }).gp === 5 &&
      H.getPlayerUniverseStats(pid0, { runId: TEST_RUN, mode: "SEASON" }).gp === 4);
    check("run registry lists both", H.listRuns().includes(TEST_RUN) && H.listRuns().includes(RUN2));

    // ---------- TEST G: reload persistence ----------
    const aggPre = H.getPlayerUniverseStats(pid0, { runId: TEST_RUN });
    H.__reload(); // drop memory cache, re-read localStorage
    check("record survives reload", !!H.getGame(ctxA.gameId));
    const aggPost = H.getPlayerUniverseStats(pid0, { runId: TEST_RUN });
    check("aggregates match after reload", aggPost.gp === aggPre.gp && aggPost.pts === aggPre.pts);
    check("historical source data untouched", JSON.stringify(fiveA[0]) === histBefore);
    const reRec = H.recordGame(H.buildEngineGame(ctxA, S1, rosters));
    check("no duplicate on reload re-record", reRec.inserted === false && H.countGames() === H.__inspectStore().order.length);

    // ---------- leader readiness ----------
    const leaders = H.getLeagueLeaders("ppg", { runId: TEST_RUN, mode: "SEASON" }, 3);
    check("league leaders query works", leaders.length === 3 && isFinite(leaders[0].value));
    const teamL = H.getTeamLeaders("ATL", "reb", { runId: TEST_RUN }, 2);
    check("team leaders query works", teamL.length === 2 && isFinite(teamL[0].value));

    // inspector demo (spec example shape)
    printUniverse(TEST_RUN, "SEASON");

    // ---------- TEST H: legacy save (backup real data first!) ----------
    let rawBackup = null;
    try { rawBackup = localStorage.getItem("s5tm_history_v1"); } catch {}
    try { localStorage.setItem("s5tm_history_v1", "garbage{{{"); } catch {}
    H.__reload();
    check("garbage state loads safely", H.countGames() === 0);
    try { localStorage.setItem("s5tm_history_v1", JSON.stringify({ foo: 1 })); } catch {}
    H.__reload();
    check("old shape without games loads safely", H.countGames() === 0);
    const okAfterLegacy = H.recordGame(H.buildEngineGame({ ...ctxA, gameId: track(`${TEST_RUN}-H`) }, S1, rosters));
    check("recording works after legacy reset", okAfterLegacy.inserted === true);
    try {
      if (rawBackup == null) localStorage.removeItem("s5tm_history_v1");
      else localStorage.setItem("s5tm_history_v1", rawBackup);
    } catch {}
    H.__reload();
    check("pre-test store restored", !!H.getGame(ctxA.gameId));

    console.log(`[phase9] ALL GREEN — ${checks.length}/${checks.length}`);
    return { ok: true, checks: checks.length };
  } finally {
    H.__removeGames(madeIds);
    H.__reload();
    restoreRandom();
    await sleep(0);
  }
}
