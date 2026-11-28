extends Control

const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const RulesConfigScript = preload("res://game/models/rules_config.gd")
const SimulationScript = preload("res://game/basketball_simulation.gd")
const ControllerScript = preload("res://game/presentation/live_game_controller.gd")
const CourtSurfaceScript = preload("res://game/presentation/court_surface.gd")
const PresentationPlayerScript = preload("res://game/presentation/presentation_player.gd")
const BroadcastOverlayScript = preload("res://game/presentation/broadcast_package_overlay.gd")

var status_label: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	status_label = Label.new()
	status_label.text = "Running Live Game validation..."
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	status_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	status_label.z_index = 100
	add_child(status_label)
	call_deferred("_run_validation")


func _run_validation() -> void:
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null:
		_fail("BasketballDataRepository autoload is unavailable.")
		return
	var inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_fail(String(inputs.error))
		return
	var full_simulation = SimulationScript.new()
	full_simulation.set_repository(repository)
	var full_init = full_simulation.initialize_game(
		inputs.home_roster,
		inputs.away_roster,
		inputs.home_coaching,
		inputs.away_coaching,
		80123,
		RulesConfigScript.short_game(8.0)
	)
	if not bool(full_init.get("accepted", false)):
		_fail("Full-simulation initialization failed: " + str(full_init.get("issues", [])))
		return
	var full_result = full_simulation.simulate_to_completion()
	if not full_result.accepted or not full_result.completed:
		_fail("Full simulation failed: " + full_result.error)
		return

	var controller = _new_controller()
	var live_init = controller.start_game(
		repository,
		inputs.home_roster,
		inputs.away_roster,
		inputs.home_coaching,
		inputs.away_coaching,
		80123,
		RulesConfigScript.short_game(8.0)
	)
	if not bool(live_init.get("accepted", false)):
		_fail("Live Game initialization failed: " + String(live_init.get("error", "")))
		return
	var watched_steps = 0
	while controller.current_state != ControllerScript.State.GAME_FINAL:
		if controller.current_state == ControllerScript.State.PERIOD_BREAK:
			controller.resume_at_period_break()
		var watched_step: Dictionary = await controller.advance_one_step(true)
		if not bool(watched_step.get("accepted", false)):
			_fail("Watched step failed: " + String(watched_step.get("error", "")))
			return
		watched_steps += 1
		var presentation_issues: Array[String] = controller.visualization_adapter.state.validate()
		if not presentation_issues.is_empty():
			_fail("Presentation state failed validation: " + str(presentation_issues))
			return
		if watched_steps > 10000:
			_fail("Watched game exceeded its step limit.")
			return

	var watched_result = controller.simulation.current_result()
	if watched_result.to_dictionary() != full_result.to_dictionary():
		_fail("Watched and full simulations diverged.")
		return
	var home_code = inputs.home_roster.pfa_team_code
	var away_code = inputs.away_roster.pfa_team_code
	if int(full_result.final_score.get(home_code, -1)) != 53 \
	or int(full_result.final_score.get(away_code, -1)) != 58 \
	or full_result.winner_team_code != away_code \
	or full_result.event_chunks.size() != 121 \
	or full_result.gameplay_events.size() != 234 \
	or full_result.rng_draw_count != 1189:
		_fail("The established seed 80123 baseline changed: " + str(full_result.to_dictionary()))
		return
	if controller.team_details.get(home_code, {}).get("name", "") == home_code \
	or controller.team_details.get(away_code, {}).get("name", "") == away_code:
		_fail("PFA franchise display names did not resolve.")
		return

	var coaching_test = _new_controller()
	var coaching_init = coaching_test.start_game(
		repository,
		inputs.home_roster,
		inputs.away_roster,
		inputs.home_coaching,
		inputs.away_coaching,
		80123,
		RulesConfigScript.short_game(8.0),
		{"cpu_team_codes": [inputs.away_roster.pfa_team_code]}
	)
	if not bool(coaching_init.get("accepted", false)):
		_fail("Coaching-control initialization failed.")
		return
	if coaching_test.request_coaching_change("timeout_request", true):
		_fail("A pre-game timeout request was incorrectly accepted.")
		return
	if coaching_test.simulation.game.home.coaching.timeout_requested:
		_fail("A rejected timeout request changed CoachingState.")
		return
	var featured_id = String(inputs.home_roster.entries[0].player_id)
	if not coaching_test.request_coaching_change("featured_player", featured_id):
		_fail("A valid featured-player coaching change was rejected.")
		return
	if coaching_test.simulation.game.home.coaching.featured_player_id != featured_id:
		_fail("Featured-player change did not reach simulation-owned coaching state.")
		return
	if not coaching_test.request_coaching_change("offense", "paint"):
		_fail("A valid offensive coaching change was rejected.")
		return
	if coaching_test.request_coaching_change("offense", "not-a-style"):
		_fail("Invalid offense change was reported as accepted.")
		return
	var coaching_steps = 0
	while (
		coaching_test.simulation.game.flow != coaching_test.simulation.game.Flow.LIVE_BALL
		or coaching_test.simulation.game.possession_team_code != inputs.home_roster.pfa_team_code
	):
		if coaching_test.current_state == ControllerScript.State.PERIOD_BREAK:
			coaching_test.resume_at_period_break()
		var setup_step: Dictionary = await coaching_test.advance_one_step(true)
		if not bool(setup_step.get("accepted", false)):
			_fail("Could not reach a live-ball timeout window: " + String(setup_step.get("error", "")))
			return
		coaching_steps += 1
		if coaching_steps > 100:
			_fail("Could not reach a home live-ball timeout window within 100 steps.")
			return
	var timeout_team_code = coaching_test.simulation.game.possession_team_code
	if timeout_team_code != coaching_test.controlled_team_code:
		_fail("Coaching test reached the wrong team's timeout window.")
		return
	if coaching_test.simulation.game.home.coaching.offensive_philosophy != "paint":
		_fail("CPU coaching overwrote the controlled team's manual setting.")
		return
	var timeout_team = coaching_test.simulation.game.team_state(timeout_team_code)
	var timeouts_before = timeout_team.timeouts_regulation_used
	var flow_before = coaching_test.simulation.game.flow
	var clock_before = coaching_test.simulation.game.game_clock_seconds
	var timeout_preflight = coaching_test.simulation.rules_service.validate_timeout_request(
		coaching_test.simulation.game, timeout_team_code, true
	)
	if not timeout_preflight.accepted:
		_fail("A live-ball timeout preflight was rejected: " + timeout_preflight.reason)
		return
	if timeout_team.timeouts_regulation_used != timeouts_before \
	or coaching_test.simulation.game.flow != flow_before \
	or coaching_test.simulation.game.game_clock_seconds != clock_before:
		_fail("Timeout preflight mutated authoritative game state.")
		return
	if not coaching_test.request_coaching_change("timeout_request", true):
		_fail("A legal timeout request was rejected by the controller.")
		return
	var timeout_step: Dictionary = await coaching_test.advance_one_step(true)
	if not bool(timeout_step.get("accepted", false)) \
	or not _chunk_has_event(timeout_step.get("event_chunk", {}), "timeout"):
		_fail("A submitted timeout did not resolve through RulesService.")
		return

	var playback_test = _new_controller()
	var playback_init = playback_test.start_game(
		repository,
		inputs.home_roster,
		inputs.away_roster,
		inputs.home_coaching,
		inputs.away_coaching,
		80123,
		RulesConfigScript.short_game(8.0)
	)
	if not bool(playback_init.get("accepted", false)):
		_fail("Playback-control initialization failed.")
		return
	playback_test.set_playback_speed(4.0)
	if playback_test.presentation_player.playback_speed != 4.0 \
	or playback_test.broadcast_overlay.playback_speed != 4.0:
		_fail("Playback speed was not applied to presentation and broadcast effects.")
		return
	playback_test.set_playback_speed(0.1)
	var package_step_attempts = 0
	while not playback_test.broadcast_overlay.visible and package_step_attempts < 20:
		if playback_test.current_state == ControllerScript.State.PERIOD_BREAK:
			playback_test.resume_at_period_break()
		if not playback_test.request_single_step(false):
			_fail("A safe single step was rejected while finding a broadcast package.")
			return
		playback_test.presentation_player.set_speed(4.0)
		for _frame in range(600):
			if playback_test.broadcast_overlay.visible \
			or playback_test.current_state in [
				ControllerScript.State.COACHING_WINDOW,
				ControllerScript.State.PERIOD_BREAK,
				ControllerScript.State.GAME_FINAL,
				ControllerScript.State.ERROR,
			]:
				break
			await get_tree().process_frame
		package_step_attempts += 1
	if playback_test.current_state != ControllerScript.State.PRESENTING_STEP \
	or not playback_test.broadcast_overlay.visible:
		_fail("No broadcast package remained active long enough to test playback controls.")
		return
	var paused_package = playback_test.broadcast_overlay.last_package.duplicate(true)
	playback_test.pause_playback()
	if playback_test.current_state != ControllerScript.State.PAUSED \
	or not playback_test.presentation_player.paused \
	or not playback_test.broadcast_overlay.paused \
	or not playback_test.broadcast_overlay.visible:
		_fail("Pause did not suspend choreography and broadcast effects.")
		return
	var paused_step_count = playback_test.simulation.step_count
	for _frame in range(3):
		await get_tree().process_frame
	if playback_test.simulation.step_count != paused_step_count \
	or playback_test.broadcast_overlay.last_package != paused_package \
	or not playback_test.broadcast_overlay.visible:
		_fail("Simulation or broadcast package advanced while presentation was paused.")
		return
	playback_test.resume_playback()
	if playback_test.broadcast_overlay.paused \
	or playback_test.current_state != ControllerScript.State.PRESENTING_STEP:
		_fail("Resume did not continue the active broadcast package.")
		return
	var offense_before = playback_test.simulation.game.home.coaching.offensive_philosophy
	if not playback_test.request_coaching_change("offense", "paint"):
		_fail("Coaching change could not be queued during presentation.")
		return
	if playback_test.simulation.game.home.coaching.offensive_philosophy != offense_before:
		_fail("Queued coaching change affected the in-flight presentation step.")
		return
	if not playback_test.skip_presentation():
		_fail("Skip request was rejected during an active broadcast package.")
		return
	for _frame in range(60):
		if playback_test.current_state == ControllerScript.State.COACHING_WINDOW \
		and not playback_test._step_active:
			break
		await get_tree().process_frame
	if playback_test.current_state != ControllerScript.State.COACHING_WINDOW \
	or playback_test._step_active:
		_fail("Skipped presentation did not finish and reconcile.")
		return
	if playback_test.broadcast_overlay.visible:
		_fail("Skip left a stale broadcast package visible.")
		return
	if playback_test.simulation.game.home.coaching.offensive_philosophy != "paint":
		_fail("Queued coaching change was not applied at the next safe boundary.")
		return
	if playback_test.court_surface.score != playback_test.visualization_adapter.state.score:
		_fail("Skipped presentation did not reconcile the court score.")
		return

	print(
		"LIVE_GAME_VALIDATION_PASS steps=%d chunks=%d events=%d score=%s-%s rng=%d coaching=pause-skip-timeout" % [
			watched_steps,
			watched_result.event_chunks.size(),
			watched_result.gameplay_events.size(),
			str(full_result.final_score.get(home_code, 0)),
			str(full_result.final_score.get(away_code, 0)),
			full_result.rng_draw_count,
		]
	)
	status_label.text = "LIVE GAME VALIDATION PASS"


func _new_controller():
	var court = CourtSurfaceScript.new()
	court.custom_minimum_size = Vector2(900.0, 500.0)
	add_child(court)
	var player = PresentationPlayerScript.new()
	add_child(player)
	var overlay = BroadcastOverlayScript.new()
	add_child(overlay)
	var controller = ControllerScript.new()
	add_child(controller)
	controller.configure_presentation(court, player, overlay)
	return controller


func _fail(message: String) -> void:
	push_error("LIVE_GAME_VALIDATION_FAIL: " + message)
	if is_instance_valid(status_label):
		status_label.text = "LIVE GAME VALIDATION FAIL: " + message


func _chunk_has_event(chunk: Dictionary, kind: String) -> bool:
	for event in chunk.get("events", []):
		if String(event.get("kind", "")) == kind:
			return true
	return false
