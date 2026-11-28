extends Node

func _ready() -> void:
	print("DRAFT VALIDATOR STARTED")
	var log_file = FileAccess.open("user://phase2_validation.log", FileAccess.WRITE)
	if log_file != null:
		log_file.store_line("DRAFT VALIDATOR STARTED")
		log_file.flush()
	var repo = get_node("/root/BasketballDataRepository")
	if not repo.loaded:
		push_error("Phase 1 repository is not loaded.")
		get_tree().quit()
		return
	_log_phase2("repository_loaded")

	var service = load("res://data/draft_roster_service.gd").new()
	service.set_repository(repo)
	service.configure_seed(20261122)
	_log_phase2("service_ready")

	print("\n=== PHASE 2 DRAFT AND ROSTER VALIDATION ===")

	var starting_keys = service.get_starting_five_team_seasons("all", "all", 5)
	service.configure_seed(20261122)
	var repeated_starting_keys = service.get_starting_five_team_seasons("all", "all", 5)
	var starting_deterministic = starting_keys == repeated_starting_keys
	var starting = service.construct_starting_five(starting_keys, "LVH")
	var starting_validation = service.validate_roster(starting, "starting_five")
	_log_phase2("starting_complete entries=%d valid=%s" % [starting.size(), str(starting_validation.valid)])
	print("STARTING FIVE")
	print("  Source team-seasons: ", starting_keys)
	print("  Roster size: ", starting.size())
	print("  PFA: ", starting.pfa_team_code)
	print("  NBA provenance: ")
	for entry in starting.entries:
		print("    ", entry.player_name, " | ", entry.season, ":", entry.nba_team_code, " | ", entry.assigned_slot, " | ", entry.stint_key)
	print("  Valid: ", starting_validation.valid)
	if not starting_validation.valid:
		for issue in starting_validation.issues:
			push_error(issue)

	var current_codes: Array[String] = []
	for nba_code in repo.seasons[2026].keys():
		current_codes.append(String(nba_code))
	current_codes.sort()
	var pfa_codes = []
	for nba_code in current_codes:
		pfa_codes.append(String(repo.pfa_slot_swap.get(nba_code, nba_code)))

	var playoff_codes: Array[String] = []
	for i in range(16):
		playoff_codes.append(current_codes[i])
	var playoff = service.run_playoff_draft(playoff_codes, 20261122)
	var playoff_repeat = service.run_playoff_draft(playoff_codes, 20261122)
	var playoff_deterministic = _same_roster_results(playoff, playoff_repeat)
	var playoff_valid = true
	var playoff_roster_size = 0
	for roster in playoff:
		var check = service.validate_roster(roster, "playoff")
		playoff_roster_size += roster.size()
		if not check.valid:
			playoff_valid = false
			for issue in check.issues:
				push_error("PLAYOFF " + roster.owner_team_code + ": " + issue)
	_log_phase2("playoff_complete teams=%d entries=%d valid=%s" % [playoff.size(), playoff_roster_size, str(playoff_valid)])
	print("PLAYOFF")
	print("  Teams: ", playoff.size())
	print("  Rounds: 5")
	print("  Total roster entries: ", playoff_roster_size)
	print("  Valid: ", playoff_valid)
	print("  Same seed deterministic: ", playoff_deterministic)

	_log_phase2("season_call_start")
	var season = service.run_season_draft(current_codes, 20261122)
	_log_phase2("season_call_return teams=%d" % season.size())
	var season_repeat = service.run_season_draft(current_codes, 20261122)
	var season_deterministic = _same_roster_results(season, season_repeat)
	var season_valid = true
	var starter_total = 0
	var bench_total = 0
	for roster in season:
		var check = service.validate_roster(roster, "season")
		if not check.valid:
			season_valid = false
			for issue in check.issues:
				push_error("SEASON " + roster.owner_team_code + ": " + issue)
		for entry in roster.entries:
			if entry.is_starter:
				starter_total += 1
			else:
				bench_total += 1
	print("SEASON")
	print("  Teams: ", season.size())
	print("  Rounds: 10")
	print("  Starter entries: ", starter_total)
	print("  Bench entries: ", bench_total)
	print("  Valid: ", season_valid)
	print("  Same seed deterministic: ", season_deterministic)
	_log_phase2("season_complete teams=%d starters=%d bench=%d valid=%s" % [season.size(), starter_total, bench_total, str(season_valid)])

	var test_rosters = service.construct_test_rosters("GSW", "LAL")
	var test_valid = true
	print("TEST MODE")
	for roster in test_rosters:
		var check = service.validate_roster(roster, "starting_five")
		if not check.valid:
			test_valid = false
			for issue in check.issues:
				push_error("TEST " + roster.owner_team_code + ": " + issue)
		print("  Team: ", roster.owner_team_code, " / ", roster.nba_team_code, " / entries=", roster.size())
		for entry in roster.entries:
			print("    ", entry.player_name, " | ", entry.season, ":", entry.nba_team_code, " | ", entry.assigned_slot)
	print("  Valid: ", test_valid)

	print("  PFA replacements in season/playoff: ", pfa_codes.size())
	print("  Starting Five same seed deterministic: ", starting_deterministic)
	print("=== PHASE 2 VALIDATION COMPLETE ===\n")
	_log_phase2("test_complete valid=%s" % str(test_valid))

	if starting_validation.valid and starting_deterministic and playoff_valid \
	and playoff_deterministic and season_valid and season_deterministic and test_valid:
		print("PHASE 2 RESULT: PASS")
	else:
		push_error("PHASE 2 RESULT: FAIL")
	_log_phase2("phase2_result=%s" % ("PASS" if starting_validation.valid and starting_deterministic \
		and playoff_valid and playoff_deterministic and season_valid and season_deterministic and test_valid else "FAIL"))

	get_tree().quit()


func _log_phase2(line: String) -> void:
	var file = FileAccess.open("user://phase2_validation.log", FileAccess.READ_WRITE)
	if file == null:
		file = FileAccess.open("user://phase2_validation.log", FileAccess.WRITE)
	if file != null:
		file.seek_end()
		file.store_line(line)
		file.flush()
		file.close()


func _same_roster_results(first: Array, second: Array) -> bool:
	if first.size() != second.size():
		return false
	for roster_index in range(first.size()):
		var first_roster = first[roster_index]
		var second_roster = second[roster_index]
		if first_roster.pfa_team_code != second_roster.pfa_team_code \
		or first_roster.size() != second_roster.size():
			return false
		for entry_index in range(first_roster.size()):
			var first_entry = first_roster.entries[entry_index]
			var second_entry = second_roster.entries[entry_index]
			if first_entry.player_id != second_entry.player_id \
			or first_entry.assigned_slot != second_entry.assigned_slot \
			or first_entry.is_starter != second_entry.is_starter:
				return false
	return true
