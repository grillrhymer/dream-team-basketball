extends Node

const PlayerIdentityScript = preload("res://data/models/player_identity.gd")
const TeamProvenanceScript = preload("res://data/models/team_provenance.gd")
const HistoricalStintScript = preload("res://data/models/historical_stint.gd")
const PlayerRatingScript = preload("res://data/models/player_rating.gd")
const PlayerAttributesScript = preload("res://data/models/player_attributes.gd")
const PFAFranchiseScript = preload("res://data/models/pfa_franchise.gd")

const NBA_DATA_PATH = "res://data/source/nba-data.json"
const OVERALLS_PATH = "res://data/source/overalls-2k27.json"
const ATTRIBUTES_PATH = "res://data/source/attrs-2k27.json"
const POOL_PATH = "res://data/source/pool-2k27.json"
const JERSEY_NUMBERS_PATH = "res://data/source/jersey-numbers.json"
const PFA_PATH = "res://data/source/pfa-franchises.json"

var loaded: bool = false
var load_issues: Array[String] = []

var nba_meta: Dictionary = {}
var players: Dictionary = {}
var nba_teams: Dictionary = {}
var seasons: Dictionary = {}
var solvable_team_seasons: Array[String] = []
var draftable_team_seasons: Array[String] = []
var stints_by_player: Dictionary = {}
var stints_by_key: Dictionary = {}
var overalls: Dictionary = {}
var attributes: Dictionary = {}
var jersey_numbers: Dictionary = {}
var pfa_franchises: Dictionary = {}
var pfa_slot_swap: Dictionary = {}


func _ready() -> void:
	load_all()
	var log_file = FileAccess.open("user://phase1_load.log", FileAccess.WRITE)
	if log_file != null:
		log_file.store_line("loaded=" + str(loaded))
		log_file.store_line("issues=" + str(load_issues))
		log_file.close()


func load_all() -> bool:
	load_issues.clear()
	loaded = false
	draftable_team_seasons.clear()

	var nba = _load_json(NBA_DATA_PATH)
	if nba.is_empty():
		load_issues.append("Could not load primary NBA dataset: " + NBA_DATA_PATH)
		return false

	nba_meta = nba.get("meta", {}) as Dictionary
	_load_players(nba)
	_load_nba_teams(nba)
	_load_seasons(nba)

	var overalls_doc = _load_json(OVERALLS_PATH)
	if overalls_doc.is_empty():
		load_issues.append("Could not load overall ratings: " + OVERALLS_PATH)
	else:
		overalls = overalls_doc.get("overalls", {}) as Dictionary

	var attributes_doc = _load_json(ATTRIBUTES_PATH)
	if attributes_doc.is_empty():
		load_issues.append("Could not load detailed attributes: " + ATTRIBUTES_PATH)
	else:
		attributes = attributes_doc.get("attrs", {}) as Dictionary

	var pool_doc = _load_json(POOL_PATH)
	if pool_doc.is_empty():
		load_issues.append("Could not load draftable pool: " + POOL_PATH)
	else:
		for key in pool_doc.get("pool", []):
			draftable_team_seasons.append(String(key))

	var jerseys_doc = _load_json(JERSEY_NUMBERS_PATH)
	if jerseys_doc.is_empty():
		load_issues.append("Could not load jersey numbers: " + JERSEY_NUMBERS_PATH)
	else:
		jersey_numbers = jerseys_doc.get("numbers", {}) as Dictionary

	_load_pfa_registry()
	_attach_stint_optional_data()

	loaded = load_issues.is_empty()
	return loaded


func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		load_issues.append("Missing source file: " + path)
		return {}
	var file = FileAccess.open(path, FileAccess.READ)
	if file == null:
		load_issues.append("Could not open source file: " + path)
		return {}
	var text = file.get_as_text()
	var parsed = JSON.new()
	var error = parsed.parse(text)
	if error != OK:
		load_issues.append("Invalid JSON in " + path + ": " + parsed.get_error_message())
		return {}
	var result = parsed.data
	return result if result is Dictionary else {}


func _load_players(nba: Dictionary) -> void:
	players.clear()
	var source_players = nba.get("players", {}) as Dictionary
	for stable_id in source_players.keys():
		var row = source_players[stable_id]
		if row is Array and row.size() >= 2:
			players[String(stable_id)] = PlayerIdentityScript.new(
				String(stable_id),
				String(row[0]),
				String(row[1])
			)


func _load_nba_teams(nba: Dictionary) -> void:
	nba_teams.clear()
	var source_teams = nba.get("teams", {}) as Dictionary
	for code in source_teams.keys():
		var row = source_teams[code]
		if row is Array and row.size() >= 3:
			nba_teams[String(code)] = TeamProvenanceScript.new(
				String(code),
				String(row[0]),
				String(row[1]),
				String(row[2])
			)


func _load_seasons(nba: Dictionary) -> void:
	seasons.clear()
	stints_by_player.clear()
	stints_by_key.clear()
	var source_seasons = nba.get("seasons", {}) as Dictionary
	for season_key in source_seasons.keys():
		var season = int(season_key)
		var season_teams = source_seasons[season_key] as Dictionary
		seasons[season] = season_teams
		for team_code in season_teams.keys():
			var rows = season_teams[team_code]
			if not rows is Array:
				continue
			for row in rows:
				if not row is Array or row.size() < 11:
					load_issues.append("Malformed stint row in %s:%s" % [season_key, team_code])
					continue
				var player_id = String(row[0])
				var identity = get_player(player_id)
				var stint = HistoricalStintScript.new()
				stint.player_id = player_id
				stint.player_name = identity.name if identity != null else player_id
				stint.coarse_position = identity.coarse_position if identity != null else ""
				stint.season = season
				stint.team_code = String(team_code)
				stint.position = String(row[1])
				stint.games = int(row[2])
				stint.starts = int(row[3])
				stint.minutes_per_game = float(row[4])
				stint.points_per_game = float(row[5])
				stint.rebounds_per_game = float(row[6])
				stint.assists_per_game = float(row[7])
				stint.steals_per_game = float(row[8])
				stint.blocks_per_game = float(row[9])
				stint.age = int(row[10])
				stint.source_key = "%d:%s:%s" % [season, team_code, player_id]
				stint.eligible_slots = get_position_eligibility(stint.position, stint.coarse_position)

				if not stints_by_player.has(player_id):
					stints_by_player[player_id] = []
				stints_by_player[player_id].append(stint)
				stints_by_key[stint.source_key] = stint

	solvable_team_seasons.clear()
	for key in nba.get("solvable", []):
		solvable_team_seasons.append(String(key))


func _attach_stint_optional_data() -> void:
	for key in stints_by_key.keys():
		var stint = stints_by_key[key]
		if overalls.has(key):
			stint.set_meta("overall", int(overalls[key]))
		if jersey_numbers.has(key):
			stint.set_meta("jersey_number", String(jersey_numbers[key]))


func _load_pfa_registry() -> void:
	pfa_franchises.clear()
	pfa_slot_swap.clear()
	var doc = _load_json(PFA_PATH)
	if doc.is_empty():
		load_issues.append("Could not load PFA registry: " + PFA_PATH)
		return

	pfa_slot_swap = doc.get("slot_swap", {}) as Dictionary
	var source = doc.get("pfa", {}) as Dictionary
	for code in source.keys():
		var row = source[code] as Dictionary
		var franchise = PFAFranchiseScript.new()
		franchise.code = String(code)
		franchise.city = String(row.get("city", ""))
		franchise.name = String(row.get("name", ""))
		franchise.division = String(row.get("division", ""))
		for color in row.get("colors", []):
			franchise.colors.append(String(color))
		franchise.arena = String(row.get("arena", "") if row.get("arena", null) != null else "")
		var assets = row.get("assets", {}) as Dictionary
		franchise.logo = _normalize_pfa_asset(String(assets.get("logo", "")))
		franchise.logo_small = _normalize_pfa_asset(String(assets.get("logoSm", "")))
		franchise.court = _normalize_pfa_asset(String(assets.get("court", "")))
		franchise.arena_art = _normalize_pfa_asset(String(assets.get("arenaArt", "")))
		pfa_franchises[franchise.code] = franchise

	for nba_code in pfa_slot_swap.keys():
		var pfa_code = String(pfa_slot_swap[nba_code])
		if pfa_franchises.has(pfa_code):
			var franchise = pfa_franchises[pfa_code]
			franchise.replaced_nba_codes.append(String(nba_code))


func _normalize_pfa_asset(source_path: String) -> String:
	if source_path.is_empty():
		return ""
	if source_path.begins_with("src/pfa/"):
		var relative = source_path.substr(8)
		return "res://data/pfa/pfa/" + relative
	return source_path


func get_player(stable_id: String):
	return players.get(stable_id)


func get_nba_team(nba_code: String):
	return nba_teams.get(nba_code)


func get_stints_for_player(stable_id: String) -> Array:
	return stints_by_player.get(stable_id, []) as Array


func get_historical_stint(stable_id: String, season: int, nba_code: String):
	var key = "%d:%s:%s" % [season, nba_code, stable_id]
	return stints_by_key.get(key)


func get_stint_by_key(source_key: String):
	return stints_by_key.get(source_key)


func get_stints_for_team_season(season: int, nba_code: String) -> Array:
	var result: Array = []
	var season_data = seasons.get(season, {}) as Dictionary
	var rows = season_data.get(nba_code, []) as Array
	for row in rows:
		if not row is Array or row.size() < 11:
			continue
		var player_id = String(row[0])
		var key = "%d:%s:%s" % [season, nba_code, player_id]
		var stint = stints_by_key.get(key)
		if stint != null:
			result.append(stint)
	return result


func get_rating(source_key: String):
	if overalls.has(source_key):
		return PlayerRatingScript.new(source_key, int(overalls[source_key]))
	return PlayerRatingScript.new(source_key, -1)


func get_rating_for_stint(stint):
	return get_rating(stint.source_key)


func get_attributes(source_key: String):
	var values = attributes.get(source_key, {}) as Dictionary
	return PlayerAttributesScript.new(source_key, values)


func get_attributes_for_stint(stint):
	return get_attributes(stint.source_key)


func get_jersey_number(source_key: String) -> String:
	return String(jersey_numbers[source_key]) if jersey_numbers.has(source_key) else ""


func get_jersey_number_for_stint(stint) -> String:
	return get_jersey_number(stint.source_key)


func get_position_eligibility(position: String, coarse_position: String = "") -> Array[String]:
	var coarse = {
		"G": ["PG", "SG"],
		"G-F": ["PG", "SG", "SF"],
		"F-G": ["SG", "SF", "PF"],
		"F": ["SF", "PF"],
		"F-C": ["SF", "PF", "C"],
		"C-F": ["PF", "C"],
		"C": ["C"],
	}
	var result: Array[String] = []
	if coarse.has(coarse_position):
		for slot in coarse[coarse_position]:
			result.append(String(slot))
		return result
	match position:
		"PG", "SG", "SF", "PF", "C":
			result.append(position)
		"G":
			result.append_array(["PG", "SG"])
		"F":
			result.append_array(["SF", "PF"])
	return result


func get_pfa_franchise(code: String):
	return pfa_franchises.get(code)


func resolve_pfa_for_nba(nba_code: String):
	var pfa_code = String(pfa_slot_swap[nba_code]) if pfa_slot_swap.has(nba_code) else nba_code
	return pfa_franchises.get(pfa_code)


func enumerate_pfa_franchises() -> Array:
	var result: Array = []
	for code in pfa_franchises.keys():
		result.append(pfa_franchises[code])
	result.sort_custom(func(a, b): return a.identity_name() < b.identity_name())
	return result


func enumerate_draftable_team_seasons() -> Array[String]:
	return draftable_team_seasons.duplicate()


func enumerate_solvable_team_seasons() -> Array[String]:
	return solvable_team_seasons.duplicate()
