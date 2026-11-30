extends Node

const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const WorldScript = preload("res://game/realtime/real_time_court_world.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const DecisionModelScript = preload("res://game/realtime/real_time_decision_model.gd")
const REPORT_PATH := "user://phase8e6r32_controlled_side_catch.json"
const R31_REPORT_PATH := "user://phase8e6r31_capability_matrix.json"
const FIXTURE_SEED := 853201
const SOURCE_SETUP_WATCHDOG := 520
const CONTINUATION_WATCHDOG := 900

var failures: Array[String] = []
var repository
var inputs: Dictionary = {}


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		failures.append("BasketballDataRepository is unavailable.")
		_write_report({})
		return
	inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		failures.append(String(inputs.error))
		_write_report({})
		return

	var baseline := _load_json(R31_REPORT_PATH)
	var first_run := _run_comparison_pair()
	var second_run := _run_comparison_pair()
	var deterministic := not first_run.is_empty() and not second_run.is_empty() \
		and JSON.stringify(first_run.get("determinism_projection", {})) \
		== JSON.stringify(second_run.get("determinism_projection", {}))
	var fixture: Dictionary = first_run.get("evidence", {})
	var state_equivalent := bool(fixture.get("same_state", false))
	var source_integrity := bool(fixture.get("source_pass", {}).get("valid", false))
	var target_lifecycle_valid := bool(
		fixture.get("pass_lifecycle", {}).get("valid", false)
	)
	var kick_out_candidate: Dictionary = fixture.get("read_choice", {}).get(
		"kick_out_candidate", {}
	)
	var kick_out_legal := bool(kick_out_candidate.get("legal", false))
	var destination_resolved := not String(
		fixture.get("destination", {}).get("selected_receiver_id", "")
	).is_empty()
	var destination_caught := bool(
		fixture.get("destination_pass", {}).get("caught", false)
	)
	var continuation_observed := bool(fixture.get("continuation", {}).get("observed", false))
	var classification := _classify(
		state_equivalent,
		source_integrity,
		kick_out_legal,
		destination_resolved,
		destination_caught,
		continuation_observed,
		fixture.get("read_choice", {}),
		fixture.get("destination", {})
	)
	var checks := [
		_check("R.3.1 baseline is present and preserved", not baseline.is_empty(),
			"R.3.1 JSON is read only; R.3.2 writes a separate artifact."),
		_check("Both branches reach an equivalent controlled catch state", state_equivalent,
			"Canonical state signatures must match before branch-specific evaluation."),
		_check("Source side-catch pass is identity-consistent", source_integrity,
			"Release, intended receiver, catch, and pass-registry closure agree."),
		_check("Natural read evaluation exposes a KICK_OUT candidate", kick_out_legal,
			"Candidate legality and score are reported without changing utility policy."),
		_check("Production KICK_OUT destination resolver selects a teammate",
			destination_resolved,
			"Target comes from RealTimeCourtWorld._choose_receiver and choose_pass_target."),
		_check("Destination live pass reaches its intended receiver",
			destination_caught,
			"Pass ID, intended receiver, catch receiver, and closure are reconciled."),
		_check("Post-catch continuation is observed", continuation_observed,
			"Read, pass, reset, action boundary, terminal outcome, and watchdog are captured."),
		_check("Repeated controlled fixture is deterministic", deterministic,
			"State signatures, decision evidence, target scores, events, and RNG counts match."),
	]
	for check in checks:
		if check.status != "PASS":
			failures.append(String(check.name) + ": " + String(check.details))

	var valid_fixture := not baseline.is_empty() and state_equivalent and source_integrity and kick_out_legal \
		and destination_resolved and destination_caught and target_lifecycle_valid \
		and continuation_observed and deterministic
	var status := "PASS" if valid_fixture else "FAIL"
	var recommendation := "NOT READY FOR TARGETED REPAIR"
	if classification == "PARTIALLY_PROVEN" \
	and bool(fixture.get("read_choice", {}).get("destination_quality_not_in_read_utility", false)) \
	and bool(fixture.get("destination", {}).get("resolver_quality_factors_observed", false)):
		recommendation = "READY FOR TARGETED REPAIR"
	var report := {
		"schema_version": "1.0",
		"phase": "8E.6R.3.2",
		"status": status,
		"capability_classification": classification,
		"checks_passed": _count_passed(checks),
		"checks_total": checks.size(),
		"checks": checks,
		"failures": failures,
		"fixture_seed": FIXTURE_SEED,
		"fixture_integrity": {
			"same_state": state_equivalent,
			"source_pass_consistent": source_integrity,
			"deterministic": deterministic,
			"instrumentation": "Two deterministic, separately instantiated controlled branches; no production hooks or policy changes.",
			"branch_control": "Branch A evaluates the normal decision model without executing its action. Branch B isolates KICK_OUT execution, but its destination is selected only by the production resolver.",
		},
		"baseline_r3_1": _summarize_r31_baseline(baseline),
		"same_state_comparison": fixture.get("same_state_comparison", {}),
		"source_catch": fixture.get("source_catch", {}),
		"read_choice": fixture.get("read_choice", {}),
		"destination": fixture.get("destination", {}),
		"direct_comparison": _direct_comparison(
			fixture.get("source_catch", {}),
			fixture.get("read_choice", {}),
			fixture.get("destination", {})
		),
		"destination_pass": fixture.get("destination_pass", {}),
		"pass_lifecycle": fixture.get("pass_lifecycle", {}),
		"continuation": fixture.get("continuation", {}),
		"determinism": {
			"status": "PASS" if deterministic else "FAIL",
			"seed": FIXTURE_SEED,
			"runs_compared": 2,
			"random_draw_counts": [
				fixture.get("same_state_comparison", {}).get("branch_a_rng_draw_count"),
				fixture.get("same_state_comparison", {}).get("branch_b_rng_draw_count"),
			],
		},
		"regressions": _regression_state(),
		"authentic_games": "NOT RUN",
		"gameplay_changes": "NONE",
		"recommendation": recommendation,
		"changed_files": [
			"game/realtime/phase8e6r32_validator.gd: deterministic fixture and audit report",
			"game/realtime/phase8e6r32_validator.tscn: validator launch scene",
			REPORT_PATH + ": generated controlled comparison evidence",
		],
		"explicit_non_changes": [
			"Basketball thresholds",
			"Decision weights",
			"Read priorities",
			"Player ratings",
			"Movement behavior",
			"Pass behavior",
			"Spacing",
			"P&R behavior",
			"Action progression",
		],
	}
	_write_report(report)


func _run_comparison_pair() -> Dictionary:
	var branch_a = _new_world(FIXTURE_SEED)
	var branch_b = _new_world(FIXTURE_SEED)
	if branch_a == null or branch_b == null:
		if branch_a != null:
			branch_a.queue_free()
		if branch_b != null:
			branch_b.queue_free()
		return {}
	var source_a := _reach_source_catch(branch_a)
	var source_b := _reach_source_catch(branch_b)
	if source_a.is_empty() or source_b.is_empty():
		branch_a.queue_free()
		branch_b.queue_free()
		return {}

	var state_a := capture_controlled_state_signature(branch_a, source_a)
	var state_b := capture_controlled_state_signature(branch_b, source_b)
	var state_a_snapshot: Dictionary = state_a.duplicate(true)
	var state_b_snapshot: Dictionary = state_b.duplicate(true)
	var state_a_field_count := state_a_snapshot.size()
	var state_b_field_count := state_b_snapshot.size()
	var rng_a_at_catch: int = branch_a.random_draw_count
	var rng_b_at_catch: int = branch_b.random_draw_count
	var same_state := state_a_field_count > 0 and state_b_field_count > 0 \
		and JSON.stringify(state_a_snapshot) == JSON.stringify(state_b_snapshot) \
		and rng_a_at_catch == rng_b_at_catch
	var evaluation_a := _evaluate_natural_read(branch_a, source_a)
	var evaluation_b := _evaluate_natural_read(branch_b, source_b)
	var read_evaluation_identical := JSON.stringify(evaluation_a) == JSON.stringify(evaluation_b)
	var destination_result := _execute_kick_out_branch(branch_b, source_b, evaluation_b)
	var continuation := _observe_continuation(branch_b, destination_result)
	var destination_catch: Dictionary = continuation.get("destination_catch", {})
	var pass_result: Dictionary = destination_result.get("pass", {})
	pass_result["catch"] = destination_catch
	pass_result["caught"] = not destination_catch.is_empty()
	pass_result["closure"] = "CAUGHT" if not destination_catch.is_empty() else (
		"OPEN" if bool(pass_result.get("started", false)) else "NOT_RELEASED"
	)
	destination_result["pass"] = pass_result
	var pass_lifecycle := _audit_pass_lifecycle(branch_b, source_a.pass_id, destination_result)
	var source_pass := _audit_single_pass(branch_a, source_a.pass_id)
	var evidence := {
		"same_state": same_state and read_evaluation_identical,
		"same_state_comparison": {
			"method": "Independent worlds use the same seed, scenario, roster, coaching, setup inputs, and tick progression; values below are captured at the first side catch before branch-specific work.",
			"state_signatures_identical": same_state,
			"branch_a_state_field_count": state_a_field_count,
			"branch_b_state_field_count": state_b_field_count,
			"branch_a_state_fields": state_a_snapshot.keys(),
			"branch_b_state_fields": state_b_snapshot.keys(),
			"natural_read_evaluations_identical": read_evaluation_identical,
			"branch_a_state": state_a_snapshot,
			"branch_b_state": state_b_snapshot,
			"branch_a_rng_draw_count": rng_a_at_catch,
			"branch_b_rng_draw_count": rng_b_at_catch,
		},
		"source_pass": source_pass,
		"source_catch": _source_catch_evidence(branch_a, source_a, evaluation_a),
		"read_choice": _read_choice_evidence(evaluation_a),
		"destination": destination_result.get("destination", {}),
		"destination_pass": destination_result.get("pass", {}),
		"pass_lifecycle": pass_lifecycle,
		"continuation": continuation,
	}
	var projection := {
		"evidence": evidence,
		"branch_a_rng": branch_a.random_draw_count,
		"branch_b_rng": branch_b.random_draw_count,
		"branch_a_events": _event_projection(branch_a.event_history),
		"branch_b_events": _event_projection(branch_b.event_history),
	}
	branch_a.queue_free()
	branch_b.queue_free()
	return {"evidence": evidence, "determinism_projection": projection}


func _new_world(seed: int):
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
		failures.append("World configuration failed: " + "; ".join(issues))
		world.free()
		return null
	world.execution_receipts_enabled = true
	world.semantic_observation_enabled = true
	world.side_catch_audit_enabled = true
	add_child(world)
	return world


func _reach_source_catch(world) -> Dictionary:
	if not world.start_scenario("DRIVE_AND_KICK"):
		failures.append("DRIVE_AND_KICK scenario could not start.")
		return {}
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	var handler = _best_player(world.team_agents[offense.team_code], "pass-accuracy", true)
	if handler == null:
		failures.append("No source handler is available.")
		return {}
	var layout_configured := false
	var source_pass_id := ""
	for _tick in range(SOURCE_SETUP_WATCHDOG):
		world.advance_ticks(1)
		var action = offense.active_team_action
		if action != null and not layout_configured:
			var receiver = _side_receiver(world, offense, handler)
			if receiver == null:
				failures.append("No distinct side-catch receiver is available.")
				return {}
			_configure_side_layout(world, offense, defense, handler, receiver)
			action.handler_id = handler.player_id
			action.receiver_id = receiver.player_id
			_set_ball_handler(world, handler)
			layout_configured = true
		var releases := _events_of_kind(world.event_history, "PASS_RELEASED")
		if releases.size() > 0 and source_pass_id.is_empty():
			source_pass_id = String(releases[0].get("context", {}).get("pass_id", ""))
			world.outcomes_enabled = false
			world.selected_scenario = "CONTINUOUS"
		if not source_pass_id.is_empty():
			var catches := _events_of_kind(world.event_history, "PASS_CAUGHT")
			for caught in catches:
				if String(caught.get("context", {}).get("pass_id", "")) == source_pass_id:
					return {
						"pass_id": source_pass_id,
						"release": _event_for_pass(world.event_history, "PASS_RELEASED", source_pass_id),
						"catch": caught,
						"handler": world.agents_by_id.get(String(caught.get("actor_id", ""))),
						"action": offense.active_team_action,
					}
		if not world.invariant_failure.is_empty():
			failures.append("Source fixture invariant: " + world.invariant_failure)
			return {}
	failures.append("Source side-catch fixture did not reach a catch within the watchdog.")
	return {}


func _configure_side_layout(world, offense, defense, handler, receiver) -> void:
	var positions := {
		"PG": "TOP",
		"SG": "RIGHT_WING",
		"SF": "LEFT_WING",
		"PF": "LEFT_CORNER",
		"C": "LEFT_LOW_POST",
	}
	for teammate in world.team_agents.get(offense.team_code, []):
		var zone := String(positions.get(String(teammate.slot), "TOP"))
		var position: Vector2 = CourtSpaceScript.zone(zone, offense.attacks_left)
		teammate.position = position
		teammate.target_position = position
		teammate.velocity = Vector2.ZERO
		if teammate != handler and teammate != receiver:
			teammate.role = "SPACER" if teammate.slot in ["SG", "SF", "PF"] else "ROLL"
	handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
	handler.target_position = handler.position
	handler.velocity = Vector2.ZERO
	receiver.position = CourtSpaceScript.zone("RIGHT_CORNER", offense.attacks_left)
	receiver.target_position = receiver.position
	receiver.velocity = Vector2.ZERO
	receiver.role = "SPACER"
	for defender_agent in world.team_agents.get(defense.team_code, []):
		defender_agent.position = CourtSpaceScript.zone("BACK_CENTER", offense.attacks_left)
		defender_agent.target_position = defender_agent.position
		defender_agent.velocity = Vector2.ZERO
	var receiver_matchup = world.agents_by_id.get(
		world._defender_for_matchup(defense, receiver.player_id)
	)
	if receiver_matchup != null:
		receiver_matchup.position = receiver.position + Vector2(
			0.0, 0.22 if receiver.position.y < 0.5 else -0.22
		)
		receiver_matchup.target_position = receiver_matchup.position
	var target_candidates := _spacer_candidates(world, offense, handler, receiver)
	if not target_candidates.is_empty():
		var guarded_target = target_candidates[0]
		var defender = world.agents_by_id.get(
			world._defender_for_matchup(defense, guarded_target.player_id)
		)
		if defender != null:
			defender.position = guarded_target.position + Vector2(
				0.0, 0.16 if guarded_target.position.y < 0.5 else -0.16
			)
			defender.target_position = defender.position
	_set_ball_handler(world, handler)
	world.game_authority.game.shot_clock_seconds = 24.0
	offense.active_team_action.handler_id = handler.player_id
	offense.active_team_action.receiver_id = receiver.player_id


func _side_receiver(world, offense, handler):
	var preferred = offense.agents_by_slot.get("SG")
	if preferred != null and preferred.player_id != handler.player_id:
		return preferred
	for player in world.team_agents.get(offense.team_code, []):
		if player.player_id != handler.player_id:
			return player
	return null


func _spacer_candidates(world, offense, handler, receiver) -> Array:
	var result: Array = []
	for player in world.team_agents.get(offense.team_code, []):
		if player.player_id == handler.player_id or player.player_id == receiver.player_id:
			continue
		if player.role == "SPACER":
			result.append(player)
	return result


func capture_controlled_state_signature(world, source: Dictionary) -> Dictionary:
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	var action = source.get("action")
	var player_states: Array[Dictionary] = []
	for player in world.agents:
		player_states.append({
			"player_id": player.player_id,
			"team_code": player.team_code,
			"slot": player.slot,
			"role": player.role,
			"position": _vector(player.position),
			"target_position": _vector(player.target_position),
			"velocity": _vector(player.velocity),
			"matchup_player_id": player.matchup_player_id,
			"ratings": _rating_snapshot(player),
		})
	player_states.sort_custom(func(a, b): return String(a.player_id) < String(b.player_id))
	var game = world.game_authority.game if world.game_authority != null else null
	var score_map = world.game_authority.score_map() if world.game_authority != null else {}
	var state: Dictionary = {
		"game_seed": world.real_time_seed,
		"possession_id": world.possession_id,
		"possession_team": world.possession_team_code,
		"possession_flow": (
			world.game_authority.current_flow_name()
			if world.game_authority != null else "UNAVAILABLE"
		),
		"ball": {
			"state": world.ball.state,
			"owner_id": world.ball.owner_id,
			"position": _vector(world.ball.position),
			"pass_id": world.ball.pass_id,
		},
		"receiver_id": String(source.get("handler").player_id),
		"action": {
			"action_id": action.action_id if action != null else "",
			"action_number": world.telemetry_action_number,
			"kind": action.kind if action != null else "",
			"phase": action.phase if action != null else "",
			"phase_generation": action.phase_generation if action != null else -1,
			"primary_action": world.telemetry_primary_action,
			"creation_source": world.telemetry_creation_source,
			"handler_id": action.handler_id if action != null else "",
			"receiver_id": action.receiver_id if action != null else "",
		},
		"direction_attacks_left": offense.attacks_left,
		"rim_position": _vector(CourtSpaceScript.rim(offense.attacks_left)),
		"game_clock_seconds": game.game_clock_seconds if game != null else null,
		"shot_clock_seconds": game.shot_clock_seconds if game != null else null,
		"score": score_map,
		"random_draw_count": world.random_draw_count,
		"tick_index": world.tick_index,
		"team_context": {
			"offense_team": offense.team_code,
			"defense_team": defense.team_code,
			"coaching_philosophy": offense.coaching.offensive_philosophy,
			"pace": offense.coaching.pace,
		},
		"source_pass_id": source.get("pass_id", ""),
		"source_catch_event": _event_identity(source.get("catch", {})),
		"players": player_states,
	}
	return state


func _evaluate_natural_read(world, source: Dictionary) -> Dictionary:
	var handler = source.get("handler")
	var action = source.get("action")
	var offense = world.team_controllers.get(world.possession_team_code)
	var defenders: Array = world.team_agents.get(
		world._opponent_team_code(world.possession_team_code), []
	)
	var shot_points := CourtSpaceScript.shot_value(handler.position, offense.attacks_left)
	var decision_id := "decision:%d:%s:%s:%d:%d" % [
		world.real_time_seed, world.possession_id, action.action_id,
		action.phase_generation, world.tick_index,
	]
	var metadata := {
		"decision_id": decision_id,
		"decision_id_source": "stable tuple string from game_seed, possession_id, action_id, phase_generation, and tick",
		"game_seed": world.real_time_seed,
		"possession_id": world.possession_id,
		"decision_tick": world.tick_index,
		"action_number": world.telemetry_action_number,
		"action_id": action.action_id,
		"action_phase_generation": action.phase_generation,
		"handler_id": handler.player_id,
		"handler_team_id": handler.team_code,
		"primary_action": world.telemetry_primary_action,
		"creation_source": world.telemetry_creation_source,
		"action_phase": "RECEIVER_DECISION",
		"ball_state": "CONTROLLED",
		"pass_catch_context": world._catch_observation.duplicate(true),
	}
	var result: Dictionary = offense.decision_model.evaluate_handler(
		handler,
		world.team_agents[offense.team_code],
		defenders,
		CourtSpaceScript.rim(offense.attacks_left),
		offense.coaching,
		action.kind,
		shot_points,
		world.game_authority.game.shot_clock_seconds,
		metadata
	)
	return {
		"decision_id": decision_id,
		"handler_id": handler.player_id,
		"selected_legacy_decision": result.get("selected", ""),
		"selected_reason": result.get("reason", ""),
		"legacy_scores": result.get("scores", {}),
		"shot_desirability": result.get("shot_desirability", {}),
		"read_react_contract": result.get("read_react_contract", {}),
	}


func _source_catch_evidence(world, source: Dictionary, evaluation: Dictionary) -> Dictionary:
	var handler = source.get("handler")
	var catch_event: Dictionary = source.get("catch", {})
	var catch_context: Dictionary = catch_event.get("context", {})
	var contract: Dictionary = evaluation.get("read_react_contract", {})
	var shot: Dictionary = contract.get("shot_context", {})
	var defenders: Array = world.team_agents.get(
		world._opponent_team_code(world.possession_team_code), []
	)
	var nearest = world._nearest_defender_in_feet(handler.position, defenders)
	var rating_key := String(shot.get("rating_key", "shot-3pt"))
	return {
		"game_seed": world.real_time_seed,
		"possession_id": world.possession_id,
		"pass_id": source.get("pass_id", ""),
		"pass_type": catch_context.get("pass_type", ""),
		"creation_source": catch_event.get("creation_source", ""),
		"receiver_id": handler.player_id,
		"zone": CourtSpaceScript.shot_zone(handler.position,
			world.team_controllers[handler.team_code].attacks_left),
		"position": _vector(handler.position),
		"shot_points": shot.get("shot_points"),
		"rating_key": rating_key,
		"rating": {
			"value": handler.get_attribute(rating_key, 50),
			"source": handler.attribute_source(rating_key),
		},
		"closest_defender_id": nearest.player_id if nearest != null else "",
		"closest_defender_distance_feet": (
			CourtSpaceScript.distance_feet(handler.position, nearest.position)
			if nearest != null else null
		),
		"closest_defender_matchup": nearest.matchup_player_id if nearest != null else "",
		"game_clock_seconds": world.game_authority.game.game_clock_seconds,
		"shot_clock_seconds": world.game_authority.game.shot_clock_seconds,
		"score": world.game_authority.score_map(),
		"shot_eligibility": {
			"eligible": shot.get("eligible", false),
			"reason": shot.get("ineligible_reason", ""),
		},
		"shot_desirability": evaluation.get("shot_desirability", {}),
		"available_reads": _candidate_summary(contract),
		"selected_read": contract.get("selected_read", ""),
		"selected_utility": contract.get("selected_utility"),
		"selected_reason_codes": contract.get("reason_codes", []),
		"catch_event": _event_identity(catch_event),
		"decision_id": evaluation.get("decision_id", ""),
	}


func _read_choice_evidence(evaluation: Dictionary) -> Dictionary:
	var contract: Dictionary = evaluation.get("read_react_contract", {})
	var kick_out: Dictionary = _candidate(contract, "KICK_OUT")
	var shot: Dictionary = _candidate(contract, "CATCH_AND_SHOOT")
	var context: Dictionary = contract.get("context", {})
	var target_player := String(kick_out.get("target_player_id", ""))
	var utility_components: Dictionary = kick_out.get("utility_components", {})
	return {
		"decision_id": evaluation.get("decision_id", ""),
		"natural_selected_read": contract.get("selected_read", ""),
		"natural_selected_legacy_decision": evaluation.get("selected_legacy_decision", ""),
		"selected_reason": evaluation.get("selected_reason", ""),
		"candidate_capabilities": context.get("candidate_capabilities", {}),
		"available_reads": _candidate_summary(contract),
		"kick_out_candidate": kick_out,
		"catch_and_shoot_candidate": shot,
		"kick_out_candidate_target_id": target_player,
		"kick_out_utility_components": utility_components,
		"destination_quality_not_in_read_utility": (
			utility_components.get("shot_quality", null) == 0.0
			and target_player.is_empty()
		),
		"contract_preserves_candidate_targets": not target_player.is_empty(),
		"question_a": "READ_EVALUATION_HAS_NO_RESOLVED_DESTINATION_QUALITY"
			if target_player.is_empty() and utility_components.get("shot_quality", null) == 0.0
			else "READ_EVALUATION_DESTINATION_CONTEXT_OBSERVED",
	}


func _execute_kick_out_branch(world, source: Dictionary, evaluation: Dictionary) -> Dictionary:
	var handler = source.get("handler")
	var action = source.get("action")
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world._opponent_team_code(world.possession_team_code))
	var candidate: Dictionary = _candidate(
		evaluation.get("read_react_contract", {}), "KICK_OUT"
	)
	var target_id := String(action.receiver_id)
	var target = world._choose_receiver(handler, offense, defense, target_id, "SPACER")
	var selection: Dictionary = world._pass_selection_observation.duplicate(true)
	var target_candidates := _destination_candidates(world, handler, selection)
	var selected_id := String(selection.get("receiver_id", ""))
	var destination := {
		"selection_method": "RealTimeCourtWorld._choose_receiver -> DecisionModel.choose_pass_target",
		"fixture_branch_control": "KICK_OUT execution isolated after natural read evaluation; receiver is not forced.",
		"candidate_legal": bool(candidate.get("legal", false)),
		"candidate_value": candidate.get("utility"),
		"candidate_reason_codes": candidate.get("reason_codes", []),
		"available_spacer_ids": _spacer_ids(world, offense, handler),
		"preferred_receiver_id": target_id,
		"preferred_role": "SPACER",
		"resolver": selection,
		"all_destination_candidates": target_candidates,
		"selected_receiver_id": selected_id,
		"selected_destination": {},
		"action_number_at_selection": world.telemetry_action_number,
		"resolver_quality_factors_observed": not target_candidates.is_empty()
			and selection.has("scores") and selection.has("details"),
	}
	if target != null:
		destination.selected_destination = _destination_opportunity(world, target, selection)
	var pass_evidence := {
		"started": false,
		"pass_id": "",
		"release": {},
		"catch": {},
		"caught": false,
		"closure": "NOT_RELEASED",
	}
	if target == null or selected_id != target.player_id or not bool(candidate.get("legal", false)):
		return {"destination": destination, "pass": pass_evidence}

	world.outcomes_enabled = true
	action.decision = "KICK_OUT"
	var purpose := "EXTRA_PASS" if action.kind == "DRIVE_AND_KICK" \
		or world._pending_creation_source == "DRIVE_KICK" else "DECISION_PASS"
	var started: bool = world._start_pass(handler, target, action, purpose)
	pass_evidence.started = started
	if not started:
		return {"destination": destination, "pass": pass_evidence}
	action.set_phase("PASS_FLIGHT")
	var release: Dictionary = _event_for_pass(
		world.event_history, "PASS_RELEASED", String(world.ball.pass_id)
	)
	pass_evidence.pass_id = String(world.ball.pass_id)
	pass_evidence.release = release
	pass_evidence.intended_receiver_id = release.get(
		"context", {}
	).get("intended_receiver_id", "")
	pass_evidence.selected_target_at_release = release.get(
		"context", {}
	).get("target_selection", {})
	pass_evidence.target_at_release = destination.get("selected_destination", {})
	return {"destination": destination, "pass": pass_evidence}


func _observe_continuation(world, destination_result: Dictionary) -> Dictionary:
	var pass_id := String(destination_result.get("pass", {}).get("pass_id", ""))
	if pass_id.is_empty():
		return {"observed": false, "reason": "No KICK_OUT pass was released."}
	var start_sequence := int(
		destination_result.get("pass", {}).get("release", {}).get("sequence", -1)
	)
	var target_catch: Dictionary = {}
	var decisions: Array[Dictionary] = []
	var releases: Array[Dictionary] = []
	var outcomes: Array[Dictionary] = []
	var repeated_decisions := 0
	var last_signature := ""
	var terminal := false
	var processed_sequences := {}
	for _tick in range(CONTINUATION_WATCHDOG):
		world.advance_ticks(1)
		var events: Array = world.event_history
		for event in events:
			var sequence := int(event.get("sequence", -1))
			if sequence <= start_sequence or processed_sequences.has(sequence):
				continue
			processed_sequences[sequence] = true
			var kind := String(event.get("kind", ""))
			if kind == "PASS_CAUGHT" \
			and String(event.get("context", {}).get("pass_id", "")) == pass_id \
			and target_catch.is_empty():
				target_catch = event.duplicate(true)
			elif kind == "DECISION":
				decisions.append(_decision_summary(event))
				var signature := "%s|%s|%s" % [
					event.get("actor_id", ""),
					event.get("detail", ""),
					event.get("context", {}).get("action_id", ""),
				]
				if signature == last_signature:
					repeated_decisions += 1
				last_signature = signature
			elif kind == "PASS_RELEASED":
				releases.append(_pass_event_summary(event))
			elif kind in ["SHOT_RELEASED", "SHOT_RESOLVED", "TURNOVER", "STEAL", "FOUL"]:
				outcomes.append({"kind": kind, "sequence": event.get("sequence"),
					"actor_id": event.get("actor_id"), "detail": event.get("detail")})
				if kind in ["SHOT_RESOLVED", "TURNOVER", "STEAL", "FOUL"]:
					terminal = true
		if not world.invariant_failure.is_empty() or terminal:
			break
		if world.game_authority != null and world.game_authority.game.final:
			terminal = true
			break
	var pass_events := _events_for_pass(world.event_history, pass_id)
	var destination_catch := {}
	for event in pass_events:
		if String(event.get("kind", "")) == "PASS_CAUGHT":
			destination_catch = event
			break
	var receiver_decision := {}
	if not destination_catch.is_empty():
		for event in world.event_history:
			if String(event.get("kind", "")) == "DECISION" \
			and int(event.get("sequence", -1)) > int(destination_catch.get("sequence", -1)) \
			and String(event.get("actor_id", "")) == String(
				destination_catch.get("actor_id", "")
			):
				receiver_decision = _decision_summary(event)
				break
	var action = world.team_controllers.get(world.possession_team_code).active_team_action
	return {
		"observed": not destination_catch.is_empty() and not receiver_decision.is_empty(),
		"destination_catch": _event_identity(destination_catch),
		"next_read": receiver_decision,
		"subsequent_decisions": decisions,
		"subsequent_pass_releases": releases,
		"terminal_outcomes": outcomes,
		"action_number_before": destination_result.get("destination", {}).get(
			"action_number_at_selection", world.telemetry_action_number
		),
		"action_number_after": world.telemetry_action_number,
		"action_number_advanced": world.telemetry_action_number > int(
			destination_result.get("destination", {}).get(
				"action_number_at_selection", world.telemetry_action_number
			)
		),
		"repeated_decision_signatures": repeated_decisions,
		"watchdog_triggered": not world.invariant_failure.is_empty(),
		"watchdog_error": world.invariant_failure,
		"terminal_possession_outcome_observed": terminal,
		"active_action_phase_at_stop": action.phase if action != null else "NONE",
		"ticks_observed": min(CONTINUATION_WATCHDOG, world.tick_index - int(
			destination_catch.get("tick", world.tick_index)
		)),
	}


func _audit_single_pass(world, pass_id: String) -> Dictionary:
	var release := _event_for_pass(world.event_history, "PASS_RELEASED", pass_id)
	var caught := _event_for_pass(world.event_history, "PASS_CAUGHT", pass_id)
	var record: Dictionary = world.pass_registry.records.get(pass_id, {})
	var release_context: Dictionary = release.get("context", {})
	var catch_context: Dictionary = caught.get("context", {})
	return {
		"pass_id": pass_id,
		"release_observed": not release.is_empty(),
		"catch_observed": not caught.is_empty(),
		"release_source_id": release_context.get("source_id", ""),
		"intended_receiver_id": release_context.get("intended_receiver_id", ""),
		"actual_receiver_id": caught.get("actor_id", ""),
		"registry_status": record.get("status", "UNKNOWN"),
		"valid": not release.is_empty() and not caught.is_empty()
			and String(release_context.get("source_id", ""))
				!= String(release_context.get("intended_receiver_id", ""))
			and String(release_context.get("intended_receiver_id", ""))
				== String(caught.get("actor_id", ""))
			and String(record.get("status", "")) == "CAUGHT"
			and String(catch_context.get("pass_id", "")) == pass_id,
	}


func _direct_comparison(source: Dictionary, read_choice: Dictionary, destination: Dictionary) -> Dictionary:
	var source_shot: Dictionary = source.get("shot_desirability", {})
	var dest_shot: Dictionary = destination.get("selected_destination", {}).get(
		"shot_opportunity", {}
	).get("desirability", {})
	return {
		"aggregate_quality_score": "NOT CREATED",
		"source_shot": {
			"rating": source.get("rating", {}),
			"defender_distance_feet": source.get("closest_defender_distance_feet"),
			"desirability_quality": source_shot.get("quality"),
			"openness": source_shot.get("openness"),
			"desirable": source_shot.get("desirable"),
		},
		"kick_out_destination_shot": {
			"rating": destination.get("selected_destination", {}).get("rating", {}),
			"defender_distance_feet": destination.get(
				"selected_destination", {}
			).get("nearest_defender", {}).get("nearest_distance_feet"),
			"desirability_quality": dest_shot.get("quality"),
			"openness": dest_shot.get("openness"),
			"desirable": dest_shot.get("desirable"),
			"target_score": destination.get("selected_destination", {}).get("target_score"),
			"target_score_factors": destination.get(
				"selected_destination", {}
			).get("target_score_factors", {}),
		},
		"read_choice_values": {
			"natural_selected_read": read_choice.get("natural_selected_read", ""),
			"kick_out_candidate_utility": read_choice.get(
				"kick_out_candidate", {}
			).get("utility"),
			"kick_out_candidate_components": read_choice.get(
				"kick_out_utility_components", {}
			),
		},
		"read_utility_and_target_score_are_comparable": false,
		"interpretation": "Compare exposed factors individually; the read utility and target-resolver score are different quantities.",
	}


func _audit_pass_lifecycle(world, source_pass_id: String, destination_result: Dictionary) -> Dictionary:
	var releases_by_id := {}
	var catches_by_id := {}
	var duplicate_release_ids := 0
	var duplicate_catches := 0
	var wrong_receivers := 0
	var unmatched_catches := 0
	var self_passes := 0
	for event in world.event_history:
		var kind := String(event.get("kind", ""))
		if kind not in ["PASS_RELEASED", "PASS_CAUGHT"]:
			continue
		var context: Dictionary = event.get("context", {})
		var id := String(context.get("pass_id", ""))
		if id.is_empty():
			continue
		if kind == "PASS_RELEASED":
			if releases_by_id.has(id):
				duplicate_release_ids += 1
			releases_by_id[id] = event
			if String(context.get("source_id", "")) \
			== String(context.get("intended_receiver_id", "")):
				self_passes += 1
		else:
			if catches_by_id.has(id):
				duplicate_catches += 1
			catches_by_id[id] = event
			if not releases_by_id.has(id):
				unmatched_catches += 1
			else:
				var release_context: Dictionary = releases_by_id[id].get("context", {})
				if String(release_context.get("intended_receiver_id", "")) \
				!= String(event.get("actor_id", "")):
					wrong_receivers += 1
	var open_passes := 0
	for id in releases_by_id:
		if not catches_by_id.has(id):
			open_passes += 1
	var source := _audit_single_pass(world, source_pass_id)
	var destination_id := String(destination_result.get("pass", {}).get("pass_id", ""))
	var destination := _audit_single_pass(world, destination_id) if not destination_id.is_empty() else {}
	var valid := duplicate_release_ids == 0 and duplicate_catches == 0 \
		and wrong_receivers == 0 and unmatched_catches == 0 and self_passes == 0 \
		and bool(source.get("valid", false)) \
		and bool(destination.get("valid", false))
	return {
		"identity_key": "game_seed + possession_id + pass_id",
		"valid": valid,
		"source_pass": source,
		"destination_pass": destination,
		"release_count": releases_by_id.size(),
		"catch_count": catches_by_id.size(),
		"duplicate_release_ids": duplicate_release_ids,
		"duplicate_catches": duplicate_catches,
		"wrong_receivers": wrong_receivers,
		"unmatched_catches": unmatched_catches,
		"self_passes": self_passes,
		"open_passes_at_stop": open_passes,
		"open_pass_ids": _open_pass_ids(world),
	}


func _destination_candidates(world, passer, selection: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var offense = world.team_controllers.get(world.possession_team_code)
	var defenders: Array = world.team_agents.get(
		world._opponent_team_code(world.possession_team_code), []
	)
	var scores: Dictionary = selection.get("scores", {})
	var details: Dictionary = selection.get("details", {})
	for player in world.team_agents.get(offense.team_code, []):
		if player.player_id == passer.player_id:
			continue
		result.append({
			"player_id": player.player_id,
			"role": player.role,
			"position": _vector(player.position),
			"rating": _rating_field(player, "shot-3pt"),
			"nearest_defender": _defender_snapshot(world, player, defenders),
			"shot_opportunity": _shot_opportunity(world, player, defenders),
			"target_score": scores.get(player.player_id),
			"target_score_factors": details.get(player.player_id, {}),
			"selected": String(selection.get("receiver_id", "")) == player.player_id,
		})
	return result


func _destination_opportunity(world, player, selection: Dictionary) -> Dictionary:
	var defenders: Array = world.team_agents.get(
		world._opponent_team_code(world.possession_team_code), []
	)
	return {
		"player_id": player.player_id,
		"role": player.role,
		"position": _vector(player.position),
		"rating": _rating_field(player, "shot-3pt"),
		"nearest_defender": _defender_snapshot(world, player, defenders),
		"shot_opportunity": _shot_opportunity(world, player, defenders),
		"target_score": selection.get("scores", {}).get(player.player_id),
		"target_score_factors": selection.get("details", {}).get(player.player_id, {}),
		"selection_reason": selection.get("reason", ""),
	}


func _shot_opportunity(world, player, defenders: Array) -> Dictionary:
	var offense = world.team_controllers.get(player.team_code)
	var rim := CourtSpaceScript.rim(offense.attacks_left)
	var shot_points := CourtSpaceScript.shot_value(player.position, offense.attacks_left)
	var model = DecisionModelScript.new()
	var desirability: Dictionary = model.evaluate_shot_desirability(
		player,
		defenders,
		rim,
		shot_points,
		world.game_authority.game.shot_clock_seconds,
		offense.coaching
	)
	return {
		"shot_points": shot_points,
		"shot_zone": CourtSpaceScript.shot_zone(player.position, offense.attacks_left),
		"eligibility": shot_points in [2, 3],
		"desirability": desirability,
	}


func _defender_snapshot(world, player, defenders: Array) -> Dictionary:
	var nearest = world._nearest_defender_in_feet(player.position, defenders)
	var primary = world._defender_for_matchup(
		world.team_controllers.get(world._opponent_team_code(player.team_code)),
		player.player_id
	)
	return {
		"nearest_defender_id": nearest.player_id if nearest != null else "",
		"nearest_distance_feet": (
			CourtSpaceScript.distance_feet(player.position, nearest.position)
			if nearest != null else null
		),
		"primary_matchup_id": primary,
		"nearest_is_primary_matchup": nearest != null \
			and String(nearest.player_id) == String(primary),
		"nearest_position": _vector(nearest.position) if nearest != null else [],
	}


func _rating_field(player, key: String) -> Dictionary:
	return {
		"value": player.get_attribute(key, 50),
		"source": player.attribute_source(key),
	}


func _rating_snapshot(player) -> Dictionary:
	var result := {}
	for key in ["shot-3pt", "mid-range-shot", "pass-accuracy", "hands", "ball-handle"]:
		result[key] = _rating_field(player, key)
	return result


func _candidate_summary(contract: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for candidate in contract.get("candidates", []):
		result.append({
			"read": candidate.get("read", ""),
			"class": candidate.get("class", ""),
			"legal": candidate.get("legal", false),
			"utility": candidate.get("utility"),
			"utility_components": candidate.get("utility_components", {}),
			"reason_codes": candidate.get("reason_codes", []),
			"legality_reason": candidate.get("legality_reason", ""),
			"target_player_id": candidate.get("target_player_id", ""),
		})
	return result


func _candidate(contract: Dictionary, read: String) -> Dictionary:
	for candidate in contract.get("candidates", []):
		if String(candidate.get("read", "")) == read:
			return candidate
	return {}


func _spacer_ids(world, offense, handler) -> Array[String]:
	var result: Array[String] = []
	for player in world.team_agents.get(offense.team_code, []):
		if player.player_id != handler.player_id and player.role == "SPACER":
			result.append(String(player.player_id))
	return result


func _decision_summary(event: Dictionary) -> Dictionary:
	var context: Dictionary = event.get("context", {})
	return {
		"sequence": event.get("sequence"),
		"tick": event.get("tick"),
		"actor_id": event.get("actor_id", ""),
		"selected_read": context.get("selected", event.get("detail", "")),
		"decision_id": context.get("decision_id", ""),
		"pass_id": context.get("pass_id", ""),
		"shot_desirability": context.get("shot_desirability", {}),
		"utilities": context.get("utilities", {}),
	}


func _pass_event_summary(event: Dictionary) -> Dictionary:
	var context: Dictionary = event.get("context", {})
	return {
		"sequence": event.get("sequence"),
		"tick": event.get("tick"),
		"pass_id": context.get("pass_id", ""),
		"source_id": context.get("source_id", ""),
		"intended_receiver_id": context.get("intended_receiver_id", ""),
		"purpose": context.get("purpose", ""),
		"creation_source": event.get("creation_source", ""),
	}


func _event_for_pass(events: Array, kind: String, pass_id: String) -> Dictionary:
	for event in events:
		if String(event.get("kind", "")) == kind \
		and String(event.get("context", {}).get("pass_id", "")) == pass_id:
			return event
	return {}


func _events_for_pass(events: Array, pass_id: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for event in events:
		if String(event.get("context", {}).get("pass_id", "")) == pass_id:
			result.append(event)
	return result


func _events_of_kind(events: Array, kind: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for event in events:
		if String(event.get("kind", "")) == kind:
			result.append(event)
	return result


func _event_identity(event: Dictionary) -> Dictionary:
	if event.is_empty():
		return {}
	var context: Dictionary = event.get("context", {})
	return {
		"kind": event.get("kind", ""),
		"sequence": event.get("sequence", -1),
		"tick": event.get("tick", -1),
		"game_seed": event.get("game_seed"),
		"possession_id": event.get("possession_id", ""),
		"action_number": event.get("action_number"),
		"actor_id": event.get("actor_id", ""),
		"pass_id": context.get("pass_id", ""),
		"pass_type": context.get("pass_type", ""),
		"creation_source": event.get("creation_source", ""),
		"source_id": context.get("source_id", ""),
		"intended_receiver_id": context.get("intended_receiver_id", ""),
		"actual_receiver_id": event.get("actor_id", ""),
		"purpose": context.get("purpose", ""),
	}


func _open_pass_ids(world) -> Array[String]:
	var result: Array[String] = []
	for pass_id in world.pass_registry.records:
		if String(world.pass_registry.records[pass_id].get("status", "")) == "OPEN":
			result.append(String(pass_id))
	return result


func _event_projection(events: Array) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for event in events:
		var context: Dictionary = event.get("context", {})
		result.append({
			"kind": event.get("kind", ""),
			"sequence": event.get("sequence"),
			"tick": event.get("tick"),
			"actor_id": event.get("actor_id", ""),
			"detail": event.get("detail", ""),
			"pass_id": context.get("pass_id", ""),
			"source_id": context.get("source_id", ""),
			"intended_receiver_id": context.get("intended_receiver_id", ""),
		})
	return result


func _vector(value: Vector2) -> Array[float]:
	return [value.x, value.y]


func _best_player(players: Array, rating: String, highest: bool):
	var selected = null
	var selected_value := -INF if highest else INF
	for player in players:
		var value := float(player.get_attribute(rating, 50))
		if (highest and value > selected_value) or (not highest and value < selected_value):
			selected = player
			selected_value = value
	return selected


func _set_ball_handler(world, handler) -> void:
	var offense = world.team_controllers.get(world.possession_team_code)
	offense.handler_id = String(handler.player_id)
	world.ball.set_carrier(handler.player_id, handler.team_code, handler.position)


func _classify(
	state_equivalent: bool,
	source_integrity: bool,
	kick_out_legal: bool,
	destination_resolved: bool,
	destination_caught: bool,
	continuation_observed: bool,
	read_choice: Dictionary,
	destination: Dictionary
) -> String:
	if not state_equivalent or not source_integrity:
		return "INVALID_FIXTURE"
	if not kick_out_legal:
		return "BLOCKED_BY_READ_SELECTION"
	if not destination_resolved:
		return "BLOCKED_BY_TARGET_RESOLUTION"
	if not destination_caught or not continuation_observed:
		return "BLOCKED_BY_CONTINUATION"
	if bool(read_choice.get("destination_quality_not_in_read_utility", false)) \
	and bool(destination.get("resolver_quality_factors_observed", false)):
		return "PARTIALLY_PROVEN"
	return "PROVEN"


func _summarize_r31_baseline(report: Dictionary) -> Dictionary:
	if report.is_empty():
		return {"status": "UNAVAILABLE"}
	return {
		"status": report.get("status", "UNKNOWN"),
		"checks_passed": report.get("checks_passed", 0),
		"checks_total": report.get("checks_total", 0),
		"pass_identity_lifecycle": report.get("pass_identity_lifecycle", {}).get(
			"totals", {}
		),
		"pnr_reversal_progression": {
			"classification": report.get("pnr_reversal_progression", {}).get(
				"classification", "UNKNOWN"
			),
			"watchdog_triggered": report.get("pnr_reversal_progression", {}).get(
				"watchdog_triggered", false
			),
		},
		"post_kick_out": {
			"path_capability": report.get("post_kick_out_capability", {}).get(
				"path_capability", "UNKNOWN"
			),
			"terminal_shot_capability": report.get("post_kick_out_capability", {}).get(
				"terminal_shot_capability", "UNKNOWN"
			),
		},
		"passive_compatibility": report.get("passive_compatibility", {}).get(
			"status", "UNKNOWN"
		),
		"determinism": report.get("determinism", {}).get("status", "UNKNOWN"),
		"authentic_games": report.get("authentic_games", "UNKNOWN"),
	}


func _regression_state() -> Dictionary:
	return {
		"R.1": _regression_json("user://phase8e6r1_validation.json"),
		"R.2": _regression_json("user://phase8e6r2_validation.json"),
		"R.3": _regression_json("user://phase8e6r3_validation.json"),
		"rating_coverage": _regression_json("user://phase8e6r_rating_coverage.json"),
		"pass_id": _regression_json("user://phase8e5_pass_id_validation.json"),
		"8E.3.2": _regression_log("user://phase8e32_validation.log"),
		"8E.4.2": _regression_log("user://phase8e42_validation.log"),
		"8A": _regression_log("user://phase8a_validation.log"),
		"8B": _regression_log("user://phase8b_validation.log"),
		"8C": _regression_log("user://phase8c_validation.log"),
		"8D": _regression_log("res://phase8d_validation_current.log"),
	}


func _regression_json(path: String) -> Dictionary:
	var result := _load_json(path)
	if result.is_empty():
		return {"status": "UNAVAILABLE", "path": path}
	return {
		"status": result.get("status", "UNKNOWN"),
		"checks_passed": result.get("checks_passed"),
		"checks_total": result.get("checks_total"),
		"failures": result.get("failures", result.get("errors", [])),
		"direct_count": result.get("direct_count"),
		"derived_count": result.get("derived_count"),
		"fallback_count": result.get("fallback_count"),
	}


func _regression_log(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"status": "UNAVAILABLE", "path": path}
	var text := file.get_as_text()
	file.close()
	var status := "FAIL" if text.contains("FAIL") else (
		"PASS" if text.contains("PASS") else "UNKNOWN"
	)
	return {"status": status, "path": path, "summary": text.strip_edges()}


func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	return parsed if parsed is Dictionary else {}


func _check(name: String, passed: bool, details: String) -> Dictionary:
	return {
		"name": name,
		"status": "PASS" if passed else "FAIL",
		"details": details,
	}


func _count_passed(checks: Array) -> int:
	var count := 0
	for check in checks:
		if String(check.get("status", "")) == "PASS":
			count += 1
	return count


func _write_report(report: Dictionary) -> void:
	var file := FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if file == null:
		push_error("Cannot write R.3.2 report: " + REPORT_PATH)
		get_tree().quit(1)
		return
	file.store_string(JSON.stringify(report, "\t") + "\n")
	file.close()
	print("PHASE8E6R32_RESULT=%s checks=%d/%d report=%s" % [
		String(report.get("status", "FAIL")),
		int(report.get("checks_passed", 0)),
		int(report.get("checks_total", 0)),
		REPORT_PATH,
	])
	get_tree().quit(0 if String(report.get("status", "FAIL")) == "PASS" else 1)
