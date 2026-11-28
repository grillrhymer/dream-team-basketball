class_name GameplayEventBuilder
extends RefCounted

const EventScript = preload("res://game/events/gameplay_event.gd")
const ChunkScript = preload("res://game/events/gameplay_event_chunk.gd")

const FLOW_NAMES = [
	"PRE_GAME", "PERIOD_START", "JUMP_BALL", "LIVE_BALL", "DEAD_BALL",
	"THROW_IN_PENDING", "FREE_THROW_PENDING", "TIMEOUT", "PERIOD_END",
	"HALFTIME", "OVERTIME_START", "GAME_FINAL",
]

var next_event_sequence: int = 0
var next_chunk_sequence: int = 0


func reset() -> void:
	next_event_sequence = 0
	next_chunk_sequence = 0


func build_chunk(
	outcome: Dictionary,
	before_snapshot: String,
	after_snapshot: String,
	simulation_step_sequence: int,
	substitutions: Array[Dictionary] = []
) -> Dictionary:
	var before = _parse_snapshot(before_snapshot)
	var after = _parse_snapshot(after_snapshot)
	var chunk = ChunkScript.new()
	chunk.sequence = next_chunk_sequence
	chunk.chunk_id = "chunk_%06d" % next_chunk_sequence
	chunk.simulation_step_sequence = simulation_step_sequence
	chunk.outcome_sequence = int(outcome.get("sequence", -1))
	for step_outcome in outcome.get("step_outcomes", []):
		chunk.outcome_sequences.append(int(step_outcome.get("sequence", -1)))
	if chunk.outcome_sequences.is_empty():
		chunk.outcome_sequences.append(chunk.outcome_sequence)
	chunk.outcome_kind = String(outcome.get("kind", ""))
	chunk.state_before = _compact_state(before)
	chunk.state_after = _compact_state(after)
	chunk.accepted_rule_transitions = _accepted_transitions(outcome, substitutions)
	var events: Array[Dictionary] = []
	var period = int(outcome.get("period", _period_number(after)))
	var clock_context = _outcome_clock_context(outcome, before, after)

	if String(before.get("phase", "")) == "pregame":
		_push_event(events, "game_start", before, after, chunk.sequence, period, "", "", "", {
			"home_team_code": _team_code_at(before, 0),
			"away_team_code": _team_code_at(before, 1),
		})
	var period_started = _period_start_pending(before)
	if period_started:
		_push_event(events, "period_start", before, after, chunk.sequence, period, "", "", "", {
			"period_type": "overtime" if String(after.get("phase", "")) == "overtime" else "regulation",
			"overtime_number": int(after.get("ot", 0)),
			"jump_ball_pending": bool(after.get("jump_ball_pending", false)),
		})
		_add_substitutions(events, substitutions, before, after, chunk.sequence, period)

	match String(outcome.get("kind", "")):
		"jump_ball":
			var jumpers: Array = outcome.get("jumpers", [])
			_push_event(events, "jump_ball", before, after, chunk.sequence, period,
				String(outcome.get("winner_team_code", "")), "", "", {
					"participant_ids": jumpers.duplicate(),
					"participant_team_codes": [_team_code_at(before, 0), _team_code_at(before, 1)],
					"winning_team_code": String(outcome.get("winner_team_code", "")),
				}, clock_context)
		"period_start":
			if not _pending_real_time_inbound(outcome, after):
				_add_inbound(events, outcome, before, after, chunk.sequence, period)
		"period_end":
			_push_event(events, "period_end", before, after, chunk.sequence, period, "", "", "", {
				"completed_period": period,
			})
			if bool(after.get("final", false)):
				var before_adjustments: Array = before.get("terminal_score_adjustments", [])
				var after_adjustments: Array = after.get("terminal_score_adjustments", [])
				if after_adjustments.size() > before_adjustments.size():
					_push_event(events, "score_adjustment", before, after, chunk.sequence, period,
						String(after_adjustments[-1].get("team_code", "")), "", "", {
							"adjustment": after_adjustments[-1].duplicate(true),
							"player_stat_credit": false,
						})
				_add_game_final(events, before, after, chunk.sequence, period)
			elif String(after.get("phase", "")) == "overtime" \
			and int(after.get("ot", 0)) > int(before.get("ot", 0)):
				_push_event(events, "overtime_start", before, after, chunk.sequence,
					_period_number(after), "", "", "", {
						"overtime_number": int(after.get("ot", 0)),
					})
		"clock_boundary":
			_push_event(events, "clock_boundary", before, after, chunk.sequence, period, "", "", "", {
				"boundary": String(outcome.get("boundary", "")),
				"elapsed_seconds": float(outcome.get("seconds", 0.0)),
			}, clock_context)
		"violation":
			var losing_team = String(before.get("possession", ""))
			var violation_restart: Array = []
			for key in ["restart", "inbound"]:
				if outcome.has(key):
					violation_restart.append(outcome[key])
			_push_event(events, "shot_clock_violation", before, after, chunk.sequence, period,
				losing_team, "", "", {
					"violation": String(outcome.get("violation", "")),
					"team_losing_possession": losing_team,
					"team_gaining_possession": String(after.get("restart_team", "")) if _pending_real_time_inbound(outcome, after) else String(after.get("possession", "")),
					"restart": _transition_with_reason(violation_restart),
				}, clock_context)
			if not _pending_real_time_inbound(outcome, after):
				_add_inbound(events, outcome, before, after, chunk.sequence, period)
		"turnover":
			_add_turnover(events, outcome, before, after, chunk.sequence, period, clock_context)
		"shooting_foul":
			if outcome.has("attempt"):
				var attempt = outcome.get("attempt", {}).duplicate(true)
				attempt["team_code"] = outcome.get("team_code", "")
				attempt["shooter_id"] = outcome.get("shooter_id", "")
				attempt["shot_type"] = outcome.get("shot_type", "")
				attempt["points"] = outcome.get("points", 0)
				attempt["fouler_id"] = outcome.get("fouler_id", "")
				attempt["fouled"] = true
				attempt["made"] = false
				attempt["attempt"] = outcome.get("attempt", {}).duplicate(true)
				_add_shot_attempt(events, attempt, before, after,
					chunk.sequence, period, clock_context)
			_add_foul(events, outcome, before, after, chunk.sequence, period)
			_add_free_throw_sequence(events, outcome, before, after, chunk.sequence, period)
		"foul":
			_add_foul(events, outcome, before, after, chunk.sequence, period)
		"offensive_foul":
			_add_foul(events, outcome, before, after, chunk.sequence, period)
			_add_turnover(events, {
				"team_code": outcome.get("team_code", ""),
				"player_id": outcome.get("player_id", ""),
				"turnover_type": "charge" if String(outcome.get("foul_type", "")) == "charge" else "offensive_foul",
				"attempt": outcome.get("attempt", {}),
			}, before, after, chunk.sequence, period, clock_context)
			if String(outcome.get("event_source", "")) == "REAL_TIME" and not _pending_real_time_inbound(outcome, after):
				_add_inbound(events, outcome, before, after, chunk.sequence, period)
		"and_one":
			var shot_sequence = _add_shot(events, outcome, before, after, chunk.sequence, period, clock_context)
			_add_foul(events, outcome, before, after, chunk.sequence, period)
			_add_free_throw_sequence(events, outcome, before, after, chunk.sequence, period, shot_sequence)
		"free_throw_attempt":
			_add_free_throw_attempt(events, outcome, before, after, chunk.sequence, period, clock_context)
		"shot":
			var resolved_shot_sequence = _add_shot(
				events, outcome, before, after, chunk.sequence, period, clock_context
			)
			if not String(outcome.get("blocker_id", "")).is_empty():
				var related_shot_sequence = resolved_shot_sequence \
					if String(outcome.get("event_source", "")) == "REAL_TIME" else -1
				_add_block(events, String(outcome.get("team_code", "")),
					String(outcome.get("shooter_id", "")), String(outcome.get("blocker_id", "")),
					related_shot_sequence, before, after, chunk.sequence, period, clock_context)
		"miss_and_rebound":
			var shot_data: Dictionary = outcome.get("shot", {})
			var missed_shot_sequence = _add_shot(events, shot_data, before, after, chunk.sequence, period, clock_context)
			_add_block_from_shot(events, shot_data, before, after, chunk.sequence, period, clock_context, missed_shot_sequence)
			_add_rebound(events, String(outcome.get("team_code", "")),
				String(outcome.get("player_id", "")), bool(outcome.get("offensive", false)),
				missed_shot_sequence, "field_goal_miss", before, after, chunk.sequence, period, clock_context)
		"loose_offensive_foul":
			var loose_offensive_shot: Dictionary = outcome.get("shot", {})
			var loose_offensive_shot_sequence = _add_shot(events, loose_offensive_shot, before, after, chunk.sequence, period, clock_context)
			_add_block_from_shot(events, loose_offensive_shot, before, after, chunk.sequence, period, clock_context, loose_offensive_shot_sequence)
			_add_foul(events, outcome, before, after, chunk.sequence, period)
			_add_turnover(events, {
				"team_code": outcome.get("team_code", ""),
				"player_id": outcome.get("player_id", ""),
				"turnover_type": "loose_offensive_foul",
			}, before, after, chunk.sequence, period, clock_context)
			_add_substitutions(events, substitutions, before, after, chunk.sequence, period)
		"loose_defensive_foul":
			var loose_defensive_shot: Dictionary = outcome.get("shot", {})
			var loose_defensive_shot_sequence = _add_shot(events, loose_defensive_shot, before, after, chunk.sequence, period, clock_context)
			_add_block_from_shot(events, loose_defensive_shot, before, after, chunk.sequence, period, clock_context, loose_defensive_shot_sequence)
			_add_foul(events, outcome, before, after, chunk.sequence, period)
			if outcome.has("free_throw_outcomes"):
				_add_free_throw_sequence(events, outcome, before, after, chunk.sequence, period, loose_defensive_shot_sequence)
			elif not String(outcome.get("rebounder_id", "")).is_empty():
				_add_rebound(events, String(outcome.get("team_code", "")),
					String(outcome.get("rebounder_id", "")), true, loose_defensive_shot_sequence,
					"retained_after_foul", before, after, chunk.sequence, period, clock_context)
			_add_substitutions(events, substitutions, before, after, chunk.sequence, period)
		"timeout":
			_push_event(events, "timeout", before, after, chunk.sequence, period,
				String(outcome.get("team_code", "")), "", "", {
					"accepted": true,
					"regulation_timeouts_used_before": _timeout_usage(before, String(outcome.get("team_code", ""))),
					"regulation_timeouts_used_after": _timeout_usage(after, String(outcome.get("team_code", ""))),
					"restart": _transition_with_reason(outcome.get("transitions", [])),
					"resulting_possession": String(after.get("possession", "")),
				})
		"timeout_resume":
			_push_event(events, "timeout_resume", before, after, chunk.sequence, period)
		"inbound":
			_add_inbound(events, outcome, before, after, chunk.sequence, period)
		"restart":
			var restart = _transition_with_reason(chunk.accepted_rule_transitions)
			_push_event(events, "restart", before, after, chunk.sequence, period,
				String(outcome.get("team_code", "")), "", "", restart)
			if not _pending_real_time_inbound(outcome, after):
				_add_inbound(events, outcome, before, after, chunk.sequence, period)
		"rebound":
			_add_rebound(events, String(outcome.get("team_code", "")),
				String(outcome.get("player_id", "")), bool(outcome.get("offensive", false)),
				-1, String(outcome.get("source", "free_throw_miss")),
				before, after, chunk.sequence, period, clock_context)
		"pass":
			_push_event(events, "pass_completed", before, after, chunk.sequence, period,
				String(outcome.get("team_code", "")), String(outcome.get("passer_id", "")),
				String(outcome.get("receiver_id", "")), {
					"passer_id": String(outcome.get("passer_id", "")),
					"receiver_id": String(outcome.get("receiver_id", "")),
					"purpose": String(outcome.get("purpose", "")),
					"attempt": outcome.get("attempt", {}).duplicate(true),
				}, clock_context)
		_:
			chunk.valid = false
			chunk.error = "Unsupported simulation outcome for GameplayEventBuilder: " \
				+ String(outcome.get("kind", ""))

	if not substitutions.is_empty() and not period_started \
	and String(outcome.get("kind", "")) not in ["loose_offensive_foul", "loose_defensive_foul"]:
		_add_substitutions(events, substitutions, before, after, chunk.sequence, period)

	var event_source = String(outcome.get("event_source", ""))
	if not event_source.is_empty():
		for event in events:
			var metadata: Dictionary = event.get("metadata", {}).duplicate(true)
			metadata["event_source"] = event_source
			event["metadata"] = metadata
	chunk.events = events
	next_chunk_sequence += 1
	return chunk.to_dictionary()


func _add_shot_attempt(
	events: Array[Dictionary],
	shot: Dictionary,
	before: Dictionary,
	after: Dictionary,
	chunk_sequence: int,
	period: int,
	clock_context: Dictionary
) -> int:
	var context: Dictionary = shot.get("attempt", shot).duplicate(true)
	var shooter_id = String(shot.get("shooter_id", context.get("shooter_id", "")))
	var team_code = String(shot.get("team_code", context.get("team_code", before.get("possession", ""))))
	var defender_id = String(shot.get("blocker_id", shot.get("fouler_id", "")))
	var metadata := {
		"shot_family": String(shot.get("shot_type", context.get("shot_family", context.get("shot_type", "")))),
		"shot_value": int(shot.get("points", context.get("shot_value", context.get("points", 0)))),
		"creation_family": String(shot.get("creation", "")),
		"attempt": context,
		"resolution": {
			"made": bool(shot.get("made", context.get("made", false))),
			"blocked": not defender_id.is_empty() and bool(context.get("blocked", not bool(shot.get("fouled", false)))),
			"fouled": bool(shot.get("fouled", context.get("fouled", false))),
		},
	}
	var event = _push_event(events, "shot_attempt", before, after, chunk_sequence, period,
		team_code, shooter_id, defender_id, metadata, clock_context)
	return int(event.get("sequence", -1))


func _add_shot(
	events: Array[Dictionary],
	shot: Dictionary,
	before: Dictionary,
	after: Dictionary,
	chunk_sequence: int,
	period: int,
	clock_context: Dictionary
) -> int:
	var shot_sequence = -1
	if String(shot.get("event_source", "")) == "REAL_TIME":
		shot_sequence = _add_shot_attempt(
			events, shot, before, after, chunk_sequence, period, clock_context
		)
	var made = bool(shot.get("made", false))
	var team_code = String(shot.get("team_code", before.get("possession", "")))
	var shooter_id = String(shot.get("shooter_id", ""))
	var assister_id = String(shot.get("assister_id", ""))
	var shot_type = String(shot.get("shot_type", ""))
	var points = int(shot.get("points", 0))
	var statistics = {
		"points": points if made else 0,
		"field_goal_attempts": 1,
		"field_goal_makes": 1 if made else 0,
		"three_point_attempts": 1 if shot_type == "three" else 0,
		"three_point_makes": 1 if made and shot_type == "three" else 0,
		"assists": 1 if made and not assister_id.is_empty() else 0,
	}
	var score_before = shot.get("shot_score_before", _scores(before))
	var score_after = shot.get("shot_score_after", _scores(after))
	var shot_metadata = {
			"statistical_event": "field_goal_attempt",
			"statistics": statistics,
			"shot_value": points,
			"shot_family": shot_type,
			"creation_family": String(shot.get("creation", "")),
			"putback": String(shot.get("creation", "")) == "putback",
			"made": made,
		}
	if not assister_id.is_empty():
		shot_metadata["assister_id"] = assister_id
	if not String(shot.get("blocker_id", "")).is_empty():
		shot_metadata["blocker_id"] = String(shot.get("blocker_id", ""))
	if shot.has("attempt"):
		shot_metadata["attempt"] = shot.get("attempt", {}).duplicate(true)
	var event = _push_event(events, "shot_made" if made else "shot_missed",
		before, after, chunk_sequence, period, team_code, shooter_id, assister_id,
		shot_metadata, clock_context, {
			"score_before": score_before,
			"score_after": score_after,
		})
	if shot_sequence >= 0:
		var metadata: Dictionary = event.get("metadata", {}).duplicate(true)
		metadata["related_attempt_sequence"] = shot_sequence
		event["metadata"] = metadata
	return int(event.get("sequence", -1))


func _add_block_from_shot(
	events: Array[Dictionary],
	shot: Dictionary,
	before: Dictionary,
	after: Dictionary,
	chunk_sequence: int,
	period: int,
	clock_context: Dictionary,
	shot_sequence: int
) -> void:
	var blocker_id = String(shot.get("blocker_id", ""))
	if blocker_id.is_empty():
		return
	var offense_team = String(before.get("possession", ""))
	_add_block(events, offense_team, String(shot.get("shooter_id", "")), blocker_id,
		shot_sequence, before, after, chunk_sequence, period, clock_context)


func _add_block(
	events: Array[Dictionary],
	offense_team: String,
	shooter_id: String,
	blocker_id: String,
	shot_sequence: int,
	before: Dictionary,
	after: Dictionary,
	chunk_sequence: int,
	period: int,
	clock_context: Dictionary
) -> void:
	_push_event(events, "block", before, after, chunk_sequence, period,
		_opponent(offense_team, before), blocker_id, shooter_id, {
			"offensive_team_code": offense_team,
			"defensive_team_code": _opponent(offense_team, before),
			"shooter_id": shooter_id,
			"related_shot_sequence": shot_sequence,
			"statistical_event": "block",
			"statistics": {"blocks": 1},
		}, clock_context)


func _add_rebound(
	events: Array[Dictionary],
	team_code: String,
	rebounder_id: String,
	offensive: bool,
	related_event_sequence: int,
	source: String,
	before: Dictionary,
	after: Dictionary,
	chunk_sequence: int,
	period: int,
	clock_context: Dictionary
) -> void:
	_push_event(events, "rebound", before, after, chunk_sequence, period, team_code,
		rebounder_id, "", {
			"rebound_type": "offensive" if offensive else "defensive",
			"offensive": offensive,
			"related_event_sequence": related_event_sequence,
			"source": source,
			"possession_before": String(before.get("possession", "")),
			"possession_after": String(after.get("possession", "")),
			"shot_clock_after": float(after.get("shot", 0.0)),
			"statistical_event": "rebound",
			"statistics": {
				"rebounds": 1,
				"offensive_rebounds": 1 if offensive else 0,
				"defensive_rebounds": 0 if offensive else 1,
			},
		}, clock_context)


func _add_turnover(
	events: Array[Dictionary],
	outcome: Dictionary,
	before: Dictionary,
	after: Dictionary,
	chunk_sequence: int,
	period: int,
	clock_context: Dictionary
) -> void:
	var losing_team = String(outcome.get("team_code", before.get("possession", "")))
	var gaining_team = String(outcome.get("defense_team_code", _opponent(losing_team, before)))
	var turnover_player = String(outcome.get("player_id", outcome.get("handler_id", "")))
	var stealer_id = String(outcome.get("stealer_id", ""))
	var turnover_metadata = {
		"team_losing_possession": losing_team,
		"team_gaining_possession": gaining_team,
		"turnover_type": String(outcome.get("turnover_type", "live_ball")),
		"charge": String(outcome.get("turnover_type", "")) == "charge",
		"statistical_event": "turnover",
		"statistics": {"turnovers": 1},
	}
	if not stealer_id.is_empty():
		turnover_metadata["stealer_id"] = stealer_id
	if not (outcome.get("attempt", {}) as Dictionary).is_empty():
		turnover_metadata["attempt"] = outcome.get("attempt", {}).duplicate(true)
	_push_event(events, "turnover", before, after, chunk_sequence, period,
		losing_team, turnover_player, "", turnover_metadata, clock_context)
	if not stealer_id.is_empty():
		_push_event(events, "steal", before, after, chunk_sequence, period,
			gaining_team, stealer_id, turnover_player, {
				"turnover_player_id": turnover_player,
				"statistical_event": "steal",
				"statistics": {"steals": 1},
			}, clock_context)


func _add_foul(
	events: Array[Dictionary],
	outcome: Dictionary,
	before: Dictionary,
	after: Dictionary,
	chunk_sequence: int,
	period: int
) -> void:
	var kind = String(outcome.get("kind", ""))
	var foul_family = String(outcome.get("foul_family", ""))
	if foul_family.is_empty():
		match kind:
			"shooting_foul":
				foul_family = "shooting"
			"and_one":
				foul_family = "and-one"
			"offensive_foul":
				foul_family = "offensive"
			"loose_offensive_foul":
				foul_family = "loose-offensive"
			"loose_defensive_foul":
				foul_family = "loose-defensive"
	var foul_team = String(outcome.get("fouling_team_code", ""))
	if foul_team.is_empty():
		foul_team = String(outcome.get("team_code", ""))
		if foul_family in ["shooting", "and-one", "loose-defensive"]:
			foul_team = _opponent(String(outcome.get("team_code", before.get("possession", ""))), before)
	var fouler_id = String(outcome.get("fouler_id", outcome.get("player_id", "")))
	var fouled_player_id = String(outcome.get("shooter_id", outcome.get("defender_id", "")))
	var changes = _find_foul_changes(outcome, foul_family)
	var attempts_awarded = int(outcome.get("free_throws", outcome.get("free_throw_outcomes", []).size()))
	_push_event(events, "foul", before, after, chunk_sequence, period, foul_team,
		fouler_id, fouled_player_id, {
			"foul_family": foul_family,
			"foul_type": String(outcome.get("foul_type", foul_family)),
			"fouling_player_id": fouler_id,
			"fouled_player_id": fouled_player_id,
			"team_foul_count_after": int(changes.get("team_fouls", 0)),
			"player_foul_total_after": int(changes.get("player_fouls", 0)),
			"penalty_in_effect": bool(changes.get("penalty", false)),
			"counts_as_team_foul": bool(changes.get("team_foul_counted", foul_family != "offensive")),
			"free_throws_awarded": attempts_awarded if attempts_awarded > 0 else (1 if kind == "and_one" else 0),
			"charge": String(outcome.get("foul_type", "")) == "charge",
			"resulting_flow": _flow_name(int(after.get("flow", -1))),
			"restart_after": _restart_summary(after),
			"statistical_event": "personal_foul",
			"statistics": {"personal_fouls": 1},
		})
	if bool(changes.get("disqualified", false)):
		_push_event(events, "player_disqualified", before, after, chunk_sequence, period,
			foul_team, fouler_id, "", {
				"foul_total": int(changes.get("player_fouls", 0)),
			})


func _add_free_throw_sequence(
	events: Array[Dictionary],
	outcome: Dictionary,
	before: Dictionary,
	after: Dictionary,
	chunk_sequence: int,
	period: int,
	related_event_sequence: int = -1
) -> void:
	var attempts: Array = outcome.get("free_throw_outcomes", [])
	var team_code = String(outcome.get("team_code", ""))
	var shooter_id = String(outcome.get("shooter_id", ""))
	var total = int(outcome.get("free_throws", attempts.size()))
	var last_event_sequence = related_event_sequence
	for index in range(attempts.size()):
		var attempt: Dictionary = attempts[index]
		var made = bool(attempt.get("made", false))
		var score_before = attempt.get("score_before", _scores(before))
		var score_after = attempt.get("score_after", _scores(after))
		var event = _push_event(events, "free_throw_made" if made else "free_throw_missed",
			before, after, chunk_sequence, period, team_code, shooter_id, "", {
				"attempt_number": int(attempt.get("attempt", index + 1)),
				"total_attempts": total,
				"made": made,
				"final_attempt": int(attempt.get("attempt", index + 1)) == total,
				"resulting_flow": String(attempt.get("flow_after", _flow_name(int(after.get("flow", -1))))),
				"resulting_possession": String(attempt.get("possession_after", after.get("possession", ""))),
				"related_event_sequence": last_event_sequence,
				"statistical_event": "free_throw_attempt",
				"statistics": {
					"free_throw_attempts": 1,
					"free_throw_makes": 1 if made else 0,
					"points": 1 if made else 0,
				},
			}, {}, {
				"score_before": score_before,
				"score_after": score_after,
				"game_clock_seconds": float(after.get("clock", 0.0)),
				"shot_clock_seconds": float(after.get("shot", 0.0)),
			})
		last_event_sequence = int(event.get("sequence", -1))
	for continuation in outcome.get("continuations", []):
		if String(continuation.get("kind", "")) == "rebound":
			_add_rebound(events, String(continuation.get("team_code", "")),
				String(continuation.get("player_id", "")), bool(continuation.get("offensive", false)),
				last_event_sequence, "free_throw_miss", before, after, chunk_sequence, period, {})
	if not attempts.is_empty():
		_push_event(events, "free_throw_sequence_complete", before, after, chunk_sequence,
			period, team_code, shooter_id, "", {
				"attempts": attempts.size(),
				"total_attempts": total,
				"final_flow": _flow_name(int(after.get("flow", -1))),
				"final_possession": String(after.get("possession", "")),
			})


func _add_free_throw_attempt(
	events: Array[Dictionary],
	outcome: Dictionary,
	before: Dictionary,
	after: Dictionary,
	chunk_sequence: int,
	period: int,
	clock_context: Dictionary
) -> void:
	var attempt: Dictionary = outcome.get("attempt", {})
	var made = bool(attempt.get("made", false))
	var attempt_number = int(outcome.get("attempt_number", 0))
	var total = int(outcome.get("total_attempts", attempt_number))
	_push_event(events, "free_throw_made" if made else "free_throw_missed",
		before, after, chunk_sequence, period, String(outcome.get("team_code", "")),
		String(outcome.get("shooter_id", "")), "", {
			"attempt_number": attempt_number,
			"total_attempts": total,
			"made": made,
			"final_attempt": attempt_number == total,
			"probability": float(attempt.get("probability", 0.0)),
			"roll": float(attempt.get("roll", -1.0)),
			"rating": int(attempt.get("rating", 0)),
			"resulting_flow": _flow_name(int(after.get("flow", -1))),
			"resulting_possession": String(after.get("possession", "")),
			"statistical_event": "free_throw_attempt",
			"statistics": {
				"free_throw_attempts": 1,
				"free_throw_makes": 1 if made else 0,
				"points": 1 if made else 0,
			},
		}, clock_context)
	if attempt_number == total:
		_push_event(events, "free_throw_sequence_complete", before, after, chunk_sequence,
			period, String(outcome.get("team_code", "")), String(outcome.get("shooter_id", "")),
			"", {
				"attempts": total,
				"total_attempts": total,
				"final_flow": _flow_name(int(after.get("flow", -1))),
				"final_possession": String(after.get("possession", "")),
			}, clock_context)


func _pending_real_time_inbound(outcome: Dictionary, after: Dictionary) -> bool:
	return String(outcome.get("event_source", "")) == "REAL_TIME" \
		and _flow_name(int(after.get("flow", -1))) == "THROW_IN_PENDING"


func _add_inbound(
	events: Array[Dictionary],
	outcome: Dictionary,
	before: Dictionary,
	after: Dictionary,
	chunk_sequence: int,
	period: int
) -> void:
	var transitions: Array = outcome.get("transitions", [])
	for key in ["transition", "restart", "inbound_transition"]:
		if outcome.has(key):
			transitions.append(outcome[key])
	var inbound_result: Dictionary = outcome.get("inbound", {})
	var inbound_outcome: Dictionary = inbound_result.get("outcome", {})
	if inbound_outcome.has("transition"):
		transitions.append(inbound_outcome.transition)
	if outcome.has("transition"):
		transitions.append(outcome.transition)
	if outcome.has("inbound_transition"):
		transitions.append(outcome.inbound_transition)
	var restart_info = _transition_with_reason(transitions)
	var restart_before = _restart_summary(before)
	if restart_info.is_empty():
		restart_info = restart_before
	_push_event(events, "inbound", before, after, chunk_sequence, period,
		String(outcome.get("team_code", after.get("possession", ""))), "", "", {
			"restart_reason": String(restart_info.get("reason", restart_info.get("restart_reason", ""))),
			"restart_spot": String(restart_info.get("spot", restart_info.get("restart_spot", ""))),
			"resulting_possession": String(after.get("possession", "")),
		})


func _add_game_final(
	events: Array[Dictionary],
	before: Dictionary,
	after: Dictionary,
	chunk_sequence: int,
	period: int
) -> void:
	var scores = _scores(after)
	_push_event(events, "game_final", before, after, chunk_sequence, period, "", "", "", {
		"home_team_code": _team_code_at(after, 0),
		"away_team_code": _team_code_at(after, 1),
		"home_score": int(scores.get(_team_code_at(after, 0), 0)),
		"away_score": int(scores.get(_team_code_at(after, 1), 0)),
		"winner_team_code": String(after.get("winner", "")),
		"completed_period": period,
		"authoritative_final": bool(after.get("final", false)),
		"score_adjustments": after.get("terminal_score_adjustments", []).duplicate(true),
	})


func _add_substitutions(
	events: Array[Dictionary],
	substitutions: Array[Dictionary],
	before: Dictionary,
	after: Dictionary,
	chunk_sequence: int,
	period: int
) -> void:
	for change in substitutions:
		var transition = change.get("transition", {})
		if not bool(transition.get("accepted", false)):
			continue
		var team_code = String(change.get("team_code", ""))
		var outgoing_id = String(change.get("out", ""))
		var incoming_id = String(change.get("in", ""))
		_push_event(events, "substitution", before, after, chunk_sequence, period,
			team_code, outgoing_id, incoming_id, {
				"player_out_id": outgoing_id,
				"player_in_id": incoming_id,
				"reason": String(change.get("reason", "")),
				"active_player_ids_after": _active_ids(after, team_code),
			})


func _push_event(
	events: Array[Dictionary],
	kind: String,
	before: Dictionary,
	after: Dictionary,
	chunk_sequence: int,
	period: int,
	team_code: String = "",
	player_id: String = "",
	secondary_player_id: String = "",
	metadata: Dictionary = {},
	clock_context: Dictionary = {},
	overrides: Dictionary = {}
) -> Dictionary:
	var event = EventScript.new()
	event.event_id = "event_%06d" % next_event_sequence
	event.sequence = next_event_sequence
	event.chunk_sequence = chunk_sequence
	event.kind = kind
	event.period = period
	event.phase = String(after.get("phase", before.get("phase", "")))
	event.game_clock_seconds = float(clock_context.get("game_clock_seconds", after.get("clock", 0.0)))
	event.shot_clock_seconds = float(clock_context.get("shot_clock_seconds", after.get("shot", 0.0)))
	event.team_code = team_code
	event.opponent_team_code = _opponent(team_code, after if not after.is_empty() else before) if not team_code.is_empty() else ""
	event.player_id = player_id
	event.secondary_player_id = secondary_player_id
	event.involved_player_ids = _valid_ids([player_id, secondary_player_id] + metadata.get("participant_ids", []))
	event.score_before = (overrides.get("score_before", _scores(before)) as Dictionary).duplicate(true)
	event.score_after = (overrides.get("score_after", _scores(after)) as Dictionary).duplicate(true)
	event.possession_before = String(before.get("possession", ""))
	event.possession_after = String(after.get("possession", ""))
	event.flow_before = _flow_name(int(before.get("flow", -1)))
	event.flow_after = _flow_name(int(after.get("flow", -1)))
	event.ball_state_before = _ball_state(event.flow_before)
	event.ball_state_after = _ball_state(event.flow_after)
	event.restart_before = _restart_summary(before)
	event.restart_after = _restart_summary(after)
	event.metadata = metadata.duplicate(true)
	var event_dictionary = event.to_dictionary()
	events.append(event_dictionary)
	next_event_sequence += 1
	return event_dictionary


func _accepted_transitions(outcome: Dictionary, substitutions: Array[Dictionary]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	_collect_transitions(outcome, result)
	_collect_transitions(substitutions, result)
	return result


func _collect_transitions(value, result: Array[Dictionary]) -> void:
	if typeof(value) == TYPE_ARRAY:
		for item in value:
			_collect_transitions(item, result)
		return
	if typeof(value) != TYPE_DICTIONARY:
		return
	var item: Dictionary = value
	if item.has("accepted") and bool(item.get("accepted", false)) and item.has("state_changes"):
		result.append({
			"accepted": true,
			"reason": String(item.get("reason", "")),
			"state_changes": (item.get("state_changes", {}) as Dictionary).duplicate(true),
			"required_next_action": String(item.get("required_next_action", "")),
			"consequence": (item.get("consequence", {}) as Dictionary).duplicate(true),
		})
	for key in [
		"transition", "transitions", "inbound", "inbound_transition", "outcome",
		"continuations", "restart", "period_start_transition",
	]:
		if item.has(key):
			_collect_transitions(item[key], result)


func _find_foul_changes(value, foul_family: String) -> Dictionary:
	if typeof(value) == TYPE_ARRAY:
		for item in value:
			var found = _find_foul_changes(item, foul_family)
			if not found.is_empty():
				return found
		return {}
	if typeof(value) != TYPE_DICTIONARY:
		return {}
	var item: Dictionary = value
	if item.has("state_changes"):
		var changes: Dictionary = item.state_changes
		if changes.has("foul_family") and String(changes.foul_family) == foul_family:
			return changes
		if changes.has("foul") and typeof(changes.foul) == TYPE_DICTIONARY:
			var foul_changes: Dictionary = changes.foul
			if String(foul_changes.get("foul_family", "")) == foul_family:
				return foul_changes
	for key in ["transition", "transitions"]:
		if item.has(key):
			var found = _find_foul_changes(item[key], foul_family)
			if not found.is_empty():
				return found
	return {}


func _transition_with_reason(transitions: Array) -> Dictionary:
	for transition in transitions:
		var changes = transition.get("state_changes", {})
		if changes.has("reason") or changes.has("spot"):
			return {
				"reason": String(changes.get("reason", "")),
				"spot": String(changes.get("spot", "")),
				"team": String(changes.get("team", "")),
			}
	return {}


func _parse_snapshot(snapshot: String) -> Dictionary:
	if snapshot.is_empty():
		return {}
	var value = JSON.parse_string(snapshot)
	return value if typeof(value) == TYPE_DICTIONARY else {}


func _compact_state(snapshot: Dictionary) -> Dictionary:
	var active: Dictionary = {}
	var player_fouls: Dictionary = {}
	var team_fouls: Dictionary = {}
	var timeouts: Dictionary = {}
	var team_codes: Array[String] = []
	var pfa_codes: Dictionary = {}
	for team in snapshot.get("teams", []):
		var code = String(team.get("team", ""))
		if code.is_empty():
			continue
		team_codes.append(code)
		pfa_codes[code] = String(team.get("pfa_team", ""))
		active[code] = (team.get("active", []) as Array).duplicate()
		player_fouls[code] = (team.get("player_fouls", {}) as Dictionary).duplicate(true)
		team_fouls[code] = {
			"regulation": (team.get("team_fouls_regulation", []) as Array).duplicate(),
			"overtime": (team.get("team_fouls_overtime", []) as Array).duplicate(),
		}
		timeouts[code] = {
			"regulation": int(team.get("timeouts_regulation", 0)),
			"fourth": int(team.get("timeouts_fourth", 0)),
			"late_fourth": int(team.get("timeouts_late_fourth", 0)),
			"overtime": int(team.get("timeouts_overtime", 0)),
		}
	return {
		"period": _period_number(snapshot),
		"phase": String(snapshot.get("phase", "")),
		"game_clock_seconds": float(snapshot.get("clock", 0.0)),
		"shot_clock_seconds": float(snapshot.get("shot", 0.0)),
		"score": _scores(snapshot),
		"possession_team_code": String(snapshot.get("possession", "")),
		"flow": _flow_name(int(snapshot.get("flow", -1))),
		"active_player_ids": active,
		"player_fouls": player_fouls,
		"team_fouls": team_fouls,
		"timeouts": timeouts,
		"restart": _restart_summary(snapshot),
		"team_codes": team_codes,
		"pfa_team_codes": pfa_codes,
		"final": bool(snapshot.get("final", false)),
		"winner_team_code": String(snapshot.get("winner", "")),
		"terminal_score_adjustments": snapshot.get("terminal_score_adjustments", []).duplicate(true),
	}


func _outcome_clock_context(outcome: Dictionary, before: Dictionary, after: Dictionary) -> Dictionary:
	if not outcome.has("seconds"):
		return {}
	var elapsed = float(outcome.get("seconds", 0.0))
	return {
		"game_clock_seconds": maxf(0.0, float(before.get("clock", 0.0)) - elapsed),
		"shot_clock_seconds": maxf(0.0, float(before.get("shot", 0.0)) - elapsed),
	}


func _period_start_pending(snapshot: Dictionary) -> bool:
	var flow = _flow_name(int(snapshot.get("flow", -1)))
	return String(snapshot.get("phase", "")) == "pregame" \
		or flow in ["PERIOD_START", "HALFTIME", "OVERTIME_START"]


func _period_number(snapshot: Dictionary) -> int:
	if String(snapshot.get("phase", "")) == "overtime":
		return 4 + int(snapshot.get("ot", 0))
	if String(snapshot.get("phase", "")) == "final" and int(snapshot.get("ot", 0)) > 0:
		return 4 + int(snapshot.get("ot", 0))
	return int(snapshot.get("period", -1)) + 1


func _scores(snapshot: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for team in snapshot.get("teams", []):
		var code = String(team.get("team", ""))
		if not code.is_empty():
			result[code] = int(team.get("score", 0))
	return result


func _team_code_at(snapshot: Dictionary, index: int) -> String:
	var teams: Array = snapshot.get("teams", [])
	return String(teams[index].get("team", "")) if index >= 0 and index < teams.size() else ""


func _opponent(team_code: String, snapshot: Dictionary) -> String:
	for team in snapshot.get("teams", []):
		var code = String(team.get("team", ""))
		if not code.is_empty() and code != team_code:
			return code
	return ""


func _flow_name(flow: int) -> String:
	return FLOW_NAMES[flow] if flow >= 0 and flow < FLOW_NAMES.size() else ""


func _ball_state(flow: String) -> String:
	if flow == "LIVE_BALL":
		return "live"
	if flow == "GAME_FINAL":
		return "final"
	if flow == "PRE_GAME":
		return "not_started"
	return "dead"


func _restart_summary(snapshot: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for pair in [
		["reason", "restart"],
		["team_code", "restart_team"],
		["spot", "restart_spot"],
		["stoppage_reason", "stoppage"],
	]:
		var value = String(snapshot.get(pair[1], ""))
		if not value.is_empty():
			result[pair[0]] = value
	return result


func _active_ids(snapshot: Dictionary, team_code: String) -> Array:
	for team in snapshot.get("teams", []):
		if String(team.get("team", "")) == team_code:
			return (team.get("active", []) as Array).duplicate()
	return []


func _timeout_usage(snapshot: Dictionary, team_code: String) -> Dictionary:
	for team in snapshot.get("teams", []):
		if String(team.get("team", "")) == team_code:
			return {
				"regulation": int(team.get("timeouts_regulation", 0)),
				"fourth": int(team.get("timeouts_fourth", 0)),
				"late_fourth": int(team.get("timeouts_late_fourth", 0)),
				"overtime": int(team.get("timeouts_overtime", 0)),
			}
	return {}


func _valid_ids(values: Array) -> Array[String]:
	var result: Array[String] = []
	for value in values:
		var player_id = String(value)
		if not player_id.is_empty() and not player_id in result:
			result.append(player_id)
	return result
