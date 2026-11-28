class_name PresentationCommand
extends RefCounted

var kind: String = ""
var event_id: String = ""
var event_sequence: int = -1
var chunk_id: String = ""
var chunk_sequence: int = -1
var team_code: String = ""
var player_id: String = ""
var secondary_player_id: String = ""
var position: Vector2 = Vector2(-1.0, -1.0)
var duration_seconds: float = 0.25
var pacing_category: String = ""
var presentation_only: bool = false
var metadata: Dictionary = {}


func to_dictionary() -> Dictionary:
	var result = {
		"kind": kind,
		"event_id": event_id,
		"event_sequence": event_sequence,
		"chunk_id": chunk_id,
		"chunk_sequence": chunk_sequence,
		"team_code": team_code,
		"player_id": player_id,
		"secondary_player_id": secondary_player_id,
		"duration_seconds": duration_seconds,
		"pacing_category": pacing_category,
		"presentation_only": presentation_only,
		"metadata": metadata.duplicate(true),
	}
	if position.x >= 0.0:
		result["position"] = {"x": position.x, "y": position.y}
	return result
