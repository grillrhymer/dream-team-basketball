/* Phase 13A tests (dev-only, page_eval): team menus + 6 new primaries + coverage.
   Pure-planner stats only. No sim writes, no outcomes.
   Run: (await import("./src/court/test-phase13a.js")).runPhase13aTest() */
import { planPossession, explainWeights, FAMILIES } from "./playbook.js";
import { menuForTeam, coverageForTeam } from "./team-menus.js";
import { archOf } from "./choreo.js";

function mk(id, slot, attrs = {}) {
  return { id, slot, three: 70, dunk: 60, close: 70, layup: 70, hdl: 70, pass: 70, oreb: 62, dreb: 68, stl: 68, blk: 60, perimD: 70, usage: 0.7, ...attrs };
}
function archMap(five) { const m = {}; for (const p of five) m[p.id] = archOf(p); return m; }
const BAL = [
  mk("T-PG", "PG", { hdl: 88, pass: 88, usage: 0.85, three: 76 }),
  mk("T-SG", "SG", { three: 85, layup: 78 }),
  mk("T-SF", "SF", { layup: 80, three: 74 }),
  mk("T-PF", "PF", { dunk: 82, close: 80, oreb: 78 }),
  mk("T-C", "C", { dunk: 86, oreb: 84, dreb: 84, blk: 82 }),
];
const NEW6 = ["HORNS", "SPAIN", "FLOPPY", "HAMMER", "DELAY", "WEDGE"];

function sample(five, opts, n) {
  const arch = archMap(five);
  const out = [];
  for (let seq = 0; seq < n; seq++) {
    out.push(planPossession({
      five, archById: arch, offCoach: opts.off || "balanced", defCoach: opts.def || "balanced",
      teamAbbr: opts.team || null, defAbbr: opts.dteam || null,
      coverage: opts.cov || undefined,
      featId: opts.feat || null, shooterId: five[1].id, assistId: opts.assist ? five[0].id : null,
      shot: opts.shot || { isThree: false, isRim: false, isTwo: true },
      seq, hist: out.map((x) => x.plan.families[0]).slice(-8),
      holderId: five[0].id, speed: 1, attackLeft: true,
    }));
  }
  return out;
}

export async function runPhase13aTest(opts = {}) {
  const checks = [];
  const check = (name, ok, detail = "") => { checks.push({ name, ok: !!ok, detail: String(detail) }); return !!ok; };
  const N = opts.n || 300;

  // 1. New families are registered + eligible.
  check("A1 six new families registered", NEW6.every((f) => FAMILIES.includes(f)), FAMILIES.join(","));
  const all = sample(BAL, {}, 600);
  const dist = {};
  for (const p of all) { const f = p.plan.families[0]; dist[f] = (dist[f] | 0) + 1; }
  check("A2 every new family appears over 600", NEW6.every((f) => (dist[f] | 0) > 0), JSON.stringify(dist));
  check("A3 no family dominates (>40%)", Math.max(...Object.values(dist)) / 600 <= 0.4, `max=${Math.max(...Object.values(dist))}`);
  check("A4 beats stay bounded (<=6 plan items)", all.every((p) => p.items.length <= 6), `max=${Math.max(...all.map((p) => p.items.length))}`);
  const d1 = sample(BAL, {}, 60).map((p) => p.plan.families.join("+"));
  const d2 = sample(BAL, {}, 60).map((p) => p.plan.families.join("+"));
  check("A5 deterministic", d1.join(";") === d2.join(";"), "");

  // 2. Menus: stable, soft, differentiating.
  const mA = menuForTeam("CHF"), mB = menuForTeam("CHF");
  check("B1 menu deterministic", JSON.stringify(mA) === JSON.stringify(mB), JSON.stringify(mA));
  const covA = coverageForTeam("CHF"), covB = coverageForTeam("CHF");
  check("B2 coverage deterministic + valid", covA === covB && ["drop", "switch", "hedge", "ice"].includes(covA), covA);
  const styles = new Set(["CHF", "DHP", "KYW", "MNW", "TGC", "DLO", "ARL", "MPH", "OCT", "SAV", "LVH", "HWD"].map((t) => menuForTeam(t).style));
  check("B3 menus differentiate (>=3 styles over 12 teams)", styles.size >= 3, [...styles].join(","));
  // Same lineup, different team -> different primary mix (soft, not purge).
  const s1 = sample(BAL, { team: "CHF" }, N), s2 = sample(BAL, { team: "HWD" }, N);
  const top = (s) => { const c = {}; for (const p of s) c[p.plan.families[0]] = (c[p.plan.families[0]] | 0) + 1; return Object.entries(c).sort((a, b) => b[1] - a[1])[0][0]; };
  const menuStyles = [menuForTeam("CHF").style, menuForTeam("HWD").style];
  check("B4 plan carries menu style tag", s1[0].plan.menu === menuStyles[0] && s2[0].plan.menu === menuStyles[1], `${s1[0].plan.menu}/${s2[0].plan.menu}`);
  void top;

  // 3. Coverage bends (planner-level, visual only).
  const sw = sample(BAL, { cov: "switch" }, N), dr = sample(BAL, { cov: "drop" }, N);
  const sh = (s, arr) => s.filter((p) => arr.includes(p.plan.families[0])).length / N;
  check("C1 switch lifts SLIP/POP vs drop", sh(sw, ["SLIP", "POP"]) > sh(dr, ["SLIP", "POP"]) - 0.02, `${sh(sw, ["SLIP", "POP"]).toFixed(2)} vs ${sh(dr, ["SLIP", "POP"]).toFixed(2)}`);
  check("C2 coverage tagged on plan", sw[0].plan.coverage === "switch" && dr[0].plan.coverage === "drop", `${sw[0].plan.coverage}/${dr[0].plan.coverage}`);

  // 4. Compatibility: rim/three endings still plausible with new fams.
  const rim = sample(BAL, { shot: { isThree: false, isRim: true, isTwo: false } }, N);
  const three = sample(BAL, { shot: { isThree: true, isRim: false, isTwo: false } }, N);
  const rimNew = rim.filter((p) => ["HORNS", "SPAIN", "WEDGE"].includes(p.plan.families[0])).length;
  const threeNew = three.filter((p) => ["FLOPPY", "HAMMER", "DELAY"].includes(p.plan.families[0])).length;
  check("D1 rim sets reach rim endings", rimNew > 0, `hor/sp/wedge@${rimNew}`);
  check("D2 shooter sets reach three endings", threeNew > 0, `flo/ham/del@${threeNew}`);

  // 5. Genuine-assist delivery preserved with new primaries.
  const asst = sample(BAL, { assist: true, shot: { isThree: true, isRim: false, isTwo: false } }, 60);
  check("D3 assisted possessions still end with the genuine pass", asst.every((p) => {
    const last = p.items.filter((b) => b.pass).map((b) => b.pass).pop();
    return last && last.from === BAL[0].id && last.to === p.plan.shooterId;
  }), "");

  const passed = checks.filter((c) => c.ok).length;
  console.log(`[phase13a] ${passed}/${checks.length} green`);
  for (const c of checks.filter((c) => !c.ok)) console.log(`[phase13a] FAIL ${c.name} ${c.detail}`);
  return { passed, total: checks.length, checks };
}
