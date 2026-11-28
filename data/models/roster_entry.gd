class_name RosterEntry
extends RefCounted

var player_id: String = ""
var player_name: String = ""
var season: int = 0
var nba_team_code: String = ""
var stint_key: String = ""
var historical_position: String = ""
var coarse_position: String = ""
var eligible_slots: Array[String] = []
var assigned_slot: String = ""
var is_starter: bool = false
var pfa_team_code: String = ""
var stint = null


func source_key() -> String:
	return "%d:%s:%s" % [season, nba_team_code, player_id]


func position_is_eligible(slot: String) -> bool:
	return slot in eligible_slots
