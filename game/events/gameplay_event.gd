class_name GameplayEvent
extends RefCounted

var event_id: String = ""
var sequence: int = 0
var chunk_sequence: int = 0
var kind: String = ""
var period: int = 0
var phase: String = ""
var game_clock_seconds: float = 0.0
var shot_clock_seconds: float = 0.0
var team_code: String = ""
var opponent_team_code: String = ""
var player_id: String = ""
var secondary_player_id: String = ""
var involved_player_ids: Array[String] = []
var score_before: Dictionary = {}
var score_after: Dictionary = {}
var possession_before: String = ""
var possession_after: String = ""
var flow_before: String = ""
var flow_after: String = ""
var ball_state_before: String = ""
var ball_state_after: String = ""
var restart_before: Dictionary = {}
var restart_after: Dictionary = {}
var metadata: Dictionary = {}


func to_dictionary() -> Dictionary:
	var result = {
		"event_id": event_id,
		"sequence": sequence,
		"chunk_sequence": chunk_sequence,
		"kind": kind,
		"period": period,
		"phase": phase,
		"game_clock_seconds": game_clock_seconds,
		"shot_clock_seconds": shot_clock_seconds,
		"team_code": team_code,
		"opponent_team_code": opponent_team_code,
		"player_id": player_id,
		"secondary_player_id": secondary_player_id,
		"involved_player_ids": involved_player_ids.duplicate(),
		"score_before": score_before.duplicate(true),
		"score_after": score_after.duplicate(true),
		"flow_before": flow_before,
		"flow_after": flow_after,
		"ball_state_before": ball_state_before,
		"ball_state_after": ball_state_after,
		"metadata": metadata.duplicate(true),
	}
	if not team_code.is_empty():
		result["team_code"] = team_code
	if not opponent_team_code.is_empty():
		result["opponent_team_code"] = opponent_team_code
	if not player_id.is_empty():
		result["player_id"] = player_id
	if not secondary_player_id.is_empty():
		result["secondary_player_id"] = secondary_player_id
	if not involved_player_ids.is_empty():
		result["involved_player_ids"] = involved_player_ids.duplicate()
	if not possession_before.is_empty():
		result["possession_before"] = possession_before
	if not possession_after.is_empty():
		result["possession_after"] = possession_after
	if not restart_before.is_empty():
		result["restart_before"] = restart_before.duplicate(true)
	if not restart_after.is_empty():
		result["restart_after"] = restart_after.duplicate(true)
	return result
