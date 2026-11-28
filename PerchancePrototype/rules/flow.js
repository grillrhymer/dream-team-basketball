/* Phase 12.2 — game-flow state machine, ball status, jump balls, periods,
   timeouts, officiating pipeline, central rule queries.
   Rulebook: 2026-27 Official NBA Playing Rules.
   - Flow states (names follow the spec; mapped onto existing engine phases):
     PRE_GAME, PERIOD_START, JUMP_BALL, LIVE_BALL, DEAD_BALL, THROW_IN_SETUP,
     THROW_IN, FREE_THROW_SETUP, FREE_THROW, TIMEOUT, PERIOD_END, HALFTIME,
     OVERTIME_START, GAME_FINAL. REVIEW omitted (Rule 13/14 out of scope,
     documented in coverage).
   - Ball status (Rule 6 II-IV): LIVE vs DEAD (+ restart context). Visual
     HELD/PASS/SHOT/REBOUND/INBOUND stays in court-viz; never confuse them.
     Live: tossed jump / at-disposal throw-in / at-disposal FT. Alive: tapped
     jump / released throw-in / released FT that remains in play. Dead:
     whistle, non-remaining FT, after made FG/FT until player possession
     OOB, time expired (flight exception).
   - Jump balls (Rule 6 V-VII): center to start game/each OT (+ listed dead
     cases); nearest circle for held balls / dual-OOB / doubt. Restrictions:
     halves, both feet in circle, tap after apex, no catch before touch, max
     two taps; non-jumpers outside until tapped; violation -> ball to opponent.
   - Periods (Rule 5 III-IV, Rule 6 I(a)-(b)): Q ends on time except flight /
     whistle-before-0 / pending-FT; Q2/Q3 start = other team's endline, Q4 =
     first-possession team's endline; OT = center jump, no basket change.
   - Timeouts (Rule 5 VI-VII): 7/2 allowances, 4th-period caps, mandatory
     noted (not simulated), dead-or-control validity, advance option last 2
     min backcourt (28' hash), excessive -> technical + opponent throw-in,
     clock freeze, resumption at interruption (live -> sideline nearest).
   - Officiating pipeline: WHISTLE, VIOLATION, FOUL, DEAD_BALL, THROW_IN,
     FREE_THROW, JUMP_BALL, TIMEOUT, PERIOD_END. Dev-inspectable; players see
     a whistle cue + feed line (no referee characters, per spec).

   Pure logic + engine-state helpers. No DOM. No RNG (callers pass winners).
*/

import { penaltyApplies, foulConsequence } from "./fouls.js";
import { shouldGameClockRun, GAME_RUNNING, GAME_STOPPED } from "./clocks.js";
import { describeThrowIn } from "./spots.js";

export const FLOW = Object.freeze({
  PRE_GAME: "PRE_GAME",
  PERIOD_START: "PERIOD_START",
  JUMP_BALL: "JUMP_BALL",
  LIVE_BALL: "LIVE_BALL",
  DEAD_BALL: "DEAD_BALL",
  THROW_IN_SETUP: "THROW_IN_SETUP",
  THROW_IN: "THROW_IN",
  FREE_THROW_SETUP: "FREE_THROW_SETUP",
  FREE_THROW: "FREE_THROW",
  TIMEOUT: "TIMEOUT",
  PERIOD_END: "PERIOD_END",
  HALFTIME: "HALFTIME",
  OVERTIME_START: "OVERTIME_START",
  GAME_FINAL: "GAME_FINAL",
});

export function newFlowState() {
  return {
    state: FLOW.PRE_GAME,
    ball: "DEAD",          // LIVE | DEAD (Rule 6 II-IV)
    stoppage: null,        // why play stopped: { kind, reason, rule }
    pendingFT: 0,          // free throws awaiting administration
    nextRestart: null,     // { type: throw-in|free-throw|jump-ball, ... }
    period: 0,             // 0..3 reg, OT counted separately
    otCount: 0,
    lastWhistle: null,
    history: [],           // compact transition log (dev)
  };
}

export function transition(fs, to, why) {
  const from = fs.state;
  fs.state = to;
  fs.history.push({ from, to, why: why || "", t: Date.now() });
  if (fs.history.length > 60) fs.history.shift();
  return fs;
}

export function whistle(fs, { kind, reason, rule }) {
  fs.ball = "DEAD";
  fs.lastWhistle = { kind, reason, rule };
  fs.stoppage = { kind, reason, rule };
  transition(fs, FLOW.DEAD_BALL, `${kind}: ${reason}`);
  return { event: "WHISTLE", kind, reason, rule };
}

// Ball-status setters. `live` only when: jump tapped, throw-in released,
// or FT released that remains in play (Rule 6 III). Everything else is DEAD.
export function ballLive(fs) { fs.ball = "LIVE"; fs.stoppage = null; transition(fs, FLOW.LIVE_BALL, "ball alive"); }
export function ballDead(fs, stoppage) { fs.ball = "DEAD"; if (stoppage) fs.stoppage = stoppage; }

// Jump-ball descriptor (visualization acts it out; rules decide all of it).
export function describeJumpBall({ reason, jumpers, center = true, clockNote = "" }) {
  return {
    type: "jump-ball",
    reason,               // game-start | overtime | held-ball | dual-oob | doubt | ...
    jumpers,              // [pidA, pidB] eligible participants
    center,               // center circle vs nearest circle
    restrictions: "halves, both-feet-in, tap-after-apex, no-early-catch, max-two-taps, non-jumpers-outside",
    rule: center ? "Rule 6, Sec V" : "Rule 6, Sec VI",
    clockNote,            // game+shot clock start on legal tap (Rule 5 VIII / Rule 7 II(c))
    ballStatus: "DEAD",   // dead until legally tapped
  };
}

// Period lifecycle helpers (Rule 5 III-IV, Rule 6 I(a)-(b)).
export function periodStarter(firstPossAbbr, A, B, q) {
  // Q1: tip winner. Q2/Q3: the OTHER team (non-first-possession) inbounds at
  // the opponent's endline. Q4: the first-possession team.
  if (q === 0) return firstPossAbbr;
  if (q === 3) return firstPossAbbr;
  return firstPossAbbr === A ? B : A;
}

export function periodLifecycleNote(q, isOT) {
  if (isOT) return { state: FLOW.OVERTIME_START, note: "OT: center jump, no change of baskets (Rule 5 IV)", rule: "Rule 5, Sec IV" };
  if (q === 0) return { state: FLOW.PERIOD_START, note: "Q1: center jump (Rule 6 I(a))", rule: "Rule 6, Sec I(a)" };
  if (q === 2) return { state: FLOW.HALFTIME + "->" + FLOW.PERIOD_START, note: "Halftime state between Q2/Q3 (distinct lifecycle, brief presentation)", rule: "Rule 5, Sec II(c)" };
  return { state: FLOW.PERIOD_START, note: "Quarter start: endline throw-in per Rule 6 I(b)", rule: "Rule 6, Sec I(b)" };
}

// Timeout validity + allowance (Rule 5 VI-VII). `ctx` carries the live state.
export function timeoutRequest({ charged, period, clock, ballLive, inControl, isOT, mandatoryDue = false }) {
  // charged = { total, fourth, lateFourth, ot } per team.
  if (isOT) {
    if (charged.ot >= 2) return { granted: false, reason: "no-OT-timeouts-left", rule: "Rule 5, Sec VI(b)" };
  } else {
    if (charged.total >= 7) return { granted: false, reason: "excessive-timeout", penalty: "technical + opponent throw-in nearest spot", rule: "Rule 5, Sec VI(a),(k)" };
    if (period === 3) {
      if (charged.fourth >= 4) return { granted: false, reason: "fourth-period-cap", rule: "Rule 5, Sec VI(a)" };
      if (clock <= 180 && charged.lateFourth >= 2) return { granted: false, reason: "late-fourth-cap", rule: "Rule 5, Sec VI(a)" };
    }
  }
  if (!(ballLive === false || inControl)) {
    // Rule 5 VI(d): granted only when dead or in control of requester.
    return { granted: false, reason: "not-dead-or-in-control", rule: "Rule 5, Sec VI(d)" };
  }
  void mandatoryDue;
  return { granted: true, reason: "valid-request", rule: "Rule 5, Sec VI(d)" };
}

// Advance option (Rule 5 VI(g)): last-2-min offensive backcourt timeout ->
// choice of 28' hash frontcourt or designated spot. Returns eligibility.
export function advanceEligible({ clock, isOT, period, backcourt, hadPossessionBeforeAdvance }) {
  const late = isOT ? clock <= 120 : (period === 3 && clock <= 120);
  if (!late) return { eligible: false, reason: "not-last-two-minutes" };
  if (!backcourt) return { eligible: false, reason: "not-backcourt" };
  if (!hadPossessionBeforeAdvance) return { eligible: false, reason: "ball-already-advanced" };
  return { eligible: true, options: ["hash-28-frontcourt", "designated-spot"], rule: "Rule 5, Sec VI(g)" };
}

// ---- central rule queries (the only clock/possession/restart API the game
// needs; no scattered magic conditions) ----
export function queriesDeps() {
  return [
    "shouldGameClockRun", "gameClockState", "shotClockResetFor",
    "spotForThrowIn", "describeThrowIn", "whoReceivesPossession",
    "howManyFreeThrows", "doesPenaltyApply", "whatAfterFreeThrow",
    "isPeriodLegallyOver", "whatRestartIsRequired", "isLatePeriodContext",
    "advanceEligible", "timeoutRequest",
  ];
}

// Who receives possession after a dead ball (pure authorship, no guessing).
export function whoReceivesPossession({ deadReason, offenseAbbr, defenseAbbr, lastTouchAbbr }) {
  switch (deadReason) {
    case "made-basket":
    case "made-free-throw":
      return { team: defenseAbbr === offenseAbbr ? lastTouchAbbr : defenseAbbr, rule: "Rule 8, Sec III(c)" };
    case "defensive-goaltending-made":
      return { team: offenseAbbr, note: "basket counts; scored-upon team inbounds baseline", rule: "Rule 6, Sec I(f)(3)" };
    case "oob":
      return { team: lastTouchAbbr === offenseAbbr ? defenseAbbr : offenseAbbr, rule: "Rule 10, Sec I / Rule 8" };
    case "violation":
    case "offensive-foul":
      return { team: defenseAbbr, rule: "Rule 12B, Sec VII(a)(4)" };
    default:
      return { team: defenseAbbr, rule: "point-of-interruption" };
  }
}

// After the final free throw: live rebound vs dead restart (Rule 9 III).
export function whatAfterFreeThrow({ lastAttemptMade, moreFTs, deadBallPrecedingPeriod, entitledNextAbbr }) {
  if (moreFTs > 0) return { continuation: "next-free-throw", ball: "DEAD", rule: "Rule 9, Sec I" };
  if (deadBallPrecedingPeriod) {
    return { continuation: "period-throw-in", team: entitledNextAbbr, ball: "DEAD", rule: "Rule 9, Sec III EXCEPTION" };
  }
  if (lastAttemptMade) return { continuation: "throw-in-as-after-fg", ball: "DEAD", rule: "Rule 9, Sec III" };
  return { continuation: "live-rebound", ball: "LIVE", rule: "Rule 9, Sec I (attempt remains in play)" };
}

// Game-clock state query under its canonical name (Rule 5 V/VIII).
// Returns "RUNNING" only while the ball is live; everything else is STOPPED.
export function gameClockState(ballLive) {
  return shouldGameClockRun(ballLive) ? GAME_RUNNING : GAME_STOPPED;
}

// Penalty query under its canonical name (Rule 12B V(a)). Same semantics as
// penaltyApplies; fouls.js owns the quota math.
export function doesPenaltyApply(st, abbr, q, isOT, ctx) {
  return penaltyApplies(st, abbr, q, isOT, ctx);
}

// How many free throws a shooting foul earns (Rule 12B I PENALTIES (4),
// V(b)-(c)): 2 for a two-point attempt, 3 for a three-point attempt, 0 when
// the shot was made (the and-one path awards its single FT separately via
// foulConsequence "and-one").
export function howManyFreeThrows({ shotValue = 2, shootingMade = false } = {}) {
  if (shootingMade) return 0;
  return shotValue >= 3 ? 3 : 2;
}

// Required restart for a stoppage (Rule 6/8/9/10/12 dispatch). Input is the
// stoppage record the engine/rules layer already produced:
//   { kind, reason, family?, team?, attackLeft?, jumpers?, center? }
// Returns { type, ... } where type is throw-in | free-throw | jump-ball.
// Throw-ins carry a full describeThrowIn descriptor; free throws carry the
// attempt count + governing rule; jump balls carry a describeJumpBall.
export function whatRestartIsRequired(stop) {
  const s = stop || {};
  if (s.kind === "jump" || s.reason === "held-ball" || s.reason === "dual-oob" || s.reason === "doubt") {
    return {
      type: "jump-ball",
      jump: describeJumpBall({
        reason: s.reason || "held-ball",
        jumpers: s.jumpers || [],
        center: s.center !== false,
      }),
      rule: "Rule 6, Sec V-VI",
    };
  }
  if (s.kind === "foul" && s.family) {
    if (s.family === "shooting") {
      const n = howManyFreeThrows({ shotValue: s.shotValue || 2, shootingMade: !!s.shootingMade });
      if (n > 0) {
        return { type: "free-throw", freeThrows: n, possessionAfter: "as-play-dictates",
          rule: "Rule 12B, Sec I PENALTIES (4)" };
      }
      // Made shot + defensive personal with no and-one FT booked: point of
      // interruption (the and-one case is handled below via family and-one).
    }
    const c = foulConsequence({ family: s.family, shootingMade: !!s.shootingMade, inPenalty: !!s.inPenalty, pointsOnPlay: s.pointsOnPlay || 0 });
    if (c.freeThrows === "1-plus-penalty") {
      return { type: "free-throw", freeThrows: c.freeThrows, possessionAfter: c.possessionAfter, rule: c.rule };
    }
    if (typeof c.freeThrows === "number" && c.freeThrows > 0) {
      return { type: "free-throw", freeThrows: c.freeThrows, possessionAfter: c.possessionAfter, rule: c.rule };
    }
    return {
      type: "throw-in",
      throwIn: describeThrowIn({
        reason: s.family === "offensive" ? "offensive-foul" : (s.reason || "defensive-foul-no-penalty"),
        team: s.team, attackLeft: s.attackLeft !== false,
      }),
      rule: c.rule,
    };
  }
  // Violations, OOB, made baskets / made final FTs, timeouts: throw-in.
  return {
    type: "throw-in",
    throwIn: describeThrowIn({
      reason: s.reason || "oob-sideline",
      team: s.team, attackLeft: s.attackLeft !== false,
    }),
    rule: "Rule 6, Sec I / Rule 8",
  };
}
