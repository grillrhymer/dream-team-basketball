class_name SimulationRotationService
extends RefCounted


func replace_disqualified(
	game: GameState,
	team: TeamGameState,
	player_id: String,
	rules_service: Node,
	profiles: Dictionary
) -> Dictionary:
	var replacement_id = _best_available(team, profiles)
	if replacement_id.is_empty():
		return {"accepted": false, "error": "No eligible bench replacement is available for disqualified player " + player_id + "."}
	var result = rules_service.substitute_player(game, team.team_code, player_id, replacement_id)
	if not result.accepted:
		return {"accepted": false, "error": "Foul-out replacement rejected: " + result.reason}
	return {
		"accepted": true,
		"out": player_id,
		"in": replacement_id,
		"transition": _transition_record(result),
	}


func apply_period_rotation(
	game: GameState,
	team: TeamGameState,
	box_score,
	rules_service: Node,
	profiles: Dictionary
) -> Dictionary:
	var targets: Array[String] = []
	if game.phase == "overtime":
		targets = _best_five(team, box_score, profiles)
	elif game.period_index % 2 == 1:
		targets = _eligible_rotation_ids(team, false, profiles)
	else:
		targets = _eligible_rotation_ids(team, true, profiles)
	if targets.size() < 5:
		return {"accepted": false, "error": "Fewer than five eligible players are available for period rotation."}
	targets = targets.slice(0, 5)
	var substitutions: Array[Dictionary] = []
	for incoming_id in targets:
		if incoming_id in team.active_player_ids:
			continue
		var outgoing_id = _rotation_outgoing(team, targets)
		if outgoing_id.is_empty():
			return {"accepted": false, "error": "Could not preserve a five-player lineup during period rotation."}
		var result = rules_service.substitute_player(game, team.team_code, outgoing_id, incoming_id)
		if not result.accepted:
			return {"accepted": false, "error": "Period rotation rejected: " + result.reason}
		substitutions.append({
			"out": outgoing_id,
			"in": incoming_id,
			"transition": _transition_record(result),
		})
	return {
		"accepted": team.active_player_ids.size() == 5,
		"error": "",
		"substitutions": substitutions,
	}


func _transition_record(transition) -> Dictionary:
	return {
		"accepted": transition.accepted,
		"reason": transition.reason,
		"state_changes": transition.state_changes.duplicate(true),
		"required_next_action": transition.required_next_action,
		"consequence": transition.consequence.duplicate(true),
	}


func _eligible_rotation_ids(team: TeamGameState, starters: bool, profiles: Dictionary) -> Array[String]:
	var result: Array[String] = []
	for entry in team.roster.entries:
		if entry.is_starter == starters and not team.disqualified_ids.has(entry.player_id):
			result.append(entry.player_id)
	if result.size() < 5:
		var fill: Array[String] = []
		for player_id in team.active_player_ids + team.available_bench_ids:
			if not team.disqualified_ids.has(player_id) and not player_id in result:
				fill.append(player_id)
		fill.sort_custom(func(a, b): return _overall(profiles, a) > _overall(profiles, b))
		for player_id in fill:
			result.append(player_id)
			if result.size() == 5:
				break
	return result


func _best_five(team: TeamGameState, box_score, profiles: Dictionary) -> Array[String]:
	var candidates: Array[String] = []
	for entry in team.roster.entries:
		if not team.disqualified_ids.has(entry.player_id):
			candidates.append(entry.player_id)
	candidates.sort_custom(func(a, b):
		var line_a = box_score.line(team.team_code, a)
		var line_b = box_score.line(team.team_code, b)
		var score_a = float(line_a.get("points", 0)) + _overall(profiles, a) * 0.1
		var score_b = float(line_b.get("points", 0)) + _overall(profiles, b) * 0.1
		return score_a > score_b
	)
	return candidates.slice(0, mini(candidates.size(), 5))


func _best_available(team: TeamGameState, profiles: Dictionary) -> String:
	var available: Array[String] = []
	for player_id in team.available_bench_ids:
		if not team.disqualified_ids.has(player_id):
			available.append(player_id)
	available.sort_custom(func(a, b): return _overall(profiles, a) > _overall(profiles, b))
	return available[0] if not available.is_empty() else ""


func _rotation_outgoing(team: TeamGameState, targets: Array[String]) -> String:
	for player_id in team.active_player_ids:
		if not player_id in targets:
			return player_id
	return ""


func _overall(profiles: Dictionary, player_id: String) -> float:
	return float(profiles.get(player_id, {}).get("overall", 0.0))
