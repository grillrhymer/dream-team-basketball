class_name RealTimeDecisionModel
extends RefCounted

const DEFENSE_PRESSURE_DISTANCE := 0.09
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")


func evaluate_offensive_advantage(handler, teammates: Array, defenders: Array, rim: Vector2, shot_clock_seconds: float, action_kind: String) -> Dictionary:
	var lane = _lane_clearance(handler.position, rim, defenders)
	var handler_gap = _nearest_defender_distance_feet(handler.position, defenders)
	var rim_gap = _nearest_defender_distance_feet(rim, defenders)
	var open_teammate = _best_open_teammate_score(teammates, defenders)
	var score = lane * 1.8 + clampf((handler_gap - 2.0) / 8.0, 0.0, 1.0) * 0.8
	score += clampf((rim_gap - 2.0) / 7.0, 0.0, 1.0) * 0.35
	score += open_teammate * 0.75
	match action_kind:
		"PICK_AND_ROLL", "DRIVE_AND_KICK": score += open_teammate * 0.20
		"POST": score += clampf((rim_gap - 1.5) / 6.0, 0.0, 1.0) * 0.30
	var level = "NONE"
	if score >= 1.35: level = "GREAT"
	elif score >= 0.95: level = "GOOD"
	elif score >= 0.55: level = "SMALL"
	return {"level": level, "score": score, "lane": lane, "handler_separation_feet": handler_gap, "rim_protection_feet": rim_gap, "open_teammate": open_teammate, "shot_clock_seconds": shot_clock_seconds, "clock_tier": _shot_clock_tier(shot_clock_seconds)}


func evaluate_shot_desirability(shooter, defenders: Array, rim: Vector2, shot_points: int, shot_clock_seconds: float, coaching) -> Dictionary:
	var distance = CourtSpaceScript.distance_feet(shooter.position, rim)
	var defender_gap = _nearest_defender_distance_feet(shooter.position, defenders)
	var openness = clampf((defender_gap - 2.0) / 8.0, 0.0, 1.0)
	var rating_key = "shot-3pt" if shot_points == 3 else ("layup" if distance <= 8.0 else "mid-range-shot")
	var rating = _rating(shooter, rating_key, 50)
	var quality = clampf(openness * 0.50 + clampf(rating / 100.0, 0.0, 1.0) * 0.35 + (0.20 if shot_points == 2 and distance <= 8.0 else 0.0), 0.0, 1.0)
	var desirable = quality >= (0.58 if shot_clock_seconds > 10.0 else 0.38)
	if _philosophy(coaching) == "bombs" and shot_points == 3: desirable = quality >= 0.38
	elif _philosophy(coaching) == "paint" and distance <= 8.0: desirable = quality >= 0.42
	return {"desirable": desirable, "quality": quality, "openness": openness, "defender_gap_feet": defender_gap, "rating": rating, "rating_key": rating_key, "clock_tier": _shot_clock_tier(shot_clock_seconds), "zone": CourtSpaceScript.shot_zone(shooter.position, _attacks_left_for_rim(shooter.position, rim))}


func build_unified_decision_context(handler, teammates: Array, defenders: Array, rim: Vector2, coaching, action_kind: String, shot_points: int = 2, shot_clock_seconds: float = 24.0) -> Dictionary:
	return {"handler_id": String(handler.player_id) if handler != null else "", "action_kind": action_kind, "shot_points": shot_points, "shot_clock_seconds": shot_clock_seconds, "clock_tier": _shot_clock_tier(shot_clock_seconds), "advantage": evaluate_offensive_advantage(handler, teammates, defenders, rim, shot_clock_seconds, action_kind), "shot": evaluate_shot_desirability(handler, defenders, rim, shot_points, shot_clock_seconds, coaching)}


func select_unified_decision(context: Dictionary, base_scores: Dictionary) -> Dictionary:
	var scores = base_scores.duplicate(true)
	var advantage: Dictionary = context.get("advantage", {})
	var shot: Dictionary = context.get("shot", {})
	var level = String(advantage.get("level", "NONE"))
	var clock_tier = String(context.get("clock_tier", "EARLY"))
	var late_clock = clock_tier in ["LATE", "VERY_LATE"]
	var quality = float(shot.get("quality", 0.0))
	var desirable = bool(shot.get("desirable", false))
	match level:
		"NONE":
			scores["RESET"] = float(scores.get("RESET", 0.0)) + (0.24 if not late_clock else 0.04)
			scores["KICK_OUT"] = float(scores.get("KICK_OUT", 0.0)) + (0.12 if not late_clock else 0.0)
			if not desirable and not late_clock:
				scores["SHOOT_DECISION_REQUESTED"] = float(scores.get("SHOOT_DECISION_REQUESTED", 0.0)) - 0.28
				scores["PULL_UP"] = float(scores.get("PULL_UP", 0.0)) - 0.22
		"SMALL":
			scores["RESET"] = float(scores.get("RESET", 0.0)) + (0.14 if not late_clock else 0.02)
			scores["KICK_OUT"] = float(scores.get("KICK_OUT", 0.0)) + (0.08 if not late_clock else 0.0)
			if not desirable and not late_clock:
				scores["SHOOT_DECISION_REQUESTED"] = float(scores.get("SHOOT_DECISION_REQUESTED", 0.0)) - 0.16
				scores["PULL_UP"] = float(scores.get("PULL_UP", 0.0)) - 0.12
		"GOOD":
			scores["SHOOT_DECISION_REQUESTED"] = float(scores.get("SHOOT_DECISION_REQUESTED", 0.0)) + quality * 0.10
			scores["DRIVE"] = float(scores.get("DRIVE", 0.0)) + 0.06
		"GREAT":
			scores["SHOOT_DECISION_REQUESTED"] = float(scores.get("SHOOT_DECISION_REQUESTED", 0.0)) + quality * 0.18
			scores["DRIVE"] = float(scores.get("DRIVE", 0.0)) + 0.12
			scores["RESET"] = float(scores.get("RESET", 0.0)) - 0.12
	scores["SHOOT_DECISION_REQUESTED"] = float(scores.get("SHOOT_DECISION_REQUESTED", 0.0)) + quality * 0.34
	if int(context.get("shot_points", 2)) == 2: scores["PULL_UP"] = float(scores.get("PULL_UP", 0.0)) + quality * 0.18
	var selected = _highest_score(scores, ["PASS_ROLLER", "KICK_OUT", "DRIVE", "PULL_UP", "SHOOT_DECISION_REQUESTED", "RESET"])
	var continuation_required = level in ["NONE", "SMALL"] and not desirable and not late_clock
	if continuation_required and selected in ["SHOOT_DECISION_REQUESTED", "PULL_UP"]: selected = _best_continuation(scores)
	return {"selected": selected, "scores": scores, "advantage": advantage.duplicate(true), "shot_desirability": shot.duplicate(true), "clock_tier": clock_tier, "continuation_required": continuation_required, "contract_version": "8E.6-unified-1"}


func action_family_weights_with_memory(handler, roster_agents: Array, coaching, recent_actions: Array[String], action_count: int) -> Dictionary:
	var weights = action_family_weights(handler, roster_agents, coaching)
	if recent_actions.size() > 0:
		var last_family = String(recent_actions.back())
		if weights.has(last_family): weights[last_family] = maxf(0.02, float(weights[last_family]) * 0.72)
	if action_count >= 2:
		for family in ["PICK_AND_ROLL", "POST", "ISOLATION"]:
			if weights.has(family): weights[family] = float(weights[family]) * 0.90
	return weights


func evaluate_handler(handler, teammates: Array, defenders: Array, rim: Vector2, coaching, action_kind: String, shot_points: int = 2, shot_clock_seconds: float = 24.0) -> Dictionary:
	var open_lane = _lane_clearance(handler.position, rim, defenders)
	var nearest_help = _nearest_defender_distance(rim, defenders)
	var context = build_unified_decision_context(handler, teammates, defenders, rim, coaching, action_kind, shot_points, shot_clock_seconds)
	var shot: Dictionary = context.get("shot", {})
	var scores := {"DRIVE": 0.22 + _rating(handler, "speed-with-ball", 50) * 0.003 + open_lane * 1.4 + (0.18 if _philosophy(coaching) == "paint" else 0.0), "PASS_ROLLER": _best_receiver_score(handler, teammates, defenders, "ROLL") + (0.12 if action_kind == "PICK_AND_ROLL" else 0.0), "KICK_OUT": _best_receiver_score(handler, teammates, defenders, "SPACER") + (0.16 if open_lane < 0.16 else 0.0), "SHOOT_DECISION_REQUESTED": 0.20, "PULL_UP": 0.10, "RESET": 0.28 + (0.10 if _values_ball(coaching) else 0.0)}
	var urgency = clampf((24.0 - shot_clock_seconds) / 24.0, 0.0, 1.0)
	scores["RESET"] -= urgency * 0.30
	scores["SHOOT_DECISION_REQUESTED"] += urgency * 0.18
	scores["PULL_UP"] += urgency * 0.10
	if shot_points == 2 and open_lane < 0.12: scores["PULL_UP"] += 0.16
	if shot_points == 3: scores["PULL_UP"] = -1.0
	if nearest_help < DEFENSE_PRESSURE_DISTANCE:
		scores["KICK_OUT"] += 0.18
		scores["PASS_ROLLER"] += 0.10
	if _philosophy(coaching) == "bombs":
		scores["KICK_OUT"] += 0.18
		if shot_points == 3: scores["SHOOT_DECISION_REQUESTED"] += 0.12
	elif _philosophy(coaching) == "paint": scores["DRIVE"] += 0.16
	if _pace(coaching) == "fast": scores["DRIVE"] += 0.08
	elif _pace(coaching) == "slow": scores["RESET"] += 0.08
	if _values_ball(coaching): scores["KICK_OUT"] -= 0.12
	if _featured_player(coaching) == handler.player_id:
		scores["DRIVE"] += 0.06
		scores["SHOOT_DECISION_REQUESTED"] += 0.04
	var contract = select_unified_decision(context, scores)
	return {"selected": contract.get("selected", "RESET"), "scores": contract.get("scores", {}), "reason": _decision_reason(String(contract.get("selected", "RESET")), open_lane, nearest_help), "open_lane": open_lane, "nearest_help": nearest_help, "shot_points": shot_points, "shot_rating": float(shot.get("rating", 50.0)), "shot_openness": float(shot.get("openness", 0.0)), "shot_desirable_guard": bool(shot.get("desirable", false)), "shot_desirability": shot.duplicate(true), "advantage": context.get("advantage", {}).duplicate(true), "decision_contract": contract.duplicate(true), "contract_version": contract.get("contract_version", "")}


func action_family_weights(handler, roster_agents: Array, coaching) -> Dictionary:
	var best_screen = 50.0; var best_post = 50.0; var best_shooter = 50.0
	for agent in roster_agents:
		if agent.player_id == handler.player_id: continue
		best_screen = maxf(best_screen, _rating(agent, "strength", 50)); best_post = maxf(best_post, _rating(agent, "post-control", 50)); best_shooter = maxf(best_shooter, _rating(agent, "shot-3pt", 50))
	var weights := {"PICK_AND_ROLL": 0.12 + best_screen * 0.002, "DRIVE": 0.10 + _rating(handler, "speed-with-ball", 50) * 0.002, "ISOLATION": 0.10 + _rating(handler, "ball-handle", 50) * 0.002, "OFF_BALL_SCREEN": 0.10 + best_shooter * 0.002, "POST": 0.10 + best_post * 0.002, "DRIVE_AND_KICK": 0.10 + _rating(handler, "pass-accuracy", 50) * 0.002}
	if _philosophy(coaching) == "bombs": weights["OFF_BALL_SCREEN"] += 0.08; weights["DRIVE_AND_KICK"] += 0.08
	elif _philosophy(coaching) == "paint": weights["DRIVE"] += 0.08; weights["POST"] += 0.08
	if _pace(coaching) == "fast": weights["DRIVE"] += 0.06; weights["DRIVE_AND_KICK"] += 0.04
	elif _pace(coaching) == "slow": weights["PICK_AND_ROLL"] += 0.05; weights["POST"] += 0.03
	return weights


func evaluate_action_options(handler, roster_agents: Array, coaching) -> Dictionary:
	var best_screener_score = -INF; var best_screener_id = ""; var best_post_id = ""; var best_post_score = -INF; var best_shooter_id = ""; var best_shooter_score = -INF
	for agent in roster_agents:
		var screen_score = _rating(agent, "strength", 50) * 0.45 + _rating(agent, "post-control", 50) * 0.25 + _rating(agent, "standing-dunk", 50) * 0.15 + _rating(agent, "offensive-rebound", 50) * 0.15
		var post_score = _rating(agent, "post-control", 50) * 0.55 + _rating(agent, "post-hook", 50) * 0.25 + _rating(agent, "close-shot", 50) * 0.20
		var shooter_score = _rating(agent, "shot-3pt", 50) * 0.7 + _rating(agent, "mid-range-shot", 50) * 0.3
		if agent.player_id != handler.player_id and screen_score > best_screener_score: best_screener_score = screen_score; best_screener_id = agent.player_id
		if post_score > best_post_score: best_post_score = post_score; best_post_id = agent.player_id
		if agent.player_id != handler.player_id and shooter_score > best_shooter_score: best_shooter_score = shooter_score; best_shooter_id = agent.player_id
	return {"handler_id": handler.player_id, "featured_handler_preference": _featured_player(coaching), "screener_id": best_screener_id, "post_id": best_post_id, "shooter_id": best_shooter_id, "screener_score": best_screener_score, "post_score": best_post_score, "shooter_score": best_shooter_score}


func choose_pass_target(passer, teammates: Array, defenders: Array, rim: Vector2, coaching, shot_clock_seconds: float, preferred_player_id: String = "", preferred_role: String = "") -> Dictionary:
	var scores := {}; var details := {}; var best_id = ""; var best_score = -INF
	for receiver in teammates:
		if receiver.player_id == passer.player_id: continue
		var pressure = _nearest_defender_distance(receiver.position, defenders); var distance = passer.position.distance_to(receiver.position); var clearance_feet := 8.0
		var lane_start = passer.position.lerp(receiver.position, 0.15); var lane_end = passer.position.lerp(receiver.position, 0.85)
		for defender in defenders: clearance_feet = minf(clearance_feet, CourtSpaceScript.distance_to_segment_feet(defender.position, lane_start, lane_end))
		var shot = evaluate_shot_desirability(receiver, defenders, rim, CourtSpaceScript.shot_value(receiver.position, rim.x < 0.5), shot_clock_seconds, coaching)
		var lane_penalty = (1.0 - clampf(clearance_feet / 4.0, 0.0, 1.0)) * 0.35
		var score = 0.20 + _rating(passer, "pass-accuracy", 50) * 0.003 + _rating(receiver, "hands", 50) * 0.0015 + clampf((pressure - 0.035) * 1.8, 0.0, 0.28) - maxf(0.0, distance - 0.30) * 0.35 + float(shot.get("quality", 0.0)) * 0.35 - lane_penalty
		if receiver.player_id == preferred_player_id: score += 0.10
		if receiver.role == preferred_role: score += 0.08
		scores[receiver.player_id] = score; details[receiver.player_id] = {"lane_clearance_feet": clearance_feet, "lane_penalty": lane_penalty, "shot_quality": shot.get("quality", 0.0), "shot_zone": shot.get("zone", ""), "defender_gap_feet": shot.get("defender_gap_feet", 0.0), "shot_rating": shot.get("rating", 50.0)}
		if score > best_score: best_id = receiver.player_id; best_score = score
	var selected = _find_agent(teammates, best_id); var selected_position = selected.position if selected != null else passer.position
	return {"receiver_id": best_id, "scores": scores, "details": details, "reason": "receiver=%s openness=%.3f distance=%.3f" % [best_id, _nearest_defender_distance(selected_position, defenders), passer.position.distance_to(selected_position)]}


func _best_receiver_score(handler, teammates: Array, defenders: Array, role_filter: String) -> float:
	var best = 0.0
	for receiver in teammates:
		if receiver.player_id == handler.player_id or receiver.role != role_filter: continue
		var pressure = _nearest_defender_distance(receiver.position, defenders); var distance = handler.position.distance_to(receiver.position); var passing = _rating(handler, "pass-accuracy", 50) * 0.003
		best = maxf(best, 0.18 + passing + clampf((pressure - 0.035) * 1.6, 0.0, 0.18) - maxf(0.0, distance - 0.35) * 0.20)
	return best


func _lane_clearance(start: Vector2, target: Vector2, defenders: Array) -> float:
	var clearance = 0.25; var lane = target - start; var length_squared = lane.length_squared()
	if length_squared <= 0.0001: return 0.0
	for defender in defenders:
		var along = clampf((defender.position - start).dot(lane) / length_squared, 0.0, 1.0); var nearest = start + lane * along; clearance = minf(clearance, defender.position.distance_to(nearest))
	return clampf(clearance, 0.0, 0.25)


func _nearest_defender_distance(target: Vector2, defenders: Array) -> float:
	var nearest = 1.0
	for defender in defenders: nearest = minf(nearest, defender.position.distance_to(target))
	return nearest


func _nearest_defender_distance_feet(target: Vector2, defenders: Array) -> float:
	var nearest = 40.0
	for defender in defenders: nearest = minf(nearest, CourtSpaceScript.distance_feet(target, defender.position))
	return nearest


func _rating(agent, key: String, fallback: int) -> float:
	if agent == null or not agent.has_method("get_attribute"): return float(fallback)
	return float(agent.get_attribute(key, fallback))


func _highest_score(scores: Dictionary, order: Array) -> String:
	var best_name = String(order[0]); var best_value = float(scores.get(best_name, -INF))
	for index in range(1, order.size()):
		var candidate = String(order[index]); var value = float(scores.get(candidate, -INF))
		if value > best_value: best_name = candidate; best_value = value
	return best_name


func _best_continuation(scores: Dictionary) -> String:
	return _highest_score(scores, ["KICK_OUT", "PASS_ROLLER", "RESET", "DRIVE"])


func _find_agent(agents: Array, player_id: String):
	for agent in agents:
		if agent.player_id == player_id: return agent
	return null


func _philosophy(coaching) -> String: return String(coaching.offensive_philosophy) if coaching != null else "balanced"
func _pace(coaching) -> String: return String(coaching.pace) if coaching != null else "normal"
func _values_ball(coaching) -> bool: return bool(coaching.value_ball) if coaching != null else false
func _featured_player(coaching) -> String: return String(coaching.featured_player_id) if coaching != null else ""
func _decision_reason(decision: String, open_lane: float, nearest_help: float) -> String: return "%s selected: lane_clearance=%.3f, nearest_help=%.3f" % [decision, open_lane, nearest_help]
func _shot_clock_tier(shot_clock_seconds: float) -> String:
	if shot_clock_seconds <= 5.0: return "VERY_LATE"
	if shot_clock_seconds <= 9.0: return "LATE"
	if shot_clock_seconds <= 16.0: return "MIDDLE"
	return "EARLY"
func _attacks_left_for_rim(shooter_position: Vector2, rim: Vector2) -> bool: return rim.x < shooter_position.x
func _best_open_teammate_score(teammates: Array, defenders: Array) -> float:
	var best = 0.0
	for teammate in teammates: best = maxf(best, clampf((_nearest_defender_distance_feet(teammate.position, defenders) - 2.0) / 8.0, 0.0, 1.0))
	return best
