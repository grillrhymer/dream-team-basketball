class_name RealTimeTeamAction
extends RefCounted

var action_id: String = ""
var kind: String = ""
var phase: String = "SELECTED"
var phase_elapsed_ticks: int = 0
var phase_generation: int = 0
var last_outcome_evaluation_generation: int = -1
var handler_id: String = ""
var screener_id: String = ""
var roller_id: String = ""
var receiver_id: String = ""
var on_ball_defender_id: String = ""
var screener_defender_id: String = ""
var coverage: String = "drop"
var decision: String = ""
var decision_reason: String = ""
var decision_utilities: Dictionary = {}
var screen_position: Vector2 = Vector2.ZERO
var drive_target: Vector2 = Vector2.ZERO
var intent_history: Array[String] = []
var phase_history: Array[String] = ["SELECTED"]
var completed: bool = false
var spacing_established: bool = false
var setup_ticks: int = 0
var pass_edges: Array[String] = []


func configure(
	p_action_id: String,
	p_kind: String,
	p_handler_id: String,
	p_screener_id: String,
	p_receiver_id: String,
	p_coverage: String
) -> void:
	action_id = p_action_id
	kind = p_kind
	handler_id = p_handler_id
	pass_edges.clear()
	screener_id = p_screener_id
	roller_id = p_screener_id
	receiver_id = p_receiver_id
	coverage = p_coverage


func set_phase(new_phase: String) -> void:
	if phase == new_phase:
		return
	phase = new_phase
	phase_elapsed_ticks = 0
	phase_generation += 1
	if phase_history.is_empty() or phase_history.back() != phase:
		phase_history.append(phase)
	if phase_history.size() > 32:
		phase_history.pop_front()


func try_begin_outcome_evaluation() -> bool:
	if last_outcome_evaluation_generation == phase_generation:
		return false
	last_outcome_evaluation_generation = phase_generation
	return true


func advance_tick() -> void:
	phase_elapsed_ticks += 1


func record_intent(message: String) -> void:
	if intent_history.is_empty() or intent_history.back() != message:
		intent_history.append(message)
	if intent_history.size() > 64:
		intent_history.pop_front()


func snapshot() -> Dictionary:
	return {
		"action_id": action_id,
		"kind": kind,
		"phase": phase,
		"phase_elapsed_ticks": phase_elapsed_ticks,
		"phase_generation": phase_generation,
		"last_outcome_evaluation_generation": last_outcome_evaluation_generation,
		"handler_id": handler_id,
		"screener_id": screener_id,
		"roller_id": roller_id,
		"receiver_id": receiver_id,
		"on_ball_defender_id": on_ball_defender_id,
		"screener_defender_id": screener_defender_id,
		"coverage": coverage,
		"decision": decision,
		"decision_reason": decision_reason,
		"decision_utilities": decision_utilities.duplicate(true),
		"screen_x": screen_position.x,
		"screen_y": screen_position.y,
		"drive_x": drive_target.x,
		"drive_y": drive_target.y,
		"phase_history": phase_history.duplicate(),
		"intent_history": intent_history.duplicate(),
		"completed": completed,
		"spacing_established": spacing_established,
		"setup_ticks": setup_ticks,
	}
