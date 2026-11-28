class_name GameSimulationResult
extends RefCounted

var completed: bool = false
var accepted: bool = true
var error: String = ""
var seed_value: int = 0
var rng_draw_count: int = 0
var coaching_update_count: int = 0
var winner_team_code: String = ""
var final_score: Dictionary = {}
var period_scores: Dictionary = {}
var box_score: Dictionary = {}
var score_adjustments: Array[Dictionary] = []
var game_state_snapshot: String = ""
var outcomes: Array[Dictionary] = []
var gameplay_events: Array[Dictionary] = []
var event_chunks: Array[Dictionary] = []


func to_dictionary() -> Dictionary:
	return {
		"completed": completed,
		"accepted": accepted,
		"error": error,
		"seed": seed_value,
		"rng_draw_count": rng_draw_count,
		"coaching_update_count": coaching_update_count,
		"winner": winner_team_code,
		"final_score": final_score.duplicate(true),
		"period_scores": period_scores.duplicate(true),
		"box_score": box_score.duplicate(true),
		"score_adjustments": score_adjustments.duplicate(true),
		"game_state_snapshot": game_state_snapshot,
		"outcomes": outcomes.duplicate(true),
		"gameplay_events": gameplay_events.duplicate(true),
		"event_chunks": event_chunks.duplicate(true),
	}
