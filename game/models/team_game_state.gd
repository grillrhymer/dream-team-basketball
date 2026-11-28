class_name TeamGameState
extends RefCounted

var team_code: String = ""
var pfa_team_code: String = ""
var roster = null
var coaching = null
var score: int = 0
var active_player_ids: Array[String] = []
var available_bench_ids: Array[String] = []
var player_fouls: Dictionary = {}
var disqualified_ids: Dictionary = {}
var team_fouls_regulation: Array[int] = [0, 0, 0, 0]
var team_fouls_overtime: Array[int] = []
var timeouts_regulation_used: int = 0
var timeouts_fourth_used: int = 0
var timeouts_late_fourth_used: int = 0
var timeouts_overtime_used: int = 0
