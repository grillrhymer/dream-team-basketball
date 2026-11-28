/* Phase 13B tests (dev-only, page_eval): sim-authored creation paths, assists,
   offensive charges + loose-ball fouls. Engine behavior + bookkeeping.
   Run: (await import("./src/court/test-phase13b.js")).runPhase13bTest() */
const mkA = (tag) => ({ id: `A-${tag}`, name: `A ${tag}`, slot: tag, ovr: 82, pts: 12, ast: 3, mp: 30, g: 82, tm: "LAL", season: "2026", attr: null });
const mkB = (tag) => ({ id: `B-${tag}`, name: `B ${tag}`, slot: tag, ovr: 82, pts: 12, ast: 3, mp: 30, g: 82, tm: "BOS", season: "2026", attr: null });
const TEAMS = () => ([
  { abbr: "ATL", players: ["PG", "SG", "SF", "PF", "C"].map(mkA) },
  { abbr: "BOS", players: ["PG", "SG", "SF", "PF", "C"].map(mkB) },
]);
function setSeed(s) {
  let x = s >>> 0;
  Math.random = () => ((x = (x * 1664525 + 1013904223) >>> 0), x / 4294967296);
}
// Drain a full game through liveNext, keeping S for rules inspection.
function drainGame(E, seed, minutes, preset) {
  setSeed(seed);
  const [A, B] = TEAMS();
  const S = E.createLive(A, B, { minutes: minutes || 8, coachPreset: preset });
  const chunks = [];
  let guard = 0, c;
  while ((c = E.liveNext(S)) !== null && guard++ < 5000) chunks.push(c);
  return { S, chunks, evs: chunks.flat() };
}

export async function runPhase13bTest(opts = {}) {
  const savedRandom = Math.random;
  const E = window.POEngine;
  const checks = [];
  const check = (name, ok, detail = "") => { checks.push({ name, ok: !!ok, detail: String(detail) }); return !!ok; };
  try {
    // A. creations: all five authored over real games.
    const seen = {};
    const assisted = {}, made = {};
    for (let g = 0; g < 6; g++) {
      const { evs } = drainGame(E, 31000 + g, 8);
      for (const e of evs) {
        if ((e.kind === "three" || e.kind === "score" || e.kind === "dunk" || e.kind === "epic" || e.kind === "miss") && e.creation) {
          seen[e.creation] = (seen[e.creation] | 0) + 1;
        }
        if ((e.kind === "three" || e.kind === "score" || e.kind === "dunk" || e.kind === "epic") && e.creation) {
          made[e.creation] = (made[e.creation] | 0) + 1;
          const hasAst = (e.d || []).some((dd) => dd[2] && dd[2].ast === 1);
          if (hasAst) assisted[e.creation] = (assisted[e.creation] | 0) + 1;
        }
      }
    }
    check("A1 all five creations authored", ["pnr", "post", "screen", "drive", "iso"].every((k) => (seen[k] | 0) > 0), JSON.stringify(seen));
    const rate = (k) => (assisted[k] | 0) / Math.max(1, made[k] | 0);
    check("A2 screen finishes assisted more than isos", rate("screen") > rate("iso") + 0.2, `screen=${rate("screen").toFixed(2)} iso=${rate("iso").toFixed(2)}`);
    check("A3 drive kicks/rolls assisted more than isos", rate("drive") > rate("iso") + 0.1, `drive=${rate("drive").toFixed(2)} iso=${rate("iso").toFixed(2)}`);

    // B. shooter consistency: post goes to bigs.
    let postBig = 0, postN = 0;
    for (let g = 0; g < 6; g++) {
      const { evs } = drainGame(E, 32000 + g, 8);
      for (const e of evs) {
        if (e.creation === "post" && (e.kind === "three" || e.kind === "score" || e.kind === "dunk" || e.kind === "epic" || e.kind === "miss")) {
          postN++;
          const pid = e.kind === "miss" ? e.d[0][1] : (e.d.find((dd) => dd[2] && (dd[2].fgm === 1 || dd[2].fga === 1)) || [])[1];
          if (pid && /-PF$|-C$/.test(pid)) postBig++;
        }
      }
    }
    check("B1 post creation shoots through bigs", postN > 0 && postBig / postN > 0.6, `${postBig}/${postN}`);

    // C. charges: occur, carry pf+tov, never FTs or team fouls.
    let offN = 0, offOk = true, offTeamOk = true;
    for (let g = 0; g < 10; g++) {
      const { S, chunks } = drainGame(E, 33000 + g, 8);
      void S;
      for (let i = 0; i < chunks.length; i++) {
        const foul = chunks[i].find((e) => e.kind === "foul" && e.foulType === "offensive");
        if (!foul) continue;
        offN++;
        const hasFT = chunks[i].some((e) => e.kind === "ft" || e.kind === "ftmiss");
        const dd = foul.d[0][2] || {};
        if (hasFT || !(dd.pf === 1 && dd.tov === 1) || foul.teamFoulN != null) offOk = false;
      }
    }
    check("C1 charges occur (over 10 games)", offN > 0, `n=${offN}`);
    check("C2 charges carry pf+tov, no FTs, no team foul", offOk, "");
    // team-foul ledger: only shooting/and-one/loose count — charges never do.
    // (Aggregated over 10 games: a single seed may contain zero charges, which
    // would make a charges>0 assertion vacuous for that seed.)
    {
      const counted = { ATL: 0, BOS: 0 };
      let charges = 0;
      const booked = { ATL: 0, BOS: 0 };
      const fr = await import("../rules/fouls.js");
      for (let g = 0; g < 10; g++) {
        const { S, chunks } = drainGame(E, 33500 + g, 8);
        for (const ch of chunks) for (const e of ch) {
          if (e.kind !== "foul") continue;
          if (["shooting", "and-one", "loose-defensive", "loose-offensive"].includes(e.foulType)) {
            counted[e.d[0][0]] = (counted[e.d[0][0]] | 0) + 1;
          } else if (e.foulType === "offensive") charges++;
        }
        for (const ab of ["ATL", "BOS"]) {
          let n = 0;
          for (let q = 0; q < 4; q++) n += fr.teamFoulCount(S.rules.fouls, ab, q, false);
          const otArr = (S.rules.fouls.team[ab] && S.rules.fouls.team[ab].ot) || [];
          for (let i = 0; i < otArr.length; i++) n += fr.teamFoulCount(S.rules.fouls, ab, i, true);
          booked[ab] += n;
        }
      }
      check("C3 team-foul ledger excludes charges", booked.ATL === counted.ATL && booked.BOS === counted.BOS && charges > 0,
        `booked=${booked.ATL}/${booked.BOS} counted=${counted.ATL}/${counted.BOS} charges=${charges}`);
    }

    // D. loose-ball fouls: both arms, correct shapes.
    let looseD = 0, looseO = 0, looseOk = true;
    for (let g = 0; g < 12; g++) {
      const { chunks } = drainGame(E, 34000 + g, 8);
      for (const ch of chunks) {
        const foul = ch.find((e) => e.kind === "foul" && e.foulType && e.foulType.indexOf("loose") === 0);
        if (!foul) continue;
        const hasFT = ch.some((e) => e.kind === "ft" || e.kind === "ftmiss");
        const hasMiss = ch.some((e) => e.kind === "miss");
        if (!hasMiss) looseOk = false;
        if (foul.foulType === "loose-defensive") {
          looseD++;
          const dd = foul.d[0][2] || {};
          if (!(dd.pf === 1)) looseOk = false;
          if (hasFT) {
            if (foul.penaltyInEffect !== true) looseOk = false;
          } else {
            if (!ch.some((e) => e.kind === "oreb")) looseOk = false;
            if (foul.penaltyInEffect !== false) looseOk = false;
          }
        } else {
          looseO++;
          const dd = foul.d[0][2] || {};
          if (!(dd.pf === 1 && dd.tov === 1)) looseOk = false;
          if (hasFT) looseOk = false;
        }
      }
    }
    check("D1 defensive loose-ball fouls occur", looseD > 0, `n=${looseD}`);
    check("D2 offensive loose-ball fouls occur", looseO > 0, `n=${looseO}`);
    check("D3 loose shapes correct (penalty→FTs / retain→OREB / O→no-FT+tov)", looseOk, "");

    // E. determinism + balance.
    const j1 = drainGame(E, 35000, 8).evs.map((e) => [e.kind, e.text]).flat().join("|");
    const j2 = drainGame(E, 35000, 8).evs.map((e) => [e.kind, e.text]).flat().join("|");
    check("E1 same seed → identical stream", j1 === j2, `len=${j1.length}`);
    {
      let fgm = 0, fga = 0;
      const { evs } = drainGame(E, 35100, 8);
      for (const e of evs) for (const dd of (e.d || [])) {
        if (dd[2] && dd[2].fga) { fga += dd[2].fga; fgm += dd[2].fgm || 0; }
      }
      const fg = fga ? fgm / fga : 0;
      check("E2 sim balance FG% in [40,52]", fg >= 0.40 && fg <= 0.52, `${(fg * 100).toFixed(1)}%`);
    }

    // F. planner: creation tag bends the matching families.
    const t = await import("./playbook.js");
    const five = [
      { id: "T-PG", slot: "PG", three: 76, dunk: 60, close: 70, layup: 70, hdl: 88, pass: 88, oreb: 55, dreb: 62, stl: 70, blk: 55, perimD: 70, usage: 0.85 },
      { id: "T-SG", slot: "SG", three: 85, dunk: 62, close: 70, layup: 78, hdl: 70, pass: 70, oreb: 55, dreb: 62, stl: 70, blk: 55, perimD: 70, usage: 0.7 },
      { id: "T-SF", slot: "SF", three: 74, dunk: 65, close: 70, layup: 80, hdl: 70, pass: 70, oreb: 60, dreb: 65, stl: 70, blk: 55, perimD: 70, usage: 0.7 },
      { id: "T-PF", slot: "PF", three: 62, dunk: 82, close: 80, layup: 75, hdl: 60, pass: 60, oreb: 78, dreb: 80, stl: 60, blk: 70, perimD: 65, usage: 0.7 },
      { id: "T-C", slot: "C", three: 58, dunk: 86, close: 82, layup: 75, hdl: 55, pass: 55, oreb: 84, dreb: 84, stl: 55, blk: 82, perimD: 60, usage: 0.7 },
    ];
    const arch = {};
    const chx = await import("./choreo.js");
    for (const p of five) arch[p.id] = chx.archOf(p);
    const wOf = (fam, creation) => {
      const ex = t.explainWeights({ five, archById: arch, shot: { isThree: false, isRim: true, isTwo: false }, hist: [], creation });
      const r = ex.find((x) => x.fam === fam);
      return r ? r.w : 0;
    };
    check("F1 creation tag lifts H_PNR under pnr", wOf("H_PNR", "pnr") > wOf("H_PNR", null) + 0.5, `${wOf("H_PNR", "pnr").toFixed(2)} vs ${wOf("H_PNR", null).toFixed(2)}`);
    check("F2 creation tag lifts FLOPPY under screen", wOf("FLOPPY", "screen") > wOf("FLOPPY", null) + 0.3, `${wOf("FLOPPY", "screen").toFixed(2)} vs ${wOf("FLOPPY", null).toFixed(2)}`);
  } finally {
    Math.random = savedRandom;
  }
  const passed = checks.filter((c) => c.ok).length;
  console.log(`[phase13b] ${passed}/${checks.length} green`);
  for (const c of checks.filter((c) => !c.ok)) console.log(`[phase13b] FAIL ${c.name} ${c.detail}`);
  return { passed, total: checks.length, checks };
}
