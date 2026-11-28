extends Control

const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const RulesConfigScript = preload("res://game/models/rules_config.gd")
const LiveGameScreenScript = preload("res://game/presentation/live_game_screen.gd")
const ControllerScript = preload("res://game/presentation/live_game_controller.gd")
const SimulationScript = preload("res://game/basketball_simulation.gd")
const PfaPresentationCatalogScript = preload("res://game/presentation/pfa_presentation_catalog.gd")
const PlayerMarkerScript = preload("res://game/presentation/player_marker.gd")
const TeamRosterPanelScript = preload("res://game/presentation/live_team_roster_panel.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")

var status_label: Label
var auto_run: bool = true
var validation_succeeded: bool = false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	status_label = Label.new()
	status_label.text = "Running Phase 7B PFA presentation validation..."
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	status_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	status_label.z_index = 100
	add_child(status_label)
	if auto_run:
		call_deferred("_run_validation")


func _run_validation() -> void:
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_fail("BasketballDataRepository is unavailable.")
		return

	var catalog = PfaPresentationCatalogScript.new()
	catalog.configure(repository)
	var profiles = catalog.enumerate_profiles()
	var audit: Dictionary = catalog.build_asset_audit()
	if int(audit.get("franchise_count", 0)) != 30 \
	or int(audit.get("logo_count", 0)) != 30 \
	or int(audit.get("logo_small_count", 0)) != 30 \
	or int(audit.get("court_count", 0)) != 30 \
	or int(audit.get("arena_art_count", 0)) != 1 \
	or not audit.get("missing_assets", []).is_empty() \
	or not audit.get("invalid_color_palettes", []).is_empty() \
	or not _validate_audit_details(audit, profiles) \
	or catalog.profiles.size() != profiles.size():
		_fail("PFA asset audit failed: " + str(audit))
		return
	if not _validate_matchup_contrast(catalog, profiles):
		_fail("One or more PFA color matchups have insufficient marker contrast.")
		return

	var inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_fail(String(inputs.error))
		return
	var screen = LiveGameScreenScript.new()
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
		_fail("Could not initialize the multi-franchise presentation test: " + str(initialized))
		return
	screen.court_surface.size = Vector2(620.0, 330.0)
	await get_tree().process_frame

	var game_state = screen.controller.simulation.game
	var game_before = game_state.snapshot()
	var random_draws_before = screen.controller.simulation.random.draw_count
	var sample_point = Vector2(0.23, 0.74)
	if screen.court_surface.player_markers.size() != 10 \
	or not _validate_player_identity_separation(screen.controller):
		_fail("Live Game player metadata or bounded marker count is invalid.")
		return
	for profile in profiles:
		if profile.logo == null or profile.logo_small == null or profile.court == null:
			_fail("A PFA profile is missing source art unexpectedly: " + profile.code)
			return
		var source_rect: Rect2 = profile.court_source_rect
		if source_rect.position.x < 0.0 or source_rect.position.y < 0.0 \
		or source_rect.end.x > 1.0 or source_rect.end.y > 1.0:
			_fail("Court crop is outside normalized texture bounds: " + profile.code)
			return
		screen._apply_team_identity(true, profile.to_dictionary())
		screen._apply_team_identity(false, profile.to_dictionary())
		if screen.home_name_label.text != profile.display_name \
		or screen.away_name_label.text != profile.display_name \
		or screen.home_logo.texture != profile.logo_small \
		or screen.away_logo.texture != profile.logo_small:
			_fail("Scorebug identity did not resolve for " + profile.code)
			return
		screen.court_surface.set_court_artwork(profile.court, source_rect, profile.code)
		if screen.court_surface.court_artwork_code != profile.code:
			_fail("Court artwork profile did not update for " + profile.code)
			return
		var court_rect = Rect2(Vector2.ZERO, screen.court_surface.size)
		var expected_position = CourtSpaceScript.to_screen(sample_point, court_rect) - Vector2(40.0, 16.0)
		if screen.court_surface.marker_screen_position("", sample_point).distance_to(expected_position) > 0.01:
			_fail("Court art changed canonical normalized mapping for " + profile.code)
			return

	var home_code = game_state.home.team_code
	var away_code = game_state.away.team_code
	screen._refresh(screen.controller.current_view_snapshot())
	if not _validate_roster_panel(screen.home_roster_panel, game_state.home) \
	or not _validate_roster_panel(screen.away_roster_panel, game_state.away):
		_fail("Active or bench display does not match the authoritative initial roster.")
		return
	if game_state.snapshot() != game_before \
	or screen.controller.simulation.random.draw_count != random_draws_before:
		_fail("PFA presentation updates mutated authoritative game or RNG state.")
		return

	var home_profile = catalog.get_profile(home_code)
	var away_profile = catalog.get_profile(away_code)
	screen._apply_team_identity(true, home_profile.to_dictionary())
	screen._apply_team_identity(false, away_profile.to_dictionary())
	screen._refresh(screen.controller.current_view_snapshot())
	if not _validate_asset_fallbacks(screen, home_profile):
		_fail("Missing-art presentation fallback failed.")
		return
	var long_name_valid = await _validate_long_name_fallback(screen)
	if not long_name_valid:
		_fail("Long-name or missing-jersey presentation fallback failed.")
		return
	var substitution_sync = await _validate_substitution_panel_sync(screen)
	if not substitution_sync:
		return
	var watched_validation = await _validate_watched_game(repository)
	if not watched_validation:
		return

	print("Phase 7B PFA asset audit: ", audit)
	_finish(true, "Phase 7B PFA presentation and watched-game validation passed.")


func _validate_audit_details(audit: Dictionary, profiles: Array) -> bool:
	var franchise_details: Dictionary = {}
	for details_value in audit.get("franchises", []):
		var details: Dictionary = details_value
		franchise_details[String(details.get("code", ""))] = details
	if franchise_details.size() != profiles.size():
		return false
	for profile in profiles:
		var details: Dictionary = franchise_details.get(profile.code, {})
		if String(details.get("identity_status", "")) != "available" \
		or String(details.get("palette_status", "")) != "complete":
			return false
		var assets: Dictionary = details.get("assets", {})
		for asset_name in ["logo", "logo_small", "court", "arena_art"]:
			var asset: Dictionary = assets.get(asset_name, {})
			if bool(asset.get("required", true)) \
			or String(asset.get("fallback", "")).is_empty():
				return false
			if String(asset.get("status", "")) == "loaded" \
			and String(asset.get("path", "")).is_empty():
				return false
	return true


func _validate_matchup_contrast(catalog, profiles: Array) -> bool:
	for home_index in range(profiles.size()):
		for away_index in range(home_index + 1, profiles.size()):
			var home_code = String(profiles[home_index].code)
			var away_code = String(profiles[away_index].code)
			var colors: Dictionary = catalog.matchup_marker_colors(home_code, away_code)
			var home_color = colors.get(home_code)
			var away_color = colors.get(away_code)
			if not home_color is Color or not away_color is Color:
				return false
			if _color_distance_squared(home_color, away_color) < 0.2:
				return false
	return true


func _validate_asset_fallbacks(screen, profile) -> bool:
	var details: Dictionary = profile.to_dictionary()
	details["logo_small"] = null
	screen._apply_team_identity(true, details)
	screen.home_roster_panel.configure(details, screen.controller.player_metadata)
	if screen.home_logo.texture != profile.logo \
	or screen.home_roster_panel._logo.texture != profile.logo:
		return false
	details["logo"] = null
	screen._apply_team_identity(true, details)
	screen.home_roster_panel.configure(details, screen.controller.player_metadata)
	if screen.home_logo.visible or screen.home_code_label.text != "HOME  ·  " + profile.code \
	or screen.home_roster_panel._logo.texture != null:
		return false
	screen.court_surface.set_court_artwork(null, Rect2(0.0, 0.0, 1.0, 1.0), profile.code)
	if screen.court_surface.court_artwork != null:
		return false
	var point = Vector2(0.37, 0.62)
	var expected = CourtSpaceScript.to_screen(point, Rect2(Vector2.ZERO, screen.court_surface.size)) \
		- Vector2(40.0, 16.0)
	if screen.court_surface.marker_screen_position("", point).distance_to(expected) > 0.01:
		return false
	var home_code = String(screen.controller.simulation.game.home.team_code)
	var away_code = String(screen.controller.simulation.game.away.team_code)
	var home_details: Dictionary = screen.controller.team_details.get(home_code, {})
	var away_details: Dictionary = screen.controller.team_details.get(away_code, {})
	screen._apply_team_identity(true, home_details)
	screen._apply_team_identity(false, away_details)
	screen.home_roster_panel.configure(home_details, screen.controller.player_metadata)
	screen.court_surface.set_court_artwork(
		home_details.get("court"),
		home_details.get("court_source_rect", Rect2(0.0, 0.0, 1.0, 1.0)),
		String(home_details.get("code", home_code))
	)
	return true


func _validate_long_name_fallback(screen) -> bool:
	var marker = PlayerMarkerScript.new()
	screen.add_child(marker)
	await get_tree().process_frame
	marker.configure({
		"player_id": "presentation-only-long-name-check",
		"team_code": "TMP",
		"display_name": "Alexandria Vanderbuilt-Smith",
		"slot": "PG",
		"jersey_number": "",
		"home_away_role": "HOME",
	}, Color("#344054"), Color("#f2f4f7"))
	if marker._number_label.text != "AV" \
	or marker._name_label.text != "TMP Vanderbui" \
	or marker._name_label.text_overrun_behavior != TextServer.OVERRUN_TRIM_ELLIPSIS:
		push_error("Long-name marker values: jersey=%s name=%s overrun=%s" % [
			marker._number_label.text,
			marker._name_label.text,
			str(marker._name_label.text_overrun_behavior),
		])
		return false
	marker.queue_free()
	var roster_panel = TeamRosterPanelScript.new()
	screen.add_child(roster_panel)
	await get_tree().process_frame
	var test_metadata: Dictionary = screen.controller.player_metadata.duplicate(true)
	var player_id = String(screen.controller.home_roster.entries[0].player_id)
	test_metadata[player_id]["display_name"] = "Alexandria Vanderbuilt-Smith"
	test_metadata[player_id]["jersey_number"] = ""
	var team_code = String(screen.controller.simulation.game.home.team_code)
	roster_panel.configure(screen.controller.team_details.get(team_code, {}), test_metadata)
	roster_panel.update_roster([player_id], [], [])
	var expected_name = "Vanderbuilt-Smith - " + String(test_metadata[player_id].get("slot", ""))
	var passed = roster_panel._active_chips[0].jersey.text == "No #" \
		and roster_panel._active_chips[0].name_slot.text == expected_name
	if not passed:
		push_error("Long-name roster values: jersey=%s name=%s expected=%s" % [
			roster_panel._active_chips[0].jersey.text,
			roster_panel._active_chips[0].name_slot.text,
			expected_name,
		])
	roster_panel.queue_free()
	if not passed:
		return false
	return true


func _validate_player_identity_separation(controller) -> bool:
	for side in [
		{"roster": controller.home_roster, "role": "HOME"},
		{"roster": controller.away_roster, "role": "AWAY"},
	]:
		var roster = side.roster
		var pfa_code = String(roster.pfa_team_code)
		var details: Dictionary = controller.team_details.get(pfa_code, {})
		if String(details.get("code", "")) != pfa_code:
			return false
		for entry in roster.entries:
			var metadata: Dictionary = controller.player_metadata.get(entry.player_id, {})
			if String(metadata.get("team_code", "")) != pfa_code \
			or String(metadata.get("display_name", "")) != entry.player_name \
			or String(metadata.get("slot", "")) != entry.assigned_slot \
			or String(metadata.get("jersey_number", "")) != controller.repository.get_jersey_number(entry.stint_key) \
			or String(metadata.get("home_away_role", "")) != String(side.role) \
			or metadata.size() != 6 \
			or metadata.has("historical_position") \
			or metadata.has("season") \
			or metadata.has("nba_team_code") \
			or metadata.has("stint_key"):
				return false
	return true


func _validate_roster_panel(panel, team) -> bool:
	var expected_active: Array[String] = []
	var expected_bench: Array[String] = []
	var expected_unavailable: Array[String] = []
	for player_id in team.active_player_ids:
		if not team.disqualified_ids.has(player_id):
			expected_active.append(player_id)
	for player_id in team.available_bench_ids:
		if not team.disqualified_ids.has(player_id):
			expected_bench.append(player_id)
	for player_id in team.disqualified_ids:
		expected_unavailable.append(String(player_id))
	expected_unavailable.sort()
	var actual_unavailable = panel.unavailable_player_ids.duplicate()
	actual_unavailable.sort()
	return panel.active_player_ids == expected_active \
		and panel.bench_player_ids == expected_bench \
		and actual_unavailable == expected_unavailable \
		and panel.active_player_ids.size() <= 5 \
		and panel.bench_player_ids.size() <= 5


func _validate_substitution_panel_sync(screen) -> bool:
	var controller = screen.controller
	var game = controller.simulation.game
	var team = game.home
	var legal_flows = [
		game.Flow.DEAD_BALL,
		game.Flow.THROW_IN_PENDING,
		game.Flow.JUMP_BALL,
		game.Flow.PERIOD_END,
		game.Flow.TIMEOUT,
	]
	var steps = 0
	while game.flow not in legal_flows:
		if controller.current_state == ControllerScript.State.PERIOD_BREAK:
			controller.resume_at_period_break()
		var step_result: Dictionary = await controller.advance_one_step(true)
		if not bool(step_result.get("accepted", false)):
			_fail("Could not reach a legal substitution window: " + str(step_result))
			return false
		steps += 1
		if steps > 100:
			_fail("Could not reach a legal substitution window within 100 steps.")
			return false
	if team.available_bench_ids.is_empty() or team.active_player_ids.is_empty():
		_fail("The test roster has no legal substitution.")
		return false
	var transition = controller.simulation.rules_service.substitute_player(
		game,
		team.team_code,
		team.active_player_ids[0],
		team.available_bench_ids[0]
	)
	if not transition.accepted:
		_fail("RulesService rejected the controlled roster-sync substitution: " + transition.reason)
		return false
	controller._emit_snapshot()
	if not _validate_roster_panel(screen.home_roster_panel, team):
		_fail("Bench presentation did not update after an authoritative substitution.")
		return false
	var disqualified_id = String(team.active_player_ids[0])
	var remaining_fouls = game.config.disqualify_at - int(team.player_fouls.get(disqualified_id, 0))
	for _foul_index in range(remaining_fouls):
		var foul = controller.simulation.rules_service.record_player_foul(
			game, team.team_code, disqualified_id
		)
		if not foul.accepted:
			_fail("RulesService rejected the controlled foul-out test: " + foul.reason)
			return false
	if not team.disqualified_ids.has(disqualified_id) \
	or disqualified_id in team.active_player_ids:
		_fail("RulesService did not remove the fouled-out player from the active lineup.")
		return false
	controller._emit_snapshot()
	if disqualified_id in screen.home_roster_panel.active_player_ids \
	or disqualified_id in screen.home_roster_panel.bench_player_ids \
	or disqualified_id not in screen.home_roster_panel.unavailable_player_ids:
		_fail("Disqualified player presentation did not move to the unavailable state.")
		return false
	if team.available_bench_ids.is_empty():
		_fail("The test roster has no eligible replacement for a disqualified player.")
		return false
	var foulout_replacement = controller.simulation.rules_service.substitute_player(
		game,
		team.team_code,
		disqualified_id,
		team.available_bench_ids[0]
	)
	if not foulout_replacement.accepted:
		_fail("RulesService rejected the foul-out replacement: " + foulout_replacement.reason)
		return false
	controller._emit_snapshot()
	if not _validate_roster_panel(screen.home_roster_panel, team) \
	or disqualified_id in screen.home_roster_panel.active_player_ids \
	or disqualified_id in screen.home_roster_panel.bench_player_ids:
		_fail("Foul-out replacement did not preserve the authoritative active and bench lists.")
		return false
	return true


func _validate_watched_game(repository) -> bool:
	var reference_inputs = FactoryScript.build_inputs(repository)
	if reference_inputs.has("error"):
		_fail("Could not build reference rosters for the watched-game test.")
		return false
	var reference_simulation = SimulationScript.new()
	reference_simulation.set_repository(repository)
	var reference_init = reference_simulation.initialize_game(
		reference_inputs.home_roster,
		reference_inputs.away_roster,
		reference_inputs.home_coaching,
		reference_inputs.away_coaching,
		80123,
		RulesConfigScript.short_game(8.0)
	)
	if not bool(reference_init.get("accepted", false)):
		_fail("Reference simulation initialization failed: " + str(reference_init.get("issues", [])))
		return false
	var reference_result = reference_simulation.simulate_to_completion()
	if not reference_result.accepted or not reference_result.completed:
		_fail("Reference simulation did not complete: " + reference_result.error)
		return false

	var watched_inputs = FactoryScript.build_inputs(repository)
	if watched_inputs.has("error"):
		_fail("Could not build watched-game rosters.")
		return false
	var screen = LiveGameScreenScript.new()
	add_child(screen)
	await get_tree().process_frame
	var initialized = screen.start_game(
		repository,
		watched_inputs.home_roster,
		watched_inputs.away_roster,
		watched_inputs.home_coaching,
		watched_inputs.away_coaching,
		80123,
		RulesConfigScript.short_game(8.0)
	)
	if not bool(initialized.get("accepted", false)):
		_fail("Could not initialize the watched Live Game: " + str(initialized))
		return false
	screen.court_surface.size = Vector2(620.0, 330.0)
	var watched_steps = 0
	while screen.controller.current_state != ControllerScript.State.GAME_FINAL:
		if screen.controller.current_state == ControllerScript.State.PERIOD_BREAK:
			screen.controller.resume_at_period_break()
		var step_result: Dictionary = await screen.controller.advance_one_step(true)
		if not bool(step_result.get("accepted", false)):
			_fail("Watched Live Game step failed: " + String(step_result.get("error", "")))
			return false
		watched_steps += 1
		if watched_steps > 10000:
			_fail("Watched Live Game exceeded its bounded step count.")
			return false
		var issues: Array[String] = screen.controller.visualization_adapter.state.validate()
		if not issues.is_empty():
			_fail("Watched presentation state failed validation: " + str(issues))
			return false

	var watched_result = screen.controller.simulation.current_result()
	if watched_result.to_dictionary() != reference_result.to_dictionary():
		_fail("Watched presentation changed the authoritative simulation result.")
		return false
	var home_code = String(watched_inputs.home_roster.pfa_team_code)
	var away_code = String(watched_inputs.away_roster.pfa_team_code)
	if int(watched_result.final_score.get(home_code, -1)) != 53 \
	or int(watched_result.final_score.get(away_code, -1)) != 58 \
	or watched_result.winner_team_code != away_code \
	or watched_result.event_chunks.size() != 121 \
	or watched_result.outcomes.size() != 124 \
	or watched_result.gameplay_events.size() != 234 \
	or watched_result.rng_draw_count != 1189:
		_fail("Seed 80123 baseline changed: " + str(watched_result.to_dictionary()))
		return false
	if screen.controller.event_messages.size() > 40 \
	or screen.court_surface.player_markers.size() != 10 \
	or not screen.event_feed.text.contains("[color=#"):
		_fail("Watched-game UI exceeded a presentation bound or omitted team-colored events.")
		return false
	for event_entry_value in screen.controller.event_messages:
		var event_entry: Dictionary = event_entry_value
		if not event_entry.has("text") or not event_entry.has("team_code") \
		or not event_entry.has("team_color"):
			_fail("Watched event feed contains an unstructured entry.")
			return false
	return true


func _fail(message: String) -> void:
	push_error("Phase 7B validation failed: " + message)
	_finish(false, message)


func _finish(success: bool, message: String) -> void:
	validation_succeeded = success
	status_label.text = message
	status_label.modulate = Color("#82d8a0") if success else Color("#ff8e8e")
	print("PHASE7B_VALIDATION=", "PASS" if success else "FAIL", " | ", message)


func _color_distance_squared(first: Color, second: Color) -> float:
	var red_delta = first.r - second.r
	var green_delta = first.g - second.g
	var blue_delta = first.b - second.b
	return red_delta * red_delta + green_delta * green_delta + blue_delta * blue_delta
