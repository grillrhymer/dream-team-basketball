class_name RealTimeBallState
extends RefCounted

var state: String = "CONTROLLED"
var owner_id: String = ""
var possession_team_code: String = ""
var position: Vector2 = Vector2(0.5, 0.5)
var pass_source_id: String = ""
var pass_receiver_id: String = ""
var pass_start: Vector2 = Vector2.ZERO
var pass_target: Vector2 = Vector2.ZERO
var pass_elapsed_ticks: int = 0
var pass_duration_ticks: int = 0
var pass_action_id: String = ""
var pass_id: String = ""
var shot_source_id: String = ""
var shot_start: Vector2 = Vector2.ZERO
var shot_target: Vector2 = Vector2.ZERO
var shot_elapsed_ticks: int = 0
var shot_duration_ticks: int = 0
var shot_action_id: String = ""
var shot_outcome_id: String = ""


func set_carrier(player_id: String, team_code: String, player_position: Vector2) -> void:
	owner_id = player_id
	possession_team_code = team_code
	state = "CONTROLLED"
	position = player_position
	_clear_pass()
	_clear_shot()


func update_dribble(player_position: Vector2, tick_index: int, step_seconds: float) -> void:
	if state != "CONTROLLED" or owner_id.is_empty():
		return
	var phase = float(tick_index) * step_seconds * TAU * 2.8
	var side = 1.0 if posmod(tick_index, 48) < 24 else -1.0
	position = Vector2(
		clampf(player_position.x + sin(phase) * 0.005, 0.02, 0.98),
		clampf(player_position.y + 0.018 + side * absf(sin(phase)) * 0.012, 0.02, 0.98)
	)


func begin_pass(
	source_id: String,
	receiver_id: String,
	start_position: Vector2,
	target_position: Vector2,
	duration_ticks_value: int,
	action_id: String,
	identity: String = ""
) -> bool:
	if state != "CONTROLLED" or owner_id != source_id or receiver_id.is_empty() \
	or source_id == receiver_id:
		return false
	pass_source_id = source_id
	pass_receiver_id = receiver_id
	pass_start = start_position
	pass_target = target_position
	pass_elapsed_ticks = 0
	pass_duration_ticks = maxi(1, duration_ticks_value)
	pass_action_id = action_id
	pass_id = identity
	position = start_position
	owner_id = ""
	state = "PASS_FLIGHT"
	_clear_shot()
	return true


func advance_pass(receiver_position: Vector2) -> bool:
	if state != "PASS_FLIGHT":
		return false
	pass_elapsed_ticks += 1
	var progress_value = clampf(float(pass_elapsed_ticks) / float(pass_duration_ticks), 0.0, 1.0)
	pass_target = receiver_position
	position = pass_start.lerp(pass_target, progress_value)
	return progress_value >= 1.0


func receive(player_id: String, team_code: String, player_position: Vector2) -> bool:
	if state != "PASS_FLIGHT" or pass_receiver_id != player_id:
		return false
	owner_id = player_id
	possession_team_code = team_code
	position = player_position
	state = "CONTROLLED"
	_clear_pass()
	_clear_shot()
	return true


func cancel_pass(source_position: Vector2) -> void:
	if state != "PASS_FLIGHT":
		return
	owner_id = pass_source_id
	position = source_position
	state = "CONTROLLED"
	_clear_pass()


func begin_shot(
	source_id: String,
	start_position: Vector2,
	target_position: Vector2,
	duration_ticks_value: int,
	action_id: String,
	shot_id: String = ""
) -> bool:
	if state != "CONTROLLED" or owner_id != source_id:
		return false
	shot_source_id = source_id
	shot_start = start_position
	shot_target = target_position
	shot_elapsed_ticks = 0
	shot_duration_ticks = maxi(1, duration_ticks_value)
	shot_action_id = action_id
	shot_outcome_id = shot_id
	owner_id = ""
	position = start_position
	state = "SHOT_FLIGHT"
	_clear_pass()
	return true


func advance_shot() -> bool:
	if state != "SHOT_FLIGHT":
		return false
	shot_elapsed_ticks += 1
	var progress_value = clampf(float(shot_elapsed_ticks) / float(shot_duration_ticks), 0.0, 1.0)
	position = shot_start.lerp(shot_target, progress_value)
	return progress_value >= 1.0


func set_reboundable(ball_position: Vector2, team_code: String) -> void:
	owner_id = ""
	possession_team_code = team_code
	state = "REBOUNDABLE_BALL"
	position = ball_position
	_clear_pass()
	_clear_shot()


func snapshot() -> Dictionary:
	return {
		"state": state,
		"owner_id": owner_id,
		"possession_team_code": possession_team_code,
		"x": position.x,
		"y": position.y,
		"pass_source_id": pass_source_id,
		"pass_receiver_id": pass_receiver_id,
		"pass_start_x": pass_start.x,
		"pass_start_y": pass_start.y,
		"pass_target_x": pass_target.x,
		"pass_target_y": pass_target.y,
		"pass_elapsed_ticks": pass_elapsed_ticks,
		"pass_duration_ticks": pass_duration_ticks,
		"pass_action_id": pass_action_id,
		"pass_id": pass_id,
		"shot_source_id": shot_source_id,
		"shot_start_x": shot_start.x,
		"shot_start_y": shot_start.y,
		"shot_target_x": shot_target.x,
		"shot_target_y": shot_target.y,
		"shot_elapsed_ticks": shot_elapsed_ticks,
		"shot_duration_ticks": shot_duration_ticks,
		"shot_action_id": shot_action_id,
		"shot_outcome_id": shot_outcome_id,
	}


func _clear_pass() -> void:
	pass_source_id = ""
	pass_receiver_id = ""
	pass_start = Vector2.ZERO
	pass_target = Vector2.ZERO
	pass_elapsed_ticks = 0
	pass_duration_ticks = 0
	pass_action_id = ""
	pass_id = ""


func _clear_shot() -> void:
	shot_source_id = ""
	shot_start = Vector2.ZERO
	shot_target = Vector2.ZERO
	shot_elapsed_ticks = 0
	shot_duration_ticks = 0
	shot_action_id = ""
	shot_outcome_id = ""
