extends Node

const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const WorldScript = preload("res://game/realtime/real_time_court_world.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const DecisionModelScript = preload("res://game/realtime/real_time_decision_model.gd")
const REPORT_PATH := "user://phase8e6r31_capability_matrix.json"
const READS := [
	"CATCH_AND_SHOOT", "PULL_UP", "RIM_FINISH", "ATTACK_CLOSEOUT",
	"TURN_CORNER", "HIT_ROLLER", "KICK_OUT", "RESET", "START_SECONDARY_ACTION",
]
const CLASSES := {
	"CATCH_AND_SHOOT": "TERMINAL_ATTEMPT",
	"PULL_UP": "TERMINAL_ATTEMPT",
	"RIM_FINISH": "TERMINAL_ATTEMPT",
	"ATTACK_CLOSEOUT": "ATTACK",
	"TURN_CORNER": "ATTACK",
	"HIT_ROLLER": "TRANSFER",
	"KICK_OUT": "TRANSFER",
	"RESET": "RESET",
	"START_SECONDARY_ACTION": "RESET",
}

var failures: Array[String] = []
var fixtures: Dictionary = {}
var synthetic_contracts: Dictionary = {}
var per_read: Dictionary = {}
var passive_compatibility: Dictionary = {}
var determinism: Dictionary = {}
var pnr_audit: Dictionary = {}
var side_catch_audit: Dictionary = {}
var post_kick_audit: Dictionary = {}
var drive_kick_audit: Dictionary = {}
var checks: Array[Dictionary] = []
var pass_identity_audit: Dictionary = {}


func _ready() -> void:
	_run()


func _run() -> void:
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_fail("BasketballDataRepository is unavailable.")
		_write_report()
		return
	var inputs: Dictionary = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_fail(String(inputs.error))
		_write_report()
		return

	synthetic_contracts = _run_synthetic_contract_probes()
	fixtures["natural_baseline"] = _run_natural_baseline(inputs, repository, 8513100)
	fixtures["catch_and_shoot"] = _run_action_fixture(
		inputs, repository, "catch_and_shoot", 8513101, "PASS", "catch", 3.0, 420
	)
	fixtures["pull_up"] = _run_action_fixture(
		inputs, repository, "pull_up", 8513102, "ISOLATION", "pull_up", 18.0, 240
	)
	fixtures["rim_finish"] = _run_action_fixture(
		inputs, repository, "rim_finish", 8513103, "DRIVE", "rim_finish", 24.0, 300
	)
	fixtures["attack_closeout"] = _run_action_fixture(
		inputs, repository, "attack_closeout", 8513104, "PASS", "closeout", 24.0, 420
	)
	fixtures["turn_corner"] = _run_action_fixture(
		inputs, repository, "turn_corner", 8513105, "DRIVE", "turn_corner", 24.0, 360
	)
	fixtures["handler_kick_out"] = _run_action_fixture(
		inputs, repository, "handler_kick_out", 8513106, "DRIVE", "handler_kick_out", 24.0, 420
	)
	fixtures["reset"] = _run_action_fixture(
		inputs, repository, "reset", 8513107, "ISOLATION", "reset", 24.0, 420
	)
	fixtures["receiver_kick_out"] = _run_side_catch_fixture(
		inputs, repository, 850201, "RIGHT_CORNER", 24.0, false, true
	)
	fixtures["receiver_kick_out_closeout"] = _run_side_catch_fixture(
		inputs, repository, 850202, "RIGHT_CORNER", 24.0, true, true
	)
	fixtures["pick_and_roll_chain"] = _run_pnr_fixture(inputs, repository, 850701)
	fixtures["post_kick_out_chain"] = _run_post_fixture(inputs, repository, 850703)

	pnr_audit = _classify_pnr_chain(fixtures.pick_and_roll_chain)
	post_kick_audit = _classify_post_chain(fixtures.post_kick_out_chain)
	drive_kick_audit = _classify_drive_kick(fixtures.receiver_kick_out)
	side_catch_audit = _analyze_receiver_kick_out(fixtures.receiver_kick_out)
	passive_compatibility = _run_compatibility_check(inputs, repository)
	determinism = _run_determinism_check(inputs, repository)
	_build_read_matrix()
	_validate_report_consistency()
	_write_report()


func _run_synthetic_contract_probes() -> Dictionary:
	var model = DecisionModelScript.new()
	var result := {}
	var mappings: Dictionary = {}
	for read in READS:
		mappings[read] = model.legacy_decision_for_read(read)
	for read in READS:
		var context := _synthetic_context(read)
		var scores := {
			"SHOOT_DECISION_REQUESTED": 0.1,
			"PULL_UP": 0.1,
			"DRIVE": 0.1,
			"PASS_ROLLER": 0.1,
			"KICK_OUT": 0.1,
			"RESET": 0.1,
		}
		var legacy_key := String(mappings[read])
		scores[legacy_key] = 10.0
		var contract: Dictionary = model.build_read_react_contract(context, scores)
		var candidate := _candidate(contract, read)
		result[read] = {
			"authenticity": "SYNTHETIC_CONTRACT",
			"candidate_legal": bool(candidate.get("legal", false)),
			"selected_read": String(contract.get("selected_read", "")),
			"contract_selectable": (
				bool(candidate.get("legal", false))
				and String(contract.get("selected_read", "")) == read
			),
			"legacy_mapping": String(candidate.get("legacy_decision", "")),
			"candidate_class": String(candidate.get("class", "")),
			"candidate_target_role": String(candidate.get("target_role", "")),
			"candidate_expected_endpoint": String(candidate.get("expected_endpoint", "")),
			"tie_break": contract.get("tie_break", {}).duplicate(true),
			"context": context,
		}
	return result


func _synthetic_context(read: String) -> Dictionary:
	var rim := CourtSpaceScript.rim(true)
	var handler_position := CourtSpaceScript.zone("LEFT_WING", true)
	var shot_points := 2
	if read == "CATCH_AND_SHOOT":
		shot_points = 3
	elif read == "RIM_FINISH":
		handler_position = CourtSpaceScript.zone("PAINT", true)
	elif read == "PULL_UP":
		handler_position = CourtSpaceScript.zone("LEFT_MID", true)
	return {
		"contract_version": "8E.6R.1-read-react-spine",
		"decision_id": "synthetic:" + read,
		"clock_phase": "LATE",
		"shot_context": {
			"eligible": true,
			"shot_points": shot_points,
			"desirable": true,
			"zone": CourtSpaceScript.shot_zone(handler_position, true),
			"rating": 80.0,
			"rating_source": {"status": "DIRECT", "source": "synthetic fixture"},
		},
		"advantage": {
			"level": "GOOD",
			"score": 1.0,
			"owner_type": "HANDLER",
			"owner_id": "synthetic-handler",
			"type": "OPEN_LANE",
			"location": "LEFT_WING",
			"clock_phase": "LATE",
		},
		"handler_position": [handler_position.x, handler_position.y],
		"rim_position": [rim.x, rim.y],
		"candidate_capabilities": {
			"possession_controlled": true,
			"roller_available": true,
			"kick_out_available": true,
			"reset_legal": true,
			"teammate_available": true,
			"explicit_closeout": read == "ATTACK_CLOSEOUT",
			"closeout_state": "CLOSING_HARD" if read == "ATTACK_CLOSEOUT" else "",
		},
	}


func _run_natural_baseline(inputs: Dictionary, repository, seed: int) -> Dictionary:
	var world = _new_world(inputs, repository, seed, true)
	if world == null:
		return {"authenticity": "LIVE_NATURAL", "error": "World configuration failed."}
	world.world_phase = "TRANSITION"
	for _tick in range(900):
		world.advance_ticks(1)
		if world.invariant_failure != "":
			break
	var result := _world_result(world, "LIVE_NATURAL")
	world.free()
	return result


func _run_action_fixture(
	inputs: Dictionary, repository, fixture_id: String, seed: int,
	scenario: String, setup: String, shot_clock: float, max_ticks: int,
	semantic_enabled: bool = true
) -> Dictionary:
	var world = _new_world(inputs, repository, seed, semantic_enabled)
	if world == null:
		return {"fixture_id": fixture_id, "authenticity": "CONTROLLED_LIVE", "error": "World configuration failed."}
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	var handler = _handler_for_setup(world, setup)
	if handler == null:
		world.free()
		return {"fixture_id": fixture_id, "authenticity": "CONTROLLED_LIVE", "error": "Handler unavailable."}
	_prepare_live_layout(world, handler, setup)
	world.game_authority.game.shot_clock_seconds = shot_clock
	if not world.start_scenario(scenario, "drop" if scenario == "PICK_AND_ROLL" else ""):
		world.free()
		return {"fixture_id": fixture_id, "authenticity": "CONTROLLED_LIVE", "error": "Scenario could not start."}
	var action_configured := false
	var first_decision_tick := -1
	var previous_event_count: int = world.event_history.size()
	for _tick in range(max_ticks):
		world.advance_ticks(1)
		var action = offense.active_team_action
		if action != null and not action_configured:
			_configure_live_action(world, action, setup)
			action_configured = true
		for event_index in range(previous_event_count, world.event_history.size()):
			var event: Dictionary = world.event_history[event_index]
			if String(event.get("kind", "")) == "DECISION" and first_decision_tick < 0:
				first_decision_tick = int(event.get("tick", world.tick_index))
		previous_event_count = world.event_history.size()
		if not world.invariant_failure.is_empty():
			break
		if world.scenario_completed:
			break
		if first_decision_tick >= 0 and world.tick_index - first_decision_tick >= 180:
			break
	var result := _world_result(world, "CONTROLLED_LIVE")
	result["fixture_id"] = fixture_id
	result["setup"] = setup
	result["scenario"] = scenario
	result["shot_clock_configured"] = shot_clock
	world.free()
	return result


func _run_side_catch_fixture(
	inputs: Dictionary, repository, seed: int, zone: String, shot_clock: float,
	closeout: bool, semantic_enabled: bool
) -> Dictionary:
	var world = _new_world(inputs, repository, seed, semantic_enabled)
	if world == null:
		return {"fixture_id": "receiver_kick_out", "authenticity": "CONTROLLED_LIVE", "error": "World configuration failed."}
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	var handler = _best_player(world.team_agents[offense.team_code], "pass-accuracy", true)
	if handler == null:
		world.free()
		return {"fixture_id": "receiver_kick_out", "authenticity": "CONTROLLED_LIVE", "error": "Handler unavailable."}
	_prepare_live_layout(world, handler, "side_catch")
	world.game_authority.game.shot_clock_seconds = shot_clock
	var scenario := "DRIVE_AND_KICK" if zone.ends_with("CORNER") else "PASS"
	if not world.start_scenario(scenario):
		world.free()
		return {"fixture_id": "receiver_kick_out", "authenticity": "CONTROLLED_LIVE", "error": "Scenario could not start."}
	var action_configured := false
	for _tick in range(520):
		world.advance_ticks(1)
		var action = offense.active_team_action
		if action != null and not action_configured:
			var receiver = offense.agents_by_slot.get("SG")
			if receiver != null and receiver.player_id != handler.player_id:
				var target := CourtSpaceScript.zone(zone, offense.attacks_left)
				handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
				handler.target_position = handler.position
				receiver.position = target
				receiver.target_position = target
				receiver.role = "SPACER"
				action.receiver_id = receiver.player_id
				for teammate in world.team_agents[offense.team_code]:
					if teammate != handler and teammate != receiver:
						teammate.position = CourtSpaceScript.rim(offense.attacks_left) \
							+ Vector2(0.08 if offense.attacks_left else -0.08, 0.0)
						teammate.target_position = teammate.position
				for defender_agent in world.team_agents[defense.team_code]:
					defender_agent.position = CourtSpaceScript.rim(offense.attacks_left) \
						+ Vector2(0.08 if offense.attacks_left else -0.08, 0.02)
					defender_agent.target_position = defender_agent.position
				if closeout:
					var matchup = world.agents_by_id.get(
						world._defender_for_matchup(defense, receiver.player_id)
					)
					if matchup != null:
						matchup.position = target + Vector2(
							0.0, 0.22 if target.y < 0.5 else -0.22
						)
						matchup.target_position = matchup.position
				_set_ball_handler(world, handler)
				world.game_authority.game.shot_clock_seconds = shot_clock
				action_configured = true
		var pass_releases := _events_of_kind(world.event_history, "PASS_RELEASED")
		if pass_releases.size() >= 2:
			break
		if not world.invariant_failure.is_empty():
			break
	var result := _world_result(world, "CONTROLLED_LIVE")
	result["fixture_id"] = "receiver_kick_out_closeout" if closeout \
		else "receiver_kick_out"
	result["zone"] = zone
	result["closeout_fixture"] = closeout
	result["shot_clock_configured"] = shot_clock
	result["opportunity_snapshots"] = _receiver_opportunity_snapshots(
		world, result.get("events", [])
	)
	world.free()
	return result


func _receiver_opportunity_snapshots(world, events: Array) -> Dictionary:
	var releases := _events_of_kind(events, "PASS_RELEASED")
	var selected_receipt: Dictionary = {}
	for receipt in world.execution_receipts.all_receipts():
		if String(receipt.get("decision_reference", {}).get("selected_read", "")) == "KICK_OUT":
			selected_receipt = receipt
			break
	var decision_id := String(
		selected_receipt.get("decision_reference", {}).get("decision_id", "")
	)
	var current_id := String(
		selected_receipt.get("decision_reference", {}).get("decision_context", {}).get(
			"handler_id", ""
		)
	)
	var next_release: Dictionary = {}
	var first_id := _first_pass_id(releases)
	for release in releases:
		var context: Dictionary = release.get("context", {})
		if String(context.get("source_id", "")) == current_id \
		and String(context.get("pass_id", "")) != first_id:
			next_release = release
			break
	var target_id := String(
		next_release.get("context", {}).get("intended_receiver_id", "")
	)
	var current_agent = world.agents_by_id.get(current_id)
	var target_agent = world.agents_by_id.get(target_id)
	return {
		"decision_id": decision_id,
		"current_receiver_id": current_id,
		"current_opportunity": _shot_opportunity_for_live(world, current_agent),
		"target_id": target_id,
		"target_opportunity": _shot_opportunity_for_live(world, target_agent),
	}


func _shot_opportunity_for_live(world, agent) -> Dictionary:
	if agent == null:
		return {"status": "UNAVAILABLE", "rating": _unavailable(), "rating_source": _unavailable()}
	var offense = world.team_controllers.get(agent.team_code)
	var defenders: Array = world.team_agents.get(
		world._opponent_team_code(agent.team_code), []
	)
	var rim := CourtSpaceScript.rim(offense.attacks_left)
	var shot_points := CourtSpaceScript.shot_value(agent.position, offense.attacks_left)
	var model = DecisionModelScript.new()
	var desirability: Dictionary = model.evaluate_shot_desirability(
		agent, defenders, rim, shot_points,
		float(world.game_authority.game.shot_clock_seconds), offense.coaching
	)
	var rating_key := String(desirability.get("rating_key", ""))
	var nearest = world._nearest_defender_in_feet(agent.position, defenders)
	return {
		"status": "OBSERVED",
		"player_id": agent.player_id,
		"zone": CourtSpaceScript.shot_zone(agent.position, offense.attacks_left),
		"shot_points": shot_points,
		"position": [agent.position.x, agent.position.y],
		"rating": {
			"value": agent.get_attribute(rating_key, 50),
			"provenance": agent.attribute_source(rating_key).get("status", "UNKNOWN"),
			"source": agent.attribute_source(rating_key),
		},
		"rating_source": agent.attribute_source(rating_key),
		"shot_context": desirability,
		"nearest_defender_id": nearest.player_id if nearest != null else "",
		"defender_distance_feet": (
			CourtSpaceScript.distance_feet(agent.position, nearest.position)
			if nearest != null else null
		),
		"clock_seconds": world.game_authority.game.shot_clock_seconds,
	}


func _run_pnr_fixture(inputs: Dictionary, repository, seed: int) -> Dictionary:
	var world = _new_world(inputs, repository, seed, true)
	if world == null:
		return {"fixture_id": "pick_and_roll_chain", "authenticity": "CONTROLLED_LIVE", "error": "World configuration failed."}
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	offense.coaching.value_ball = true
	if not world.start_scenario("PICK_AND_ROLL", "drop"):
		world.free()
		return {"fixture_id": "pick_and_roll_chain", "authenticity": "CONTROLLED_LIVE", "error": "Scenario could not start."}
	var action = null
	for _tick in range(300):
		world.advance_ticks(1)
		action = offense.active_team_action
		if action != null:
			break
	if action != null:
		var roller = world.agents_by_id.get(action.roller_id)
		if roller != null:
			roller.attributes["shot-3pt"] = 90
		var handler = world.agents_by_id.get(action.handler_id)
		if handler != null:
			handler.attributes["speed-with-ball"] = 20
			handler.attributes["pass-accuracy"] = 100
		for defender_agent in world.team_agents[defense.team_code]:
			var matchup = world.agents_by_id.get(defender_agent.matchup_player_id)
			if matchup != null:
				defender_agent.position = CourtSpaceScript.orient(
					Vector2(0.90, 0.5), offense.attacks_left
				) if matchup.player_id == action.roller_id else defender_agent.target_position
				defender_agent.target_position = defender_agent.position
	for _tick in range(1500):
		var previous_event_count: int = world.event_history.size()
		world.advance_ticks(1)
		for event_index in range(previous_event_count, world.event_history.size()):
			var event: Dictionary = world.event_history[event_index]
			var context: Dictionary = event.get("context", {})
			if String(event.get("kind", "")) == "PASS_RELEASED" \
			and String(context.get("purpose", "")) == "RESET_REVERSAL":
				if not world.has_meta("phase8e6r31_action_snapshots"):
					world.set_meta("phase8e6r31_action_snapshots", {})
				var action_snapshots: Dictionary = world.get_meta("phase8e6r31_action_snapshots")
				var active_action = offense.active_team_action
				action_snapshots[String(context.get("pass_id", ""))] = (
					active_action.snapshot() if active_action != null else {}
				)
				action_snapshots[String(context.get("pass_id", ""))]["shot_clock"] = (
					world.game_authority.game.shot_clock_seconds
				)
				world.set_meta("phase8e6r31_action_snapshots", action_snapshots)
		if not world.invariant_failure.is_empty():
			break
	var result := _world_result(world, "CONTROLLED_LIVE")
	result["fixture_id"] = "pick_and_roll_chain"
	result["action_snapshots"] = world.get_meta(
		"phase8e6r31_action_snapshots", {}
	)
	result["fixture_rating_override"] = {
		"handler_speed_with_ball": 20,
		"handler_pass_accuracy": 100,
		"roller_shot_3pt": 90,
	}
	result["coaching_value_ball"] = true
	result["shot_clock_at_end"] = world.game_authority.game.shot_clock_seconds
	world.free()
	return result


func _run_post_fixture(inputs: Dictionary, repository, seed: int) -> Dictionary:
	var world = _new_world(inputs, repository, seed, true)
	if world == null:
		return {"fixture_id": "post_kick_out_chain", "authenticity": "CONTROLLED_LIVE", "error": "World configuration failed."}
	if not world.start_scenario("POST"):
		world.free()
		return {"fixture_id": "post_kick_out_chain", "authenticity": "CONTROLLED_LIVE", "error": "Scenario could not start."}
	var entry_observed := false
	for _tick in range(900):
		world.advance_ticks(1)
		if not entry_observed and _events_match(
			world.event_history, "PASS_CAUGHT", "POST_ENTRY"
		):
			entry_observed = true
			var offense = world.team_controllers.get(world.possession_team_code)
			var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
			offense.coaching.value_ball = true
			world.game_authority.game.shot_clock_seconds = 5.0
			var rim := CourtSpaceScript.rim(offense.attacks_left)
			var defenders: Array = world.team_agents.get(defense.team_code, [])
			for index in range(defenders.size()):
				defenders[index].position = rim + Vector2(
					0.06 if offense.attacks_left else -0.06, (index - 2) * 0.02
				)
				defenders[index].target_position = defenders[index].position
		elif entry_observed and _has_event(world.event_history, "SHOT_RELEASED"):
			break
		if not world.invariant_failure.is_empty():
			break
	var result := _world_result(world, "CONTROLLED_LIVE")
	result["fixture_id"] = "post_kick_out_chain"
	result["post_entry_observed"] = entry_observed
	world.free()
	return result


func _prepare_live_layout(world, handler, setup: String) -> void:
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	var zones := {
		"PG": "TOP", "SG": "RIGHT_WING", "SF": "LEFT_WING",
		"PF": "RIGHT_ELBOW", "C": "LEFT_LOW_POST",
	}
	for agent in world.team_agents.get(offense.team_code, []):
		var zone := String(zones.get(String(agent.slot), "TOP"))
		agent.position = CourtSpaceScript.zone(zone, offense.attacks_left)
		agent.target_position = agent.position
	for defender_agent in world.team_agents.get(defense.team_code, []):
		defender_agent.position = CourtSpaceScript.zone("BACK_CENTER", offense.attacks_left)
		defender_agent.target_position = defender_agent.position
	match setup:
		"catch", "side_catch":
			handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
		"pull_up":
			handler.position = CourtSpaceScript.zone("LEFT_MID", offense.attacks_left)
			handler.attributes["speed-with-ball"] = 0
			handler.attributes["mid-range-shot"] = 0
			for teammate in world.team_agents[offense.team_code]:
				if teammate != handler:
					teammate.role = "OFF_BALL"
			var close_defender = world.team_agents[defense.team_code][0]
			close_defender.position = handler.position + Vector2(0.0, 0.02)
			close_defender.target_position = close_defender.position
			for index in range(1, world.team_agents[defense.team_code].size()):
				var rim_side = world.team_agents[defense.team_code][index]
				rim_side.position = CourtSpaceScript.zone(
					["BACK_LEFT", "BACK_RIGHT", "MIDCOURT_UP", "MIDCOURT_DOWN"][index - 1],
					offense.attacks_left
				)
				rim_side.target_position = rim_side.position
		"rim_finish":
			handler.position = CourtSpaceScript.zone("PAINT", offense.attacks_left)
			for defender_agent in world.team_agents[defense.team_code]:
				defender_agent.position = CourtSpaceScript.zone("BACK_CENTER", offense.attacks_left)
				defender_agent.target_position = defender_agent.position
		"turn_corner":
			handler.position = CourtSpaceScript.zone("LEFT_WING", offense.attacks_left)
			offense.coaching.offensive_philosophy = "paint"
			for defender_agent in world.team_agents[defense.team_code]:
				defender_agent.position = CourtSpaceScript.zone("BACK_CENTER", offense.attacks_left)
				defender_agent.target_position = defender_agent.position
		"closeout":
			handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
		"handler_kick_out":
			handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
			handler.attributes["speed-with-ball"] = 20
			for defender_agent in world.team_agents[defense.team_code]:
				defender_agent.position = CourtSpaceScript.zone("PAINT", offense.attacks_left)
				defender_agent.target_position = defender_agent.position
		"reset":
			handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
			handler.attributes["speed-with-ball"] = 0
			offense.coaching.offensive_philosophy = "balanced"
			for defender_agent in world.team_agents[defense.team_code]:
				defender_agent.position = CourtSpaceScript.zone("PAINT", offense.attacks_left)
				defender_agent.target_position = defender_agent.position
		"pnr":
			handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
			for defender_agent in world.team_agents[defense.team_code]:
				defender_agent.position = CourtSpaceScript.zone("LEFT_MID", offense.attacks_left)
				defender_agent.target_position = defender_agent.position
	handler.target_position = handler.position
	_set_ball_handler(world, handler)


func _configure_live_action(world, action, setup: String) -> void:
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	if setup == "catch":
		var shooter = _best_player(
			world.team_agents[offense.team_code], "shot-3pt", true, action.handler_id
		)
		if shooter != null:
			shooter.role = "SPACER"
			shooter.attributes["speed-with-ball"] = 0
			shooter.position = CourtSpaceScript.zone("RIGHT_CORNER", offense.attacks_left)
			shooter.target_position = shooter.position
			action.receiver_id = shooter.player_id
		var rim := CourtSpaceScript.rim(offense.attacks_left)
		var shooter_position: Vector2 = shooter.position if shooter != null else rim
		for index in range(world.team_agents[defense.team_code].size()):
			var defender_agent = world.team_agents[defense.team_code][index]
			defender_agent.position = shooter_position.lerp(rim, 0.5) if index == 0 \
				else Vector2(0.82, 0.82 - (index - 1) * 0.08)
			defender_agent.target_position = defender_agent.position
		offense.coaching.value_ball = true
	elif setup in ["pull_up", "reset"]:
		var handler = world.agents_by_id.get(action.handler_id)
		if handler != null:
			handler.attributes["ball-handle"] = 100
			handler.attributes["speed-with-ball"] = 0
		for teammate in world.team_agents[offense.team_code]:
			if teammate.player_id != action.handler_id:
				teammate.role = "OFF_BALL"
		if setup == "pull_up":
			var close_defender = world.team_agents[defense.team_code][0]
			if handler != null:
				close_defender.position = handler.position + Vector2(0.03, 0.0)
				close_defender.target_position = close_defender.position
		else:
			offense.coaching.pace = "slow"
			for index in range(world.team_agents[defense.team_code].size()):
				var defender_agent = world.team_agents[defense.team_code][index]
				var target = world.team_agents[offense.team_code][index]
				defender_agent.position = target.position + Vector2(0.015, 0.0)
				defender_agent.target_position = defender_agent.position
	elif setup == "closeout":
		var shooter = offense.agents_by_slot.get("SG")
		if shooter != null and shooter.player_id != action.handler_id:
			shooter.role = "SPACER"
			shooter.position = CourtSpaceScript.zone("RIGHT_WING", offense.attacks_left)
			shooter.target_position = shooter.position
			action.receiver_id = shooter.player_id
			var matchup = world.agents_by_id.get(
				world._defender_for_matchup(defense, shooter.player_id)
			)
			if matchup != null:
				matchup.position = shooter.position + Vector2(0.0, 0.025)
				matchup.target_position = matchup.position
	elif setup == "pnr":
		var roller = world.agents_by_id.get(action.roller_id)
		if roller != null:
			roller.position = CourtSpaceScript.zone("PAINT", offense.attacks_left)
			roller.target_position = roller.position
			roller.role = "ROLL"


func _run_compatibility_check(inputs: Dictionary, repository) -> Dictionary:
	var disabled := _run_side_catch_fixture(
		inputs, repository, 8513201, "RIGHT_CORNER", 3.0, false, false
	)
	var enabled := _run_side_catch_fixture(
		inputs, repository, 8513201, "RIGHT_CORNER", 3.0, false, true
	)
	if disabled.has("error") or enabled.has("error"):
		return {
			"status": "FAIL",
			"disabled_error": disabled.get("error", ""),
			"enabled_error": enabled.get("error", ""),
		}
	var comparisons := {
		"decisions_identical": disabled.get("decision_signatures", []) == enabled.get("decision_signatures", []),
		"event_history_identical": disabled.get("events", []) == enabled.get("events", []),
		"event_order_identical": disabled.get("event_sequences", []) == enabled.get("event_sequences", []),
		"game_state_identical": disabled.get("snapshot", {}) == enabled.get("snapshot", {}),
		"score_identical": disabled.get("authority", {}).get("score_map", {}) \
			== enabled.get("authority", {}).get("score_map", {}),
		"stats_identical": disabled.get("authority", {}) == enabled.get("authority", {}),
		"possession_identical": disabled.get("possession_id") == enabled.get("possession_id"),
		"ball_owner_identical": disabled.get("ball_owner_id") == enabled.get("ball_owner_id"),
		"outcomes_identical": disabled.get("outcomes", []) == enabled.get("outcomes", []),
		"rng_identical": disabled.get("random_draw_count") == enabled.get("random_draw_count"),
		"semantic_markers_in_legacy_events": _has_semantic_marker(enabled.get("events", [])),
		"rng_disabled": disabled.get("random_draw_count"),
		"rng_enabled": enabled.get("random_draw_count"),
	}
	var compatible := true
	for key in [
		"decisions_identical", "event_history_identical", "event_order_identical",
		"game_state_identical", "score_identical", "stats_identical",
		"possession_identical", "ball_owner_identical", "outcomes_identical",
		"rng_identical",
	]:
		compatible = compatible and bool(comparisons.get(key, false))
	compatible = compatible and not bool(comparisons.semantic_markers_in_legacy_events)
	comparisons["status"] = "PASS" if compatible else "FAIL"
	comparisons["fixture"] = "controlled live corner pass, seed 8513201, 3-second clock"
	return comparisons


func _run_determinism_check(inputs: Dictionary, repository) -> Dictionary:
	var first := _run_action_fixture(
		inputs, repository, "determinism_first", 8513301, "ISOLATION", "pull_up", 18.0, 240
	)
	var second := _run_action_fixture(
		inputs, repository, "determinism_repeat", 8513301, "ISOLATION", "pull_up", 18.0, 240
	)
	if first.has("error") or second.has("error"):
		return {
			"status": "FAIL",
			"first_error": first.get("error", ""),
			"second_error": second.get("error", ""),
		}
	var same_decisions: bool = first.get("decision_signatures", []) == second.get("decision_signatures", [])
	var same_events: bool = first.get("events", []) == second.get("events", [])
	var same_receipts: bool = first.get("receipts", []) == second.get("receipts", [])
	var same_semantics: bool = first.get("semantic_signatures", []) == second.get("semantic_signatures", [])
	var same_rng: bool = first.get("random_draw_count") == second.get("random_draw_count")
	return {
		"status": "PASS" if same_decisions and same_events and same_receipts \
			and same_semantics and same_rng else "FAIL",
		"fixture": "controlled live pull-up context, seed 8513301",
		"selected_reads_identical": same_decisions,
		"legacy_decisions_identical": same_decisions,
		"receipts_identical": same_receipts,
		"semantic_observations_identical": same_semantics,
		"events_identical": same_events,
		"rng_identical": same_rng,
		"rng_first": first.get("random_draw_count"),
		"rng_repeat": second.get("random_draw_count"),
	}


func _build_read_matrix() -> void:
	for read in READS:
		per_read[read] = _classify_read(read)


func _classify_read(read: String) -> Dictionary:
	var synthetic: Dictionary = synthetic_contracts.get(read, {})
	var preferred_fixture := _preferred_fixture(read)
	var live_matches: Array[Dictionary] = []
	for fixture_key in fixtures:
		var fixture: Dictionary = fixtures[fixture_key]
		for receipt in fixture.get("receipts", []):
			if String(receipt.get("decision_reference", {}).get("selected_read", "")) == read:
				live_matches.append({
					"fixture_id": String(fixture.get("fixture_id", fixture_key)),
					"authenticity": fixture.get("authenticity", "UNKNOWN"),
					"receipt": receipt,
					"events": fixture.get("events", []),
				})
	live_matches.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		return _fixture_priority(String(left.get("fixture_id", "")), preferred_fixture) \
			> _fixture_priority(String(right.get("fixture_id", "")), preferred_fixture)
	)
	var selected := not live_matches.is_empty()
	var best_match: Dictionary = live_matches[0] if selected else {}
	var receipt: Dictionary = best_match.get("receipt", {})
	var dispatch: Dictionary = receipt.get("legacy_dispatch_reference", {})
	var semantic: Dictionary = receipt.get("semantic_result", {})
	var events: Array = best_match.get("events", [])
	var candidate_legal := bool(synthetic.get("candidate_legal", false))
	var synthetic_selectable := bool(synthetic.get("contract_selectable", false))
	var live_candidate_legal := false
	var live_candidate_observed := false
	var candidate_observations: Array[Dictionary] = []
	for fixture_key in fixtures:
		var fixture: Dictionary = fixtures[fixture_key]
		if String(fixture.get("authenticity", "")) not in ["CONTROLLED_LIVE", "LIVE_NATURAL"]:
			continue
		for live_receipt in fixture.get("receipts", []):
			var decision := _matching_decision_event(
				fixture.get("events", []), live_receipt
			)
			if decision.is_empty():
				continue
			var contract: Dictionary = _contract_from_live_receipt(live_receipt, decision)
			if contract.is_empty():
				continue
			var candidate := _candidate(contract, read)
			var observation := {
				"fixture_id": String(fixture.get("fixture_id", fixture_key)),
				"decision_id": live_receipt.get("decision_reference", {}).get("decision_id", ""),
				"selected_read": live_receipt.get("decision_reference", {}).get("selected_read", ""),
				"candidate_present": not candidate.is_empty(),
				"candidate_legal": bool(candidate.get("legal", false)),
				"candidate": candidate,
			}
			candidate_observations.append(observation)
			live_candidate_legal = live_candidate_legal or bool(candidate.get("legal", false))
			live_candidate_observed = true
	var attempted_live_fixtures := _fixtures_attempting_read(read)
	var selected_read_status := "PROVEN" if selected else (
		"BLOCKED_BY_COMPETING_READ" if live_candidate_legal else (
			"NOT_SELECTABLE" if _structurally_unselectable(read, synthetic) \
				or (read == "ATTACK_CLOSEOUT" and live_candidate_observed) else "UNPROVEN"
		)
	)
	var mapping := String(DecisionModelScript.new().legacy_decision_for_read(read))
	var execution_entry := _execution_entry(mapping, read)
	var endpoint_proven := false
	var terminal_observed := false
	var continuation_observed := false
	var possession_survived: Variant = "UNKNOWN"
	var new_boundary: Variant = "UNKNOWN"
	var identity_integrity: Variant = "UNKNOWN"
	var creation_integrity: Variant = "UNKNOWN"
	var semantic_match: Variant = "UNKNOWN"
	if selected:
		endpoint_proven = _minimum_endpoint_proven(read, events, receipt)
		terminal_observed = _has_event(events, "SHOT_RELEASED")
		continuation_observed = bool(semantic.get("continuation_observed", false))
		possession_survived = _receipt_possession_survived(receipt, events)
		new_boundary = _receipt_new_boundary(receipt, events)
		identity_integrity = _receipt_identity_integrity(receipt, events)
		creation_integrity = _receipt_creation_integrity(receipt, events)
		semantic_match = _receipt_semantic_match(receipt, events, read)
	var distinct_entry := _distinct_execution_entry(read)
	var semantic_loss := _semantic_loss(read, mapping, dispatch, selected)
	var classification := _primary_classification(
		read, selected, endpoint_proven, distinct_entry,
		semantic_loss, synthetic_selectable, live_candidate_legal
	)
	var execution_status := "UNPROVEN"
	if endpoint_proven:
		execution_status = "PROVEN"
	elif selected and _has_execution_start(read, events):
		execution_status = "PARTIAL"
	elif classification == "NOT_EXPRESSIBLE":
		execution_status = "NOT_EXPRESSIBLE"
	var selection_status := selected_read_status
	var best_context: Dictionary = receipt.get("decision_reference", {}).get("decision_context", {})
	var live_candidate: Dictionary = {}
	for observation in candidate_observations:
		if bool(observation.get("candidate_present", false)):
			live_candidate = observation.get("candidate", {})
			break
	var evidence: Array = []
	for live_match in live_matches:
		evidence.append(_evidence_reference(
			live_match.get("fixture_id", ""),
			live_match.get("authenticity", ""),
			live_match.get("receipt", {})
		))
	var selected_decision_id = _provenance_field(
		receipt.get("decision_reference", {}).get("decision_id"),
		"DERIVED" if selected else "UNAVAILABLE",
		"R.1 contract identity" if selected else ""
	)
	var selected_receipt_id = _provenance_field(
		receipt.get("receipt_id"),
		"DERIVED" if selected else "UNAVAILABLE",
		"R.2 SHA-256 receipt identity" if selected else ""
	)
	var expected_endpoint := _expected_endpoint(read)
	var observed_endpoint := _observed_endpoint(read, events)
	if observed_endpoint == "UNPROVEN":
		observed_endpoint = String(semantic.get("semantic_endpoint", "UNPROVEN"))
	var shot_context: Dictionary = best_context.get("shot_context", {})
	var rating_source: Dictionary = shot_context.get("rating_source", {})
	var rating_provenance := String(rating_source.get("status", "UNAVAILABLE")).to_upper()
	var rating := _provenance_field(
		shot_context.get("rating"),
		rating_provenance if rating_provenance in ["DIRECT", "DERIVED", "FALLBACK"] else "UNAVAILABLE",
		String(rating_source.get("source_key", ""))
	)
	return {
		"read": read,
		"read_class": CLASSES[read],
		"synthetic_contract_selectable": synthetic_selectable,
		"live_naturally_selectable": selected,
		"natural_live_selection_status": selection_status,
		"selected_decision_id": selected_decision_id,
		"selected_receipt_id": selected_receipt_id,
		"selected_fixture": best_match.get("fixture_id", "UNAVAILABLE"),
		"legacy_mapping": _provenance_field(mapping, "OBSERVED", "RealTimeDecisionModel.legacy_decision_for_read"),
		"shot_zone": shot_context.get("zone", _unavailable()),
		"shot_rating": rating,
		"shot_rating_source": rating_source if not rating_source.is_empty() else _unavailable(),
		"execution_entry": execution_entry,
		"execution_phases_observed": _execution_phases(read, events),
		"minimum_expected_endpoint": expected_endpoint,
		"minimum_endpoint_observed": observed_endpoint if endpoint_proven else "UNPROVEN",
		"downstream_branches_observed": _downstream_branches(events, receipt),
		"possession_survived": possession_survived,
		"new_decision_boundary_observed": new_boundary,
		"action_number_advanced": _action_number_advanced_from_receipt(receipt, events),
		"terminal_attempt_observed": terminal_observed,
		"continuation_observed": continuation_observed,
		"identity_integrity": identity_integrity,
		"creation_source_integrity": creation_integrity,
		"semantic_match": semantic_match,
		"semantic_information_loss": semantic_loss,
		"primary_classification": classification,
		"selection_status": selection_status,
		"execution_status": execution_status,
		"continuation_capable": _continuation_capable(read, events),
		"terminal_capable": _terminal_capable(read, endpoint_proven, events),
		"receipt_supported": selected and not receipt.is_empty(),
		"production_ready_semantics": classification == "NATIVE" \
			and bool(semantic_match) and endpoint_proven,
		"candidate_evidence": {
			"synthetic_candidate_legal": candidate_legal,
			"synthetic_selected_read": synthetic.get("selected_read", ""),
			"live_candidate_legal": live_candidate_legal,
			"live_candidate": live_candidate,
			"live_candidate_observations": candidate_observations,
		},
		"classification_evidence": evidence,
		"blocking_limitation": _blocking_limitation(read, classification, synthetic, selected),
		"future_repair_area": _future_repair_area(read, classification),
		"decision_context": best_context if selected else _unavailable(),
		"execution_evidence": {
			"fixture_id": best_match.get("fixture_id", "UNAVAILABLE"),
			"authenticity": best_match.get("authenticity", "UNKNOWN"),
			"selected_read": read if selected else "UNAVAILABLE",
			"semantic_result": semantic if selected else _unavailable(),
			"relevant_events": _relevant_events(events),
		},
		"attempted_live_fixtures": attempted_live_fixtures,
	}


func _preferred_fixture(read: String) -> String:
	match read:
		"CATCH_AND_SHOOT":
			return "catch_and_shoot"
		"PULL_UP":
			return "pull_up"
		"RIM_FINISH":
			return "rim_finish"
		"ATTACK_CLOSEOUT":
			return "attack_closeout"
		"TURN_CORNER":
			return "turn_corner"
		"HIT_ROLLER":
			return "pick_and_roll_chain"
		"KICK_OUT":
			return "receiver_kick_out"
		"RESET":
			return "reset"
		"START_SECONDARY_ACTION":
			return "reset"
	return ""


func _fixture_priority(fixture_id: String, preferred: String) -> int:
	if fixture_id == preferred:
		return 100
	if fixture_id == "natural_baseline":
		return 0
	return 10


func _primary_classification(
	read: String, selected: bool, endpoint: bool, distinct_entry: bool,
	semantic_loss: String, synthetic_selectable: bool, candidate_legal: bool
) -> String:
	if read == "START_SECONDARY_ACTION" and not synthetic_selectable:
		return "NOT_EXPRESSIBLE"
	if read == "ATTACK_CLOSEOUT" and not selected:
		return "PARTIALLY_EXPRESSIBLE"
	if not selected:
		return "UNPROVEN" if synthetic_selectable or candidate_legal else "UNPROVEN"
	if not endpoint:
		return "PARTIALLY_EXPRESSIBLE"
	if not distinct_entry:
		return "LEGACY_ALIASED"
	if semantic_loss != "NONE":
		return "PARTIALLY_EXPRESSIBLE"
	return "NATIVE"


func _structurally_unselectable(read: String, synthetic: Dictionary) -> bool:
	return read == "START_SECONDARY_ACTION" \
		and bool(synthetic.get("candidate_legal", false)) \
		and not bool(synthetic.get("contract_selectable", false))


func _fixtures_attempting_read(read: String) -> Array[String]:
	var result: Array[String] = []
	for fixture_id in fixtures:
		var fixture: Dictionary = fixtures[fixture_id]
		if String(fixture.get("authenticity", "")) in ["CONTROLLED_LIVE", "LIVE_NATURAL"]:
			result.append(String(fixture_id))
	return result


func _contract_from_live_receipt(receipt: Dictionary, decision_event: Dictionary) -> Dictionary:
	if receipt.is_empty() or decision_event.is_empty():
		return {}
	var context: Dictionary = receipt.get("decision_reference", {}).get("decision_context", {})
	var legacy_context: Dictionary = decision_event.get("context", {})
	var scores: Dictionary = legacy_context.get("utilities", {})
	if context.is_empty() or scores.is_empty():
		return {}
	return DecisionModelScript.new().build_read_react_contract(context, scores)


func _matching_decision_event(events: Array, receipt: Dictionary) -> Dictionary:
	if receipt.is_empty():
		return {}
	var identity: Dictionary = receipt.get("identity", {})
	var decision_id := String(receipt.get("decision_reference", {}).get("decision_id", ""))
	for event in events:
		var context: Dictionary = event.get("context", {})
		if String(event.get("kind", "")) != "DECISION":
			continue
		if String(event.get("possession_id", "")) != _identity_value(identity, "possession_id"):
			continue
		if String(event.get("actor_id", "")) != _identity_value(identity, "handler_id"):
			continue
		if int(event.get("tick", -1)) != int(_identity_value(identity, "decision_tick")):
			continue
		if decision_id.is_empty() or String(context.get("decision_id", decision_id)) == decision_id:
			return event
	return {}


func _world_result(world, authenticity: String) -> Dictionary:
	var events: Array = world.event_history.duplicate(true)
	var receipts: Array[Dictionary] = world.execution_receipts.all_receipts()
	var decisions: Array = []
	var semantic_signatures: Array = []
	for receipt in receipts:
		var reference: Dictionary = receipt.get("decision_reference", {})
		decisions.append({
			"decision_id": reference.get("decision_id", ""),
			"receipt_id": receipt.get("receipt_id", ""),
			"selected_read": reference.get("selected_read", ""),
			"legacy_decision": receipt.get("legacy_dispatch_reference", {}).get(
				"returned_legacy_decision", ""
			),
			"possession_id": _identity_value(receipt.get("identity", {}), "possession_id"),
			"action_number": _identity_value(receipt.get("identity", {}), "action_number"),
			"decision_tick": _identity_value(receipt.get("identity", {}), "decision_tick"),
		})
		semantic_signatures.append({
			"receipt_id": receipt.get("receipt_id", ""),
			"semantic_result": receipt.get("semantic_result", {}),
		})
	var authority: Dictionary = world.game_authority.snapshot() \
		if world.game_authority != null else {}
	var snapshot: Dictionary = world.snapshot()
	var result := {
		"authenticity": authenticity,
		"game_seed": world.real_time_seed,
		"possession_id": world.possession_id,
		"possession_team": world.possession_team_code,
		"ball_owner_id": world.ball.owner_id,
		"ball_state": world.ball.state,
		"random_draw_count": world.random_draw_count,
		"world_error": world.invariant_failure,
		"snapshot": snapshot,
		"authority": authority,
		"outcomes": world.game_authority.outcomes.duplicate(true) \
			if world.game_authority != null else [],
		"events": _relevant_events(events),
		"event_sequences": events.map(func(event): return event.get("sequence")),
		"decision_signatures": decisions,
		"receipts": receipts,
		"semantic_signatures": semantic_signatures,
	}
	return result


func _new_world(inputs: Dictionary, repository, seed: int, semantic_enabled: bool):
	var world = WorldScript.new()
	world.set_simulation_enabled(false)
	var issues: Array[String] = world.configure(
		inputs.home_roster, inputs.away_roster, repository, true,
		inputs.home_coaching, inputs.away_coaching, seed, true
	)
	if not issues.is_empty():
		world.free()
		_fail("World configuration failed for seed %d: %s" % [seed, "; ".join(issues)])
		return null
	world.execution_receipts_enabled = true
	world.semantic_observation_enabled = semantic_enabled
	add_child(world)
	return world


func _handler_for_setup(world, setup: String):
	var players: Array = world.team_agents.get(world.possession_team_code, [])
	match setup:
		"catch", "side_catch":
			return _best_player(players, "pass-accuracy", true)
		"pull_up":
			return _best_player(players, "mid-range-shot", true)
		"rim_finish":
			return _best_player(players, "layup", true)
		"turn_corner":
			return _best_player(players, "speed-with-ball", true)
		"closeout":
			return _best_player(players, "ball-handle", true)
		"handler_kick_out":
			return _best_player(players, "speed-with-ball", true)
		"reset":
			return _best_player(players, "ball-handle", false)
		"pnr":
			return _best_player(players, "ball-handle", true)
	return _best_player(players, "ball-handle", true)


func _best_player(players: Array, rating: String, highest: bool, exclude_id: String = ""):
	var selected = null
	var selected_value := -INF if highest else INF
	for player in players:
		if player == null or String(player.player_id) == exclude_id:
			continue
		var value := float(player.get_attribute(rating, 50))
		if (highest and value > selected_value) or (not highest and value < selected_value):
			selected = player
			selected_value = value
	return selected


func _set_ball_handler(world, handler) -> void:
	var offense = world.team_controllers.get(world.possession_team_code)
	offense.handler_id = String(handler.player_id)
	world.ball.set_carrier(handler.player_id, handler.team_code, handler.position)


func _candidate(contract: Dictionary, read: String) -> Dictionary:
	for candidate in contract.get("candidates", []):
		if String(candidate.get("read", "")) == read:
			return candidate
	return {}


func _provenance_field(value: Variant, provenance: String, source: String) -> Dictionary:
	if provenance == "UNAVAILABLE" or value == null or String(value).is_empty():
		return _unavailable()
	return {"value": value, "provenance": provenance, "source": source}


func _unavailable() -> Dictionary:
	return {"value": null, "provenance": "UNAVAILABLE", "source": ""}


func _identity_value(identity: Dictionary, key: String) -> String:
	var field = identity.get(key, {})
	if field is Dictionary:
		var value = field.get("value", "")
		return "" if value == null else str(value)
	return ""


func _events_of_kind(events: Array, kind: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for event in events:
		if String(event.get("kind", "")) == kind:
			result.append(event)
	return result


func _events_match(events: Array, kind: String, detail: String) -> bool:
	for event in events:
		if String(event.get("kind", "")) == kind \
		and String(event.get("detail", "")) == detail:
			return true
	return false


func _has_event(events: Array, kind: String) -> bool:
	return not _events_of_kind(events, kind).is_empty()


func _has_execution_start(read: String, events: Array) -> bool:
	if read in ["CATCH_AND_SHOOT", "PULL_UP", "RIM_FINISH", "ATTACK_CLOSEOUT", "TURN_CORNER"]:
		return _has_event(events, "SHOT_RELEASED") or _has_event(events, "FOUL") \
			or _has_event(events, "TURNOVER") or _has_event(events, "PASS_RELEASED")
	if read in ["HIT_ROLLER", "KICK_OUT"]:
		return _has_event(events, "PASS_RELEASED")
	if read in ["RESET", "START_SECONDARY_ACTION"]:
		return _has_event(events, "RESET") or _has_event(events, "PASS_RELEASED")
	return false


func _relevant_events(events: Array) -> Array:
	var result: Array = []
	for event in events:
		if String(event.get("kind", "")) in [
			"ACTION_SELECTED", "DECISION", "PASS_RELEASED", "PASS_CAUGHT",
			"PASS_TERMINATED", "SHOT_RELEASED", "SHOT_MADE", "SHOT_MISSED",
			"FOUL", "TURNOVER", "RESET", "BALL_REVERSAL", "ACTION_COMPLETED",
			"POSSESSION_STARTED", "POSSESSION_ENDED",
		]:
			result.append(event.duplicate(true))
	return result


func _has_semantic_marker(events: Array) -> bool:
	for event in events:
		if String(event.get("kind", "")).begins_with("SEMANTIC_"):
			return true
	return false


func _receipt_possession_survived(receipt: Dictionary, events: Array) -> Variant:
	if receipt.is_empty():
		return "UNKNOWN"
	var semantic: Dictionary = receipt.get("semantic_result", {})
	if semantic.has("possession_survived"):
		return semantic.get("possession_survived")
	var current_event := _matching_decision_event(events, receipt)
	var decision_sequence := int(current_event.get("sequence", -1))
	for event in events:
		if int(event.get("sequence", -1)) <= decision_sequence:
			continue
		if String(event.get("kind", "")) in [
			"TURNOVER", "SHOT_RELEASED", "PASS_RELEASED", "PASS_CAUGHT", "RESET", "FOUL",
		]:
			return String(event.get("kind", "")) != "TURNOVER"
	if _has_event(events, "POSSESSION_ENDED"):
		return false
	return "UNKNOWN"


func _receipt_new_boundary(receipt: Dictionary, events: Array) -> Variant:
	if receipt.is_empty():
		return "UNKNOWN"
	var semantic: Dictionary = receipt.get("semantic_result", {})
	if semantic.has("new_decision_boundary_observed"):
		return semantic.get("new_decision_boundary_observed")
	var identity: Dictionary = receipt.get("identity", {})
	var current_event := _matching_decision_event(events, receipt)
	if current_event.is_empty():
		return "UNKNOWN"
	var current_sequence := int(current_event.get("sequence", -1))
	for event in events:
		if String(event.get("kind", "")) == "DECISION" \
		and String(event.get("possession_id", "")) == _identity_value(identity, "possession_id") \
		and int(event.get("sequence", -1)) > current_sequence:
			return true
	return false


func _action_number_advanced_from_receipt(receipt: Dictionary, events: Array) -> Variant:
	if receipt.is_empty():
		return "UNKNOWN"
	var current_event := _matching_decision_event(events, receipt)
	if current_event.is_empty():
		return "UNKNOWN"
	var current_sequence := int(current_event.get("sequence", -1))
	var current_action_number := int(_identity_value(receipt.get("identity", {}), "action_number"))
	for event in events:
		if String(event.get("kind", "")) == "DECISION" \
		and String(event.get("possession_id", "")) \
			== _identity_value(receipt.get("identity", {}), "possession_id") \
		and int(event.get("sequence", -1)) > current_sequence:
			return int(event.get("action_number", 0)) > current_action_number
	return false


func _receipt_identity_integrity(receipt: Dictionary, events: Array) -> Variant:
	if receipt.is_empty():
		return "UNKNOWN"
	var identity: Dictionary = receipt.get("identity", {})
	var decision_id := String(receipt.get("decision_reference", {}).get("decision_id", ""))
	if decision_id.is_empty() or String(identity.get("decision_id", {}).get("value", "")) != decision_id:
		return false
	for release in _events_of_kind(events, "PASS_RELEASED"):
		var context: Dictionary = release.get("context", {})
		var pass_id := String(context.get("pass_id", ""))
		if pass_id.is_empty():
			return false
		for catch in _events_of_kind(events, "PASS_CAUGHT"):
			var catch_context: Dictionary = catch.get("context", {})
			if String(catch_context.get("pass_id", "")) == pass_id \
			and String(catch.get("actor_id", "")) \
				!= String(context.get("intended_receiver_id", "")):
				return false
	for release in _events_of_kind(events, "SHOT_RELEASED"):
		var shot_id := String(release.get("context", {}).get("shot_id", ""))
		if shot_id.is_empty():
			return false
	return true


func _receipt_creation_integrity(receipt: Dictionary, events: Array) -> Variant:
	if receipt.is_empty():
		return "UNKNOWN"
	var found_source := false
	for event in events:
		if String(event.get("kind", "")) in ["PASS_RELEASED", "PASS_CAUGHT", "SHOT_RELEASED"]:
			var source := String(event.get("creation_source", ""))
			if source.is_empty():
				var context: Dictionary = event.get("context", {})
				source = String(context.get(
					"release_creation_source", context.get("creation_source", "")
				))
			found_source = found_source or not source.is_empty()
	if not found_source and not _has_event(events, "DECISION"):
		return "UNKNOWN"
	return found_source


func _receipt_semantic_match(receipt: Dictionary, events: Array, read: String) -> Variant:
	if receipt.is_empty():
		return "UNKNOWN"
	var semantic: Dictionary = receipt.get("semantic_result", {})
	if semantic.has("semantic_match") and semantic.semantic_match != null:
		return bool(semantic.semantic_match)
	if semantic.has("execution_matched"):
		return bool(semantic.execution_matched)
	return _minimum_endpoint_proven(read, events, receipt)


func _minimum_endpoint_proven(read: String, events: Array, receipt: Dictionary) -> bool:
	match read:
		"CATCH_AND_SHOOT":
			return _has_event(events, "SHOT_RELEASED") \
				and not String(receipt.get("execution_reference", {}).get("shot_id", {}).get("value", "")).is_empty()
		"PULL_UP":
			for event in _events_of_kind(events, "SHOT_RELEASED"):
				if String(event.get("detail", "")).to_lower().contains("pull_up"):
					return true
			return false
		"RIM_FINISH":
			return _has_event(events, "SHOT_RELEASED") \
				or _has_event(events, "FOUL")
		"ATTACK_CLOSEOUT", "TURN_CORNER":
			return _has_event(events, "SHOT_RELEASED") \
				or _has_event(events, "PASS_RELEASED") \
				or _has_event(events, "RESET") \
				or _has_event(events, "FOUL") \
				or _has_event(events, "TURNOVER")
		"HIT_ROLLER":
			return _has_source_event(events, "PASS_CAUGHT", "PICK_AND_ROLL_POPPER") \
				and _has_event(events, "DECISION")
		"KICK_OUT":
			var handler_id := _identity_value(receipt.get("identity", {}), "handler_id")
			var decision_tick := int(_identity_value(receipt.get("identity", {}), "decision_tick"))
			for event in _events_of_kind(events, "PASS_RELEASED"):
				var pass_context: Dictionary = event.get("context", {})
				if int(pass_context.get("release_tick", event.get("tick", -1))) >= decision_tick \
				and String(pass_context.get("source_id", "")) == handler_id \
				and String(pass_context.get("pass_type", "")) == "LIVE_PASS":
					return true
			return false
		"RESET":
			for event in _events_of_kind(events, "PASS_RELEASED"):
				if String(event.get("context", {}).get("purpose", "")) == "RESET_REVERSAL":
					return _has_event(events, "RESET")
			return _has_event(events, "RESET") and _has_event(events, "ACTION_COMPLETED")
		"START_SECONDARY_ACTION":
			return _has_semantic_endpoint(receipt, "SECONDARY_ACTION_STARTED") \
				and _has_event(events, "ACTION_SELECTED")
	return false


func _has_source_event(events: Array, kind: String, source: String) -> bool:
	for event in _events_of_kind(events, kind):
		if String(event.get("creation_source", "")) == source \
		or String(event.get("context", {}).get("creation_source", "")) == source:
			return true
	return false


func _has_semantic_endpoint(receipt: Dictionary, endpoint: String) -> bool:
	return String(receipt.get("semantic_result", {}).get("semantic_endpoint", "")) == endpoint


func _observed_endpoint(read: String, events: Array) -> String:
	if read in ["CATCH_AND_SHOOT", "PULL_UP", "RIM_FINISH"] \
	and _has_event(events, "SHOT_RELEASED"):
		return "SHOT_RELEASED"
	if read in ["HIT_ROLLER", "KICK_OUT"] \
	and _has_event(events, "PASS_CAUGHT"):
		return "PASS_CAUGHT"
	if read == "RESET" and _has_event(events, "RESET"):
		return "RESET"
	if _has_event(events, "SHOT_RELEASED"):
		return "SHOT_RELEASED"
	if _has_event(events, "PASS_CAUGHT"):
		return "PASS_CAUGHT"
	if _has_event(events, "RESET"):
		return "RESET"
	if _has_event(events, "FOUL"):
		return "FOUL"
	if _has_event(events, "TURNOVER"):
		return "TURNOVER"
	if _has_event(events, "ACTION_COMPLETED"):
		return "ACTION_COMPLETED"
	return "UNPROVEN"


func _expected_endpoint(read: String) -> String:
	match read:
		"CATCH_AND_SHOOT", "PULL_UP", "RIM_FINISH":
			return "SHOT_RELEASED or compatible shooting foul"
		"ATTACK_CLOSEOUT", "TURN_CORNER":
			return "DRIVE_STARTED and a subsequent live decision"
		"HIT_ROLLER", "KICK_OUT":
			return "PASS_CAUGHT and receiver decision"
		"RESET":
			return "RESET execution with possession retained"
		"START_SECONDARY_ACTION":
			return "distinct Action-2 boundary in same possession"
	return "UNAVAILABLE"


func _execution_entry(mapping: String, read: String) -> String:
	match mapping:
		"SHOOT_DECISION_REQUESTED":
			return "generic _start_shot(handler, action, action.kind.to_lower())"
		"PULL_UP":
			return "distinct _start_shot(handler, action, action.kind.to_lower() + '_pull_up')"
		"DRIVE":
			return "action.phase=DRIVE_TO_RIM; later _start_shot(..., 'drive')"
		"PASS_ROLLER":
			return "PICK_AND_ROLL-only PASS_ROLLER branch; _start_pass(..., 'PNR_ROLL_PASS')"
		"KICK_OUT":
			return "KICK_OUT branch; choose SPACER and _start_pass(..., DECISION_PASS/EXTRA_PASS)"
		"RESET":
			return "RESET branch; _begin_reset_reversal or generic decision point"
	return "UNKNOWN"


func _execution_phases(read: String, events: Array) -> Array[String]:
	var phases: Array[String] = []
	for event in events:
		var kind := String(event.get("kind", ""))
		if kind == "ACTION_SELECTED" and not phases.has("SETUP"):
			phases.append("SETUP")
		elif kind == "DECISION" and not phases.has("DECISION"):
			phases.append("DECISION")
		elif kind == "PASS_RELEASED" and not phases.has("PASS_FLIGHT"):
			phases.append("PASS_FLIGHT")
		elif kind == "PASS_CAUGHT" and not phases.has("RECEIVER_DECISION"):
			phases.append("RECEIVER_DECISION")
		elif kind == "SHOT_RELEASED" and not phases.has("SHOT_FLIGHT"):
			phases.append("SHOT_FLIGHT")
		elif kind == "ACTION_COMPLETED" and not phases.has("ACTION_COMPLETED"):
			phases.append("ACTION_COMPLETED")
		elif kind in ["FOUL", "TURNOVER"] and not phases.has(kind):
			phases.append(kind)
	return phases


func _downstream_branches(events: Array, receipt: Dictionary) -> Array[String]:
	var result: Array[String] = []
	for kind in ["SHOT_RELEASED", "PASS_RELEASED", "RESET", "FOUL", "TURNOVER", "ACTION_COMPLETED"]:
		if _has_event(events, kind):
			result.append(kind)
	if bool(receipt.get("semantic_result", {}).get("new_decision_boundary_observed", false)):
		result.append("NEW_DECISION_BOUNDARY")
	return result


func _continuation_capable(read: String, events: Array) -> bool:
	if read in ["HIT_ROLLER", "KICK_OUT", "RESET", "START_SECONDARY_ACTION"]:
		return _has_event(events, "PASS_RELEASED") or _has_event(events, "RESET")
	return false


func _terminal_capable(read: String, endpoint_proven: bool, events: Array) -> bool:
	if read in ["CATCH_AND_SHOOT", "PULL_UP", "RIM_FINISH"]:
		return endpoint_proven
	if read in ["ATTACK_CLOSEOUT", "TURN_CORNER"]:
		return _has_event(events, "SHOT_RELEASED")
	return false


func _distinct_execution_entry(read: String) -> bool:
	return read in ["PULL_UP", "HIT_ROLLER", "KICK_OUT"]


func _semantic_loss(read: String, mapping: String, dispatch: Dictionary, selected: bool) -> String:
	match read:
		"CATCH_AND_SHOOT":
			return "PARTIAL: CourtWorld receives generic SHOOT_DECISION_REQUESTED; only receipt retains CATCH_AND_SHOOT."
		"PULL_UP":
			return "NONE" if selected else "UNPROVEN"
		"RIM_FINISH", "ATTACK_CLOSEOUT", "TURN_CORNER":
			return "LOST at dispatch: all three become DRIVE; execution stores no original read or attack purpose."
		"HIT_ROLLER":
			return "NONE" if selected else "UNPROVEN"
		"KICK_OUT":
			return "PARTIAL: KICK_OUT selects a spacer, but exact target is resolved after decision by generic receiver selection."
		"RESET":
			return "PARTIAL: RESET and START_SECONDARY_ACTION both dispatch RESET."
		"START_SECONDARY_ACTION":
			return "LOST: aliases RESET; current live path does not start a distinct Action 2."
	return "UNAVAILABLE"


func _blocking_limitation(
	read: String, classification: String, synthetic: Dictionary, selected: bool
) -> String:
	if read == "ATTACK_CLOSEOUT":
		return "CourtWorld decision metadata omits closeout_state, so the live R.1 contract defaults to TURN_CORNER."
	if read == "START_SECONDARY_ACTION":
		return "RESET and START_SECONDARY_ACTION share identical utility; deterministic tie order selects RESET, and reset execution reuses the active action."
	if read in ["RIM_FINISH", "TURN_CORNER", "ATTACK_CLOSEOUT"]:
		return "Distinct intent is not carried by the legacy DRIVE execution entry."
	if classification == "UNPROVEN" and not selected:
		return "No live decision selected this read in the deterministic fixtures; this does not prove execution impossible."
	if read == "CATCH_AND_SHOOT":
		return "Generic shoot execution does not retain the catch-and-shoot subtype outside the receipt."
	return "No additional blocker observed."


func _future_repair_area(read: String, classification: String) -> String:
	if classification in ["NATIVE", "UNPROVEN"]:
		return "No R.3.1 change; preserve evidence and revisit only if R.4 scope requires it."
	match read:
		"ATTACK_CLOSEOUT":
			return "R.4: live closeout-state propagation into the read context."
		"RIM_FINISH", "TURN_CORNER":
			return "R.4: explicit drive purpose/intent at the CourtWorld execution entry."
		"CATCH_AND_SHOOT":
			return "R.4: explicit shot subtype/creation source at shot release."
		"START_SECONDARY_ACTION", "RESET":
			return "R.4: distinguish reset from a true next-action boundary."
		"HIT_ROLLER", "KICK_OUT":
			return "R.4: preserve selected target identity and target-context evidence end-to-end."
		"PULL_UP":
			return "R.4: preserve current generic evidence only if a concrete semantic gap is observed."
	return "R.4: targeted structural execution semantics."


func _fixtures_for_selected_read(read: String) -> Array:
	var result: Array = []
	for fixture_id in fixtures:
		var fixture: Dictionary = fixtures[fixture_id]
		for receipt in fixture.get("receipts", []):
			if String(receipt.get("decision_reference", {}).get("selected_read", "")) == read:
				result.append(String(fixture_id))
	return result


func _evidence_reference(fixture_id: String, authenticity: String, receipt: Dictionary) -> Dictionary:
	return {
		"fixture_id": fixture_id,
		"authenticity": authenticity,
		"decision_id": _provenance_field(
			receipt.get("decision_reference", {}).get("decision_id"),
			"DERIVED", "R.1 decision identity"
		),
		"receipt_id": _provenance_field(
			receipt.get("receipt_id"), "DERIVED", "R.2 receipt identity"
		),
		"possession_id": receipt.get("identity", {}).get("possession_id", _unavailable()),
		"action_id": receipt.get("identity", {}).get("action_id", _unavailable()),
		"selected_read": receipt.get("decision_reference", {}).get("selected_read", ""),
		"legacy_mapping": receipt.get("decision_reference", {}).get("mapped_legacy_decision", ""),
	}


func _analyze_receiver_kick_out(fixture: Dictionary) -> Dictionary:
	var events: Array = fixture.get("events", [])
	var receipts: Array = fixture.get("receipts", [])
	var release_events := _events_of_kind(events, "PASS_RELEASED")
	var catch_events := _events_of_kind(events, "PASS_CAUGHT")
	var selected_receipt: Dictionary = {}
	for receipt in receipts:
		if String(receipt.get("decision_reference", {}).get("selected_read", "")) == "KICK_OUT":
			selected_receipt = receipt
			break
	var decision_event := _matching_decision_event(events, selected_receipt)
	var current_id := String(decision_event.get("actor_id", ""))
	var first_pass_id := _first_pass_id(release_events)
	var first_release: Dictionary = {}
	var first_catch: Dictionary = {}
	var first_decision: Dictionary = {}
	for event in release_events:
		if String(event.get("context", {}).get("pass_id", "")) == first_pass_id:
			first_release = event
			break
	for event in catch_events:
		if String(event.get("context", {}).get("pass_id", "")) == first_pass_id:
			first_catch = event
			break
	for event in _events_of_kind(events, "DECISION"):
		if String(event.get("context", {}).get("pass_id", "")) == first_pass_id:
			first_decision = event
			break
	var target_release: Dictionary = {}
	for event in release_events:
		var context: Dictionary = event.get("context", {})
		if String(context.get("source_id", "")) == current_id \
		and String(context.get("pass_id", "")) != _first_pass_id(release_events):
			target_release = event
			break
	var target_id := String(target_release.get("context", {}).get("intended_receiver_id", ""))
	var snapshots: Dictionary = fixture.get("opportunity_snapshots", {})
	var current_context: Dictionary = snapshots.get("current_opportunity", _unavailable())
	var target_context: Dictionary = snapshots.get("target_opportunity", _unavailable())
	var decision_context: Dictionary = selected_receipt.get(
		"decision_reference", {}
	).get("decision_context", {})
	var live_contract := _contract_from_live_receipt(selected_receipt, decision_event)
	var current_utility: Variant = selected_receipt.get("decision_reference", {}).get(
		"selected_utility_total", null
	)
	return {
		"fixture_authenticity": fixture.get("authenticity", "UNKNOWN"),
		"selected_decision_id": _provenance_field(
			selected_receipt.get("decision_reference", {}).get("decision_id"),
			"DERIVED" if not selected_receipt.is_empty() else "UNAVAILABLE",
			"R.1 decision contract" if not selected_receipt.is_empty() else ""
		),
		"selected_receipt_id": _provenance_field(
			selected_receipt.get("receipt_id"),
			"DERIVED" if not selected_receipt.is_empty() else "UNAVAILABLE",
			"R.2 receipt identity" if not selected_receipt.is_empty() else ""
		),
		"current_receiver_id": _provenance_field(
			current_id, "AUTHORITATIVE" if not current_id.is_empty() else "UNAVAILABLE",
			"DECISION event actor" if not current_id.is_empty() else ""
		),
		"current_decision_context": decision_context,
		"current_candidate_reads": live_contract.get("candidates", []),
		"current_opportunity": current_context,
		"source_pass_id": first_pass_id,
		"source_creation_source": first_release.get("creation_source"),
		"pass_release_to_catch_to_decision": {
			"release_tick": first_release.get("context", {}).get("release_tick"),
			"release_defender_distance_feet": first_release.get("context", {}).get(
				"release_defender_distance_feet"
			),
			"catch_tick": first_catch.get("context", {}).get("catch_tick"),
			"catch_defender_distance_feet": first_catch.get("context", {}).get(
				"catch_defender_distance_feet"
			),
			"decision_tick": first_decision.get("context", {}).get("decision_tick"),
			"decision_defender_distance_feet": first_decision.get("context", {}).get(
				"defender_distance_feet"
			),
			"decision_contest": first_decision.get("context", {}).get("contest"),
			"decision_zone": first_decision.get("context", {}).get("zone"),
			"decision_shot_desirability": first_decision.get("context", {}).get(
				"shot_desirability"
			),
			"rating": first_catch.get("context", {}).get("three_point_rating"),
			"rating_source": first_catch.get("context", {}).get(
				"three_point_rating_source"
			),
		},
		"kick_out_target_id": _provenance_field(
			target_id, "AUTHORITATIVE" if not target_id.is_empty() else "UNAVAILABLE",
			"subsequent PASS_RELEASED intended_receiver_id" if not target_id.is_empty() else ""
		),
		"target_opportunity": target_context,
		"source_candidate_utility": current_utility,
		"pass_lane_feet": target_release.get("context", {}).get("resolver_lane_clearance_raw"),
		"next_pass_id": target_release.get("context", {}).get("pass_id"),
		"next_pass_creation_source": target_release.get("creation_source"),
		"next_pass_purpose": target_release.get("context", {}).get("purpose"),
		"next_pass_type": target_release.get("context", {}).get("pass_type"),
		"next_pass_release_tick": target_release.get("context", {}).get("release_tick"),
		"receiver_decision_read": selected_receipt.get("decision_reference", {}).get("selected_read", ""),
		"resulting_target_shot_context": target_context.get("shot_context", _unavailable()),
		"opportunity_change": _opportunity_change(current_context, target_context),
		"identity_integrity": (
			String(target_release.get("context", {}).get("pass_id", "")) != ""
			and String(target_release.get("context", {}).get("source_id", "")) == current_id
			and String(target_release.get("context", {}).get("intended_receiver_id", "")) == target_id
		),
		"creation_source_integrity": _pass_sources_consistent(events),
		"events": _pass_event_summary(events),
		"finding": "KICK_OUT can be a new receiver-origin transfer; compare current and target shot contexts before calling it improvement.",
	}


func _opportunity_change(current: Dictionary, target: Dictionary) -> String:
	if String(current.get("status", "UNAVAILABLE")) != "OBSERVED" \
	or String(target.get("status", "UNAVAILABLE")) != "OBSERVED":
		return "UNKNOWN"
	var current_shot: Dictionary = current.get("shot_context", {})
	var target_shot: Dictionary = target.get("shot_context", {})
	if current_shot.is_empty() or target_shot.is_empty():
		return "UNKNOWN"
	var delta := float(target_shot.get("quality", 0.0)) - float(current_shot.get("quality", 0.0))
	if delta > 0.05:
		return "IMPROVES"
	if delta < -0.05:
		return "REDUCES"
	return "PRESERVES"


func _first_pass_id(releases: Array) -> String:
	return String(releases[0].get("context", {}).get("pass_id", "")) if not releases.is_empty() else ""


func _pass_sources_consistent(events: Array) -> bool:
	var releases: Dictionary = {}
	for event in _events_of_kind(events, "PASS_RELEASED"):
		var context: Dictionary = event.get("context", {})
		releases[String(context.get("pass_id", ""))] = String(event.get("creation_source", ""))
	for event in _events_of_kind(events, "PASS_CAUGHT"):
		var pass_id := String(event.get("context", {}).get("pass_id", ""))
		if not releases.has(pass_id):
			return false
		var release_source := String(releases[pass_id])
		var catch_source := String(event.get("creation_source", ""))
		if not release_source.is_empty() and not catch_source.is_empty() \
		and release_source != catch_source and release_source != "PNR_ROLL_PASS":
			return false
	return true


func _pass_event_summary(events: Array) -> Array:
	var result: Array = []
	for event in events:
		if String(event.get("kind", "")) in ["PASS_RELEASED", "PASS_CAUGHT", "DECISION"]:
			var context: Dictionary = event.get("context", {})
			result.append({
				"sequence": event.get("sequence"),
				"tick": event.get("tick"),
				"kind": event.get("kind"),
				"actor_id": event.get("actor_id"),
				"decision": event.get("detail"),
				"pass_id": context.get("pass_id"),
				"pass_type": context.get("pass_type"),
				"creation_source": event.get("creation_source", context.get("creation_source", "")),
				"source_id": context.get("source_id"),
				"intended_receiver_id": context.get("intended_receiver_id"),
				"zone": context.get("zone", context.get("catch_zone", "")),
			})
	return result


func _classify_drive_kick(fixture: Dictionary) -> Dictionary:
	var events: Array = fixture.get("events", [])
	var releases := _events_of_kind(events, "PASS_RELEASED")
	var catches := _events_of_kind(events, "PASS_CAUGHT")
	var decisions := _events_of_kind(events, "DECISION")
	var drive_kick_release: Dictionary = {}
	for event in releases:
		if String(event.get("creation_source", "")) == "DRIVE_KICK":
			drive_kick_release = event
			break
	var drive_kick_catch := {}
	var source_id := String(drive_kick_release.get("context", {}).get("pass_id", ""))
	for event in catches:
		if String(event.get("context", {}).get("pass_id", "")) == source_id:
			drive_kick_catch = event
			break
	var receiver_id := String(drive_kick_catch.get("actor_id", ""))
	var receiver_decision: Dictionary = {}
	for event in decisions:
		if String(event.get("actor_id", "")) == receiver_id \
		and int(event.get("tick", -1)) >= int(drive_kick_catch.get("tick", -1)):
			receiver_decision = event
			break
	return {
		"path_capability": "PROVEN" if not drive_kick_release.is_empty() \
			and not drive_kick_catch.is_empty() and not receiver_decision.is_empty() else "UNPROVEN",
		"terminal_shot_capability": "PROVEN" if _has_event(events, "SHOT_RELEASED") else "UNPROVEN",
		"game_seed": fixture.get("game_seed"),
		"possession_id": drive_kick_release.get("possession_id"),
		"pass_id": drive_kick_release.get("context", {}).get("pass_id"),
		"release_creation_source": drive_kick_release.get("creation_source"),
		"catch_creation_source": drive_kick_catch.get("creation_source"),
		"receiver_id": receiver_id,
		"receiver_decision": receiver_decision.get("detail"),
		"receiver_decision_id": _decision_id_for_event(fixture, receiver_decision),
		"receiver_receipt_id": _receipt_id_for_event(fixture, receiver_decision),
		"shot_id": _first_shot_id(events),
		"creation_source_ancestry_preserved": not drive_kick_release.is_empty() \
			and not drive_kick_catch.is_empty() \
			and String(drive_kick_release.get("creation_source", "")) == "DRIVE_KICK" \
			and String(drive_kick_catch.get("creation_source", "")) == "DRIVE_KICK",
		"interpretation": "A caught drive-kick followed by a receiver decision proves path capability; no shot is required for path capability.",
	}


func _classify_post_chain(fixture: Dictionary) -> Dictionary:
	var events: Array = fixture.get("events", [])
	var entry_pass := {}
	for event in _events_of_kind(events, "PASS_RELEASED"):
		if String(event.get("context", {}).get("purpose", "")) == "POST_ENTRY":
			entry_pass = event
			break
	var chain_possession := String(entry_pass.get("possession_id", ""))
	var chain_events: Array = []
	for event in events:
		if String(event.get("possession_id", "")) == chain_possession:
			chain_events.append(event)
	var releases := _events_of_kind(chain_events, "PASS_RELEASED")
	var catches := _events_of_kind(chain_events, "PASS_CAUGHT")
	var post_releases: Array = []
	for event in releases:
		if String(event.get("creation_source", "")) == "POST_KICK_OUT":
			post_releases.append(event)
	var post_catches: Array = []
	for event in catches:
		if String(event.get("creation_source", "")) == "POST_KICK_OUT":
			post_catches.append(event)
	return {
		"path_capability": "PROVEN" if not post_releases.is_empty() \
			and not post_catches.is_empty() else "UNPROVEN",
		"terminal_shot_capability": "PROVEN" if _has_event(events, "SHOT_RELEASED") else "UNPROVEN",
		"post_entry_observed": bool(fixture.get("post_entry_observed", false)),
		"post_kick_out_release_count": post_releases.size(),
		"post_kick_out_catch_count": post_catches.size(),
		"pass_ids": post_releases.map(func(event): return event.get("context", {}).get("pass_id")),
		"receiver_decisions": _decisions_for_source(chain_events, "POST_KICK_OUT"),
		"shot_ids": _shot_ids(chain_events),
		"possession_id": chain_possession,
		"same_possession": _same_possession(chain_events),
		"interpretation": "The post-kick-out path is distinct and source-tagged; repeated passes without a shot are not themselves a terminal-shot capability failure.",
	}


func _classify_pnr_chain(fixture: Dictionary) -> Dictionary:
	var events: Array = fixture.get("events", [])
	var releases := _events_of_kind(events, "PASS_RELEASED")
	var catches := _events_of_kind(events, "PASS_CAUGHT")
	var decisions := _events_of_kind(events, "DECISION")
	var edges: Array[Dictionary] = []
	var previous_owner := ""
	for release in releases:
		var context: Dictionary = release.get("context", {})
		if String(context.get("purpose", "")) != "RESET_REVERSAL":
			continue
		var pass_id := String(context.get("pass_id", ""))
		var catch := _catch_for_pass(catches, pass_id)
		var source_id := String(context.get("source_id", ""))
		var decision_event := _decision_for_handler_before(decisions, source_id, int(release.get("tick", -1)))
		var receipt := _receipt_for_event(fixture, decision_event)
		var action_snapshot: Dictionary = fixture.get("action_snapshots", {}).get(pass_id, {})
		var next_decision: Dictionary = _decision_after_pass(decisions, catch)
		var next_receipt := _receipt_for_event(fixture, next_decision)
		var before_context: Dictionary = receipt.get("decision_reference", {}).get("decision_context", {})
		var after_context: Dictionary = next_receipt.get("decision_reference", {}).get("decision_context", {})
		var before_advantage: Dictionary = before_context.get("advantage", {})
		var after_advantage: Dictionary = after_context.get("advantage", {})
		var source_position = context.get("pass_start", [])
		var receiver_position = context.get("receiver_release_position", [])
		var ownership_cycle := previous_owner.is_empty() or previous_owner != source_id
		previous_owner = String(catch.get("actor_id", ""))
		edges.append({
			"pass_id": pass_id,
			"source_player_id": source_id,
			"receiver_id": context.get("intended_receiver_id", ""),
			"decision_id": _provenance_field(
				receipt.get("decision_reference", {}).get("decision_id"),
				"DERIVED" if not receipt.is_empty() else "UNAVAILABLE",
				"receipt associated with preceding RESET decision"
			),
			"receipt_id": _provenance_field(
				receipt.get("receipt_id"),
				"DERIVED" if not receipt.is_empty() else "UNAVAILABLE",
				"R.2 receipt identity"
			),
			"action_id": _identity_field(receipt, "action_id"),
			"action_number": _identity_field(receipt, "action_number"),
			"phase": action_snapshot.get("phase", "UNAVAILABLE"),
			"phase_generation": action_snapshot.get("phase_generation", "UNKNOWN"),
			"possession_id": release.get("possession_id"),
			"purpose": context.get("purpose"),
			"release_tick": release.get("tick"),
			"catch_tick": catch.get("tick"),
			"ball_position_at_release": context.get("pass_start", _unavailable()),
			"source_position": source_position,
			"receiver_position": receiver_position,
			"advantage_before": before_advantage,
			"advantage_after": after_advantage,
			"shot_clock": action_snapshot.get("shot_clock", "UNKNOWN"),
			"candidate_reads": _candidate_reads(receipt, decision_event),
			"selected_read": receipt.get("decision_reference", {}).get("selected_read", "UNAVAILABLE"),
			"next_decision_id": _provenance_field(
				next_receipt.get("decision_reference", {}).get("decision_id"),
				"DERIVED" if not next_receipt.is_empty() else "UNAVAILABLE",
				"receipt associated with receiver decision"
			),
			"next_receipt_id": _provenance_field(
				next_receipt.get("receipt_id"),
				"DERIVED" if not next_receipt.is_empty() else "UNAVAILABLE",
				"R.2 receipt identity"
			),
			"ownership_cycle_changed": ownership_cycle,
			"terminal_attempt_observed": _has_event(events, "SHOT_RELEASED"),
			"new_action_boundary_observed": _action_number_advanced(receipt, next_receipt),
			"progression": "UNCLASSIFIED",
		})
	_classify_reversal_edges(edges)
	var has_watchdog := String(fixture.get("world_error", "")).contains("watchdog")
	var repeated_count := edges.filter(func(edge): return edge.get("progression") == "REPEATED_STATE").size()
	var all_same_action := _all_equal(edges.map(func(edge): return str(edge.get("action_id", {}).get("value", ""))))
	var all_reset_reads := edges.all(func(edge): return edge.get("selected_read") == "RESET")
	var any_action_boundary := edges.any(func(edge): return edge.get("new_action_boundary_observed", false))
	var classification := "UNPROVEN"
	if has_watchdog and edges.size() >= 6 and all_same_action and all_reset_reads \
	and repeated_count >= 1 and not any_action_boundary and not _has_event(events, "SHOT_RELEASED"):
		classification = "REAL_EXECUTION_LOOP"
	elif edges.size() >= 2 and _has_event(events, "ACTION_SELECTED"):
		classification = "LEGITIMATE_MULTI_PASS_SEQUENCE"
	elif edges.size() > 0:
		classification = "MIXED"
	return {
		"classification": classification,
		"watchdog_error": fixture.get("world_error", ""),
		"game_seed": fixture.get("game_seed"),
		"possession_id": _first_value(events, "POSSESSION_STARTED", "possession_id"),
		"edge_count": edges.size(),
		"repeated_state_edges": repeated_count,
		"edges": edges,
		"watchdog_triggered": has_watchdog,
		"action_boundary_observed": any_action_boundary,
		"action_number_advanced": edges.any(func(edge): return edge.get("new_action_boundary_observed", false)),
		"terminal_attempt_observed": _has_event(events, "SHOT_RELEASED"),
		"classification_basis": (
			"Watchdog fired after repeated RESET_REVERSAL passes in one action; all edges selected RESET, no action number advanced or terminal attempt occurred, and at least one source/receiver cycle returned to equivalent advantage and geometry."
			if classification == "REAL_EXECUTION_LOOP" else
			"Insufficient repeated-state evidence to call a true execution loop."
		),
	}


func _classify_reversal_edges(edges: Array[Dictionary]) -> void:
	for index in range(edges.size()):
		var edge: Dictionary = edges[index]
		if index == 0:
			edge["progression"] = "NEUTRAL"
			continue
		var prior_index := index - 1
		for candidate_index in range(index - 1, -1, -1):
			var possible_prior: Dictionary = edges[candidate_index]
			if possible_prior.get("source_player_id") == edge.get("source_player_id") \
			and possible_prior.get("receiver_id") == edge.get("receiver_id") \
			and possible_prior.get("action_id", {}).get("value", "") \
				== edge.get("action_id", {}).get("value", ""):
				prior_index = candidate_index
				break
		var prior: Dictionary = edges[prior_index]
		var same_read: bool = edge.get("selected_read") == prior.get("selected_read")
		var same_action: bool = edge.get("action_id", {}).get("value", "") \
			== prior.get("action_id", {}).get("value", "")
		var before_score := float(edge.get("advantage_before", {}).get("score", 0.0))
		var prior_score := float(prior.get("advantage_before", {}).get("score", 0.0))
		var score_delta := before_score - prior_score
		var source_position: Array = edge.get("source_position", [])
		var prior_position: Array = prior.get("source_position", [])
		var position_delta := INF
		if source_position.size() >= 2 and prior_position.size() >= 2:
			position_delta = Vector2(source_position[0], source_position[1]).distance_to(
				Vector2(prior_position[0], prior_position[1])
			)
		edge["advantage_delta"] = score_delta
		edge["source_spatial_delta_normalized"] = position_delta
		var same_owner_cycle: bool = edge.get("source_player_id") == prior.get("source_player_id") \
			and edge.get("receiver_id") == prior.get("receiver_id")
		if same_read and same_action and same_owner_cycle \
		and absf(score_delta) <= 0.10 and position_delta <= 0.05:
			edge["progression"] = "REPEATED_STATE"
		elif score_delta > 0.10 or bool(edge.get("new_action_boundary_observed", false)):
			edge["progression"] = "PROGRESSING"
		elif score_delta < -0.10:
			edge["progression"] = "REGRESSING"
		else:
			edge["progression"] = "NEUTRAL"


func _receipt_for_event(fixture: Dictionary, event: Dictionary) -> Dictionary:
	if event.is_empty():
		return {}
	var tick := int(event.get("tick", -1))
	var actor := String(event.get("actor_id", ""))
	var possession := String(event.get("possession_id", ""))
	for receipt in fixture.get("receipts", []):
		var identity: Dictionary = receipt.get("identity", {})
		if int(_identity_value(identity, "decision_tick")) == tick \
		and _identity_value(identity, "handler_id") == actor \
		and _identity_value(identity, "possession_id") == possession:
			return receipt
	return {}


func _decision_for_handler_before(decisions: Array, handler: String, tick: int) -> Dictionary:
	var selected: Dictionary = {}
	for event in decisions:
		if String(event.get("actor_id", "")) == handler and int(event.get("tick", -1)) <= tick:
			if selected.is_empty() or int(event.get("tick", -1)) > int(selected.get("tick", -1)):
				selected = event
	return selected


func _decision_after_pass(decisions: Array, catch: Dictionary) -> Dictionary:
	for event in decisions:
		if not catch.is_empty() \
		and String(event.get("possession_id", "")) == String(catch.get("possession_id", "")) \
		and int(event.get("tick", -1)) >= int(catch.get("tick", -1)):
			return event
	return {}


func _catch_for_pass(catches: Array, pass_id: String) -> Dictionary:
	for event in catches:
		if String(event.get("context", {}).get("pass_id", "")) == pass_id:
			return event
	return {}


func _candidate_reads(receipt: Dictionary, decision_event: Dictionary) -> Array[String]:
	var contract := _contract_from_live_receipt(receipt, decision_event)
	var result: Array[String] = []
	for candidate in contract.get("candidates", []):
		if bool(candidate.get("legal", false)):
			result.append(String(candidate.get("read", "")))
	return result


func _action_number_advanced(parent: Dictionary, child: Dictionary) -> bool:
	if parent.is_empty() or child.is_empty():
		return false
	return int(_identity_value(child.get("identity", {}), "action_number")) \
		> int(_identity_value(parent.get("identity", {}), "action_number"))


func _identity_field(receipt: Dictionary, key: String) -> Dictionary:
	if receipt.is_empty():
		return _unavailable()
	var field = receipt.get("identity", {}).get(key, {})
	return field.duplicate(true) if field is Dictionary else _unavailable()


func _all_equal(values: Array) -> bool:
	if values.size() < 2:
		return false
	var first = values[0]
	for value in values:
		if value != first:
			return false
	return true


func _first_value(events: Array, kind: String, field: String) -> Variant:
	for event in events:
		if String(event.get("kind", "")) == kind:
			return event.get(field)
	return null


func _decisions_for_source(events: Array, source: String) -> Array:
	var result: Array = []
	for event in _events_of_kind(events, "DECISION"):
		if String(event.get("creation_source", "")) == source:
			result.append({
				"tick": event.get("tick"),
				"actor_id": event.get("actor_id"),
				"read": event.get("detail"),
				"possession_id": event.get("possession_id"),
			})
	return result


func _same_possession(events: Array) -> bool:
	var ids: Array[String] = []
	for event in events:
		var id := String(event.get("possession_id", ""))
		if not id.is_empty() and not ids.has(id):
			ids.append(id)
	return ids.size() <= 1


func _shot_ids(events: Array) -> Array[String]:
	var result: Array[String] = []
	for event in events:
		if String(event.get("kind", "")) == "SHOT_RELEASED":
			var id := String(event.get("context", {}).get("shot_id", ""))
			if not id.is_empty():
				result.append(id)
	return result


func _first_shot_id(events: Array) -> String:
	var ids := _shot_ids(events)
	return ids[0] if not ids.is_empty() else ""


func _decision_id_for_event(fixture: Dictionary, event: Dictionary) -> Variant:
	var receipt := _receipt_for_event(fixture, event)
	return receipt.get("decision_reference", {}).get("decision_id", _unavailable())


func _receipt_id_for_event(fixture: Dictionary, event: Dictionary) -> Variant:
	var receipt := _receipt_for_event(fixture, event)
	return receipt.get("receipt_id", _unavailable())


func _validate_report_consistency() -> void:
	checks.clear()
	_add_check(
		"exactly nine R.1 reads are represented",
		per_read.size() == READS.size(),
		"expected %d, observed %d" % [READS.size(), per_read.size()]
	)
	var synthetic_complete := synthetic_contracts.size() == READS.size()
	for read in READS:
		synthetic_complete = synthetic_complete \
			and bool(synthetic_contracts.get(read, {}).get("candidate_legal", false))
	_add_check(
		"all nine reads have separate synthetic contract probes",
		synthetic_complete,
		"candidate legality and tie-selected read are recorded per read"
	)
	for read in READS:
		var record: Dictionary = per_read.get(read, {})
		if record.is_empty():
			continue
		if String(record.get("primary_classification", "")) not in [
			"NATIVE", "LEGACY_ALIASED", "PARTIALLY_EXPRESSIBLE",
			"NOT_EXPRESSIBLE", "UNPROVEN",
		]:
			_add_check("valid primary classification " + read, false, "classification is missing or invalid")
		if record.get("primary_classification") == "NATIVE" \
		and not bool(record.get("candidate_evidence", {}).get("live_candidate_legal", false)):
			_add_check("native read has live candidate evidence " + read, false, "live candidate legality is not proven")
		if record.get("primary_classification") == "NOT_EXPRESSIBLE" \
		and read != "START_SECONDARY_ACTION":
			_add_check("not-expressible classification is structurally justified " + read, false, "unexpected unexpressible read")
	_add_check(
		"passive semantic observation preserves gameplay, stats, events, and RNG",
		passive_compatibility.get("status", "") == "PASS",
		"enabled/disabled controlled-live trace comparison"
	)
	_add_check(
		"same-seed representative fixture is deterministic",
		determinism.get("status", "") == "PASS",
		"decisions, receipts, semantics, events, and RNG"
	)
	pass_identity_audit = _audit_pass_lifecycle()
	_add_check(
		"live pass identities, receivers, and closure outcomes reconcile",
		bool(pass_identity_audit.get("valid", false)),
		"no self-pass, duplicate ID, unmatched catch, wrong receiver, or post-closure event"
	)
	_add_check(
		"side-catch KICK_OUT comparison includes live target opportunity",
		side_catch_audit.get("identity_integrity", false) \
			and side_catch_audit.get("creation_source_integrity", false) \
			and String(side_catch_audit.get("opportunity_change", "UNKNOWN")) != "UNKNOWN",
		"current and destination ratings, provenance, geometry, and shot desirability"
	)
	_add_check(
		"P&R reversal progression has a classified live trace",
		pnr_audit.get("classification", "UNPROVEN") in [
			"REAL_EXECUTION_LOOP", "LEGITIMATE_MULTI_PASS_SEQUENCE", "MIXED",
		] and int(pnr_audit.get("edge_count", 0)) > 0,
		"requires pass IDs, decisions, action/phase identity, geometry, and advantage"
	)
	_add_check(
		"post kick-out source and possession are reconciled",
		post_kick_audit.get("path_capability", "") == "PROVEN" \
			and post_kick_audit.get("same_possession", false),
		"POST_ENTRY ancestry and POST_KICK_OUT live pass records"
	)
	_add_check(
		"drive-kick catch reaches a receiver decision",
		drive_kick_audit.get("path_capability", "") == "PROVEN" \
			and drive_kick_audit.get("creation_source_ancestry_preserved", false),
		"source-tagged pass release/catch and receiver decision"
	)
	var unknowns_explicit := true
	for read in READS:
		var record: Dictionary = per_read.get(read, {})
		if record.get("primary_classification") == "UNPROVEN":
			unknowns_explicit = unknowns_explicit \
				and record.get("selected_decision_id", {}).get("provenance") == "UNAVAILABLE" \
				and record.get("selected_receipt_id", {}).get("provenance") == "UNAVAILABLE" \
				and not String(record.get("blocking_limitation", "")).is_empty()
	_add_check(
		"unproven reads are explicitly marked with unavailable provenance",
		unknowns_explicit,
		"unknown is retained rather than inferred from a missing fixture"
	)


func _add_check(name: String, passed: bool, details: String) -> void:
	checks.append({
		"name": name,
		"status": "PASS" if passed else "FAIL",
		"details": details,
	})
	if not passed:
		_fail(name + ": " + details)


func _audit_pass_lifecycle() -> Dictionary:
	var fixture_results := {}
	var totals := {
		"release_count": 0, "catch_count": 0, "self_passes": 0,
		"duplicate_release_ids": 0, "unmatched_catches": 0,
		"wrong_receivers": 0, "duplicate_catches": 0,
		"events_after_closure": 0, "open_passes_at_fixture_end": 0,
		"non_live_passes": 0,
	}
	for fixture_key in fixtures:
		var fixture: Dictionary = fixtures[fixture_key]
		var events: Array = fixture.get("events", [])
		var releases_by_key := {}
		var catches_by_key := {}
		var terminated_at := {}
		var fixture_totals := {
			"release_count": 0, "catch_count": 0, "self_passes": 0,
			"duplicate_release_ids": 0, "unmatched_catches": 0,
			"wrong_receivers": 0, "duplicate_catches": 0,
			"events_after_closure": 0, "open_passes_at_fixture_end": 0,
			"non_live_passes": 0,
		}
		for event in events:
			var kind := String(event.get("kind", ""))
			if kind not in ["PASS_RELEASED", "PASS_CAUGHT", "PASS_TERMINATED"]:
				continue
			var context: Dictionary = event.get("context", {})
			var pass_id := String(context.get("pass_id", ""))
			var seed := str(context.get("game_seed", event.get("game_seed", "")))
			var possession := String(context.get("possession_id", event.get("possession_id", "")))
			var key := "%s|%s|%s" % [seed, possession, pass_id]
			if pass_id.is_empty() or seed.is_empty() or possession.is_empty():
				fixture_totals.unmatched_catches += 1 if kind == "PASS_CAUGHT" else 0
				continue
			if kind == "PASS_RELEASED":
				fixture_totals.release_count += 1
				if releases_by_key.has(key):
					fixture_totals.duplicate_release_ids += 1
				releases_by_key[key] = event
				if String(context.get("source_id", "")) \
				== String(context.get("intended_receiver_id", "")):
					fixture_totals.self_passes += 1
				if String(context.get("pass_type", "")) != "LIVE_PASS":
					fixture_totals.non_live_passes += 1
			elif kind == "PASS_CAUGHT":
				fixture_totals.catch_count += 1
				catches_by_key[key] = int(catches_by_key.get(key, 0)) + 1
				if not releases_by_key.has(key):
					fixture_totals.unmatched_catches += 1
				else:
					var release: Dictionary = releases_by_key[key]
					var release_context: Dictionary = release.get("context", {})
					if String(event.get("actor_id", "")) \
					!= String(release_context.get("intended_receiver_id", "")):
						fixture_totals.wrong_receivers += 1
					if int(terminated_at.get(key, 1_000_000_000)) \
					< int(event.get("sequence", -1)):
						fixture_totals.events_after_closure += 1
					if String(context.get("pass_type", "")) != "LIVE_PASS":
						fixture_totals.non_live_passes += 1
			else:
				terminated_at[key] = int(event.get("sequence", -1))
		for key in catches_by_key:
			if int(catches_by_key[key]) > 1:
				fixture_totals.duplicate_catches += int(catches_by_key[key]) - 1
		for key in releases_by_key:
			if not catches_by_key.has(key) and not terminated_at.has(key):
				fixture_totals.open_passes_at_fixture_end += 1
		for key in fixture_totals:
			totals[key] += int(fixture_totals[key])
		fixture_results[String(fixture_key)] = fixture_totals
	var valid: bool = totals.self_passes == 0 \
		and totals.duplicate_release_ids == 0 \
		and totals.unmatched_catches == 0 \
		and totals.wrong_receivers == 0 \
		and totals.duplicate_catches == 0 \
		and totals.events_after_closure == 0
	return {
		"identity_key": "game_seed + possession_id + pass_id",
		"valid": valid,
		"totals": totals,
		"fixtures": fixture_results,
		"open_passes_are_reported_not_silently_matched": true,
	}


func _write_report() -> void:
	var primary_rows: Array = []
	var secondary_rows: Array = []
	var checks_passed := 0
	for check in checks:
		if String(check.get("status", "")) == "PASS":
			checks_passed += 1
	var classifications := {
		"NATIVE": 0, "LEGACY_ALIASED": 0, "PARTIALLY_EXPRESSIBLE": 0,
		"NOT_EXPRESSIBLE": 0, "UNPROVEN": 0,
	}
	for read in READS:
		var record: Dictionary = per_read.get(read, {})
		if record.is_empty():
			continue
		var classification := String(record.get("primary_classification", "UNPROVEN"))
		classifications[classification] = int(classifications.get(classification, 0)) + 1
		primary_rows.append({
			"Read": read,
			"Class": CLASSES[read],
			"Synthetic selectable": record.get("synthetic_contract_selectable", false),
			"Natural live selection": record.get("live_naturally_selectable", false),
			"Legacy mapping": record.get("legacy_mapping", _unavailable()),
			"Distinct execution": _distinct_execution_entry(read),
			"Minimum endpoint": record.get("minimum_endpoint_observed", "UNPROVEN"),
			"Semantic preservation": record.get("semantic_information_loss", "UNKNOWN"),
			"Primary classification": classification,
		})
		secondary_rows.append({
			"Read": read,
			"Selection status": record.get("selection_status", "UNPROVEN"),
			"Execution status": record.get("execution_status", "UNPROVEN"),
			"Continuation capable": record.get("continuation_capable", false),
			"Terminal capable": record.get("terminal_capable", false),
			"Information lost": record.get("semantic_information_loss", "UNKNOWN"),
			"Production-ready semantics": record.get("production_ready_semantics", false),
		})
	var passed: bool = failures.is_empty() and not checks.is_empty() \
		and checks_passed == checks.size()
	var report := {
		"schema_version": "1.0",
		"phase": "8E.6R.3.1",
		"status": "PASS" if passed else "FAIL",
		"checks_passed": checks_passed,
		"checks_total": checks.size(),
		"checks": checks,
		"failures": failures,
		"read_order": READS,
		"primary_matrix": primary_rows,
		"secondary_matrix": secondary_rows,
		"per_read": per_read,
		"summary_classifications": classifications,
		"synthetic_contract_probes": synthetic_contracts,
		"fixtures": fixtures,
		"legacy_mapping_audit": _legacy_mapping_audit(),
		"drive_alias_audit": _drive_alias_audit(),
		"side_catch_kick_out": side_catch_audit,
		"pnr_reversal_progression": pnr_audit,
		"post_kick_out_capability": post_kick_audit,
		"drive_kick_capability": drive_kick_audit,
		"pass_identity_lifecycle": pass_identity_audit,
		"passive_compatibility": passive_compatibility,
		"determinism": determinism,
		"resource_cleanup": {
			"object_db_count": Performance.get_monitor(Performance.OBJECT_COUNT),
			"resources_in_use_count": Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT),
			"script_errors": failures.size(),
			"previous_r3_runtime_diagnostics": "none observed in the fresh R.3 run",
			"previous_r3_cleanup_counts": "not recorded by the R.3 validator",
		},
		"balance_changes": "NONE",
		"authentic_games": "NOT RUN",
		"future_repair_order": [
			"Separate drive intent (RIM_FINISH, ATTACK_CLOSEOUT, TURN_CORNER) at execution entry.",
			"Add explicit secondary-action boundary semantics without merging it with RESET.",
			"Propagate live closeout state into R.1 candidate legality.",
			"Preserve shot subtype/creation source for CATCH_AND_SHOOT and PULL_UP.",
			"Audit receiver-origin KICK_OUT target quality and P&R/reset loop state before changing policy.",
		],
		"final_recommendation": "READY FOR PHASE 8E.6R.4 TARGETED STRUCTURAL REPAIR" \
			if passed else "NOT READY FOR TARGETED REPAIR",
	}
	var file := FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if file == null:
		push_error("Cannot write R.3.1 capability matrix: " + REPORT_PATH)
		get_tree().quit(1)
		return
	file.store_string(JSON.stringify(report, "\t") + "\n")
	file.close()
	print("PHASE8E6R31_RESULT=" + String(report.status) \
		+ " checks=" + str(report.checks_passed) + "/" + str(report.checks_total))
	get_tree().quit(0 if passed else 1)


func _legacy_mapping_audit() -> Dictionary:
	var model = DecisionModelScript.new()
	var result := {}
	for read in READS:
		result[read] = {
			"mapping": model.legacy_decision_for_read(read),
			"semantically_distinct": _distinct_execution_entry(read),
			"preservation": "UNPROVEN" if not per_read.has(read) else (
				"LOST" if String(per_read[read].get("semantic_information_loss", "")).begins_with("LOST") else (
					"PARTIAL" if String(per_read[read].get("semantic_information_loss", "")).begins_with("PARTIAL") else "PRESERVED"
				)
			),
		}
	return result


func _drive_alias_audit() -> Dictionary:
	var reads := ["RIM_FINISH", "ATTACK_CLOSEOUT", "TURN_CORNER"]
	var rows: Array = []
	for read in reads:
		var record: Dictionary = per_read.get(read, {})
		var receipt: Dictionary = record.get("execution_evidence", {}).get("semantic_result", {})
		rows.append({
			"read": read,
			"selected_read": record.get("selected_decision_id", _unavailable()),
			"legacy_mapping": record.get("legacy_mapping", _unavailable()),
			"action_phase": record.get("execution_phases_observed", []),
			"drive_target": "rim",
			"drive_purpose": "not represented on RealTimeTeamAction; drive_finish may be inferred by event source",
			"downstream_decisions": record.get("downstream_branches_observed", []),
			"receipt_semantic_endpoint": receipt.get("semantic_endpoint", "UNAVAILABLE"),
			"can_execution_layer_distinguish_without_receipt": false,
		})
	return {
		"reads_share_legacy_command": true,
		"legacy_command": "DRIVE",
		"court_world_distinguishes_without_receipt": false,
		"read_sidecar_required_for_original_intent": true,
		"reads": rows,
	}


func _validate_passive_compatibility(inputs: Dictionary, repository) -> Dictionary:
	return _run_compatibility_check(inputs, repository)


func _fail(message: String) -> void:
	failures.append(message)

