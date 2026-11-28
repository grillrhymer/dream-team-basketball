extends Node

const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const WorldScript = preload("res://game/realtime/real_time_court_world.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")

const VALIDATION_TICKS := 3600
const HANDOFF_TIMEOUT_TICKS := 3000

var validation_succeeded: bool = false
var _log_file: FileAccess


func _ready() -> void:
	call_deferred("_run_validation")


func _run_validation() -> void:
	await run_validation()
	get_tree().quit(0 if validation_succeeded else 1)


func run_validation() -> void:
	_log_file = FileAccess.open("user://phase8a_validation.log", FileAccess.WRITE)
	if _log_file == null:
		_finish(false, "Could not open user://phase8a_validation.log.")
		return
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_finish(false, "BasketballDataRepository is unavailable.")
		return

	var inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_finish(false, "Could not build deterministic historical rosters: " + String(inputs.error))
		return

	var first_world = _create_world(inputs, repository)
	if first_world == null:
		return
	var second_world = _create_world(inputs, repository)
	if second_world == null:
		await _discard_worlds(first_world, null)
		return

	var roster_snapshot = _roster_data_snapshot(inputs)
	var initial_positions: Dictionary = {}
	for agent in first_world.agents:
		initial_positions[agent.player_id] = agent.position
	if not _validate_transition_roles(first_world):
		await _discard_worlds(first_world, second_world)
		return
	var ticks_to_half_court = WorldScript.FIXED_TICK_HZ
	first_world.advance_ticks(ticks_to_half_court)
	if not _validate_defensive_retreat(first_world, initial_positions):
		await _discard_worlds(first_world, second_world)
		return
	while first_world.world_phase != "HALF_COURT" and ticks_to_half_court < 5 * WorldScript.FIXED_TICK_HZ:
		first_world.advance_ticks(1)
		ticks_to_half_court += 1
	if first_world.world_phase != "HALF_COURT":
		await _discard_worlds(first_world, second_world)
		_finish(false, "Half-court formation assertion failed: agents did not enter coordinated spacing.")
		return
	if not _validate_half_court_roles(first_world):
		await _discard_worlds(first_world, second_world)
		return
	second_world.advance_ticks(ticks_to_half_court)
	first_world.advance_ticks(VALIDATION_TICKS - ticks_to_half_court)
	second_world.advance_ticks(VALIDATION_TICKS - ticks_to_half_court)
	if not first_world.invariant_failure.is_empty() or not second_world.invariant_failure.is_empty():
		var detail = "Court invariant failure: first=%s second=%s" % [
			first_world.invariant_failure, second_world.invariant_failure,
		]
		await _discard_worlds(first_world, second_world)
		_finish(false, detail)
		return
	var first_snapshot: Dictionary = first_world.snapshot()
	var second_snapshot: Dictionary = second_world.snapshot()

	if JSON.stringify(first_snapshot) != JSON.stringify(second_snapshot):
		await _discard_worlds(first_world, second_world)
		_finish(false, "Determinism assertion failed: repeated fixed-tick worlds diverged.")
		return
	if first_world.agents.size() != 10:
		await _discard_worlds(first_world, second_world)
		_finish(false, "Agent-count assertion failed: expected 10, got %d." % first_world.agents.size())
		return
	if not _validate_unique_agents(first_world):
		await _discard_worlds(first_world, second_world)
		return
	if not _validate_roster_references(first_world):
		await _discard_worlds(first_world, second_world)
		return
	if not _validate_movement(first_world, initial_positions):
		await _discard_worlds(first_world, second_world)
		return
	if not _validate_bounds(first_world):
		await _discard_worlds(first_world, second_world)
		return
	if not _validate_possession_and_ball(first_world):
		await _discard_worlds(first_world, second_world)
		return
	if first_world.possession_switch_count < 1:
		if not first_world.request_demo_possession_handoff():
			await _discard_worlds(first_world, second_world)
			_finish(false, "Demo handoff assertion failed: supported possession boundary could not reverse teams.")
			return
	if first_world.possession_switch_count < 1 or first_world.possession_history.size() < 2:
		await _discard_worlds(first_world, second_world)
		_finish(false, "Transition assertion failed: no demo possession handoff occurred.")
		return
	if not _validate_direction_reversal(first_world):
		await _discard_worlds(first_world, second_world)
		return
	if _roster_data_snapshot(inputs) != roster_snapshot:
		await _discard_worlds(first_world, second_world)
		_finish(false, "Historical-roster preservation assertion failed: source roster entries changed.")
		return

	var report = {
		"result": "PASS",
		"fixed_tick_hz": WorldScript.FIXED_TICK_HZ,
		"ticks": VALIDATION_TICKS,
		"agents": first_world.agents.size(),
		"unique_players": first_world.agents_by_id.size(),
		"moved_agents": _count_moved(first_world, initial_positions),
		"possession_switches": first_world.possession_switch_count,
		"deterministic": true,
		"bounded": true,
		"valid_ball_owner": true,
		"attack_directions_reversed": true,
		"historical_rosters_unchanged": true,
	}
	await _discard_worlds(first_world, second_world)
	_finish(true, JSON.stringify(report))


func _create_world(inputs: Dictionary, repository):
	var world = WorldScript.new()
	world.set_simulation_enabled(false)
	var issues: Array[String] = world.configure(
		inputs.home_roster,
		inputs.away_roster,
		repository,
		true
	)
	if not issues.is_empty():
		world.free()
		_finish(false, "World configuration assertion failed: " + "; ".join(issues))
		return null
	add_child(world)
	return world


func _discard_worlds(first_world, second_world) -> void:
	for world in [first_world, second_world]:
		if is_instance_valid(world) and world.is_inside_tree():
			world.queue_free()
	await get_tree().process_frame


func _validate_unique_agents(world) -> bool:
	var seen_ids: Dictionary = {}
	var seen_slots: Dictionary = {}
	for agent in world.agents:
		if agent.player_id.is_empty() or seen_ids.has(agent.player_id):
			_finish(false, "Unique-agent assertion failed: player IDs must be non-empty and unique.")
			return false
		seen_ids[agent.player_id] = true
		var team_slots: Dictionary = seen_slots.get(agent.team_code, {})
		if team_slots.has(agent.slot):
			_finish(false, "Unique-role assertion failed: duplicate %s slot on %s." % [
				agent.slot, agent.team_code,
			])
			return false
		team_slots[agent.slot] = true
		seen_slots[agent.team_code] = team_slots
	for team_code in [world.home_team_code, world.away_team_code]:
		if seen_slots.get(team_code, {}).size() != 5:
			_finish(false, "Roster assertion failed: %s does not have five unique court roles." % team_code)
			return false
	return true


func _validate_transition_roles(world) -> bool:
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense_code = world.away_team_code if world.possession_team_code == world.home_team_code \
		else world.home_team_code
	var defense = world.team_controllers.get(defense_code)
	var offense_roles: Dictionary = {}
	var defense_matchups: Dictionary = {}
	for agent in world.agents:
		if agent.team_code == world.possession_team_code:
			offense_roles[agent.role] = int(offense_roles.get(agent.role, 0)) + 1
		else:
			if agent.role != "RETREAT" or agent.matchup_player_id.is_empty():
				_finish(false, "Transition-role assertion failed for defender %s." % agent.player_id)
				return false
			if defense_matchups.has(agent.matchup_player_id):
				_finish(false, "Transition-matchup assertion failed: duplicate defensive assignment.")
				return false
			defense_matchups[agent.matchup_player_id] = true
	if offense.phase != "TRANSITION" or defense.phase != "TRANSITION_DEFENSE":
		_finish(false, "Transition-state assertion failed: teams lack opposing transition roles.")
		return false
	if offense_roles.get("BALL_HANDLER", 0) != 1 or offense_roles.get("TRANSITION_LANE", 0) != 4:
		_finish(false, "Transition-role assertion failed: offense is not a handler with four running lanes.")
		return false
	if defense_matchups.size() != 5:
		_finish(false, "Transition-matchup assertion failed: defense lacks five unique assignments.")
	return true


func _validate_half_court_roles(world) -> bool:
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense_code = world.away_team_code if world.possession_team_code == world.home_team_code \
		else world.home_team_code
	var defense = world.team_controllers.get(defense_code)
	if offense.phase != "HALF_COURT" or defense.phase != "HALF_COURT_DEFENSE":
		_finish(false, "Half-court state assertion failed: offense and defense did not enter set roles.")
		return false
	var offensive_targets: Dictionary = {}
	var defensive_matchups: Dictionary = {}
	for agent in world.agents:
		if agent.team_code == world.possession_team_code:
			var target_key = "%0.4f:%0.4f" % [agent.target_position.x, agent.target_position.y]
			offensive_targets[target_key] = true
		else:
			if agent.role != ("RIM_HELP" if agent.slot == "C" else "MATCHUP"):
				_finish(false, "Half-court defensive-role assertion failed for %s." % agent.player_id)
				return false
			if defensive_matchups.has(agent.matchup_player_id) or agent.matchup_player_id.is_empty():
				_finish(false, "Half-court matchup assertion failed: assignments are missing or duplicated.")
				return false
			defensive_matchups[agent.matchup_player_id] = true
	if offensive_targets.size() != 5:
		_finish(false, "Spacing assertion failed: offensive roles do not occupy five distinct targets.")
		return false
	if defensive_matchups.size() != 5:
		_finish(false, "Matchup assertion failed: half-court defense lacks five unique assignments.")
	return true


func _validate_defensive_retreat(world, initial_positions: Dictionary) -> bool:
	var offense = world.team_controllers.get(world.possession_team_code)
	var attack_rim = CourtSpaceScript.rim(offense.attacks_left)
	var defenders_moving_to_rim = 0
	for agent in world.agents:
		if agent.team_code == world.possession_team_code:
			continue
		var initial_position: Vector2 = initial_positions[agent.player_id]
		if agent.position.distance_to(attack_rim) < initial_position.distance_to(attack_rim):
			defenders_moving_to_rim += 1
	if defenders_moving_to_rim < 4:
		_finish(false, "Defensive-retreat assertion failed: only %d defenders moved toward their protected basket." % defenders_moving_to_rim)
		return false
	return true


func _validate_roster_references(world) -> bool:
	for agent in world.agents:
		if agent.source_key.is_empty() or agent.season <= 0 or agent.nba_team_code.is_empty():
			_finish(false, "Historical-roster assertion failed for active player %s." % agent.player_id)
			return false
	return true


func _roster_data_snapshot(inputs: Dictionary) -> String:
	var entries: Array[Dictionary] = []
	for roster in [inputs.home_roster, inputs.away_roster]:
		for entry in roster.entries:
			entries.append({
				"player_id": entry.player_id,
				"source_key": entry.stint_key,
				"season": entry.season,
				"nba_team_code": entry.nba_team_code,
				"assigned_slot": entry.assigned_slot,
				"is_starter": entry.is_starter,
			})
	return JSON.stringify(entries)


func _validate_movement(world, initial_positions: Dictionary) -> bool:
	var moved_count = _count_moved(world, initial_positions)
	if moved_count < 5:
		_finish(false, "Movement assertion failed: only %d agents moved from their initial positions." % moved_count)
		return false
	return true


func _count_moved(world, initial_positions: Dictionary) -> int:
	var moved_count = 0
	for agent in world.agents:
		var initial_position: Vector2 = initial_positions.get(agent.player_id, agent.position)
		if agent.position.distance_to(initial_position) > 0.02:
			moved_count += 1
	return moved_count


func _validate_bounds(world) -> bool:
	for agent in world.agents:
		if agent.position.x < 0.02 or agent.position.x > 0.98 \
		or agent.position.y < 0.02 or agent.position.y > 0.98:
			_finish(false, "Court-bounds assertion failed for player %s at (%0.4f, %0.4f)." % [
				agent.player_id, agent.position.x, agent.position.y,
			])
			return false
	return true


func _validate_possession_and_ball(world) -> bool:
	var owner = world.agents_by_id.get(world.ball_owner_id)
	if owner == null or owner.team_code != world.possession_team_code:
		_finish(false, "Possession assertion failed: ball owner is missing or on the wrong team.")
		return false
	if world.ball_state != "CARRIED":
		_finish(false, "Ball-state assertion failed: unsupported state %s." % world.ball_state)
		return false
	if owner.position.distance_to(world.ball_position) > 0.03:
		_finish(false, "Ball-position assertion failed: ball is detached from its active owner.")
		return false
	return true


func _validate_direction_reversal(world) -> bool:
	var directions: Dictionary = {}
	var previous_team = ""
	var previous_direction = false
	for index in range(world.possession_history.size()):
		var item: Dictionary = world.possession_history[index]
		if index > 0 and (
			String(item.team_code) == previous_team
			or bool(item.attacks_left) == previous_direction
		):
			_finish(false, "Possession-history assertion failed: handoff did not reverse teams and direction.")
			return false
		directions[String(item.team_code)] = bool(item.attacks_left)
		previous_team = String(item.team_code)
		previous_direction = bool(item.attacks_left)
	if directions.size() < 2:
		_finish(false, "Attack-direction assertion failed: both team directions were not recorded.")
		return false
	if bool(directions.get(world.home_team_code, true)) == bool(directions.get(world.away_team_code, false)):
		_finish(false, "Attack-direction assertion failed: teams did not attack opposite baskets.")
		return false
	return true


func _finish(success: bool, detail: String) -> void:
	var result = "PASS" if success else "FAIL"
	var line = "PHASE8A_RESULT=%s | %s" % [result, detail]
	print(line)
	if _log_file != null:
		_log_file.store_line(line)
		_log_file.flush()
		_log_file.close()
		_log_file = null
	validation_succeeded = success
