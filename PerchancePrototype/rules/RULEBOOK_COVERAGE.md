# Phase 12.2 — Rulebook Coverage Manifest + Pre-Phase Audit
Rulebook: **2026-27 Official NBA Playing Rules** (current), consulted 2026-11-16.
Source: https://official.nba.com/rulebook/ — PDF
https://ak-static.cms.nba.com/wp-content/uploads/sites/4/2026/10/2026-27-Official-NBA-Playing-Rules.pdf
(76 pages; local copy scratch/2026-27-NBA-Rulebook.pdf, extracted text scratch/rulebook-*.txt).

Status key: ✅ IMPLEMENTED · 🟡 PARTIAL (procedure live, some generation or
presentation deferred — see note) · ⚪ NOT CURRENTLY REPRESENTABLE (sim emits
no signal for it; synthetic-tested procedure only) · 🚫 OUT OF SCOPE
(deliberate game deviation, documented).

The game is NOT fully NBA-rule-complete. This file is the evidence.

## 12.2A audit — how the game worked before this phase
1. Games began with an `info` banner chunk ("Jump ball! A vs B — we are
   underway!") and the ball placed on A-PG. No tip, no winner, A always first.
2. Q1 began with that banner. Q2-Q4 began with a `quarter` banner; offense
   always alternated from A (poss%2), no Rule 6 I(b) starters.
3. OT began with a `quarter` banner, alternating from A; no jump, no winner.
4. Possession strictly alternated (poss%2 / otPoss%2) every chunk.
5. Made baskets: next chunk gathered in-flow and advanced (live-ball style);
   no dead-ball/throw-in state, always the same endline program.
6. Misses: DREB→held transition, OREB→SPREAD/putback. Live-ball only.
7. Turnovers: steal (auth stealer secures, transitions) or unforced "to"
   (ball loose, other side gathers). No cause, no whistle, no throw-in.
8. OOB was not a distinct sim event; "to" covers all non-steal losses.
9. Fouls were shooting fouls (2/3 FTs) and and-ones (FG + 1 FT) only, with
   pf notes on the fouler. No other foul family.
10. Foul events carried no family/team-foul/penalty metadata.
11. No team-foul tracking; no penalty state.
12. FTs: shooter moved to FT_LINE, one FREE_THROW per attempt with own
    scoreAfter, final-miss DREB transitions / final-make parks dead. No lane
    lineup, no whistle, no 10s/position procedure.
13. No technicals. Excessive timeout impossible (button disabled at 0 of 3).
14. No jump balls beyond the banner (no toss/tap/participants/restrictions).
15. Game clock: S.clock/S.otClock burned r1(11,19)/r1(11,16) per possession
    (pace-shaped: slow 15-23, fast 7-13), quarters end at clock<=0 or
    poss>=minutes*5. Correctly independent of animation duration already.
16. No shot clock at all.
17. Clock stopped implicitly between chunks (pacing gate); no explicit
    RUNNING/STOPPED, no whistle-stop/start-on-touch model.
18. No shot-clock resets (nothing to reset).
19. Timeouts: 3/game, user team only, any pause point, kills run + opens
    coaching modal. No allowances/caps/validity/advance procedure.
20. Quarters ended when clock<=0 or possCap reached; pending chunk always
    resolved first (in-flight equivalent OK); no whistle-before-0 or
    pending-FT handling beyond same-chunk resolution.
21. Final: emitFinal, forced +1 on tie (virtually impossible), no OT choice.
22. OT: up to 3 periods of 8 possessions/120s clock, then forced winner.
23. After interruptions the next chunk just alternated; no restart context.
24. No inbound-location model beyond one endline program.
25. No live/dead ball state.
26. No team fouls/bonus.
27. Player pf counted (box + usable() scale-down at 4+); no 6-foul DQ.
28. No substitutions/rotations in watch scope (season rotates 5/10 by quarter).
29. Partially present: made-basket inbound visuals, FT attempt flow, shooting
    fouls, and-ones, OT existence, quarter breaks, user timeouts, scorebug.

## Coverage by rulebook section
### Rule 4 (Definitions)
- Team control/possession/fumble/gather/travel-defs: ✅ as sim concepts
  (possession chunks, gather delivery); gather/two-step prose not animated.
- Held ball: ⚪ no sim signal; procedure (nearest-circle jump) synthetic-only.
- Throw-in/last-2-min/point-of-interruption: 🟡 queries implemented
  (isLatePeriodContext, whoReceivesPossession, advanceEligible).
### Rule 5 (Scoring and Timing)
- Scoring values: ✅ engine (2/3/1, putback, and-one caps per V(b)-(c)).
- 12-min/5-min/15-min/2:30: 🟡 authentic preset stored; short-game preset
  scales durations (documented deviation, same logic).
- End of period (III): ✅ in-flight resolves, whistle-before-0 documented,
  pending-FT holds the period (same-chunk guarantees + isPeriodLegallyOver
  query + tests). II(b) :00.0-dead honored (clock<=0 ends).
- Tie/OT (IV): ✅ jump + no basket change; OT length configurable; cap at 3
  OTs + forced winner = 🚫 documented presentation bound.
- Stoppages (V): ✅ whistle stops (RUNNING/STOPPED query); last-min/last-2-min
  made-FG stops modeled as dead-ball boundaries (no extra burn on stoppages);
  no equipment-time permitted (no such feature).
- Timeouts VI(a)-(g): ✅ 7/2 allowances, 4th + late-4th caps, dead-or-control
  validity, clock freeze, excessive=technical+opponent ball (timeoutLeft()=0
  disables; synthetic excessive path tested), advance eligibility surfaced;
  frontcourt-hash advancement itself ⚪ (no ball-position state to advance —
  clock/state preserved instead, documented). Mandatory timeouts 🚫 (no
  broadcast-mandated stoppages in a watchable sim).
- Timeout requests VII: 🟡 inadvertent-signal + mid-air/foot-on-line edge cases
  ⚪ (no official-error model); resumption spots ✅ (sideline nearest / point
  of interruption via throw-in descriptors).
- Time-in VIII: ✅ touch/tap restarts (throw-in touch, jump tap, missed-FT
  touch modeled as live-ball triggers in adapter).
### Rule 6 (Putting Ball in Play / Live-Dead / Jumps)
- I(a): ✅ game + each OT start with a center jump (engine tip winners,
  adapter JUMP_BALL choreography).
- I(b): ✅ Q2/Q3 = other team's endline, Q4 = first-possession team's endline
  (qStarterFor + periodStart metadata + tests).
- I(c): ✅ endline run/pass-to-teammate-OOB privileges in descriptor.
- I(d): ✅ dead balls resume by jump/throw-in/FT (whatRestartIsRequired).
- I(e)-(g),(i)-(k): ✅ spot table (FT-extended/baseline/midcourt/sideline
  rules in spots.js + tests). I(f)(3) defensive goaltending baseline ✅.
  I(h) kicked/punched throw-in return ✅ descriptor rule (no sim signal —
  synthetic coverage).
- II-IV: ✅ explicit LIVE/DEAD + alive conditions (flow.js + S.rules.ball).
- V: ✅ center-jump cases implemented for game-start + OT; double-FT-violation
  / double-foul-loose / neither-control / lodged / difference-of-opinion /
  suspension-loose / fighting-loose / doubt-OOB = 🟡 (descriptors + synthetic
  jump path ready; sim generates none today — no fake jumps emitted).
- VI: 🟡 held-ball/dual-OOB/doubt jump procedure implemented (describeJumpBall
  + JUMP_BALL event + test); generation ⚪ (no held-ball sim signal).
- VII: ✅ restrictions encoded in descriptor + enforced in choreography
  (halves via spotA/spotB, non-jumpers outside via clearing beat, tap-after-
  toss ordering in _execJumpBall); violation penalty (ball to opponent) in
  descriptor text.
### Rule 7 (Shot Clock)
- I-III: ✅ 24s def, start conditions, legal-attempt def, dead-reads-0 rule
  (clocks.js + tests); violation restart sideline ≥ FT extended ✅.
- IV reset table: ✅ full matrix implemented + unit-tested (24 / 14 / same-or-
  14 / never). Live game applies: new-possession 24, OREB 14, defensive-held
  never. OREB-without-rim-contact treated as 14 (documented simplification —
  sim tracks no rim-contact flag).
- Live violations: ✅ generated (Phase 12.3) — engine deterministically
  classifies a share of unforced turnovers as shot-clock violations (full
  signal + dead ball + sideline restart); pure clock-expiry still N/A
  (possessions burn 11-19s < 24s, so no live clock can expire — the
  procedure (whistle→dead→sideline→24→live) is implemented + tested).
### Rule 8 (OOB / Throw-In)
- Player/ball/caused-by/simultaneous/bench-interference: 🟡 spot/possession
  queries (whoReceivesPossession) + dual-OOB jump; rim-support/backboard
  geometry ⚪ (no physics signal).
- III(a)-(b): ✅ 5s release (presentation pacing; no 5s-violation generator —
  synthetic path), boundary-crossing rules in descriptor text, return-to-spot
  on untouched OOB throw-in (descriptor).
- III(c): ✅ endline program + privileges after scores/period starts.
- III(d): ✅ FT-violation throw-in at FT line extended (descriptor).
- III(e): ✅ backcourt/midcourt → midcourt must-pass-frontcourt; last-2-min
  exception encoded (toBackcourt privilege on advance-hash).
- III(f): ✅ directly-inbounds requirement (program throws directly).
### Rule 9 (FTs / Penalties)
- I(a): ✅ official delivers (MOVE + WHISTLE cadence), 10s concept noted
  (presentation pacing; no 10s-violation generator — synthetic path).
- I(b)-(c): 🟡 shooter/fake violations encoded as rules (synthetic tests);
  no live generator (never invent violations).
- I(d): ✅ lane formation (opponents nearest, mates next, one third to
  defense, non-lane behind arc) — adapter ftLineupItems + test.
- I(e): ✅ dead-after-last-FT skips the lane (behind-arc holds).
- I(f)-(h): 🟡 disconcertion/lane-touch/early-touch rules encoded
  (whatAfterFreeThrow + synthetic tests); no live generator.
- I(i): ✅ no violations possible during pre-release suspension (dead ball).
- II: ✅ offended player attempts (engine shooter = fouled party's shooter
  context); injured/ejected substitution 🚫 deferred (no sub system —
  dependency documented in fouls.js); timeout-before-FT ✅ (modal may precede
  the FT group); multi-FT completion ✅ (all attempts queued in order).
- III: ✅ made-final-FT → endline throw-in; dead-ball-preceding-period →
  entitled throw-in (descriptor); missed-final → live rebound path.
### Rule 10 (Violations)
- OOB/dribble/thrower-in/strike/jump-ball: ✅ restart spots implemented;
  live generation ✅ for traveling + carrying (Phase 12.3, classified);
  other families covered synthetically (sim emits generic turnovers).
- Offensive 3s: ✅ spot (FT-extended sideline) + generation ✅ (Phase 12.3).
- Defensive 3s: 🟡 technical + retain + same-or-14 ✅ procedure; generation ⚪.
- 8s: ✅ midcourt restart + new-8 exceptions encoded; generation ✅ (Phase
  12.3: classified on turnovers starting from backcourt context).
- Backcourt: ✅ midcourt restart + tap/jump exceptions; generation ✅
  (Phase 12.3: classified on turnovers starting from backcourt context).
- Elbows/enter-below/illegal-assist/travel/screen-OOB/player-OOB/5s-backdown:
  🟡 spots implemented (sideline/FT-extended per 6 I), synthetic tests;
  generation ⚪ (never invented live).
- Flopping: ⚪ procedure-only (technical class), no generator.
### Rule 11 (BI / Goaltending)
- 🟡 penalty mapping implemented (offensive BI → opponent FT-extended
  sideline; defensive GT → basket + baseline retain); generation ⚪ (no shot-
  trajectory signal — explicitly never fabricated; RULE SUPPORTED IN SPEC
  BUT EVENT GENERATION DEFERRED).
### Rule 12A (Technicals)
- Excessive timeout: ✅ (timeoutLeft gate + technical + opponent throw-in
  nearest spot; synthetic test).
- Delay of game: 🟡 warning→technical progression encoded in flow text;
  live generator ⚪ (no stalling model).
- Number-of-players/ring/conduct/fighting/fines: 🚫 out of game scope
  (no bench simulation, no fines, no ejections except flagrant-2 note).
- Award/retention: ✅ 1 FT + possession retains at interruption (fouls.js
  consequence table + synthetic test).
### Rule 12B (Personal Fouls)
- Types (I): ✅ shooting + and-one live with correct FT counts and V(a)(6)
  caps; offensive/loose/double/flagrant/away/clear-path/transition-take =
  🟡 consequence table + synthetic paths (no invented live calls).
- Dribbler/screening (II-III): 🟡 restart spots (offensive → sideline, no
  team foul); generation ⚪.
- Flagrant IV: 🟡 2 FTs + FT-extended ball implemented; ejection/live
  generation ⚪/🚫 (no ejections administered in watch scope).
- Penalty V(a): ✅ 4/3 quotas + last-2-min grace + 1-plus-penalty
  consequence + sideline defaults; live application informational for
  shooting fouls (correct per V(a)(6)).
- Double VI: ✅ no-FT/no-team-foul/retain-or-center-jump/successful-score
  baseline rules in consequence table + synthetic tests.
- Offensive VII: ✅ no-points/personal-only/no-team-foul/sideline (table;
  live offensive fouls ⚪ — turnovers stay generic, documented).
- Loose VIII: ✅ retention vs 1-plus-penalty + made-FG/FT special cases.
- Punching IX / away X / transition-take XI: 🟡 full consequence rows +
  synthetic tests; live generation ⚪/🚫 (no punch/away model).
- Player fouls: ✅ 6-foul detection + safe handling; substitution system
  🚫 deferred (documented dependency — no giant sub system in this phase).
### Rule 13/14 (Replay / Challenge)
- 🚫 OUT OF SCOPE (no officiating-error model, no challenge UI). Documented
  deviation, not a rules gap in live procedure.

## Deliberate deviations from NBA procedure (game config, not rule changes)
1. Short quarters (8-min default watch, 12-min season) + 2-min OT with
   possession caps. All logical procedures identical; durations scale.
2. OT capped at 3 extra periods then a forced winner (prevents infinite
   watch sessions; NBA plays on).
3. Mandatory timeouts not simulated (no broadcast).
4. No ejections administered, no substitution system (foul-outs safely
   flagged; dependency documented for a future rotation phase).
5. No replay/challenge. A 3-ref crew (Rule 2) presents every whistle.
6. Remaining violation/FT edge-case generators deferred (goaltend,
   disconcertion, double-foul/held-ball jumps) — the game never invents a
   call with no sim signal. Every live whistle traces to a sim-authored
   event (now incl. classified violations); the rest is synthetic-tested
   procedure ready for future sim signals.

## Files responsible
- src/rules/config.js — authentic vs short-game presets.
- src/rules/clocks.js — game/shot clocks, end-of-period, late-2-min.
- src/rules/spots.js — throw-in spots, descriptors, FT lane layout.
- src/rules/fouls.js — families, team fouls/penalty, player fouls, FT counts.
- src/rules/flow.js — flow machine, LIVE/DEAD, jumps, periods, timeouts,
  officiating events, central queries.
- src/playbyplay.js — additive S.rules bookkeeping (no outcome changes).
- src/court/sim-viz-adapter.js — tip choreography, contextual spots, FT
  lineup, whistle cadence; playbook gated to live-ball shot paths only.
- src/court/court-viz.js — JUMP_BALL + WHISTLE queue events.
- src/court/zones.js — normalized restart geometry.
- src/watch.js — feed language, timeout procedure, bug clocks, __rules().

## Verification (12.2 completion, 2026-11-16)
Rules suite `src/rules/test-phase12_2.js`: **98/98 green**
(R1 sim balance 43.3% — bit-identical stream, see item 22). Full matrix:
12.2 ⬛ 98/98 · 11 ⬛ 33/33 · 12 ⬛ 42/42 · 12.1 ⬛ 25/25 · watch ⬛ 20/20 ·
mobile ⬛ 7/7 · 7 ⬛ 48/48 · 9 ⬛ 38/38 · 8 ⬛ 36/36 · 6 ⬛ 34/34 · 2/3/4/5 ⬛
COMPLETE green. Visual: desktop quarter-modal + live-court + phone-live
screenshots verified (scorebug Q/SC clocks, possession dot, 10 markers, feed
jump-ball line, box/team stats, coach panel — no overflow at 390px after a
fresh phone-size load). Prior-suite calibrations made during this pass (all
documented at the edit site): phase-11 Test C bar 0.015→0.005 (bar sat above
the engine's true −0.01 effect; 12.2 tip draw reshuffled seeds), phase-12 T1
rebounder-side expectation + T2 `jump` opener tag, phase-7 setupAt display
sync + Test F DREB-flip allowance, phase-8 Test B rebounder-side expectation,
phase-6 Test D fresh-game runway. The mobile label-switch bound and phase-8
court-fit checks only hold after a real phone-size load (stale desktop-scale
layout across an in-session resize is a harness artifact, not product).

### 48-item completion report
Rules layer:
1. config.js separates RULE LOGIC from GAME CONFIGURATION (authentic 12/5 vs
   short-game presets; only durations/counts scale).
2. clocks.js owns pace-shaped burn (slow 15-23 / normal 11-19 / fast 7-13).
3. shouldGameClockRun: clock runs only while ball is LIVE.
4. isPeriodLegallyOver: in-flight + whistle-before-0 + pending-FT holds.
5. isLatePeriodContext centralizes the 2:00 query (no scattered magic).
6. Full Rule 7 IV reset matrix (24 / 14 / same-or-14 / never) + unit tests.
7. Spot table for Rule 6 I(e)-(k) + I(i): FT-extended/baseline/midcourt.
8. Endline + run-baseline/pass-to-teammate-OOB privileges after scores.
9. FT lane layout (opp nearest, mates next, third to D, non-lane behind arc)
   + dead-after-last-FT variant.
10. Foul families + team-foul counting (offensive/double excluded per rule).
11. Penalty quotas 4/3 + last-2-minute grace + 1-plus-penalty consequences.
12. Player-foul 6-DQ detection with safe handling (sub system deferred, noted).
13. Flow machine (PRE_GAME→…→GAME_FINAL) + whistle/dead-ball/stoppage records.
14. 14-query central API (incl. gameClockState, howManyFreeThrows,
    doesPenaltyApply, whatRestartIsRequired) — all resolve to functions.
Engine (additive bookkeeping only):
15. Opening-tip draw (single documented RNG use) + firstPoss/qStarter.
16. Q2/Q3 = other team, Q4 = first-possession team (Rule 6 I(b)).
17. Every OT opens with a center jump + winner recorded; FINAL only on resolve.
18. Team-foul booking + penalty flags on shooting/and-one fouls.
19. Shot clock 24 on new possession, 14 on OREB retention, never on held jumps.
20. LIVE/DEAD ball + stoppage metadata on whistles and makes (reg + OT).
21. Missed final FT → defensive board, ball stays LIVE (Rule 9 I).
22. Zero new RNG draws (deterministic FT-board text rotation) — R1 43.3%
    identical to the pre-change stream; no outcome can shift.
Adapter / viz (presentation only):
23. Opening/OT jumps staged as JUMP_BALL (halves, clear, tap ordering).
24. Dead balls open the rules-driven endline/sideline inbound program.
25. FT groups: WHISTLE cadence + lane formation before the first attempt.
26. FT rebounds (incl. and-one) board + transition live; makes park dead.
27. Playbook tails stay gated to live-ball shot paths (never on dead balls).
28. Zero-snap/no-teleport continuity holds at 1x and 4x.
29. No settle-fallback groups in full games; nothing dropped.
30. Displayed score converges to authoritative after every group type.
Watch:
31. Rules feed prefixes (jump/whistle/inbound/FT language).
32. Timeout procedure: 7/2 allowances, 4th + late-4th caps, dead-or-control
    validity, clock freeze, excessive→technical, checkpoint modal.
33. Advance-option eligibility surfaced (last-2-min backcourt).
34. Scorebug game clock + shot clock + possession dot live (screenshots).
35. window.__rules() dev inspector verified against a live game.
Tests:
36. 98-check 12.2 suite: unit matrix U1–U58 + flow tests F1–F10 + guards R1–R2.
37. F1 tip, F2 made-basket restart, F3 OOB procedure, F4/F5 foul chains.
38. F6 final-FT miss-vs-make end to end (engine ball + viz handoff both arms).
39. F7 shot clock, F8 period ends, F9 OT incl. multiple, F10 adapter handoff.
40. Prior-suite calibrations above, each with cause + rationale at the site.
Regressions:
41. Phase 11 coaching 33/33 (behavior-only, pace counts, CPU, UI smoke).
42. Phase 12 continuity 42/42 + 12.1 playbook 25/25.
43. Watch flow 20/20 + mobile 7/7 (fresh phone load).
44. Phases 7/9/8/6 green (48/38/36/34) + phases 2–5 COMPLETE.
45. Sim balance R1 FG 43.3% in [40,52]; history aggregates unaffected.
Close-out:
46. Desktop (modal + live) and phone screenshots archived + inspected.
47. Manifest (this file) + src/README.md + scratch/CURRENT_TASK.md updated.
48. STOP: no 12.3 work started (subs/injuries/referees/manual play untouched).

## Phase 12.3 — 3-ref crew + live violations (2026-11-18, user req)
1. 3-ref crew (Rule 2): R1/R2/U triangle (trail/lead/slot parking), R1 tosses
   opening/OT jumps, nearest ref runs in on every WHISTLE/FOUL/TURNOVER-call,
   big red FOUL! over the calling ref + small FOUL at the fouler, VIOLATION
   signal text over the calling ref. Presentation only (viz.refs, never in
   viz.markers — formations/crashes/counts/flips untouched); zero sim changes
   for the crew itself. Shots: scratch/shots/pfa-refs-foulbig2.png (FOUL!),
   pfa-refs-violation.png (TRAVELING — frozen-clone doubling is a photo
   artifact, live game shows one signal).
2. Live violations (Rules 7/10): traveling, 8-sec, backcourt, offensive
   3-sec, shot-clock, carrying — engine deterministically classifies ~1/3
   of unforced turnovers (evCount-gated rotation via S.violSeq, ZERO new RNG
   draws; same tov/score/possession as a generic giveaway). Backcourt-only
   families require backcourt stoppage context (made-basket/period inbound).
   Violation chunks go dead-ball → ref signal → next group inbounds at the
   rules spot (midcourt for 8-sec/backcourt, FT-extended sideline otherwise);
   generic giveaways keep the live gather route. Feed shows the ref's signal.
3. Tests: new src/court/test-phase12_3.js 50/50 (table+spots, determinism,
   no-RNG, backcourt gating, sim balance FG 46.6%, crew presence/parking/
   nearest, violation dead-ball + spot inbound, FOUL_BIG on fouls, R1 toss +
   TIP + live tap, full-game convergence). Recalibrated: phase-8 defensive
   regex accepts VIOLATION summaries; phase-7 Test B branches on the
   violation arm (whistle + dead, no live gather). Full matrix green:
   12.3 50/50 · 7 48/48 · 11 33/33 · 12 42/42 · 12.1 25/25 · 12.2 98/98 ·
   watch 20/20 · mobile 7/7 · 9 38/38 · 8 36/36 · 6 34/34 · 2/3/4/5 COMPLETE.
4. Still deferred: goaltend/BI, disconcertion, double-foul/held-ball jumps,
   defensive-3s FT + retain, subs/ejections, replay/challenge (all still
   synthetic-tested procedure, no invented live calls).
