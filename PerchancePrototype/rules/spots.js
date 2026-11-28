/* Phase 12.2 — normalized restart geometry + throw-in engine.
   Rulebook: 2026-27 Official NBA Playing Rules, Rule 6 Sec I(e)-(k),
   Rule 8, Rule 10 penalties, Rule 12 penalties.
   Court artwork is irrelevant: every spot is logical 0..1 in canonical
   attack-left coordinates (same convention as zones.js). Callers mirror with
   zonePos-style logic. Custom courts stay drop-in compatible.

   Throw-in descriptor (conceptual):
     { reason, team, spot, side, frontcourt, context, privileges, rule }
   - reason: made-basket | stoppage | violation:<kind> | foul:<kind> | timeout
   - spot: normalized {x,y} + named zone for tests/debug
   - privileges: { runBaseline, passToTeammateOOB, toBackcourt } per Rule 8/6.
*/

// Logical spots (canonical attack-left; team attacking LEFT shoots LEFT rim).
// Values extend the zones.js table without duplicating it.
export const SPOTS = Object.freeze({
  CENTER: { x: 0.5, y: 0.5 },
  CENTER_JUMP_A: { x: 0.47, y: 0.5 },   // jumper, basket-near half
  CENTER_JUMP_B: { x: 0.53, y: 0.5 },
  FT_LINE: { x: 0.17, y: 0.475 },
  // Lane slots: opponents nearest endline, teammates next adjacent (Rule 9 I(d)).
  LANE_OPP_NEAR_L: { x: 0.095, y: 0.56 },
  LANE_OPP_NEAR_R: { x: 0.095, y: 0.44 },
  LANE_MATE_NEXT_L: { x: 0.115, y: 0.60 },
  LANE_MATE_NEXT_R: { x: 0.115, y: 0.40 },
  LANE_THIRD_L: { x: 0.135, y: 0.63 },
  LANE_THIRD_R: { x: 0.135, y: 0.37 },
  NON_LANE_ABOVE: { x: 0.34, y: 0.5 },  // non-lane players behind arc (approx)
  // Sideline at FT-line extended (Rule 6 I(e),(g) restarts).
  SIDELINE_FT_EXT_UP: { x: 0.5, y: 0.97 },
  SIDELINE_FT_EXT_DOWN: { x: 0.5, y: 0.03 },
  // Baseline outside the 3-sec area extended (Rule 6 I(f)).
  BASELINE_OUT_LEFT: { x: 0.035, y: 0.78 },
  BASELINE_OUT_RIGHT: { x: 0.035, y: 0.22 },
  // Midcourt (Rule 6 I(k), Rule 10 VIII/IX penalties).
  MIDCOURT_UP: { x: 0.5, y: 0.97 },
  MIDCOURT_DOWN: { x: 0.5, y: 0.03 },
  // 28-foot hash frontcourt advance spot (Rule 5 VI(g)).
  HASH28_FRONT_UP: { x: 0.62, y: 0.86 },
  HASH28_FRONT_DOWN: { x: 0.62, y: 0.14 },
  // Endline inbound after scores / period starts (Rule 6 I(c), Rule 8 III(c)).
  ENDLINE: { x: 0.972, y: 0.5 },
  ENDLINE_MEET: { x: 0.87, y: 0.5 },
});

export function mirrorSpot(p, attackLeft) {
  if (attackLeft) return { ...p };
  return { x: 1 - p.x, y: p.y };
}

// Rule 6 I(e): sideline at FT-line extended restarts.
const FT_EXTENDED = new Set([
  "offensive-three-seconds", "enter-from-below", "illegal-assist",
  "punching-foul", "ft-violation-offense", "flagrant-1", "flagrant-2",
  "defensive-three-seconds", "jump-violation", "behind-backboard",
  "offensive-goaltending", "horizontal-support", "loose-foul-inside",
  "five-second-backdown", "defensive-foul-no-penalty", "offensive-foul",
  "double-foul-possession",
]);
// Rule 6 I(f): baseline outside 3-sec extended restarts.
const BASELINE = new Set([
  "oob-baseline", "vertical-support", "defensive-goaltending",
  "throw-in-violation-baseline",
]);
// Rule 6 I(g): sideline no nearer than FT extended restarts.
const SIDELINE = new Set([
  "traveling", "dribble-violation", "kicked-ball", "elbows",
  "shot-clock-violation", "screen-oob", "player-oob",
]);

export function spotForThrowIn({ reason, attackLeft = true, sideHint = "up" }) {
  const up = sideHint !== "down";
  let name = "SIDELINE_FT_EXT_UP";
  let rule = "Rule 6, Sec I(g)";
  if (reason === "made-basket" || reason === "period-start") {
    name = "ENDLINE"; rule = "Rule 8, Sec III(c) / Rule 6, Sec I(c)";
  } else if (reason === "timeout-live-ball") {
    name = up ? "SIDELINE_FT_EXT_UP" : "SIDELINE_FT_EXT_DOWN";
    rule = "Rule 6, Sec I(j)";
  } else if (reason === "advance-hash") {
    name = up ? "HASH28_FRONT_UP" : "HASH28_FRONT_DOWN";
    rule = "Rule 5, Sec VI(g)";
  } else if (reason === "backcourt-violation" || reason === "eight-second") {
    name = up ? "MIDCOURT_UP" : "MIDCOURT_DOWN";
    rule = "Rule 10, Sec VIII/IX (midcourt)";
  } else if (FT_EXTENDED.has(reason)) {
    name = up ? "SIDELINE_FT_EXT_UP" : "SIDELINE_FT_EXT_DOWN";
    rule = "Rule 6, Sec I(e)";
  } else if (BASELINE.has(reason)) {
    // pick nearest baseline side by hint
    name = up ? "BASELINE_OUT_LEFT" : "BASELINE_OUT_RIGHT";
    rule = "Rule 6, Sec I(f)";
  } else if (SIDELINE.has(reason)) {
    name = up ? "SIDELINE_FT_EXT_UP" : "SIDELINE_FT_EXT_DOWN";
    rule = "Rule 6, Sec I(g)";
  } else if (reason === "oob-sideline") {
    name = up ? "SIDELINE_FT_EXT_UP" : "SIDELINE_FT_EXT_DOWN";
    rule = "Rule 6, Sec I(i) (at the spot; side nearest)";
  }
  const spot = mirrorSpot(SPOTS[name], attackLeft);
  return { name, spot, rule, attackLeft };
}

// Full restart descriptor the rules engine hands to the visualization.
export function describeThrowIn({ reason, team, attackLeft, frontcourt = true, context = "", clockNote = "" }) {
  const s = spotForThrowIn({ reason, attackLeft });
  const privileges = {
    // Rule 6 I(c) + Rule 8 III(c): after a score / to start a period the
    // thrower may run the endline or pass to a teammate also OOB.
    runBaseline: reason === "made-basket" || reason === "period-start",
    passToTeammateOOB: reason === "made-basket" || reason === "period-start",
    // Rule 8 III(e) exception: last-2-min frontcourt throw-in may go anywhere.
    toBackcourt: reason === "advance-hash",
  };
  return {
    reason, team, spot: s.spot, spotName: s.name, rule: s.rule,
    side: s.attackLeft ? "attack-left" : "attack-right",
    frontcourt, context, privileges, clockNote,
    ballStatus: "DEAD",
  };
}

// Free-throw lane layout (Rule 9 I(d)-(e)): shooter + lane slots + others.
// Returns normalized positions for the 10 floor players + shooter.
export function lanePositions(attackLeft, { lastShotDead = false } = {}) {
  const m = (p) => mirrorSpot(p, attackLeft);
  if (lastShotDead) {
    // No lane lineup; everyone behind the arc above FT extended.
    return {
      shooter: m(SPOTS.FT_LINE),
      lane: [],
      others: "behind-arc",
      rule: "Rule 9, Sec I(e)",
    };
  }
  return {
    shooter: m(SPOTS.FT_LINE),
    lane: [
      { slot: "OPP-NEAR-1", pos: m(SPOTS.LANE_OPP_NEAR_L) },
      { slot: "OPP-NEAR-2", pos: m(SPOTS.LANE_OPP_NEAR_R) },
      { slot: "MATE-NEXT-1", pos: m(SPOTS.LANE_MATE_NEXT_L) },
      { slot: "MATE-NEXT-2", pos: m(SPOTS.LANE_MATE_NEXT_R) },
      { slot: "THIRD-1", pos: m(SPOTS.LANE_THIRD_L) },
      { slot: "THIRD-2", pos: m(SPOTS.LANE_THIRD_R) },
    ],
    others: m(SPOTS.NON_LANE_ABOVE),
    rule: "Rule 9, Sec I(d)",
  };
}
