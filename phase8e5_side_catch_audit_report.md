# Phase 8E.5 side-catch and Action-1 audit report

Controlled fixtures and a compressed short-game comparison only; no authentic telemetry game or balance tuning was run. Individual fixture worlds reuse seed 850201, so their record IDs are unique within each run, not across these separate fixtures.

## A. Schema implementation

Schema `8E.5.1` captures a record at each eligible live wing/corner-three catch, before a possible immediate decision. Raw records and summaries are emitted in each telemetry game row under `side_catch_audit`; possession summaries are also preserved. The record includes identity, pass selection and candidate details when actually available, receiver position/movement/ratings, release/catch/decision defensive context, coaching and clock, advantage, distinct desirability and actual utility map, selection, latency, subsequent pass/drive/reset/shot, authoritative shot result, and chain links. Summaries cover zone, decision, contest, rating/source/player, fallback, open-strong/open-weak, closeout, distance/recovery/latency distributions, and utilities by zone/contest/rating. The thresholds in the summaries are diagnostic only. The selector's lane clearance is physical feet; the resolver's historical `clearance_feet` value is retained separately as raw because that resolver value is not a feet conversion. Null means unavailable, not zero.

## B. Fields unavailable

No explicit closeout start/speed/direction, reliable help-defender identity, or individually decomposed desirability terms are exposed by the engine; these are not fabricated. Direct/prescribed passes do not run target scoring, so score/rank/candidates and scored lane quality are null for those passes. If no receiver decision or authoritative shot occurs, its fields remain null. The existing closeout labels are observational distance-change classifications, not a separate closeout physics state. Decision margin is selected utility minus the best alternative; it can be negative when the existing shot-eligibility guard overrides the raw maximum.

## C. Self-pass root cause and protection

The team controller selected roles using its stale handler before the world replaced the selected action's handler with the actual ball owner. The controller is now synchronized before role selection. Candidate scoring excludes the passer; pass execution hard-fails with tick, possession, team, player, purpose, action and available target score; ball-state and authoritative pass recording reject self-targets; the collector also rejects self-catches. The controlled negative test intentionally emits an invariant error and confirms failure.

## D. Creation-source mislabel root cause

A leftover pending pass source was checked before `putback`, allowing `DRIVE_KICK` to override an immediate ORB putback. `PUTBACK` now takes precedence and clears that stale context; shot proposal and authoritative outcome provenance are cross-checked. The controlled stale-context putback reconciled through the proposal, authoritative outcome and telemetry.

## E. Possession attribution

Records capture live seed, possession and team at the event, not after closure. The existing collector checks sequence, tick, possession, team and action progression. Inbounds, non-live catches and no-outcome demonstration catches do not produce side-catch records. The compressed short game ended with all telemetry possessions closed.

## F. Side-catch attribution

Live PASS_CAUGHT creates one record for each of the four side-three zones; other zones and inbound catches are excluded. Separate release and catch positions/defenders are retained. Completed side-to-side passes are linked only to the actual live passer's preceding side catch; subsequent catches receive distinct records. A catch may correctly have no decision.

## G. Action-1 audit

One record is started when action 1 is selected, and populated with the deterministic advantage evaluation at the first actual handler-decision evaluation; if no evaluation occurs, advantage stays unavailable. It retains decision, shot clock, later action 2, actual committed first-action FGA, and possession end. Counts/rates are split by NONE, SMALL, GOOD, GREAT and UNAVAILABLE. Controlled NONE example: 850201:1, score 0.535, KICK_OUT -> action 2 POST, with no action-1 FGA. The controlled GREAT right-wing opportunity autonomously released an early shot.

## H. Open corner record

castlst01 (79 DIRECT), right_corner_three, defender 6.97 ft, SHOOT_DECISION_REQUESTED, decision margin 0.112. The following is the complete captured record:

```json
{
  "action_1_record_id": "A1_850201_850201:1",
  "advantage_level": "GOOD",
  "advantage_score": 1.34702201411128,
  "ball_handling_rating": 83,
  "catch_defender_distance_feet": 6.97291135787964,
  "catch_defender_id": "thompam01",
  "catch_defender_position": [
    0.0593068785965443,
    0.156547069549561
  ],
  "catch_position": [
    0.0442292392253876,
    0.0199999995529652
  ],
  "catch_result": "SHOT_ATTEMPT",
  "catch_shot_value": 3,
  "catch_tick": 248,
  "catch_velocity": [
    0.0,
    0.0
  ],
  "catch_zone": "right_corner_three",
  "closeout": "closing_hard",
  "contest_bucket_at_catch": "open",
  "contest_bucket_at_decision": "open",
  "contest_bucket_at_release": "open",
  "decision_context": {
    "advantage": {
      "clock_tier": "EARLY",
      "handler_separation_feet": 6.97291135787964,
      "lane": 0.0188063196837902,
      "level": "GOOD",
      "open_teammate": 0.621613919734955,
      "rim_protection_feet": 6.50692558288574,
      "score": 1.34702201411128,
      "shot_clock_seconds": 24.0
    },
    "ball_handle": 83,
    "ball_handling_rating": 83,
    "catch_defender_distance_feet": 6.97291135787964,
    "catch_defender_id": "thompam01",
    "catch_defender_position": [
      0.0593068785965443,
      0.156547069549561
    ],
    "catch_position": [
      0.0442292392253876,
      0.0199999995529652
    ],
    "catch_shot_value": 3,
    "catch_tick": 248,
    "catch_velocity": [
      0.0,
      0.0
    ],
    "catch_zone": "right_corner_three",
    "closeout": "closing_hard",
    "coaching_philosophy": "balanced",
    "contest": 0.128386080265045,
    "contest_bucket": "open",
    "decision_latency_ticks": 0,
    "decision_tick": 248,
    "defender_distance_feet": 6.97291135787964,
    "defender_id": "thompam01",
    "defensive_team": "KYW",
    "finishing_rating": 92,
    "game_clock": 480.0,
    "lane_clearance": 0.0188063196837902,
    "midrange_rating": 77,
    "nearest_rim_help": 0.118947967886925,
    "pass_accuracy": 84,
    "pass_distance_feet": 29.7095203399658,
    "pass_start": [
      0.237153455615044,
      0.512646019458771
    ],
    "passing_rating": 84,
    "period": 1,
    "position": [
      0.0442292392253876,
      0.0199999995529652
    ],
    "possession_id": "850201:1",
    "primary_defender_assignment": "castlst01",
    "primary_defender_id": "thompam01",
    "purpose": "DRIVE_AND_KICK",
    "receiver_action_at_release": "RELOCATE",
    "receiver_display_name": "Stephon Castle",
    "receiver_id": "castlst01",
    "receiver_release_position": [
      0.0442292392253876,
      0.0199999995529652
    ],
    "receiver_release_velocity": [
      0.0,
      0.0
    ],
    "receiver_role": "SPACER",
    "receiver_slot": "SG",
    "receiver_target_at_release": [
      0.0450000017881393,
      0.0199999995529652
    ],
    "receiver_team": "CHF",
    "receiver_zone_at_release": "right_corner_three",
    "release_defender_distance_feet": 14.910626411438,
    "release_defender_id": "thompam01",
    "release_defender_position": [
      0.0833751931786537,
      0.308988898992538
    ],
    "release_tick": 216,
    "resolver_lane_clearance_raw": 1.0,
    "role": "SPACER",
    "selected": "SHOOT_DECISION_REQUESTED",
    "shot_clock": 24.0,
    "shot_clock_seconds": 24.0,
    "shot_desirability": {
      "clock_tier": "EARLY",
      "defender_gap_feet": 6.97291135787964,
      "desirable": true,
      "openness": 0.621613919734955,
      "quality": 0.587306959867477,
      "rating": 79.0,
      "rating_key": "shot-3pt",
      "zone": "right_corner_three"
    },
    "shot_desirable_guard": true,
    "shot_rating": 79.0,
    "shot_rating_present": true,
    "source_id": "jordami01",
    "speed_with_ball": 80,
    "target_selection": {},
    "three_point_rating": 79,
    "three_point_rating_source": "DIRECT",
    "utilities": {
      "DRIVE": 0.486328847557306,
      "KICK_OUT": 0.574350660562515,
      "PASS_ROLLER": 0.0,
      "PULL_UP": -1.0,
      "RESET": 0.36,
      "SHOOT_DECISION_REQUESTED": 0.686164871907234
    },
    "zone": "right_corner_three"
  },
  "decision_latency_seconds": 0.0,
  "decision_latency_ticks": 0,
  "decision_margin": 0.111814211344719,
  "decision_tick": 248,
  "decision_utilities": {
    "DRIVE": 0.486328847557306,
    "KICK_OUT": 0.574350660562515,
    "PASS_ROLLER": 0.0,
    "PULL_UP": -1.0,
    "RESET": 0.36,
    "SHOOT_DECISION_REQUESTED": 0.686164871907234
  },
  "defender_distance_change_during_pass": -7.93771505355835,
  "defender_distance_change_to_decision": -7.93771505355835,
  "defense_recovered_during_flight": true,
  "defensive_team": "KYW",
  "drive_result": null,
  "drive_utility": 0.486328847557306,
  "finishing_rating": 92,
  "game_clock": 480.0,
  "game_seed": 850201,
  "immediate_creation_source": "DRIVE_KICK",
  "made": false,
  "midrange_rating": 77,
  "nearest_defender_at_catch_distance_ft": 6.97291135787964,
  "nearest_defender_at_catch_id": "thompam01",
  "nearest_defender_at_catch_x": 0.0593068785965443,
  "nearest_defender_at_catch_y": 0.156547069549561,
  "nearest_defender_at_decision_distance_ft": 6.97291135787964,
  "nearest_defender_at_decision_id": "thompam01",
  "nearest_defender_at_release_distance_ft": 14.910626411438,
  "nearest_defender_at_release_id": "thompam01",
  "nearest_defender_at_release_x": 0.0833751931786537,
  "nearest_defender_at_release_y": 0.308988898992538,
  "next_action_family": null,
  "next_action_number": null,
  "offensive_team": "CHF",
  "parent_side_catch_record_id": null,
  "pass_candidate_count": null,
  "pass_distance": 29.7095203399658,
  "pass_distance_feet": 29.7095203399658,
  "pass_lane_quality": null,
  "pass_purpose": "DRIVE_AND_KICK",
  "pass_release_tick": 216,
  "pass_start": [
    0.237153455615044,
    0.512646019458771
  ],
  "pass_start_x": 0.237153455615044,
  "pass_start_y": 0.512646019458771,
  "pass_target_id": "castlst01",
  "pass_target_rank": null,
  "pass_target_score": null,
  "pass_target_zone": "right_corner_three",
  "pass_utility": 0.574350660562515,
  "passer_id": "jordami01",
  "passer_team": "CHF",
  "passing_rating": 84,
  "period": 1,
  "possession_action_number": 1,
  "possession_id": "850201:1",
  "primary_action": "DRIVE_AND_KICK",
  "primary_defender_assignment": "castlst01",
  "primary_defender_id": "thompam01",
  "purpose": "DRIVE_AND_KICK",
  "receiver_action_at_pass_release": "RELOCATE",
  "receiver_action_at_release": "RELOCATE",
  "receiver_display_name": "Stephon Castle",
  "receiver_distance_moved_during_pass": 0.0,
  "receiver_id": "castlst01",
  "receiver_position_at_catch": [
    0.0442292392253876,
    0.0199999995529652
  ],
  "receiver_position_at_pass_release": [
    0.0442292392253876,
    0.0199999995529652
  ],
  "receiver_release_position": [
    0.0442292392253876,
    0.0199999995529652
  ],
  "receiver_release_velocity": [
    0.0,
    0.0
  ],
  "receiver_role": "SPACER",
  "receiver_slot": "SG",
  "receiver_target_at_pass_release": [
    0.0450000017881393,
    0.0199999995529652
  ],
  "receiver_target_at_release": [
    0.0450000017881393,
    0.0199999995529652
  ],
  "receiver_team": "CHF",
  "receiver_x_at_catch": 0.0442292392253876,
  "receiver_y_at_catch": 0.0199999995529652,
  "receiver_zone_at_catch": "right_corner_three",
  "receiver_zone_at_pass_release": "right_corner_three",
  "receiver_zone_at_release": "right_corner_three",
  "record_id": "SC_850201_0001",
  "release_defender_distance_feet": 14.910626411438,
  "release_defender_id": "thompam01",
  "release_defender_position": [
    0.0833751931786537,
    0.308988898992538
  ],
  "release_tick": 216,
  "reset_utility": 0.36,
  "resolver_lane_clearance_raw": 1.0,
  "resulting_pass_purpose": null,
  "resulting_receiver_id": null,
  "schema_version": "8E.5.1",
  "second_best_utility": 0.574350660562515,
  "selected_decision": "SHOOT_DECISION_REQUESTED",
  "shoot_utility": 0.686164871907234,
  "shot_clock": 24.0,
  "shot_contest": 0.128386080265045,
  "shot_creation_source": "DRIVE_KICK",
  "shot_desirability": {
    "clock_tier": "EARLY",
    "defender_gap_feet": 6.97291135787964,
    "desirable": true,
    "openness": 0.621613919734955,
    "quality": 0.587306959867477,
    "rating": 79.0,
    "rating_key": "shot-3pt",
    "zone": "right_corner_three"
  },
  "shot_id": "shot:1",
  "shot_outcome": {
    "action_number": 1,
    "assister_id": "jordami01",
    "attempt": {
      "block_probability": 0.0,
      "block_roll": -1.0,
      "blocked": false,
      "contest": 0.128386080265045,
      "defender_distance_feet": 6.97291135787964,
      "foul_probability": 0.0,
      "foul_roll": -1.0,
      "fouled": false,
      "made": false,
      "make_probability": 0.542804610729218,
      "make_roll": 0.945765435695648,
      "nearest_defender_id": "thompam01",
      "rating_key": "shot-3pt",
      "shooter_rating": 79,
      "shot_distance_feet": 22.3795433044434,
      "shot_family": "three",
      "shot_value": 3
    },
    "blocker_id": "",
    "creation": "drive_and_kick",
    "creation_source": "DRIVE_KICK",
    "event_source": "REAL_TIME",
    "fouled": false,
    "fouler_id": "",
    "kind": "shot",
    "made": false,
    "period": 1,
    "points": 3,
    "possession_id": "850201:1",
    "primary_action": "DRIVE_AND_KICK",
    "sequence": 2,
    "shooter_id": "castlst01",
    "shot_id": "shot:1",
    "shot_score_after": {
      "CHF": 0,
      "KYW": 0
    },
    "shot_score_before": {
      "CHF": 0,
      "KYW": 0
    },
    "shot_type": "three",
    "shot_zone": "right_corner_three",
    "team_code": "CHF",
    "transitions": [
      {
        "accepted": true,
        "consequence": {},
        "reason": "Field-goal attempt resolved.",
        "required_next_action": "",
        "state_changes": {
          "made": false,
          "points": 3,
          "team": "CHF"
        }
      }
    ]
  },
  "shot_rejection_reason": "SHOOT_SELECTED",
  "shot_value": 3,
  "shot_value_from_catch_position": 3,
  "shot_zone": "right_corner_three",
  "side_catch_chain_depth": 1,
  "source_id": "jordami01",
  "target_selection": {},
  "three_point_fallback_value": null,
  "three_point_rating": 79,
  "three_point_rating_source": "DIRECT",
  "winning_utility": 0.686164871907234
}
```

## I. Open wing record

castlst01 (79 DIRECT), right_wing_three, defender 15.19 ft, SHOOT_DECISION_REQUESTED, decision margin 0.019. The following is the complete captured record:

```json
{
  "action_1_record_id": "A1_850201_850201:1",
  "advantage_level": "GREAT",
  "advantage_score": 1.61313732266426,
  "ball_handling_rating": 83,
  "catch_defender_distance_feet": 15.1860694885254,
  "catch_defender_id": "thompam01",
  "catch_defender_position": [
    0.123729556798935,
    0.346316158771515
  ],
  "catch_position": [
    0.159179642796516,
    0.0499971136450768
  ],
  "catch_result": "SHOT_ATTEMPT",
  "catch_shot_value": 3,
  "catch_tick": 207,
  "catch_velocity": [
    0.0,
    0.0
  ],
  "catch_zone": "right_wing_three",
  "closeout": "closing_hard",
  "contest_bucket_at_catch": "open",
  "contest_bucket_at_decision": "open",
  "contest_bucket_at_release": "open",
  "decision_context": {
    "advantage": {
      "clock_tier": "EARLY",
      "handler_separation_feet": 15.1860694885254,
      "lane": 0.0350762903690338,
      "level": "GREAT",
      "open_teammate": 1.0,
      "rim_protection_feet": 1.88508081436157,
      "score": 1.61313732266426,
      "shot_clock_seconds": 24.0
    },
    "ball_handle": 83,
    "ball_handling_rating": 83,
    "catch_defender_distance_feet": 15.1860694885254,
    "catch_defender_id": "thompam01",
    "catch_defender_position": [
      0.123729556798935,
      0.346316158771515
    ],
    "catch_position": [
      0.159179642796516,
      0.0499971136450768
    ],
    "catch_shot_value": 3,
    "catch_tick": 207,
    "catch_velocity": [
      0.0,
      0.0
    ],
    "catch_zone": "right_wing_three",
    "closeout": "closing_hard",
    "coaching_philosophy": "balanced",
    "contest": 0.0,
    "contest_bucket": "open",
    "decision_latency_ticks": 0,
    "decision_tick": 207,
    "defender_distance_feet": 15.1860694885254,
    "defender_id": "thompam01",
    "defensive_team": "KYW",
    "finishing_rating": 92,
    "game_clock": 480.0,
    "lane_clearance": 0.0350762903690338,
    "midrange_rating": 77,
    "nearest_rim_help": 0.0350762903690338,
    "pass_accuracy": 84,
    "pass_distance_feet": 25.6232643127441,
    "pass_start": [
      0.304990142583847,
      0.506023705005646
    ],
    "passing_rating": 84,
    "period": 1,
    "position": [
      0.159179642796516,
      0.0499971136450768
    ],
    "possession_id": "850201:1",
    "primary_defender_assignment": "castlst01",
    "primary_defender_id": "thompam01",
    "purpose": "SCENARIO_PASS",
    "receiver_action_at_release": "RELOCATE",
    "receiver_display_name": "Stephon Castle",
    "receiver_id": "castlst01",
    "receiver_release_position": [
      0.169544294476509,
      0.0500335618853569
    ],
    "receiver_release_velocity": [
      -0.126368775963783,
      -0.000255731400102377
    ],
    "receiver_role": "SPACER",
    "receiver_slot": "SG",
    "receiver_target_at_release": [
      0.159999996423721,
      0.0500000007450581
    ],
    "receiver_team": "CHF",
    "receiver_zone_at_release": "right_wing_three",
    "release_defender_distance_feet": 21.9357128143311,
    "release_defender_id": "thompam01",
    "release_defender_position": [
      0.111304379999638,
      0.474865198135376
    ],
    "release_tick": 178,
    "resolver_lane_clearance_raw": 1.0,
    "role": "SPACER",
    "selected": "SHOOT_DECISION_REQUESTED",
    "shot_clock": 24.0,
    "shot_clock_seconds": 24.0,
    "shot_desirability": {
      "clock_tier": "EARLY",
      "defender_gap_feet": 15.1860694885254,
      "desirable": true,
      "openness": 1.0,
      "quality": 0.7765,
      "rating": 79.0,
      "rating_key": "shot-3pt",
      "zone": "right_wing_three"
    },
    "shot_desirable_guard": true,
    "shot_rating": 79.0,
    "shot_rating_present": true,
    "source_id": "jordami01",
    "speed_with_ball": 80,
    "target_selection": {},
    "three_point_rating": 79,
    "three_point_rating_source": "DIRECT",
    "utilities": {
      "DRIVE": 0.509106806516647,
      "KICK_OUT": 0.799895726203918,
      "PASS_ROLLER": 0.1,
      "PULL_UP": -1.0,
      "RESET": 0.36,
      "SHOOT_DECISION_REQUESTED": 0.8186
    },
    "zone": "right_wing_three"
  },
  "decision_latency_seconds": 0.0,
  "decision_latency_ticks": 0,
  "decision_margin": 0.0187042737960816,
  "decision_tick": 207,
  "decision_utilities": {
    "DRIVE": 0.509106806516647,
    "KICK_OUT": 0.799895726203918,
    "PASS_ROLLER": 0.1,
    "PULL_UP": -1.0,
    "RESET": 0.36,
    "SHOOT_DECISION_REQUESTED": 0.8186
  },
  "defender_distance_change_during_pass": -6.74964332580566,
  "defender_distance_change_to_decision": -6.74964332580566,
  "defense_recovered_during_flight": true,
  "defensive_team": "KYW",
  "drive_result": null,
  "drive_utility": 0.509106806516647,
  "finishing_rating": 92,
  "game_clock": 480.0,
  "game_seed": 850201,
  "immediate_creation_source": "",
  "made": false,
  "midrange_rating": 77,
  "nearest_defender_at_catch_distance_ft": 15.1860694885254,
  "nearest_defender_at_catch_id": "thompam01",
  "nearest_defender_at_catch_x": 0.123729556798935,
  "nearest_defender_at_catch_y": 0.346316158771515,
  "nearest_defender_at_decision_distance_ft": 15.1860694885254,
  "nearest_defender_at_decision_id": "thompam01",
  "nearest_defender_at_release_distance_ft": 21.9357128143311,
  "nearest_defender_at_release_id": "thompam01",
  "nearest_defender_at_release_x": 0.111304379999638,
  "nearest_defender_at_release_y": 0.474865198135376,
  "next_action_family": null,
  "next_action_number": null,
  "offensive_team": "CHF",
  "parent_side_catch_record_id": null,
  "pass_candidate_count": null,
  "pass_distance": 25.6232643127441,
  "pass_distance_feet": 25.6232643127441,
  "pass_lane_quality": null,
  "pass_purpose": "SCENARIO_PASS",
  "pass_release_tick": 178,
  "pass_start": [
    0.304990142583847,
    0.506023705005646
  ],
  "pass_start_x": 0.304990142583847,
  "pass_start_y": 0.506023705005646,
  "pass_target_id": "castlst01",
  "pass_target_rank": null,
  "pass_target_score": null,
  "pass_target_zone": "right_wing_three",
  "pass_utility": 0.799895726203918,
  "passer_id": "jordami01",
  "passer_team": "CHF",
  "passing_rating": 84,
  "period": 1,
  "possession_action_number": 1,
  "possession_id": "850201:1",
  "primary_action": "PASS",
  "primary_defender_assignment": "castlst01",
  "primary_defender_id": "thompam01",
  "purpose": "SCENARIO_PASS",
  "receiver_action_at_pass_release": "RELOCATE",
  "receiver_action_at_release": "RELOCATE",
  "receiver_display_name": "Stephon Castle",
  "receiver_distance_moved_during_pass": 0.97427898645401,
  "receiver_id": "castlst01",
  "receiver_position_at_catch": [
    0.159179642796516,
    0.0499971136450768
  ],
  "receiver_position_at_pass_release": [
    0.169544294476509,
    0.0500335618853569
  ],
  "receiver_release_position": [
    0.169544294476509,
    0.0500335618853569
  ],
  "receiver_release_velocity": [
    -0.126368775963783,
    -0.000255731400102377
  ],
  "receiver_role": "SPACER",
  "receiver_slot": "SG",
  "receiver_target_at_pass_release": [
    0.159999996423721,
    0.0500000007450581
  ],
  "receiver_target_at_release": [
    0.159999996423721,
    0.0500000007450581
  ],
  "receiver_team": "CHF",
  "receiver_x_at_catch": 0.159179642796516,
  "receiver_y_at_catch": 0.0499971136450768,
  "receiver_zone_at_catch": "right_wing_three",
  "receiver_zone_at_pass_release": "right_wing_three",
  "receiver_zone_at_release": "right_wing_three",
  "record_id": "SC_850201_0001",
  "release_defender_distance_feet": 21.9357128143311,
  "release_defender_id": "thompam01",
  "release_defender_position": [
    0.111304379999638,
    0.474865198135376
  ],
  "release_tick": 178,
  "reset_utility": 0.36,
  "resolver_lane_clearance_raw": 1.0,
  "resulting_pass_purpose": null,
  "resulting_receiver_id": null,
  "schema_version": "8E.5.1",
  "second_best_utility": 0.799895726203918,
  "selected_decision": "SHOOT_DECISION_REQUESTED",
  "shoot_utility": 0.8186,
  "shot_clock": 24.0,
  "shot_contest": 0.0,
  "shot_creation_source": "PASS",
  "shot_desirability": {
    "clock_tier": "EARLY",
    "defender_gap_feet": 15.1860694885254,
    "desirable": true,
    "openness": 1.0,
    "quality": 0.7765,
    "rating": 79.0,
    "rating_key": "shot-3pt",
    "zone": "right_wing_three"
  },
  "shot_id": "shot:1",
  "shot_outcome": {
    "action_number": 1,
    "assister_id": "jordami01",
    "attempt": {
      "block_probability": 0.0,
      "block_roll": -1.0,
      "blocked": false,
      "contest": 0.0,
      "defender_distance_feet": 15.1860694885254,
      "foul_probability": 0.0,
      "foul_roll": -1.0,
      "fouled": false,
      "made": false,
      "make_probability": 0.561862785339356,
      "make_roll": 0.958956241607666,
      "nearest_defender_id": "thompam01",
      "rating_key": "shot-3pt",
      "shooter_rating": 79,
      "shot_distance_feet": 24.0343036651611,
      "shot_family": "three",
      "shot_value": 3
    },
    "blocker_id": "",
    "creation": "pass",
    "creation_source": "PASS",
    "event_source": "REAL_TIME",
    "fouled": false,
    "fouler_id": "",
    "kind": "shot",
    "made": false,
    "period": 1,
    "points": 3,
    "possession_id": "850201:1",
    "primary_action": "PASS",
    "sequence": 2,
    "shooter_id": "castlst01",
    "shot_id": "shot:1",
    "shot_score_after": {
      "CHF": 0,
      "KYW": 0
    },
    "shot_score_before": {
      "CHF": 0,
      "KYW": 0
    },
    "shot_type": "three",
    "shot_zone": "right_wing_three",
    "team_code": "CHF",
    "transitions": [
      {
        "accepted": true,
        "consequence": {},
        "reason": "Field-goal attempt resolved.",
        "required_next_action": "",
        "state_changes": {
          "made": false,
          "points": 3,
          "team": "CHF"
        }
      }
    ]
  },
  "shot_rejection_reason": "SHOOT_SELECTED",
  "shot_value": 3,
  "shot_value_from_catch_position": 3,
  "shot_zone": "right_wing_three",
  "side_catch_chain_depth": 1,
  "source_id": "jordami01",
  "target_selection": {},
  "three_point_fallback_value": null,
  "three_point_rating": 79,
  "three_point_rating_source": "DIRECT",
  "winning_utility": 0.8186
}
```

## J. Closeout record

Release gap 11.02 ft -> catch gap 3.35 ft; decision KICK_OUT. The following is the complete captured record:

```json
{
  "action_1_record_id": "A1_850201_850201:1",
  "advantage_level": "NONE",
  "advantage_score": 0.535392170120031,
  "ball_handling_rating": 83,
  "catch_defender_distance_feet": 3.34963774681091,
  "catch_defender_id": "thompam01",
  "catch_defender_position": [
    0.0431901179254055,
    0.0869642645120621
  ],
  "catch_position": [
    0.0442292392253876,
    0.0199999995529652
  ],
  "catch_result": "EXTRA_PASS_RELEASED",
  "catch_shot_value": 3,
  "catch_tick": 248,
  "catch_velocity": [
    0.0,
    0.0
  ],
  "catch_zone": "right_corner_three",
  "closeout": "closing_hard",
  "contest_bucket_at_catch": "contested",
  "contest_bucket_at_decision": "contested",
  "contest_bucket_at_release": "open",
  "decision_context": {
    "advantage": {
      "clock_tier": "EARLY",
      "handler_separation_feet": 3.34963774681091,
      "lane": 0.000792621169239283,
      "level": "NONE",
      "open_teammate": 0.18262979388237,
      "rim_protection_feet": 6.51006746292114,
      "score": 0.535392170120031,
      "shot_clock_seconds": 24.0
    },
    "ball_handle": 83,
    "ball_handling_rating": 83,
    "catch_defender_distance_feet": 3.34963774681091,
    "catch_defender_id": "thompam01",
    "catch_defender_position": [
      0.0431901179254055,
      0.0869642645120621
    ],
    "catch_position": [
      0.0442292392253876,
      0.0199999995529652
    ],
    "catch_shot_value": 3,
    "catch_tick": 248,
    "catch_velocity": [
      0.0,
      0.0
    ],
    "catch_zone": "right_corner_three",
    "closeout": "closing_hard",
    "coaching_philosophy": "balanced",
    "contest": 0.581295281648636,
    "contest_bucket": "contested",
    "decision_latency_ticks": 0,
    "decision_tick": 248,
    "defender_distance_feet": 3.34963774681091,
    "defender_id": "thompam01",
    "defensive_team": "KYW",
    "finishing_rating": 92,
    "game_clock": 480.0,
    "lane_clearance": 0.000792621169239283,
    "midrange_rating": 77,
    "nearest_rim_help": 0.119008012115955,
    "pass_accuracy": 84,
    "pass_distance_feet": 29.7095127105713,
    "pass_start": [
      0.237153545022011,
      0.512645661830902
    ],
    "passing_rating": 84,
    "period": 1,
    "position": [
      0.0442292392253876,
      0.0199999995529652
    ],
    "possession_id": "850201:1",
    "primary_defender_assignment": "castlst01",
    "primary_defender_id": "thompam01",
    "purpose": "DRIVE_AND_KICK",
    "receiver_action_at_release": "RELOCATE",
    "receiver_display_name": "Stephon Castle",
    "receiver_id": "castlst01",
    "receiver_release_position": [
      0.0442292392253876,
      0.0199999995529652
    ],
    "receiver_release_velocity": [
      0.0,
      0.0
    ],
    "receiver_role": "SPACER",
    "receiver_slot": "SG",
    "receiver_target_at_release": [
      0.0450000017881393,
      0.0199999995529652
    ],
    "receiver_team": "CHF",
    "receiver_zone_at_release": "right_corner_three",
    "release_defender_distance_feet": 11.0209589004517,
    "release_defender_id": "thompam01",
    "release_defender_position": [
      0.0427969247102737,
      0.240402713418007
    ],
    "release_tick": 216,
    "resolver_lane_clearance_raw": 1.0,
    "role": "SPACER",
    "selected": "KICK_OUT",
    "shot_clock": 24.0,
    "shot_clock_seconds": 24.0,
    "shot_desirability": {
      "clock_tier": "EARLY",
      "defender_gap_feet": 3.34963774681091,
      "desirable": false,
      "openness": 0.168704718351364,
      "quality": 0.360852359175682,
      "rating": 79.0,
      "rating_key": "shot-3pt",
      "zone": "right_corner_three"
    },
    "shot_desirable_guard": true,
    "shot_rating": 79.0,
    "shot_rating_present": true,
    "source_id": "jordami01",
    "speed_with_ball": 80,
    "target_selection": {},
    "three_point_rating": 79,
    "three_point_rating_source": "DIRECT",
    "utilities": {
      "DRIVE": 0.461109669636935,
      "KICK_OUT": 0.574364077568054,
      "PASS_ROLLER": 0.0,
      "PULL_UP": -1.0,
      "RESET": 0.36,
      "SHOOT_DECISION_REQUESTED": 0.527646651422978
    },
    "zone": "right_corner_three"
  },
  "decision_latency_seconds": 0.0,
  "decision_latency_ticks": 0,
  "decision_margin": 0.0467174261450767,
  "decision_tick": 248,
  "decision_utilities": {
    "DRIVE": 0.461109669636935,
    "KICK_OUT": 0.574364077568054,
    "PASS_ROLLER": 0.0,
    "PULL_UP": -1.0,
    "RESET": 0.36,
    "SHOOT_DECISION_REQUESTED": 0.527646651422978
  },
  "defender_distance_change_during_pass": -7.67132115364075,
  "defender_distance_change_to_decision": -7.67132115364075,
  "defense_recovered_during_flight": true,
  "defensive_team": "KYW",
  "drive_result": null,
  "drive_utility": 0.461109669636935,
  "finishing_rating": 92,
  "game_clock": 480.0,
  "game_seed": 850201,
  "immediate_creation_source": "DRIVE_KICK",
  "is_extra_pass": true,
  "made": null,
  "midrange_rating": 77,
  "nearest_defender_at_catch_distance_ft": 3.34963774681091,
  "nearest_defender_at_catch_id": "thompam01",
  "nearest_defender_at_catch_x": 0.0431901179254055,
  "nearest_defender_at_catch_y": 0.0869642645120621,
  "nearest_defender_at_decision_distance_ft": 3.34963774681091,
  "nearest_defender_at_decision_id": "thompam01",
  "nearest_defender_at_release_distance_ft": 11.0209589004517,
  "nearest_defender_at_release_id": "thompam01",
  "nearest_defender_at_release_x": 0.0427969247102737,
  "nearest_defender_at_release_y": 0.240402713418007,
  "next_action_family": null,
  "next_action_number": null,
  "offensive_team": "CHF",
  "parent_side_catch_record_id": null,
  "pass_candidate_count": null,
  "pass_distance": 29.7095127105713,
  "pass_distance_feet": 29.7095127105713,
  "pass_lane_quality": null,
  "pass_purpose": "DRIVE_AND_KICK",
  "pass_release_tick": 216,
  "pass_start": [
    0.237153545022011,
    0.512645661830902
  ],
  "pass_start_x": 0.237153545022011,
  "pass_start_y": 0.512645661830902,
  "pass_target_id": "castlst01",
  "pass_target_rank": null,
  "pass_target_score": null,
  "pass_target_zone": "right_corner_three",
  "pass_utility": 0.574364077568054,
  "passer_id": "jordami01",
  "passer_team": "CHF",
  "passing_rating": 84,
  "period": 1,
  "possession_action_number": 1,
  "possession_id": "850201:1",
  "primary_action": "DRIVE_AND_KICK",
  "primary_defender_assignment": "castlst01",
  "primary_defender_id": "thompam01",
  "purpose": "DRIVE_AND_KICK",
  "receiver_action_at_pass_release": "RELOCATE",
  "receiver_action_at_release": "RELOCATE",
  "receiver_display_name": "Stephon Castle",
  "receiver_distance_moved_during_pass": 0.0,
  "receiver_id": "castlst01",
  "receiver_position_at_catch": [
    0.0442292392253876,
    0.0199999995529652
  ],
  "receiver_position_at_pass_release": [
    0.0442292392253876,
    0.0199999995529652
  ],
  "receiver_release_position": [
    0.0442292392253876,
    0.0199999995529652
  ],
  "receiver_release_velocity": [
    0.0,
    0.0
  ],
  "receiver_role": "SPACER",
  "receiver_slot": "SG",
  "receiver_target_at_pass_release": [
    0.0450000017881393,
    0.0199999995529652
  ],
  "receiver_target_at_release": [
    0.0450000017881393,
    0.0199999995529652
  ],
  "receiver_team": "CHF",
  "receiver_x_at_catch": 0.0442292392253876,
  "receiver_y_at_catch": 0.0199999995529652,
  "receiver_zone_at_catch": "right_corner_three",
  "receiver_zone_at_pass_release": "right_corner_three",
  "receiver_zone_at_release": "right_corner_three",
  "record_id": "SC_850201_0001",
  "release_defender_distance_feet": 11.0209589004517,
  "release_defender_id": "thompam01",
  "release_defender_position": [
    0.0427969247102737,
    0.240402713418007
  ],
  "release_tick": 216,
  "reset_utility": 0.36,
  "resolver_lane_clearance_raw": 1.0,
  "resulting_pass_outcome": "IN_FLIGHT",
  "resulting_pass_purpose": "EXTRA_PASS",
  "resulting_receiver_id": "birdla01",
  "resulting_receiver_zone": "midrange",
  "schema_version": "8E.5.1",
  "second_best_utility": 0.527646651422978,
  "selected_decision": "KICK_OUT",
  "selected_target_id": "birdla01",
  "selected_target_score": 0.585689699655771,
  "selected_target_zone": "midrange",
  "shoot_utility": 0.527646651422978,
  "shot_clock": 24.0,
  "shot_desirability": {
    "clock_tier": "EARLY",
    "defender_gap_feet": 3.34963774681091,
    "desirable": false,
    "openness": 0.168704718351364,
    "quality": 0.360852359175682,
    "rating": 79.0,
    "rating_key": "shot-3pt",
    "zone": "right_corner_three"
  },
  "shot_id": null,
  "shot_outcome": null,
  "shot_rejection_reason": "PASS_HIGHER_UTILITY",
  "shot_value_from_catch_position": 3,
  "side_catch_chain_depth": 1,
  "source_id": "jordami01",
  "target_selection": {},
  "three_point_fallback_value": null,
  "three_point_rating": 79,
  "three_point_rating_source": "DIRECT",
  "winning_utility": 0.574364077568054
}
```

## K. Extra-pass chain

First receiver schrede01 -> birdla01; parent SC_850301_0001, depth 2, actual catch source EXTRA_PASS, shot shot:1, made=False. Both receivers physically caught a flown pass. Full records:

```json
{
  "action_1_record_id": "A1_850301_850301:1",
  "advantage_level": "GOOD",
  "advantage_score": 1.17507891144778,
  "ball_handling_rating": 71,
  "catch_defender_distance_feet": 1.7663334608078,
  "catch_defender_id": "denglu01",
  "catch_defender_position": [
    0.0439687743782997,
    0.944726586341858
  ],
  "catch_position": [
    0.0450000017881393,
    0.980000019073486
  ],
  "catch_result": "EXTRA_PASS_RELEASED",
  "catch_shot_value": 3,
  "catch_tick": 249,
  "catch_velocity": [
    0.0,
    0.0
  ],
  "catch_zone": "left_corner_three",
  "closeout": "already_present",
  "contest_bucket_at_catch": "heavy_contest",
  "contest_bucket_at_decision": "heavy_contest",
  "contest_bucket_at_release": "heavy_contest",
  "decision_context": {
    "advantage": {
      "clock_tier": "VERY_LATE",
      "handler_separation_feet": 1.7663334608078,
      "lane": 0.000137313021696173,
      "level": "GOOD",
      "open_teammate": 1.0,
      "rim_protection_feet": 6.49663496017456,
      "score": 1.17507891144778,
      "shot_clock_seconds": 3.0
    },
    "ball_handle": 71,
    "ball_handling_rating": 71,
    "catch_defender_distance_feet": 1.7663334608078,
    "catch_defender_id": "denglu01",
    "catch_defender_position": [
      0.0439687743782997,
      0.944726586341858
    ],
    "catch_position": [
      0.0450000017881393,
      0.980000019073486
    ],
    "catch_shot_value": 3,
    "catch_tick": 249,
    "catch_velocity": [
      0.0,
      0.0
    ],
    "catch_zone": "left_corner_three",
    "closeout": "already_present",
    "coaching_philosophy": "balanced",
    "contest": 0.779208317399025,
    "contest_bucket": "heavy_contest",
    "decision_latency_ticks": 0,
    "decision_tick": 249,
    "defender_distance_feet": 1.7663334608078,
    "defender_id": "denglu01",
    "defensive_team": "KYW",
    "finishing_rating": 65,
    "game_clock": 480.0,
    "lane_clearance": 0.000137313021696173,
    "midrange_rating": 82,
    "nearest_rim_help": 0.118733130395412,
    "pass_accuracy": 71,
    "pass_distance_feet": 30.2869758605957,
    "pass_start": [
      0.237136915326118,
      0.512795805931091
    ],
    "passing_rating": 71,
    "period": 1,
    "position": [
      0.0450000017881393,
      0.980000019073486
    ],
    "possession_id": "850301:1",
    "primary_defender_assignment": "schrede01",
    "primary_defender_id": "denglu01",
    "purpose": "DRIVE_AND_KICK",
    "receiver_action_at_release": "RELOCATE",
    "receiver_display_name": "Detlef Schrempf",
    "receiver_id": "schrede01",
    "receiver_release_position": [
      0.0450000017881393,
      0.980000019073486
    ],
    "receiver_release_velocity": [
      0.0,
      0.0
    ],
    "receiver_role": "SPACER",
    "receiver_slot": "PF",
    "receiver_target_at_release": [
      0.0450000017881393,
      0.980000019073486
    ],
    "receiver_team": "CHF",
    "receiver_zone_at_release": "left_corner_three",
    "release_defender_distance_feet": 1.7663334608078,
    "release_defender_id": "denglu01",
    "release_defender_position": [
      0.0439687743782997,
      0.944726586341858
    ],
    "release_tick": 216,
    "resolver_lane_clearance_raw": 1.0,
    "role": "SPACER",
    "selected": "KICK_OUT",
    "shot_clock": 3.0,
    "shot_clock_seconds": 3.0,
    "shot_desirability": {
      "clock_tier": "VERY_LATE",
      "defender_gap_feet": 1.7663334608078,
      "desirable": false,
      "openness": 0.0,
      "quality": 0.175,
      "rating": 50.0,
      "rating_key": "shot-3pt",
      "zone": "left_corner_three"
    },
    "shot_desirable_guard": true,
    "shot_rating": 50.0,
    "shot_rating_present": false,
    "source_id": "jordami01",
    "speed_with_ball": 64,
    "target_selection": {},
    "three_point_rating": 50,
    "three_point_rating_source": "FALLBACK",
    "utilities": {
      "DRIVE": 0.412192238230375,
      "KICK_OUT": 0.696340832233429,
      "PASS_ROLLER": 0.0,
      "PULL_UP": -1.0,
      "RESET": 0.0975,
      "SHOOT_DECISION_REQUESTED": 0.5275
    },
    "zone": "left_corner_three"
  },
  "decision_latency_seconds": 0.0,
  "decision_latency_ticks": 0,
  "decision_margin": 0.168840832233429,
  "decision_tick": 249,
  "decision_utilities": {
    "DRIVE": 0.412192238230375,
    "KICK_OUT": 0.696340832233429,
    "PASS_ROLLER": 0.0,
    "PULL_UP": -1.0,
    "RESET": 0.0975,
    "SHOOT_DECISION_REQUESTED": 0.5275
  },
  "defender_distance_change_during_pass": 0.0,
  "defender_distance_change_to_decision": 0.0,
  "defense_recovered_during_flight": false,
  "defensive_team": "KYW",
  "drive_result": null,
  "drive_utility": 0.412192238230375,
  "finishing_rating": 65,
  "game_clock": 480.0,
  "game_seed": 850301,
  "immediate_creation_source": "DRIVE_KICK",
  "is_extra_pass": true,
  "made": null,
  "midrange_rating": 82,
  "nearest_defender_at_catch_distance_ft": 1.7663334608078,
  "nearest_defender_at_catch_id": "denglu01",
  "nearest_defender_at_catch_x": 0.0439687743782997,
  "nearest_defender_at_catch_y": 0.944726586341858,
  "nearest_defender_at_decision_distance_ft": 1.7663334608078,
  "nearest_defender_at_decision_id": "denglu01",
  "nearest_defender_at_release_distance_ft": 1.7663334608078,
  "nearest_defender_at_release_id": "denglu01",
  "nearest_defender_at_release_x": 0.0439687743782997,
  "nearest_defender_at_release_y": 0.944726586341858,
  "next_action_family": null,
  "next_action_number": null,
  "offensive_team": "CHF",
  "parent_side_catch_record_id": null,
  "pass_candidate_count": null,
  "pass_distance": 30.2869758605957,
  "pass_distance_feet": 30.2869758605957,
  "pass_lane_quality": null,
  "pass_purpose": "DRIVE_AND_KICK",
  "pass_release_tick": 216,
  "pass_start": [
    0.237136915326118,
    0.512795805931091
  ],
  "pass_start_x": 0.237136915326118,
  "pass_start_y": 0.512795805931091,
  "pass_target_id": "schrede01",
  "pass_target_rank": null,
  "pass_target_score": null,
  "pass_target_zone": "left_corner_three",
  "pass_utility": 0.696340832233429,
  "passer_id": "jordami01",
  "passer_team": "CHF",
  "passing_rating": 71,
  "period": 1,
  "possession_action_number": 1,
  "possession_id": "850301:1",
  "primary_action": "DRIVE_AND_KICK",
  "primary_defender_assignment": "schrede01",
  "primary_defender_id": "denglu01",
  "purpose": "DRIVE_AND_KICK",
  "receiver_action_at_pass_release": "RELOCATE",
  "receiver_action_at_release": "RELOCATE",
  "receiver_display_name": "Detlef Schrempf",
  "receiver_distance_moved_during_pass": 0.0,
  "receiver_id": "schrede01",
  "receiver_position_at_catch": [
    0.0450000017881393,
    0.980000019073486
  ],
  "receiver_position_at_pass_release": [
    0.0450000017881393,
    0.980000019073486
  ],
  "receiver_release_position": [
    0.0450000017881393,
    0.980000019073486
  ],
  "receiver_release_velocity": [
    0.0,
    0.0
  ],
  "receiver_role": "SPACER",
  "receiver_slot": "PF",
  "receiver_target_at_pass_release": [
    0.0450000017881393,
    0.980000019073486
  ],
  "receiver_target_at_release": [
    0.0450000017881393,
    0.980000019073486
  ],
  "receiver_team": "CHF",
  "receiver_x_at_catch": 0.0450000017881393,
  "receiver_y_at_catch": 0.980000019073486,
  "receiver_zone_at_catch": "left_corner_three",
  "receiver_zone_at_pass_release": "left_corner_three",
  "receiver_zone_at_release": "left_corner_three",
  "record_id": "SC_850301_0001",
  "release_defender_distance_feet": 1.7663334608078,
  "release_defender_id": "denglu01",
  "release_defender_position": [
    0.0439687743782997,
    0.944726586341858
  ],
  "release_tick": 216,
  "reset_utility": 0.0975,
  "resolver_lane_clearance_raw": 1.0,
  "resulting_pass_outcome": "CAUGHT",
  "resulting_pass_purpose": "EXTRA_PASS",
  "resulting_receiver_id": "birdla01",
  "resulting_receiver_zone": "left_wing_three",
  "schema_version": "8E.5.1",
  "second_best_utility": 0.5275,
  "selected_decision": "KICK_OUT",
  "selected_target_id": "birdla01",
  "selected_target_score": 0.969305070459843,
  "selected_target_zone": "left_wing_three",
  "shoot_utility": 0.5275,
  "shot_clock": 3.0,
  "shot_desirability": {
    "clock_tier": "VERY_LATE",
    "defender_gap_feet": 1.7663334608078,
    "desirable": false,
    "openness": 0.0,
    "quality": 0.175,
    "rating": 50.0,
    "rating_key": "shot-3pt",
    "zone": "left_corner_three"
  },
  "shot_id": null,
  "shot_outcome": null,
  "shot_rejection_reason": "PASS_HIGHER_UTILITY",
  "shot_value_from_catch_position": 3,
  "side_catch_chain_depth": 1,
  "source_id": "jordami01",
  "target_selection": {},
  "three_point_fallback_value": 50,
  "three_point_rating": 50,
  "three_point_rating_source": "FALLBACK",
  "winning_utility": 0.696340832233429
}
```

```json
{
  "action_1_record_id": "A1_850301_850301:1",
  "advantage_level": "GREAT",
  "advantage_score": 1.96972570309881,
  "ball_handling_rating": 79,
  "catch_defender_distance_feet": 11.4489650726318,
  "catch_defender_id": "denglu01",
  "catch_defender_position": [
    0.0447955019772053,
    0.973005056381226
  ],
  "catch_position": [
    0.160223692655563,
    0.899927377700806
  ],
  "catch_result": "SHOT_ATTEMPT",
  "catch_shot_value": 3,
  "catch_tick": 265,
  "catch_velocity": [
    0.0,
    0.0
  ],
  "catch_zone": "left_wing_three",
  "closeout": "distant",
  "contest_bucket_at_catch": "open",
  "contest_bucket_at_decision": "open",
  "contest_bucket_at_release": "open",
  "decision_context": {
    "advantage": {
      "clock_tier": "VERY_LATE",
      "handler_separation_feet": 11.4489650726318,
      "lane": 0.000593290780670941,
      "level": "GREAT",
      "open_teammate": 1.0,
      "rim_protection_feet": 6.37315559387207,
      "score": 1.96972570309881,
      "shot_clock_seconds": 3.0
    },
    "ball_handle": 79,
    "ball_handling_rating": 79,
    "catch_defender_distance_feet": 11.4489650726318,
    "catch_defender_id": "denglu01",
    "catch_defender_position": [
      0.0447955019772053,
      0.973005056381226
    ],
    "catch_position": [
      0.160223692655563,
      0.899927377700806
    ],
    "catch_shot_value": 3,
    "catch_tick": 265,
    "catch_velocity": [
      0.0,
      0.0
    ],
    "catch_zone": "left_wing_three",
    "closeout": "distant",
    "coaching_philosophy": "balanced",
    "contest": 0.0,
    "contest_bucket": "open",
    "decision_latency_ticks": 0,
    "decision_tick": 265,
    "defender_distance_feet": 11.4489650726318,
    "defender_id": "denglu01",
    "defensive_team": "KYW",
    "finishing_rating": 72,
    "game_clock": 480.0,
    "lane_clearance": 0.000593290780670941,
    "midrange_rating": 96,
    "nearest_rim_help": 0.0921176895499229,
    "pass_accuracy": 94,
    "pass_distance_feet": 11.5473041534424,
    "pass_start": [
      0.0450000017881393,
      0.980000019073486
    ],
    "passing_rating": 94,
    "period": 1,
    "position": [
      0.160223692655563,
      0.899927377700806
    ],
    "possession_id": "850301:1",
    "primary_defender_assignment": "birdla01",
    "primary_defender_id": "duncati01",
    "purpose": "EXTRA_PASS",
    "receiver_action_at_release": "RELOCATE",
    "receiver_display_name": "Larry Bird",
    "receiver_id": "birdla01",
    "receiver_release_position": [
      0.160223692655563,
      0.899927377700806
    ],
    "receiver_release_velocity": [
      0.0,
      0.0
    ],
    "receiver_role": "SPACER",
    "receiver_slot": "SF",
    "receiver_target_at_release": [
      0.159999996423721,
      0.899999976158142
    ],
    "receiver_team": "CHF",
    "receiver_zone_at_release": "left_wing_three",
    "release_defender_distance_feet": 11.1551685333252,
    "release_defender_id": "denglu01",
    "release_defender_position": [
      0.0439687743782997,
      0.944726586341858
    ],
    "release_tick": 249,
    "resolver_lane_clearance_raw": 1.0,
    "role": "SPACER",
    "selected": "SHOOT_DECISION_REQUESTED",
    "shot_clock": 3.0,
    "shot_clock_seconds": 3.0,
    "shot_desirability": {
      "clock_tier": "VERY_LATE",
      "defender_gap_feet": 11.4489650726318,
      "desirable": true,
      "openness": 1.0,
      "quality": 0.675,
      "rating": 50.0,
      "rating_key": "shot-3pt",
      "zone": "left_wing_three"
    },
    "shot_desirable_guard": true,
    "shot_rating": 50.0,
    "shot_rating_present": false,
    "source_id": "schrede01",
    "speed_with_ball": 64,
    "target_selection": {
      "details": {
        "birdla01": {
          "defender_gap_feet": 11.1551685333252,
          "lane_clearance_feet": 2.07767581939697,
          "lane_penalty": 0.168203365802765,
          "shot_quality": 0.675,
          "shot_rating": 50.0,
          "shot_zone": "left_wing_three"
        },
        "castlst01": {
          "defender_gap_feet": 12.1063022613525,
          "lane_clearance_feet": 2.68558573722839,
          "lane_penalty": 0.115011247992516,
          "shot_quality": 0.7765,
          "shot_rating": 79.0,
          "shot_zone": "right_wing_three"
        },
        "jordami01": {
          "defender_gap_feet": 1.88793087005615,
          "lane_clearance_feet": 3.02702641487122,
          "lane_penalty": 0.0851351886987686,
          "shot_quality": 0.3465,
          "shot_rating": 99.0,
          "shot_zone": "midrange"
        },
        "onealsh01": {
          "defender_gap_feet": 1.92360424995422,
          "lane_clearance_feet": 1.10240709781647,
          "lane_penalty": 0.253539378941059,
          "shot_quality": 0.1225,
          "shot_rating": 35.0,
          "shot_zone": "midrange"
        }
      },
      "passer_id": "schrede01",
      "reason": "receiver=birdla01 openness=0.125 distance=0.140",
      "receiver_id": "birdla01",
      "scores": {
        "birdla01": 0.969305070459843,
        "castlst01": 0.83434259095192,
        "jordami01": 0.520298660421372,
        "onealsh01": 0.406702607750893
      },
      "tick": 249
    },
    "three_point_rating": 50,
    "three_point_rating_source": "FALLBACK",
    "utilities": {
      "DRIVE": 0.412830607092939,
      "KICK_OUT": 0.702055832862854,
      "PASS_ROLLER": 0.0,
      "PULL_UP": -1.0,
      "RESET": 0.0975,
      "SHOOT_DECISION_REQUESTED": 0.8775
    },
    "zone": "left_wing_three"
  },
  "decision_latency_seconds": 0.0,
  "decision_latency_ticks": 0,
  "decision_margin": 0.175444167137146,
  "decision_tick": 265,
  "decision_utilities": {
    "DRIVE": 0.412830607092939,
    "KICK_OUT": 0.702055832862854,
    "PASS_ROLLER": 0.0,
    "PULL_UP": -1.0,
    "RESET": 0.0975,
    "SHOOT_DECISION_REQUESTED": 0.8775
  },
  "defender_distance_change_during_pass": 0.293796539306641,
  "defender_distance_change_to_decision": 0.293796539306641,
  "defense_recovered_during_flight": false,
  "defensive_team": "KYW",
  "drive_result": null,
  "drive_utility": 0.412830607092939,
  "finishing_rating": 72,
  "game_clock": 480.0,
  "game_seed": 850301,
  "immediate_creation_source": "EXTRA_PASS",
  "made": false,
  "midrange_rating": 96,
  "nearest_defender_at_catch_distance_ft": 11.4489650726318,
  "nearest_defender_at_catch_id": "denglu01",
  "nearest_defender_at_catch_x": 0.0447955019772053,
  "nearest_defender_at_catch_y": 0.973005056381226,
  "nearest_defender_at_decision_distance_ft": 11.4489650726318,
  "nearest_defender_at_decision_id": "denglu01",
  "nearest_defender_at_release_distance_ft": 11.1551685333252,
  "nearest_defender_at_release_id": "denglu01",
  "nearest_defender_at_release_x": 0.0439687743782997,
  "nearest_defender_at_release_y": 0.944726586341858,
  "next_action_family": null,
  "next_action_number": null,
  "offensive_team": "CHF",
  "parent_side_catch_record_id": "SC_850301_0001",
  "pass_candidate_count": 4,
  "pass_distance": 11.5473041534424,
  "pass_distance_feet": 11.5473041534424,
  "pass_lane_quality": 2.07767581939697,
  "pass_purpose": "EXTRA_PASS",
  "pass_release_tick": 249,
  "pass_start": [
    0.0450000017881393,
    0.980000019073486
  ],
  "pass_start_x": 0.0450000017881393,
  "pass_start_y": 0.980000019073486,
  "pass_target_id": "birdla01",
  "pass_target_rank": 1,
  "pass_target_score": 0.969305070459843,
  "pass_target_zone": "left_wing_three",
  "pass_utility": 0.702055832862854,
  "passer_id": "schrede01",
  "passer_team": "CHF",
  "passing_rating": 94,
  "period": 1,
  "possession_action_number": 1,
  "possession_id": "850301:1",
  "primary_action": "DRIVE_AND_KICK",
  "primary_defender_assignment": "birdla01",
  "primary_defender_id": "duncati01",
  "purpose": "EXTRA_PASS",
  "receiver_action_at_pass_release": "RELOCATE",
  "receiver_action_at_release": "RELOCATE",
  "receiver_display_name": "Larry Bird",
  "receiver_distance_moved_during_pass": 0.0,
  "receiver_id": "birdla01",
  "receiver_position_at_catch": [
    0.160223692655563,
    0.899927377700806
  ],
  "receiver_position_at_pass_release": [
    0.160223692655563,
    0.899927377700806
  ],
  "receiver_release_position": [
    0.160223692655563,
    0.899927377700806
  ],
  "receiver_release_velocity": [
    0.0,
    0.0
  ],
  "receiver_role": "SPACER",
  "receiver_slot": "SF",
  "receiver_target_at_pass_release": [
    0.159999996423721,
    0.899999976158142
  ],
  "receiver_target_at_release": [
    0.159999996423721,
    0.899999976158142
  ],
  "receiver_team": "CHF",
  "receiver_x_at_catch": 0.160223692655563,
  "receiver_y_at_catch": 0.899927377700806,
  "receiver_zone_at_catch": "left_wing_three",
  "receiver_zone_at_pass_release": "left_wing_three",
  "receiver_zone_at_release": "left_wing_three",
  "record_id": "SC_850301_0002",
  "release_defender_distance_feet": 11.1551685333252,
  "release_defender_id": "denglu01",
  "release_defender_position": [
    0.0439687743782997,
    0.944726586341858
  ],
  "release_tick": 249,
  "reset_utility": 0.0975,
  "resolver_lane_clearance_raw": 1.0,
  "resulting_pass_purpose": null,
  "resulting_receiver_id": null,
  "schema_version": "8E.5.1",
  "second_best_utility": 0.702055832862854,
  "selected_decision": "SHOOT_DECISION_REQUESTED",
  "shoot_utility": 0.8775,
  "shot_clock": 3.0,
  "shot_contest": 0.0,
  "shot_creation_source": "EXTRA_PASS",
  "shot_desirability": {
    "clock_tier": "VERY_LATE",
    "defender_gap_feet": 11.4489650726318,
    "desirable": true,
    "openness": 1.0,
    "quality": 0.675,
    "rating": 50.0,
    "rating_key": "shot-3pt",
    "zone": "left_wing_three"
  },
  "shot_id": "shot:1",
  "shot_outcome": {
    "action_number": 1,
    "assister_id": "schrede01",
    "attempt": {
      "block_probability": 0.0,
      "block_roll": -1.0,
      "blocked": false,
      "contest": 0.0,
      "defender_distance_feet": 11.4489650726318,
      "foul_probability": 0.0,
      "foul_roll": -1.0,
      "fouled": false,
      "made": false,
      "make_probability": 0.442896766662598,
      "make_roll": 0.915572881698608,
      "nearest_defender_id": "denglu01",
      "rating_key": "shot-3pt",
      "shooter_rating": 50,
      "shot_distance_feet": 24.7758083343506,
      "shot_family": "three",
      "shot_value": 3
    },
    "blocker_id": "",
    "creation": "drive_and_kick",
    "creation_source": "EXTRA_PASS",
    "event_source": "REAL_TIME",
    "fouled": false,
    "fouler_id": "",
    "kind": "shot",
    "made": false,
    "period": 1,
    "points": 3,
    "possession_id": "850301:1",
    "primary_action": "DRIVE_AND_KICK",
    "sequence": 3,
    "shooter_id": "birdla01",
    "shot_id": "shot:1",
    "shot_score_after": {
      "CHF": 0,
      "KYW": 0
    },
    "shot_score_before": {
      "CHF": 0,
      "KYW": 0
    },
    "shot_type": "three",
    "shot_zone": "left_wing_three",
    "team_code": "CHF",
    "transitions": [
      {
        "accepted": true,
        "consequence": {},
        "reason": "Field-goal attempt resolved.",
        "required_next_action": "",
        "state_changes": {
          "made": false,
          "points": 3,
          "team": "CHF"
        }
      }
    ]
  },
  "shot_rejection_reason": "SHOOT_SELECTED",
  "shot_value": 3,
  "shot_value_from_catch_position": 3,
  "shot_zone": "left_wing_three",
  "side_catch_chain_depth": 2,
  "source_id": "schrede01",
  "target_selection": {
    "details": {
      "birdla01": {
        "defender_gap_feet": 11.1551685333252,
        "lane_clearance_feet": 2.07767581939697,
        "lane_penalty": 0.168203365802765,
        "shot_quality": 0.675,
        "shot_rating": 50.0,
        "shot_zone": "left_wing_three"
      },
      "castlst01": {
        "defender_gap_feet": 12.1063022613525,
        "lane_clearance_feet": 2.68558573722839,
        "lane_penalty": 0.115011247992516,
        "shot_quality": 0.7765,
        "shot_rating": 79.0,
        "shot_zone": "right_wing_three"
      },
      "jordami01": {
        "defender_gap_feet": 1.88793087005615,
        "lane_clearance_feet": 3.02702641487122,
        "lane_penalty": 0.0851351886987686,
        "shot_quality": 0.3465,
        "shot_rating": 99.0,
        "shot_zone": "midrange"
      },
      "onealsh01": {
        "defender_gap_feet": 1.92360424995422,
        "lane_clearance_feet": 1.10240709781647,
        "lane_penalty": 0.253539378941059,
        "shot_quality": 0.1225,
        "shot_rating": 35.0,
        "shot_zone": "midrange"
      }
    },
    "passer_id": "schrede01",
    "reason": "receiver=birdla01 openness=0.125 distance=0.140",
    "receiver_id": "birdla01",
    "scores": {
      "birdla01": 0.969305070459843,
      "castlst01": 0.83434259095192,
      "jordami01": 0.520298660421372,
      "onealsh01": 0.406702607750893
    },
    "tick": 249
  },
  "three_point_fallback_value": 50,
  "three_point_rating": 50,
  "three_point_rating_source": "FALLBACK",
  "winning_utility": 0.8775
}
```

## L. Weak-shooter comparison

Strong open wing: castlst01 (79 DIRECT), right_wing_three, defender 15.19 ft, SHOOT_DECISION_REQUESTED, decision margin 0.019. Weak open wing: thompam01 (56 DIRECT), right_wing_three, defender 15.45 ft, KICK_OUT, decision margin 0.048. These are different players and opposing roster setups, not an isolated causal experiment or a balance conclusion.

## M. Low-clock comparison

Right wing 24 seconds: shoot 0.819; drive 0.509; kick-out 0.800. Three seconds: shoot 0.976; drive 0.509; kick-out 0.800. Both selected the shot; this is a controlled comparison only.

## N. Coaching comparison

At the controlled right wing, balanced selected SHOOT, bombs selected KICK_OUT, and paint selected DRIVE. The engine's actual utility maps and coaching labels are retained in the corresponding raw fixture traces.

## O. Attribution self-checks

Valid trace passed; wrong team, possession, seed, backwards tick, decreasing action, event after close, stale source at start, reused possession ID, and self-pass negative controls were rejected. A valid self-pass cannot be committed through world, ball-state, authority, or collector paths tested here.

## P. Source reconciliation

Focused tests reconciled live action/catch context, proposal, authoritative outcome and telemetry source for DRIVE_KICK, EXTRA_PASS, POST_KICK_OUT, PICK_AND_ROLL_POPPER and PUTBACK. The post and popper shots were autonomously selected after controlled basketball setup; the putback source test directly starts a shot to isolate stale-context precedence.

## Q. Audit non-interference

Enabled/disabled runs of the same compressed seed 850101 short game had identical authoritative outcomes, score {'CHF': 5, 'KYW': 6}, event identities/order and tick positions. Audit evaluation does not call the random generator. This is a focused determinism check, not an exhaustive proof for every state.

## R. Regression results

In the requested order: 8E.5 PASS (PID 70648), 8E.4.2 PASS (61708), 8E.3.2 PASS (15180), 8A PASS (57648), 8B PASS (50404), 8C PASS (14988), and 8D PASS (25632); every process exited 0. The separate integrity/source tests were integrated into 8E.5. The 8D process itself wrote a fresh [phase8d_validation_current.log](phase8d_validation_current.log) with matching START/END process identifier. The 8E.5 negative self-pass test intentionally reports an invariant error; Godot also reports pre-existing exit-time ObjectDB/resource-in-use cleanup warnings in these validators. No unexpected script or invariant errors were observed.

## S. Remaining limitations

No authentic-length runs were performed, so no claim is made about organic side attempts, authentic frequencies, full-game overhead, or balance. The mini trace is not representative. Missing decision/shot values stay null; fallback 3PT ratings are labeled, not treated as verified historical ratings. The existing resolver's raw pass-lane unit discrepancy was not changed. Exit-time resource cleanup warnings remain. Existing deterministic fixture IDs can repeat across separate runs sharing the same seed.

## Files changed

- [real_time_court_world.gd](game/realtime/real_time_court_world.gd)
- [real_time_ball_state.gd](game/realtime/real_time_ball_state.gd)
- [real_time_game_authority.gd](game/realtime/real_time_game_authority.gd)
- [phase8e1_telemetry.gd](game/realtime/phase8e1_telemetry.gd)
- [side_catch_audit.gd](game/realtime/side_catch_audit.gd)
- [phase8e5_validator.gd](game/realtime/phase8e5_validator.gd)
- [phase8d_validation_current.log](phase8d_validation_current.log) was generated by its validator.

No basketball balance constants or historical player data were changed. Correcting stale handler roles intentionally changes previously invalid self-pass selection.

## T. Recommendation


**READY FOR ONE AUTHENTIC SIDE-CATCH AUDIT GAME**


That game has not been started; explicit user authorization is required.
