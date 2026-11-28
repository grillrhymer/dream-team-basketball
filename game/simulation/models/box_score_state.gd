class_name SimulationBoxScore
extends RefCounted

const STAT_KEYS = [
	"points", "minutes", "fgm", "fga", "three_made", "three_attempted",
	"ftm", "fta", "rebounds", "offensive_rebounds", "defensive_rebounds",
	"assists", "steals", "blocks", "turnovers", "personal_fouls",
]

var players: Dictionary = {}
var period_scores: Dictionary = {}


func initialize(game: GameState) -> void:
	players.clear()
	period_scores.clear()
	for team in [game.home, game.away]:
		players[team.team_code] = {}
		period_scores[team.team_code] = [0, 0, 0, 0]
		for entry in team.roster.entries:
			players[team.team_code][entry.player_id] = _empty_line(entry.player_name)


func _empty_line(player_name: String) -> Dictionary:
	var line: Dictionary = {"player_name": player_name}
	for stat in STAT_KEYS:
		line[stat] = 0.0 if stat == "minutes" else 0
	return line


func has_player(team_code: String, player_id: String) -> bool:
	return players.has(team_code) and (players[team_code] as Dictionary).has(player_id)


func record(team_code: String, player_id: String, values: Dictionary) -> bool:
	if not has_player(team_code, player_id):
		return false
	var line = players[team_code][player_id] as Dictionary
	for stat in values.keys():
		if stat not in STAT_KEYS:
			return false
	for stat in values.keys():
		line[stat] += values[stat]
	return true


func record_score(team_code: String, player_id: String, points: int, period: int, values: Dictionary) -> bool:
	if not has_player(team_code, player_id) or points < 1:
		return false
	if not record(team_code, player_id, values):
		return false
	var line = players[team_code][player_id] as Dictionary
	line["points"] += points
	_ensure_period(team_code, period)
	period_scores[team_code][period] += points
	return true


func _ensure_period(team_code: String, period: int) -> void:
	while period_scores[team_code].size() <= period:
		period_scores[team_code].append(0)


func add_minutes(game: GameState, team_code: String, active_ids: Array[String], seconds: float) -> void:
	if seconds <= 0.0:
		return
	for player_id in active_ids:
		if has_player(team_code, player_id):
			record(team_code, player_id, {"minutes": seconds / 60.0})


func line(team_code: String, player_id: String) -> Dictionary:
	if not has_player(team_code, player_id):
		return {}
	return (players[team_code][player_id] as Dictionary).duplicate(true)


func team_totals(team_code: String) -> Dictionary:
	var totals: Dictionary = {}
	for stat in STAT_KEYS:
		totals[stat] = 0.0 if stat == "minutes" else 0
	if not players.has(team_code):
		return totals
	for line in (players[team_code] as Dictionary).values():
		for stat in STAT_KEYS:
			totals[stat] += line[stat]
	return totals


func final_snapshot(game: GameState) -> Dictionary:
	return {
		"players": players.duplicate(true),
		"period_scores": period_scores.duplicate(true),
		"score_adjustments": game.terminal_score_adjustments.duplicate(true),
		"team_totals": {
			game.home.team_code: team_totals(game.home.team_code),
			game.away.team_code: team_totals(game.away.team_code),
		},
	}
