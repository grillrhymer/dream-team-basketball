extends Node

const STARTING_SLOTS = ["PG", "SG", "SF", "PF", "C"]
const STARTING_BENCH = ["B1", "B2", "B3", "B4", "B5"]

var repo = null
var rng = RandomNumberGenerator.new()


func configure_seed(seed_value: int) -> void:
	rng.seed = seed_value


func _in(repo_node) -> void:
	repo = repo_node


func _ready() -> void:
	repo = get_node("/root/BasketballDataRepository")


func _log_draft(line: String) -> void:
	var file = FileAccess.open("user://phase2_validation.log", FileAccess.READ_WRITE)
	if file == null:
		file = FileAccess.open("user://phase2_validation.log", FileAccess.WRITE)
	if file != null:
		file.seek_end()
		file.store_line(line)
		file.flush()
		file.close()


func set_repository(repo_node) -> void:
	repo = repo_node


func _ensure_repository() -> bool:
	if repo == null:
		repo = get_node_or_null("/root/BasketballDataRepository")
	return repo != null and repo.loaded


func make_entry(stint, assigned_slot: String = "", pfa_team_code: String = "", starter: bool = false) -> RosterEntry:
	var entry = RosterEntryScript.new()
	entry.player_id = stint.player_id
	entry.player_name = stint.player_name
	entry.season = stint.season
	entry.nba_team_code = stint.team_code
	entry.stint_key = stint.source_key
	entry.historical_position = stint.position
	entry.coarse_position = stint.coarse_position
	entry.eligible_slots = stint.eligible_slots.duplicate()
	entry.assigned_slot = assigned_slot
	entry.is_starter = starter
	entry.pfa_team_code = pfa_team_code
	entry.stint = stint
	return entry


const RosterEntryScript = preload("res://data/models/roster_entry.gd")
const DraftRosterScript = preload("res://data/models/draft_roster.gd")
const RosterValidationScript = preload("res://data/models/roster_validation.gd")


func make_roster(owner_team_code: String, pfa_team_code: String = "", nba_team_code: String = "") -> DraftRoster:
	var roster = DraftRosterScript.new()
	roster.owner_team_code = owner_team_code
	roster.pfa_team_code = pfa_team_code if not pfa_team_code.is_empty() else owner_team_code
	roster.nba_team_code = nba_team_code
	return roster


func estimate_overall(stint) -> int:
	var rating = repo.get_rating_for_stint(stint)
	if rating.available:
		return rating.overall
	return mini(80, roundi(68.0 + stint.points_per_game * 0.7))


func build_current_and_classic_pool() -> Array:
	if not _ensure_repository():
		return []
	var best_by_player: Dictionary = {}
	var current_season = 2026
	var current = repo.seasons.get(current_season, {}) as Dictionary
	for nba_code in current.keys():
		for stint in repo.get_stints_for_team_season(current_season, nba_code):
			_consider_pool_stint(best_by_player, stint)
	for source_key in repo.draftable_team_seasons:
		var parts = source_key.split(":")
		if parts.size() != 2:
			continue
		var season = int(parts[0])
		var team_code = String(parts[1])
		if season == 2026:
			continue
		for stint in repo.get_stints_for_team_season(season, team_code):
			_consider_pool_stint(best_by_player, stint)
	var result: Array = best_by_player.values()
	result.sort_custom(func(a, b): return _pool_sort(a, b))
	return result


func _consider_pool_stint(best_by_player: Dictionary, stint) -> void:
	var current = best_by_player.get(stint.player_id)
	if current == null:
		best_by_player[stint.player_id] = stint
		return
	if estimate_overall(stint) > estimate_overall(current):
		best_by_player[stint.player_id] = stint


func _pool_sort(a, b) -> bool:
	var ao = estimate_overall(a)
	var bo = estimate_overall(b)
	if ao != bo:
		return ao > bo
	if abs(a.points_per_game - b.points_per_game) > 0.0001:
		return a.points_per_game > b.points_per_game
	return a.source_key < b.source_key


func get_starting_five_team_seasons(team_filter: String = "all", era_filter: String = "all", count: int = 5) -> Array[String]:
	var candidates: Array[String] = []
	for source_key in repo.draftable_team_seasons:
		var parts = source_key.split(":")
		if parts.size() != 2:
			continue
		var season = int(parts[0])
		if era_filter != "all":
			var decade = floori(season / 10.0) * 10
			if String(decade) != era_filter:
				continue
		if team_filter != "all":
			if String(parts[1]) != team_filter:
				continue
		candidates.append(source_key)
	candidates.sort()
	_shuffle_deterministic(candidates)
	var selected: Array[String] = []
	var used_franchises: Dictionary = {}
	for source_key in candidates:
		var parts = source_key.split(":")
		var nba_code = String(parts[1])
		if used_franchises.has(nba_code):
			continue
		used_franchises[nba_code] = true
		selected.append(source_key)
		if selected.size() >= count:
			break
	return selected


func construct_starting_five(team_season_keys: Array[String], pfa_code: String = "", assignment_by_slot: Dictionary = {}) -> DraftRoster:
	if not _ensure_repository():
		return make_roster("StartingFive")
	var roster = make_roster("StartingFive", pfa_code)
	var slots_taken: Dictionary = {}
	var player_ids: Dictionary = {}
	for i in range(mini(team_season_keys.size(), STARTING_SLOTS.size())):
		var source_key = team_season_keys[i]
		var parts = source_key.split(":")
		if parts.size() != 2:
			continue
		var season = int(parts[0])
		var nba_code = String(parts[1])
		var stints = repo.get_stints_for_team_season(season, nba_code)
		var slot = String(assignment_by_slot.get(STARTING_SLOTS[i], ""))
		if slot.is_empty():
			slot = _best_starting_slot(stints, slots_taken)
		var stint = _find_stint_for_slot(stints, slot, player_ids)
		if stint != null:
			slots_taken[slot] = true
			player_ids[stint.player_id] = true
			roster.entries.append(make_entry(stint, slot, pfa_code, true))
	return roster


func _best_starting_slot(stints: Array, slots_taken: Dictionary) -> String:
	var open_slots: Array[String] = []
	for slot in STARTING_SLOTS:
		if not slots_taken.has(slot):
			open_slots.append(slot)
	var best_slot = ""
	var best_count = 999999
	for slot in open_slots:
		var count = 0
		for stint in stints:
			if stint.eligible_slots.has(slot):
				count += 1
		if count < best_count:
			best_count = count
			best_slot = slot
	return best_slot


func _find_stint_for_slot(stints: Array, slot: String, player_ids: Dictionary):
	var candidates: Array = []
	for stint in stints:
		if stint.eligible_slots.has(slot) and not player_ids.has(stint.player_id):
			candidates.append(stint)
	candidates.sort_custom(func(a, b): return a.points_per_game > b.points_per_game)
	return candidates[0] if candidates.size() > 0 else null


func create_starting_five_roster(team_season_keys: Array[String], pfa_code: String = "") -> DraftRoster:
	return construct_starting_five(team_season_keys, pfa_code)


func assign_starting_entry(roster: DraftRoster, slot: String, source_key: String) -> RosterEntry:
	var stint = repo.get_stint_by_key(source_key)
	if stint == null:
		return null
	if not stint.eligible_slots.has(slot):
		return null
	for existing in roster.entries:
		if existing.player_id == stint.player_id:
			return null
		if existing.assigned_slot == slot:
			return null
	var entry = make_entry(stint, slot, roster.pfa_team_code, true)
	roster.entries.append(entry)
	return entry


func run_playoff_draft(team_codes: Array[String], rng_seed: int = 1) -> Array:
	configure_seed(rng_seed)
	var pool = build_current_and_classic_pool()
	var drafted: Dictionary = {}
	var rosters: Array = []
	var shuffled_codes = team_codes.duplicate()
	_shuffle_deterministic(shuffled_codes)
	for code in shuffled_codes:
		var pfa_code = String(repo.pfa_slot_swap.get(code, code))
		rosters.append(make_roster(code, pfa_code, code))
	var order = range(16)
	var pick = 0
	while pick < 80:
		var round_index = pick / 16
		var position_index = pick % 16
		var team_index = position_index if round_index % 2 == 0 else 15 - position_index
		var team_roster = rosters[team_index] as DraftRoster
		var slot_index = team_roster.size()
		var slot = STARTING_SLOTS[slot_index]
		var best = _cpu_pick_for_slot(pool, drafted, slot)
		if best != null:
			drafted[best.player_id] = true
			team_roster.entries.append(make_entry(best, slot, team_roster.pfa_team_code, true))
		pick += 1
	return rosters


func run_season_draft(team_codes: Array[String], rng_seed: int = 1) -> Array:
	configure_seed(rng_seed)
	var pool = build_current_and_classic_pool()
	_log_draft("season_pool size=%d" % pool.size())
	var drafted: Dictionary = {}
	var rosters: Array = []
	var shuffled_codes = team_codes.duplicate()
	_shuffle_deterministic(shuffled_codes)
	for code in shuffled_codes:
		var pfa_code = String(repo.pfa_slot_swap.get(code, code))
		rosters.append(make_roster(code, pfa_code, code))
	var pick = 0
	while pick < 300:
		if pick == 0 or pick % 10 == 0:
			_log_draft("season_pick=%d" % pick)
		var round_index = pick / 30
		var position_index = pick % 30
		var team_index = position_index if round_index % 2 == 0 else 29 - position_index
		var team_roster = rosters[team_index] as DraftRoster
		var round_slot_count = team_roster.size()
		var slot = ""
		if round_slot_count < 5:
			slot = STARTING_SLOTS[round_slot_count]
			var best = _cpu_pick_for_slot(pool, drafted, slot)
			if best != null:
				drafted[best.player_id] = true
				team_roster.entries.append(make_entry(best, slot, team_roster.pfa_team_code, true))
		else:
			slot = STARTING_BENCH[round_slot_count - 5]
			var best_bench = _cpu_pick_top(pool, drafted)
			if best_bench != null:
				drafted[best_bench.player_id] = true
				team_roster.entries.append(make_entry(best_bench, slot, team_roster.pfa_team_code, false))
		pick += 1
	_log_draft("season_complete")
	return rosters


func _shuffle_deterministic(items: Array) -> void:
	for index in range(items.size() - 1, 0, -1):
		var swap_index = rng.randi_range(0, index)
		var value = items[index]
		items[index] = items[swap_index]
		items[swap_index] = value


func _cpu_pick_for_slot(pool: Array, drafted: Dictionary, slot: String):
	var best = null
	for stint in pool:
		if drafted.has(stint.player_id):
			continue
		if not stint.eligible_slots.has(slot):
			continue
		if best == null:
			best = stint
			continue
		if estimate_overall(stint) > estimate_overall(best):
			best = stint
		elif estimate_overall(stint) == estimate_overall(best) and stint.points_per_game > best.points_per_game:
			best = stint
	return best


func _cpu_pick_top(pool: Array, drafted: Dictionary):
	for stint in pool:
		if not drafted.has(stint.player_id):
			return stint
	return null


func validate_roster(roster: DraftRoster, mode: String = "") -> RosterValidation:
	var result = RosterValidationScript.new()
	var ids: Dictionary = {}
	for entry in roster.entries:
		if entry == null:
			result.add_issue("Roster contains a null entry.")
			continue
		if entry.player_id.is_empty():
			result.add_issue("Roster contains an entry with no stable player ID.")
		if ids.has(entry.player_id):
			result.add_issue("Duplicate player ID: " + entry.player_id)
		ids[entry.player_id] = true
		var stint = repo.get_stint_by_key(entry.stint_key)
		if stint == null:
			result.add_issue("Invalid historical stint: " + entry.stint_key)
		elif entry.assigned_slot != "" and not stint.eligible_slots.has(entry.assigned_slot) and not entry.assigned_slot.begins_with("B"):
			result.add_issue("%s is not eligible for %s" % [entry.player_name, entry.assigned_slot])
		if not entry.pfa_team_code.is_empty() and not repo.pfa_franchises.has(entry.pfa_team_code):
			result.add_issue("Invalid PFA franchise: " + entry.pfa_team_code)
	match mode:
		"starting_five":
			if roster.size() != 5:
				result.add_issue("Starting Five roster must have exactly 5 entries.")
			for slot in STARTING_SLOTS:
				if roster.get_entry_for_slot(slot) == null:
					result.add_issue("Missing starting slot: " + slot)
		"playoff":
			if roster.size() != 5:
				result.add_issue("Playoff roster must have exactly 5 entries.")
			for slot in STARTING_SLOTS:
				if roster.get_entry_for_slot(slot) == null:
					result.add_issue("Missing starting slot: " + slot)
		"season":
			if roster.size() != 10:
				result.add_issue("Season roster must have exactly 10 entries.")
			var starters = 0
			var bench = 0
			for slot in STARTING_SLOTS:
				if roster.get_entry_for_slot(slot) != null:
					starters += 1
			for slot in STARTING_BENCH:
				if roster.get_entry_for_slot(slot) != null:
					bench += 1
			if starters != 5:
				result.add_issue("Season roster must have exactly 5 starters.")
			if bench != 5:
				result.add_issue("Season roster must have exactly 5 bench entries.")
	return result


func construct_test_rosters(home_nba_code: String = "HNL", away_nba_code: String = "HWD") -> Array:
	var home_ids = ["stockjo01", "bryanko01", "pippesc01", "duncati01", "onealsh01"]
	var away_ids = ["willija02", "jordami01", "jamesle01", "greendr01", "abdulka01"]
	var home_pfa = String(repo.pfa_slot_swap.get(home_nba_code, home_nba_code))
	var away_pfa = String(repo.pfa_slot_swap.get(away_nba_code, away_nba_code))
	var home = make_roster(home_pfa, home_pfa, home_nba_code)
	var away = make_roster(away_pfa, away_pfa, away_nba_code)
	for i in range(home_ids.size()):
		var stint = _best_stint_for_player(home_ids[i])
		if stint != null:
			home.entries.append(make_entry(stint, STARTING_SLOTS[i], home_pfa, true))
	for i in range(away_ids.size()):
		var stint = _best_stint_for_player(away_ids[i])
		if stint != null:
			away.entries.append(make_entry(stint, STARTING_SLOTS[i], away_pfa, true))
	return [home, away]


func _best_stint_for_player(player_id: String):
	var stints = repo.get_stints_for_player(player_id)
	if stints.size() == 0:
		return null
	var best = stints[0]
	for stint in stints:
		if estimate_overall(stint) > estimate_overall(best):
			best = stint
		elif estimate_overall(stint) == estimate_overall(best) and stint.points_per_game > best.points_per_game:
			best = stint
	return best
