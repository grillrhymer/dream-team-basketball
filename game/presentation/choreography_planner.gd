extends RefCounted

const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const SLOT_ORDER := ["PG", "SG", "SF", "PF", "C"]
const ZONE_SHELL := ["TOP", "LEFT_ELBOW", "RIGHT_ELBOW", "LEFT_LOW_POST", "RIGHT_LOW_POST"]

var active_player_ids: Dictionary = {}
var player_metadata: Dictionary = {}
var coaching_by_team: Dictionary = {}


func configure(
	active: Dictionary,
	metadata: Dictionary,
	coaching: Dictionary = {}
) -> void:
	active_player_ids = active.duplicate(true)
	player_metadata = metadata.duplicate(true)
	coaching_by_team = coaching.duplicate()


func plan_shot(
	event: Dictionary,
	offense_team: String,
	attacks_left: bool,
	shot_position: Vector2
) -> Array[Dictionary]:
	var defense_team = _opponent(offense_team)
	var offense_ids = _ordered_ids(offense_team)
	var defense_ids = _ordered_ids(defense_team)
	if offense_ids.is_empty() or defense_ids.is_empty():
		return []

	var offense_coach = coaching_by_team.get(offense_team)
	var defense_coach = coaching_by_team.get(defense_team)
	var targets: Dictionary = {}
	var roles: Dictionary = {}
	_build_shell(
		offense_ids, defense_ids, offense_coach, defense_coach,
		attacks_left, targets, roles
	)
	var setup_targets = _encode_targets(targets, roles)

	var shooter_id = String(event.get("player_id", ""))
	var event_metadata: Dictionary = event.get("metadata", {})
	var creation = String(event_metadata.get("creation_family", ""))
	var handler_id = _handler_id(offense_ids, offense_coach, shooter_id)
	var screener_id = _screener_id(offense_ids, handler_id)
	var assister_id = String(event.get("secondary_player_id", ""))
	_plan_setup_phase(
		targets,
		roles,
		offense_ids,
		defense_ids,
		handler_id,
		screener_id if creation in ["pnr", "screen"] else "",
		shooter_id,
		attacks_left,
		int(event.get("sequence", 0))
	)
	var approach_targets = _encode_targets(targets, roles)
	match creation:
		"pnr":
			_plan_pick_and_roll(
				targets, roles, handler_id, screener_id, shooter_id,
				attacks_left, event_metadata, offense_coach, defense_coach
			)
		"post":
			_plan_post(
				targets, roles, offense_ids, defense_ids, shooter_id,
				assister_id, attacks_left, defense_coach
			)
		"screen":
			_plan_off_ball_screen(
				targets, roles, offense_ids, shooter_id, attacks_left,
				int(event.get("sequence", 0))
			)
		"drive":
			_plan_drive(
				targets, roles, offense_ids, defense_ids, handler_id,
				shooter_id, attacks_left, defense_coach
			)
		"iso":
			_plan_isolation(targets, roles, offense_ids, shooter_id, attacks_left)
		_:
			roles[shooter_id] = "authoritative_shooter"

	if not shooter_id.is_empty() and _has_player(offense_ids, shooter_id):
		targets[shooter_id] = shot_position
		roles[shooter_id] = "authoritative_shooter"
	var action_targets = _encode_targets(targets, roles)
	var development_targets = _interpolate_targets(approach_targets, action_targets, 0.72)
	return [
		{"phase": "spacing", "targets": setup_targets, "pacing_category": "formation_settle", "presentation_only": true},
		{
			"phase": "screen_approach" if creation in ["pnr", "screen"] else "setup",
			"targets": approach_targets,
			"pacing_category": "screen_approach" if creation in ["pnr", "screen"] else "action_development",
			"presentation_only": true,
		},
		{
			"phase": creation if not creation.is_empty() else "development",
			"targets": development_targets,
			"pacing_category": "action_development",
			"presentation_only": true,
		},
		{
			"phase": "shot_setup",
			"targets": action_targets,
			"pacing_category": "shot_setup",
			"presentation_only": true,
		},
	]


func plan_transition(
	team_code: String,
	attacks_left: bool,
	rebounder_id: String = ""
) -> Array[Dictionary]:
	var offense_ids = _ordered_ids(team_code)
	var defense_ids = _ordered_ids(_opponent(team_code))
	if offense_ids.is_empty() or defense_ids.is_empty():
		return []
	var targets: Dictionary = {}
	var roles: Dictionary = {}
	var lane_spots := {
		"PG": Vector2(0.66, 0.50),
		"SG": Vector2(0.70, 0.24),
		"SF": Vector2(0.70, 0.76),
		"PF": Vector2(0.60, 0.38),
		"C": Vector2(0.60, 0.62),
	}
	for index in range(offense_ids.size()):
		var player_id = offense_ids[index]
		var slot = _slot(player_id)
		var point: Vector2 = lane_spots.get(slot, Vector2(0.66, 0.5))
		if player_id == rebounder_id:
			point = Vector2(0.59, 0.5)
			roles[player_id] = "rebounder_outlet"
		elif slot in ["C", "PF"]:
			roles[player_id] = "rim_runner"
		else:
			roles[player_id] = "lane_runner"
		targets[player_id] = CourtSpaceScript.orient(point, attacks_left)

	var coach = coaching_by_team.get(_opponent(team_code))
	var rim = CourtSpaceScript.rim(attacks_left)
	for index in range(defense_ids.size()):
		var player_id = defense_ids[index]
		var zone = String(ZONE_SHELL[index % ZONE_SHELL.size()])
		var point = CourtSpaceScript.zone(zone, attacks_left)
		point = _defensive_adjustment(
			point, rim, coach, String(_coach_value(coach, "defensive_emphasis", "balanced"))
		)
		targets[player_id] = point
		roles[player_id] = "retreating_defender"
	var transition_targets = _encode_targets(targets, roles)
	var arrival_targets: Dictionary = {}
	var arrival_roles: Dictionary = {}
	_build_shell(
		offense_ids,
		defense_ids,
		coaching_by_team.get(team_code),
		coach,
		attacks_left,
		arrival_targets,
		arrival_roles
	)
	return [
		{
			"phase": "transition_run",
			"targets": transition_targets,
			"pacing_category": "transition_run",
			"presentation_only": true,
		},
		{
			"phase": "transition_arrival",
			"targets": _encode_targets(arrival_targets, arrival_roles),
			"pacing_category": "transition_arrive",
			"presentation_only": true,
		},
	]


func plan_rebound_contest(
	active: Dictionary,
	current_positions: Dictionary,
	rebounder_id: String,
	ball_position: Vector2
) -> Array[Dictionary]:
	var candidates: Array[Dictionary] = []
	for team_code in active:
		for player_id_value in active.get(team_code, []):
			var player_id = String(player_id_value)
			if player_id == rebounder_id:
				continue
			var position: Vector2 = current_positions.get(player_id, ball_position)
			candidates.append({
				"player_id": player_id,
				"team_code": String(team_code),
				"position": position,
				"distance": position.distance_squared_to(ball_position),
			})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if not is_equal_approx(float(a.distance), float(b.distance)):
			return float(a.distance) < float(b.distance)
		return String(a.player_id) < String(b.player_id)
	)
	var targets: Array[Dictionary] = []
	var rebounder_position: Vector2 = current_positions.get(rebounder_id, ball_position)
	targets.append(_encode_target(
		rebounder_id,
		rebounder_position.lerp(ball_position, 0.82),
		"authoritative_rebounder"
	))
	var included_teams: Dictionary = {}
	for candidate in candidates:
		var team_code = String(candidate.get("team_code", ""))
		if included_teams.has(team_code):
			continue
		var position: Vector2 = candidate.get("position", ball_position)
		var toward_ball = position.lerp(ball_position, 0.34)
		var side = -1.0 if targets.size() % 2 == 0 else 1.0
		toward_ball.y = clampf(toward_ball.y + side * 0.018, 0.04, 0.96)
		targets.append(_encode_target(
			String(candidate.get("player_id", "")),
			toward_ball,
			"rebound_contester"
		))
		included_teams[team_code] = true
		if included_teams.size() >= 2:
			break
	return [{
		"phase": "rebound_contest",
		"targets": targets,
		"pacing_category": "rebound_contest",
		"presentation_only": true,
	}]


func _plan_setup_phase(
	targets: Dictionary,
	roles: Dictionary,
	offense_ids: Array[String],
	defense_ids: Array[String],
	handler_id: String,
	screen_player_id: String,
	shooter_id: String,
	attacks_left: bool,
	sequence: int
) -> void:
	if not handler_id.is_empty():
		var handler_position = targets.get(handler_id, CourtSpaceScript.zone("TOP", attacks_left))
		var probe = handler_position + Vector2(0.0, 0.034 if posmod(sequence, 2) == 0 else -0.034)
		targets[handler_id] = _clamp_point(probe)
		roles[handler_id] = "ball_handler_probe"
	if not screen_player_id.is_empty():
		targets[screen_player_id] = CourtSpaceScript.zone("RIGHT_SLOT", attacks_left)
		roles[screen_player_id] = "screen_approach"

	var spacer_id = ""
	for player_id in offense_ids:
		if player_id != handler_id and player_id != screen_player_id \
		and player_id != shooter_id:
			spacer_id = player_id
			break
	if not spacer_id.is_empty():
		var spacer_zone = "LEFT_WING" if posmod(sequence, 2) == 0 else "RIGHT_WING"
		targets[spacer_id] = CourtSpaceScript.zone(spacer_zone, attacks_left)
		roles[spacer_id] = "off_ball_relocation"

	if handler_id.is_empty() or defense_ids.is_empty():
		return
	var handler_slot = _slot(handler_id)
	var defender_id = _matchup_id(defense_ids, handler_slot, 0)
	if not defender_id.is_empty():
		targets[defender_id] = CourtSpaceScript.defender_position(
			targets[handler_id],
			CourtSpaceScript.rim(attacks_left),
			0.004
		)
		roles[defender_id] = "on_ball_pressure"
	var help_defender = defense_ids.back()
	if help_defender != defender_id:
		var help_position: Vector2 = targets.get(help_defender, CourtSpaceScript.zone("PAINT", attacks_left))
		targets[help_defender] = help_position.lerp(
			CourtSpaceScript.zone("PAINT", attacks_left),
			0.18
		)
		roles[help_defender] = "weak_side_help_step"


func _interpolate_targets(
	start_targets: Array[Dictionary],
	end_targets: Array[Dictionary],
	weight: float
) -> Array[Dictionary]:
	var starts: Dictionary = {}
	for target in start_targets:
		starts[String(target.get("player_id", ""))] = target
	var result: Array[Dictionary] = []
	for target in end_targets:
		var player_id = String(target.get("player_id", ""))
		var end_point = _point_from_target(target)
		var start_point = _point_from_target(starts.get(player_id, target))
		result.append(_encode_target(
			player_id,
			start_point.lerp(end_point, weight),
			String(target.get("role", "court_player"))
		))
	return result


func _encode_target(player_id: String, point: Vector2, role: String) -> Dictionary:
	return {
		"player_id": player_id,
		"position": {"x": point.x, "y": point.y},
		"role": role,
	}


func _point_from_target(target: Dictionary) -> Vector2:
	var position: Dictionary = target.get("position", {})
	return Vector2(float(position.get("x", 0.5)), float(position.get("y", 0.5)))


func _clamp_point(point: Vector2) -> Vector2:
	return Vector2(clampf(point.x, 0.02, 0.98), clampf(point.y, 0.03, 0.97))


func _build_shell(
	offense_ids: Array[String],
	defense_ids: Array[String],
	offense_coach,
	defense_coach,
	attacks_left: bool,
	targets: Dictionary,
	roles: Dictionary
) -> void:
	var offense_style = String(_coach_value(offense_coach, "offensive_philosophy", "balanced"))
	for index in range(offense_ids.size()):
		var player_id = offense_ids[index]
		var slot = _slot(player_id)
		var zone = String(CourtSpaceScript.SLOT_ZONES.get(slot, "TOP"))
		if offense_style == "bombs":
			match slot:
				"PG": zone = "TOP"
				"SG": zone = "RIGHT_CORNER"
				"SF": zone = "LEFT_CORNER"
				"PF": zone = "RIGHT_SLOT"
				"C": zone = "HIGH_POST"
		elif offense_style == "paint":
			match slot:
				"PF": zone = "LEFT_LOW_POST"
				"C": zone = "RIGHT_LOW_POST"
				"SG": zone = "RIGHT_SLOT"
				"SF": zone = "LEFT_SLOT"
		var point = CourtSpaceScript.zone(zone, attacks_left)
		point.y = clampf(point.y + (float(index % 2) * 2.0 - 1.0) * 0.012, 0.03, 0.97)
		targets[player_id] = point
		roles[player_id] = "ball_handler" if slot == "PG" else "off_ball_spacer"

	var scheme = String(_coach_value(defense_coach, "defensive_scheme", "man"))
	var emphasis = String(_coach_value(defense_coach, "defensive_emphasis", "balanced"))
	var focused_id = String(_coach_value(defense_coach, "defensive_focus_player_id", ""))
	var focus_slot = _slot(focused_id) if _has_player(offense_ids, focused_id) else ""
	var rim = CourtSpaceScript.rim(attacks_left)
	for index in range(defense_ids.size()):
		var player_id = defense_ids[index]
		var matchup_id = _matchup_id(offense_ids, _slot(player_id), index)
		if not focus_slot.is_empty() and _slot(matchup_id) == focus_slot:
			matchup_id = focused_id
		var matchup = Vector2(0.5, 0.5)
		if scheme == "zone23":
			matchup = CourtSpaceScript.zone(
				String(ZONE_SHELL[index % ZONE_SHELL.size()]), attacks_left
			)
			roles[player_id] = "zone_guard"
		else:
			matchup = targets.get(matchup_id, CourtSpaceScript.zone("TOP", attacks_left))
			roles[player_id] = "switch_matchup" if scheme == "switch" else "matchup_defender"
			matchup = CourtSpaceScript.defender_position(
				matchup, rim, (1.0 if index % 2 == 0 else -1.0) * 0.008
			)
			if scheme == "switch":
				matchup = matchup.lerp(targets.get(matchup_id, matchup), 0.35)
		matchup = _defensive_adjustment(matchup, rim, defense_coach, emphasis)
		targets[player_id] = matchup


func _plan_pick_and_roll(
	targets: Dictionary,
	roles: Dictionary,
	handler_id: String,
	screener_id: String,
	shooter_id: String,
	attacks_left: bool,
	event_metadata: Dictionary,
	offense_coach,
	defense_coach
) -> void:
	if not handler_id.is_empty():
		targets[handler_id] = CourtSpaceScript.zone("TOP", attacks_left)
		roles[handler_id] = "visual_handler_choice"
	if not screener_id.is_empty():
		targets[screener_id] = CourtSpaceScript.zone("RIGHT_ELBOW", attacks_left)
		roles[screener_id] = "screen_setter"
	if not shooter_id.is_empty():
		var shot_family = String(event_metadata.get("shot_family", ""))
		var pop = (
			shot_family == "three"
			or String(_coach_value(offense_coach, "offensive_philosophy", "balanced")) == "bombs"
		)
		targets[shooter_id] = CourtSpaceScript.zone(
			"LEFT_SLOT" if pop else "PAINT", attacks_left
		)
		roles[shooter_id] = "authoritative_shooter"
	if not screener_id.is_empty() and screener_id != shooter_id:
		var coverage = String(_coach_value(defense_coach, "coverage", "drop"))
		var help_zone = "RIGHT_ELBOW" if coverage in ["hedge", "switch"] else "PAINT"
		var defender_index = 0
		for player_id in roles:
			if String(roles[player_id]) in ["matchup_defender", "switch_matchup"] \
			and player_id != handler_id:
				var response_zone = help_zone
				if _slot(player_id) in ["C", "PF"]:
					response_zone = "PAINT"
				elif defender_index % 2 == 1:
					response_zone = "LEFT_WING" if defender_index % 4 == 1 else "RIGHT_WING"
				targets[player_id] = CourtSpaceScript.zone(response_zone, attacks_left)
				roles[player_id] = "ball_screen_response"
				defender_index += 1


func _plan_post(
	targets: Dictionary,
	roles: Dictionary,
	offense_ids: Array[String],
	defense_ids: Array[String],
	shooter_id: String,
	assister_id: String,
	attacks_left: bool,
	defense_coach
) -> void:
	if _has_player(offense_ids, shooter_id):
		targets[shooter_id] = CourtSpaceScript.zone("RIGHT_LOW_POST", attacks_left)
		roles[shooter_id] = "post_scorer"
	if _has_player(offense_ids, assister_id):
		targets[assister_id] = CourtSpaceScript.zone("RIGHT_WING", attacks_left)
		roles[assister_id] = "post_entry_visual_assister"
	var help_point = CourtSpaceScript.zone("LEFT_ELBOW", attacks_left)
	var focus_id = String(_coach_value(defense_coach, "defensive_focus_player_id", ""))
	var focus_slot = _slot(focus_id) if _has_player(offense_ids, focus_id) else ""
	for index in range(defense_ids.size()):
		var defender_id = defense_ids[index]
		if not focus_slot.is_empty() and _slot(defender_id) == focus_slot:
			targets[defender_id] = CourtSpaceScript.defender_position(
				targets.get(shooter_id, help_point), CourtSpaceScript.rim(attacks_left)
			)
			roles[defender_id] = "post_matchup"
		elif String(_coach_value(defense_coach, "defensive_scheme", "man")) == "zone23":
			targets[defender_id] = help_point
			roles[defender_id] = "post_help_defender"


func _plan_off_ball_screen(
	targets: Dictionary,
	roles: Dictionary,
	offense_ids: Array[String],
	shooter_id: String,
	attacks_left: bool,
	sequence: int
) -> void:
	var shooter_side = "LEFT" if posmod(sequence, 2) == 0 else "RIGHT"
	if _has_player(offense_ids, shooter_id):
		var shooter_zone = shooter_side + ("_CORNER" if String(
			_coach_value(coaching_by_team.get(_player_team(shooter_id)), "offensive_philosophy", "balanced")
		) == "bombs" else "_WING")
		targets[shooter_id] = CourtSpaceScript.zone(shooter_zone, attacks_left)
		roles[shooter_id] = "off_screen_shooter"
	var screener_id = _screener_id(offense_ids, shooter_id)
	if not screener_id.is_empty():
		targets[screener_id] = CourtSpaceScript.zone(
			"LEFT_ELBOW" if shooter_side == "LEFT" else "RIGHT_ELBOW", attacks_left
		)
		roles[screener_id] = "off_ball_screener"


func _plan_drive(
	targets: Dictionary,
	roles: Dictionary,
	offense_ids: Array[String],
	defense_ids: Array[String],
	handler_id: String,
	shooter_id: String,
	attacks_left: bool,
	defense_coach
) -> void:
	var driver = shooter_id if _has_player(offense_ids, shooter_id) else handler_id
	if not driver.is_empty():
		targets[driver] = CourtSpaceScript.zone("PAINT", attacks_left)
		roles[driver] = "drive_finisher"
	for index in range(offense_ids.size()):
		var player_id = offense_ids[index]
		if player_id == driver:
			continue
		var zone = "LEFT_CORNER" if index % 2 == 0 else "RIGHT_CORNER"
		if _slot(player_id) in ["PF", "C"]:
			zone = "LEFT_DUNKER" if index % 2 == 0 else "RIGHT_DUNKER"
		targets[player_id] = CourtSpaceScript.zone(zone, attacks_left)
		roles[player_id] = "weak_side_spacer"
	var help_zone = "PAINT" if String(
		_coach_value(defense_coach, "defensive_emphasis", "balanced")
	) != "perim" else "LEFT_ELBOW"
	for defender_id in defense_ids:
		if _slot(defender_id) in ["PF", "C"] \
		or String(_coach_value(defense_coach, "defensive_scheme", "man")) == "zone23":
			targets[defender_id] = CourtSpaceScript.zone(help_zone, attacks_left)
			roles[defender_id] = "drive_help_defender"


func _plan_isolation(
	targets: Dictionary,
	roles: Dictionary,
	offense_ids: Array[String],
	shooter_id: String,
	attacks_left: bool
) -> void:
	if _has_player(offense_ids, shooter_id):
		targets[shooter_id] = CourtSpaceScript.zone("TOP", attacks_left)
		roles[shooter_id] = "isolation_scorer"
	for index in range(offense_ids.size()):
		var player_id = offense_ids[index]
		if player_id == shooter_id:
			continue
		var zones := ["LEFT_CORNER", "RIGHT_CORNER", "LEFT_WING", "RIGHT_WING"]
		targets[player_id] = CourtSpaceScript.zone(
			String(zones[posmod(index, zones.size())]), attacks_left
		)
		roles[player_id] = "isolation_spacer"


func _defensive_adjustment(point: Vector2, rim: Vector2, coach, emphasis: String) -> Vector2:
	if emphasis == "prop":
		point = point.lerp(rim, 0.12)
	elif emphasis == "perim":
		var away = point - rim
		if away.length() > 0.001:
			point += away.normalized() * 0.02
	var adjustment = String(_coach_value(coach, "exotic_adjustment", ""))
	if adjustment == "DROP_DEEP":
		point = point.lerp(rim, 0.08)
	elif adjustment == "BLITZ":
		point = point.lerp(CourtSpaceScript.zone("TOP"), 0.08)
	return Vector2(clampf(point.x, 0.015, 0.985), clampf(point.y, 0.015, 0.985))


func _handler_id(ids: Array[String], coach, shooter_id: String) -> String:
	var featured = String(_coach_value(coach, "featured_player_id", ""))
	if _has_player(ids, featured):
		return featured
	for player_id in ids:
		if _slot(player_id) == "PG" and player_id != shooter_id:
			return player_id
	return ids[0] if not ids.is_empty() else ""


func _screener_id(ids: Array[String], excluded_id: String) -> String:
	for preferred in ["C", "PF"]:
		for player_id in ids:
			if player_id != excluded_id and _slot(player_id) == preferred:
				return player_id
	for player_id in ids:
		if player_id != excluded_id:
			return player_id
	return ""


func _matchup_id(ids: Array[String], slot: String, fallback_index: int) -> String:
	for player_id in ids:
		if _slot(player_id) == slot:
			return player_id
	return ids[posmod(fallback_index, ids.size())] if not ids.is_empty() else ""


func _ordered_ids(team_code: String) -> Array[String]:
	var result: Array[String] = []
	for value in active_player_ids.get(team_code, []):
		result.append(String(value))
	result.sort_custom(func(a: String, b: String) -> bool:
		var slot_a = SLOT_ORDER.find(_slot(a))
		var slot_b = SLOT_ORDER.find(_slot(b))
		if slot_a != slot_b:
			return slot_a < slot_b
		return a < b
	)
	return result


func _encode_targets(targets: Dictionary, roles: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var ids: Array = targets.keys()
	ids.sort()
	for player_id_value in ids:
		var player_id = String(player_id_value)
		var point: Vector2 = targets[player_id_value]
		result.append({
			"player_id": player_id,
			"position": {"x": point.x, "y": point.y},
			"role": String(roles.get(player_id, "court_player")),
		})
	return result


func _slot(player_id: String) -> String:
	return String(player_metadata.get(player_id, {}).get("slot", "SF"))


func _player_team(player_id: String) -> String:
	return String(player_metadata.get(player_id, {}).get("team_code", ""))


func _opponent(team_code: String) -> String:
	for candidate in active_player_ids.keys():
		if String(candidate) != team_code:
			return String(candidate)
	return ""


func _has_player(ids: Array[String], player_id: String) -> bool:
	return not player_id.is_empty() and player_id in ids


func _coach_value(coach, property: String, fallback):
	if coach is Dictionary:
		return coach.get(property, fallback)
	if is_instance_valid(coach):
		var value = coach.get(property)
		return fallback if value == null else value
	return fallback
