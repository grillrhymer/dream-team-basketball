extends Node

const AdapterScript = preload("res://game/presentation/visualization_adapter.gd")
const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const StateScript = preload("res://game/presentation/presentation_state.gd")

const EXPECTED_TEAM_TOTALS := {
	"points": 111,
	"fgm": 48,
	"fga": 90,
	"three_made": 8,
	"three_attempted": 16,
	"ftm": 7,
	"fta": 9,
	"assists": 25,
	"turnovers": 17,
	"steals": 11,
	"blocks": 2,
	"rebounds": 43,
	"offensive_rebounds": 13,
	"personal_fouls": 8,
}
const SUPPORTED_COMMANDS := [
	"UPDATE_SCOREBOARD", "SET_FORMATION", "PERIOD_START", "SHOW_JUMP_BALL",
	"SET_BALL_OWNER", "PASS_BALL", "SHOOT_BALL", "REBOUND_BALL", "TURNOVER",
	"STEAL", "BLOCK", "WHISTLE", "SHOW_FREE_THROW", "FREE_THROW_SEQUENCE_COMPLETE",
	"SHOW_INBOUND", "RESTART", "SHOT_CLOCK_VIOLATION", "SUBSTITUTE_PLAYER",
	"TIMEOUT", "TIMEOUT_RESUME", "PERIOD_BREAK", "OVERTIME_START",
	"SHOW_SCORE_EFFECT", "PLAYER_DISQUALIFIED", "CLOCK_BOUNDARY",
	"TRANSITION_POSSESSION", "GAME_END",
	"PRESENTATION_BEAT", "UNSUPPORTED_EVENT", "RECONCILE",
]

var log_file: FileAccess


func _ready() -> void:
	log_file = FileAccess.open("user://phase6a_validation.log", FileAccess.WRITE)
	_log("PHASE 6A VALIDATION STARTED")
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_finish(false, "BasketballDataRepository is unavailable.")
		return
	var generated = FactoryScript.generate_game(repository)
	if generated.has("error"):
		_finish(false, String(generated.error))
		return
	var result = generated.result
	var simulation = generated.simulation
	var inputs: Dictionary = generated.inputs
	var player_metadata = FactoryScript.build_player_metadata(repository, inputs)
	var coaching_by_team = FactoryScript.build_coaching_by_team(inputs)
	var initial_chunk: Dictionary = result.event_chunks[0]
	var input_before = JSON.stringify(result.event_chunks)
	var result_before = JSON.stringify(result.to_dictionary())
	var rng_before = simulation.random.draw_count

	var adapter_a = AdapterScript.new()
	adapter_a.configure(initial_chunk.state_before, player_metadata, coaching_by_team)
	var commands_a = adapter_a.translate_stream(result.event_chunks)
	var command_serialization = JSON.stringify(commands_a)
	var input_after = JSON.stringify(result.event_chunks)
	var result_after = JSON.stringify(result.to_dictionary())
	var rng_after = simulation.random.draw_count
	var non_interference = input_before == input_after and result_before == result_after \
		and rng_before == rng_after
	_log("presentation_non_interference=" + str(non_interference))
	_log("simulation_rng_draws_unchanged=" + str(rng_before == rng_after))

	var adapter_b = AdapterScript.new()
	adapter_b.configure(initial_chunk.state_before, player_metadata, coaching_by_team)
	var commands_b = adapter_b.translate_stream(result.event_chunks)
	var deterministic = command_serialization == JSON.stringify(commands_b)
	_log("adapter_determinism=" + str(deterministic))
	var translation_valid = _validate_translation(result.event_chunks, commands_a, adapter_a.unsupported_events)
	_log("event_translation_coverage=" + str(translation_valid))
	var baseline_valid = _validate_phase5_baseline(result)
	_log("phase5_authoritative_baseline=" + str(baseline_valid))
	var playback = _validate_complete_playback(result, player_metadata, commands_a)
	_log("complete_event_chunk_playback=" + str(playback.valid))
	_log("chunks_consumed=" + str(playback.chunks_consumed))
	_log("active_player_mapping_valid=" + str(playback.player_mapping_valid))
	_log("ball_state_valid=" + str(playback.ball_state_valid))
	_log("displayed_final_score=" + str(playback.final_score))
	_log("displayed_winner=" + String(playback.winner))
	_log("playback_reached_game_final=" + str(playback.reached_final))
	_log("unsupported_translations=" + str(adapter_a.unsupported_events.size()))
	_log("seed=" + str(result.seed_value))
	_log("event_count=" + str(result.gameplay_events.size()))
	_log("chunk_count=" + str(result.event_chunks.size()))
	_log("outcome_count=" + str(result.outcomes.size()))
	_log("rng_draw_count=" + str(result.rng_draw_count))
	var passed = non_interference and deterministic and translation_valid \
		and baseline_valid and playback.valid
	_finish(passed, "Phase 6A validation complete.")


func _validate_translation(
	chunks: Array,
	commands_by_chunk: Array,
	unsupported: Array[Dictionary]
) -> bool:
	if not unsupported.is_empty() or chunks.size() != commands_by_chunk.size():
		_log("translation_error=unsupported_event_or_chunk_count")
		return false
	for index in range(chunks.size()):
		var chunk: Dictionary = chunks[index]
		var commands: Array = commands_by_chunk[index]
		if commands.is_empty() or String(commands.back().get("kind", "")) != "RECONCILE":
			_log("translation_error=missing_reconcile_chunk_%d" % index)
			return false
		var translated_event_ids: Dictionary = {}
		for command in commands:
			if String(command.get("kind", "")) not in SUPPORTED_COMMANDS:
				_log("translation_error=unsupported_command:" + String(command.get("kind", "")))
				return false
			var command_chunk = int(command.get("chunk_sequence", -1))
			if command_chunk != index:
				_log("translation_error=wrong_chunk_sequence:%d:%d" % [index, command_chunk])
				return false
			if String(command.get("kind", "")) != "RECONCILE":
				translated_event_ids[String(command.get("event_id", ""))] = true
		for event in chunk.get("events", []):
			var event_id = String(event.get("event_id", ""))
			if not translated_event_ids.has(event_id):
				_log("translation_error=event_not_translated:" + String(event.get("kind", "")) + ":" + event_id)
				return false
			if not _validate_authoritative_action(event, commands):
				_log("translation_error=authoritative_action_mismatch:" + String(event.get("kind", "")) + ":" + event_id)
				return false
	return true


func _validate_authoritative_action(event: Dictionary, commands: Array) -> bool:
	var kind = String(event.get("kind", ""))
	var event_id = String(event.get("event_id", ""))
	var expected_command = ""
	match kind:
		"shot_made", "shot_missed":
			expected_command = "SHOOT_BALL"
		"rebound":
			expected_command = "REBOUND_BALL"
		"steal":
			expected_command = "STEAL"
		"block":
			expected_command = "BLOCK"
		"foul":
			expected_command = "WHISTLE"
		"free_throw_made", "free_throw_missed":
			expected_command = "SHOW_FREE_THROW"
		"inbound":
			expected_command = "SHOW_INBOUND"
		"substitution":
			expected_command = "SUBSTITUTE_PLAYER"
		"game_final":
			expected_command = "GAME_END"
		_:
			return true
	for command in commands:
		if String(command.get("event_id", "")) != event_id \
		or String(command.get("kind", "")) != expected_command:
			continue
		if kind in ["shot_made", "shot_missed"]:
			return String(command.get("player_id", "")) == String(event.get("player_id", "")) \
				and bool(command.metadata.get("made", false)) == bool(event.metadata.get("made", kind == "shot_made"))
		if kind == "rebound" or kind == "steal" or kind == "block" \
		or kind in ["free_throw_made", "free_throw_missed"]:
			return String(command.get("player_id", "")) == String(event.get("player_id", ""))
		if kind == "substitution":
			return String(command.get("player_id", "")) == String(event.get("player_id", "")) \
				and String(command.get("secondary_player_id", "")) == String(event.get("secondary_player_id", ""))
		return true
	return false


func _validate_phase5_baseline(result) -> bool:
	if result.seed_value != 80123 or result.final_score != {"CHF": 53, "KYW": 58} \
	or result.winner_team_code != "KYW" or result.gameplay_events.size() != 234 \
	or result.event_chunks.size() != 121 or result.outcomes.size() != 124 \
	or result.rng_draw_count != 1189:
		return false
	var actual: Dictionary = {}
	for stat in EXPECTED_TEAM_TOTALS.keys():
		actual[stat] = 0
	for totals in result.box_score.get("team_totals", {}).values():
		for stat in EXPECTED_TEAM_TOTALS.keys():
			actual[stat] += int(totals.get(stat, 0))
	return actual == EXPECTED_TEAM_TOTALS


func _validate_complete_playback(result, metadata: Dictionary, commands_by_chunk: Array) -> Dictionary:
	var state = StateScript.new()
	state.configure(result.event_chunks[0].state_before, metadata)
	var chunks_consumed = 0
	var player_mapping_valid = true
	var ball_state_valid = true
	for index in range(commands_by_chunk.size()):
		for command in commands_by_chunk[index]:
			state.apply_command(command)
		var issues: Array[String] = state.validate()
		if not issues.is_empty():
			player_mapping_valid = false
			_log("mapping_issue_chunk_%d=%s" % [index, "; ".join(issues)])
		var expected_active: Dictionary = result.event_chunks[index].state_after.get("active_player_ids", {})
		if state.active_player_ids != expected_active:
			player_mapping_valid = false
		if state.ball_state == "held" and state.ball_owner_id.is_empty():
			ball_state_valid = false
		if not state.ball_owner_id.is_empty() \
		and (not state._is_active(state.ball_owner_id) \
		or state._player_team(state.ball_owner_id) != state.possession_team_code):
			ball_state_valid = false
		chunks_consumed += 1
	var last_event: Dictionary = result.gameplay_events.back()
	var final_score_matches = state.score == result.final_score
	var reached_final = chunks_consumed == result.event_chunks.size() \
		and String(last_event.get("kind", "")) == "game_final" \
		and state.final and state.winner_team_code == result.winner_team_code \
		and final_score_matches
	return {
		"valid": player_mapping_valid and ball_state_valid and reached_final,
		"chunks_consumed": chunks_consumed,
		"player_mapping_valid": player_mapping_valid,
		"ball_state_valid": ball_state_valid,
		"final_score": state.score.duplicate(true),
		"winner": state.winner_team_code,
		"reached_final": reached_final,
	}


func _finish(passed: bool, message: String) -> void:
	_log("phase6a_result=" + ("PASS" if passed else "FAIL"))
	_log(message)
	if passed:
		print("PHASE 6A VALIDATION RESULT: PASS")
	else:
		push_error("PHASE 6A VALIDATION RESULT: FAIL")
	if log_file != null:
		log_file.flush()
		log_file.close()
	get_tree().quit()


func _log(message: String) -> void:
	print(message)
	if log_file != null:
		log_file.store_line(message)
		log_file.flush()
