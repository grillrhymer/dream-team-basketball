class_name HistoricalStint
extends RefCounted

var player_id: String = ""
var player_name: String = ""
var coarse_position: String = ""
var season: int = 0
var team_code: String = ""
var position: String = ""
var games: int = 0
var starts: int = 0
var minutes_per_game: float = 0.0
var points_per_game: float = 0.0
var rebounds_per_game: float = 0.0
var assists_per_game: float = 0.0
var steals_per_game: float = 0.0
var blocks_per_game: float = 0.0
var age: int = 0
var eligible_slots: Array[String] = []
var source_key: String = ""


func descriptor() -> String:
	return "%s %d:%s %s" % [player_name, season, team_code, position]
