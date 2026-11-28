/* Phase 12.1 visual-variety tests (dev-only, page_eval).
   Pure-planner statistics + adapter translation integrity. No sim writes.
   Run: (await import("./src/court/test-phase12_1.js")).runPhase121Test() */
import { planPossession, explainWeights, FAMILIES } from "./playbook.js";
import { archOf } from "./choreo.js";

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function mk(id, slot, attrs = {}) {
  return { id, slot, three: 70, dunk: 60, close: 70, layup: 70, hdl: 70, pass: 70, oreb: 62, dreb: 68, stl: 68, blk: 60, perimD: 70, usage: 0.7, ...attrs };
}
function archMap(five) { const m = {}; for (const p of five) m[p.id] = archOf(p); return m; }
const LINEUPS = {
  balanced: [
    mk("T-PG", "PG", { hdl: 88, pass: 88, usage: 0.85, three: 76 }),
    mk("T-SG", "SG", { three: 85, layup: 78 }),
    mk("T-SF", "SF", { layup: 80, three: 74 }),
    mk("T-PF", "PF", { dunk: 82, close: 80, oreb: 78 }),
    mk("T-C", "C", { dunk: 86, oreb: 84, dreb: 84, blk: 82 }),
  ],
  perimeter: [
    mk("P-PG", "PG", { three: 88, hdl: 86, pass: 86, usage: 0.8 }),
    mk("P-SG", "SG", { three: 90 }),
    mk("P-SF", "SF", { three: 87 }),
    mk("P-PF", "PF", { three: 82, dunk: 62 }),
    mk("P-C", "C", { three: 80, dunk: 64 }),
  ],
  interior: [
    mk("I-PG", "PG", { hdl: 80, pass: 80, usage: 0.8, three: 68 }),
    mk("I-SG", "SG", { three: 70, layup: 74 }),
    mk("I-SF", "SF", { layup: 74, three: 68 }),
    mk("I-PF", "PF", { dunk: 88, close: 86, oreb: 86, dreb: 84 }),
    mk("I-C", "C", { dunk: 90, close: 86, oreb: 88, dreb: 88, blk: 86 }),
  ],
  creator: [
    mk("C-PG", "PG", { hdl: 92, pass: 90, usage: 0.95, layup: 84 }),
    mk("C-SG", "SG", { hdl: 84, pass: 82, usage: 0.8, layup: 82 }),
    mk("C-SF", "SF", { layup: 80, hdl: 78 }),
    mk("C-PF", "PF", { dunk: 84, oreb: 80 }),
    mk("C-C", "C", { dunk: 82, dreb: 82 }),
  ],
  slashing: [
    mk("S-PG", "PG", { hdl: 84, layup: 86, usage: 0.85 }),
    mk("S-SG", "SG", { layup: 88, three: 72 }),
    mk("S-SF", "SF", { layup: 90, three: 70 }),
    mk("S-PF", "PF", { layup: 82, dunk: 78 }),
    mk("S-C", "C", { dunk: 84, oreb: 80 }),
  ],
};
const PERIM_SET = new Set(["PINDOWN", "FLARE", "STAGGER", "CORNER_RELOC", "WING_LIFT", "DRIFT", "DEEP_SPACE", "POP", "KICK", "EXTRA", "SWING", "TRAIL"]);
const INTERIOR_SET = new Set(["POST_ENTRY", "POST_ISO", "HIGH_LOW", "DUCKIN", "SEAL", "H_PNR", "SIDE_PNR", "SLIP", "HIGH_FLASH", "RIM_RUN"]);

function samplePlans(five, opts, n) {
  const arch = archMap(five);
  const out = [];
  for (let seq = 0; seq < n; seq++) {
    const p = planPossession({
      five, archById: arch, offCoach: opts.off || "balanced", defCoach: opts.def || "balanced",
      featId: opts.feat || null, shooterId: five[1].id, assistId: opts.assist ? five[0].id : null,
      shot: opts.shot || { isThree: false, isRim: false, isTwo: true },
      seq, hist: out.map((x) => x.plan.families[0]).slice(-8),
      holderId: five[0].id, speed: opts.speed || 1, attackLeft: true,
    });
    out.push(p);
  }
  return out;
}
function distOf(plans) {
  const c = {};
  for (const p of plans) { const f = p.plan.families[0]; c[f] = (c[f] | 0) + 1; }
  return c;
}
function shareOf(dist, set, total) {
  let s = 0;
  for (const k of Object.keys(dist)) if (set.has(k)) s += dist[k];
  return s / total;
}
function maxRun(plans) {
  let best = 1, cur = 1;
  for (let i = 1; i < plans.length; i++) {
    if (plans[i].plan.families[0] === plans[i - 1].plan.families[0]) { cur++; best = Math.max(best, cur); }
    else cur = 1;
  }
  return best;
}
function uniqueSeqs(plans, k) {
  const s = new Set();
  for (let i = 0; i + k <= plans.length; i++) s.add(plans.slice(i, i + k).map((p) => p.plan.families.join("+")).join("|"));
  return s.size;
}

export async function runPhase121Test(opts = {}) {
  const checks = [];
  const check = (name, ok, detail = "") => { checks.push({ name, ok: !!ok, detail: String(detail) }); return !!ok; };
  const N = opts.n || 300;

  // A. Balanced distribution breadth (vs Phase 12 baseline of exactly 4).
  const bal = samplePlans(LINEUPS.balanced, { off: "balanced" }, N);
  const dBal = distOf(bal);
  check("A1 balanced unique primaries >= 12 (baseline was 4)", Object.keys(dBal).length >= 12, `unique=${Object.keys(dBal).length}`);
  check("A2 balanced unique 2-sequences >= 40", uniqueSeqs(bal, 2) >= 40, `u2=${uniqueSeqs(bal, 2)}`);
  check("A3 balanced multi-action rate >= 25%", bal.filter((p) => p.plan.families.length >= 2).length / N >= 0.25, `multi=${bal.filter((p) => p.plan.families.length >= 2).length}`);
  check("A4 max consecutive same-primary <= 3", maxRun(bal) <= 3, `maxRun=${maxRun(bal)}`);
  check("A5 every beat has a valid holder path", bal.every((p) => p.plan.holder && p.items.length <= 8), `items<=8`);

  // B. Coaching bends (not dictates) the menu.
  const bombs = samplePlans(LINEUPS.balanced, { off: "bombs", shot: { isThree: true, isRim: false, isTwo: false } }, N);
  const paint = samplePlans(LINEUPS.balanced, { off: "paint", shot: { isThree: false, isRim: true, isTwo: false } }, N);
  const sBombs = shareOf(distOf(bombs), PERIM_SET, N), sBal = shareOf(dBal, PERIM_SET, N);
  const sPaint = shareOf(distOf(paint), INTERIOR_SET, N), sBalI = shareOf(dBal, INTERIOR_SET, N);
  check("B1 bombs lifts perimeter share vs balanced", sBombs > sBal + 0.05, `${sBombs.toFixed(2)}>${sBal.toFixed(2)}`);
  check("B2 paint lifts interior share vs balanced", sPaint > sBalI + 0.05, `${sPaint.toFixed(2)}>${sBalI.toFixed(2)}`);
  check("B3 bombs still runs some interior (no purge)", shareOf(distOf(bombs), INTERIOR_SET, N) >= 0.08, `${shareOf(distOf(bombs), INTERIOR_SET, N).toFixed(2)}`);
  check("B4 paint still runs some perimeter (no purge)", shareOf(distOf(paint), PERIM_SET, N) >= 0.08, `${shareOf(distOf(paint), PERIM_SET, N).toFixed(2)}`);

  // C. Archetype matrix.
  const dPer = distOf(samplePlans(LINEUPS.perimeter, {}, N));
  const dInt = distOf(samplePlans(LINEUPS.interior, {}, N));
  const dCre = distOf(samplePlans(LINEUPS.creator, {}, N));
  const dSla = distOf(samplePlans(LINEUPS.slashing, {}, N));
  check("C1 shooter lineup runs more perimeter than interior lineup", shareOf(dPer, PERIM_SET, N) > shareOf(dInt, PERIM_SET, N) + 0.1, `${shareOf(dPer, PERIM_SET, N).toFixed(2)}>${shareOf(dInt, PERIM_SET, N).toFixed(2)}`);
  check("C2 interior lineup runs more interior than shooter lineup", shareOf(dInt, INTERIOR_SET, N) > shareOf(dPer, INTERIOR_SET, N) + 0.1, `${shareOf(dInt, INTERIOR_SET, N).toFixed(2)}>${shareOf(dPer, INTERIOR_SET, N).toFixed(2)}`);
  check("C3 creator lineup runs PNR/drive/iso families", (dCre.H_PNR | 0) + (dCre.SIDE_PNR | 0) + (dCre.DRIVE | 0) + (dCre.TOP_ISO | 0) + (dCre.WING_ISO | 0) + (dCre.HANDOFF | 0) >= N * 0.15, `cre=${(dCre.H_PNR | 0) + (dCre.DRIVE | 0)}`);
  check("C4 slashing lineup runs cuts", (dSla.BACKDOOR | 0) + (dSla.CUT45 | 0) + (dSla.BASELINE_CUT | 0) + (dSla.GIVE_GO | 0) + (dSla.DRIVE | 0) >= N * 0.12, `cut=${(dSla.BACKDOOR | 0) + (dSla.CUT45 | 0) + (dSla.DRIVE | 0)}`);

  // D. Featured player bends the offense (same lineup, different feature).
  const base = LINEUPS.balanced;
  const fShoot = distOf(samplePlans(base, { feat: "T-SG" }, N));
  const fRim = distOf(samplePlans(base, { feat: "T-C" }, N));
  const fCre = distOf(samplePlans(base, { feat: "T-PG" }, N));
  const shootFam = ["PINDOWN", "FLARE", "STAGGER", "CORNER_RELOC", "DRIFT", "POP"];
  const rimFam = ["POST_ENTRY", "POST_ISO", "HIGH_LOW", "SEAL", "DUCKIN", "H_PNR", "SIDE_PNR", "RIM_RUN", "HIGH_FLASH", "SLIP"];
  const creFam = ["H_PNR", "SIDE_PNR", "DRIVE", "TOP_ISO", "HANDOFF"];
  const sh = (d, arr) => arr.reduce((a, k) => a + (d[k] | 0), 0) / N;
  check("D1 featured shooter lifts shooter actions", sh(fShoot, shootFam) > sh(fRim, shootFam) + 0.05, `${sh(fShoot, shootFam).toFixed(2)}>${sh(fRim, shootFam).toFixed(2)}`);
  check("D2 featured rim lifts interior actions", sh(fRim, rimFam) > sh(fShoot, rimFam) + 0.03, `${sh(fRim, rimFam).toFixed(2)}>${sh(fShoot, rimFam).toFixed(2)}`);
  check("D3 featured creator lifts creation actions", sh(fCre, creFam) > sh(fShoot, creFam) + 0.03, `${sh(fCre, creFam).toFixed(2)}`);

  // E. Defensive visual counters.
  const dPerimD = distOf(samplePlans(base, { def: "perim" }, N));
  const dPropD = distOf(samplePlans(base, { def: "prop" }, N));
  const dBalD = distOf(samplePlans(base, { def: "balanced" }, N));
  const cutSet = ["BACKDOOR", "SLIP", "CUT45", "GIVE_GO", "BASELINE_CUT", "DUCKIN"];
  const periKick = ["KICK", "EXTRA", "SWING", "POP", "CORNER_RELOC", "DRIFT"];
  const shC = (d, arr) => arr.reduce((a, k) => a + (d[k] | 0), 0) / N;
  check("E1 perim D lifts cuts/slips", shC(dPerimD, cutSet) > shC(dBalD, cutSet) + 0.03, `${shC(dPerimD, cutSet).toFixed(2)}>${shC(dBalD, cutSet).toFixed(2)}`);
  check("E2 prop D lifts kick/swing/space", shC(dPropD, periKick) > shC(dBalD, periKick) + 0.03, `${shC(dPropD, periKick).toFixed(2)}>${shC(dBalD, periKick).toFixed(2)}`);

  // F. Event compatibility.
  const dThree = distOf(samplePlans(base, { shot: { isThree: true, isRim: false, isTwo: false }, assist: true }, N));
  const dRim = distOf(samplePlans(base, { shot: { isThree: false, isRim: true, isTwo: false } }, N));
  check("F1 threes end perimeter-flavored", shareOf(dThree, PERIM_SET, N) > shareOf(dRim, PERIM_SET, N) + 0.1, `${shareOf(dThree, PERIM_SET, N).toFixed(2)}`);
  check("F2 rim ends interior-flavored", shareOf(dRim, INTERIOR_SET, N) > shareOf(dThree, INTERIOR_SET, N) + 0.1, `${shareOf(dRim, INTERIOR_SET, N).toFixed(2)}`);

  // G/H. Assist delivery + no-starvation + determinism.
  const asst = samplePlans(base, { assist: true, shot: { isThree: true, isRim: false, isTwo: false } }, 60);
  check("G1 assisted possessions end with the genuine assist pass", asst.every((p) => {
    const lastPass = p.items.filter((b) => b.pass).map((b) => b.pass).pop();
    return lastPass && lastPass.from === base[0].id && lastPass.to === p.plan.shooterId;
  }), "genuine final pass present");
  const det1 = samplePlans(base, {}, 40).map((p) => p.plan.families.join("+"));
  const det2 = samplePlans(base, {}, 40).map((p) => p.plan.families.join("+"));
  check("G2 deterministic: same inputs, same plans", det1.join(";") === det2.join(";"), "");
  const big = samplePlans(base, {}, 600);
  const dBig = distOf(big);
  const compatEligible = FAMILIES.filter((f) => (dBig[f] | 0) > 0);
  check("H1 broad coverage (>=18 primaries over 600)", compatEligible.length >= 18, `got=${compatEligible.length}`);
  check("H2 no single family dominates (>40%)", Math.max(...Object.values(dBig)) / 600 <= 0.4, `max=${Math.max(...Object.values(dBig))}`);

  // J. Speed compression.
  const fast = samplePlans(base, { speed: 4 }, 60);
  check("J1 at 4x tails stay short (<=4 beats)", fast.every((p) => p.items.length <= 4), `max=${Math.max(...fast.map((p) => p.items.length))}`);

  const passed = checks.filter((c) => c.ok).length;
  console.log(`[phase12.1] ${passed}/${checks.length} green`);
  for (const c of checks.filter((c) => !c.ok)) console.log(`[phase12.1] FAIL ${c.name} ${c.detail}`);
  return { passed, total: checks.length, checks };
}
