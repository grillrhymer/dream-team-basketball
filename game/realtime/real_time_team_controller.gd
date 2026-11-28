class_name RealTimeTeamController
extends RefCounted

const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const DecisionModelScript = preload("res://game/realtime/real_time_decision_model.gd")
const TeamActionScript = preload("res://game/realtime/real_time_team_action.gd")
const SLOT_ORDER := ["PG", "SG", "SF", "PF", "C"]
const LANE_Y := {
	"PG": 0.50,
	"SG": 0.20,
	"SF": 0.80,
	"PF": 0.36,
	"C": 0.64,
}
const TRANSITION_X := {
	"PG": 0.43,
	"SG": 0.45,
	"SF": 0.45,
	"PF": 0.48,
	"C": 0.48,
}

var team_code: String = ""
var phase: String = ""
var attacks_left: bool = true
var handler_id: String = ""
var coaching
var agents_by_slot: Dictionary = {}
var agents_by_id: Dictionary = {}
var active_team_action
var action_serial: int = 0
var action_sequence_index: int = 0
var last_action_kind: String = ""
var decision_model = DecisionModelScript.new()
var action_history: Array[Dictionary] = []


func configure(p_team_code: String, agents: Array, p_coaching = null) -> void:
	team_code = p_team_code
	coaching = p_coaching
	agents_by_slot.clear()
	agents_by_id.clear()
	for agent in agents:
		agents_by_slot[agent.slot] = agent
		agents_by_id[agent.player_id] = agent


func set_offense(new_handler_id: String, new_attacks_left: bool) -> void:
	handler_id = new_handler_id
	attacks_left = new_attacks_left
	phase = "TRANSITION"
	active_team_action = null
	action_sequence_index = 0


func set_defense(new_attacks_left: bool) -> void:
	handler_id = ""
	attacks_left = new_attacks_left
	phase = "TRANSITION_DEFENSE"
	active_team_action = null


func enter_half_court() -> void:
	phase = "HALF_COURT" if not handler_id.is_empty() else "HALF_COURT_DEFENSE"


func select_team_action(kind: String, coverage: String):
	var handler = agents_by_id.get(handler_id)
	if handler == null:
		return null
	var lineup: Array = []
	for slot in SLOT_ORDER:
		var agent = agents_by_slot.get(slot)
		if agent != null:
			lineup.append(agent)
	var role_selection: Dictionary = decision_model.evaluate_action_options(handler, lineup, coaching)
	handler_id = String(role_selection.handler_id)
	handler = agents_by_id.get(handler_id)
	if handler == null:
		return null
	var screener_id = String(role_selection.screener_id)
	var receiver_id = String(role_selection.shooter_id)
	if kind == "POST":
		screener_id = String(role_selection.post_id)
		if screener_id == handler_id:
			screener_id = String(role_selection.screener_id)
	action_serial += 1
	active_team_action = TeamActionScript.new()
	active_team_action.configure(
		"%s:team-action:%d" % [team_code, action_serial],
		kind,
		handler_id,
		screener_id,
		receiver_id,
		coverage
	)
	active_team_action.decision_utilities = role_selection.duplicate(true)
	active_team_action.record_intent(
		"%s selected for handler %s, screener %s" % [kind, handler_id, screener_id]
	)
	last_action_kind = kind
	action_history.append(active_team_action.snapshot())
	if action_history.size() > 24:
		action_history.pop_front()
	return active_team_action


func finish_team_action() -> void:
	if active_team_action == null:
		return
	active_team_action.completed = true
	active_team_action.set_phase("COMPLETE")
	if not action_history.is_empty():
		var last_index = action_history.size() - 1
		var completed_record: Dictionary = action_history[last_index]
		completed_record["completion_phase_history"] = active_team_action.phase_history.duplicate()
		action_history[last_index] = completed_record
	active_team_action = null
	action_sequence_index += 1


func update_action_record() -> void:
	if active_team_action == null or action_history.is_empty():
		return
	action_history[action_history.size() - 1] = active_team_action.snapshot()


func offense_target_for_slot(slot: String) -> Vector2:
	if phase == "TRANSITION":
		var raw_x = float(TRANSITION_X.get(slot, 0.46))
		var raw_y = float(LANE_Y.get(slot, 0.5))
		if slot in SLOT_ORDER:
			return CourtSpaceScript.orient(Vector2(raw_x, raw_y), attacks_left)
	return CourtSpaceScript.slot_position(slot, attacks_left)


func defense_target_for_slot(slot: String, offense) -> Vector2:
	var matchup = offense.agents_by_slot.get(slot)
	if matchup == null:
		return CourtSpaceScript.zone("PAINT", offense.attacks_left)
	var matchup_target = offense.offense_target_for_slot(slot)
	var attack_rim = CourtSpaceScript.rim(offense.attacks_left)
	var toward_rim = attack_rim - matchup_target
	var gap = clampf(toward_rim.length() * 0.18, 0.02, 0.045)
	var target = matchup_target + toward_rim.normalized() * gap
	if slot == "C":
		target = target.lerp(CourtSpaceScript.zone("PAINT", offense.attacks_left), 0.22)
	return target


func initial_offense_position_for_slot(slot: String) -> Vector2:
	var x_by_slot := {
		"PG": 0.72,
		"SG": 0.69,
		"SF": 0.69,
		"PF": 0.67,
		"C": 0.67,
	}
	return CourtSpaceScript.orient(
		Vector2(float(x_by_slot.get(slot, 0.69)), float(LANE_Y.get(slot, 0.5))),
		attacks_left
	)


func initial_defense_position_for_slot(slot: String, offense) -> Vector2:
	return CourtSpaceScript.orient(
		Vector2(0.58, float(LANE_Y.get(slot, 0.5))),
		offense.attacks_left
	)


func role_for_slot(slot: String, agent_id: String) -> String:
	if phase == "TRANSITION":
		return "BALL_HANDLER" if agent_id == handler_id else "TRANSITION_LANE"
	if phase == "HALF_COURT":
		if agent_id == handler_id:
			return "BALL_HANDLER"
		return "POST" if slot == "C" else ("ELBOW" if slot == "PF" else "SPACER")
	if phase == "TRANSITION_DEFENSE":
		return "RETREAT"
	return "RIM_HELP" if slot == "C" else "MATCHUP"
