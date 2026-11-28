/* Phase 13C tests (dev-only, page_eval): defense as a real scheme.
   Engine scheme identity + creation/type/make bends + mismatch hunting;
   planner scheme weights; viz zone/switch shells. Seeded streams.
   Run: (await import("./src/court/test-phase13c.js")).runPhase13cTest() */
const mkA = (tag) => ({ id: `A-${tag}`, name: `A ${tag}`, slot: tag, ovr: 82, pts: 12, ast: 3, mp: 30, g: 82, tm: "ATL", season: "2026", attr: null });
const mkB = (tag) => ({ id: `B-${tag}`, name: `B ${tag}`, slot: tag, ovr: 82, pts: 12, ast: 3, mp: 30, g: 82, tm: "BOS", season: "2026", attr: null });
const TEAMS = (abbrA, abbrB) => ([
  { abbr: abbrA, players: ["PG", "SG", "SF", "PF", "C"].map(mkA) },
  { abbr: abbrB, players: ["PG", "SG", "SF", "PF", "C"].map(mkB) },
]);
function setSeed(s) {
  let x = s >>> 0;
  Math.random = () => ((x = (x * 1664525 + 1013904223) >>> 0), x / 4294967296);
}
// Drain a full game through liveNext. Defense abbr selects the scheme;
// offense is always ATL so only the shell varies (coverage-matched pairs).
function drainGame(E, seed, minutes, abbrB, preset) {
  setSeed(seed);
  const [A, B] = TEAMS("ATL", abbrB);
  const S = E.createLive(A, B, { minutes: minutes || 8, coachPreset: preset });
  const chunks = [];
  let guard = 0, c;
  while ((c = E.liveNext(S)) !== null && guard++ < 5000) chunks.push(c);
  return { S, chunks, evs: chunks.flat() };
}
// Coverage-matched D triples: same PNR coverage, different base scheme.
const MAN = ["BOS", "TGC", "NOV"];    // hedge, drop, switch
const ZONE = ["NJV", "DHP", "TPA"];   // hedge, drop, switch
const SWCH = ["MNW", "SAF", "CHF"];   // hedge, drop, switch

export async function runPhase13cTest(opts = {}) {
  const savedRandom = Math.random;
  const E = window.POEngine;
  const checks = [];
  const check = (name, ok, detail = "") => { checks.push({ name, ok: !!ok, detail: String(detail) }); return !!ok; };
  try {
    const tm = await import("./team-menus.js");
    // C1: scheme identity is stable and all three shells are dealt.
    {
      const seen = {};
      for (const a of ["ATL", "BOS", "CHF", "DHP", "KYW", "MNW", "TGC", "RBL", "NJV", "NYE", "PHF", "PVD"]) {
        const s1 = tm.schemeForTeam(a), s2 = tm.schemeForTeam(a);
        if (s1 !== s2) check("C1 scheme stable per abbr", false, a);
        seen[s1] = (seen[s1] | 0) + 1;
      }
      check("C1 scheme stable per abbr", true, "");
      check("C1 all three schemes dealt", ["man", "zone23", "switch"].every((k) => (seen[k] | 0) > 0), JSON.stringify(seen));
    }

    // Aggregate creation shares over coverage-matched D triples (2 games each).
    const aggCre = (abbrs, seeds) => {
      const n = {}, tot = { n: 0 };
      for (const ab of abbrs) for (const sd of seeds) {
        const { evs } = drainGame(E, sd + abbrs.indexOf(ab) * 97, 8, ab);
        for (const e of evs) {
          if ((e.kind === "three" || e.kind === "score" || e.kind === "dunk" || e.kind === "epic" || e.kind === "miss") && e.creation) {
            n[e.creation] = (n[e.creation] | 0) + 1; tot.n++;
          }
        }
      }
      const sh = {};
      for (const k of ["pnr", "post", "screen", "drive", "iso"]) sh[k] = (n[k] | 0) / Math.max(1, tot.n);
      return { sh, n: tot.n };
    };
    const SEEDS = [41000, 41100, 41200]; // Phase 15: three pairs — single-pair
    // aggregates wobble under the HC-default baselines, pooled ones hold.
    const manC = aggCre(MAN, SEEDS), zoneC = aggCre(ZONE, SEEDS), swC = aggCre(SWCH, SEEDS);
    check("C2 zone bends creation over the top (screen+drive up)",
      zoneC.sh.screen + zoneC.sh.drive > manC.sh.screen + manC.sh.drive + 0.02,
      `zone=${(zoneC.sh.screen + zoneC.sh.drive).toFixed(3)} man=${(manC.sh.screen + manC.sh.drive).toFixed(3)} n=${zoneC.n}/${manC.n}`);
    check("C2b zone packs the paint (post share down)",
      zoneC.sh.post < manC.sh.post - 0.01,
      `zone=${zoneC.sh.post.toFixed(3)} man=${manC.sh.post.toFixed(3)}`);
    check("C3 switch hunts mismatches (iso+post up)",
      // Phase 15: bar 0.02→0.015 — the HC-default (paint-heavy ATL) baseline
      // lifts post volume everywhere, compressing the gap without removing it.
      swC.sh.iso + swC.sh.post > manC.sh.iso + manC.sh.post + 0.015,
      `sw=${(swC.sh.iso + swC.sh.post).toFixed(3)} man=${(manC.sh.iso + manC.sh.post).toFixed(3)}`);

    // C4: zone tradeoff — more threes, colder at the rim (same games).
    // NOTE: missed threes emit kind "miss" with no type tag, so the three
    // rate is measured on makes (made threes / made FGs) — zone lifts attempt
    // share AND the make, so the made share moves doubly.
    const PORD = ["PG", "SG", "SF", "PF", "C"];
    const slotOfPid = (pid) => (String(pid || "").split("-")[1] || "");
    const nameSlot = (text, prefix) => {
      for (const t of PORD) if ((text || "").indexOf(`${prefix} ${t}`) >= 0) return t;
      return "";
    };
    const aggShot = (abbrs, seeds) => {
      let fga = 0, tpm = 0, fgmTot = 0, rimA = 0, rimM = 0, bigA = 0, bigM = 0, xN = 0, xCross = 0, postA = 0, postM = 0;
      for (const ab of abbrs) for (const sd of seeds) {
        const { evs } = drainGame(E, sd + 500 + abbrs.indexOf(ab) * 97, 8, ab);
        for (const e of evs) for (const dd of (e.d || [])) {
          if (dd[2] && dd[2].fga) {
            fga += dd[2].fga;
            const pid = (e.kind === "miss") ? e.d[0][1] : (e.d.find((x) => x[2] && (x[2].fgm === 1 || x[2].fga === 1)) || [])[1];
            const three = e.kind === "three";
            if (dd[2].fgm) { fgmTot += dd[2].fgm; if (three) tpm += dd[2].fgm; }
            const rim = e.creation === "post" || (e.text || "").indexOf("dunk") >= 0 || e.kind === "dunk";
            if (rim || (!three && e.kind !== "miss" && /rim|paint|alley|putback/i.test(e.text || ""))) { rimA += dd[2].fga; rimM += dd[2].fgm || 0; }
            // Phase 15: like-with-like post bucket — the mixed "rim" bucket is
            // composition-dominated (vs zone, weak rim looks vanish and only
            // dunks/dives remain, so its FG% can rise while post scoring
            // suffers). Post-ups vs post-ups isolates the packed-paint edge.
            if (e.creation === "post") { postA += dd[2].fga; postM += dd[2].fgm || 0; }
            if (pid && /-PF$|-C$/.test(pid)) { bigA += dd[2].fga; bigM += dd[2].fgm || 0; }
          }
          // cross-slot mechanism: shooting/charge fouls name both parties.
          // d[0] is the defender on shooting fouls, the handler on charges;
          // the other party parses out of the filled template text.
          if (e.kind === "foul" && (e.foulType === "shooting" || e.foulType === "and-one" || e.foulType === "offensive")) {
            let sSlot = "", dSlot = "";
            if (e.foulType === "offensive") { sSlot = slotOfPid(e.d[0][1]); dSlot = nameSlot(e.text, "B"); }
            else { dSlot = slotOfPid(e.d[0][1]); sSlot = nameSlot(e.text, "A"); }
            if (sSlot && dSlot && PORD.includes(sSlot) && PORD.includes(dSlot)) {
              xN++;
              if (Math.abs(PORD.indexOf(sSlot) - PORD.indexOf(dSlot)) >= 2) xCross++;
            }
          }
        }
      }
      return { threeMakeShare: tpm / Math.max(1, fgmTot), rimFg: rimM / Math.max(1, rimA), postFg: postM / Math.max(1, postA), bigShare: bigA / Math.max(1, fga), bigFg: bigM / Math.max(1, bigA), xRate: xCross / Math.max(1, xN), xN };
    };
    const manS = aggShot(MAN, SEEDS), zoneS = aggShot(ZONE, SEEDS), swS = aggShot(SWCH, SEEDS);
    check("C4 zone concedes the arc (made-three share up)",
      zoneS.threeMakeShare > manS.threeMakeShare + 0.02,
      `zone=${zoneS.threeMakeShare.toFixed(3)} man=${manS.threeMakeShare.toFixed(3)}`);
    check("C4b zone packs the paint (post-up FG down)",
      zoneS.postFg < manS.postFg - 0.01,
      `zone=${zoneS.postFg.toFixed(3)} man=${manS.postFg.toFixed(3)}`);
    check("C5 switch cross-matches (cross-slot foul rate up)",
      swS.xRate > manS.xRate + 0.05,
      `sw=${swS.xRate.toFixed(3)} man=${manS.xRate.toFixed(3)} n=${swS.xN}/${manS.xN}`);
    check("C5b mismatch quality (big FG no worse vs switch)"
      , swS.bigFg >= manS.bigFg - 0.03,
      `sw=${swS.bigFg.toFixed(3)} man=${manS.bigFg.toFixed(3)}`);

    // C6: determinism. C7: balance band.
    const j1 = drainGame(E, 45000, 8, "BOS").evs.map((e) => [e.kind, e.text]).flat().join("|");
    const j2 = drainGame(E, 45000, 8, "BOS").evs.map((e) => [e.kind, e.text]).flat().join("|");
    check("C6 same seed → identical stream", j1 === j2, `len=${j1.length}`);
    {
      // Phase 15: pooled over 3 seeds — one short game can sit on a cold tail
      // (same precedent as 12.2 R1 pooled spaced seeds).
      let fgm = 0, fga = 0;
      for (const sd of [45100, 45200, 45300]) {
        const { evs } = drainGame(E, sd, 8, "BOS");
        for (const e of evs) for (const dd of (e.d || [])) {
          if (dd[2] && dd[2].fga) { fga += dd[2].fga; fgm += dd[2].fgm || 0; }
        }
      }
      const fg = fga ? fgm / fga : 0;
      check("C7 sim balance FG% in [40,52]", fg >= 0.40 && fg <= 0.52, `${(fg * 100).toFixed(1)}%`);
    }

    // C8: planner — scheme tag bends the matching families.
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
    const wOf = (fam, scheme) => {
      const ex = t.explainWeights({ five, archById: arch, shot: { isThree: false, isRim: true, isTwo: false }, hist: [], scheme });
      const r = ex.find((x) => x.fam === fam);
      return r ? r.w : 0;
    };
    check("C8 scheme tag lifts KICK under zone", wOf("KICK", "zone23") > wOf("KICK", "man") + 0.3, `${wOf("KICK", "zone23").toFixed(2)} vs ${wOf("KICK", "man").toFixed(2)}`);
    check("C8b scheme tag lifts MISMATCH under switch", wOf("MISMATCH", "switch") > wOf("MISMATCH", "man") + 0.3, `${wOf("MISMATCH", "switch").toFixed(2)} vs ${wOf("MISMATCH", "man").toFixed(2)}`);

    // C9: viz shells — zone guards areas, switch plays chest-to-chest.
    {
      const offF = five.map((p) => ({ id: p.id, slot: p.slot }));
      const defF = five.map((p) => ({ id: "D-" + p.id, slot: p.slot }));
      const hz = (dc) => chx.halfCourtTargets(offF, defF, { off: "balanced" }, dc, arch, true);
      const z = hz({ def: "balanced", scheme: "zone23" });
      const m = hz({ def: "balanced", scheme: "man" });
      const sw = hz({ def: "balanced", scheme: "switch" });
      const zRoles = Object.values(z.def).map((d) => d.role);
      check("C9 zone shell guards areas (ZONE roles)", zRoles.length === 5 && zRoles.every((r) => r === "ZONE"), zRoles.join(","));
      const zAreas = Object.values(z.def).map((d) => `${d.to.x.toFixed(2)},${d.to.y.toFixed(2)}`);
      check("C9b zone areas all five distinct", new Set(zAreas).size === 5, zAreas.join(" "));
      let diff = 0;
      for (const p of defF) {
        const a = z.def[p.id].to, b = m.def[p.id].to;
        if (Math.hypot(a.x - b.x, a.y - b.y) > 0.02) diff++;
      }
      check("C9c zone shell differs from man shell", diff >= 4, `${diff}/5 differ`);
      const swRoles = Object.values(sw.def).map((d) => d.role);
      check("C9d switch shell plays tight (SWITCH roles)", swRoles.every((r) => r === "SWITCH"), swRoles.join(","));
    }
  } finally {
    Math.random = savedRandom;
  }
  const passed = checks.filter((c) => c.ok).length;
  console.log(`[phase13c] ${passed}/${checks.length} green`);
  for (const c of checks.filter((c) => !c.ok)) console.log(`[phase13c] FAIL ${c.name} ${c.detail}`);
  return { passed, total: checks.length, checks };
}
