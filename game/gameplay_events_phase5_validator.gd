extends Node

const DraftServiceScript = preload("res://data/draft_roster_service.gd")
const CoachingServiceScript = preload("res://coaching/coaching_service.gd")
const RulesConfigScript = preload("res://game/models/rules_config.gd")
const SimulationScript = preload("res://game/basketball_simulation.gd")

const BOX_STAT_KEYS = [
	"points", "fgm", "fga", "three_made", "three_attempted", "ftm", "fta",
	"rebounds", "offensive_rebounds", "defensive_rebounds", "assists", "steals",
	"blocks", "turnovers", "personal_fouls",
]

var log_file: FileAccess


func _ready() -> void:
	log_file = FileAccess.open("user://phase5_validation.log", FileAccess.WRITE)
	_log("PHASE 5 VALIDATION STARTED")
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_fail("The data repository is unavailable.")
		return

	var drafted = _build_real_game_inputs(repository)
	if drafted.is_empty():
		_fail("Could not construct real Phase 2 rosters and Phase 3 coaching.")
		return
	var home_roster = drafted.home_roster
	var away_roster = drafted.away_roster
	var home_coaching = drafted.home_coaching
	var away_coaching = drafted.away_coaching
	var config = RulesConfigScript.short_game(8.0)

	var full = _run_full(repository, home_roster, away_roster, home_coaching, away_coaching, 80123, config)
	if full == null:
		return
	var stepped = _run_stepped(repository, home_roster, away_roster, home_coaching, away_coaching, 80123, config)
	if stepped == null:
		return
	var repeated = _run_full(repository, home_roster, away_roster, home_coaching, away_coaching, 80123, config)
	if repeated == null:
		return

	var stream_valid = _validate_stream(full)
	_log("complete_event_stream=" + str(stream_valid))
	var step_full_parity = JSON.stringify(full.gameplay_events) == JSON.stringify(stepped.gameplay_events) \
		and JSON.stringify(full.event_chunks) == JSON.stringify(stepped.event_chunks)
	_log("step_full_event_parity=" + str(step_full_parity))
	var deterministic = JSON.stringify(full.gameplay_events) == JSON.stringify(repeated.gameplay_events) \
		and JSON.stringify(full.event_chunks) == JSON.stringify(repeated.event_chunks)
	_log("same_seed_event_determinism=" + str(deterministic))
	var box_score_valid = _validate_event_box_score(full)
	_log("event_box_score_reconciled=" + str(box_score_valid))
	var basketball_unchanged = _validate_phase4b_baseline(full)
	_log("phase4b_basketball_outcomes_unchanged=" + str(basketball_unchanged))
	var transition_checks = _validate_accepted_management_events(full)
	_log("accepted_timeout_substitution_foul_events=" + str(transition_checks))
	var timeout_validation = _validate_timeout_acceptance(
		repository, home_roster, away_roster, home_coaching, away_coaching, config
	)
	_log("timeout_request_acceptance_boundary=" + str(timeout_validation))
	var violation_validation = _validate_shot_clock_violation_event(
		repository, home_roster, away_roster, home_coaching, away_coaching, config
	)
	_log("shot_clock_violation_event=" + str(violation_validation))
	var overtime_valid = _validate_overtime_lifecycle(
		repository, home_roster, away_roster, home_coaching, away_coaching, config
	)
	_log("overtime_lifecycle=" + str(overtime_valid))

	var kind_counts = _kind_counts(full.gameplay_events)
	_log("seed=80123")
	_log("event_count=" + str(full.gameplay_events.size()))
	_log("chunk_count=" + str(full.event_chunks.size()))
	_log("outcome_count=" + str(full.outcomes.size()))
	_log("rng_draw_count=" + str(full.rng_draw_count))
	_log("final_score=" + str(full.final_score))
	_log("winner=" + full.winner_team_code)
	_log("event_kind_counts=" + str(kind_counts))
	_log("final_event=" + String(full.gameplay_events.back().get("kind", "")) if not full.gameplay_events.is_empty() else "final_event=missing")

	var pass_ok = stream_valid and step_full_parity and deterministic and box_score_valid \
		and basketball_unchanged and transition_checks and timeout_validation \
		and violation_validation and overtime_valid
	_log("phase5_result=" + ("PASS" if pass_ok else "FAIL"))
	if not pass_ok:
		push_error("PHASE 5 VALIDATION RESULT: FAIL")
	else:
		print("PHASE 5 VALIDATION RESULT: PASS")
	if log_file != null:
		log_file.flush()
		log_file.close()
	get_tree().quit()


func _build_real_game_inputs(repository) -> Dictionary:
	var draft = DraftServiceScript.new()
	draft.set_repository(repository)
	var nba_codes: Array[String] = []
	for code in (repository.seasons.get(2026, {}) as Dictionary).keys():
		nba_codes.append(String(code))
	nba_codes.sort()
	var rosters = draft.run_season_draft(nba_codes, 20261122)
	if rosters.size() < 2:
		return {}
	var home_roster = rosters[0]
	var away_roster = rosters[1]
	var coaching = CoachingServiceScript.new()
	coaching.set_repository(repository)
	var home_coaching = coaching.initialize_team_coaching(home_roster.pfa_team_code, home_roster.pfa_team_code)
	var away_coaching = coaching.initialize_team_coaching(away_roster.pfa_team_code, away_roster.pfa_team_code)
	coaching.set_preferred_rotation(home_coaching, home_roster)
	coaching.set_preferred_rotation(away_coaching, away_roster)
	return {
		"home_roster": home_roster,
		"away_roster": away_roster,
		"home_coaching": home_coaching,
		"away_coaching": away_coaching,
	}


func _run_full(repository, home_roster, away_roster, home_coaching, away_coaching, seed: int, config):
	var simulation = SimulationScript.new()
	simulation.set_repository(repository)
	var initialized = simulation.initialize_game(
		home_roster, away_roster, home_coaching, away_coaching, seed, config
	)
	if not initialized.accepted:
		_fail("Full event simulation initialization failed: " + str(initialized.issues))
		return null
	var result = simulation.simulate_to_completion()
	if not result.completed or not result.accepted:
		_fail("Full event simulation failed: " + result.error)
		return null
	return result


func _run_stepped(repository, home_roster, away_roster, home_coaching, away_coaching, seed: int, config):
	var simulation = SimulationScript.new()
	simulation.set_repository(repository)
	var initialized = simulation.initialize_game(
		home_roster, away_roster, home_coaching, away_coaching, seed, config
	)
	if not initialized.accepted:
		_fail("Step event simulation initialization failed: " + str(initialized.issues))
		return null
	for _index in range(10000):
		if simulation.game.final:
			break
		var step_result = simulation.step()
		if not bool(step_result.get("accepted", false)):
			_fail("Step event simulation failed: " + String(step_result.get("error", "")))
			return null
		if not step_result.has("event_chunk"):
			_fail("A completed simulation step did not return an event chunk.")
			return null
	var result = simulation.current_result()
	if not result.completed or not result.accepted:
		_fail("Step event simulation did not reach a final GameState.")
		return null
	return result


func _validate_stream(result) -> bool:
	var events: Array = result.gameplay_events
	var chunks: Array = result.event_chunks
	if events.is_empty() or chunks.is_empty() or chunks.size() > result.outcomes.size():
		_log("stream_sizes events=%d chunks=%d outcomes=%d" % [
			events.size(), chunks.size(), result.outcomes.size(),
		])
		return false
	var expected_event_sequence = 0
	var expected_step_sequence = 1
	var expected_outcome_sequence = 0
	var flattened: Array = []
	var ids: Dictionary = {}
	for index in range(chunks.size()):
		var chunk: Dictionary = chunks[index]
		if int(chunk.get("sequence", -1)) != index \
		or int(chunk.get("simulation_step_sequence", -1)) != expected_step_sequence \
		or not bool(chunk.get("valid", false)):
			return false
		expected_step_sequence += 1
		var outcome_sequences: Array = chunk.get("outcome_sequences", [])
		if outcome_sequences.is_empty() \
		or int(chunk.get("outcome_sequence", -1)) != int(outcome_sequences.back()):
			return false
		for outcome_sequence in outcome_sequences:
			if int(outcome_sequence) != expected_outcome_sequence:
				return false
			expected_outcome_sequence += 1
		var before: Dictionary = chunk.get("state_before", {})
		var after: Dictionary = chunk.get("state_after", {})
		if before.is_empty() or after.is_empty():
			return false
		for transition in chunk.get("accepted_rule_transitions", []):
			if not bool(transition.get("accepted", false)):
				return false
		for event in chunk.get("events", []):
			if int(event.get("sequence", -1)) != expected_event_sequence \
			or int(event.get("chunk_sequence", -1)) != index:
				return false
			expected_event_sequence += 1
			var event_id = String(event.get("event_id", ""))
			if event_id.is_empty() or ids.has(event_id):
				return false
			ids[event_id] = true
			if not _validate_event_references(event, chunk, result):
				_log("invalid_event_reference=" + str(event))
				return false
			if not _validate_event_score(event):
				_log("invalid_event_score=" + str(event))
				return false
			flattened.append(event)
	if JSON.stringify(flattened) != JSON.stringify(events):
		return false
	if expected_event_sequence != events.size() or expected_outcome_sequence != result.outcomes.size():
		return false

	var starts: Dictionary = {}
	var ends: Dictionary = {}
	var start_count = 0
	var final_count = 0
	for event_index in range(events.size()):
		var event: Dictionary = events[event_index]
		var kind = String(event.get("kind", ""))
		if kind == "game_start":
			start_count += 1
			if event_index != 0:
				return false
		elif kind == "period_start":
			starts[int(event.get("period", 0))] = event_index
		elif kind == "period_end":
			ends[int(event.get("period", 0))] = event_index
		elif kind == "game_final":
			final_count += 1
			if event_index != events.size() - 1:
				return false
			var final_state: Dictionary = chunks.back().get("state_after", {})
			if not bool(final_state.get("final", false)) \
			or String(event.metadata.get("winner_team_code", "")) != result.winner_team_code \
			or event.metadata.get("home_score", -1) != result.final_score.get(String(event.metadata.get("home_team_code", "")), -2) \
			or event.metadata.get("away_score", -1) != result.final_score.get(String(event.metadata.get("away_team_code", "")), -2):
				return false
	if start_count != 1 or final_count != 1:
		return false
	for period in [1, 2, 3, 4]:
		if not starts.has(period) or not ends.has(period) or starts[period] >= ends[period]:
			return false
	return String(events[0].get("kind", "")) == "game_start" \
		and String(events.back().get("kind", "")) == "game_final"


func _validate_event_references(event: Dictionary, chunk: Dictionary, result) -> bool:
	var players: Dictionary = result.box_score.get("players", {})
	var team_code = String(event.get("team_code", ""))
	if not team_code.is_empty() and not players.has(team_code):
		return false
	var ids: Array[String] = []
	for key in ["player_id", "secondary_player_id"]:
		var player_id = String(event.get(key, ""))
		if not player_id.is_empty():
			ids.append(player_id)
	for player_id in event.get("involved_player_ids", []):
		if not String(player_id).is_empty() and not String(player_id) in ids:
			ids.append(String(player_id))
	var all_roster_ids: Dictionary = {}
	for roster_team in players.keys():
		for player_id in (players[roster_team] as Dictionary).keys():
			all_roster_ids[String(player_id)] = true
	for player_id in ids:
		if not all_roster_ids.has(player_id):
			return false

	var kind = String(event.get("kind", ""))
	var active_map: Dictionary = chunk.state_before.get("active_player_ids", {})
	if kind in ["shot_made", "shot_missed", "rebound", "turnover", "steal", "block", "foul", "free_throw_made", "free_throw_missed"]:
		var active_ids: Array = active_map.get(team_code, [])
		if not String(event.get("player_id", "")) in active_ids:
			return false
	if kind == "jump_ball":
		var active_after: Dictionary = chunk.state_after.get("active_player_ids", {})
		var participants: Array = event.metadata.get("participant_ids", [])
		var participant_teams: Array = event.metadata.get("participant_team_codes", [])
		if participants.size() != participant_teams.size():
			return false
		for index in range(participants.size()):
			if not String(participants[index]) in active_after.get(String(participant_teams[index]), []):
				return false
	if kind == "timeout":
		if not bool(event.metadata.get("accepted", false)) or not _has_accepted_timeout(chunk, team_code):
			return false
	if kind == "substitution":
		var active_after_ids: Array = chunk.state_after.get("active_player_ids", {}).get(team_code, [])
		if not String(event.metadata.get("player_in_id", "")) in active_after_ids \
		or String(event.metadata.get("player_out_id", "")) in active_after_ids \
		or not _has_accepted_substitution(chunk, event):
			return false
	if kind == "foul" and not _has_accepted_foul(chunk, event):
		return false
	return true


func _has_accepted_substitution(chunk: Dictionary, event: Dictionary) -> bool:
	for transition in chunk.get("accepted_rule_transitions", []):
		var changes: Dictionary = transition.get("state_changes", {})
		if String(changes.get("out", "")) == String(event.metadata.get("player_out_id", "")) \
		and String(changes.get("in", "")) == String(event.metadata.get("player_in_id", "")):
			return true
	return false


func _has_accepted_foul(chunk: Dictionary, event: Dictionary) -> bool:
	var family = String(event.metadata.get("foul_family", ""))
	for transition in chunk.get("accepted_rule_transitions", []):
		var changes: Dictionary = transition.get("state_changes", {})
		if String(changes.get("foul_family", "")) == family:
			return true
		if changes.has("foul") and String(changes.foul.get("foul_family", "")) == family:
			return true
	return false


func _has_accepted_timeout(chunk: Dictionary, team_code: String) -> bool:
	for transition in chunk.get("accepted_rule_transitions", []):
		var changes: Dictionary = transition.get("state_changes", {})
		if String(transition.get("reason", "")) == "Timeout granted." \
		and String(changes.get("team", "")) == team_code:
			return true
	return false


func _validate_event_score(event: Dictionary) -> bool:
	var kind = String(event.get("kind", ""))
	var team_code = String(event.get("team_code", ""))
	if team_code.is_empty() or kind not in ["shot_made", "shot_missed", "free_throw_made", "free_throw_missed"]:
		return true
	var before: Dictionary = event.get("score_before", {})
	var after: Dictionary = event.get("score_after", {})
	var expected = int(event.metadata.get("shot_value", 0)) if kind == "shot_made" else 0
	if kind == "free_throw_made":
		expected = 1
	if int(after.get(team_code, 0)) - int(before.get(team_code, 0)) != expected:
		return false
	for other_team in before.keys():
		if other_team != team_code and int(after.get(other_team, 0)) != int(before[other_team]):
			return false
	return true


func _validate_event_box_score(result) -> bool:
	var player_box: Dictionary = result.box_score.get("players", {})
	var derived: Dictionary = {}
	for team_code in player_box.keys():
		derived[team_code] = {}
		for player_id in (player_box[team_code] as Dictionary).keys():
			var stats: Dictionary = {}
			for key in BOX_STAT_KEYS:
				stats[key] = 0
			derived[team_code][player_id] = stats
	for event in result.gameplay_events:
		var kind = String(event.get("kind", ""))
		var team_code = String(event.get("team_code", ""))
		var player_id = String(event.get("player_id", ""))
		if kind in ["shot_made", "shot_missed"]:
			var stats: Dictionary = event.metadata.get("statistics", {})
			_add_stat(derived, team_code, player_id, "points", int(stats.get("points", 0)))
			_add_stat(derived, team_code, player_id, "fgm", int(stats.get("field_goal_makes", 0)))
			_add_stat(derived, team_code, player_id, "fga", int(stats.get("field_goal_attempts", 0)))
			_add_stat(derived, team_code, player_id, "three_made", int(stats.get("three_point_makes", 0)))
			_add_stat(derived, team_code, player_id, "three_attempted", int(stats.get("three_point_attempts", 0)))
			var assister = String(event.metadata.get("assister_id", ""))
			if not assister.is_empty():
				_add_stat(derived, team_code, assister, "assists", int(stats.get("assists", 0)))
		elif kind in ["free_throw_made", "free_throw_missed"]:
			var free_throw_stats: Dictionary = event.metadata.get("statistics", {})
			_add_stat(derived, team_code, player_id, "ftm", int(free_throw_stats.get("free_throw_makes", 0)))
			_add_stat(derived, team_code, player_id, "fta", int(free_throw_stats.get("free_throw_attempts", 0)))
			_add_stat(derived, team_code, player_id, "points", int(free_throw_stats.get("points", 0)))
		elif kind == "rebound":
			var rebound_stats: Dictionary = event.metadata.get("statistics", {})
			for stat in ["rebounds", "offensive_rebounds", "defensive_rebounds"]:
				_add_stat(derived, team_code, player_id, stat, int(rebound_stats.get(stat, 0)))
			var before_possession = String(event.metadata.get("possession_before", event.get("possession_before", "")))
			var after_possession = String(event.metadata.get("possession_after", event.get("possession_after", "")))
			var is_offensive = bool(event.metadata.get("offensive", false))
			if is_offensive and (team_code != before_possession or team_code != after_possession):
				return false
			if not is_offensive and (team_code != after_possession or team_code == before_possession):
				return false
		elif kind == "turnover":
			_add_stat(derived, team_code, player_id, "turnovers", 1)
			if String(event.metadata.get("team_losing_possession", "")) != String(event.get("possession_before", "")) \
			or String(event.metadata.get("team_gaining_possession", "")) != String(event.get("possession_after", "")):
				return false
		elif kind == "steal":
			_add_stat(derived, team_code, player_id, "steals", 1)
		elif kind == "block":
			_add_stat(derived, team_code, player_id, "blocks", 1)
		elif kind == "foul":
			_add_stat(derived, team_code, player_id, "personal_fouls", 1)
	for team_code in player_box.keys():
		for player_id in (player_box[team_code] as Dictionary).keys():
			var actual: Dictionary = player_box[team_code][player_id]
			var expected: Dictionary = derived[team_code][player_id]
			for stat in BOX_STAT_KEYS:
				if int(actual.get(stat, 0)) != int(expected.get(stat, 0)):
					_log("box_discrepancy team=%s player=%s stat=%s actual=%d events=%d" % [
						team_code, player_id, stat, int(actual.get(stat, 0)), int(expected.get(stat, 0)),
					])
					return false
	for team_code in result.final_score.keys():
		var derived_points = 0
		for line in (derived[team_code] as Dictionary).values():
			derived_points += int(line.get("points", 0))
		var adjustment_points = 0
		for adjustment in result.score_adjustments:
			if String(adjustment.get("team_code", "")) == String(team_code):
				adjustment_points += int(adjustment.get("points", 0))
		if derived_points + adjustment_points != int(result.final_score[team_code]):
			_log("team_score_discrepancy team=%s events=%d adjustment=%d final=%d" % [
				team_code, derived_points, adjustment_points, int(result.final_score[team_code]),
			])
			return false
	return true


func _validate_phase4b_baseline(result) -> bool:
	var expected = {
		"points": 111, "fgm": 48, "fga": 90, "three_made": 8, "three_attempted": 16,
		"ftm": 7, "fta": 9, "assists": 25, "turnovers": 17, "steals": 11,
		"blocks": 2, "rebounds": 43, "offensive_rebounds": 13, "personal_fouls": 8,
	}
	var actual: Dictionary = {}
	var totals: Dictionary = result.box_score.get("team_totals", {})
	for key in expected.keys():
		actual[key] = 0
	for team_totals in totals.values():
		for key in expected.keys():
			actual[key] += int(team_totals.get(key, 0))
	return result.final_score == {"CHF": 53, "KYW": 58} \
		and result.winner_team_code == "KYW" \
		and result.rng_draw_count == 1189 and actual == expected


func _validate_timeout_acceptance(repository, home_roster, away_roster, home_coaching, away_coaching, config) -> bool:
	var accepted_simulation = SimulationScript.new()
	accepted_simulation.set_repository(repository)
	var accepted_init = accepted_simulation.initialize_game(
		home_roster, away_roster, home_coaching, away_coaching, 80129, config
	)
	if not accepted_init.accepted or not accepted_simulation.step().get("accepted", false):
		return false
	var controlling_team = accepted_simulation.game.team_state(
		accepted_simulation.game.possession_team_code
	)
	if controlling_team.coaching == null:
		return false
	controlling_team.coaching.timeout_requested = true
	var accepted_step = accepted_simulation.step()
	if not accepted_step.get("accepted", false):
		return false
	var accepted_timeout_count = 0
	for event in accepted_step.event_chunk.get("events", []):
		if String(event.get("kind", "")) == "timeout" \
		and String(event.get("team_code", "")) == controlling_team.team_code \
		and _has_accepted_timeout(accepted_step.event_chunk, controlling_team.team_code):
			accepted_timeout_count += 1

	var rejected_simulation = SimulationScript.new()
	rejected_simulation.set_repository(repository)
	var rejected_init = rejected_simulation.initialize_game(
		home_roster, away_roster, home_coaching, away_coaching, 80130, config
	)
	if not rejected_init.accepted or not rejected_simulation.step().get("accepted", false):
		return false
	var noncontrolling_team = rejected_simulation.game.team_state(
		rejected_simulation.game.opponent_team_code(rejected_simulation.game.possession_team_code)
	)
	if noncontrolling_team.coaching == null:
		return false
	noncontrolling_team.coaching.timeout_requested = true
	var rejected_step = rejected_simulation.step()
	if not rejected_step.get("accepted", false):
		return false
	var rejected_timeout_count = 0
	for event in rejected_step.event_chunk.get("events", []):
		if String(event.get("kind", "")) == "timeout":
			rejected_timeout_count += 1
	var usage = rejected_simulation.game.home.timeouts_regulation_used \
		+ rejected_simulation.game.away.timeouts_regulation_used
	return accepted_timeout_count == 1 and rejected_timeout_count == 0 and usage == 0


func _validate_shot_clock_violation_event(repository, home_roster, away_roster, home_coaching, away_coaching, config) -> bool:
	var simulation = SimulationScript.new()
	simulation.set_repository(repository)
	var initialized = simulation.initialize_game(
		home_roster, away_roster, home_coaching, away_coaching, 80131, config
	)
	if not initialized.accepted or not simulation.step().get("accepted", false):
		return false
	var losing_team = simulation.game.possession_team_code
	var gaining_team = simulation.game.opponent_team_code(losing_team)
	simulation.game.shot_clock_seconds = 0.1
	var result = simulation.step()
	if not result.get("accepted", false):
		return false
	var found_violation = false
	var found_inbound = false
	for event in result.event_chunk.get("events", []):
		if String(event.get("kind", "")) == "shot_clock_violation":
			found_violation = String(event.get("team_code", "")) == losing_team \
				and String(event.metadata.get("team_losing_possession", "")) == losing_team \
				and String(event.metadata.get("team_gaining_possession", "")) == gaining_team \
				and String(event.get("possession_after", "")) == gaining_team
		elif String(event.get("kind", "")) == "inbound":
			found_inbound = String(event.get("team_code", "")) == gaining_team
	return found_violation and found_inbound


func _validate_accepted_management_events(result) -> bool:
	var timeout_count = 0
	var substitution_count = 0
	var foul_count = 0
	for event in result.gameplay_events:
		match String(event.get("kind", "")):
			"timeout":
				timeout_count += 1
			"substitution":
				substitution_count += 1
			"foul":
				foul_count += 1
	if substitution_count == 0 or foul_count == 0:
		return false
	_log("accepted_timeout_events=" + str(timeout_count))
	_log("accepted_substitution_events=" + str(substitution_count))
	_log("accepted_foul_events=" + str(foul_count))
	return true


func _validate_overtime_lifecycle(repository, home_roster, away_roster, home_coaching, away_coaching, config) -> bool:
	var simulation = SimulationScript.new()
	simulation.set_repository(repository)
	var initialized = simulation.initialize_game(
		home_roster, away_roster, home_coaching, away_coaching, 80128, config
	)
	if not initialized.accepted:
		return false
	if not simulation.step().get("accepted", false):
		return false
	for period in range(4):
		var clock_transition = simulation.rules_service.advance_game_clock(
			simulation.game, simulation.game.game_clock_seconds
		)
		if not clock_transition.accepted:
			return false
		var period_end = simulation.step()
		if not period_end.get("accepted", false):
			return false
		if period < 3 and not simulation.step().get("accepted", false):
			return false
	var last_chunk: Dictionary = simulation.event_chunks.back()
	var kinds: Array[String] = []
	for event in last_chunk.get("events", []):
		kinds.append(String(event.get("kind", "")))
	var overtime_transition = "period_end" in kinds and "overtime_start" in kinds
	var overtime_start = simulation.step()
	if not overtime_start.get("accepted", false):
		return false
	var overtime_kinds: Array[String] = []
	for event in overtime_start.event_chunk.get("events", []):
		overtime_kinds.append(String(event.get("kind", "")))
	return overtime_transition and "period_start" in overtime_kinds \
		and "jump_ball" in overtime_kinds and not simulation.game.final


func _add_stat(derived: Dictionary, team_code: String, player_id: String, stat: String, amount: int) -> void:
	if amount == 0:
		return
	if not derived.has(team_code) or not (derived[team_code] as Dictionary).has(player_id):
		return
	derived[team_code][player_id][stat] += amount


func _kind_counts(events: Array) -> Dictionary:
	var counts: Dictionary = {}
	for event in events:
		var kind = String(event.get("kind", ""))
		counts[kind] = int(counts.get(kind, 0)) + 1
	return counts


func _fail(message: String) -> void:
	_log(message)
	push_error(message)
	if log_file != null:
		log_file.flush()
		log_file.close()
	get_tree().quit()


func _log(message: String) -> void:
	print(message)
	if log_file != null:
		log_file.store_line(message)
		log_file.flush()
