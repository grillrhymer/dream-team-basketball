/* Phase 12.2 — foul system: classification, team fouls/penalty, player fouls.
   Rulebook: 2026-27 Official NBA Playing Rules.
   - Personal foul families (Rule 12B I-XI): shooting, non-shooting defensive,
     offensive, loose-ball, double, flagrant-1/2, punching, away-from-play,
     clear-path, transition-take. Technicals live in Rule 12A (see flow.js).
   - Team fouls / penalty (Rule 12B V(a)): max 4 common team fouls per
     regulation period without penalty (OT: 3). Excess -> 1 FT + penalty FT.
     First 4 (-> sideline, Rule 12B V(a)(1)); OT first 3 (-> sideline (2)).
     Last-two-minutes grace (V(a)(3)): if quota unmet in first 10 min reg /
     first 3 min OT, one team foul in last 2 min is without penalty.
     Flagrant/punching/away/clear-path/transition-take carry own penalties
     and count in the team total (V(a)(5)). Successful-FG personal foul with
     1 FT awarded gets no extra FT even if penalty (V(a)(6)).
   - Offensive non-flagrant/punching (Rule 12B VII(a)): personal to offender,
     NO team foul, no points, ball sideline nearest (no nearer FT extended).
   - Loose-ball (VIII): team+personal; no penalty -> sideline; penalty ->
     1+penalty FT. Defensive loose + made FG -> 1 FT (3/4-pt play, no
     possession to scoring team). Punched through the sim as metadata.
   - Double (VI): no FTs; personals count, team totals don't; possession
     retains sideline (24 backcourt / same-or-14 frontcourt); neither ->
     center jump; successful score -> baseline as after score.
   - Player fouls: 6 personal fouls disqualify (Rule 3; replacement 30s per
     Rule 5 II(e)). Engine has no substitution system in watch scope, so the
     rules layer detects + safely handles (fouls stop accumulating effect,
     condition flagged) and documents the dependency instead of building a
     giant substitution system (per spec 12.2M).

   Pure state helpers. No DOM, no RNG.
*/

// Foul families the engine can honestly emit today. Anything else is
// classified NOT-YET-GENERATED and covered only by synthetic tests.
export const FOUL_FAMILIES = Object.freeze([
  "shooting",        // defensive personal, shooter in act -> 2/3 FTs
  "and-one",         // made FG + defensive personal -> 1 FT
  "offensive",       // offensive personal (charge etc.) -> turnover, sideline
  "loose-defensive", // loose-ball foul by defense (synthetic/test path)
  "loose-offensive", // loose-ball foul by offense (synthetic/test path)
  "double",          // double personal (synthetic/test path)
  "flagrant-1",      // (synthetic/test path; carries own penalty)
  "flagrant-2",      // (synthetic/test path; ejection in real NBA)
  "technical",       // Rule 12A (synthetic/test path + excessive timeout)
]);

export function newFoulState() {
  return {
    // per-team per-period common-foul counts (index = period 0..3, OT array)
    team: {},        // abbr -> { reg: [0,0,0,0], ot: [] }
    disqualified: {},// pid -> true (safe-handled, sub system deferred)
  };
}

function entryFor(st, abbr) {
  if (!st.team[abbr]) st.team[abbr] = { reg: [0, 0, 0, 0], ot: [] };
  return st.team[abbr];
}

// Record a common team foul (defensive-caused). Offensive non-flagrant fouls
// do NOT count (Rule 12B VII(a)(3)). Double fouls do NOT count (VI(b)).
export function recordTeamFoul(st, abbr, q, isOT, kind) {
  if (kind === "offensive" || kind === "double") return { counted: false };
  const e = entryFor(st, abbr);
  if (isOT) {
    const i = Math.max(0, q);
    e.ot[i] = (e.ot[i] || 0) + 1;
    return { counted: true, count: e.ot[i] };
  }
  e.reg[Math.min(3, Math.max(0, q))] ++;
  return { counted: true, count: e.reg[Math.min(3, Math.max(0, q))] };
}

export function teamFoulCount(st, abbr, q, isOT) {
  const e = st.team[abbr];
  if (!e) return 0;
  if (isOT) return e.ot[Math.max(0, q)] || 0;
  return e.reg[Math.min(3, Math.max(0, q))] || 0;
}

// Penalty query (Rule 12B V(a)). `quotaUnmetGrace` = whether the team had not
// yet met quota before the last 2 min (caller tracks via clock history;
// simplified: if current count < quota-? the grace still has room).
export function penaltyApplies(st, abbr, q, isOT, { clock = 999, quotaRoom = true } = {}) {
  const quota = isOT ? 3 : 4;
  const count = teamFoulCount(st, abbr, q, isOT);
  if (count < quota) {
    // Last-two-minutes grace (V(a)(3)): one foul in last 2 min without
    // penalty when quota was unmet earlier. Implemented as: if we are in the
    // last 2 min and grace room remains, this next foul is still free.
    if (clock <= 120 && quotaRoom && count === quota - 1) {
      return { penalty: false, reason: "last-two-minute-grace", count };
    }
    return { penalty: false, reason: "below-quota", count };
  }
  return { penalty: true, reason: isOT ? "over-3-ot" : "over-4-reg", count };
}

// Consequence descriptor for a foul (rules layer decides; sim/visualize act).
export function foulConsequence({ family, shootingMade, inPenalty, pointsOnPlay = 0 }) {
  switch (family) {
    case "shooting":
      return { freeThrows: shootingMade ? 0 : pointsOnPlay, possessionAfter: "as-play-dictates",
        rule: "Rule 12B, Sec I PENALTIES (4); V(a)(6) caps the and-one at 1 FT" };
    case "and-one":
      return { freeThrows: 1, possessionAfter: "throw-in-if-made-else-live",
        rule: "Rule 12B, Sec I PENALTIES (3); V(a)(6); max 3/4 pts (V(b)-(c))" };
    case "offensive":
      return { freeThrows: 0, possessionAfter: "opponent-sideline-ft-extended",
        teamFoul: false, rule: "Rule 12B, Sec VII(a)" };
    case "loose-defensive":
      return inPenalty
        ? { freeThrows: "1-plus-penalty", possessionAfter: "as-ft-dictates", teamFoul: true, rule: "Rule 12B, Sec VIII(a)(4)" }
        : { freeThrows: 0, possessionAfter: "offended-sideline-nearest", teamFoul: true, rule: "Rule 12B, Sec VIII(a)(3)" };
    case "loose-offensive":
      return { freeThrows: 0, possessionAfter: "offended-sideline-nearest", teamFoul: true, rule: "Rule 12B, Sec VIII(a)" };
    case "double":
      return { freeThrows: 0, possessionAfter: "possession-retains-or-center-jump", teamFoul: false, rule: "Rule 12B, Sec VI" };
    case "flagrant-1":
    case "flagrant-2":
    case "punching":
      return { freeThrows: 2, possessionAfter: "offended-ft-extended", teamFoul: true, rule: "Rule 12B, Sec IV / IX" };
    case "technical":
      return { freeThrows: 1, possessionAfter: "possession-retains-point-of-interruption", teamFoul: false, rule: "Rule 12A, Sec V" };
    default:
      return { freeThrows: 0, possessionAfter: "point-of-interruption", teamFoul: false, rule: "unknown family" };
  }
}

// Player-foul tracking: 6 disqualify. Safe handling without a sub system:
// mark disqualified, stop on-court effect escalation (engine already scales
// usage down at 4+ via usable(); we flag at 6 and report the dependency).
export function recordPlayerFoul(st, player) {
  player.pf = (player.pf || 0) + 1;
  if (player.pf >= 6 && !st.disqualified[player.id]) {
    st.disqualified[player.id] = true;
    return { disqualified: true, note: "6th personal — rotation/substitution system deferred; sim keeps player with reduced usage (dependency documented)" };
  }
  return { disqualified: !!st.disqualified[player.id] };
}
