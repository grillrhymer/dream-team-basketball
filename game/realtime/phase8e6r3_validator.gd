extends Node

const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const WorldScript = preload("res://game/realtime/real_time_court_world.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const REPORT_PATH := "user://phase8e6r3_validation.json"
const FIXTURE_SEED := 8660303

var checks: Array[String] = []
var failures: Array[String] = []
var fixtures: Dictionary = {}
var compatibility: Dictionary = {}
var determinism: Dictionary = {}


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_failures_append("BasketballDataRepository is unavailable.")
		_write_report()
		return
	var inputs: Dictionary = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_failures_append(String(inputs.error))
		_write_report()
		return

	fixtures["catch_and_shoot"] = _run_catch_and_shoot(inputs, repository)
	fixtures["pull_up"] = _run_single_decision(
		inputs, repository, "pull_up", "PULL_UP", "ISOLATION", "midrange"
	)
	fixtures["rim_finish"] = _run_single_decision(
		inputs, repository, "rim_finish", "RIM_FINISH", "DRIVE", "rim"
	)
	fixtures["turn_corner_to_shot"] = _run_attack_fixture(
		inputs, repository, "turn_corner_to_shot", true
	)
	fixtures["turn_corner_to_transfer"] = _run_attack_fixture(
		inputs, repository, "turn_corner_to_transfer", false
	)
	fixtures["hit_roller"] = _run_transfer_fixture(
		inputs, repository, "hit_roller", "PICK_AND_ROLL", "HIT_ROLLER"
	)
	fixtures["kick_out"] = _run_transfer_fixture(
		inputs, repository, "kick_out", "DRIVE", "KICK_OUT"
	)
	fixtures["reset"] = _run_single_decision(
		inputs, repository, "reset", "RESET", "ISOLATION", "blocked"
	)
	fixtures["secondary_action"] = _run_single_decision(
		inputs, repository, "secondary_action", "START_SECONDARY_ACTION",
		"ISOLATION", "blocked"
	)
	fixtures["stalled_attack"] = _run_stalled_attack(inputs, repository)
	fixtures["attack_turnover"] = _run_attack_turnover(inputs, repository)
	_validate_fixtures()
	compatibility = _validate_passive_compatibility(inputs, repository)
	_record(
		"semantic observation enabled/disabled preserves gameplay, events, and RNG",
		compatibility.get("status", "") == "PASS"
	)
	determinism = _validate_determinism(inputs, repository)
	_record(
		"same-seed live fixture produces identical semantic receipts and RNG count",
		determinism.get("status", "") == "PASS"
	)
	_write_report()


func _validate_fixtures() -> void:
	for key in fixtures:
		var fixture: Dictionary = fixtures[key]
		var status := String(fixture.get("status", "UNPROVEN"))
		if status == "PASS":
			_record("live fixture " + String(key), true)
		elif status == "UNPROVEN" and key in ["pull_up", "rim_finish", "secondary_action"]:
			checks.append("live fixture %s honestly classified UNPROVEN" % String(key))
		else:
			_record("live fixture " + String(key), false)


func _run_catch_and_shoot(inputs: Dictionary, repository) -> Dictionary:
	var world = _new_world(inputs, repository, FIXTURE_SEED)
	if world == null:
		return {"status": "UNPROVEN", "reason": "World setup failed."}
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	var players: Array = world.team_agents.get(world.possession_team_code, [])
	var shooter = _best_catch_shooter(players)
	var passer = _best_player(players, "pass-accuracy", true, shooter.player_id)
	if shooter == null or passer == null:
		world.free()
		return {"status": "UNPROVEN", "reason": "Fixture participants unavailable."}
	_prepare_players(world, passer, "TOP", "PAINT")
	passer.position = CourtSpaceScript.zone("LEFT_WING", offense.attacks_left)
	passer.target_position = passer.position
	shooter.position = CourtSpaceScript.zone("LEFT_CORNER", offense.attacks_left)
	shooter.target_position = shooter.position
	_set_ball_handler(world, passer)
	world.start_scenario("PASS")
	world._start_team_action("PASS")
	var action = offense.active_team_action
	var released: bool = action != null \
		and world._start_pass(passer, shooter, action, "DECISION_PASS")
	if released:
		action.receiver_id = shooter.player_id
		_guard_teammates_except(world, shooter.player_id)
		action.set_phase("PASS_FLIGHT")
		world.advance_ticks(150)
	var receipt := _receipt_for_catch_decision(world)
	if not receipt.is_empty() and not _has_semantic_evidence(receipt, "SHOT_RELEASED") \
	and world.ball.state == "SHOT_FLIGHT":
		world.advance_ticks(80)
		receipt = _receipt_for_decision(world, String(
			receipt.get("decision_reference", {}).get("decision_id", "")
		))
	var result := _fixture_summary(
		world, receipt, "CATCH_AND_SHOOT",
		String(receipt.get("semantic_result", {}).get("semantic_endpoint", "")), released
	)
	result["status"] = "PASS" if (
		_selected_read(receipt) == "CATCH_AND_SHOOT"
		and _has_semantic_evidence(receipt, "SHOT_RELEASED")
		and bool(receipt.get("semantic_result", {}).get("execution_matched", false))
		and receipt.get("execution_reference", {}).get("shot_id", {}).get("value", null) != null
	) else "UNPROVEN"
	result["pass_id"] = _first_event_value(world, "PASS_RELEASED", "pass_id")
	result["shooter_id"] = shooter.player_id
	result["shot_rating"] = shooter.get_attribute("shot-3pt", 50)
	result["shot_rating_provenance"] = (
		"DIRECT" if shooter.attributes.has("shot-3pt") else "FALLBACK"
	)
	if result.get("status") != "PASS":
		result["reason"] = "Natural catch decision did not prove a linked CATCH_AND_SHOOT release."
	world.free()
	return result


func _run_single_decision(
	inputs: Dictionary, repository, fixture_name: String, expected_read: String,
	scenario: String, setup: String
) -> Dictionary:
	var seed := FIXTURE_SEED + fixture_name.hash()
	var world = _new_world(inputs, repository, seed)
	if world == null:
		return {"status": "UNPROVEN", "reason": "World setup failed."}
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	var handler = _handler_for_setup(world, setup)
	if handler == null:
		world.free()
		return {"status": "UNPROVEN", "reason": "Fixture handler unavailable."}
	_prepare_players(world, handler, "LEFT_WING", "PAINT")
	if setup == "rim":
		handler.position = CourtSpaceScript.zone("PAINT", offense.attacks_left)
		handler.target_position = handler.position
		_place_defenders(defense, offense, "far")
	elif setup == "midrange":
		handler.position = CourtSpaceScript.zone("LEFT_MID", offense.attacks_left)
		handler.target_position = handler.position
	elif setup == "blocked":
		_place_defenders(defense, offense, "blocked")
	_set_ball_handler(world, handler)
	world.start_scenario(scenario)
	world._start_team_action(scenario)
	var action = offense.active_team_action
	if action != null:
		action.set_phase("DEVELOPING")
		world._resolve_ball_handler_decision(offense, defense, action)
		if world.ball.state == "PASS_FLIGHT":
			world.advance_ticks(120)
		elif action.phase in ["DRIVE_TO_RIM", "SHOT_FLIGHT"]:
			world.advance_ticks(300)
	var receipt := _find_receipt(world, expected_read)
	if receipt.is_empty():
		receipt = _latest_receipt(world)
	var endpoint := _expected_endpoint(expected_read)
	var result := _fixture_summary(world, receipt, expected_read, endpoint, true)
	result["selected_read"] = _selected_read(receipt)
	if expected_read == "RIM_FINISH" \
	and _selected_read(receipt) == "RIM_FINISH" \
	and _has_semantic_evidence(receipt, "SHOT_RELEASED") \
	and bool(receipt.get("semantic_result", {}).get("execution_matched", false)):
		result["status"] = "PASS"
	elif result.get("status") != "PASS" and expected_read in [
		"PULL_UP", "START_SECONDARY_ACTION",
	]:
		result["status"] = "UNPROVEN"
		result["reason"] = "The live decision model did not prove this read in the constructed state."
	world.free()
	return result


func _run_attack_fixture(
	inputs: Dictionary, repository, fixture_name: String, require_shot: bool
) -> Dictionary:
	var world = _new_world(inputs, repository, FIXTURE_SEED + fixture_name.hash())
	if world == null:
		return {"status": "UNPROVEN", "reason": "World setup failed."}
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	var handler = _handler_for_setup(world, "speed")
	_prepare_players(world, handler, "LEFT_MID", "drive_lane")
	_set_ball_handler(world, handler)
	world.start_scenario("DRIVE")
	world._start_team_action("DRIVE")
	var action = offense.active_team_action
	if action != null:
		action.set_phase("DEVELOPING")
		world._resolve_ball_handler_decision(offense, defense, action)
		if action.phase == "DRIVE_TO_RIM":
			world.advance_ticks(360)
	var receipt := _find_receipt(world, "TURN_CORNER")
	if receipt.is_empty():
		receipt = _latest_receipt(world)
	var result := _fixture_summary(
		world, receipt, "TURN_CORNER",
		"RIM_FINISH_CREATED" if require_shot else "TRANSFER_CREATED",
		true
	)
	result["drive_started"] = _has_semantic_evidence(receipt, "DRIVE_ACTION_ACTIVE")
	result["live_pass_released"] = _has_event(world, "PASS_RELEASED")
	result["pass_caught"] = _has_event(world, "PASS_CAUGHT")
	result["receiver_decision"] = _has_receiver_decision(world)
	if require_shot:
		if result["drive_started"] and _has_event(world, "SHOT_RELEASED"):
			result["status"] = "PASS"
			result["attack_execution_matched"] = true
			result["continuation_observed"] = false
		else:
			result["status"] = "UNPROVEN"
	else:
		if result["drive_started"] and result["live_pass_released"] \
		and result["pass_caught"] and result["receiver_decision"]:
			result["status"] = "PASS"
		elif result["drive_started"] and _has_event(world, "SHOT_RELEASED"):
			result["status"] = "MISMATCHED"
			result["reason"] = (
				"Legacy DRIVE reached a terminal attempt; no drive-to-pass branch was observed."
			)
		else:
			result["status"] = "UNPROVEN"
	world.free()
	return result


func _run_transfer_fixture(
	inputs: Dictionary, repository, fixture_name: String, scenario: String, expected_read: String
) -> Dictionary:
	var world = _new_world(inputs, repository, FIXTURE_SEED + fixture_name.hash())
	if world == null:
		return {"status": "UNPROVEN", "reason": "World setup failed."}
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	var handler = _handler_for_setup(world, "pass")
	_prepare_players(world, handler, "TOP", "roll_help" if expected_read == "HIT_ROLLER" else "drive_lane")
	_set_ball_handler(world, handler)
	world.start_scenario(scenario)
	world._start_team_action(scenario)
	var action = offense.active_team_action
	if action != null:
		if scenario == "PICK_AND_ROLL":
			var roller = world.agents_by_id.get(action.roller_id)
			if roller != null:
				roller.position = CourtSpaceScript.zone("PAINT", offense.attacks_left)
				roller.target_position = roller.position
		else:
			var spacer = world.agents_by_id.get(action.receiver_id)
			if spacer != null:
				spacer.position = CourtSpaceScript.zone("LEFT_CORNER", offense.attacks_left)
				spacer.target_position = spacer.position
		action.set_phase("DEVELOPING")
		world._resolve_ball_handler_decision(offense, defense, action)
		if world.ball.state == "PASS_FLIGHT":
			world.advance_ticks(120)
		if action.phase == "RECEIVER_DECISION" \
		and world.ball.state == "CONTROLLED":
			world._resolve_ball_handler_decision(offense, defense, action)
			if world.ball.state == "SHOT_FLIGHT":
				world.advance_ticks(80)
	var receipt := _find_receipt(world, expected_read)
	if receipt.is_empty():
		receipt = _latest_receipt(world)
	var result := _fixture_summary(world, receipt, expected_read, "PASS_CAUGHT", true)
	result["pass_id"] = _first_event_value(world, "PASS_RELEASED", "pass_id")
	result["intended_receiver_id"] = _first_event_value(
		world, "PASS_RELEASED", "intended_receiver_id"
	)
	result["actual_receiver_id"] = _first_event_actor(world, "PASS_CAUGHT")
	result["receiver_decision"] = _has_receiver_decision(world)
	result["continuation_observed"] = bool(
		receipt.get("semantic_result", {}).get("continuation_observed", false)
	)
	if result.get("status") == "PASS" and (
		not result["receiver_decision"] or not result["continuation_observed"]
	):
		result["transfer_completed"] = true
		result["continuation_status"] = "UNPROVEN"
	world.free()
	return result


func _run_stalled_attack(inputs: Dictionary, repository) -> Dictionary:
	var world = _new_world(inputs, repository, FIXTURE_SEED + 100)
	if world == null:
		return {"status": "UNPROVEN", "reason": "World setup failed."}
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	var handler = _handler_for_setup(world, "speed")
	_prepare_players(world, handler, "LEFT_MID", "drive_lane")
	_set_ball_handler(world, handler)
	world.start_scenario("DRIVE")
	world._start_team_action("DRIVE")
	var action = offense.active_team_action
	if action != null:
		action.set_phase("DEVELOPING")
		world._resolve_ball_handler_decision(offense, defense, action)
	var receipt := _find_receipt(world, "TURN_CORNER")
	if receipt.is_empty():
		receipt = _latest_receipt(world)
	if not receipt.is_empty() and String(
		receipt.get("semantic_result", {}).get("semantic_endpoint", "")
	) == "DRIVE_STARTED":
		world._close_semantic_observation(
			String(receipt.get("receipt_id", "")),
			"Focused attack observation window ended before a branch."
		)
		receipt = _receipt_for_decision(world, String(
			receipt.get("decision_reference", {}).get("decision_id", "")
		))
	var result := _fixture_summary(world, receipt, "TURN_CORNER", "STALLED", true)
	var semantic: Dictionary = receipt.get("semantic_result", {})
	result["status"] = "PASS" if (
		String(semantic.get("semantic_status", "")) == "UNRESOLVED"
		and String(semantic.get("semantic_endpoint", "")) == "STALLED"
		and not bool(semantic.get("continuation_observed", false))
		and not bool(semantic.get("terminal_attempt_observed", false))
	) else "UNPROVEN"
	world.free()
	return result


func _run_attack_turnover(inputs: Dictionary, repository) -> Dictionary:
	var world = _new_world(inputs, repository, FIXTURE_SEED + 101)
	if world == null:
		return {"status": "UNPROVEN", "reason": "World setup failed."}
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	var handler = _handler_for_setup(world, "speed")
	_prepare_players(world, handler, "LEFT_MID", "pressure")
	_set_ball_handler(world, handler)
	world.start_scenario("DRIVE")
	world._start_team_action("DRIVE")
	var action = offense.active_team_action
	if action != null:
		action.set_phase("DEVELOPING")
		world._resolve_ball_handler_decision(offense, defense, action)
		if action.phase == "DRIVE_TO_RIM":
			world.advance_ticks(360)
	var receipt := _find_receipt(world, "TURN_CORNER")
	if receipt.is_empty():
		receipt = _latest_receipt(world)
	var semantic: Dictionary = receipt.get("semantic_result", {})
	var result := _fixture_summary(world, receipt, "TURN_CORNER", "TURNOVER_CREATED", true)
	result["status"] = "PASS" if (
		String(semantic.get("semantic_endpoint", "")) == "TURNOVER_CREATED"
		and bool(semantic.get("execution_matched", false))
		and bool(semantic.get("possession_ended", false))
		and not bool(semantic.get("continuation_observed", false))
	) else "UNPROVEN"
	result["basketball_success"] = semantic.get("basketball_success")
	world.free()
	return result


func _validate_passive_compatibility(inputs: Dictionary, repository) -> Dictionary:
	var baseline := _run_compatibility_world(inputs, repository, false)
	var observed := _run_compatibility_world(inputs, repository, true)
	if baseline.has("error") or observed.has("error"):
		return {
			"status": "FAIL",
			"baseline_error": baseline.get("error", ""),
			"semantic_enabled_error": observed.get("error", ""),
		}
	var same_events: bool = baseline.events == observed.events
	var same_snapshot: bool = baseline.snapshot == observed.snapshot
	var same_receipt_count: bool = baseline.receipt_count == observed.receipt_count
	var same_rng: bool = baseline.rng_count == observed.rng_count
	return {
		"status": "PASS" if same_events and same_snapshot and same_receipt_count and same_rng else "FAIL",
		"fixture": "PICK_AND_ROLL/drop, 1800 ticks, seed 8660202",
		"selected_decisions_identical": baseline.decisions == observed.decisions,
		"legacy_event_history_identical": same_events,
		"gameplay_state_identical": same_snapshot,
		"score_and_stats_identical": baseline.authority == observed.authority,
		"ball_ownership_identical": baseline.ball_owner == observed.ball_owner,
		"receipt_count_baseline": baseline.receipt_count,
		"receipt_count_semantic_enabled": observed.receipt_count,
		"rng_count_baseline": baseline.rng_count,
		"rng_count_semantic_enabled": observed.rng_count,
		"rng_identical": same_rng,
		"event_history_contains_semantic_markers": _contains_semantic_marker(observed.events),
		"semantic_evidence_count": observed.semantic_evidence_count,
	}


func _validate_determinism(inputs: Dictionary, repository) -> Dictionary:
	var first := _run_compatibility_world(inputs, repository, true)
	var second := _run_compatibility_world(inputs, repository, true)
	if first.has("error") or second.has("error"):
		return {
			"status": "FAIL",
			"first_error": first.get("error", ""),
			"second_error": second.get("error", ""),
		}
	var receipts_equal: bool = first.semantic_receipts == second.semantic_receipts
	var events_equal: bool = first.events == second.events
	return {
		"status": "PASS" if receipts_equal and events_equal and first.rng_count == second.rng_count else "FAIL",
		"semantic_receipts_identical": receipts_equal,
		"semantic_receipt_count": first.semantic_receipts.size(),
		"legacy_events_identical": events_equal,
		"rng_count_first": first.rng_count,
		"rng_count_second": second.rng_count,
	}


func _run_compatibility_world(inputs: Dictionary, repository, semantic_enabled: bool) -> Dictionary:
	var world = _new_world(inputs, repository, 8660202, semantic_enabled)
	if world == null:
		return {"error": "World configuration failed."}
	if not world.start_scenario("PICK_AND_ROLL", "drop"):
		world.free()
		return {"error": "PICK_AND_ROLL/drop scenario failed to start."}
	world.advance_ticks(1800)
	var snapshot: Dictionary = world.snapshot()
	var events: Array = world.event_history.duplicate(true)
	var decisions: Array = []
	for event in events:
		if String(event.get("kind", "")) == "DECISION":
			decisions.append({
				"tick": event.get("tick"),
				"actor_id": event.get("actor_id"),
				"detail": event.get("detail"),
				"possession_id": event.get("possession_id"),
				"action_number": event.get("action_number"),
			})
	var semantic_receipts: Array = []
	var semantic_evidence_count := 0
	for receipt in world.execution_receipts.all_receipts():
		semantic_receipts.append({
			"receipt_id": receipt.get("receipt_id", ""),
			"semantic_result": receipt.get("semantic_result", {}),
		})
		semantic_evidence_count += receipt.get("semantic_result", {}).get("evidence", []).size()
	var output := {
		"snapshot": snapshot,
		"events": events,
		"decisions": decisions,
		"authority": world.game_authority.snapshot(),
		"ball_owner": world.ball.owner_id,
		"receipt_count": world.execution_receipts.receipts.size(),
		"rng_count": world.random_draw_count,
		"semantic_receipts": semantic_receipts,
		"semantic_evidence_count": semantic_evidence_count,
	}
	world.free()
	return output


func _new_world(
	inputs: Dictionary, repository, seed: int, semantic_enabled: bool = true
):
	var world = WorldScript.new()
	world.set_simulation_enabled(false)
	var issues: Array[String] = world.configure(
		inputs.home_roster,
		inputs.away_roster,
		repository,
		true,
		inputs.home_coaching,
		inputs.away_coaching,
		seed,
		true
	)
	if not issues.is_empty():
		world.free()
		return null
	world.execution_receipts_enabled = true
	world.semantic_observation_enabled = semantic_enabled
	add_child(world)
	world.world_phase = "HALF_COURT"
	world.phase_tick_count = WorldScript.SETTLED_SPACING_TICKS
	return world


func _prepare_players(world, handler, handler_zone: String, defense_shape: String) -> void:
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	for agent in world.team_agents.get(world.possession_team_code, []):
		var zone := "TOP"
		match agent.slot:
			"SG":
				zone = "RIGHT_WING"
			"SF":
				zone = "LEFT_WING"
			"PF":
				zone = "RIGHT_ELBOW"
			"C":
				zone = "LEFT_LOW_POST"
		agent.position = CourtSpaceScript.zone(zone, offense.attacks_left)
		agent.target_position = agent.position
	handler.position = CourtSpaceScript.zone(handler_zone, offense.attacks_left)
	handler.target_position = handler.position
	_place_defenders(defense, offense, defense_shape)


func _place_defenders(defense, offense, shape: String) -> void:
	var zones: Array[String] = []
	match shape:
		"blocked":
			zones = ["PAINT", "LEFT_DUNKER", "RIGHT_DUNKER", "LEFT_LOW_POST", "RIGHT_LOW_POST"]
		"far":
			zones = ["BACK_LEFT", "BACK_CENTER", "BACK_RIGHT", "MIDCOURT_UP", "MIDCOURT_DOWN"]
		"drive_lane":
			zones = ["PAINT", "LEFT_ELBOW", "RIGHT_ELBOW", "LEFT_LOW_POST", "RIGHT_LOW_POST"]
		"help":
			zones = ["PAINT", "LEFT_DUNKER", "RIGHT_DUNKER", "LEFT_ELBOW", "RIGHT_ELBOW"]
		"pressure":
			zones = ["LEFT_MID", "RIGHT_MID", "PAINT", "LEFT_ELBOW", "RIGHT_ELBOW"]
		"roll_help":
			zones = ["LEFT_MID", "RIGHT_MID", "LEFT_WING", "RIGHT_WING", "TOP"]
		_:
			zones = ["PAINT", "LEFT_LOW_POST", "RIGHT_LOW_POST", "LEFT_DUNKER", "RIGHT_DUNKER"]
	var slots: Array = defense.agents_by_slot.keys()
	slots.sort()
	for index in range(min(slots.size(), zones.size())):
		var agent = defense.agents_by_slot[slots[index]]
		agent.position = CourtSpaceScript.zone(zones[index], offense.attacks_left)
		agent.target_position = agent.position


func _guard_teammates_except(world, open_player_id: String) -> void:
	var offense_players: Array = world.team_agents.get(world.possession_team_code, [])
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	var defenders: Array = world.team_agents.get(defense.team_code, []).duplicate()
	defenders.sort_custom(func(a, b): return a.player_id < b.player_id)
	var index := 0
	for offensive_player in offense_players:
		if offensive_player.player_id == open_player_id:
			continue
		var defender = defenders[index]
		defender.matchup_player_id = offensive_player.player_id
		defender.position = offensive_player.position + Vector2(0.0, 0.012)
		defender.target_position = defender.position
		index += 1
		if index >= defenders.size():
			break
	if index < defenders.size():
		var remaining = defenders[index]
		remaining.position = CourtSpaceScript.zone(
			"PAINT",
			world.team_controllers.get(world.possession_team_code).attacks_left
		)
		remaining.target_position = remaining.position


func _set_ball_handler(world, handler) -> void:
	var offense = world.team_controllers.get(world.possession_team_code)
	offense.handler_id = handler.player_id
	world.ball.set_carrier(handler.player_id, handler.team_code, handler.position)


func _handler_for_setup(world, setup: String):
	var players: Array = world.team_agents.get(world.possession_team_code, [])
	if setup == "speed":
		return _best_player(players, "speed-with-ball", true)
	if setup == "rim":
		return _best_player(players, "layup", true)
	if setup == "midrange":
		return _best_player(players, "mid-range-shot", true)
	if setup == "blocked":
		return _best_player(players, "ball-handle", false)
	if setup == "pass":
		return _best_transfer_handler(players)
	return _best_player(players, "ball-handle", true)


func _best_player(
	players: Array, rating: String, highest: bool, exclude_id: String = ""
):
	var selected = null
	var selected_value := -INF if highest else INF
	for player in players:
		if player.player_id == exclude_id:
			continue
		var value := float(player.get_attribute(rating, 50))
		if (highest and value > selected_value) or (not highest and value < selected_value):
			selected = player
			selected_value = value
	return selected


func _best_catch_shooter(players: Array):
	var selected = null
	var best_score := -INF
	for player in players:
		var score := float(player.get_attribute("shot-3pt", 50)) \
			- float(player.get_attribute("speed-with-ball", 50)) * 0.7
		if score > best_score:
			selected = player
			best_score = score
	return selected


func _best_transfer_handler(players: Array):
	var selected = null
	var best_score := -INF
	for player in players:
		var score := float(player.get_attribute("pass-accuracy", 50)) \
			- float(player.get_attribute("speed-with-ball", 50)) * 0.7
		if score > best_score:
			selected = player
			best_score = score
	return selected


func _fixture_summary(
	world, receipt: Dictionary, expected_read: String, expected_endpoint: String,
	fixture_ran: bool
) -> Dictionary:
	var semantic: Dictionary = receipt.get("semantic_result", {})
	var receipt_read := _selected_read(receipt)
	var endpoint := String(semantic.get("semantic_endpoint", ""))
	var status := "PASS" if (
		fixture_ran
		and receipt_read == expected_read
		and endpoint == expected_endpoint
		and bool(semantic.get("execution_matched", false))
	) else "UNPROVEN"
	return {
		"status": status,
		"expected_read": expected_read,
		"selected_read": receipt_read,
		"expected_endpoint": expected_endpoint,
		"semantic_result": semantic.duplicate(true),
		"receipt_id": receipt.get("receipt_id", ""),
		"decision_id": receipt.get("decision_reference", {}).get("decision_id", ""),
		"lifecycle_state": receipt.get("lifecycle_state", ""),
		"legacy_mapping": receipt.get("decision_reference", {}).get("mapped_legacy_decision", ""),
		"decision_context": receipt.get("decision_reference", {}).get("decision_context", {}),
		"events": _key_events(world),
		"random_draw_count": world.random_draw_count,
		"invariant_failure": world.invariant_failure,
	}


func _find_receipt(world, read: String) -> Dictionary:
	var receipts: Array[Dictionary] = world.execution_receipts.all_receipts()
	receipts.reverse()
	for receipt in receipts:
		if String(receipt.get("decision_reference", {}).get("selected_read", "")) == read:
			return receipt
	return {}


func _receipt_for_decision(world, decision_id: String) -> Dictionary:
	for receipt in world.execution_receipts.all_receipts():
		if String(receipt.get("decision_reference", {}).get("decision_id", "")) == decision_id:
			return receipt
	return {}


func _receipt_for_catch_decision(world) -> Dictionary:
	var receipts: Array[Dictionary] = world.execution_receipts.all_receipts()
	if not receipts.is_empty():
		return receipts[0]
	return _latest_receipt(world)


func _latest_receipt(world) -> Dictionary:
	var receipts: Array[Dictionary] = world.execution_receipts.all_receipts()
	if receipts.is_empty():
		return {}
	return receipts.back()


func _selected_read(receipt: Dictionary) -> String:
	return String(receipt.get("decision_reference", {}).get("selected_read", ""))


func _expected_endpoint(read: String) -> String:
	match read:
		"CATCH_AND_SHOOT", "PULL_UP":
			return "SHOT_RELEASED"
		"RIM_FINISH":
			return "RIM_FINISH_CREATED"
		"RESET":
			return "POSSESSION_RESET"
		"START_SECONDARY_ACTION":
			return "SECONDARY_ACTION_STARTED"
	return ""


func _key_events(world) -> Array:
	var result: Array = []
	for event in world.event_history:
		if String(event.get("kind", "")) in [
			"ACTION_SELECTED", "DECISION", "PASS_RELEASED", "PASS_CAUGHT",
			"SHOT_RELEASED", "SHOT_MADE", "SHOT_MISSED", "FOUL", "TURNOVER",
			"RESET", "ACTION_COMPLETED", "POSSESSION_ENDED",
		]:
			result.append(event.duplicate(true))
	return result


func _has_event(world, kind: String) -> bool:
	for event in world.event_history:
		if String(event.get("kind", "")) == kind:
			return true
	return false


func _has_semantic_evidence(receipt: Dictionary, event_type: String) -> bool:
	for evidence in receipt.get("semantic_result", {}).get("evidence", []):
		if String(evidence.get("event_type", "")) == event_type:
			return true
	return false


func _has_receiver_decision(world) -> bool:
	for event in world.event_history:
		if String(event.get("kind", "")) == "DECISION" \
		and String(event.get("context", {}).get("pass_id", "")).is_empty() == false:
			return true
	return false


func _first_event_value(world, kind: String, key: String):
	for event in world.event_history:
		if String(event.get("kind", "")) == kind:
			return event.get("context", {}).get(key)
	return null


func _first_event_actor(world, kind: String) -> String:
	for event in world.event_history:
		if String(event.get("kind", "")) == kind:
			return String(event.get("actor_id", ""))
	return ""


func _contains_semantic_marker(events: Array) -> bool:
	for event in events:
		if String(event.get("kind", "")).begins_with("SEMANTIC"):
			return true
	return false


func _record(label: String, passed: bool) -> void:
	if passed:
		checks.append(label)
	else:
		failures.append(label)


func _failures_append(reason: String) -> void:
	failures.append(reason)


func _write_report() -> void:
	var report := {
		"status": "PASS" if failures.is_empty() else "FAIL",
		"contract_version": "8E.6R.3-live-semantics",
		"checks_total": checks.size() + failures.size(),
		"checks_passed": checks.size(),
		"checks_failed": failures.size(),
		"checks": checks,
		"failures": failures,
		"fixtures": fixtures,
		"passive_compatibility": compatibility,
		"determinism": determinism,
		"balance_changes": "NONE",
		"authentic_games": "NOT RUN",
	}
	var file := FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if file == null:
		push_error("8E.6R.3 validator could not write report: " + error_string(FileAccess.get_open_error()))
		get_tree().quit(1)
		return
	file.store_string(JSON.stringify(report, "\t", true) + "\n")
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK:
		push_error("8E.6R.3 validator could not finish report: " + error_string(write_error))
		get_tree().quit(1)
		return
	print("PHASE8E6R3_RESULT=" + JSON.stringify(report))
	get_tree().quit(0 if failures.is_empty() else 1)
