extends Control

signal validation_finished(success: bool, message: String, report: Dictionary)

const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const RulesConfigScript = preload("res://game/models/rules_config.gd")
const SimulationScript = preload("res://game/basketball_simulation.gd")
const ControllerScript = preload("res://game/presentation/live_game_controller.gd")
const LiveGameScreenScript = preload("res://game/presentation/live_game_screen.gd")
const PfaPresentationCatalogScript = preload("res://game/presentation/pfa_presentation_catalog.gd")
const BroadcastPlannerScript = preload("res://game/presentation/broadcast_presentation_planner.gd")
const ArenaStageScript = preload("res://game/presentation/arena_court_stage.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")

var status_label: Label
var validation_report: Dictionary = {}
var _validation_finished: bool = false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	status_label = Label.new()
	status_label.text = "Running Phase 7C arena and broadcast validation..."
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	status_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	status_label.z_index = 100
	add_child(status_label)
	call_deferred("_run_validation")


func _run_validation() -> void:
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_fail("BasketballDataRepository is unavailable.")
		return
	var catalog = PfaPresentationCatalogScript.new()
	catalog.configure(repository)
	var profiles = catalog.enumerate_profiles()
	if profiles.size() != 30:
		_fail("Expected 30 PFA presentation profiles, got %d." % profiles.size())
		return
	if not await _validate_court_calibration(profiles):
		return

	var inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_fail(String(inputs.error))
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
		_fail("Reference game failed: " + reference_result.error)
		return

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
		_fail("Live Game initialization failed: " + String(initialized.get("error", "")))
		return
	screen.controller.set_playback_speed(8.0)
	if String(screen.broadcast_overlay.last_package.get("kind", "")) != "pregame" \
	or screen.broadcast_overlay.home_lineup_label.text.get_slice("\n", 1).is_empty() \
	or screen.court_surface.referee_crew.persistent_count() != 3:
		_fail("Pregame lineup package or the persistent three-official crew did not initialize.")
		return
	if not _validate_referee_procedures(screen):
		return

	var watched_steps = 0
	var observed_kinds: Dictionary = {}
	var observed_packages: Dictionary = {}
	while screen.controller.current_state != ControllerScript.State.GAME_FINAL:
		if screen.controller.current_state == ControllerScript.State.PERIOD_BREAK:
			screen.controller.resume_at_period_break()
		var step_result: Dictionary = await screen.controller.advance_one_step()
		if not bool(step_result.get("accepted", false)):
			_fail("Watched step failed: " + String(step_result.get("error", "")))
			return
		var chunk: Dictionary = step_result.get("event_chunk", {})
		for event_value in chunk.get("events", []):
			var event: Dictionary = event_value
			observed_kinds[String(event.get("kind", ""))] = true
		for package_value in screen.controller.last_broadcast_plan:
			var package: Dictionary = package_value
			observed_packages[String(package.get("kind", ""))] = true
			if float(package.get("duration_seconds", 0.0)) <= 0.0:
				_fail("Broadcast package has an invalid duration: " + str(package))
				return
		var snapshot = screen.controller.current_view_snapshot()
		if not _scorebug_matches_snapshot(screen, snapshot):
			_fail("Scorebug diverged from its authoritative snapshot.")
			return
		if screen.court_surface.referee_crew.persistent_count() != 3:
			_fail("Referee presenters were duplicated or removed during playback.")
			return
		if screen.controller.event_messages.size() > 40 \
		or screen.broadcast_overlay.get_child_count() != 1 \
		or screen.arena_stage.court_surface.player_markers.size() != 10:
			_fail("A presentation list, effect element, or marker collection exceeded its bound.")
			return
		watched_steps += 1
		if watched_steps > 10000:
			_fail("Watched game exceeded its bounded step count.")
			return

	var watched_result = screen.controller.simulation.current_result()
	if watched_result.to_dictionary() != reference_result.to_dictionary():
		_fail("Broadcast presentation changed the authoritative simulation result.")
		return
	var home_code = String(inputs.home_roster.pfa_team_code)
	var away_code = String(inputs.away_roster.pfa_team_code)
	if int(watched_result.final_score.get(home_code, -1)) != 53 \
	or int(watched_result.final_score.get(away_code, -1)) != 58 \
	or watched_result.winner_team_code != away_code \
	or watched_result.event_chunks.size() != 121 \
	or watched_result.gameplay_events.size() != 234 \
	or watched_result.outcomes.size() != 124 \
	or watched_result.rng_draw_count != 1189:
		_fail("Seed 80123 baseline changed: " + str(watched_result.to_dictionary()))
		return
	if screen.controller.last_broadcast_plan.is_empty() \
	or String(screen.controller.last_broadcast_plan.back().get("kind", "")) != "game_final":
		_fail("The authoritative Game Final package was not presented.")
		return
	if String(screen.broadcast_overlay.last_package.get("kind", "")) != "game_final":
		_fail("The authoritative Game Final package was not presented.")
		return

	var planner = BroadcastPlannerScript.new()
	planner.configure(screen.controller.player_metadata, screen.controller.team_details)
	if not await _validate_package_translation(
		planner,
		reference_simulation,
		inputs,
		screen.broadcast_overlay
	):
		return
	validation_report["watched_game"] = {
		"home_team": home_code,
		"away_team": away_code,
		"chunks": watched_result.event_chunks.size(),
		"events": watched_result.gameplay_events.size(),
		"outcomes": watched_result.outcomes.size(),
		"rng_draws": watched_result.rng_draw_count,
		"score": watched_result.final_score.duplicate(true),
		"winner": watched_result.winner_team_code,
		"watched_steps": watched_steps,
		"observed_event_kinds": observed_kinds.keys(),
		"observed_package_kinds": observed_packages.keys(),
		"controlled_package_cases": validation_report.get("controlled_package_cases", 0),
	}
	_finish(true, "Phase 7C court, referee, scorebug, package, and watched-game validation passed.")


func _validate_court_calibration(profiles: Array) -> bool:
	var stage = ArenaStageScript.new()
	stage.size = Vector2(640.0, 300.0)
	add_child(stage)
	await get_tree().process_frame
	var audit: Array[Dictionary] = []
	for profile in profiles:
		if profile.court == null:
			_fail("Court source did not load for " + profile.code)
			return false
		var details: Dictionary = profile.to_dictionary()
		stage.configure_profile(details)
		await get_tree().process_frame
		var layout: Dictionary = stage.layout_audit()
		var calibration: Dictionary = details.get("court_calibration", {})
		var canonical_aspect = float(layout.get("canonical_aspect", 0.0))
		if not bool(calibration.get("playable_region_identified", false)) \
		or bool(calibration.get("calibration_valid", false)) \
		or String(calibration.get("fallback_mode", "")) != "neutral_canonical_surface" \
		or String(layout.get("fit_mode", "")) != "neutral_canonical_overlay" \
		or not bool(layout.get("source_court_masked", false)) \
		or not bool(layout.get("normalized_mapping_isotropic", false)) \
		or absf(canonical_aspect - CourtSpaceScript.COURT_ASPECT) > 0.002:
			_fail("Unsafe court calibration or canonical mapping for %s: %s" % [
				profile.code,
				str({"calibration": calibration, "layout": layout}),
			])
			return false
		var playable_rect: Rect2 = CourtSpaceScript.court_rect(
			Rect2(Vector2.ZERO, stage.court_surface.size)
		)
		for point in [
			CourtSpaceScript.LEFT_RIM,
			CourtSpaceScript.RIGHT_RIM,
			CourtSpaceScript.zone("CENTER"),
		]:
			var screen_point = CourtSpaceScript.to_screen(point, Rect2(Vector2.ZERO, stage.court_surface.size))
			if not playable_rect.has_point(screen_point):
				_fail("Canonical basket or center mapping falls outside the playable surface for " + profile.code)
				return false
		audit.append({
			"code": profile.code,
			"source_aspect": profile.court_source_aspect,
			"fit_mode": profile.court_fit_mode,
			"canonical_aspect": canonical_aspect,
			"fallback": String(calibration.get("fallback_mode", "")),
			"alignment_status": String(calibration.get("basket_alignment_status", "")),
			"issue": String(calibration.get("remaining_issue", "")),
		})
	validation_report["court_audit"] = audit
	stage.queue_free()
	return true


func _validate_referee_procedures(screen) -> bool:
	var crew = screen.court_surface.referee_crew
	var state_before = screen.controller.simulation.game.snapshot()
	var rng_before = screen.controller.simulation.random.draw_count
	var home_code = String(screen.controller.simulation.game.home.team_code)
	var away_code = String(screen.controller.simulation.game.away.team_code)
	var cases = [
		{"kind": "jump_ball", "flow": "JUMP_BALL", "possession_team_code": ""},
		{"kind": "foul", "flow": "DEAD_BALL", "possession_team_code": home_code},
		{"kind": "inbound", "flow": "THROW_IN_PENDING", "possession_team_code": away_code},
		{"kind": "free_throw_made", "flow": "FREE_THROW_PENDING", "possession_team_code": home_code},
		{"kind": "period_end", "flow": "PERIOD_END", "possession_team_code": ""},
		{"kind": "game_final", "flow": "GAME_FINAL", "possession_team_code": ""},
	]
	for test_case in cases:
		crew.update_from_state({
			"home_team_code": home_code,
			"away_team_code": away_code,
			"period": 1,
			"flow": String(test_case.flow),
			"possession_team_code": String(test_case.possession_team_code),
			"ball_position": {"x": 0.51, "y": 0.39},
		}, String(test_case.kind))
		var positions = crew.normalized_positions()
		if positions.size() != 3 or crew.persistent_count() != 3:
			_fail("Referee procedure changed the persistent three-official crew size.")
			return false
		for position in positions:
			if position.x < -0.02 or position.x > 1.02 \
			or position.y < -0.02 or position.y > 1.02:
				_fail("Referee presentation left the arena court bounds: " + str(position))
				return false
	if screen.controller.simulation.game.snapshot() != state_before \
	or screen.controller.simulation.random.draw_count != rng_before:
		_fail("Referee presentation changed GameState or simulation RNG.")
		return false
	return true


func _validate_package_translation(planner, simulation, inputs: Dictionary, overlay) -> bool:
	var home_code = String(inputs.home_roster.pfa_team_code)
	var away_code = String(inputs.away_roster.pfa_team_code)
	var home_player = String(inputs.home_roster.entries[0].player_id)
	var away_player = String(inputs.away_roster.entries[0].player_id)
	var fixtures: Array[Dictionary] = [
		{"kind": "jump_ball", "event_id": "mapping_jump", "team_code": home_code},
		{"kind": "shot_made", "event_id": "mapping_two", "team_code": home_code,
			"player_id": home_player, "metadata": {"shot_value": 2}},
		{"kind": "shot_made", "event_id": "mapping_three", "team_code": home_code,
			"player_id": home_player, "secondary_player_id": away_player,
			"metadata": {"shot_value": 3}},
		{"kind": "rebound", "event_id": "mapping_rebound", "team_code": home_code,
			"player_id": home_player, "metadata": {"offensive": true}},
		{"kind": "steal", "event_id": "mapping_steal", "team_code": home_code,
			"player_id": home_player},
		{"kind": "block", "event_id": "mapping_block", "team_code": home_code,
			"player_id": home_player, "secondary_player_id": away_player},
		{"kind": "turnover", "event_id": "mapping_turnover", "team_code": away_code,
			"player_id": away_player, "metadata": {"turnover_type": "live_ball"}},
		{"kind": "foul", "event_id": "mapping_foul", "team_code": away_code,
			"player_id": away_player, "secondary_player_id": home_player,
			"metadata": {"foul_type": "shooting", "free_throws_awarded": 2,
				"penalty_in_effect": true, "counts_as_team_foul": true,
				"player_foul_total_after": 2, "team_foul_count_after": 5}},
		{"kind": "player_disqualified", "event_id": "mapping_foul_out",
			"team_code": away_code, "player_id": away_player,
			"metadata": {"foul_total": 6}},
		{"kind": "free_throw_made", "event_id": "mapping_free_throw",
			"team_code": home_code, "player_id": home_player,
			"metadata": {"made": true, "attempt_number": 2, "total_attempts": 2}},
		{"kind": "substitution", "event_id": "mapping_substitution",
			"team_code": home_code, "player_id": home_player,
			"secondary_player_id": away_player},
		{"kind": "timeout", "event_id": "mapping_timeout", "team_code": home_code,
			"period": 2, "game_clock_seconds": 251.0,
			"score_after": {home_code: 24, away_code: 19},
			"metadata": {"regulation_timeouts_used_after": 2}},
		{"kind": "inbound", "event_id": "mapping_inbound", "team_code": away_code,
			"metadata": {"restart_spot": "SIDELINE_FT_EXT_UP"}},
		{"kind": "period_end", "event_id": "mapping_period_end", "period": 2,
			"score_after": {home_code: 24, away_code: 19},
			"metadata": {"completed_period": 2}},
		{"kind": "game_final", "event_id": "mapping_final",
			"score_after": {home_code: 53, away_code: 58},
			"metadata": {"winner_team_code": away_code}},
	]
	var required_package_kinds: Dictionary = {
		"opening_jump": true,
		"made_basket": true,
		"made_three": true,
		"offensive_rebound": true,
		"steal": true,
		"block": true,
		"turnover": true,
		"foul": true,
		"foul_out": true,
		"free_throw": true,
		"substitution": true,
		"timeout": true,
		"inbound": true,
		"period_end": true,
		"game_final": true,
	}
	var covered: Dictionary = {}
	for fixture in fixtures:
		fixture["score_after"] = fixture.get("score_after", {home_code: 24, away_code: 19})
		fixture["period"] = int(fixture.get("period", 1))
		fixture["game_clock_seconds"] = float(fixture.get("game_clock_seconds", 600.0))
		var package: Dictionary = planner.plan_event(fixture, simulation.box_score)
		if package.is_empty() or not package.has("event_id") \
		or float(package.get("duration_seconds", 0.0)) <= 0.0:
			_fail("Controlled broadcast mapping failed for " + String(fixture.get("kind", "")))
			return false
		package["keep_visible"] = true
		var package_batch: Array[Dictionary] = [package]
		if not await overlay.play_packages(package_batch, true):
			_fail("Broadcast overlay rejected package: " + String(package.get("kind", "")))
			return false
		covered[String(package.get("kind", ""))] = true
	for overtime_number in [1, 2, 3, 4]:
		var overtime_package: Dictionary = planner.plan_event({
			"kind": "overtime_start",
			"event_id": "mapping_ot_%d" % overtime_number,
			"period": 4 + overtime_number,
			"metadata": {"overtime_number": overtime_number},
			"score_after": {home_code: 53, away_code: 53},
		})
		var expected = "OVERTIME" if overtime_number == 1 else "%dOT" % overtime_number
		if String(overtime_package.get("title", "")) != expected:
			_fail("Overtime package label failed for OT%d." % overtime_number)
			return false
		var overtime_package_batch: Array[Dictionary] = [overtime_package]
		if not await overlay.play_packages(overtime_package_batch, true):
			_fail("Broadcast overlay rejected overtime package for OT%d." % overtime_number)
			return false
		covered["overtime"] = true
	for package_kind in required_package_kinds:
		if not covered.has(String(package_kind)):
			_fail("No controlled translation coverage for package: " + String(package_kind))
			return false
	validation_report["controlled_package_cases"] = fixtures.size() + 4
	return true


func _scorebug_matches_snapshot(screen, snapshot: Dictionary) -> bool:
	var home: Dictionary = snapshot.get("home", {})
	var away: Dictionary = snapshot.get("away", {})
	if screen.home_score_label.text != str(int(home.get("score", -1))) \
	or screen.away_score_label.text != str(int(away.get("score", -1))) \
	or screen.period_label.text != String(snapshot.get("period_label", "")) \
	or screen.home_timeouts_label.text != "TO %d" % int(home.get("timeouts_remaining", -1)) \
	or screen.away_timeouts_label.text != "TO %d" % int(away.get("timeouts_remaining", -1)):
		return false
	if not screen.home_penalty_label.text.begins_with(
		"F %d" % int(home.get("team_fouls_this_period", -1))
	) or not screen.away_penalty_label.text.begins_with(
		"F %d" % int(away.get("team_fouls_this_period", -1))
	):
		return false
	var possession = String(snapshot.get("possession_team_code", ""))
	var expected_possession = "POS —" if possession.is_empty() else (
		"POS " + String(screen.controller.team_details.get(possession, {}).get("name", possession))
	)
	return screen.possession_label.text == expected_possession


func _fail(message: String) -> void:
	push_error("PHASE7C_VALIDATION_FAIL: " + message)
	_finish(false, message)


func _finish(success: bool, message: String) -> void:
	if _validation_finished:
		return
	_validation_finished = true
	validation_report["result"] = "PASS" if success else "FAIL"
	validation_report["message"] = message
	status_label.text = message
	status_label.modulate = Color("#82d8a0") if success else Color("#ff8e8e")
	validation_finished.emit(success, message, validation_report.duplicate(true))
