/* Phase 12.2 — authoritative clocks.
   Rulebook: 2026-27 Official NBA Playing Rules.
   - GAME CLOCK: Rule 5 Sec II (durations), Sec III (end of period w/ in-flight
     + whistle-before-0 + foul-in-act-of-shooting exceptions), Sec V (stops on
     whistle; last-minute stop on made FG in Q1-Q3; last-two-minute stop on
     made FG in Q4/OT), Sec VIII (time-in: FT-miss touched / throw-in touched /
     jump-ball tapped restarts it).
     The RULES layer decides RUNNING vs STOPPED. The choreography layer never
     does: animation duration MUST NOT define clock consumption. Engine burn
     per possession (pace-shaped) is game logic, preserved verbatim.
   - SHOT CLOCK: Rule 7. Starts 24 (I), starts on new possession / throw-in
     touch / jump-or-missed-FT possession (II a-c), must leave hand + hit rim
     (II d), possession definition/end (II e-f), defensive touch w/o possession
     continues it (II g), defensive last-touch OOB stops it w/ unexpired time
     (II h), <=24s left in period it does not function except 14s resets (II i),
     reads-0-and-dead rules (II l), violation restart sideline >= FT extended
     (III), reset table (IV): 24 on change/backcourt-inbound/non-defensive jump/
     flagrant+punching; 14 on OREB/loose-foul-frontcourt/retain-after-OOB;
     same-or-14 on defensive personal-frontcourt/def-3s/def-tech/kick-front/
     infection/retained-jump-frontcourt; never on defensive-last-touch-OOB,
     offensive tech/delay, retoss, suspension, airball, defensive-held jump.

   Pure functions + tiny state holder. No DOM, no RNG, no sim writes beyond
   the state object handed in (which the engine owns).
*/

export const GAME_RUNNING = "RUNNING";
export const GAME_STOPPED = "STOPPED";

// Pace-shaped game-clock burn per live possession. Ranges preserved verbatim
// from the Phase 11 engine (behavior-neutral move into the rules layer).
export function burnForPace(pace, rand) {
  const r = typeof rand === "function" ? rand : Math.random;
  const span = (a, b) => a + r() * (b - a);
  if (pace === "fast") return span(7, 13);
  if (pace === "slow") return span(15, 23);
  return span(11, 19);
}

// Should the game clock run right now? Explicit query so no file scatters
// `if (clock < 120)` checks. Rules: runs only while the ball is live.
// (Rule 5 V: any whistle stops it; Rule 5 VIII: restarts on touch/tap.)
export function shouldGameClockRun(ballLive) {
  return ballLive === "LIVE";
}

// End-of-period legality (Rule 5 III). Returns { over, reason }.
// - clock<=0 with no pending event -> over.
// - shot in flight (caller passes inFlight=true while a shot resolves) -> not
//   over until made/missed/touched.
// - whistle before :00 (caller passes whistleBeforeZero) -> not over, time is
//   added back (caller restores a small clock).
// - foul in the act of shooting (pendingFT>0) -> period ends only after the
//   penalty is administered (not over yet).
export function isPeriodLegallyOver({ clock, inFlight, whistleBeforeZero, pendingFT }) {
  if (pendingFT > 0) return { over: false, reason: "pending-free-throws" };
  if (inFlight) return { over: false, reason: "shot-in-flight" };
  if (whistleBeforeZero) return { over: false, reason: "whistle-before-zero" };
  if (clock <= 0) return { over: true, reason: "time-expired" };
  return { over: false, reason: "time-remaining" };
}

// Last-two-minute context (Rule 5 II(f): 2:00 or less in the period).
// Centralized so no file scatters magic clock comparisons.
export function isLatePeriodContext(clock) {
  return clock <= 120;
}

// ---- shot clock ----
export function newShotClock(cfg) {
  return {
    remaining: cfg.shotClock || 24,
    running: false,
    lastReset: 24,
    lastReason: "new-possession",
  };
}

// Reset value query (Rule 7 IV). Returns { value, reason }.
export function shotClockResetFor(event, cfg) {
  const F24 = cfg.shotClock || 24, F14 = cfg.shotClockOREB || 14;
  switch (event) {
    case "change-of-possession":
    case "personal-foul-backcourt":
    case "violation-backcourt":
    case "jump-not-defensive-held":
    case "flagrant":
    case "punching":
      return { value: F24, reason: event };
    case "offensive-rebound":
    case "loose-foul-frontcourt":
    case "retain-after-oob":
      return { value: F14, reason: event };
    case "defensive-personal-frontcourt":
    case "defensive-three-seconds":
    case "defensive-tech":
    case "kicked-frontcourt":
    case "infection-control":
    case "retained-jump-frontcourt":
      return { value: "same-or-14", reason: event }; // caller: max(remaining,14)
    case "defensive-last-touch-oob":
    case "offensive-tech":
    case "retoss":
    case "suspension":
    case "airball":
    case "defensive-held-jump":
      return { value: "never", reason: event }; // clock untouched
    default:
      return { value: F24, reason: "new-possession" };
  }
}

export function applyShotClockReset(sc, event, cfg) {
  const r = shotClockResetFor(event, cfg);
  if (r.value === "never") { sc.lastReason = r.reason; return sc; }
  if (r.value === "same-or-14") {
    sc.remaining = Math.max(sc.remaining, cfg.shotClockOREB || 14);
  } else {
    sc.remaining = r.value;
    sc.lastReset = r.value;
  }
  sc.lastReason = r.reason;
  return sc;
}

// Shot-clock violation check (Rule 7 II(l) + III): reads 0 and ball dead for a
// non-exempt reason -> violation. Exempt dead-ball causes: defensive
// three-second, flopping, kicking/punching by defense?, personal or technical
// foul by the defense (those stop it but don't violate).
export function isShotClockViolation({ remaining, deadReason }) {
  if (remaining > 0) return false;
  const exempt = new Set([
    "defensive-three-seconds", "flopping", "kicked-ball",
    "punched-ball", "personal-foul-defense", "technical-foul-defense",
  ]);
  return !exempt.has(deadReason);
}
