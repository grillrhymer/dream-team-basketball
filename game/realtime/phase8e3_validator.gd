extends Node
class_name Phase8E3Validator

const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const AgentScript = preload("res://game/realtime/real_time_player_agent.gd")
const DecisionScript = preload("res://game/realtime/real_time_decision_model.gd")
const ResolverScript = preload("res://game/realtime/real_time_outcome_resolver.gd")

var failure := ""
var checks: Array[String] = []
var metrics: Dictionary = {}
var log_file: FileAccess


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	log_file = FileAccess.open("user://phase8e3_validation.log", FileAccess.WRITE)
	if log_file == null:
		_finish(false, "Cannot open user://phase8e3_validation.log.")
		return
	if not _geometry():
		_finish(false, failure)
		return
	checks.append("left/right corner and wing zones")
	if not _shot_and_action_decisions():
		_finish(false, failure)
		return
	checks.append("strong/weak shooter, pull-up, coaching, pace, and action weights")
	if not _foul_context():
		_finish(false, failure)
		return
	checks.append("contact-qualified drive and shooting foul probabilities")
	if not _spacing_targets():
		_finish(false, failure)
		return
	checks.append("perimeter, corner, midrange, and post spacing targets")
	_finish(true, "")


func _geometry() -> bool:
	for attacks_left in [true, false]:
		for zone_name in ["LEFT_CORNER", "RIGHT_CORNER"]:
			var zone = CourtSpaceScript.zone(zone_name, attacks_left)
			if not _assert(
				CourtSpaceScript.shot_zone(zone, attacks_left).ends_with("corner_three"),
				"Corner zone is not a three for attack direction " + str(attacks_left)
			):
				return false
		for zone_name in ["LEFT_WING", "RIGHT_WING"]:
			var zone = CourtSpaceScript.zone(zone_name, attacks_left)
			if not _assert(
				CourtSpaceScript.shot_zone(zone, attacks_left).ends_with("wing_three"),
				"Wing zone is not a three for attack direction " + str(attacks_left)
			):
				return false
		if not _assert(
			CourtSpaceScript.shot_zone(CourtSpaceScript.zone("TOP", attacks_left), attacks_left) == "top_three",
			"Top zone is not a three."
		):
			return false
		if not _assert(
			CourtSpaceScript.shot_zone(CourtSpaceScript.zone("LEFT_MID", attacks_left), attacks_left) == "midrange"
			and CourtSpaceScript.shot_zone(CourtSpaceScript.zone("HIGH_POST", attacks_left), attacks_left) == "midrange",
			"Midrange/high-post geometry was not recognized."
		):
			return false
	return true


func _shot_and_action_decisions() -> bool:
	var model = DecisionScript.new()
	var handler = _agent("handler", "CHF", "PG", {
		"shot-3pt": 90, "mid-range-shot": 82, "ball-handle": 80,
		"speed-with-ball": 80, "pass-accuracy": 78,
	})
	handler.position = CourtSpaceScript.zone("LEFT_WING", true)
	var defenders: Array = [_agent("defender", "KYW", "SG", {"block": 50})]
	defenders[0].position = handler.position + Vector2(0.12, 0.0)
	var rim = CourtSpaceScript.rim(true)
	var strong = model.evaluate_handler(
		handler, [], defenders, rim, null, "ISOLATION", 3, 24.0
	)
	handler.attributes["shot-3pt"] = 35
	var weak = model.evaluate_handler(
		handler, [], defenders, rim, null, "ISOLATION", 3, 24.0
	)
	if not _assert(
		float(strong.scores.SHOOT_DECISION_REQUESTED)
			> float(weak.scores.SHOOT_DECISION_REQUESTED),
		"Strong perimeter shooter did not receive a better open-three utility."
	):
		return false

	handler.position = CourtSpaceScript.zone("TOP", true)
	handler.attributes["shot-3pt"] = 85
	handler.attributes["mid-range-shot"] = 85
	var late_clock = model.evaluate_handler(
		handler, [], defenders, rim, null, "PICK_AND_ROLL", 2, 5.0
	)
	var normal_clock = model.evaluate_handler(
		handler, [], defenders, rim, null, "PICK_AND_ROLL", 2, 24.0
	)
	if not _assert(
		float(late_clock.scores.SHOOT_DECISION_REQUESTED)
			+ float(late_clock.scores.PULL_UP)
			> float(normal_clock.scores.SHOOT_DECISION_REQUESTED)
			+ float(normal_clock.scores.PULL_UP),
		"Low shot clock did not increase shot/pull-up urgency."
	):
		return false

	var screener = _agent("screener", "CHF", "C", {"strength": 82, "post-control": 74, "standing-dunk": 70})
	var shooter = _agent("shooter", "CHF", "SG", {"shot-3pt": 88})
	var roster: Array = [handler, screener, shooter]
	var balanced = _coaching("balanced", "normal")
	var bombs = _coaching("bombs", "normal")
	var paint = _coaching("paint", "normal")
	var balanced_weights = model.action_family_weights(handler, roster, balanced)
	var bomb_weights = model.action_family_weights(handler, roster, bombs)
	var paint_weights = model.action_family_weights(handler, roster, paint)
	if not _assert(
		float(bomb_weights.OFF_BALL_SCREEN) > float(balanced_weights.OFF_BALL_SCREEN)
		and float(paint_weights.POST) > float(balanced_weights.POST),
		"Bombs/paint coaching did not provide directional action-family preferences."
	):
		return false
	metrics["perimeter_rating_utilities"] = {
		"strong": strong.scores,
		"weak": weak.scores,
		"late_clock": late_clock.scores,
	}
	return true


func _foul_context() -> bool:
	var resolver = ResolverScript.new()
	resolver.configure(8243001)
	var handler = _agent("handler", "CHF", "PG", {"draw-foul": 70, "ball-handle": 70})
	var rim = CourtSpaceScript.rim(true)
	handler.position = rim + Vector2(-3.0 / 94.0, 0.0)
	var close_defender = _agent("close", "KYW", "C", {"block": 70})
	close_defender.position = handler.position + Vector2(1.0 / 94.0, 0.0)
	var open_defender = _agent("open", "KYW", "C", {"block": 70})
	open_defender.position = CourtSpaceScript.zone("TOP", true)
	var close_foul = resolver.resolve_drive_foul(handler, [close_defender], rim)
	var open_foul = resolver.resolve_drive_foul(handler, [open_defender], rim)
	if not _assert(
		float(close_foul.foul_probability) > float(open_foul.foul_probability)
		and float(open_foul.foul_probability) == 0.0,
		"Drive foul probability did not require close, rim-area contact context."
	):
		return false

	var shooter = _agent("shooter", "CHF", "SG", {
		"shot-3pt": 85, "draw-foul": 70, "close-shot": 70, "layup": 70,
	})
	shooter.position = CourtSpaceScript.zone("LEFT_CORNER", true)
	var open_shot_defender = _agent("far", "KYW", "SG", {"block": 60})
	open_shot_defender.position = shooter.position + Vector2(0.12, 0.0)
	var open_shot = resolver.resolve_shot(
		shooter, [open_shot_defender], rim, 3, "CHF", "", "drive_kick", null
	)
	if not _assert(
		float(open_shot.attempt.foul_probability) == 0.0,
		"An open corner three received a shooting-foul opportunity."
	):
		return false
	metrics["foul_context"] = {
		"close_drive_probability": close_foul.foul_probability,
		"open_drive_probability": open_foul.foul_probability,
		"open_corner_three_foul_probability": open_shot.attempt.foul_probability,
	}
	return true


func _spacing_targets() -> bool:
	for attacks_left in [true, false]:
		var top = CourtSpaceScript.slot_position("PG", attacks_left)
		var left_wing = CourtSpaceScript.slot_position("SF", attacks_left)
		var right_wing = CourtSpaceScript.slot_position("SG", attacks_left)
		var left_post = CourtSpaceScript.slot_position("C", attacks_left)
		var right_elbow = CourtSpaceScript.slot_position("PF", attacks_left)
		if not _assert(
			CourtSpaceScript.shot_zone(top, attacks_left) == "top_three"
			and CourtSpaceScript.shot_zone(left_wing, attacks_left).ends_with("wing_three")
			and CourtSpaceScript.shot_zone(right_wing, attacks_left).ends_with("wing_three")
			and left_post != right_elbow,
			"Canonical half-court spacing targets were not spatially distinct."
		):
			return false
	metrics["spacing"] = {
		"left_corner": CourtSpaceScript.zone("LEFT_CORNER", true),
		"right_corner": CourtSpaceScript.zone("RIGHT_CORNER", true),
		"left_wing": CourtSpaceScript.zone("LEFT_WING", true),
		"right_wing": CourtSpaceScript.zone("RIGHT_WING", true),
		"top": CourtSpaceScript.zone("TOP", true),
	}
	return true


func _agent(id: String, team: String, slot: String, attributes: Dictionary) -> RealTimePlayerAgent:
	var agent = AgentScript.new()
	agent.configure({
		"player_id": id,
		"player_name": id,
		"assigned_slot": slot,
		"stint_key": id,
		"season": 2025,
		"nba_team_code": team,
	}, team, 50, attributes, Vector2(0.5, 0.5))
	return agent


func _coaching(offense: String, pace: String):
	var state = preload("res://coaching/models/coaching_state.gd").new()
	state.set_offense(offense)
	state.set_pace(pace)
	return state


func _assert(condition: bool, message: String) -> bool:
	if condition:
		return true
	failure = message
	return false


func _finish(passed: bool, message: String) -> void:
	var status = "PASS" if passed else "FAIL"
	var output = "[%s] %s" % [status, message if not passed else "phase8e3 focused validation passed"]
	print(output)
	if log_file != null:
		log_file.store_line(output)
		for check in checks:
			log_file.store_line("CHECK " + check)
		log_file.store_line("METRICS " + JSON.stringify(metrics))
		log_file.flush()
		log_file.close()
	get_tree().quit(0 if passed else 1)
