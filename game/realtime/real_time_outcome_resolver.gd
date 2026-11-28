class_name RealTimeOutcomeResolver
extends RefCounted

const RandomScript = preload("res://game/simulation/simulation_random.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")

var random = RandomScript.new()


func configure(seed: int) -> void:
	random.configure(seed)


func draw_count() -> int:
	return random.draw_count


func resolve_shot(
	shooter,
	defenders: Array,
	rim: Vector2,
	points: int,
	team_code: String,
	assister_id: String,
	creation: String,
	coaching
) -> Dictionary:
	var distance = _distance_feet(shooter.position, rim)
	var shot_type = "three" if points == 3 else ("rim" if distance <= 8.0 else "midrange")
	var rating_key = "shot-3pt" if shot_type == "three" else (
		"close-shot" if shot_type == "rim" else "mid-range-shot"
	)
	if shot_type == "rim":
		rating_key = "layup" if _rating(shooter, "layup", -1) >= _rating(shooter, "close-shot", 50) else "close-shot"
	var rating = _rating(shooter, rating_key, 50)
	var defender = _nearest_agent(shooter.position, defenders)
	var defender_distance = _distance_feet(
		shooter.position,
		defender.position if defender != null else shooter.position + Vector2(1.0, 1.0)
	)
	var contest = clampf((8.0 - defender_distance) / 8.0, 0.0, 1.0)
	var coaching_bonus = 0.0
	if coaching != null:
		if shot_type == "three" and coaching.offensive_philosophy == "bombs":
			coaching_bonus += 0.035
		elif shot_type == "rim" and coaching.offensive_philosophy == "paint":
			coaching_bonus += 0.035
		if coaching.value_ball:
			coaching_bonus -= 0.02
	var distance_penalty = maxf(0.0, distance - (8.0 if shot_type == "rim" else 18.0)) * 0.004
	var make_probability = clampf(
		0.27 + float(rating) * 0.004 + coaching_bonus - contest * 0.20 - distance_penalty,
		0.04,
		0.84
	)
	var foul_probability = 0.0
	if defender != null and defender_distance <= 7.0:
		if shot_type == "rim":
			foul_probability = clampf(
				0.018 + float(_rating(shooter, "draw-foul", 50)) * 0.0007
					+ clampf((5.5 - defender_distance) / 5.5, 0.0, 1.0) * 0.055,
				0.0,
				0.12
			)
		elif shot_type == "midrange" and defender_distance <= 4.5:
			foul_probability = clampf(
				0.004 + float(_rating(shooter, "draw-foul", 50)) * 0.0002
					+ clampf((3.5 - defender_distance) / 3.5, 0.0, 1.0) * 0.025,
				0.0,
				0.025
			)
		elif shot_type == "three" and defender_distance <= 2.5:
			foul_probability = clampf(
				0.008 + float(_rating(shooter, "draw-foul", 50)) * 0.0003,
				0.0,
				0.035
			)
	var foul_roll = random.value() if foul_probability > 0.0 else -1.0
	var fouled = foul_roll >= 0.0 and foul_roll < foul_probability
	var block_probability = 0.0
	if not fouled and defender != null and distance <= 13.0 and defender_distance <= 6.0:
		block_probability = clampf(
			0.015 + float(_rating(defender, "block", 50) - 50) * 0.001
				+ maxf(0.0, 6.0 - defender_distance) * 0.012,
			0.0,
			0.20
		)
	var block_roll = random.value() if block_probability > 0.0 else -1.0
	var blocked = block_roll >= 0.0 and block_roll < block_probability
	var make_roll = random.value()
	var made = not blocked and make_roll < make_probability
	var result := {
		"kind": "shot",
		"team_code": team_code,
		"shooter_id": shooter.player_id,
		"assister_id": assister_id,
		"shot_type": shot_type,
		"points": points,
		"made": made,
		"blocker_id": String(defender.player_id) if blocked else "",
		"fouled": fouled,
		"fouler_id": String(defender.player_id) if fouled else "",
		"creation": creation,
		"attempt": {
			"shot_family": shot_type,
			"shot_value": points,
			"shot_distance_feet": distance,
			"shooter_rating": rating,
			"rating_key": rating_key,
			"nearest_defender_id": String(defender.player_id) if defender != null else "",
			"defender_distance_feet": defender_distance if defender != null else -1.0,
			"contest": contest,
			"make_probability": make_probability,
			"make_roll": make_roll,
			"block_probability": block_probability,
			"block_roll": block_roll,
			"foul_probability": foul_probability,
			"foul_roll": foul_roll,
			"made": made,
			"blocked": blocked,
			"fouled": fouled,
		},
	}
	return result


func resolve_pass(passer, receiver, defenders: Array) -> Dictionary:
	var clearance = 1.0
	var lane_distance = _distance_feet(passer.position, receiver.position)
	var interceptor = null
	for defender in defenders:
		var distance = _distance_to_segment(defender.position, passer.position, receiver.position)
		if distance < clearance:
			clearance = distance
			interceptor = defender
	var accuracy = _rating(passer, "pass-accuracy", 50)
	var hands = _rating(receiver, "hands", 50)
	var interception_probability = 0.008 + float(70 - accuracy) * 0.001
	if interceptor != null:
		interception_probability += maxf(0.0, 0.045 - clearance) * 1.7
	interception_probability = clampf(interception_probability, 0.005, 0.22)
	var interception_roll = random.value()
	var intercepted = interceptor != null and interception_roll < interception_probability
	var fumble_probability = clampf(float(48 - hands) * 0.0015, 0.0, 0.06)
	var fumble_roll = random.value() if not intercepted and fumble_probability > 0.0 else -1.0
	var fumbled = fumble_roll >= 0.0 and fumble_roll < fumble_probability
	return {
		"turnover": intercepted or fumbled,
		"stealer_id": String(interceptor.player_id) if intercepted else "",
		"interceptor_id": String(interceptor.player_id) if intercepted else "",
		"passer_id": passer.player_id,
		"receiver_id": receiver.player_id,
		"interception_probability": interception_probability,
		"interception_roll": interception_roll,
		"fumble_probability": fumble_probability,
		"fumble_roll": fumble_roll,
		"pass_accuracy": accuracy,
		"receiver_hands": hands,
		"clearance_feet": clearance,
		"pass_distance_feet": lane_distance,
		"turnover_type": "interception" if intercepted else ("bad_pass" if fumbled else ""),
	}


func resolve_handle_turnover(handler, defenders: Array) -> Dictionary:
	var defender = _nearest_agent(handler.position, defenders)
	var pressure = 0.0
	if defender != null:
		var distance = _distance_feet(handler.position, defender.position)
		pressure = clampf((5.0 - distance) / 5.0, 0.0, 1.0)
	var probability = clampf(
		0.006 + float(65 - _rating(handler, "ball-handle", 50)) * 0.001 + pressure * 0.075,
		0.002,
		0.12
	)
	var roll = random.value()
	var turnover = roll < probability
	return {
		"turnover": turnover,
		"handler_id": handler.player_id,
		"stealer_id": String(defender.player_id) if turnover and pressure > 0.0 else "",
		"turnover_type": "live_ball",
		"turnover_probability": probability,
		"turnover_roll": roll,
		"ball_handle": _rating(handler, "ball-handle", 50),
		"defender_distance_feet": 5.0 * (1.0 - pressure) if defender != null else -1.0,
	}


func resolve_drive_foul(handler, defenders: Array, rim: Vector2) -> Dictionary:
	var defender = _nearest_agent(handler.position, defenders)
	var distance = _distance_feet(
		handler.position,
		defender.position if defender != null else handler.position + Vector2(1.0, 1.0)
	)
	var probability = 0.0
	var rim_distance = _distance_feet(handler.position, rim)
	if defender != null and distance <= 3.5 and rim_distance <= 18.0:
		probability = clampf(
			0.008 + float(_rating(handler, "draw-foul", 50)) * 0.0007
				+ clampf((3.5 - distance) / 3.5, 0.0, 1.0) * 0.050
				+ clampf((18.0 - rim_distance) / 18.0, 0.0, 1.0) * 0.030,
			0.0,
			0.12
		)
	var roll = random.value() if probability > 0.0 else -1.0
	var foul = roll >= 0.0 and roll < probability
	var toward_rim = (rim - handler.position).normalized()
	var defender_is_set = defender != null \
		and (defender.position - handler.position).dot(toward_rim) > 0.0 \
		and distance <= 2.0
	var charge_probability = 0.0
	var charge_roll = -1.0
	if foul and defender_is_set:
		charge_probability = 0.18
		charge_roll = random.value()
	var offensive_foul = charge_roll >= 0.0 and charge_roll < charge_probability
	return {
		"foul": foul,
		"offensive_foul": offensive_foul,
		"fouling_player_id": String(handler.player_id) if offensive_foul else (
			String(defender.player_id) if foul and defender != null else ""
		),
		"fouled_player_id": String(defender.player_id) if offensive_foul and defender != null else handler.player_id,
		"foul_probability": probability,
		"foul_roll": roll,
		"charge_probability": charge_probability,
		"charge_roll": charge_roll,
		"defender_distance_feet": distance,
		"draw_foul": _rating(handler, "draw-foul", 50),
	}


func resolve_rebound(candidates: Array[Dictionary], offense_team_code: String) -> Dictionary:
	if candidates.is_empty():
		return {}
	var weights: Array[float] = []
	for candidate in candidates:
		var rating_name = "offensive-rebound" if candidate.team_code == offense_team_code \
			else "defensive-rebound"
		var rating = _rating(candidate.agent, rating_name, 50)
		var distance_factor = clampf(1.0 - float(candidate.distance_feet) / 32.0, 0.08, 1.0)
		var position_bonus = 1.15 if String(candidate.agent.role) in ["CRASHER", "BOX_OUT_READY"] else 1.0
		weights.append(maxf(0.05, float(rating) * distance_factor * position_bonus))
	var selected_index = random.weighted_index(weights)
	var selected: Dictionary = candidates[selected_index]
	var player = selected.agent
	return {
		"player_id": player.player_id,
		"team_code": player.team_code,
		"distance_feet": selected.distance_feet,
		"weight": weights[selected_index],
		"candidates": candidates.size(),
	}


func resolve_free_throw(shooter) -> Dictionary:
	var rating = _rating(shooter, "free-throw", 50)
	var probability = clampf(0.45 + float(rating) * 0.005, 0.40, 0.98)
	var roll = random.value()
	return {
		"made": roll < probability,
		"probability": probability,
		"roll": roll,
		"rating": rating,
		"shooter_id": shooter.player_id,
	}


func _nearest_agent(position: Vector2, candidates: Array):
	var result = null
	var nearest = INF
	for candidate in candidates:
		var distance = _distance_feet(position, candidate.position)
		if distance < nearest:
			nearest = distance
			result = candidate
	return result


func _distance_feet(a: Vector2, b: Vector2) -> float:
	var delta = a - b
	return Vector2(delta.x * 94.0, delta.y * 50.0).length()


func _distance_to_segment(point: Vector2, start: Vector2, finish: Vector2) -> float:
	return CourtSpaceScript.distance_to_segment_feet(point, start, finish)


func _rating(agent, key: String, fallback: int) -> int:
	return agent.get_attribute(key, fallback) if agent != null else fallback
