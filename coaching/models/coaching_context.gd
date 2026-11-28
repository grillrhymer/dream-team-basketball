class_name CoachingContext
extends RefCounted

var own_roster = null
var opponent_roster = null
var own_state = null
var opponent_state = null
var quarter: int = 0
var is_overtime: bool = false
var game_clock: float = 0.0
var own_score: int = 0
var opponent_score: int = 0
var opponent_fga: int = 0
var opponent_tpa: int = 0
var opponent_big_fga: int = 0
var opponent_usage: Dictionary = {}
var own_fga: int = 0
var own_tpa: int = 0
var own_big_fga: int = 0
var own_usage: Dictionary = {}
var evaluation_event_count: int = 0
var previous_evaluation_count: int = 0
var timeout_requests_left: int = 0


func three_point_rate() -> float:
	return float(opponent_tpa) / float(opponent_fga) if opponent_fga > 0 else 0.0


func interior_attempt_rate() -> float:
	return float(opponent_big_fga) / float(opponent_fga) if opponent_fga > 0 else 0.0


func own_three_point_rate() -> float:
	return float(own_tpa) / float(own_fga) if own_fga > 0 else 0.0


func own_interior_attempt_rate() -> float:
	return float(own_big_fga) / float(own_fga) if own_fga > 0 else 0.0


func score_margin() -> int:
	return own_score - opponent_score
