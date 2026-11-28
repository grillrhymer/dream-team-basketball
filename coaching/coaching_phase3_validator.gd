extends Node

var repo = null


func _ready() -> void:
	repo = get_node("/root/BasketballDataRepository")
	var log_file = FileAccess.open("user://phase3_validation.log", FileAccess.WRITE)
	if log_file != null:
		log_file.store_line("PHASE 3 COACHING VALIDATION STARTED")
		log_file.close()

	if not repo.loaded:
		push_error("Phase 1 repository is not loaded.")
		get_tree().quit()
		return
	_log("repository_loaded")

	var draft_service = load("res://data/draft_roster_service.gd").new()
	draft_service.set_repository(repo)
	var test_rosters = draft_service.construct_test_rosters("GSW", "LAL")
	_log("test_rosters_created=" + str(test_rosters.size()))
	var home_roster = test_rosters[0]
	var away_roster = test_rosters[1]

	var coaching_service = load("res://coaching/coaching_service.gd").new()
	_log("coaching_service_load_returned")
	coaching_service.set_repository(repo)
	_log("coaching_repository_set")
	var home_state = coaching_service.initialize_team_coaching(home_roster.pfa_team_code, home_roster.pfa_team_code)
	var away_state = coaching_service.initialize_team_coaching(away_roster.pfa_team_code, away_roster.pfa_team_code)
	_log("coaching_states_initialized")

	print("\n=== PHASE 3 COACHING VALIDATION ===")
	_log("HOME ROSTER: " + str(home_roster.size()) + " entries")
	_log("AWAY ROSTER: " + str(away_roster.size()) + " entries")

	var original_scheme = home_state.defensive_scheme
	var user_valid = true
	var checks = [
		coaching_service.set_offense(home_state, "bombs"),
		coaching_service.set_defense(home_state, "perim"),
		coaching_service.set_pace(home_state, "fast"),
		coaching_service.set_featured_player(home_state, home_roster, home_roster.entries[0].player_id),
		coaching_service.set_defensive_focus(home_state, away_roster, away_roster.entries[1].player_id),
	]
	for check in checks:
		if not check.valid:
			user_valid = false
			for issue in check.issues:
				push_error("USER: " + issue)

	var invalid_feature = coaching_service.set_featured_player(home_state, home_roster, "not-a-real-player")
	var invalid_focus = coaching_service.set_defensive_focus(home_state, away_roster, home_roster.entries[0].player_id)
	var invalid_offense = coaching_service.set_offense(home_state, "impossible")
	var invalid_defense = coaching_service.set_defense(home_state, "impossible")
	var invalid_pace = coaching_service.set_pace(home_state, "impossible")
	if invalid_feature.valid or invalid_focus.valid or invalid_offense.valid or invalid_defense.valid or invalid_pace.valid:
		user_valid = false
		push_error("Invalid coaching values were accepted.")

	var narration_state = coaching_service.initialize_team_coaching("LVH", "LVH")
	coaching_service.set_preferred_rotation(narration_state, home_roster)
	coaching_service.request_timeout(narration_state)
	narration_state.apply_hype(6)

	print("USER COACHING")
	print("  Offense: ", home_state.offensive_philosophy)
	print("  Defensive emphasis: ", home_state.defensive_emphasis)
	print("  Pace: ", home_state.pace)
	print("  Featured: ", home_state.featured_player_id)
	print("  Defensive focus: ", home_state.defensive_focus_player_id)
	print("  Valid: ", user_valid)
	print("  Invalid feature rejected: ", not invalid_feature.valid)
	print("  Invalid focus rejected: ", not invalid_focus.valid)

	var perimeter_context = CoachingContextScript.new()
	perimeter_context.own_roster = away_roster
	perimeter_context.opponent_roster = home_roster
	perimeter_context.own_state = away_state
	perimeter_context.opponent_fga = 20
	perimeter_context.opponent_tpa = 12
	perimeter_context.opponent_big_fga = 4
	perimeter_context.opponent_usage = {away_roster.entries[0].player_id: 5, away_roster.entries[1].player_id: 9}
	perimeter_context.own_fga = 12
	perimeter_context.own_tpa = 3
	perimeter_context.own_big_fga = 7
	perimeter_context.own_usage = {away_roster.entries[0].player_id: 8}
	perimeter_context.evaluation_event_count = 20
	perimeter_context.previous_evaluation_count = 0
	perimeter_context.game_clock = 300
	var cpu_perimeter = coaching_service.apply_cpu_coaching(perimeter_context)

	var interior_context = CoachingContextScript.new()
	interior_context.own_roster = home_roster
	interior_context.opponent_roster = away_roster
	interior_context.own_state = home_state
	interior_context.opponent_fga = 20
	interior_context.opponent_tpa = 3
	interior_context.opponent_big_fga = 12
	interior_context.opponent_usage = {away_roster.entries[3].player_id: 10}
	interior_context.own_fga = 12
	interior_context.own_tpa = 2
	interior_context.own_big_fga = 8
	interior_context.own_usage = {home_roster.entries[3].player_id: 7}
	interior_context.evaluation_event_count = 30
	interior_context.previous_evaluation_count = 0
	interior_context.game_clock = 90
	var cpu_interior = coaching_service.apply_cpu_coaching(interior_context)

	var cpu_valid = cpu_perimeter.valid and cpu_interior.valid
	print("CPU COACHING")
	print("  Perimeter scenario defense: ", away_state.defensive_emphasis)
	print("  Perimeter scenario focus: ", away_state.defensive_focus_player_id)
	print("  Interior scenario defense: ", home_state.defensive_emphasis)
	print("  Interior scenario focus: ", home_state.defensive_focus_player_id)
	print("  Valid: ", cpu_valid)

	print("PFA TEAM IDENTITY")
	print("  Team: ", narration_state.team_code)
	print("  PFA: ", narration_state.pfa_team_code)
	print("  Style: ", narration_state.head_coach_style)
	print("  Menu: ", narration_state.head_coach_menu)
	print("  Offense: ", narration_state.offensive_philosophy)
	print("  Pace: ", narration_state.pace)
	print("  Coverage: ", narration_state.coverage)
	print("  Scheme: ", narration_state.defensive_scheme)
	print("  Timeout requested: ", narration_state.timeout_requested)

	var invariant_ok = _verify_strategy_only_invariant(home_state, away_state)
	invariant_ok = invariant_ok and home_state.defensive_scheme == original_scheme
	print("STRATEGY ONLY INVARIANT: ", invariant_ok)
	print("=== PHASE 3 VALIDATION COMPLETE ===\n")

	var pass_ok = user_valid and cpu_valid and invariant_ok and not invalid_feature.valid and not invalid_focus.valid
	_log("PHASE3_RESULT=" + ("PASS" if pass_ok else "FAIL"))
	if not pass_ok:
		push_error("PHASE 3 RESULT: FAIL")
	else:
		print("PHASE 3 RESULT: PASS")

	get_tree().quit()


const CoachingContextScript = preload("res://coaching/models/coaching_context.gd")


func _verify_strategy_only_invariant(home_state, away_state) -> bool:
	if home_state.offensive_philosophy in ["balanced", "bombs", "paint"] and away_state.offensive_philosophy in ["balanced", "bombs", "paint"]:
		return true
	return false


func _log(line: String) -> void:
	var file = FileAccess.open("user://phase3_validation.log", FileAccess.READ_WRITE)
	if file == null:
		file = FileAccess.open("user://phase3_validation.log", FileAccess.WRITE)
	if file != null:
		file.seek_end()
		file.store_line(line)
		file.flush()
		file.close()
