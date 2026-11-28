extends Node

const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const WorldScript = preload("res://game/realtime/real_time_court_world.gd")
const SCENARIO_TICKS := 1200
const CONTINUOUS_TICKS := 1500

var validation_succeeded: bool = false
var _log_file: FileAccess
var _checks: Array[String] = []


func _ready() -> void:
	call_deferred("_run_validation")


func _run_validation() -> void:
	await run_validation()
	get_tree().quit(0 if validation_succeeded else 1)


func run_validation() -> void:
	_log_file = FileAccess.open("user://phase8b_validation.log", FileAccess.WRITE)
	if _log_file == null:
		_finish(false, "Could not open user://phase8b_validation.log.")
		return
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_finish(false, "BasketballDataRepository is unavailable.")
		return
	var inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_finish(false, "Could not build deterministic historical rosters: " + String(inputs.error))
		return
	var roster_snapshot = _roster_snapshot(inputs)
	for coverage in ["drop", "switch", "hedge", "ice"]:
		if not await _validate_scenario(
			inputs, repository, "PICK_AND_ROLL", coverage, false, true
		):
			return
	for scenario in [
		"DRIVE", "DRIVE_AND_KICK", "ISOLATION", "POST", "CUT", "OFF_BALL_SCREEN", "PASS",
	]:
		if not await _validate_scenario(
			inputs,
			repository,
			scenario,
			"",
			scenario in ["DRIVE_AND_KICK", "POST", "CUT", "OFF_BALL_SCREEN", "PASS"],
			scenario == "OFF_BALL_SCREEN"
		):
			return
	if not await _validate_coaching_influence(inputs, repository):
		return
	var first_world = _create_world(inputs, repository)
	if first_world == null:
		return
	var second_world = _create_world(inputs, repository)
	if second_world == null:
		await _discard_worlds(first_world, null)
		return
	first_world.start_scenario("CONTINUOUS")
	second_world.start_scenario("CONTINUOUS")
	first_world.advance_ticks(CONTINUOUS_TICKS)
	second_world.advance_ticks(CONTINUOUS_TICKS)
	if JSON.stringify(first_world.snapshot()) != JSON.stringify(second_world.snapshot()):
		await _discard_worlds(first_world, second_world)
		_finish(false, "Determinism assertion failed: repeated continuous actions diverged.")
		return
	if first_world.possession_switch_count < 1:
		await _discard_worlds(first_world, second_world)
		_finish(false, "Possession assertion failed: continuous actions did not hand off possession.")
		return
	if first_world.random_draw_count != 0:
		await _discard_worlds(first_world, second_world)
		_finish(false, "Randomness assertion failed: deterministic world consumed random draws.")
		return
	if first_world.validate_invariants().size() > 0:
		var invariant = first_world.validate_invariants()[0]
		await _discard_worlds(first_world, second_world)
		_finish(false, "Continuous invariant assertion failed: " + invariant)
		return
	if not _validate_action_outcome_boundary(first_world):
		await _discard_worlds(first_world, second_world)
		return
	if _roster_snapshot(inputs) != roster_snapshot:
		await _discard_worlds(first_world, second_world)
		_finish(false, "Historical-roster preservation assertion failed: source roster entries changed.")
		return
	var report = {
		"result": "PASS",
		"fixed_tick_hz": WorldScript.FIXED_TICK_HZ,
		"scenario_checks": _checks,
		"continuous_ticks": CONTINUOUS_TICKS,
		"agents": first_world.agents.size(),
		"possession_switches": first_world.possession_switch_count,
		"deterministic": true,
		"ball_and_action_invariants": true,
		"historical_rosters_unchanged": true,
		"random_draw_count": first_world.random_draw_count,
		"outcomes_resolved": false,
	}
	await _discard_worlds(first_world, second_world)
	_finish(true, JSON.stringify(report))


func _validate_scenario(
	inputs: Dictionary,
	repository,
	scenario: String,
	coverage: String,
	expect_pass: bool,
	expect_screen: bool
) -> bool:
	var world = _create_world(inputs, repository)
	if world == null:
		return false
	if not world.start_scenario(scenario, coverage):
		await _discard_worlds(world, null)
		_finish(false, "Scenario selection assertion failed for %s/%s." % [scenario, coverage])
		return false
	world.advance_ticks(SCENARIO_TICKS)
	if not world.scenario_completed:
		await _discard_worlds(world, null)
		var offense = world.team_controllers.get(world.possession_team_code)
		var action = offense.active_team_action if offense != null else null
		var trace = ""
		if action != null:
			trace = " action=%s phase=%s phases=%s intents=%s" % [
				action.kind, action.phase,
				JSON.stringify(action.phase_history),
				JSON.stringify(action.intent_history),
			]
		_finish(false, "Scenario completion assertion failed: %s/%s did not reach a decision point in %d ticks. world_phase=%s%s" % [
			scenario, coverage if not coverage.is_empty() else "coach", SCENARIO_TICKS,
			world.world_phase, trace,
		])
		return false
	var offense = world.team_controllers.get(world.possession_team_code)
	var action = offense.active_team_action if offense != null else null
	if action == null or action.phase != "DECISION_POINT":
		await _discard_worlds(world, null)
		_finish(false, "Decision-point assertion failed for %s/%s." % [scenario, coverage])
		return false
	var phases: Array = action.phase_history
	if scenario != "PASS" and not phases.has("DEVELOPING"):
		await _discard_worlds(world, null)
		_finish(false, "Action lifecycle assertion failed: %s never reached DEVELOPING." % scenario)
		return false
	if scenario == "PASS" and not phases.has("PASS_FLIGHT"):
		await _discard_worlds(world, null)
		_finish(false, "Pass lifecycle assertion failed: PASS never entered PASS_FLIGHT.")
		return false
	if expect_screen and not phases.has("INITIATED"):
		await _discard_worlds(world, null)
		_finish(false, "Screen lifecycle assertion failed: %s did not establish its screen." % scenario)
		return false
	if expect_pass and not _has_event(world, "PASS_CAUGHT"):
		await _discard_worlds(world, null)
		_finish(false, "Passing assertion failed: %s did not complete a controlled pass." % scenario)
		return false
	if not coverage.is_empty() and action.coverage != coverage:
		if coverage != "ice" or action.coverage != "drop" \
		or not _has_intent(action, "ICE deferred"):
			await _discard_worlds(world, null)
			_finish(false, "Coverage assertion failed: requested %s, observed %s." % [
				coverage, action.coverage,
			])
			return false
	if world.ball.state != "CONTROLLED" or world.ball.owner_id.is_empty():
		await _discard_worlds(world, null)
		_finish(false, "Ball-control assertion failed at %s decision point." % scenario)
		return false
	var invariant_issues: Array[String] = world.validate_invariants()
	if not invariant_issues.is_empty():
		await _discard_worlds(world, null)
		_finish(false, "Scenario invariant assertion failed: " + invariant_issues[0])
		return false
	if not _validate_action_outcome_boundary(world):
		await _discard_worlds(world, null)
		return false
	_checks.append("%s%s" % [
		scenario,
		(":" + coverage) if not coverage.is_empty() else "",
	])
	await _discard_worlds(world, null)
	return true


func _create_world(inputs: Dictionary, repository):
	return _create_world_with_coaching(inputs, repository, null, null)


func _create_world_with_coaching(
	inputs: Dictionary,
	repository,
	home_coaching_override,
	away_coaching_override
):
	var world = WorldScript.new()
	world.set_simulation_enabled(false)
	var home_coaching = inputs.get("home_coaching") if home_coaching_override == null \
		else home_coaching_override
	var away_coaching = inputs.get("away_coaching") if away_coaching_override == null \
		else away_coaching_override
	var issues: Array[String] = world.configure(
		inputs.home_roster,
		inputs.away_roster,
		repository,
		true,
		home_coaching,
		away_coaching,
		80123
	)
	if not issues.is_empty():
		world.free()
		_finish(false, "World configuration assertion failed: " + "; ".join(issues))
		return null
	add_child(world)
	return world


func _validate_coaching_influence(inputs: Dictionary, repository) -> bool:
	var source_coaching = inputs.get("away_coaching")
	if source_coaching == null or not source_coaching.has_method("copy_state"):
		_finish(false, "Coaching assertion failed: deterministic away-team coaching is unavailable.")
		return false
	var switch_coaching = source_coaching.copy_state()
	switch_coaching.defensive_scheme = "switch"
	switch_coaching.coverage = "drop"
	var switch_world = _create_world_with_coaching(inputs, repository, null, switch_coaching)
	if switch_world == null:
		return false
	switch_world.start_scenario("PICK_AND_ROLL")
	switch_world.advance_ticks(SCENARIO_TICKS)
	var switch_offense = switch_world.team_controllers.get(switch_world.possession_team_code)
	var switch_action = switch_offense.active_team_action if switch_offense != null else null
	if switch_action == null or switch_action.coverage != "switch":
		await _discard_worlds(switch_world, null)
		_finish(false, "Coaching assertion failed: switch defensive scheme did not select switch coverage.")
		return false
	await _discard_worlds(switch_world, null)

	var zone_coaching = source_coaching.copy_state()
	zone_coaching.defensive_scheme = "zone23"
	var zone_world = _create_world_with_coaching(inputs, repository, null, zone_coaching)
	if zone_world == null:
		return false
	zone_world.start_scenario("DRIVE")
	zone_world.advance_ticks(SCENARIO_TICKS)
	var zone_defenders = 0
	for agent in zone_world.agents:
		if agent.team_code == zone_world.away_team_code and agent.role == "ZONE_DEFENDER":
			zone_defenders += 1
	if zone_defenders != 5:
		await _discard_worlds(zone_world, null)
		_finish(false, "Coaching assertion failed: 2-3 zone did not preserve five zone roles.")
		return false
	_checks.append("COACHING_SCHEME_SWITCH")
	_checks.append("COACHING_SCHEME_ZONE23")
	await _discard_worlds(zone_world, null)
	return true


func _discard_worlds(first_world, second_world) -> void:
	for world in [first_world, second_world]:
		if is_instance_valid(world) and world.is_inside_tree():
			world.queue_free()
	await get_tree().process_frame


func _has_event(world, event_kind: String) -> bool:
	for event in world.event_history:
		if String(event.kind) == event_kind:
			return true
	return false


func _has_intent(action, fragment: String) -> bool:
	for intent in action.intent_history:
		if String(intent).contains(fragment):
			return true
	return false


func _validate_action_outcome_boundary(world) -> bool:
	var prohibited_prefixes := [
		"SHOT", "SCORE", "FOUL", "STEAL", "TURNOVER", "REBOUND", "BLOCK", "FREE_THROW",
	]
	for event in world.event_history:
		var event_kind = String(event.kind)
		for prohibited in prohibited_prefixes:
			if event_kind.begins_with(prohibited):
				_finish(false, "Phase boundary assertion failed: outcome event %s was emitted." % event_kind)
				return false
	for agent in world.agents:
		if agent.selected_decision.contains("SHOT_MADE") \
		or agent.selected_decision.contains("SHOT_MISSED") \
		or agent.selected_decision.contains("TURNOVER"):
			_finish(false, "Phase boundary assertion failed: agent %s resolved an outcome." % agent.player_id)
			return false
	return true


func _roster_snapshot(inputs: Dictionary) -> String:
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


func _finish(success: bool, detail: String) -> void:
	validation_succeeded = success
	var result = "PASS" if success else "FAIL"
	var line = "PHASE8B_RESULT=%s | %s" % [result, detail]
	print(line)
	if _log_file != null:
		_log_file.store_line(line)
		_log_file.flush()
		_log_file.close()
		_log_file = null
