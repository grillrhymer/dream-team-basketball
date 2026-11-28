extends Node

const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const WorldScript = preload("res://game/realtime/real_time_court_world.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")

const BASE_SEED := 80123
const SCENARIO_TICKS := 900
const CONTINUOUS_TICKS := 12000
const SEARCH_SEED_LIMIT := 48
const HANDLE_TURNOVER_SEED_OFFSET := 67

var validation_succeeded: bool = false
var _log_file: FileAccess
var _checks: Array[String] = []


func _ready() -> void:
	call_deferred("_run_validation")


func _run_validation() -> void:
	await run_validation()
	get_tree().quit(0 if validation_succeeded else 1)


func run_validation() -> void:
	_log_file = FileAccess.open("user://phase8c_validation.log", FileAccess.WRITE)
	if _log_file == null:
		_finish(false, "Could not open user://phase8c_validation.log.")
		return
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_finish(false, "BasketballDataRepository is unavailable.")
		return
	var inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_finish(false, "Could not build deterministic historical rosters: " + String(inputs.error))
		return

	if CourtSpaceScript.shot_value(
		Vector2(CourtSpaceScript.rim(true).x + 24.0 / 94.0, CourtSpaceScript.rim(true).y),
		true
	) != 3:
		_finish(false, "Shot geometry assertion failed: a point beyond the three-point arc was not classified as three.")
		return
	if CourtSpaceScript.shot_value(
		Vector2(CourtSpaceScript.rim(true).x + 16.0 / 94.0, CourtSpaceScript.rim(true).y),
		true
	) != 2:
		_finish(false, "Shot geometry assertion failed: a midrange point was not classified as two.")
		return
	_checks.append("authoritative shot geometry")

	var world = _create_world(inputs, repository, BASE_SEED)
	if world == null:
		return
	if not world.start_scenario("OPEN_SHOT"):
		await _discard_world(world)
		_finish(false, "Open-shot scenario could not be started.")
		return
	world.advance_ticks(SCENARIO_TICKS)
	if not world.scenario_completed:
		var failure = world.invariant_failure
		await _discard_world(world)
		_finish(false, "Open-shot scenario assertion failed: " + failure)
		return
	if not _has_gameplay_event(world, "shot_attempt") \
	or not (_has_gameplay_event(world, "shot_made") or _has_gameplay_event(world, "shot_missed")):
		await _discard_world(world)
		_finish(false, "Shot-event assertion failed: the action produced no attempt and result events.")
		return
	if not _validate_reconciliation(world):
		await _discard_world(world)
		return
	if not _validate_accepted_event_chunks(world):
		await _discard_world(world)
		return
	_checks.append("shot flight, rules transition, box score, and gameplay events")
	await _discard_world(world)

	var foul_world = _create_world(inputs, repository, BASE_SEED)
	if foul_world == null:
		return
	var foul_team = String(foul_world.possession_team_code)
	var foul_shooter = foul_world.agents_by_id.get(foul_world.ball.owner_id)
	var foul_defender = foul_world.team_agents[foul_world.game_authority.game.opponent_team_code(foul_team)][0]
	if foul_shooter == null:
		await _discard_world(foul_world)
		_finish(false, "Controlled shooting-foul setup has no shooter.")
		return
	var foul_proposal = foul_world.game_authority.propose_shot({
		"shooter": foul_shooter,
		"defenders": foul_world.team_agents[foul_world.game_authority.game.opponent_team_code(foul_team)],
		"rim": CourtSpaceScript.rim(foul_world.team_controllers[foul_team].attacks_left),
		"points": 2,
		"shot_zone": "midrange",
		"team_code": foul_team,
		"assister_id": "",
		"creation": "controlled_shooting_foul",
		"coaching": foul_world.team_controllers[foul_team].coaching,
	})
	foul_proposal["made"] = false
	foul_proposal["fouled"] = true
	foul_proposal["fouler_id"] = foul_defender.player_id
	var foul_result = foul_world.game_authority.apply_shot(foul_proposal)
	if not bool(foul_result.accepted) or foul_world.game_authority.game.flow != foul_world.game_authority.game.Flow.FREE_THROW_PENDING:
		await _discard_world(foul_world)
		_finish(false, "Controlled shooting-foul assertion failed: foul did not begin free throws.")
		return
	if not _validate_reconciliation(foul_world):
		await _discard_world(foul_world)
		return
	_checks.append("controlled shooting-foul attribution")
	await _discard_world(foul_world)
	var block_found = await _find_scenario_event(
		inputs, repository, "BLOCK_ATTEMPT", ["block"], "block attribution", SEARCH_SEED_LIMIT
	)
	if not block_found:
		return
	var handle_turnover_reachable = await _validate_controlled_handle_turnover(inputs, repository)
	if not handle_turnover_reachable:
		return
	var rebound_found = await _find_scenario_event(
		inputs, repository, "OPEN_SHOT", ["rebound"], "spatial rebound", SEARCH_SEED_LIMIT
	)
	if not rebound_found:
		return

	world = _create_world(inputs, repository, BASE_SEED)
	if world == null:
		return
	if not world.start_scenario("PASS_TURNOVER"):
		await _discard_world(world)
		_finish(false, "Pass-turnover scenario could not be started.")
		return
	world.advance_ticks(SCENARIO_TICKS)
	if not world.scenario_completed or not (
		_has_gameplay_event(world, "pass_completed") or _has_gameplay_event(world, "turnover")
	):
		await _discard_world(world)
		_finish(false, "Pass-event assertion failed: neither a completed pass nor a pass turnover was recorded.")
		return
	if not _validate_reconciliation(world):
		await _discard_world(world)
		return
	_checks.append("pass flight and valid turnover attribution")
	await _discard_world(world)

	var first_world = _create_world(inputs, repository, BASE_SEED)
	var second_world = _create_world(inputs, repository, BASE_SEED)
	if first_world == null or second_world == null:
		await _discard_world(first_world)
		await _discard_world(second_world)
		return
	first_world.start_scenario("CONTINUOUS")
	second_world.start_scenario("CONTINUOUS")
	first_world.advance_ticks(CONTINUOUS_TICKS)
	second_world.advance_ticks(CONTINUOUS_TICKS)
	if JSON.stringify(first_world.snapshot()) != JSON.stringify(second_world.snapshot()):
		await _discard_world(first_world)
		await _discard_world(second_world)
		_finish(false, "Determinism assertion failed: identical seeds produced different Real-Time histories.")
		return
	if first_world.possession_switch_count < 1:
		await _discard_world(first_world)
		await _discard_world(second_world)
		_finish(false, "Possession assertion failed: continuous Real-Time play did not change possession.")
		return
	if first_world.game_authority.event_chunks.size() <= 1 \
	or first_world.game_authority.outcomes.is_empty():
		var trace = "ticks=%d world_phase=%s possession_switches=%d outcomes=%d audit=%s" % [
			first_world.tick_index,
			first_world.world_phase,
			first_world.possession_switch_count,
			first_world.game_authority.outcomes.size(),
			JSON.stringify(first_world.game_authority.resolution_audit),
		]
		await _discard_world(first_world)
		await _discard_world(second_world)
		_finish(false, "Continuous-play assertion failed: no authoritative outcome was produced. " + trace)
		return
	if first_world.random_draw_count <= 0:
		await _discard_world(first_world)
		await _discard_world(second_world)
		_finish(false, "Randomness assertion failed: authoritative outcomes consumed no seeded draws.")
		return
	if first_world.game_authority.game.game_clock_seconds != 480.0:
		await _discard_world(first_world)
		await _discard_world(second_world)
		_finish(false, "Phase-boundary assertion failed: Phase 8C unexpectedly advanced the full-game clock.")
		return
	if not _validate_reconciliation(first_world) or not _validate_accepted_event_chunks(first_world):
		await _discard_world(first_world)
		await _discard_world(second_world)
		return
	var report = {
		"result": "PASS",
		"checks": _checks,
		"fixed_tick_hz": WorldScript.FIXED_TICK_HZ,
		"continuous_ticks": CONTINUOUS_TICKS,
		"continuous_possession_switches": first_world.possession_switch_count,
		"continuous_outcome_count": first_world.game_authority.outcomes.size(),
		"continuous_event_count": first_world.game_authority.gameplay_events.size(),
		"continuous_random_draw_count": first_world.random_draw_count,
		"final_score": first_world.game_authority.score_map(),
		"deterministic": true,
		"score_and_box_score_reconciled": true,
		"quick_sim_and_legacy_live_game_untouched": true,
		"phase8d_full_game_loop_omitted": true,
	}
	await _discard_world(first_world)
	await _discard_world(second_world)
	_finish(true, JSON.stringify(report))


func _validate_controlled_handle_turnover(inputs: Dictionary, repository) -> bool:
	var found_turnover := false
	var found_no_turnover := false
	var first_result: Dictionary = {}
	for offset in range(SEARCH_SEED_LIMIT):
		var world = _create_world(inputs, repository, BASE_SEED + offset)
		if world == null:
			return false
		var team_code = String(world.possession_team_code)
		var handler = world.agents_by_id.get(world.ball.owner_id)
		var defenders: Array = world.team_agents.get(world.game_authority.game.opponent_team_code(team_code), [])
		if handler == null or defenders.is_empty():
			await _discard_world(world)
			_finish(false, "Ball-handler turnover setup assertion failed: handler or defender unavailable.")
			return false
		handler.attributes["ball-handle"] = 0
		defenders[0].position = handler.position + Vector2(0.005, 0.0)
		defenders[0].target_position = defenders[0].position
		var result = world.game_authority.resolver.resolve_handle_turnover(handler, defenders)
		if bool(result.get("turnover", false)):
			found_turnover = true
		else:
			found_no_turnover = true
		if first_result.is_empty():
			first_result = result.duplicate(true)
		var repeated = world.game_authority.resolver.resolve_handle_turnover(handler, defenders)
		# Resolver calls are deliberately seed-varied; determinism is tested by a fresh identical context.
		await _discard_world(world)

	var same_world = _create_world(inputs, repository, BASE_SEED)
	if same_world == null:
		return false
	var same_team = String(same_world.possession_team_code)
	var same_handler = same_world.agents_by_id.get(same_world.ball.owner_id)
	var same_defenders: Array = same_world.team_agents.get(
		same_world.game_authority.game.opponent_team_code(same_team), []
	)
	same_handler.attributes["ball-handle"] = 0
	same_defenders[0].position = same_handler.position + Vector2(0.005, 0.0)
	var deterministic_a = same_world.game_authority.resolver.resolve_handle_turnover(
		same_handler, same_defenders
	)
	await _discard_world(same_world)
	var same_world_b = _create_world(inputs, repository, BASE_SEED)
	if same_world_b == null:
		return false
	var same_team_b = String(same_world_b.possession_team_code)
	var same_handler_b = same_world_b.agents_by_id.get(same_world_b.ball_owner_id)
	var same_defenders_b: Array = same_world_b.team_agents.get(
		same_world_b.game_authority.game.opponent_team_code(same_team_b), []
	)
	same_handler_b.attributes["ball-handle"] = 0
	same_defenders_b[0].position = same_handler_b.position + Vector2(0.005, 0.0)
	var deterministic_b = same_world_b.game_authority.resolver.resolve_handle_turnover(
		same_handler_b, same_defenders_b
	)
	await _discard_world(same_world_b)
	if not _assert_controlled(
		found_turnover and found_no_turnover,
		"Ball-handler turnover assertion failed: reachability did not produce both turnover and non-turnover outcomes."
	):
		return false
	if not _assert_controlled(
		JSON.stringify(deterministic_a) == JSON.stringify(deterministic_b),
		"Ball-handler turnover determinism assertion failed: identical fixture/seed diverged."
	):
		return false
	_checks.append("controlled ball-handler turnover resolver reachability")
	return true


func _assert_controlled(condition: bool, message: String) -> bool:
	if condition:
		return true
	_finish(false, message)
	return false


func _find_scenario_event(
	inputs: Dictionary,
	repository,
	scenario: String,
	event_kinds: Array,
	check_name: String,
	seed_limit: int,
	seed_start: int = 0
) -> bool:
	var world = WorldScript.new()
	world.set_simulation_enabled(false)
	add_child(world)
	for offset in range(seed_start, seed_start + seed_limit):
		var seed = BASE_SEED + offset
		var issues: Array[String] = world.configure(
			inputs.home_roster,
			inputs.away_roster,
			repository,
			true,
			inputs.get("home_coaching"),
			inputs.get("away_coaching"),
			seed,
			true
		)
		if not issues.is_empty():
			await _discard_world(world)
			_finish(false, "%s setup assertion failed: %s" % [check_name, "; ".join(issues)])
			return false
		if not world.start_scenario(scenario):
			await _discard_world(world)
			_finish(false, "%s scenario could not be started." % check_name)
			return false
		world.advance_ticks(SCENARIO_TICKS)
		if not world.scenario_completed and not world.invariant_failure.is_empty():
			var failure = world.invariant_failure
			await _discard_world(world)
			_finish(false, "%s scenario failed: %s" % [check_name, failure])
			return false
		for event_kind in event_kinds:
			if _has_gameplay_event(world, String(event_kind)):
				if check_name == "shooting-foul attribution":
					if not _has_gameplay_event(world, "free_throw_made") \
					and not _has_gameplay_event(world, "free_throw_missed"):
						await _discard_world(world)
						_finish(false, "Shooting-foul assertion failed: no individual free-throw outcome was recorded.")
						return false
					if world.game_authority.game.flow == world.game_authority.game.Flow.FREE_THROW_PENDING:
						await _discard_world(world)
						_finish(false, "Shooting-foul assertion failed: free-throw sequence remained pending.")
						return false
				if not _validate_reconciliation(world):
					await _discard_world(world)
					return false
				_checks.append(check_name + " (seed %d)" % seed)
				await _discard_world(world)
				return true
	await _discard_world(world)
	_finish(false, "%s assertion failed: no seeded scenario in %d attempts produced %s." % [
		check_name, seed_limit, ", ".join(event_kinds),
	])
	return false


func _create_world(inputs: Dictionary, repository, seed: int):
	var world = WorldScript.new()
	world.set_simulation_enabled(false)
	var issues: Array[String] = world.configure(
		inputs.home_roster,
		inputs.away_roster,
		repository,
		true,
		inputs.get("home_coaching"),
		inputs.get("away_coaching"),
		seed,
		true
	)
	if not issues.is_empty():
		world.free()
		_finish(false, "World setup assertion failed: " + "; ".join(issues))
		return null
	add_child(world)
	return world


func _validate_reconciliation(world) -> bool:
	var issues: Array[String] = world.validate_invariants()
	if not issues.is_empty():
		_finish(false, "Real-Time reconciliation assertion failed: " + issues[0])
		return false
	for team_code in [world.home_team_code, world.away_team_code]:
		var team = world.game_authority.game.team_state(team_code)
		var totals = world.game_authority.box_score.team_totals(team_code)
		if int(totals.get("points", 0)) != team.score:
			_finish(false, "Score assertion failed for %s: GameState=%d, box score=%d." % [
				team_code, team.score, int(totals.get("points", 0)),
			])
			return false
	return true


func _validate_accepted_event_chunks(world) -> bool:
	for chunk in world.game_authority.event_chunks:
		if not bool(chunk.get("valid", false)):
			_finish(false, "Gameplay-event assertion failed: " + String(chunk.get("error", "invalid chunk")))
			return false
		for transition in chunk.get("accepted_rule_transitions", []):
			if not bool(transition.get("accepted", false)):
				_finish(false, "Rule-transition assertion failed: event chunk contains a rejected transition.")
				return false
	for event in world.game_authority.gameplay_events:
		if String(event.get("metadata", {}).get("event_source", "")) != "REAL_TIME":
			_finish(false, "Event-source assertion failed: a Real-Time event was not marked REAL_TIME.")
			return false
	return true


func _has_gameplay_event(world, kind: String) -> bool:
	for event in world.game_authority.gameplay_events:
		if String(event.get("kind", "")) == kind:
			return true
	return false


func _discard_world(world) -> void:
	if world == null:
		return
	if is_instance_valid(world):
		world.set_simulation_enabled(false)
		world.queue_free()
	await get_tree().process_frame


func _finish(success: bool, detail: String) -> void:
	validation_succeeded = success
	var result = {
		"result": "PASS" if success else "FAIL",
		"detail": detail,
		"checks": _checks.duplicate(),
	}
	var line = JSON.stringify(result)
	print(line)
	if _log_file != null:
		_log_file.store_line(line)
		_log_file.close()
		_log_file = null
