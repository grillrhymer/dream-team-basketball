class_name PresentationState
extends RefCounted

const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const SLOT_ORDER = ["PG", "SG", "SF", "PF", "C"]

var home_team_code: String = ""
var away_team_code: String = ""
var player_metadata: Dictionary = {}
var active_player_ids: Dictionary = {}
var player_positions: Dictionary = {}
var period: int = 0
var game_clock_seconds: float = 0.0
var shot_clock_seconds: float = 0.0
var score: Dictionary = {}
var possession_team_code: String = ""
var flow: String = ""
var ball_owner_id: String = ""
var ball_owner_is_synthetic: bool = false
var ball_state: String = "not_started"
var ball_position: Vector2 = Vector2(0.5, 0.5)
var final: bool = false
var winner_team_code: String = ""


func configure(snapshot: Dictionary, metadata: Dictionary) -> void:
	player_metadata = metadata.duplicate(true)
	var teams: Array = snapshot.get("team_codes", [])
	home_team_code = String(teams[0]) if teams.size() > 0 else ""
	away_team_code = String(teams[1]) if teams.size() > 1 else ""
	active_player_ids = (snapshot.get("active_player_ids", {}) as Dictionary).duplicate(true)
	if String(snapshot.get("flow", "")) == "PRE_GAME":
		_initialize_opening_positions()
	else:
		for team_code in [home_team_code, away_team_code]:
			for player_id in active_player_ids.get(team_code, []):
				var info: Dictionary = player_metadata.get(String(player_id), {})
				player_positions[String(player_id)] = CourtSpaceScript.slot_position(
					String(info.get("slot", "PG")), team_code == home_team_code
				)
	reconcile(snapshot)


func reconcile(snapshot: Dictionary) -> void:
	if snapshot.is_empty():
		return
	period = int(snapshot.get("period", period))
	game_clock_seconds = float(snapshot.get("game_clock_seconds", game_clock_seconds))
	shot_clock_seconds = float(snapshot.get("shot_clock_seconds", shot_clock_seconds))
	score = (snapshot.get("score", score) as Dictionary).duplicate(true)
	possession_team_code = String(snapshot.get("possession_team_code", possession_team_code))
	flow = String(snapshot.get("flow", flow))
	final = bool(snapshot.get("final", false))
	winner_team_code = String(snapshot.get("winner_team_code", ""))
	var active: Dictionary = snapshot.get("active_player_ids", {})
	if not active.is_empty():
		active_player_ids = active.duplicate(true)
	_reconcile_ball_state()


func apply_command(command: Dictionary) -> void:
	match String(command.get("kind", "")):
		"SET_FORMATION":
			for target in command.get("metadata", {}).get("targets", []):
				var player_id = String(target.get("player_id", ""))
				var pos: Dictionary = target.get("position", {})
				if not player_id.is_empty() and not pos.is_empty():
					player_positions[player_id] = Vector2(float(pos.get("x", 0.5)), float(pos.get("y", 0.5)))
		"MOVE_PLAYER":
			var player_id = String(command.get("player_id", ""))
			var pos: Dictionary = command.get("position", {})
			if not player_id.is_empty() and not pos.is_empty():
				player_positions[player_id] = Vector2(float(pos.get("x", 0.5)), float(pos.get("y", 0.5)))
		"SET_BALL_OWNER":
			ball_owner_id = String(command.get("player_id", ""))
			ball_owner_is_synthetic = bool(command.get("presentation_only", false))
			ball_state = "held" if not ball_owner_id.is_empty() else "loose"
			if not ball_owner_id.is_empty():
				var owner_position: Vector2 = player_positions.get(ball_owner_id, ball_position)
				ball_position = owner_position + Vector2(0.018, 0.025)
		"PASS_BALL":
			ball_owner_id = String(command.get("secondary_player_id", ""))
			ball_owner_is_synthetic = true
			ball_state = "held"
			ball_position = _point_from_command(command, player_positions.get(ball_owner_id, ball_position))
		"SHOOT_BALL", "SHOW_FREE_THROW", "SHOW_JUMP_BALL":
			ball_owner_id = ""
			ball_owner_is_synthetic = false
			ball_state = "flight"
			ball_position = _point_from_command(command, ball_position)
		"REBOUND_BALL":
			ball_owner_id = String(command.get("player_id", ""))
			ball_owner_is_synthetic = false
			ball_state = "held" if not ball_owner_id.is_empty() else "loose"
			ball_position = _point_from_command(command, player_positions.get(ball_owner_id, ball_position))
		"LOOSE_BALL", "BLOCK", "TURNOVER":
			ball_owner_id = ""
			ball_owner_is_synthetic = false
			ball_state = "loose"
			ball_position = _point_from_command(command, ball_position)
		"SHOW_INBOUND":
			ball_owner_id = ""
			ball_owner_is_synthetic = false
			ball_state = "inbound"
			ball_position = _point_from_command(command, ball_position)
		"SUBSTITUTE_PLAYER":
			var team_code = String(command.get("team_code", ""))
			var outgoing_id = String(command.get("player_id", ""))
			var incoming_id = String(command.get("secondary_player_id", ""))
			var active_ids: Array = command.get("metadata", {}).get("active_player_ids_after", [])
			if not team_code.is_empty() and not active_ids.is_empty():
				_swap_player_slots(outgoing_id, incoming_id)
				active_player_ids[team_code] = active_ids.duplicate()
				var attacks_left = (team_code == home_team_code) == (period <= 2)
				for index in range(active_ids.size()):
					var player_id = String(active_ids[index])
					if not player_positions.has(player_id):
						var info: Dictionary = player_metadata.get(player_id, {})
						player_positions[player_id] = CourtSpaceScript.slot_position(
							String(info.get("slot", "PG")), attacks_left
						)
		"RECONCILE":
			reconcile(command.get("metadata", {}).get("snapshot", {}))
			if command.get("metadata", {}).has("presentation_state"):
				var expected: Dictionary = command.metadata.presentation_state
				player_positions = _decode_positions(expected.get("player_positions", {}))
				_apply_player_slots(expected.get("player_slots", {}))
				ball_owner_id = String(expected.get("ball_owner_id", ball_owner_id))
				ball_owner_is_synthetic = bool(expected.get("ball_owner_is_synthetic", false))
				ball_state = String(expected.get("ball_state", ball_state))
				ball_position = _point_from_command(
					{"position": expected.get("ball_position", {})}, ball_position
				)


func ensure_live_ball_owner() -> void:
	if final or flow != "LIVE_BALL":
		ball_owner_id = ""
		ball_owner_is_synthetic = false
		ball_state = "final" if final else "dead"
		return
	if _is_active(ball_owner_id) and _player_team(ball_owner_id) == possession_team_code:
		ball_state = "held"
		return
	ball_owner_id = _fallback_active_player(possession_team_code)
	ball_owner_is_synthetic = not ball_owner_id.is_empty()
	ball_state = "held" if not ball_owner_id.is_empty() else "loose"


func validate() -> Array[String]:
	var issues: Array[String] = []
	var home_ids: Array = active_player_ids.get(home_team_code, [])
	var away_ids: Array = active_player_ids.get(away_team_code, [])
	if home_ids.size() != 5:
		issues.append("Home active lineup does not contain five players.")
	if away_ids.size() != 5:
		issues.append("Away active lineup does not contain five players.")
	var seen: Dictionary = {}
	for pair in [[home_team_code, home_ids], [away_team_code, away_ids]]:
		var team_code = String(pair[0])
		for value in pair[1]:
			var player_id = String(value)
			if seen.has(player_id):
				issues.append("Duplicate active player ID: " + player_id)
			seen[player_id] = true
			if not player_metadata.has(player_id):
				issues.append("Active player has no roster metadata: " + player_id)
			elif String(player_metadata[player_id].get("team_code", "")) != team_code:
				issues.append("Active player is mapped to the wrong team: " + player_id)
	if not ball_owner_id.is_empty() and not _is_active(ball_owner_id):
		issues.append("Ball owner is not an active court player: " + ball_owner_id)
	if ball_state == "held" and not ball_owner_id.is_empty() \
	and _player_team(ball_owner_id) != possession_team_code:
		issues.append("Ball owner does not match the authoritative possession team.")
	return issues


func to_dictionary() -> Dictionary:
	return {
		"home_team_code": home_team_code,
		"away_team_code": away_team_code,
		"active_player_ids": active_player_ids.duplicate(true),
		"player_positions": _encode_positions(player_positions),
		"player_slots": _player_slots(),
		"period": period,
		"game_clock_seconds": game_clock_seconds,
		"shot_clock_seconds": shot_clock_seconds,
		"score": score.duplicate(true),
		"possession_team_code": possession_team_code,
		"flow": flow,
		"ball_owner_id": ball_owner_id,
		"ball_owner_is_synthetic": ball_owner_is_synthetic,
		"ball_state": ball_state,
		"ball_position": {"x": ball_position.x, "y": ball_position.y},
		"final": final,
		"winner_team_code": winner_team_code,
	}


func _reconcile_ball_state() -> void:
	if final or flow != "LIVE_BALL":
		ball_owner_id = ""
		ball_owner_is_synthetic = false
		ball_state = "final" if final else "dead"
		return
	if not _is_active(ball_owner_id) or _player_team(ball_owner_id) != possession_team_code:
		ball_owner_id = ""
		ball_owner_is_synthetic = false
	ball_state = "held" if not ball_owner_id.is_empty() else "loose"


func _initialize_opening_positions() -> void:
	var ring_spots = [
		Vector2(0.5, 0.2), Vector2(0.5, 0.8), Vector2(0.32, 0.3),
		Vector2(0.32, 0.7), Vector2(0.68, 0.3), Vector2(0.68, 0.7),
		Vector2(0.18, 0.42), Vector2(0.18, 0.58), Vector2(0.82, 0.42),
		Vector2(0.82, 0.58),
	]
	var ring_index = 0
	for team_code in [home_team_code, away_team_code]:
		for player_id_value in active_player_ids.get(team_code, []):
			var player_id = String(player_id_value)
			var info: Dictionary = player_metadata.get(player_id, {})
			var position = ring_spots[posmod(ring_index, ring_spots.size())]
			if String(info.get("slot", "")) == "C":
				if team_code == home_team_code:
					position = Vector2(0.46, 0.46)
				else:
					position = Vector2(0.54, 0.54)
			player_positions[player_id] = position
			ring_index += 1


func _fallback_active_player(team_code: String) -> String:
	var ids: Array = active_player_ids.get(team_code, [])
	var best_id = ""
	var best_rank = SLOT_ORDER.size() + 1
	for value in ids:
		var player_id = String(value)
		var info: Dictionary = player_metadata.get(player_id, {})
		var rank = SLOT_ORDER.find(String(info.get("slot", "")))
		if rank < 0:
			rank = SLOT_ORDER.size()
		if best_id.is_empty() or rank < best_rank or (rank == best_rank and player_id < best_id):
			best_id = player_id
			best_rank = rank
	return best_id


func _is_active(player_id: String) -> bool:
	if player_id.is_empty():
		return false
	for ids in active_player_ids.values():
		if player_id in ids:
			return true
	return false


func _player_team(player_id: String) -> String:
	return String(player_metadata.get(player_id, {}).get("team_code", ""))


func _encode_positions(positions: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for player_id in positions:
		var point: Vector2 = positions[player_id]
		result[player_id] = {"x": point.x, "y": point.y}
	return result


func _decode_positions(positions: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for player_id in positions:
		var point: Dictionary = positions[player_id]
		result[String(player_id)] = Vector2(float(point.get("x", 0.5)), float(point.get("y", 0.5)))
	return result


func _point_from_command(command: Dictionary, fallback: Vector2) -> Vector2:
	var point: Dictionary = command.get("position", {})
	if point.is_empty():
		return fallback
	return Vector2(float(point.get("x", fallback.x)), float(point.get("y", fallback.y)))


func _swap_player_slots(outgoing_id: String, incoming_id: String) -> void:
	if outgoing_id.is_empty() or incoming_id.is_empty():
		return
	if not player_metadata.has(outgoing_id) or not player_metadata.has(incoming_id):
		return
	var outgoing_info: Dictionary = player_metadata[outgoing_id].duplicate(true)
	var incoming_info: Dictionary = player_metadata[incoming_id].duplicate(true)
	var outgoing_slot = String(outgoing_info.get("slot", ""))
	var incoming_slot = String(incoming_info.get("slot", ""))
	if outgoing_slot.is_empty() or incoming_slot.is_empty():
		return
	outgoing_info["slot"] = incoming_slot
	incoming_info["slot"] = outgoing_slot
	player_metadata[outgoing_id] = outgoing_info
	player_metadata[incoming_id] = incoming_info


func _apply_player_slots(slots: Dictionary) -> void:
	for player_id_value in slots:
		var player_id = String(player_id_value)
		if not player_metadata.has(player_id):
			continue
		var info: Dictionary = player_metadata[player_id].duplicate(true)
		info["slot"] = String(slots[player_id_value])
		player_metadata[player_id] = info


func _player_slots() -> Dictionary:
	var result: Dictionary = {}
	for player_id in player_metadata:
		result[String(player_id)] = String(player_metadata[player_id].get("slot", ""))
	return result
