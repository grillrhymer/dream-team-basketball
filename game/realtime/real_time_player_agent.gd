class_name RealTimePlayerAgent
extends RefCounted

const ActionScript = preload("res://game/realtime/real_time_action.gd")
const MIN_COURT_POSITION := Vector2(0.02, 0.02)
const MAX_COURT_POSITION := Vector2(0.98, 0.98)
const MAX_ACCELERATION := 0.85
const MAX_SPEED := 0.23
const DERIVED_THREE_BASE := {
	"PG": 78.0,
	"SG": 78.0,
	"SF": 74.0,
	"PF": 66.0,
	"C": 58.0,
}

var player_id: String = ""
var player_name: String = ""
var team_code: String = ""
var slot: String = ""
var source_key: String = ""
var season: int = 0
var nba_team_code: String = ""
var overall_rating: int = -1
var attributes: Dictionary = {}
var attribute_sources: Dictionary = {}
var position: Vector2 = Vector2(0.5, 0.5)
var velocity: Vector2 = Vector2.ZERO
var target_position: Vector2 = Vector2(0.5, 0.5)
var role: String = ""
var intent: String = ""
var intent_reason: String = ""
var action: String = ""
var matchup_player_id: String = ""
var target_player_id: String = ""
var current_action
var action_serial: int = 0
var decision_utilities: Dictionary = {}
var selected_decision: String = ""
var action_history: Array[Dictionary] = []


func configure(
	entry,
	p_team_code: String,
	p_overall_rating: int,
	p_attributes: Dictionary,
	start_position: Vector2
) -> void:
	player_id = String(entry.player_id)
	player_name = String(entry.player_name)
	team_code = p_team_code
	slot = String(entry.assigned_slot)
	source_key = String(entry.stint_key)
	season = int(entry.season)
	nba_team_code = String(entry.nba_team_code)
	overall_rating = p_overall_rating
	attributes = p_attributes.duplicate(true)
	attribute_sources.clear()
	for key in attributes:
		attribute_sources[String(key)] = {
			"status": "direct",
			"method": "repository_attribute",
			"source_key": source_key,
		}
	_resolve_three_point_rating()
	position = _clamp_to_court(start_position)
	target_position = position


func _resolve_three_point_rating() -> void:
	var existing = attributes.get("shot-3pt", null)
	if existing is int or existing is float:
		attributes["shot-3pt"] = clampi(roundi(float(existing)), 0, 100)
		return
	if existing is String and String(existing).is_valid_float():
		attributes["shot-3pt"] = clampi(roundi(float(existing)), 0, 100)
		return

	# Real-time play now uses the same deterministic position/overall derivation
	# already used by SimulationPlayerSelector. This removes the generic 50
	# fallback without pretending that a derived value is source data.
	var resolved_slot = slot if DERIVED_THREE_BASE.has(slot) else "SF"
	var base = float(DERIVED_THREE_BASE[resolved_slot])
	var derived = clampi(roundi(base + (float(overall_rating) - 76.0) * 0.5), 25, 99)
	attributes["shot-3pt"] = derived
	attribute_sources["shot-3pt"] = {
		"status": "derived",
		"method": "position_overall_v1",
		"source_key": source_key,
		"slot": resolved_slot,
		"overall": overall_rating,
		"base": base,
		"formula": "position_base + (overall - 76) * 0.5",
		"reason": "repository attribute shot-3pt was absent or non-numeric",
	}


func attribute_source(key: String) -> Dictionary:
	if attribute_sources.has(key):
		return (attribute_sources[key] as Dictionary).duplicate(true)
	return {
		"status": "fallback",
		"method": "caller_default",
		"source_key": source_key,
		"reason": "attribute is absent from both repository and derived coverage",
	}


func set_intent(
	new_target: Vector2,
	new_role: String,
	new_intent: String,
	new_action_kind: String,
	new_matchup_player_id: String = "",
	new_reason: String = "",
	team_action_id: String = "",
	target_player_id: String = "",
	requires_ball: bool = false,
	owns_ball: bool = false,
	duration_ticks: int = 0
) -> void:
	target_position = _clamp_to_court(new_target)
	role = new_role
	intent = new_intent
	intent_reason = new_reason
	matchup_player_id = new_matchup_player_id
	self.target_player_id = target_player_id
	if action != new_action_kind or current_action == null \
	or current_action.status in ["COMPLETED", "CANCELLED", "FAILED"]:
		if current_action != null and current_action.status not in [
			"COMPLETED", "CANCELLED", "FAILED",
		]:
			current_action.cancel("replaced-by-" + new_action_kind)
			_archive_action(current_action)
		action_serial += 1
		action = new_action_kind
		current_action = ActionScript.new()
		current_action.configure(
			"%s:%d" % [player_id, action_serial],
			new_action_kind,
			player_id,
			target_player_id,
			team_action_id,
			target_position,
			requires_ball,
			new_reason,
			duration_ticks
		)
		var valid_request = not requires_ball or owns_ball
		var invalid_reason = "" if valid_request else "action-requires-ball-ownership"
		if current_action.validate(valid_request, invalid_reason):
			current_action.start()
	else:
		current_action.target_position = target_position
		current_action.target_player_id = target_player_id
		current_action.team_action_id = team_action_id
		current_action.reason = new_reason


func complete_action(result: String = "completed") -> void:
	if current_action == null:
		return
	current_action.complete(result)
	_archive_action(current_action)


func cancel_action(reason: String) -> void:
	if current_action == null:
		return
	current_action.cancel(reason)
	_archive_action(current_action)


func set_decision_utilities(decision: String, scores: Dictionary, reason: String) -> void:
	selected_decision = decision
	decision_utilities = scores.duplicate(true)
	intent_reason = reason


func get_attribute(key: String, fallback: int = -1) -> int:
	return int(attributes.get(key, fallback))


func advance_fixed_step(
	step_seconds: float,
	separation: Vector2,
	tick_action: bool = true,
	movement_multiplier: float = 1.0
) -> void:
	var offset = target_position - position
	var distance = offset.length()
	var desired_velocity = Vector2.ZERO
	if distance > 0.001:
		var desired_direction = offset / distance
		if separation.length_squared() > 0.000001:
			desired_direction = (desired_direction + separation * 1.4).normalized()
		var braking_speed = sqrt(2.0 * MAX_ACCELERATION * distance)
		var skill_speed = get_attribute("speed", 50)
		var top_speed = MAX_SPEED * clampf(0.72 + float(skill_speed) * 0.0056, 0.78, 1.22) \
			* movement_multiplier
		desired_velocity = desired_direction * minf(top_speed, braking_speed)
	velocity = velocity.move_toward(desired_velocity, MAX_ACCELERATION * step_seconds)
	position = _clamp_to_court(position + velocity * step_seconds)
	if tick_action and current_action != null:
		current_action.advance_tick()


func snapshot() -> Dictionary:
	return {
		"player_id": player_id,
		"team_code": team_code,
		"slot": slot,
		"source_key": source_key,
		"season": season,
		"nba_team_code": nba_team_code,
		"overall_rating": overall_rating,
		"attributes": attributes.duplicate(true),
		"attribute_sources": attribute_sources.duplicate(true),
		"x": position.x,
		"y": position.y,
		"vx": velocity.x,
		"vy": velocity.y,
		"target_x": target_position.x,
		"target_y": target_position.y,
		"role": role,
		"intent": intent,
		"intent_reason": intent_reason,
		"action": action,
		"target_player_id": target_player_id,
		"selected_decision": selected_decision,
		"decision_utilities": decision_utilities.duplicate(true),
		"matchup_player_id": matchup_player_id,
		"current_action": current_action.snapshot() if current_action != null else {},
		"action_history": action_history.duplicate(true),
	}


func _clamp_to_court(value: Vector2) -> Vector2:
	return Vector2(
		clampf(value.x, MIN_COURT_POSITION.x, MAX_COURT_POSITION.x),
		clampf(value.y, MIN_COURT_POSITION.y, MAX_COURT_POSITION.y)
	)


func _archive_action(action_value) -> void:
	var action_snapshot: Dictionary = action_value.snapshot()
	if action_history.is_empty() or action_history.back().get("action_id", "") != action_snapshot.action_id:
		action_history.append(action_snapshot)
	if action_history.size() > 24:
		action_history.pop_front()
