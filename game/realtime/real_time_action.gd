class_name RealTimeAction
extends RefCounted

var action_id: String = ""
var kind: String = ""
var actor_id: String = ""
var target_player_id: String = ""
var team_action_id: String = ""
var target_position: Vector2 = Vector2(0.5, 0.5)
var requires_ball: bool = false
var reason: String = ""
var status: String = "REQUESTED"
var duration_ticks: int = 0
var elapsed_ticks: int = 0
var lifecycle: Array[String] = ["REQUESTED"]
var result: String = ""


func configure(
	p_action_id: String,
	p_kind: String,
	p_actor_id: String,
	p_target_player_id: String,
	p_team_action_id: String,
	p_target_position: Vector2,
	p_requires_ball: bool,
	p_reason: String,
	p_duration_ticks: int
) -> void:
	action_id = p_action_id
	kind = p_kind
	actor_id = p_actor_id
	target_player_id = p_target_player_id
	team_action_id = p_team_action_id
	target_position = p_target_position
	requires_ball = p_requires_ball
	reason = p_reason
	duration_ticks = maxi(0, p_duration_ticks)


func validate(is_valid: bool, failure_reason: String = "") -> bool:
	if status != "REQUESTED":
		return false
	if not is_valid:
		status = "FAILED"
		result = failure_reason
		_record_status(status)
		return false
	status = "VALIDATED"
	_record_status(status)
	return true


func start() -> bool:
	if status != "VALIDATED":
		return false
	status = "STARTED"
	_record_status(status)
	return true


func advance_tick() -> void:
	if status not in ["STARTED", "ACTIVE"]:
		return
	if status == "STARTED":
		status = "ACTIVE"
		_record_status(status)
	elapsed_ticks += 1


func complete(outcome: String = "completed") -> void:
	if status in ["COMPLETED", "CANCELLED", "FAILED"]:
		return
	status = "COMPLETED"
	result = outcome
	_record_status(status)


func cancel(cancellation_reason: String) -> void:
	if status in ["COMPLETED", "CANCELLED", "FAILED"]:
		return
	status = "CANCELLED"
	result = cancellation_reason
	_record_status(status)


func progress() -> float:
	if duration_ticks <= 0:
		return 1.0 if status == "COMPLETED" else 0.0
	return clampf(float(elapsed_ticks) / float(duration_ticks), 0.0, 1.0)


func snapshot() -> Dictionary:
	return {
		"action_id": action_id,
		"kind": kind,
		"actor_id": actor_id,
		"target_player_id": target_player_id,
		"team_action_id": team_action_id,
		"target_x": target_position.x,
		"target_y": target_position.y,
		"requires_ball": requires_ball,
		"reason": reason,
		"status": status,
		"duration_ticks": duration_ticks,
		"elapsed_ticks": elapsed_ticks,
		"lifecycle": lifecycle.duplicate(),
		"result": result,
	}


func _record_status(value: String) -> void:
	if lifecycle.is_empty() or lifecycle.back() != value:
		lifecycle.append(value)
