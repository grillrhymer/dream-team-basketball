class_name LiveGameController
extends Node

signal state_changed(state: int, message: String)
signal snapshot_updated(snapshot: Dictionary)
signal coaching_feedback(message: String, accepted: bool)
signal result_ready(result: RefCounted)
signal playback_requested
signal single_step_requested(immediate_presentation: bool)

enum State {
	INITIALIZING,
	READY,
	SIMULATING_STEP,
	PRESENTING_STEP,
	PAUSED,
	COACHING_WINDOW,
	PERIOD_BREAK,
	GAME_FINAL,
	ERROR,
}

const SimulationScript = preload("res://game/basketball_simulation.gd")
const AdapterScript = preload("res://game/presentation/visualization_adapter.gd")
const CoachingServiceScript = preload("res://coaching/coaching_service.gd")
const PfaPresentationCatalogScript = preload("res://game/presentation/pfa_presentation_catalog.gd")
const BroadcastPlannerScript = preload("res://game/presentation/broadcast_presentation_planner.gd")
const CuePlannerScript = preload("res://game/presentation/presentation_cue_planner.gd")
const PacingProfileScript = preload("res://game/presentation/presentation_pacing_profile.gd")

var current_state: int = State.INITIALIZING
var simulation
var visualization_adapter
var coaching_service
var presentation_player
var court_surface
var repository
var pfa_presentation_catalog
var broadcast_planner
var broadcast_overlay
var presentation_director
var presentation_cue_planner
var home_roster
var away_roster
var controlled_team_code: String = ""
var player_metadata: Dictionary = {}
var team_details: Dictionary = {}
var event_messages: Array[Dictionary] = []
var penalty_in_effect_by_team: Dictionary = {}
var last_broadcast_plan: Array[Dictionary] = []
var last_presentation_cues: Array[Dictionary] = []
var presentation_breath_counts: Dictionary = {}
var presentation_elapsed_seconds: float = 0.0
var last_error: String = ""
var final_result
var last_step_result: Dictionary = {}
var playback_speed: float = 1.0
var _driver_active: bool = false
var _auto_play: bool = false
var _resume_auto_play: bool = false
var _step_active: bool = false
var _skip_requested: bool = false
var _last_reconcile_command: Dictionary = {}
var _pending_coaching_changes: Array[Dictionary] = []
var _view_snapshot: Dictionary = {}


func _ready() -> void:
	presentation_cue_planner = CuePlannerScript.new()
	playback_requested.connect(_drive_playback)
	single_step_requested.connect(_advance_requested_step)


func configure_presentation(court, player, effects_layer = null, director = null) -> void:
	court_surface = court
	presentation_player = player
	broadcast_overlay = effects_layer
	presentation_director = director
	if presentation_player != null:
		presentation_player.attach(court_surface)


func start_game(
	data_repository,
	p_home_roster,
	p_away_roster,
	home_coaching,
	away_coaching,
	seed_value: int,
	rules_config,
	options: Dictionary = {}
) -> Dictionary:
	if current_state != State.INITIALIZING:
		return {"accepted": false, "error": "Live Game has already been initialized."}
	if data_repository == null or court_surface == null or presentation_player == null:
		return _initialization_error("Live Game requires a repository, court, and presentation player.")
	repository = data_repository
	pfa_presentation_catalog = PfaPresentationCatalogScript.new()
	pfa_presentation_catalog.configure(repository)
	home_roster = p_home_roster
	away_roster = p_away_roster
	controlled_team_code = _roster_team_code(p_home_roster)
	coaching_service = CoachingServiceScript.new()
	coaching_service.set_repository(repository)
	simulation = SimulationScript.new()
	simulation.set_repository(repository)
	var initialized = simulation.initialize_game(
		home_roster,
		away_roster,
		home_coaching,
		away_coaching,
		seed_value,
		rules_config,
		options
	)
	if not bool(initialized.get("accepted", false)):
		return _initialization_error("Game initialization failed: " + str(initialized.get("issues", [])))

	player_metadata = _build_player_metadata(home_roster, away_roster)
	team_details = {
		simulation.game.home.team_code: _build_team_details(home_roster, simulation.game.home.team_code, true),
		simulation.game.away.team_code: _build_team_details(away_roster, simulation.game.away.team_code, false),
	}
	presentation_cue_planner.configure(
		simulation.game.home.team_code,
		simulation.game.away.team_code,
		team_details
	)
	broadcast_planner = BroadcastPlannerScript.new()
	broadcast_planner.configure(player_metadata, team_details)
	var initial_snapshot = _initial_presentation_snapshot()
	visualization_adapter = AdapterScript.new()
	visualization_adapter.configure(
		initial_snapshot,
		player_metadata,
		_coaching_by_team()
	)
	court_surface.initialize(
		simulation.game.home.team_code,
		simulation.game.away.team_code,
		_team_colors(),
		player_metadata,
		visualization_adapter.state.to_dictionary(),
		_team_accent_colors()
	)
	var home_details: Dictionary = team_details.get(simulation.game.home.team_code, {})
	court_surface.set_court_artwork(
		home_details.get("court"),
		home_details.get("court_source_rect", Rect2(0.0, 0.0, 1.0, 1.0)),
		String(home_details.get("code", simulation.game.home.team_code))
	)
	_set_state(State.READY, "Game ready. Press Play to begin.")
	_emit_snapshot()
	return {"accepted": true, "game": simulation.game}


func play() -> void:
	if current_state in [State.GAME_FINAL, State.ERROR, State.PERIOD_BREAK]:
		return
	if current_state == State.PAUSED:
		resume_playback()
		return
	_auto_play = true
	if not _driver_active:
		playback_requested.emit()


func pause_playback() -> void:
	if current_state in [State.GAME_FINAL, State.ERROR, State.PERIOD_BREAK, State.PAUSED]:
		return
	_resume_auto_play = _auto_play
	_auto_play = false
	if is_instance_valid(presentation_director):
		presentation_director.pause()
	if _step_active and presentation_player != null:
		presentation_player.pause()
		if is_instance_valid(broadcast_overlay):
			broadcast_overlay.pause()
		_set_state(State.PAUSED, "Presentation paused.")
	else:
		_set_state(State.PAUSED, "Game paused at a safe step boundary.")


func resume_playback() -> void:
	if current_state != State.PAUSED:
		return
	if _step_active:
		_set_state(State.PRESENTING_STEP, "Resuming presentation.")
		presentation_player.resume()
		if is_instance_valid(presentation_director):
			presentation_director.resume()
		if is_instance_valid(broadcast_overlay):
			broadcast_overlay.resume()
		_auto_play = _resume_auto_play
		if _auto_play and not _driver_active:
			playback_requested.emit()
		return
	_set_state(State.READY, "Game ready to resume.")
	if is_instance_valid(presentation_director):
		presentation_director.resume()
	play()


func continue_period() -> void:
	if current_state != State.PERIOD_BREAK:
		return
	if is_instance_valid(broadcast_overlay):
		broadcast_overlay.clear()
	if is_instance_valid(presentation_director):
		presentation_director.reconcile("TRANSITION", court_surface.ball_position)
	_set_state(State.READY, "Continuing after the period break.")
	play()


func skip_presentation() -> bool:
	if not _step_active or current_state not in [State.PRESENTING_STEP, State.PAUSED]:
		return false
	_skip_requested = true
	presentation_player.cancel()
	if is_instance_valid(broadcast_overlay):
		broadcast_overlay.clear()
	if is_instance_valid(presentation_director):
		presentation_director.cancel_and_reconcile(
			current_view_snapshot(),
			court_surface.ball_position
		)
	return true


func set_playback_speed(value: float) -> void:
	playback_speed = clampf(value, 0.1, 8.0)
	if presentation_player != null:
		presentation_player.set_speed(playback_speed)
	if is_instance_valid(broadcast_overlay):
		broadcast_overlay.set_speed(playback_speed)
	if is_instance_valid(presentation_director):
		presentation_director.set_playback_speed(playback_speed)


func request_single_step(immediate_presentation: bool = false) -> bool:
	if _driver_active or _step_active or current_state not in [State.READY, State.COACHING_WINDOW]:
		return false
	single_step_requested.emit(immediate_presentation)
	return true


func request_coaching_change(field: String, value: Variant) -> bool:
	if simulation == null or current_state in [State.GAME_FINAL, State.ERROR]:
		coaching_feedback.emit("Coaching changes are unavailable.", false)
		return false
	var change = {"team_code": controlled_team_code, "field": field, "value": value}
	if _step_active:
		_pending_coaching_changes.append(change)
		coaching_feedback.emit("Change queued for the next safe boundary.", true)
		return true
	return _apply_coaching_change(change)


func advance_one_step(immediate_presentation: bool = false) -> Dictionary:
	if simulation == null:
		return {"accepted": false, "error": "Live Game has not been initialized."}
	if current_state not in [State.READY, State.COACHING_WINDOW]:
		return {"accepted": false, "error": "Game is not at a step boundary."}
	if is_instance_valid(broadcast_overlay):
		broadcast_overlay.clear()
	var previous_score: Dictionary = visualization_adapter.state.score.duplicate(true)
	_step_active = true
	_skip_requested = false
	_set_state(State.SIMULATING_STEP, "Resolving the next authoritative game step.")
	var step_result: Dictionary = simulation.step()
	if not bool(step_result.get("accepted", false)):
		_step_active = false
		return _runtime_error(String(step_result.get("error", "Simulation step failed.")))
	var chunk: Dictionary = step_result.get("event_chunk", {})
	if chunk.is_empty() or not bool(chunk.get("valid", false)):
		_step_active = false
		return _runtime_error(String(chunk.get("error", "Simulation did not produce a valid event chunk.")))
	last_broadcast_plan = broadcast_planner.plan_chunk(chunk, simulation.box_score)

	var unsupported_before = visualization_adapter.unsupported_events.size()
	var commands: Array[Dictionary] = visualization_adapter.translate_chunk(chunk)
	if visualization_adapter.unsupported_events.size() > unsupported_before:
		_step_active = false
		return _runtime_error(
			"Visualization could not translate event(s): "
			+ str(visualization_adapter.unsupported_events.slice(unsupported_before))
		)
	_last_reconcile_command = commands.back() if not commands.is_empty() else {}
	_append_event_messages(chunk.get("events", []))
	_update_penalty_state(chunk.get("events", []))
	_emit_snapshot()
	last_presentation_cues = presentation_cue_planner.plan_chunk(
		chunk,
		current_view_snapshot(),
		last_broadcast_plan,
		previous_score,
		commands
	)
	_set_state(State.PRESENTING_STEP, "Presenting authoritative events.")
	var presentation_stage = "camera framing"
	var presented = true
	if presented and is_instance_valid(presentation_director):
		presented = await presentation_director.prepare_cues(
			last_presentation_cues,
			court_surface.ball_position,
			immediate_presentation
		)
	if presented:
		presentation_stage = "choreography"
		presented = await presentation_player.play_commands(commands, immediate_presentation)
	if presented and is_instance_valid(presentation_director):
		presentation_stage = "event cues"
		presented = await presentation_director.present_cues(
			last_presentation_cues,
			court_surface.ball_position,
			immediate_presentation
		)
	if presented and is_instance_valid(broadcast_overlay):
		presentation_stage = "broadcast package"
		presented = await broadcast_overlay.play_packages(
			last_broadcast_plan,
			immediate_presentation
		)
	if presented and not immediate_presentation:
		var breath_category = PacingProfileScript.chunk_breath(chunk.get("events", []))
		if not breath_category.is_empty():
			presentation_breath_counts[breath_category] = int(
				presentation_breath_counts.get(breath_category, 0)
			) + 1
			presentation_stage = "possession rhythm"
			presented = await _wait_presentation_breath(breath_category)
	if not presented and _skip_requested:
		if is_instance_valid(broadcast_overlay):
			broadcast_overlay.clear()
		if _last_reconcile_command.is_empty():
			_step_active = false
			return _runtime_error("Skipped presentation has no reconciliation command.")
		court_surface.apply_command(_last_reconcile_command, true)
		if is_instance_valid(presentation_director):
			presentation_director.cancel_and_reconcile(
				current_view_snapshot(),
				court_surface.ball_position
			)
	elif not presented:
		_step_active = false
		return _runtime_error(
			"Presentation was cancelled during %s for chunk %s." % [
				presentation_stage,
				String(chunk.get("chunk_id", "")),
			]
		)

	_step_active = false
	if simulation.game.final:
		final_result = simulation.current_result()
		_set_state(State.GAME_FINAL, "Game Final.")
		result_ready.emit(final_result)
		_emit_snapshot()
		return {"accepted": true, "finished": true, "event_chunk": chunk, "result": final_result}

	_apply_pending_coaching_changes()
	if _contains_event(chunk, "period_end"):
		_set_state(State.PERIOD_BREAK, "Period break. Continue when ready.")
	else:
		_set_state(State.COACHING_WINDOW, "Ready for coaching changes.")
	_emit_snapshot()
	return {"accepted": true, "finished": false, "event_chunk": chunk}


func _wait_presentation_breath(category: String) -> bool:
	var progress = 0.0
	while progress < 1.0 and not _skip_requested:
		if current_state != State.PAUSED:
			var delta = get_process_delta_time()
			progress += delta / maxf(
				0.06,
				PacingProfileScript.duration(category, playback_speed)
			)
			presentation_elapsed_seconds += delta
		await get_tree().process_frame
	return not _skip_requested


func resume_at_period_break() -> void:
	if current_state == State.PERIOD_BREAK:
		_set_state(State.READY, "Continuing after the period break.")


func current_view_snapshot() -> Dictionary:
	return _view_snapshot.duplicate(true)


func get_coaching_values(team_code: String) -> Dictionary:
	if simulation == null:
		return {}
	var team = simulation.game.team_state(team_code)
	if team == null or team.coaching == null:
		return {}
	var coaching = team.coaching
	return {
		"offense": coaching.offensive_philosophy,
		"defense": coaching.defensive_emphasis,
		"pace": coaching.pace,
		"featured_player": coaching.featured_player_id,
		"defensive_focus": coaching.defensive_focus_player_id,
		"crash_glass": coaching.crash_glass,
		"value_ball": coaching.value_ball,
		"timeout_requested": coaching.timeout_requested,
	}


func _drive_playback() -> void:
	if _driver_active:
		return
	_driver_active = true
	while _auto_play and current_state not in [State.PERIOD_BREAK, State.GAME_FINAL, State.ERROR]:
		if current_state == State.PAUSED:
			await get_tree().process_frame
			continue
		var result: Dictionary = await advance_one_step()
		if not bool(result.get("accepted", false)) or bool(result.get("finished", false)):
			break
		if current_state == State.PERIOD_BREAK:
			break
		await get_tree().process_frame
	_driver_active = false


func _advance_requested_step(immediate_presentation: bool) -> void:
	last_step_result = await advance_one_step(immediate_presentation)


func _apply_pending_coaching_changes() -> void:
	var pending = _pending_coaching_changes.duplicate(true)
	_pending_coaching_changes.clear()
	for change in pending:
		_apply_coaching_change(change)


func _apply_coaching_change(change: Dictionary) -> bool:
	var team_code = String(change.get("team_code", ""))
	var team = simulation.game.team_state(team_code)
	if team == null or team.coaching == null:
		coaching_feedback.emit("Coaching team is not available in this game.", false)
		return false
	var opponent = simulation.game.team_state(simulation.game.opponent_team_code(team_code))
	var validation
	match String(change.get("field", "")):
		"offense":
			validation = coaching_service.set_offense(team.coaching, String(change.get("value", "")))
		"defense":
			validation = coaching_service.set_defense(team.coaching, String(change.get("value", "")))
		"pace":
			validation = coaching_service.set_pace(team.coaching, String(change.get("value", "")))
		"featured_player":
			validation = coaching_service.set_featured_player(
				team.coaching, team.roster, String(change.get("value", ""))
			)
		"defensive_focus":
			validation = coaching_service.set_defensive_focus(
				team.coaching, opponent.roster, String(change.get("value", ""))
			)
		"crash_glass":
			coaching_service.set_crash_glass(team.coaching, bool(change.get("value", false)))
			validation = {"valid": true, "issues": []}
		"value_ball":
			coaching_service.set_value_ball(team.coaching, bool(change.get("value", false)))
			validation = {"valid": true, "issues": []}
		"timeout_request":
			var in_control = (
				simulation.game.flow == simulation.game.Flow.LIVE_BALL
				and simulation.game.possession_team_code == team_code
			)
			var timeout_validation = simulation.rules_service.validate_timeout_request(
				simulation.game, team_code, in_control
			)
			if not timeout_validation.accepted:
				coaching_feedback.emit(timeout_validation.reason, false)
				return false
			coaching_service.request_timeout(team.coaching)
			validation = {"valid": true, "issues": []}
		_:
			coaching_feedback.emit("Unsupported coaching change: " + String(change.get("field", "")), false)
			return false
	if validation is Dictionary:
		if not bool(validation.get("valid", false)):
			coaching_feedback.emit(str(validation.get("issues", ["Coaching change was rejected."])), false)
			return false
	elif not validation.valid:
		coaching_feedback.emit(str(validation.issues), false)
		return false
	var accepted_message = "Coaching change accepted."
	if String(change.get("field", "")) == "timeout_request":
		accepted_message = "Timeout request submitted; RulesService will resolve it at the next step."
	coaching_feedback.emit(accepted_message, true)
	_emit_snapshot()
	return true


func _initialization_error(message: String) -> Dictionary:
	last_error = message
	_set_state(State.ERROR, message)
	push_error(message)
	return {"accepted": false, "error": message}


func _runtime_error(message: String) -> Dictionary:
	last_error = message
	_auto_play = false
	_set_state(State.ERROR, message)
	push_error(message)
	return {"accepted": false, "error": message}


func _set_state(value: int, message: String) -> void:
	current_state = value
	state_changed.emit(current_state, message)


func _emit_snapshot() -> void:
	if simulation == null:
		return
	var game = simulation.game
	var home_code = game.home.team_code
	var away_code = game.away.team_code
	var timeout_validation = simulation.rules_service.validate_timeout_request(
		game,
		controlled_team_code,
		game.flow == game.Flow.LIVE_BALL and game.possession_team_code == controlled_team_code
	)
	_view_snapshot = {
		"home": _team_snapshot(game.home),
		"away": _team_snapshot(game.away),
		"period_label": _period_label(),
		"game_clock_seconds": game.game_clock_seconds,
		"shot_clock_seconds": game.shot_clock_seconds,
		"shot_clock_running": game.shot_clock_running,
		"possession_team_code": game.possession_team_code,
		"flow": _flow_name(game.flow),
		"state": current_state,
		"controlled_team_code": controlled_team_code,
		"timeout_legal": timeout_validation.accepted,
		"timeout_reason": timeout_validation.reason,
		"coaching": get_coaching_values(controlled_team_code),
		"coaching_indicators": _coaching_indicators(game),
		"events": event_messages.duplicate(true),
		"team_penalty_state": penalty_in_effect_by_team.duplicate(true),
		"final": game.final,
		"winner_team_code": game.winner_team_code,
		"home_code": home_code,
		"away_code": away_code,
	}
	snapshot_updated.emit(_view_snapshot.duplicate(true))


func _team_snapshot(team) -> Dictionary:
	var details: Dictionary = team_details.get(team.team_code, {})
	return {
		"code": team.team_code,
		"name": String(details.get("name", team.team_code)),
		"color": String(details.get("color", "#777777")),
		"score": team.score,
		"timeouts_used": team.timeouts_regulation_used + team.timeouts_overtime_used,
		"timeouts_remaining": _timeouts_remaining(team),
		"team_fouls_this_period": _team_fouls_this_period(team),
		"penalty_in_effect": bool(penalty_in_effect_by_team.get(team.team_code, false)),
		"active_player_ids": team.active_player_ids.duplicate(),
		"bench_player_ids": team.available_bench_ids.duplicate(),
		"disqualified_player_ids": team.disqualified_ids.keys(),
	}


func _team_fouls_this_period(team) -> int:
	var game = simulation.game
	if game.phase == "overtime":
		var overtime_index = maxi(0, game.overtime_number - 1)
		return int(team.team_fouls_overtime[overtime_index]) \
			if overtime_index < team.team_fouls_overtime.size() else 0
	var regulation_index = clampi(game.period_index, 0, team.team_fouls_regulation.size() - 1)
	return int(team.team_fouls_regulation[regulation_index])


func _timeouts_remaining(team) -> int:
	var config = simulation.game.config
	if simulation.game.phase == "overtime":
		return maxi(0, config.timeouts_overtime - team.timeouts_overtime_used)
	return maxi(0, config.timeouts_regulation - team.timeouts_regulation_used)


func _period_label() -> String:
	var game = simulation.game
	if game.final:
		return "FINAL"
	if game.phase == "overtime":
		return "OT" if game.overtime_number <= 1 else "%dOT" % game.overtime_number
	return "Q%d" % maxi(1, game.period_index + 1)


func _flow_name(flow: int) -> String:
	match flow:
		0: return "PRE_GAME"
		1: return "PERIOD_START"
		2: return "JUMP_BALL"
		3: return "LIVE_BALL"
		4: return "DEAD_BALL"
		5: return "THROW_IN_PENDING"
		6: return "FREE_THROW_PENDING"
		7: return "TIMEOUT"
		8: return "PERIOD_END"
		9: return "HALFTIME"
		10: return "OVERTIME_START"
		11: return "GAME_FINAL"
	return "UNKNOWN"


func _initial_presentation_snapshot() -> Dictionary:
	var game = simulation.game
	return {
		"team_codes": [game.home.team_code, game.away.team_code],
		"active_player_ids": {
			game.home.team_code: game.home.active_player_ids.duplicate(),
			game.away.team_code: game.away.active_player_ids.duplicate(),
		},
		"flow": "PRE_GAME",
		"period": 1,
		"game_clock_seconds": game.game_clock_seconds,
		"shot_clock_seconds": game.shot_clock_seconds,
		"score": {game.home.team_code: game.home.score, game.away.team_code: game.away.score},
		"possession_team_code": game.possession_team_code,
		"final": game.final,
		"winner_team_code": game.winner_team_code,
	}


func _build_player_metadata(home_roster_value, away_roster_value) -> Dictionary:
	var metadata: Dictionary = {}
	for side in [
		{"roster": home_roster_value, "role": "HOME"},
		{"roster": away_roster_value, "role": "AWAY"},
	]:
		var roster = side.roster
		for entry in roster.entries:
			metadata[entry.player_id] = {
				"player_id": entry.player_id,
				"team_code": _roster_team_code(roster),
				"display_name": entry.player_name,
				"slot": entry.assigned_slot,
				"jersey_number": repository.get_jersey_number(entry.stint_key),
				"home_away_role": String(side.role),
			}
	return metadata


func _build_team_details(roster, team_code: String, is_home: bool) -> Dictionary:
	var pfa_code = roster.pfa_team_code if not roster.pfa_team_code.is_empty() else team_code
	var profile = pfa_presentation_catalog.get_profile(pfa_code)
	if profile == null:
		push_warning("No PFA presentation profile found for team code: " + pfa_code)
		var fallback_color = Color("#344054") if is_home else Color("#f2f4f7")
		return {
			"code": pfa_code,
			"name": pfa_code,
			"color": fallback_color.to_html(false),
			"primary_color": fallback_color,
			"secondary_color": fallback_color,
			"accent_color": fallback_color,
			"logo": null,
			"logo_small": null,
			"court": null,
			"court_source_rect": Rect2(0.0, 0.0, 1.0, 1.0),
		}
	var details: Dictionary = profile.to_dictionary()
	details["team_code"] = team_code
	return details


func _team_colors() -> Dictionary:
	return pfa_presentation_catalog.matchup_marker_colors(
		simulation.game.home.team_code,
		simulation.game.away.team_code
	)


func _team_accent_colors() -> Dictionary:
	var colors: Dictionary = {}
	for code in team_details:
		colors[String(code)] = team_details[code].get("primary_color", Color("#777777"))
	return colors


func _coaching_indicators(game) -> Dictionary:
	var indicators: Dictionary = {}
	for team in [game.home, game.away]:
		if team.coaching == null:
			continue
		indicators[team.team_code] = {
			"featured_player_id": team.coaching.featured_player_id,
			"defensive_focus_player_id": team.coaching.defensive_focus_player_id,
		}
	return indicators


func _coaching_by_team() -> Dictionary:
	return {
		simulation.game.home.team_code: simulation.game.home.coaching,
		simulation.game.away.team_code: simulation.game.away.coaching,
	}


func _roster_team_code(roster) -> String:
	if roster == null:
		return ""
	return roster.pfa_team_code if not roster.pfa_team_code.is_empty() else roster.owner_team_code


func _append_event_messages(events: Array) -> void:
	for event in events:
		var event_data: Dictionary = event
		var team_code = String(event_data.get("team_code", ""))
		if team_code.is_empty():
			team_code = String(
				player_metadata.get(String(event_data.get("player_id", "")), {}).get("team_code", "")
			)
		var details: Dictionary = team_details.get(team_code, {})
		var team_color = details.get("primary_color", Color("#cbd5e1"))
		event_messages.append({
			"text": _event_message(event_data, team_code),
			"kind": String(event_data.get("kind", "")),
			"team_code": team_code,
			"team_color": team_color.to_html(false) if team_color is Color else String(team_color),
		})
	while event_messages.size() > 40:
		event_messages.pop_front()


func _update_penalty_state(events: Array) -> void:
	for event_value in events:
		var event: Dictionary = event_value
		var kind = String(event.get("kind", ""))
		if kind in ["period_start", "overtime_start"]:
			penalty_in_effect_by_team.clear()
		if kind != "foul":
			continue
		var metadata: Dictionary = event.get("metadata", {})
		if not bool(metadata.get("counts_as_team_foul", false)):
			continue
		var team_code = String(event.get("team_code", ""))
		if not team_code.is_empty() and metadata.has("penalty_in_effect"):
			penalty_in_effect_by_team[team_code] = bool(metadata.get("penalty_in_effect", false))


func _event_message(event: Dictionary, resolved_team_code: String = "") -> String:
	var kind = String(event.get("kind", ""))
	var player = _player_name(String(event.get("player_id", "")))
	var team_code = String(event.get("team_code", ""))
	if team_code.is_empty():
		team_code = resolved_team_code
	var team_name = String(team_details.get(team_code, {}).get("name", team_code))
	match kind:
		"game_start": return "Tip-off."
		"period_start": return "Start of " + _period_label() + "."
		"jump_ball": return "Jump ball won by " + team_name + "."
		"shot_made": return "%s scores for %s." % [player, team_name]
		"shot_missed": return "%s misses for %s." % [player, team_name]
		"free_throw_made": return "%s makes a free throw." % player
		"free_throw_missed": return "%s misses a free throw." % player
		"rebound": return "%s grabs a rebound for %s." % [player, team_name]
		"turnover": return "%s turns it over for %s." % [player, team_name]
		"steal": return "%s gets a steal for %s." % [player, team_name]
		"block": return "%s blocks the shot." % player
		"foul": return "Foul by %s." % player
		"timeout": return "%s timeout." % team_name
		"substitution": return "Substitution for %s." % team_name
		"shot_clock_violation": return "Shot-clock violation."
		"period_end": return "End of period."
		"overtime_start": return "Overtime begins."
		"game_final": return "Game Final."
		"score_adjustment": return "Final score adjustment for %s." % team_name
		_:
			return kind.replace("_", " ").capitalize() + "."


func _player_name(player_id: String) -> String:
	if player_id.is_empty():
		return "Unknown player"
	return String(player_metadata.get(player_id, {}).get("display_name", player_id))


func _contains_event(chunk: Dictionary, kind: String) -> bool:
	for event in chunk.get("events", []):
		if String(event.get("kind", "")) == kind:
			return true
	return false
