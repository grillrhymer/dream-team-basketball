extends Control

signal validation_finished(success: bool, message: String, report: Dictionary)
signal camera_transition_completed(test_id: int, completed: bool)

const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const RulesConfigScript = preload("res://game/models/rules_config.gd")
const SimulationScript = preload("res://game/basketball_simulation.gd")
const ControllerScript = preload("res://game/presentation/live_game_controller.gd")
const LiveGameScreenScript = preload("res://game/presentation/live_game_screen.gd")
const CuePlannerScript = preload("res://game/presentation/presentation_cue_planner.gd")

const CAMERA_STATES := [
	"LIVE_PLAY",
	"TRANSITION",
	"FREE_THROW",
	"JUMP_BALL",
	"INBOUND",
	"STOPPAGE",
	"PERIOD_BREAK",
	"GAME_FINAL",
]
const MODES := [
	{"name": "audio_camera_enabled", "muted": false, "camera_enabled": true, "reduced_motion": false},
	{"name": "audio_muted", "muted": true, "camera_enabled": true, "reduced_motion": false},
	{"name": "camera_disabled", "muted": false, "camera_enabled": false, "reduced_motion": false},
	{"name": "camera_reduced_motion", "muted": false, "camera_enabled": true, "reduced_motion": true},
]

var auto_run: bool = true
var validation_succeeded: bool = false
var validation_report: Dictionary = {}
var status_label: Label
var _validation_finished: bool = false
var _log_file: FileAccess
var _camera_transition_results: Dictionary = {}


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	status_label = Label.new()
	status_label.text = "Running Phase 7D presentation validation..."
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	status_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	status_label.z_index = 100
	add_child(status_label)
	if auto_run:
		call_deferred("_run_validation")


func _run_validation() -> void:
	_open_log()
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_fail("BasketballDataRepository is unavailable.")
		return
	var inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_fail(String(inputs.error))
		return
	if not _validate_cue_planner(inputs):
		return

	var reference_simulation = SimulationScript.new()
	reference_simulation.set_repository(repository)
	var reference_init = reference_simulation.initialize_game(
		inputs.home_roster,
		inputs.away_roster,
		inputs.home_coaching,
		inputs.away_coaching,
		80123,
		RulesConfigScript.short_game(8.0)
	)
	if not bool(reference_init.get("accepted", false)):
		_fail("Reference simulation initialization failed: " + str(reference_init.get("issues", [])))
		return
	var reference_result = reference_simulation.simulate_to_completion()
	if not reference_result.accepted or not reference_result.completed:
		_fail("Reference simulation failed: " + String(reference_result.error))
		return
	if not _validate_baseline(reference_result):
		_fail("The established seed 80123 baseline changed: " + str(reference_result.to_dictionary()))
		return

	var variant_reports: Array[Dictionary] = []
	for mode in MODES:
		var variant: Dictionary = await _run_watched_variant(repository, inputs, mode)
		if variant.has("error"):
			_fail(String(variant.error))
			return
		if variant.get("result") != reference_result.to_dictionary():
			_fail("Presentation variant %s changed the authoritative simulation result." % String(mode.name))
			return
		variant_reports.append(variant)

	var reference_variant = variant_reports[0]
	for index in range(1, variant_reports.size()):
		var variant = variant_reports[index]
		if variant.get("cue_counts") != reference_variant.get("cue_counts"):
			_fail("Audio cue counts changed in presentation variant %s." % String(variant.get("name", "")))
			return
		if variant.get("crowd_responses") != reference_variant.get("crowd_responses"):
			_fail("Crowd response levels changed in presentation variant %s." % String(variant.get("name", "")))
			return
		if variant.get("effect_counts") != reference_variant.get("effect_counts"):
			_fail("Game-feel effect counts changed in presentation variant %s." % String(variant.get("name", "")))
			return
		if variant.get("camera_states") != reference_variant.get("camera_states"):
			_fail("Requested camera-state sequence changed in presentation variant %s." % String(variant.get("name", "")))
			return
	if reference_variant.get("missing_audio_assets", []).is_empty():
		_fail("Expected silent-safe audio fallback reporting when no cue assets are assigned.")
		return
	if not await _validate_live_controls(repository, inputs):
		return

	var variant_summaries: Array[Dictionary] = []
	for variant in variant_reports:
		var summary: Dictionary = variant.duplicate(true)
		summary.erase("result")
		variant_summaries.append(summary)
	validation_report = {
		"seed": 80123,
		"baseline": {
			"chunks": reference_result.event_chunks.size(),
			"events": reference_result.gameplay_events.size(),
			"outcomes": reference_result.outcomes.size(),
			"rng_draws": reference_result.rng_draw_count,
			"score": reference_result.final_score.duplicate(true),
			"winner": reference_result.winner_team_code,
		},
		"variants": variant_summaries,
		"controls": {
			"playback_speeds": [1.0, 2.0, 4.0],
			"pause": true,
			"skip": true,
			"camera_states": CAMERA_STATES.duplicate(),
		},
	}
	_finish(true, "Phase 7D presentation validation passed; gameplay baseline is unchanged.")


func _validate_cue_planner(inputs: Dictionary) -> bool:
	var home_code = String(inputs.home_roster.pfa_team_code)
	var away_code = String(inputs.away_roster.pfa_team_code)
	var planner = CuePlannerScript.new()
	planner.configure(home_code, away_code, {
		home_code: {"primary_color": "#446688"},
		away_code: {"primary_color": "#884466"},
	})
	var events: Array[Dictionary] = [
		{"event_id": "cue_period_start", "sequence": 0, "kind": "period_start"},
		{"event_id": "cue_tip", "sequence": 1, "kind": "jump_ball"},
		{"event_id": "cue_made", "sequence": 2, "kind": "shot_made", "team_code": home_code,
			"metadata": {"shot_value": 2}, "score_after": {home_code: 7, away_code: 6}},
		{"event_id": "cue_tie", "sequence": 3, "kind": "shot_made", "team_code": away_code,
			"metadata": {"shot_value": 3}, "score_after": {home_code: 7, away_code: 7}},
		{"event_id": "cue_miss", "sequence": 4, "kind": "shot_missed", "team_code": away_code},
		{"event_id": "cue_ft", "sequence": 5, "kind": "free_throw_made", "team_code": home_code},
		{"event_id": "cue_foul", "sequence": 6, "kind": "foul", "team_code": away_code},
		{"event_id": "cue_block", "sequence": 7, "kind": "block", "team_code": home_code},
		{"event_id": "cue_steal", "sequence": 8, "kind": "steal", "team_code": away_code},
		{"event_id": "cue_shot_clock", "sequence": 9, "kind": "shot_clock_violation"},
		{"event_id": "cue_inbound", "sequence": 10, "kind": "inbound", "team_code": home_code},
		{"event_id": "cue_timeout", "sequence": 11, "kind": "timeout", "team_code": home_code},
		{"event_id": "cue_period_end", "sequence": 12, "kind": "period_end"},
		{"event_id": "cue_overtime", "sequence": 13, "kind": "overtime_start"},
		{"event_id": "cue_final", "sequence": 14, "kind": "game_final",
			"metadata": {"winner_team_code": away_code}},
	]
	var commands: Array[Dictionary] = [{
		"kind": "PASS_BALL",
		"event_id": "cue_made",
		"event_sequence": 2,
		"team_code": home_code,
		"presentation_only": true,
		"metadata": {"reason": "visual_assist_connection"},
	}]
	var cues = planner.plan_chunk(
		{"events": events},
		{"flow": "LIVE_BALL"},
		[{"event_id": "cue_made", "kind": "made_basket"}],
		{home_code: 5, away_code: 6},
		commands
	)
	var by_kind: Dictionary = {}
	var by_event: Dictionary = {}
	var synthetic_pass: Dictionary = {}
	var pass_index = -1
	var shot_index = -1
	for index in range(cues.size()):
		var cue: Dictionary = cues[index]
		by_kind[String(cue.get("source_kind", ""))] = cue
		by_event[String(cue.get("event_id", ""))] = cue
		if String(cue.get("source_kind", "")) == "visual_pass":
			synthetic_pass = cue
			pass_index = index
		elif String(cue.get("event_id", "")) == "cue_made":
			shot_index = index
	var cue_before_shot = pass_index >= 0 and shot_index > pass_index
	if cues.size() != events.size() + 1 \
	or not cue_before_shot \
	or bool(synthetic_pass.get("authoritative", true)) \
	or not bool(synthetic_pass.get("presentation_only", false)) \
	or String(synthetic_pass.get("presentation_reason", "")) != "visual_assist_connection":
		_fail("Presentation-only assist pass cue was missing, reordered, or marked authoritative.")
		return false
	if String(by_event.get("cue_made", {}).get("score_context", "")) != "lead_change" \
	or String(by_event.get("cue_made", {}).get("broadcast_package_kind", "")) != "made_basket" \
	or String(by_kind.get("period_start", {}).get("camera_state", "")) != "TRANSITION" \
	or String(by_kind.get("free_throw_made", {}).get("camera_state", "")) != "FREE_THROW" \
	or String(by_kind.get("inbound", {}).get("camera_state", "")) != "INBOUND" \
	or String(by_kind.get("timeout", {}).get("camera_state", "")) != "STOPPAGE" \
	or String(by_event.get("cue_shot_clock", {}).get("camera_state", "")) != "STOPPAGE" \
	or String(by_kind.get("period_end", {}).get("camera_state", "")) != "PERIOD_BREAK" \
	or String(by_kind.get("game_final", {}).get("camera_state", "")) != "GAME_FINAL" \
	or String(by_event.get("cue_made", {}).get("crowd_level", "")) != "strong" \
	or String(by_event.get("cue_tie", {}).get("crowd_level", "")) != "mild" \
	or not ("shot_clock_buzzer" in by_event.get("cue_shot_clock", {}).get("audio_cues", [])) \
	or not ("timeout_signal" in by_kind.get("timeout", {}).get("audio_cues", [])):
		_fail("Cue planner failed event-to-camera, score, or broadcast context mapping.")
		return false
	var tie_cue: Dictionary = by_event.get("cue_tie", {})
	if String(tie_cue.get("score_context", "")) != "tie":
		_fail("Cue planner failed to identify a score tie from authoritative scores.")
		return false
	return true


func _run_watched_variant(repository, inputs: Dictionary, mode: Dictionary) -> Dictionary:
	var screen = LiveGameScreenScript.new()
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(screen)
	await get_tree().process_frame
	screen.set_audio_preferences(1.0, 0.35, 0.8, 0.8, bool(mode.get("muted", false)))
	screen.set_camera_preferences(
		bool(mode.get("camera_enabled", true)),
		bool(mode.get("reduced_motion", false))
	)
	var initialized = screen.start_game(
		repository,
		inputs.home_roster,
		inputs.away_roster,
		inputs.home_coaching,
		inputs.away_coaching,
		80123,
		RulesConfigScript.short_game(8.0)
	)
	if not bool(initialized.get("accepted", false)):
		screen.free()
		return {"error": "Live Game initialization failed in %s: %s" % [
			String(mode.get("name", "")),
			String(initialized.get("error", "")),
		]}
	screen.controller.set_playback_speed(8.0)
	if not await _validate_camera_states(screen, mode):
		screen.free()
		return {"error": String(validation_report.get("failure", "Camera-state validation failed."))}
	while screen.controller.current_state != ControllerScript.State.GAME_FINAL:
		if screen.controller.current_state == ControllerScript.State.PERIOD_BREAK:
			screen.controller.resume_at_period_break()
		var step_result: Dictionary = await screen.controller.advance_one_step(true)
		if not bool(step_result.get("accepted", false)):
			screen.free()
			return {"error": "Watched game failed in %s: %s" % [
				String(mode.get("name", "")),
				String(step_result.get("error", "")),
			]}
		if screen.controller.current_state == ControllerScript.State.ERROR:
			screen.free()
			return {"error": "Live Game entered ERROR in %s." % String(mode.get("name", ""))}
	var result = screen.controller.simulation.current_result()
	var diagnostics: Dictionary = screen.presentation_diagnostics()
	var audio: Dictionary = diagnostics.get("audio", {})
	var camera: Dictionary = diagnostics.get("camera", {})
	var arena: Dictionary = diagnostics.get("arena", {})
	var report = {
		"name": String(mode.get("name", "")),
		"muted": bool(audio.get("muted", false)),
		"camera_enabled": bool(camera.get("enabled", false)),
		"reduced_motion": bool(camera.get("reduced_motion", false)),
		"result": result.to_dictionary(),
		"cue_counts": audio.get("cue_counts", {}),
		"missing_audio_assets": audio.get("missing_audio_assets", []),
		"crowd_responses": arena.get("crowd_responses", {}),
		"effect_counts": arena.get("effects", {}),
		"camera_states": camera.get("state_history", []),
		"static_transform": (
			not bool(camera.get("enabled", true))
			or bool(camera.get("reduced_motion", false))
		) and screen.court_surface.scale == Vector2.ONE,
	}
	if not bool(camera.get("static_transform", true)):
		screen.free()
		return {"error": "Static camera preference changed the court transform."}
	screen.free()
	return report


func _validate_camera_states(screen, mode: Dictionary) -> bool:
	var camera = screen.camera_controller
	var static_position = screen.court_surface.position
	var static_scale = screen.court_surface.scale
	for state in CAMERA_STATES:
		var completed = await camera.transition_to(
			String(state),
			Vector2(0.82, 0.28),
			true,
			true
		)
		if not completed or camera.current_state != String(state):
			validation_report["failure"] = "Camera did not reach requested state %s." % String(state)
			return false
		if (not bool(mode.get("camera_enabled", true)) or bool(mode.get("reduced_motion", false))) \
		and (screen.court_surface.position != static_position or screen.court_surface.scale != static_scale):
			validation_report["failure"] = "Static camera moved the court for state %s." % String(state)
			return false
	camera.cancel_and_reconcile("JUMP_BALL", Vector2(0.5, 0.5))
	return true


func _validate_live_controls(repository, inputs: Dictionary) -> bool:
	var screen = LiveGameScreenScript.new()
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(screen)
	await get_tree().process_frame
	var initialized = screen.start_game(
		repository,
		inputs.home_roster,
		inputs.away_roster,
		inputs.home_coaching,
		inputs.away_coaching,
		80123,
		RulesConfigScript.short_game(8.0)
	)
	if not bool(initialized.get("accepted", false)):
		_fail("Control-test Live Game initialization failed: " + String(initialized.get("error", "")))
		return false
	for speed in [1.0, 2.0, 4.0]:
		screen.controller.set_playback_speed(speed)
		if screen.controller.playback_speed != speed \
		or screen.presentation_player.playback_speed != speed \
		or screen.broadcast_overlay.playback_speed != speed \
		or screen.camera_controller.playback_speed != speed \
		or screen.reaction_layer.playback_speed != speed \
		or screen.audio_system.gameplay_playback_speed != speed:
			_fail("Playback speed %dx did not propagate to all presentation systems." % int(speed))
			return false
	screen.controller.set_playback_speed(1.0)

	if not screen.controller.request_single_step(false):
		_fail("Could not request an initial presentation step for pause validation.")
		return false
	var active = await _wait_for_active_step(screen.controller, 600)
	if not active:
		_fail("No active presentation step became available for pause validation.")
		return false
	_start_control_camera_transition(
		screen.camera_controller,
		"TRANSITION",
		screen.court_surface.ball_position,
		1
	)
	await get_tree().process_frame
	if not screen.camera_controller.is_transitioning:
		_fail("Camera did not begin its pause-test transition.")
		return false
	screen.controller.pause_playback()
	if screen.controller.current_state != screen.controller.State.PAUSED \
	or not screen.camera_controller.paused \
	or not screen.audio_system.paused \
	or not screen.reaction_layer.paused:
		_fail("Pause did not suspend camera, audio, and arena reactions.")
		return false
	var paused_position = screen.court_surface.position
	var paused_scale = screen.court_surface.scale
	var paused_steps = screen.controller.simulation.step_count
	for _frame in range(3):
		await get_tree().process_frame
	if screen.court_surface.position != paused_position \
	or screen.court_surface.scale != paused_scale \
	or screen.controller.simulation.step_count != paused_steps:
		_fail("Court camera or authoritative simulation advanced while paused.")
		return false
	screen.controller.resume_playback()
	if not await _wait_for_safe_boundary(screen.controller, 1200):
		_fail("Paused presentation did not resume to a safe step boundary.")
		return false
	await _wait_for_camera_transition(1)

	if not screen.controller.request_single_step(false):
		_fail("Could not request a second step for skip validation.")
	active = await _wait_for_active_step(screen.controller, 600)
	if not active:
		_fail("No active presentation step became available for skip validation.")
		return false
	_start_control_camera_transition(
		screen.camera_controller,
		"TRANSITION",
		screen.court_surface.ball_position,
		2
	)
	await get_tree().process_frame
	var skipped_step_count = screen.controller.simulation.step_count
	if not screen.controller.skip_presentation():
		_fail("Skip was rejected during an active presentation step.")
		return false
	if screen.camera_controller.is_transitioning \
	or screen.camera_controller.paused \
	or screen.reaction_layer.diagnostics().get("active_effects", 0) != 0:
		_fail("Skip did not cancel and reconcile transient presentation state.")
		return false
	if not await _wait_for_safe_boundary(screen.controller, 1200):
		_fail("Skipped presentation did not reconcile to a safe boundary.")
		return false
	await _wait_for_camera_transition(2)
	if screen.controller.simulation.step_count != skipped_step_count \
	or screen.court_surface.score != screen.controller.visualization_adapter.state.score:
		_fail("Skip changed the resolved step count or failed to reconcile the court score.")
		return false
	screen.free()
	return true


func _start_control_camera_transition(camera, state: String, ball_position: Vector2, test_id: int) -> void:
	var completed = await camera.transition_to(state, ball_position, false, false)
	_camera_transition_results[test_id] = completed
	camera_transition_completed.emit(test_id, completed)


func _wait_for_camera_transition(test_id: int) -> void:
	while not _camera_transition_results.has(test_id):
		var completion = await camera_transition_completed
		if int(completion[0]) == test_id:
			_camera_transition_results[test_id] = bool(completion[1])


func _wait_for_active_step(controller, frame_limit: int) -> bool:
	for _frame in range(frame_limit):
		if controller._step_active \
		and controller.current_state == ControllerScript.State.PRESENTING_STEP:
			return true
		if controller.current_state in [
			ControllerScript.State.COACHING_WINDOW,
			ControllerScript.State.PERIOD_BREAK,
			ControllerScript.State.GAME_FINAL,
			ControllerScript.State.ERROR,
		]:
			return false
		await get_tree().process_frame
	return false


func _wait_for_safe_boundary(controller, frame_limit: int) -> bool:
	for _frame in range(frame_limit):
		if not controller._step_active \
		and controller.current_state in [
			ControllerScript.State.COACHING_WINDOW,
			ControllerScript.State.PERIOD_BREAK,
			ControllerScript.State.GAME_FINAL,
		]:
			return true
		if controller.current_state == ControllerScript.State.ERROR:
			return false
		await get_tree().process_frame
	return false


func _validate_baseline(result) -> bool:
	return result.seed_value == 80123 \
		and result.final_score == {"CHF": 53, "KYW": 58} \
		and result.winner_team_code == "KYW" \
		and result.gameplay_events.size() == 234 \
		and result.event_chunks.size() == 121 \
		and result.outcomes.size() == 124 \
		and result.rng_draw_count == 1189


func _open_log() -> void:
	var log_directory = ProjectSettings.globalize_path("user://logs")
	DirAccess.make_dir_recursive_absolute(log_directory)
	_log_file = FileAccess.open("user://logs/phase7d_validation.log", FileAccess.WRITE)
	if _log_file == null:
		push_error("Could not create Phase 7D validation log: " + error_string(FileAccess.get_open_error()))


func _fail(message: String) -> void:
	validation_report["failure"] = message
	_finish(false, message)


func _finish(success: bool, message: String) -> void:
	if _validation_finished:
		return
	_validation_finished = true
	validation_succeeded = success
	validation_report["result"] = "PASS" if success else "FAIL"
	validation_report["message"] = message
	var result_line = "PHASE7D_RESULT=%s | %s" % [
		"PASS" if success else "FAIL",
		message,
	]
	print(result_line)
	if _log_file != null:
		_log_file.store_line(result_line)
		_log_file.store_line(JSON.stringify(validation_report))
		_log_file.flush()
		_log_file.close()
	status_label.text = message
	status_label.modulate = Color("#82d8a0") if success else Color("#ff8e8e")
	if not success:
		push_error(result_line)
	validation_finished.emit(success, message, validation_report.duplicate(true))
