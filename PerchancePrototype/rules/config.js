/* Phase 12.2 — rules configuration.
   Separates RULE LOGIC (verified NBA procedure) from GAME CONFIGURATION
   (shortened presentation lengths the game supports).

   Rulebook: 2026-27 Official NBA Playing Rules.
   - Rule 5, Sec II(a)-(d): 12-min regulation periods, 5-min OT, 15-min halftime,
     2:30 between periods/before OT (local).
   - Rule 5, Sec VI(a)-(b): 7 timeouts/regulation, max 4 in 4th, max 2 after the
     later of 3:00 4th / 2nd mandatory; 2 per OT. Mandatory 2 per period.
   - Rule 12B, Sec V(a): 4 team fouls/regulation period without penalty
     (OT: 3), plus the last-two-minutes grace quota rule.

   Deliberate deviations (game config, NOT rule changes):
   - SHORT preset uses user-selected quarter lengths (8-min default watch,
     12-min full season) and 2-min OT with capped possessions for watchability.
     All logical procedures (spots, resets, penalty thresholds, tip/period
     mechanics) stay identical; only durations/counts scale.
   - OT capped at 3 extra periods then a forced winner (virtually impossible
     path; prevents an infinite watch session). Regulation NBA play continues
     until a winner; the game documents this cap as presentation bounds.
*/

export const NBA_AUTHENTIC = Object.freeze({
  label: "NBA-authentic",
  regMinutes: 12,
  otMinutes: 5,
  halftimeMin: 15,
  periodBreakSec: 150,
  timeoutsReg: 7,
  timeoutsOT: 2,
  maxFourth: 4,
  maxLateFourth: 2,
  teamFoulsReg: 4,
  teamFoulsOT: 3,
  shotClock: 24,
  shotClockOREB: 14,
  disqualifyAt: 6,
});

export const SHORT_GAME = Object.freeze({
  label: "short-game",
  regMinutes: 8,   // default watch length; season uses 12 via engine opts
  otMinutes: 2,
  halftimeMin: 2,  // presentation beat only; lifecycle state is what matters
  periodBreakSec: 8,
  timeoutsReg: 7,  // same logical allowances as authentic
  timeoutsOT: 2,
  maxFourth: 4,
  maxLateFourth: 2,
  teamFoulsReg: 4, // same penalty thresholds as authentic
  teamFoulsOT: 3,
  shotClock: 24,
  shotClockOREB: 14,
  disqualifyAt: 6,
});

export function configFor(minutes) {
  // Short-game preset keyed off the engine's minutes option; thresholds stay
  // NBA-authentic. Only durations scale.
  if (minutes >= 12) return { ...SHORT_GAME, label: "short-game-48", regMinutes: minutes };
  return { ...SHORT_GAME, regMinutes: minutes || 8 };
}
