/* CourtZoneManager (Phase 2) — centralized logical zones.
   Every zone is defined ONCE in canonical attack-left coordinates
   (Team A basket at the LEFT rim, +x toward the opposite basket).
   Attacking right? Resolve the same name, then mirrorX() it — never
   maintain two copies (§3). Values are normalized 0..1 (§4), tuned
   against src/court/court.jpg (rim at 0.032, arc apex ≈ 0.285). */

export const ZONES = {
  // Backcourt (own half when attacking left)
  BACK_LEFT: { x: 0.62, y: 0.75 },
  BACK_CENTER: { x: 0.7, y: 0.5 },
  BACK_RIGHT: { x: 0.62, y: 0.25 },
  // Perimeter
  LEFT_CORNER: { x: 0.045, y: 0.86 },
  LEFT_WING: { x: 0.17, y: 0.72 },
  LEFT_SLOT: { x: 0.26, y: 0.62 },
  TOP: { x: 0.3, y: 0.5 },
  RIGHT_SLOT: { x: 0.26, y: 0.38 },
  RIGHT_WING: { x: 0.17, y: 0.28 },
  RIGHT_CORNER: { x: 0.045, y: 0.14 },
  // Midrange
  LEFT_BASELINE: { x: 0.1, y: 0.8 },
  LEFT_MID: { x: 0.17, y: 0.63 },
  LEFT_ELBOW: { x: 0.185, y: 0.565 },
  RIGHT_ELBOW: { x: 0.185, y: 0.435 },
  RIGHT_MID: { x: 0.17, y: 0.37 },
  RIGHT_BASELINE: { x: 0.1, y: 0.2 },
  // Interior
  LEFT_LOW_POST: { x: 0.075, y: 0.615 },
  RIGHT_LOW_POST: { x: 0.075, y: 0.385 },
  HIGH_POST: { x: 0.135, y: 0.5 },
  // Phase 7: the free-throw stripe (presentation spot for FREE_THROW).
  FT_LINE: { x: 0.17, y: 0.475 },
  PAINT: { x: 0.07, y: 0.5 },
  LEFT_DUNKER: { x: 0.05, y: 0.67 },
  RIGHT_DUNKER: { x: 0.05, y: 0.33 },
  RIM: { x: 0.032, y: 0.467 },
  // Phase 12.2: normalized restart geometry (logical court coords, mirrored
  // by zonePos — no decorative-image pixels, custom courts stay compatible).
  CENTER: { x: 0.5, y: 0.5 },
  CENTER_JUMP_A: { x: 0.47, y: 0.5 },
  CENTER_JUMP_B: { x: 0.53, y: 0.5 },
  LANE_OPP_NEAR_L: { x: 0.095, y: 0.56 },
  LANE_OPP_NEAR_R: { x: 0.095, y: 0.44 },
  LANE_MATE_NEXT_L: { x: 0.115, y: 0.60 },
  LANE_MATE_NEXT_R: { x: 0.115, y: 0.40 },
  LANE_THIRD_L: { x: 0.135, y: 0.63 },
  LANE_THIRD_R: { x: 0.135, y: 0.37 },
  SIDELINE_FT_EXT_UP: { x: 0.5, y: 0.97 },
  SIDELINE_FT_EXT_DOWN: { x: 0.5, y: 0.03 },
  BASELINE_OUT_LEFT: { x: 0.035, y: 0.78 },
  BASELINE_OUT_RIGHT: { x: 0.035, y: 0.22 },
  MIDCOURT_UP: { x: 0.5, y: 0.97 },
  MIDCOURT_DOWN: { x: 0.5, y: 0.03 },
  HASH28_FRONT_UP: { x: 0.62, y: 0.86 },
  HASH28_FRONT_DOWN: { x: 0.62, y: 0.14 },
};

// Phase 12: dead-ball inbound geometry. A team inbounds from behind the
// baseline where the previous score happened — the OPPOSITE end from the
// basket it will attack. Canonical attack-left: the team attacking LEFT
// shoots at the left rim, so it inbounds from the RIGHT baseline.
// zonePos(..., attackLeft) + mirrorX resolve the other direction.
export const INBOUND_SPOTS = {
  // inbounder stands just behind the baseline under the basket
  INBOUND: { x: 0.972, y: 0.5 },
  // designated receiver comes to meet the ball
  INBOUND_MEET: { x: 0.87, y: 0.5 },
  // outlet safety valve on the same side
  INBOUND_OUTLET: { x: 0.84, y: 0.68 },
};

// Resolve an inbound spot for an attack direction (mirrors like zonePos).
export function inboundSpot(name, attackLeft = true) {
  const z = INBOUND_SPOTS[name];
  if (!z) return { x: 0.5, y: 0.5 };
  const p = { x: z.x, y: z.y };
  return attackLeft ? p : { x: 1 - p.x, y: p.y };
}

// Default half-court spots per lineup slot (§6, generic — attributes
// modulate this in later phases, never hardcoded player names).
export const SLOT_ZONES = {
  PG: "TOP",
  SG: "RIGHT_WING",
  SF: "LEFT_WING",
  PF: "LEFT_ELBOW",
  C: "RIGHT_LOW_POST",
};

// Resolve a zone name to normalized coords for an attack direction.
export function zonePos(name, attackLeft = true) {
  const z = ZONES[name];
  if (!z) return { x: 0.5, y: 0.5 }; // §38: unknown zone degrades, never crashes
  const p = { x: z.x, y: z.y };
  return attackLeft ? p : { x: 1 - p.x, y: p.y };
}
