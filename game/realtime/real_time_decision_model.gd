class_name RealTimeDecisionModel
extends RefCounted

const DEFENSE_PRESSURE_DISTANCE := 0.09
const READ_REACT_CONTRACT_VERSION := "8E.6R.1-read-react-spine"
const READ_TIE_TOLERANCE := 0.000001
const PREFERRED_CONTINUATION_BONUS := 0.05
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")


func evaluate_offensive_advantage(handler, teammates: Array, defenders: Array, rim: Vector2, shot_clock_seconds: float, action_kind: String) -> Dictionary:
	var lane = _lane_clearance(handler.position, rim, defenders)
	var handler_gap = _nearest_defender_distance_feet(handler.position, defenders)
	var rim_gap = _nearest_defender_distance_feet(rim, defenders)
	var open_teammate = _best_open_teammate_score(teammates, defenders)
	var score = lane * 1.8 + clampf((handler_gap - 2.0) / 8.0, 0.0, 1.0) * 0.8
	score += clampf((rim_gap - 2.0) / 7.0, 0.0, 1.0) * 0.35
	score += open_teammate * 0.75
	match action_kind:
		"PICK_AND_ROLL", "DRIVE_AND_KICK": score += open_teammate * 0.20
		"POST": score += clampf((rim_gap - 1.5) / 6.0, 0.0, 1.0) * 0.30
	var level = "NONE"
	if score >= 1.35: level = "GREAT"
	elif score >= 0.95: level = "GOOD"
	elif score >= 0.55: level = "SMALL"
	return {"level": level, "score": score, "lane": lane, "handler_separation_feet": handler_gap, "rim_protection_feet": rim_gap, "open_teammate": open_teammate, "shot_clock_seconds": shot_clock_seconds, "clock_tier": _shot_clock_tier(shot_clock_seconds)}


func evaluate_shot_desirability(shooter, defenders: Array, rim: Vector2, shot_points: int, shot_clock_seconds: float, coaching) -> Dictionary:
	var distance = CourtSpaceScript.distance_feet(shooter.position, rim)
	var defender_gap = _nearest_defender_distance_feet(shooter.position, defenders)
	var openness = clampf((defender_gap - 2.0) / 8.0, 0.0, 1.0)
	var rating_key = "shot-3pt" if shot_points == 3 else ("layup" if distance <= 8.0 else "mid-range-shot")
	var rating = _rating(shooter, rating_key, 50)
	var quality = clampf(openness * 0.50 + clampf(rating / 100.0, 0.0, 1.0) * 0.35 + (0.20 if shot_points == 2 and distance <= 8.0 else 0.0), 0.0, 1.0)
	var desirable = quality >= (0.58 if shot_clock_seconds > 10.0 else 0.38)
	if _philosophy(coaching) == "bombs" and shot_points == 3: desirable = quality >= 0.38
	elif _philosophy(coaching) == "paint" and distance <= 8.0: desirable = quality >= 0.42
	return {"desirable": desirable, "quality": quality, "openness": openness, "defender_gap_feet": defender_gap, "rating": rating, "rating_key": rating_key, "clock_tier": _shot_clock_tier(shot_clock_seconds), "zone": CourtSpaceScript.shot_zone(shooter.position, _attacks_left_for_rim(shooter.position, rim))}


func build_unified_decision_context(handler, teammates: Array, defenders: Array, rim: Vector2, coaching, action_kind: String, shot_points: int = 2, shot_clock_seconds: float = 24.0) -> Dictionary:
	return {"handler_id": String(handler.player_id) if handler != null else "", "action_kind": action_kind, "shot_points": shot_points, "shot_clock_seconds": shot_clock_seconds, "clock_tier": _shot_clock_tier(shot_clock_seconds), "advantage": evaluate_offensive_advantage(handler, teammates, defenders, rim, shot_clock_seconds, action_kind), "shot": evaluate_shot_desirability(handler, defenders, rim, shot_points, shot_clock_seconds, coaching)}


func select_unified_decision(context: Dictionary, base_scores: Dictionary) -> Dictionary:
	var scores = base_scores.duplicate(true)
	var advantage: Dictionary = context.get("advantage", {})
	var shot: Dictionary = context.get("shot", {})
	var level = String(advantage.get("level", "NONE"))
	var clock_tier = String(context.get("clock_tier", "EARLY"))
	var late_clock = clock_tier in ["LATE", "VERY_LATE"]
	var quality = float(shot.get("quality", 0.0))
	var desirable = bool(shot.get("desirable", false))
	match level:
		"NONE":
			scores["RESET"] = float(scores.get("RESET", 0.0)) + (0.24 if not late_clock else 0.04)
			scores["KICK_OUT"] = float(scores.get("KICK_OUT", 0.0)) + (0.12 if not late_clock else 0.0)
			if not desirable and not late_clock:
				scores["SHOOT_DECISION_REQUESTED"] = float(scores.get("SHOOT_DECISION_REQUESTED", 0.0)) - 0.28
				scores["PULL_UP"] = float(scores.get("PULL_UP", 0.0)) - 0.22
		"SMALL":
			scores["RESET"] = float(scores.get("RESET", 0.0)) + (0.14 if not late_clock else 0.02)
			scores["KICK_OUT"] = float(scores.get("KICK_OUT", 0.0)) + (0.08 if not late_clock else 0.0)
			if not desirable and not late_clock:
				scores["SHOOT_DECISION_REQUESTED"] = float(scores.get("SHOOT_DECISION_REQUESTED", 0.0)) - 0.16
				scores["PULL_UP"] = float(scores.get("PULL_UP", 0.0)) - 0.12
		"GOOD":
			scores["SHOOT_DECISION_REQUESTED"] = float(scores.get("SHOOT_DECISION_REQUESTED", 0.0)) + quality * 0.10
			scores["DRIVE"] = float(scores.get("DRIVE", 0.0)) + 0.06
		"GREAT":
			scores["SHOOT_DECISION_REQUESTED"] = float(scores.get("SHOOT_DECISION_REQUESTED", 0.0)) + quality * 0.18
			scores["DRIVE"] = float(scores.get("DRIVE", 0.0)) + 0.12
			scores["RESET"] = float(scores.get("RESET", 0.0)) - 0.12
	scores["SHOOT_DECISION_REQUESTED"] = float(scores.get("SHOOT_DECISION_REQUESTED", 0.0)) + quality * 0.34
	if int(context.get("shot_points", 2)) == 2: scores["PULL_UP"] = float(scores.get("PULL_UP", 0.0)) + quality * 0.18
	var selected = _highest_score(scores, ["PASS_ROLLER", "KICK_OUT", "DRIVE", "PULL_UP", "SHOOT_DECISION_REQUESTED", "RESET"])
	var continuation_required = level in ["NONE", "SMALL"] and not desirable and not late_clock
	if continuation_required and selected in ["SHOOT_DECISION_REQUESTED", "PULL_UP"]: selected = _best_continuation(scores)
	return {"selected": selected, "scores": scores, "advantage": advantage.duplicate(true), "shot_desirability": shot.duplicate(true), "clock_tier": clock_tier, "continuation_required": continuation_required, "contract_version": "8E.6-unified-1"}


func action_family_weights_with_memory(handler, roster_agents: Array, coaching, recent_actions: Array[String], action_count: int) -> Dictionary:
	var weights = action_family_weights(handler, roster_agents, coaching)
	if recent_actions.size() > 0:
		var last_family = String(recent_actions.back())
		if weights.has(last_family): weights[last_family] = maxf(0.02, float(weights[last_family]) * 0.72)
	if action_count >= 2:
		for family in ["PICK_AND_ROLL", "POST", "ISOLATION"]:
			if weights.has(family): weights[family] = float(weights[family]) * 0.90
	return weights


func evaluate_handler(handler, teammates: Array, defenders: Array, rim: Vector2, coaching, action_kind: String, shot_points: int = 2, shot_clock_seconds: float = 24.0, contract_metadata: Dictionary = {}) -> Dictionary:
	var open_lane = _lane_clearance(handler.position, rim, defenders)
	var nearest_help = _nearest_defender_distance(rim, defenders)
	var context = build_unified_decision_context(handler, teammates, defenders, rim, coaching, action_kind, shot_points, shot_clock_seconds)
	var shot: Dictionary = context.get("shot", {})
	var scores := {"DRIVE": 0.22 + _rating(handler, "speed-with-ball", 50) * 0.003 + open_lane * 1.4 + (0.18 if _philosophy(coaching) == "paint" else 0.0), "PASS_ROLLER": _best_receiver_score(handler, teammates, defenders, "ROLL") + (0.12 if action_kind == "PICK_AND_ROLL" else 0.0), "KICK_OUT": _best_receiver_score(handler, teammates, defenders, "SPACER") + (0.16 if open_lane < 0.16 else 0.0), "SHOOT_DECISION_REQUESTED": 0.20, "PULL_UP": 0.10, "RESET": 0.28 + (0.10 if _values_ball(coaching) else 0.0)}
	var urgency = clampf((24.0 - shot_clock_seconds) / 24.0, 0.0, 1.0)
	scores["RESET"] -= urgency * 0.30
	scores["SHOOT_DECISION_REQUESTED"] += urgency * 0.18
	scores["PULL_UP"] += urgency * 0.10
	if shot_points == 2 and open_lane < 0.12: scores["PULL_UP"] += 0.16
	if shot_points == 3: scores["PULL_UP"] = -1.0
	if nearest_help < DEFENSE_PRESSURE_DISTANCE:
		scores["KICK_OUT"] += 0.18
		scores["PASS_ROLLER"] += 0.10
	if _philosophy(coaching) == "bombs":
		scores["KICK_OUT"] += 0.18
		if shot_points == 3: scores["SHOOT_DECISION_REQUESTED"] += 0.12
	elif _philosophy(coaching) == "paint": scores["DRIVE"] += 0.16
	if _pace(coaching) == "fast": scores["DRIVE"] += 0.08
	elif _pace(coaching) == "slow": scores["RESET"] += 0.08
	if _values_ball(coaching): scores["KICK_OUT"] -= 0.12
	if _featured_player(coaching) == handler.player_id:
		scores["DRIVE"] += 0.06
		scores["SHOOT_DECISION_REQUESTED"] += 0.04
	var contract = select_unified_decision(context, scores)
	var selected_legacy = String(contract.get("selected", "RESET"))
	var read_context = build_read_react_context(
		handler, teammates, defenders, rim, coaching, action_kind, shot_points,
		shot_clock_seconds, contract_metadata, context
	)
	var read_contract = build_read_react_contract(read_context, contract.scores, contract_metadata)
	read_contract["legacy_selected_decision"] = selected_legacy
	var legacy_winner_is_legal = false
	for candidate in read_contract.get("candidates", []):
		if String(candidate.get("legacy_score_key", "")) == selected_legacy \
		and bool(candidate.get("legal", false)):
			legacy_winner_is_legal = true
	read_contract["legacy_comparison_detail"] = \
		"legacy_winner_not_legal_in_read_contract" if not legacy_winner_is_legal else ""
	read_contract["legacy_comparison"] = _classify_legacy_comparison(
		selected_legacy, String(read_contract.get("legacy_decision", "")),
		String(read_contract.get("continuation_policy", "OPTIONAL")),
		bool(read_contract.get("continuation_selected", false)),
		not legacy_winner_is_legal
	)
	return {"selected": selected_legacy, "scores": contract.get("scores", {}), "reason": _decision_reason(selected_legacy, open_lane, nearest_help), "open_lane": open_lane, "nearest_help": nearest_help, "shot_points": shot_points, "shot_rating": float(shot.get("rating", 50.0)), "shot_openness": float(shot.get("openness", 0.0)), "shot_desirable_guard": bool(shot.get("desirable", false)), "shot_desirability": shot.duplicate(true), "advantage": context.get("advantage", {}).duplicate(true), "decision_contract": contract.duplicate(true), "contract_version": contract.get("contract_version", ""), "read_react_contract": read_contract}


func evaluate_read_react(handler, teammates: Array, defenders: Array, rim: Vector2, coaching, action_kind: String, shot_points: int = 2, shot_clock_seconds: float = 24.0, contract_metadata: Dictionary = {}) -> Dictionary:
	return evaluate_handler(
		handler, teammates, defenders, rim, coaching, action_kind, shot_points,
		shot_clock_seconds, contract_metadata
	).get("read_react_contract", {})


func build_read_react_context(
	handler, teammates: Array, defenders: Array, rim: Vector2, coaching,
	action_kind: String, shot_points: int = 2, shot_clock_seconds: float = 24.0,
	metadata: Dictionary = {}, evaluated_context: Dictionary = {}
) -> Dictionary:
	var core = evaluated_context.duplicate(true) if not evaluated_context.is_empty() else \
		build_unified_decision_context(
			handler, teammates, defenders, rim, coaching, action_kind,
			shot_points, shot_clock_seconds
		)
	var clock_phase = _read_react_clock_phase(shot_clock_seconds)
	var shot: Dictionary = core.get("shot", {}).duplicate(true)
	var rating_key = String(shot.get("rating_key", ""))
	var rating_source = _agent_rating_source(handler, rating_key)
	var handler_position: Vector2 = handler.position if handler != null else Vector2.ZERO
	var ball_state = String(metadata.get("ball_state", "CONTROLLED"))
	var shot_eligible = int(shot_points) in [2, 3] \
		and handler != null \
		and handler_position.x >= 0.0 and handler_position.x <= 1.0 \
		and handler_position.y >= 0.0 and handler_position.y <= 1.0 \
		and ball_state == "CONTROLLED"
	shot["eligible"] = shot_eligible
	shot["ineligible_reason"] = "" if shot_eligible else "shot_not_eligible_in_decision_snapshot"
	shot["shot_points"] = shot_points
	shot["rating_source"] = rating_source.duplicate(true)
	shot["clock_phase"] = clock_phase
	var structured_advantage = _structured_advantage(
		core.get("advantage", {}), handler_position, rim, shot, clock_phase,
		String(handler.player_id) if handler != null else ""
	)
	var teammates_snapshot: Array[Dictionary] = []
	for teammate in teammates:
		if teammate == null:
			continue
		teammates_snapshot.append(_agent_snapshot(teammate, true))
	var defenders_snapshot: Array[Dictionary] = []
	for defender in defenders:
		if defender == null:
			continue
		defenders_snapshot.append(_agent_snapshot(defender, false))
	var identity := {
		"game_seed": metadata.get("game_seed"),
		"possession_id": metadata.get("possession_id"),
		"decision_tick": metadata.get("decision_tick"),
		"action_number": metadata.get("action_number"),
		"team_action_id": metadata.get("team_action_id"),
		"primary_action": metadata.get("primary_action"),
		"creation_source": metadata.get("creation_source"),
		"handler_id": String(handler.player_id) if handler != null else "",
		"offensive_team": String(handler.team_code) if handler != null else "",
		"action_kind": action_kind,
	}
	var context := {
		"contract_version": READ_REACT_CONTRACT_VERSION,
		"decision_id": String(metadata.get("decision_id", "")),
		"decision_id_source": "caller" if not String(metadata.get("decision_id", "")).is_empty() else "deterministic_context_hash",
		"decision_tick": identity.decision_tick,
		"game_seed": identity.game_seed,
		"possession_id": identity.possession_id,
		"action_number": identity.action_number,
		"team_action_id": identity.team_action_id,
		"primary_action": identity.primary_action,
		"creation_source": identity.creation_source,
		"handler_id": identity.handler_id,
		"offensive_team": identity.offensive_team,
		"action_kind": action_kind,
		"shot_clock_seconds": shot_clock_seconds,
		"clock_phase": clock_phase,
		"legacy_clock_tier": String(core.get("clock_tier", _shot_clock_tier(shot_clock_seconds))),
		"handler_position": _vector_snapshot(handler_position),
		"handler_velocity": _vector_snapshot(handler.velocity) if handler != null else [0.0, 0.0],
		"rim_position": _vector_snapshot(rim),
		"teammates": teammates_snapshot,
		"defenders": defenders_snapshot,
		"handler_role": String(handler.role) if handler != null else "",
		"handler_slot": String(handler.slot) if handler != null else "",
		"handler_ratings": _decision_rating_snapshot(handler),
		"coaching": {
			"offensive_philosophy": _philosophy(coaching),
			"pace": _pace(coaching),
			"value_ball": _values_ball(coaching),
		},
		"current_ball_state": ball_state,
		"pass_catch_context": metadata.get("pass_catch_context", {}).duplicate(true) \
			if metadata.get("pass_catch_context", {}) is Dictionary else {},
		"action_phase": metadata.get("action_phase"),
		"coverage": metadata.get("coverage"),
		"candidate_capabilities": {
			"roller_available": action_kind != "ISOLATION" \
				and _has_role(teammates, handler, "ROLL"),
			"kick_out_available": action_kind != "ISOLATION" \
				and _has_role(teammates, handler, "SPACER"),
			"teammate_available": _has_other_teammate(teammates, handler),
			"possession_controlled": ball_state == "CONTROLLED",
			"reset_legal": bool(metadata.get(
				"reset_legal", ball_state == "CONTROLLED" and shot_clock_seconds > 1.0
			)),
			"explicit_closeout": String(metadata.get("closeout_state", "")) in [
				"CLOSING", "CLOSING_HARD", "RECOVERING",
			],
			"closeout_state": String(metadata.get("closeout_state", "")),
		},
		"advantage": structured_advantage,
		"shot_context": shot,
	}
	if context.decision_id.is_empty():
		context["decision_id"] = "decision:%08x" % abs(hash(JSON.stringify(identity) + JSON.stringify(context)))
	context["decision_context_id"] = context.decision_id
	return context.duplicate(true)


func build_read_react_contract(
	context: Dictionary, legacy_scores: Dictionary,
	metadata: Dictionary = {}
) -> Dictionary:
	var snapshot: Dictionary = context.duplicate(true)
	var advantage: Dictionary = snapshot.get("advantage", {})
	var shot: Dictionary = snapshot.get("shot_context", {})
	var clock_phase = String(snapshot.get("clock_phase", "EARLY"))
	var policy = _continuation_policy(
		String(advantage.get("level", "NONE")), clock_phase,
		bool(shot.get("desirable", false))
	)
	var candidates = _build_read_candidates(snapshot, legacy_scores, metadata)
	var legal_continuations: Array[String] = []
	for candidate in candidates:
		if bool(candidate.legal) and String(candidate["class"]) in ["TRANSFER", "RESET"]:
			legal_continuations.append(String(candidate.read))
	var continuation_unavailable = policy == "REQUIRED" and legal_continuations.is_empty()
	var eligible_candidates: Array[Dictionary] = []
	var adjusted_by_read := {}
	for candidate in candidates:
		if not bool(candidate.legal):
			continue
		if policy == "REQUIRED" and not continuation_unavailable \
		and String(candidate["class"]) not in ["TRANSFER", "RESET"]:
			continue
		var adjusted: Dictionary = candidate.duplicate(true)
		var policy_adjustment := 0.0
		if policy == "PREFERRED" and adjusted["class"] in ["TRANSFER", "RESET"]:
			policy_adjustment = PREFERRED_CONTINUATION_BONUS
			adjusted["reason_codes"].append("CONTINUATION_PREFERRED")
		elif policy == "DISCOURAGED" and adjusted["class"] in ["TRANSFER", "RESET"]:
			policy_adjustment = -PREFERRED_CONTINUATION_BONUS
			adjusted["reason_codes"].append("CONTINUATION_DISCOURAGED")
		var components: Dictionary = adjusted.utility_components
		components.continuation_policy = policy_adjustment
		components.total = float(components.legacy_base) + float(components.shot_quality) \
			+ float(components.advantage) + float(components.clock) \
			+ float(components.coaching) + policy_adjustment
		adjusted["utility"] = components.total
		eligible_candidates.append(adjusted)
		adjusted_by_read[String(adjusted.read)] = adjusted
	var reported_candidates: Array[Dictionary] = []
	for candidate in candidates:
		reported_candidates.append(
			adjusted_by_read[String(candidate.read)].duplicate(true)
			if adjusted_by_read.has(String(candidate.read)) else candidate.duplicate(true)
		)
	if eligible_candidates.is_empty():
		return {
			"contract_version": READ_REACT_CONTRACT_VERSION, "context": snapshot,
			"advantage": advantage.duplicate(true), "shot_context": shot.duplicate(true),
			"candidates": reported_candidates, "continuation_policy": policy,
			"legal_continuation_reads": legal_continuations,
			"continuation_unavailable": continuation_unavailable,
			"selected_read": "", "selected_class": "", "legacy_decision": "",
			"selected_utility": null, "reason_codes": ["NO_LEGAL_CANDIDATE"],
			"tie_break": _empty_tie_break(), "execution_mode": "LEGACY_COMPATIBILITY",
			"continuation_selected": false, "continuation_satisfied": "UNPROVEN",
		}
	var tie_break = _select_read_candidate(eligible_candidates, clock_phase)
	var selected: Dictionary = tie_break.winner
	var reason_codes: Array[String] = _contract_reason_codes(snapshot, policy, selected)
	return {
		"contract_version": READ_REACT_CONTRACT_VERSION,
		"decision_id": snapshot.get("decision_id"),
		"decision_context_id": snapshot.get("decision_context_id"),
		"context": snapshot,
		"advantage": advantage.duplicate(true),
		"shot_context": shot.duplicate(true),
		"candidates": reported_candidates,
		"continuation_policy": policy,
		"legal_continuation_reads": legal_continuations,
		"continuation_unavailable": continuation_unavailable,
		"selected_read": selected.read,
		"selected_class": selected["class"],
		"legacy_decision": selected.legacy_decision,
		"selected_utility": selected.utility,
		"reason_codes": reason_codes,
		"tie_break": tie_break.explanation,
		"execution_mode": "LEGACY_COMPATIBILITY",
		"continuation_selected": selected["class"] in ["TRANSFER", "RESET"],
		"continuation_satisfied": "UNPROVEN",
		"legacy_comparison": "UNCLASSIFIED",
	}


func legacy_decision_for_read(read: String) -> String:
	return {
		"CATCH_AND_SHOOT": "SHOOT_DECISION_REQUESTED",
		"PULL_UP": "PULL_UP",
		"RIM_FINISH": "DRIVE",
		"ATTACK_CLOSEOUT": "DRIVE",
		"TURN_CORNER": "DRIVE",
		"HIT_ROLLER": "PASS_ROLLER",
		"KICK_OUT": "KICK_OUT",
		"RESET": "RESET",
		"START_SECONDARY_ACTION": "RESET",
	}.get(read, "")


func _build_read_candidates(context: Dictionary, legacy_scores: Dictionary, metadata: Dictionary) -> Array[Dictionary]:
	var shot: Dictionary = context.get("shot_context", {})
	var capabilities: Dictionary = context.get("candidate_capabilities", {})
	var shot_points = int(shot.get("shot_points", 2))
	var shot_zone = String(shot.get("zone", ""))
	var rim_distance = CourtSpaceScript.distance_feet(
		_vector_from_snapshot(context.get("handler_position", [0.5, 0.5])),
		_vector_from_snapshot(context.get("rim_position", [0.032, 0.467]))
	)
	var at_rim = rim_distance <= 8.0
	var shot_eligible = bool(shot.get("eligible", false))
	var candidates: Array[Dictionary] = []
	_add_read_candidate(
		candidates, "CATCH_AND_SHOOT", "TERMINAL_ATTEMPT",
		shot_eligible and shot_points == 3,
		float(legacy_scores.get("SHOOT_DECISION_REQUESTED", 0.0)),
		"SHOOT_DECISION_REQUESTED",
		["SHOT_DESIRABLE"] if bool(shot.get("desirable", false)) else [],
		"three_point_shot_available" if shot_points == 3 else "requires_three_point_shot"
	)
	var pull_up_legal = shot_eligible and shot_points == 2 and not at_rim \
		and float(legacy_scores.get("PULL_UP", -1.0)) > -1.0
	_add_read_candidate(
		candidates, "PULL_UP", "TERMINAL_ATTEMPT", pull_up_legal,
		float(legacy_scores.get("PULL_UP", -1.0)), "PULL_UP",
		["SHOT_DESIRABLE"] if bool(shot.get("desirable", false)) else [],
		"two_point_pull_up_context" if pull_up_legal else "pull_up_not_legal_in_current_context"
	)
	var rim_finish_legal = shot_eligible and shot_points == 2 and at_rim
	_add_read_candidate(
		candidates, "RIM_FINISH", "TERMINAL_ATTEMPT", rim_finish_legal,
		float(legacy_scores.get("DRIVE", 0.0)), "DRIVE",
		["RIM_CONTEXT"] if at_rim else ["NOT_AT_RIM"],
		"legacy_drive_maps_to_rim_finish_at_rim"
	)
	var attack_legal = bool(capabilities.get("possession_controlled", false)) \
		and not rim_finish_legal
	var closeout_state = String(capabilities.get("closeout_state", ""))
	var attack_read = "ATTACK_CLOSEOUT" if bool(capabilities.get("explicit_closeout", false)) \
		else "TURN_CORNER"
	var attack_reason = "EXPLICIT_CLOSEOUT" if attack_read == "ATTACK_CLOSEOUT" \
		else "CLOSEOUT_CLASSIFICATION_UNAVAILABLE"
	_add_read_candidate(
		candidates, attack_read, "ATTACK", attack_legal,
		float(legacy_scores.get("DRIVE", 0.0)), "DRIVE",
		[attack_reason], "legacy_drive_attack_read"
	)
	if not closeout_state.is_empty() and attack_read == "ATTACK_CLOSEOUT":
		candidates.back()["reason_codes"].append("CLOSEOUT_" + closeout_state)
	_add_read_candidate(
		candidates, "HIT_ROLLER", "TRANSFER",
		bool(capabilities.get("roller_available", false)),
		float(legacy_scores.get("PASS_ROLLER", 0.0)), "PASS_ROLLER",
		["ROLLER_AVAILABLE"] if bool(capabilities.get("roller_available", false)) else ["NO_LEGAL_ROLLER"],
		"legacy_pass_roller_read"
	)
	_add_read_candidate(
		candidates, "KICK_OUT", "TRANSFER",
		bool(capabilities.get("kick_out_available", false)),
		float(legacy_scores.get("KICK_OUT", 0.0)), "KICK_OUT",
		["KICK_OUT_AVAILABLE"] if bool(capabilities.get("kick_out_available", false)) else ["NO_LEGAL_SPACER"],
		"legacy_kick_out_read"
	)
	var reset_legal = bool(capabilities.get("reset_legal", false))
	_add_read_candidate(
		candidates, "RESET", "RESET", reset_legal,
		float(legacy_scores.get("RESET", 0.0)), "RESET",
		["RESET_AVAILABLE"] if reset_legal else ["RESET_NOT_EXECUTABLE"],
		"legacy_reset_read"
	)
	var secondary_legal = reset_legal and bool(capabilities.get("teammate_available", false))
	if secondary_legal:
		_add_read_candidate(
			candidates, "START_SECONDARY_ACTION", "RESET", true,
			float(legacy_scores.get("RESET", 0.0)), "RESET",
			["SECONDARY_ACTION_AVAILABLE"], "legacy_reset_maps_to_secondary_action"
		)
	for candidate in candidates:
		candidate["target_player_id"] = metadata.get("candidate_targets", {}).get(candidate.read, "") \
			if metadata.get("candidate_targets", {}) is Dictionary else ""
		candidate["target_role"] = "ROLL" if candidate.read == "HIT_ROLLER" \
			else ("SPACER" if candidate.read == "KICK_OUT" else "")
		candidate["expected_endpoint"] = {
			"TERMINAL_ATTEMPT": "shot_attempt",
			"ATTACK": "new_live_decision",
			"TRANSFER": "receiver_decision",
			"RESET": "secondary_action_or_reset",
		}.get(candidate["class"], "")
	return candidates


func _add_read_candidate(
	output: Array[Dictionary], read: String, read_class: String, legal: bool,
	base_utility: float, legacy_key: String, reasons: Array,
	legality_reason: String
) -> void:
	var reason_codes: Array[String] = []
	for reason in reasons:
		reason_codes.append(String(reason))
	var value = float(base_utility)
	output.append({
		"read": read, "class": read_class, "legal": legal,
		"utility": value,
		"utility_components": {
			"legacy_base": value, "shot_quality": 0.0, "advantage": 0.0,
			"clock": 0.0, "coaching": 0.0, "continuation_policy": 0.0,
			"total": value, "unseparated_components": [
				"shot_quality", "advantage", "clock", "coaching",
			],
		},
		"reason_codes": reason_codes,
		"legacy_decision": legacy_decision_for_read(read),
		"legacy_score_key": legacy_key,
		"legality_reason": legality_reason,
	})


func _select_read_candidate(candidates: Array[Dictionary], clock_phase: String) -> Dictionary:
	var highest = -INF
	for candidate in candidates:
		highest = maxf(highest, float(candidate.utility))
	var ties: Array[Dictionary] = []
	for candidate in candidates:
		if highest - float(candidate.utility) <= READ_TIE_TOLERANCE:
			ties.append(candidate)
	var preference = [
		"HIT_ROLLER", "KICK_OUT", "TURN_CORNER", "ATTACK_CLOSEOUT",
		"RIM_FINISH", "PULL_UP", "CATCH_AND_SHOOT", "RESET",
		"START_SECONDARY_ACTION",
	]
	if clock_phase == "EMERGENCY":
		preference = [
			"HIT_ROLLER", "KICK_OUT", "TURN_CORNER", "ATTACK_CLOSEOUT",
			"RIM_FINISH", "PULL_UP", "CATCH_AND_SHOOT", "RESET",
			"START_SECONDARY_ACTION",
		]
	var winner: Dictionary = ties[0]
	for candidate in ties:
		if preference.find(String(candidate.read)) < preference.find(String(winner.read)):
			winner = candidate
	return {
		"winner": winner,
		"explanation": {
			"tie_tolerance": READ_TIE_TOLERANCE,
			"tie_candidates": ties.map(func(item): return String(item.read)),
			"tie_break_rule": "LEGACY_ORDER_COMPATIBILITY" if ties.size() > 1 else "HIGHEST_UTILITY",
			"tie_break_winner": String(winner.read),
		},
	}


func _empty_tie_break() -> Dictionary:
	return {
		"tie_tolerance": READ_TIE_TOLERANCE, "tie_candidates": [],
		"tie_break_rule": "NO_LEGAL_CANDIDATE", "tie_break_winner": "",
	}


func _continuation_policy(level: String, clock_phase: String, desirable: bool) -> String:
	if clock_phase == "EMERGENCY":
		return "DISCOURAGED"
	if clock_phase == "LATE":
		return "OPTIONAL"
	if clock_phase == "MIDDLE":
		if level == "NONE" and not desirable:
			return "PREFERRED"
		return "OPTIONAL"
	if level == "NONE" and not desirable:
		return "REQUIRED"
	if level == "SMALL" and not desirable:
		return "PREFERRED"
	return "OPTIONAL"


func _structured_advantage(raw: Dictionary, handler_position: Vector2, rim: Vector2, shot: Dictionary, clock_phase: String, handler_id: String) -> Dictionary:
	var level = String(raw.get("level", "NONE"))
	var lane = float(raw.get("lane", 0.0))
	var handler_gap = float(raw.get("handler_separation_feet", 0.0))
	var rim_gap = float(raw.get("rim_protection_feet", 0.0))
	var open_teammate = float(raw.get("open_teammate", 0.0))
	var lane_value = lane * 1.8
	var separation_value = clampf((handler_gap - 2.0) / 8.0, 0.0, 1.0) * 0.8
	var rim_value = clampf((rim_gap - 2.0) / 7.0, 0.0, 1.0) * 0.35
	var teammate_value = open_teammate * 0.75
	if level == "NONE":
		return {
			"level": level, "score": float(raw.get("score", 0.0)),
			"owner_id": "", "owner_type": "NONE", "type": "NONE",
			"location": _advantage_location(String(shot.get("zone", ""))),
			"lane": lane, "handler_separation_feet": handler_gap,
			"rim_protection_feet": rim_gap, "open_teammate": open_teammate,
			"clock_phase": clock_phase,
		}
	var owner_id = handler_id
	var owner_type = "HANDLER"
	var advantage_type = "OPEN_LANE"
	var dominant = lane_value
	if separation_value > dominant:
		dominant = separation_value
		advantage_type = "SEPARATION"
	if rim_value > dominant:
		dominant = rim_value
		advantage_type = "RIM_ACCESS"
	if teammate_value > dominant:
		advantage_type = "OPEN_TEAMMATE"
		owner_id = ""
		owner_type = "TEAM"
	return {
		"level": level, "score": float(raw.get("score", 0.0)),
		"owner_id": owner_id, "owner_type": owner_type, "type": advantage_type,
		"location": _advantage_location(String(shot.get("zone", ""))),
		"lane": lane, "handler_separation_feet": handler_gap,
		"rim_protection_feet": rim_gap, "open_teammate": open_teammate,
		"clock_phase": clock_phase,
	}


func _advantage_location(zone: String) -> String:
	match zone:
		"rim": return "RIM"
		"midrange": return "MIDRANGE"
		"top_three": return "TOP"
		"left_wing_three": return "LEFT_WING"
		"right_wing_three": return "RIGHT_WING"
		"left_corner_three": return "LEFT_CORNER"
		"right_corner_three": return "RIGHT_CORNER"
		_: return "OTHER"


func _read_react_clock_phase(seconds: float) -> String:
	var legacy = _shot_clock_tier(seconds)
	match legacy:
		"VERY_LATE": return "EMERGENCY"
		"LATE": return "LATE"
		"MIDDLE": return "MIDDLE"
		_: return "EARLY"


func _agent_snapshot(agent, offensive: bool) -> Dictionary:
	var snapshot := {
		"player_id": String(agent.player_id), "team_code": String(agent.team_code),
		"role": String(agent.role), "slot": String(agent.slot),
		"position": _vector_snapshot(agent.position),
		"velocity": _vector_snapshot(agent.velocity),
		"matchup_player_id": String(agent.matchup_player_id),
		"target_player_id": String(agent.target_player_id),
		"rating_sources": {},
	}
	var keys = ["shot-3pt", "hands", "pass-accuracy"] if offensive else []
	for key in keys:
		snapshot.rating_sources[key] = _rating_value_and_source(agent, key)
	return snapshot


func _decision_rating_snapshot(agent) -> Dictionary:
	var result := {}
	if agent == null:
		return result
	for key in ["shot-3pt", "mid-range-shot", "layup", "speed-with-ball", "ball-handle", "pass-accuracy"]:
		result[key] = _rating_value_and_source(agent, key)
	return result


func _rating_value_and_source(agent, key: String) -> Dictionary:
	var value = _rating(agent, key, 50)
	return {
		"value": value,
		"source": _agent_rating_source(agent, key),
	}


func _agent_rating_source(agent, key: String) -> Dictionary:
	if agent != null and agent.has_method("attribute_source"):
		return agent.attribute_source(key)
	return {
		"status": "fallback", "method": "caller_default",
		"reason": "agent rating-source metadata is unavailable",
	}


func _vector_snapshot(value: Vector2) -> Array[float]:
	return [value.x, value.y]


func _vector_from_snapshot(value) -> Vector2:
	if value is Vector2:
		return value
	if value is Array and value.size() >= 2:
		return Vector2(float(value[0]), float(value[1]))
	return Vector2(0.5, 0.5)


func _has_role(teammates: Array, handler, role_name: String) -> bool:
	for teammate in teammates:
		if teammate != null and teammate != handler \
		and String(teammate.role) == role_name:
			return true
	return false


func _has_other_teammate(teammates: Array, handler) -> bool:
	for teammate in teammates:
		if teammate != null and teammate != handler:
			return true
	return false


func _contract_reason_codes(context: Dictionary, policy: String, selected: Dictionary) -> Array[String]:
	var reasons: Array[String] = ["LEGACY_COMPATIBILITY"]
	var level = String(context.get("advantage", {}).get("level", "NONE"))
	var clock_phase = String(context.get("clock_phase", "EARLY"))
	var shot: Dictionary = context.get("shot_context", {})
	if policy == "REQUIRED" and level == "NONE":
		reasons.append("EARLY_NONE_UNDESIRABLE")
	elif policy == "PREFERRED" and level == "SMALL":
		reasons.append("EARLY_SMALL_UNDESIRABLE")
	if bool(shot.get("desirable", false)):
		reasons.append("SHOT_DESIRABLE")
	if level == "GREAT":
		reasons.append("GREAT_ADVANTAGE")
	if clock_phase == "LATE":
		reasons.append("LATE_CLOCK")
	elif clock_phase == "EMERGENCY":
		reasons.append("EMERGENCY_CLOCK")
	if float(shot.get("defender_gap_feet", 0.0)) >= 6.0 and float(shot.get("rating", 0.0)) >= 72.0:
		reasons.append("OPEN_SHOOTER")
	var source_status = String(shot.get("rating_source", {}).get("status", "fallback")).to_upper()
	if source_status in ["DIRECT", "DERIVED"]:
		reasons.append("RATING_" + source_status)
	if selected.read == "HIT_ROLLER":
		reasons.append("ROLLER_AVAILABLE")
	elif selected.read == "KICK_OUT":
		reasons.append("KICK_OUT_AVAILABLE")
	if String(context.get("coaching", {}).get("offensive_philosophy", "")) == "bombs":
		reasons.append("COACHING_BOMBS")
	elif String(context.get("coaching", {}).get("offensive_philosophy", "")) == "paint":
		reasons.append("COACHING_PAINT")
	if bool(context.get("coaching", {}).get("value_ball", false)):
		reasons.append("VALUE_BALL")
	return reasons


func _classify_legacy_comparison(old_decision: String, new_decision: String, policy: String, continuation_selected: bool, old_winner_illegal: bool = false) -> String:
	if old_decision == new_decision:
		return "MATCH"
	if old_winner_illegal:
		return "EXPECTED_CONTRACT_CORRECTION"
	if policy == "REQUIRED" and continuation_selected:
		return "EXPECTED_CONTRACT_CORRECTION"
	if policy == "PREFERRED" and continuation_selected:
		return "EXPECTED_CONTRACT_CORRECTION"
	if old_decision in ["SHOOT_DECISION_REQUESTED", "PULL_UP"] \
	and new_decision in ["SHOOT_DECISION_REQUESTED", "PULL_UP"]:
		return "LEGACY_AMBIGUITY"
	return "UNEXPECTED_BEHAVIOR_CHANGE"


func action_family_weights(handler, roster_agents: Array, coaching) -> Dictionary:
	var best_screen = 50.0; var best_post = 50.0; var best_shooter = 50.0
	for agent in roster_agents:
		if agent.player_id == handler.player_id: continue
		best_screen = maxf(best_screen, _rating(agent, "strength", 50)); best_post = maxf(best_post, _rating(agent, "post-control", 50)); best_shooter = maxf(best_shooter, _rating(agent, "shot-3pt", 50))
	var weights := {"PICK_AND_ROLL": 0.12 + best_screen * 0.002, "DRIVE": 0.10 + _rating(handler, "speed-with-ball", 50) * 0.002, "ISOLATION": 0.10 + _rating(handler, "ball-handle", 50) * 0.002, "OFF_BALL_SCREEN": 0.10 + best_shooter * 0.002, "POST": 0.10 + best_post * 0.002, "DRIVE_AND_KICK": 0.10 + _rating(handler, "pass-accuracy", 50) * 0.002}
	if _philosophy(coaching) == "bombs": weights["OFF_BALL_SCREEN"] += 0.08; weights["DRIVE_AND_KICK"] += 0.08
	elif _philosophy(coaching) == "paint": weights["DRIVE"] += 0.08; weights["POST"] += 0.08
	if _pace(coaching) == "fast": weights["DRIVE"] += 0.06; weights["DRIVE_AND_KICK"] += 0.04
	elif _pace(coaching) == "slow": weights["PICK_AND_ROLL"] += 0.05; weights["POST"] += 0.03
	return weights


func evaluate_action_options(handler, roster_agents: Array, coaching) -> Dictionary:
	var best_screener_score = -INF; var best_screener_id = ""; var best_post_id = ""; var best_post_score = -INF; var best_shooter_id = ""; var best_shooter_score = -INF
	for agent in roster_agents:
		var screen_score = _rating(agent, "strength", 50) * 0.45 + _rating(agent, "post-control", 50) * 0.25 + _rating(agent, "standing-dunk", 50) * 0.15 + _rating(agent, "offensive-rebound", 50) * 0.15
		var post_score = _rating(agent, "post-control", 50) * 0.55 + _rating(agent, "post-hook", 50) * 0.25 + _rating(agent, "close-shot", 50) * 0.20
		var shooter_score = _rating(agent, "shot-3pt", 50) * 0.7 + _rating(agent, "mid-range-shot", 50) * 0.3
		if agent.player_id != handler.player_id and screen_score > best_screener_score: best_screener_score = screen_score; best_screener_id = agent.player_id
		if post_score > best_post_score: best_post_score = post_score; best_post_id = agent.player_id
		if agent.player_id != handler.player_id and shooter_score > best_shooter_score: best_shooter_score = shooter_score; best_shooter_id = agent.player_id
	return {"handler_id": handler.player_id, "featured_handler_preference": _featured_player(coaching), "screener_id": best_screener_id, "post_id": best_post_id, "shooter_id": best_shooter_id, "screener_score": best_screener_score, "post_score": best_post_score, "shooter_score": best_shooter_score}


func choose_pass_target(passer, teammates: Array, defenders: Array, rim: Vector2, coaching, shot_clock_seconds: float, preferred_player_id: String = "", preferred_role: String = "") -> Dictionary:
	var scores := {}; var details := {}; var best_id = ""; var best_score = -INF
	for receiver in teammates:
		if receiver.player_id == passer.player_id: continue
		var pressure = _nearest_defender_distance(receiver.position, defenders); var distance = passer.position.distance_to(receiver.position); var clearance_feet := 8.0
		var lane_start = passer.position.lerp(receiver.position, 0.15); var lane_end = passer.position.lerp(receiver.position, 0.85)
		for defender in defenders: clearance_feet = minf(clearance_feet, CourtSpaceScript.distance_to_segment_feet(defender.position, lane_start, lane_end))
		var shot = evaluate_shot_desirability(receiver, defenders, rim, CourtSpaceScript.shot_value(receiver.position, rim.x < 0.5), shot_clock_seconds, coaching)
		var lane_penalty = (1.0 - clampf(clearance_feet / 4.0, 0.0, 1.0)) * 0.35
		var score = 0.20 + _rating(passer, "pass-accuracy", 50) * 0.003 + _rating(receiver, "hands", 50) * 0.0015 + clampf((pressure - 0.035) * 1.8, 0.0, 0.28) - maxf(0.0, distance - 0.30) * 0.35 + float(shot.get("quality", 0.0)) * 0.35 - lane_penalty
		if receiver.player_id == preferred_player_id: score += 0.10
		if receiver.role == preferred_role: score += 0.08
		scores[receiver.player_id] = score; details[receiver.player_id] = {"lane_clearance_feet": clearance_feet, "lane_penalty": lane_penalty, "shot_quality": shot.get("quality", 0.0), "shot_zone": shot.get("zone", ""), "defender_gap_feet": shot.get("defender_gap_feet", 0.0), "shot_rating": shot.get("rating", 50.0)}
		if score > best_score: best_id = receiver.player_id; best_score = score
	var selected = _find_agent(teammates, best_id); var selected_position = selected.position if selected != null else passer.position
	return {"receiver_id": best_id, "scores": scores, "details": details, "reason": "receiver=%s openness=%.3f distance=%.3f" % [best_id, _nearest_defender_distance(selected_position, defenders), passer.position.distance_to(selected_position)]}


func _best_receiver_score(handler, teammates: Array, defenders: Array, role_filter: String) -> float:
	var best = 0.0
	for receiver in teammates:
		if receiver.player_id == handler.player_id or receiver.role != role_filter: continue
		var pressure = _nearest_defender_distance(receiver.position, defenders); var distance = handler.position.distance_to(receiver.position); var passing = _rating(handler, "pass-accuracy", 50) * 0.003
		best = maxf(best, 0.18 + passing + clampf((pressure - 0.035) * 1.6, 0.0, 0.18) - maxf(0.0, distance - 0.35) * 0.20)
	return best


func _lane_clearance(start: Vector2, target: Vector2, defenders: Array) -> float:
	var clearance = 0.25; var lane = target - start; var length_squared = lane.length_squared()
	if length_squared <= 0.0001: return 0.0
	for defender in defenders:
		var along = clampf((defender.position - start).dot(lane) / length_squared, 0.0, 1.0); var nearest = start + lane * along; clearance = minf(clearance, defender.position.distance_to(nearest))
	return clampf(clearance, 0.0, 0.25)


func _nearest_defender_distance(target: Vector2, defenders: Array) -> float:
	var nearest = 1.0
	for defender in defenders: nearest = minf(nearest, defender.position.distance_to(target))
	return nearest


func _nearest_defender_distance_feet(target: Vector2, defenders: Array) -> float:
	var nearest = 40.0
	for defender in defenders: nearest = minf(nearest, CourtSpaceScript.distance_feet(target, defender.position))
	return nearest


func _rating(agent, key: String, fallback: int) -> float:
	if agent == null or not agent.has_method("get_attribute"): return float(fallback)
	return float(agent.get_attribute(key, fallback))


func _highest_score(scores: Dictionary, order: Array) -> String:
	var best_name = String(order[0]); var best_value = float(scores.get(best_name, -INF))
	for index in range(1, order.size()):
		var candidate = String(order[index]); var value = float(scores.get(candidate, -INF))
		if value > best_value: best_name = candidate; best_value = value
	return best_name


func _best_continuation(scores: Dictionary) -> String:
	return _highest_score(scores, ["KICK_OUT", "PASS_ROLLER", "RESET", "DRIVE"])


func _find_agent(agents: Array, player_id: String):
	for agent in agents:
		if agent.player_id == player_id: return agent
	return null


func _philosophy(coaching) -> String: return String(coaching.offensive_philosophy) if coaching != null else "balanced"
func _pace(coaching) -> String: return String(coaching.pace) if coaching != null else "normal"
func _values_ball(coaching) -> bool: return bool(coaching.value_ball) if coaching != null else false
func _featured_player(coaching) -> String: return String(coaching.featured_player_id) if coaching != null else ""
func _decision_reason(decision: String, open_lane: float, nearest_help: float) -> String: return "%s selected: lane_clearance=%.3f, nearest_help=%.3f" % [decision, open_lane, nearest_help]
func _shot_clock_tier(shot_clock_seconds: float) -> String:
	if shot_clock_seconds <= 5.0: return "VERY_LATE"
	if shot_clock_seconds <= 9.0: return "LATE"
	if shot_clock_seconds <= 16.0: return "MIDDLE"
	return "EARLY"
func _attacks_left_for_rim(shooter_position: Vector2, rim: Vector2) -> bool: return rim.x < shooter_position.x
func _best_open_teammate_score(teammates: Array, defenders: Array) -> float:
	var best = 0.0
	for teammate in teammates: best = maxf(best, clampf((_nearest_defender_distance_feet(teammate.position, defenders) - 2.0) / 8.0, 0.0, 1.0))
	return best
