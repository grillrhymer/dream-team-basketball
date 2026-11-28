class_name PossessionResolver
extends RefCounted

const PlayerSelectorScript = preload("res://game/simulation/player_selector.gd")
var selector = PlayerSelectorScript.new()


func set_repository(repo) -> void:
	selector.set_repository(repo)


func propose(context, random, putback: Dictionary = {}) -> Dictionary:
	var offense_players = context.offensive_profiles()
	var defense_players = context.defensive_profiles()
	if offense_players.size() != 5 or defense_players.size() != 5:
		return {"accepted": false, "error": "Simulation requires five active players per team."}
	var pace = String(context.offense.coaching.pace) if context.offense.coaching != null else "normal"
	var seconds = _possession_seconds(pace, random)
	if not putback.is_empty():
		seconds = random.range_float(2.0, 4.0)
		var shooter = _profile_by_id(offense_players, String(putback.get("player_id", "")))
		if shooter.is_empty():
			return {"accepted": false, "error": "Putback shooter is not active."}
		return _resolve_shot(context, random, shooter, shooter, "rim", "putback", seconds, offense_players, defense_players, "", 0.0)

	var handler = _select_handler(context, offense_players, random)
	var defender = _matchup(context, defense_players, String(handler.slot))
	if handler.is_empty() or defender.is_empty():
		return {"accepted": false, "error": "Could not select an active ball handler and defender."}

	var defense_coaching = context.defense.coaching
	var focus_id = String(defense_coaching.defensive_focus_player_id) if defense_coaching != null else ""
	var offense_coaching = context.offense.coaching
	var care = offense_coaching != null and offense_coaching.value_ball
	var turnover_chance = clampf(
		0.15 + (float(defender.steal) - float(handler.ball_handle)) * 0.0012
		+ random.range_float(-0.01, 0.01)
		+ (0.02 if focus_id == String(handler.id) else 0.0)
		+ (0.008 if defense_coaching != null and defense_coaching.defensive_emphasis == "perim" else 0.0)
		- (0.035 if care else 0.0),
		0.06,
		0.22
	)
	if random.value() < turnover_chance:
		var steal = random.value() < 0.55
		return {
			"accepted": true,
			"kind": "turnover",
			"seconds": seconds,
			"handler_id": handler.id,
			"stealer_id": defender.id if steal else "",
			"team_code": context.offense.team_code,
			"defense_team_code": context.defense.team_code,
		}

	var creation = _select_creation(context, handler, offense_players, random)
	var look = _resolve_look(context, handler, creation, offense_players, random)
	var shooter: Dictionary = look.shooter
	if shooter.is_empty():
		return {"accepted": false, "error": "Offensive creation did not produce an active shooter."}
	var shot_type = String(look.shot_type)
	if shot_type.is_empty():
		shot_type = _select_iso_shot(context, shooter, defender, random)
	return _resolve_shot(
		context,
		random,
		handler,
		shooter,
		shot_type,
		creation,
		seconds,
		offense_players,
		defense_players,
		String(look.get("assister_id", "")),
		float(look.get("assist_probability", 0.8))
	)


func _resolve_shot(
	context,
	random,
	handler: Dictionary,
	shooter: Dictionary,
	shot_type: String,
	creation: String,
	seconds: float,
	offense_players: Array[Dictionary],
	defense_players: Array[Dictionary],
	proposed_assister: String = "",
	assist_probability: float = 0.8
) -> Dictionary:
	var defense_coaching = context.defense.coaching
	var offense_coaching = context.offense.coaching
	var shooter_defender = _matchup(context, defense_players, String(shooter.slot))
	var rim_protector = _rim_protector(defense_players)
	var fouling_defender = rim_protector if shot_type == "rim" else shooter_defender
	var points = 3 if shot_type == "three" else 2
	if String(shooter.id) == String(handler.id) and shot_type == "rim" and creation in ["drive", "pnr"]:
		var charge_chance = clampf(
			0.035 + (float(fouling_defender.interior_defense) - float(handler.ball_handle)) * 0.0004,
			0.01,
			0.07
		)
		if random.value() < charge_chance:
			return {
				"accepted": true,
				"kind": "offensive_foul",
				"seconds": seconds,
				"team_code": context.offense.team_code,
				"fouler_id": handler.id,
				"defender_id": fouling_defender.id,
				"foul_family": "charge",
			}
	var foul_chance = (0.085 if shot_type == "rim" else 0.035) \
		+ (float(shooter.draw_foul) - 70.0) * 0.0006 \
		- (0.01 if offense_coaching != null and offense_coaching.value_ball else 0.0)
	if random.value() < clampf(foul_chance, 0.005, 0.18):
		return {
			"accepted": true,
			"kind": "shooting_foul",
			"seconds": seconds,
			"team_code": context.offense.team_code,
			"fouling_team_code": context.defense.team_code,
			"shooter_id": shooter.id,
			"fouler_id": fouling_defender.id,
			"free_throws": points,
			"shot_type": shot_type,
			"creation": creation,
		}

	var make_probability = _make_probability(context, random, shooter, shooter_defender, rim_protector, shot_type)
	var made = random.value() < make_probability
	var blocked_by = ""
	if not made and shot_type == "rim":
		var defense_emphasis = String(defense_coaching.defensive_emphasis) if defense_coaching != null else "balanced"
		var block_chance = clampf(
			float(rim_protector.block) * 0.00095 * (1.3 if defense_emphasis == "prop" else 1.0),
			0.01,
			0.10
		)
		if random.value() < block_chance:
			blocked_by = String(rim_protector.id)

	var assister_id = ""
	if made:
		if not proposed_assister.is_empty() and proposed_assister != String(shooter.id) and random.value() < assist_probability:
			assister_id = proposed_assister
		elif proposed_assister.is_empty() and random.value() < assist_probability:
			var passer = selector.best_player(offense_players, "pass", String(shooter.id))
			if not passer.is_empty():
				assister_id = String(passer.id)

	var and_one = made and shot_type != "three" and random.value() < (0.1 if shot_type == "rim" else 0.04)
	if and_one:
		var made_foul = {
			"accepted": true,
			"kind": "and_one",
			"seconds": seconds,
			"team_code": context.offense.team_code,
			"fouling_team_code": context.defense.team_code,
			"shooter_id": shooter.id,
			"fouler_id": fouling_defender.id,
			"points": points,
			"shot_type": shot_type,
			"assister_id": assister_id,
			"creation": creation,
			"made": true,
		}
		return made_foul

	var rebound = {}
	var loose_foul = false
	var loose_foul_family = ""
	var loose_fouler_id = ""
	var loose_foul_team = ""
	if not made:
		if random.value() < 0.035:
			loose_foul = true
			if random.value() < 0.55:
				loose_foul_family = "loose-defensive"
				loose_foul_team = context.defense.team_code
				loose_fouler_id = String(_matchup(context, defense_players, String(shooter.slot)).id)
			else:
				loose_foul_family = "loose-offensive"
				loose_foul_team = context.offense.team_code
				loose_fouler_id = String(selector.best_player(offense_players, "offensive_rebound").id)
		var offensive_best = selector.best_player(offense_players, "offensive_rebound")
		var defensive_best = selector.best_player(defense_players, "defensive_rebound")
		if offensive_best.is_empty() or defensive_best.is_empty():
			return {"accepted": false, "error": "Could not select rebound candidates."}
		var offense_coach_crash = offense_coaching != null and offense_coaching.crash_glass
		var defense_emphasis = String(defense_coaching.defensive_emphasis) if defense_coaching != null else "balanced"
		var offensive_rebound_chance = clampf(
			0.27
			+ (float(offensive_best.offensive_rebound) - float(defensive_best.defensive_rebound)) * 0.0022
			+ (0.07 if offense_coach_crash else 0.0)
			- (0.02 if defense_emphasis == "prop" else 0.0),
			0.12,
			0.45
		)
		var is_offensive = loose_foul_family == "loose-defensive" or (loose_foul_family.is_empty() and random.value() < offensive_rebound_chance)
		var rebounder = _select_rebounder(
			offense_players if is_offensive else defense_players,
			"offensive_rebound" if is_offensive else "defensive_rebound",
			random
		)
		if loose_foul_family != "loose-offensive":
			rebound = {
				"rebounder_id": String(rebounder.id),
				"team_code": context.offense.team_code if is_offensive else context.defense.team_code,
				"offensive": is_offensive,
			}

	return {
		"accepted": true,
		"kind": "shot",
		"seconds": seconds,
		"team_code": context.offense.team_code,
		"shooter_id": shooter.id,
		"shot_type": shot_type,
		"points": points,
		"made": made,
		"assister_id": assister_id,
		"defender_id": shooter_defender.id,
		"blocker_id": blocked_by,
		"creation": creation,
		"rebound": rebound,
		"loose_foul": loose_foul,
		"loose_foul_family": loose_foul_family,
		"loose_fouler_id": loose_fouler_id,
		"loose_foul_team": loose_foul_team,
	}


func _make_probability(
	context,
	random,
	shooter: Dictionary,
	defender: Dictionary,
	rim_protector: Dictionary,
	shot_type: String
) -> float:
	var offense_coaching = context.offense.coaching
	var defense_coaching = context.defense.coaching
	var offense_emphasis = String(offense_coaching.offensive_philosophy) if offense_coaching != null else "balanced"
	var defense_emphasis = String(defense_coaching.defensive_emphasis) if defense_coaching != null else "balanced"
	var scheme = String(defense_coaching.defensive_scheme) if defense_coaching != null else "man"
	var shooter_slot = _slot_index(String(shooter.slot))
	var defender_slot = _slot_index(String(defender.slot))
	var size_gap = shooter_slot - defender_slot
	var probability = 0.0
	match shot_type:
		"three":
			probability = 0.115 + float(shooter.three) * 0.0032 \
				- clampf((float(defender.perimeter_defense) - 76.0) * 0.0013, -0.02, 0.04) \
				+ random.range_float(-0.015, 0.015)
			if defense_emphasis == "perim":
				probability -= 0.02
			elif defense_emphasis == "prop":
				probability += 0.015
			if scheme == "zone23":
				probability += 0.01
			if size_gap <= -2:
				probability += 0.01
		"rim":
			var rim_contest = clampf(
				float(rim_protector.block) * 0.0006 + float(rim_protector.interior_defense) * 0.0004,
				0.0,
				0.13
			)
			var base = 0.325 + float(shooter.dunk) * 0.0034 if float(shooter.dunk) > 82.0 else 0.30 + float(shooter.layup) * 0.0034
			probability = base - rim_contest + random.range_float(-0.015, 0.015)
			if defense_emphasis == "prop":
				probability -= 0.02
			elif defense_emphasis == "perim":
				probability += 0.01
			if scheme == "zone23":
				probability -= 0.015
			if size_gap >= 2:
				probability += 0.02
		"post":
			probability = 0.065 + float(shooter.close) * 0.0042 \
				- clampf((float(defender.interior_defense) - 74.0) * 0.0012, -0.02, 0.035)
			if defense_emphasis == "prop":
				probability -= 0.015
			if scheme == "zone23":
				probability -= 0.01
			if size_gap >= 2:
				probability += 0.02
		_:
			probability = 0.065 + float(shooter.mid) * 0.004 \
				- clampf((float(defender.perimeter_defense) - 76.0) * 0.001, -0.02, 0.03)
			if defense_emphasis == "perim":
				probability -= 0.01
	if offense_emphasis == "bombs" and shot_type == "three":
		probability += 0.005
	if offense_emphasis == "paint" and shot_type in ["rim", "post"]:
		probability += 0.005
	if defense_coaching != null and defense_coaching.defensive_focus_player_id == String(shooter.id):
		probability -= 0.015
	probability += 0.02 if offense_coaching != null and offense_coaching.hype_left > 0 else 0.0
	return clampf(probability, 0.05, 0.8)


func _select_handler(context, players: Array[Dictionary], random) -> Dictionary:
	var weights: Array[float] = []
	var offense_coaching = context.offense.coaching
	var defense_coaching = context.defense.coaching
	for player in players:
		var usage = (
			float(player.stats.points) + float(player.stats.assists) * 2.5
		) / maxf(float(player.stats.minutes), 10.0)
		var fouls = int(context.offense.player_fouls.get(String(player.id), 0))
		if fouls >= 4:
			usage *= 0.75
		if offense_coaching != null and offense_coaching.featured_player_id == String(player.id):
			usage *= 1.9
		if defense_coaching != null and defense_coaching.defensive_focus_player_id == String(player.id):
			usage *= 0.55
		elif defense_coaching != null and not defense_coaching.defensive_focus_player_id.is_empty():
			usage *= 1.12
		weights.append(maxf(usage, 0.05))
	return selector.select_weighted(players, weights, random)


func _select_creation(context, handler: Dictionary, players: Array[Dictionary], random) -> String:
	var post_player = _best_post(players)
	var shooter = selector.best_player(players, "three", String(handler.id))
	var has_rim = not post_player.is_empty() and float(post_player.dunk) > 68.0
	var offense_coaching = context.offense.coaching
	var defense_coaching = context.defense.coaching
	var offense_style = String(offense_coaching.offensive_philosophy) if offense_coaching != null else "balanced"
	var defense_style = String(defense_coaching.defensive_emphasis) if defense_coaching != null else "balanced"
	var handler_usage = (float(handler.stats.points) + float(handler.stats.assists) * 2.5) / maxf(float(handler.stats.minutes), 10.0)
	var weights: Array[float] = [
		((float(handler.ball_handle) + float(handler.pass)) / 200.0) * (1.3 if has_rim else 0.7) + 0.1,
		clampf((float(post_player.get("close", 58.0)) - 58.0) / 40.0, 0.08, 0.85) if not post_player.is_empty() else 0.04,
		clampf((float(shooter.get("three", 58.0)) - 58.0) / 40.0, 0.08, 0.95) if not shooter.is_empty() else 0.04,
		(float(handler.ball_handle) + float(handler.layup)) / 230.0 + 0.1,
		0.22 + handler_usage * 0.3 + (0.35 if context.game.game_clock_seconds <= 100.0 and abs(context.margin_for_offense()) <= 8 else 0.0),
	]
	if offense_style == "bombs":
		weights[0] *= 1.25
		weights[1] *= 0.55
		weights[2] *= 1.5
	elif offense_style == "paint":
		weights[0] *= 1.3
		weights[1] *= 1.6
		weights[2] *= 0.6
	if defense_style == "prop":
		weights[2] *= 1.2
	elif defense_style == "perim":
		weights[1] *= 1.15
	if defense_coaching != null:
		if defense_coaching.defensive_scheme == "zone23":
			weights[2] *= 1.35
			weights[1] *= 0.55
		elif defense_coaching.defensive_scheme == "switch":
			weights[4] *= 1.2
	var options = ["pnr", "post", "screen", "drive", "iso"]
	return options[random.weighted_index(weights)]


func _resolve_look(context, handler: Dictionary, creation: String, players: Array[Dictionary], random) -> Dictionary:
	var offense = context.offense.coaching
	var philosophy = String(offense.offensive_philosophy) if offense != null else "balanced"
	var defense = context.defense.coaching
	var defense_emphasis = String(defense.defensive_emphasis) if defense != null else "balanced"
	var big = _best_post(players)
	var best_shooter = selector.best_player(players, "three", String(handler.id))
	var best_passer = selector.best_player(players, "pass", String(handler.id))
	var shooter = handler
	var shot_type = "mid"
	var assister = ""
	var assist_probability = 0.15
	match creation:
		"pnr":
			if not big.is_empty() and String(big.id) != String(handler.id) and random.value() < 0.45:
				shooter = big
				shot_type = "rim" if random.value() < 0.8 else "mid"
				assister = String(handler.id)
				assist_probability = 0.8
			else:
				shooter = handler
				var p_three = 0.32 if philosophy == "paint" else 0.58 if philosophy == "bombs" else 0.45
				if defense_emphasis == "prop":
					p_three += 0.06
				shot_type = _rim_mid_or_three(random, p_three, 0.40)
				assist_probability = 0.25
		"post":
			shooter = big if not big.is_empty() else handler
			shot_type = "post" if random.value() < 0.75 else "rim"
			assister = String(handler.id) if String(shooter.id) != String(handler.id) else String(best_passer.get("id", ""))
			assist_probability = 0.45
		"screen":
			shooter = best_shooter if not best_shooter.is_empty() else handler
			var three_probability = 0.80 if philosophy == "bombs" else 0.50 if philosophy == "paint" else 0.65
			shot_type = "three" if float(shooter.three) >= 74.0 and random.value() < three_probability else "mid"
			assister = String(handler.id) if String(shooter.id) != String(handler.id) else String(best_passer.get("id", ""))
			assist_probability = 0.8
		"drive":
			var kick_probability = 0.45 if philosophy == "bombs" else 0.28 if philosophy == "paint" else 0.35
			if random.value() < kick_probability and not best_shooter.is_empty():
				shooter = best_shooter
				var kick_three = 0.68 if philosophy == "bombs" else 0.42 if philosophy == "paint" else 0.55
				shot_type = "three" if random.value() < kick_three else "mid"
				assister = String(handler.id)
				assist_probability = 1.0
			else:
				shooter = handler
				shot_type = "rim" if random.value() < (0.85 if philosophy == "paint" else 0.68 if philosophy == "bombs" else 0.75) else "mid"
				assist_probability = 0.2
		_:
			shooter = handler
			shot_type = ""
			if not best_passer.is_empty() and random.value() < 0.15:
				assister = String(best_passer.id)
	return {"shooter": shooter, "shot_type": shot_type, "assister_id": assister, "assist_probability": assist_probability}


func _select_iso_shot(context, shooter: Dictionary, defender: Dictionary, random) -> String:
	var offense = context.offense.coaching
	var defense = context.defense.coaching
	var philosophy = String(offense.offensive_philosophy) if offense != null else "balanced"
	var defense_style = String(defense.defensive_emphasis) if defense != null else "balanced"
	var three_weight = clampf((float(shooter.three) - 58.0) / 70.0, 0.03, 0.55) - clampf((float(defender.perimeter_defense) - 78.0) * 0.0012, -0.02, 0.035)
	var rim_weight = 0.34 + float(shooter.dunk) * 0.002 if String(shooter.slot) in ["C", "PF"] else 0.22 + float(shooter.layup) * 0.0012
	var post_weight = 0.16 if String(shooter.slot) in ["C", "PF"] and float(shooter.close) > 72.0 else 0.03
	var mid_weight = 0.20
	if philosophy == "bombs":
		three_weight *= 1.8
		rim_weight *= 0.75
	elif philosophy == "paint":
		three_weight *= 0.55
		rim_weight *= 1.7
		post_weight *= 1.5
	if defense_style == "prop":
		three_weight *= 1.25
	elif defense_style == "perim":
		rim_weight *= 1.2
		post_weight *= 1.1
	var total = three_weight + rim_weight + post_weight + mid_weight
	var roll = random.value() * total
	if roll < three_weight:
		return "three"
	roll -= three_weight
	if roll < rim_weight:
		return "rim"
	roll -= rim_weight
	return "post" if roll < post_weight else "mid"


func _matchup(context, defenders: Array[Dictionary], slot: String) -> Dictionary:
	var focus = String(context.defense.coaching.defensive_focus_player_id) if context.defense.coaching != null else ""
	if not focus.is_empty():
		for defender in defenders:
			if String(defender.id) == focus:
				return defender
	for defender in defenders:
		if String(defender.slot) == slot:
			return defender
	return defenders[0] if not defenders.is_empty() else {}


func _rim_protector(players: Array[Dictionary]) -> Dictionary:
	var best: Dictionary = {}
	for player in players:
		if String(player.slot) not in ["C", "PF"]:
			continue
		var value = float(player.block) + float(player.interior_defense)
		var best_value = float(best.get("block", 0.0)) + float(best.get("interior_defense", 0.0))
		if best.is_empty() or value > best_value:
			best = player
	return best if not best.is_empty() else players[0]


func _best_post(players: Array[Dictionary]) -> Dictionary:
	var best: Dictionary = {}
	for player in players:
		if String(player.slot) not in ["C", "PF"]:
			continue
		var value = float(player.close) + float(player.dunk)
		var best_value = float(best.get("close", 0.0)) + float(best.get("dunk", 0.0))
		if best.is_empty() or value > best_value:
			best = player
	return best


func _select_rebounder(players: Array[Dictionary], attribute: String, random) -> Dictionary:
	var weights: Array[float] = []
	for player in players:
		weights.append(maxf(float(player.get(attribute, 1.0)), 1.0))
	return selector.select_weighted(players, weights, random)


func _profile_by_id(players: Array[Dictionary], player_id: String) -> Dictionary:
	for player in players:
		if String(player.id) == player_id:
			return player
	return {}


func _possession_seconds(pace: String, random) -> float:
	match pace:
		"fast":
			return random.range_float(7.0, 13.0)
		"slow":
			return random.range_float(15.0, 23.0)
		_:
			return random.range_float(11.0, 19.0)


func _rim_mid_or_three(random, three_probability: float, rim_probability: float) -> String:
	var roll = random.value()
	if roll < three_probability:
		return "three"
	if roll < three_probability + rim_probability:
		return "rim"
	return "mid"


func _slot_index(slot: String) -> int:
	return ["PG", "SG", "SF", "PF", "C"].find(slot)
