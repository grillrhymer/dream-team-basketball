extends Node

const Factory = preload("res://game/presentation/sandbox_game_factory.gd")
const Agent = preload("res://game/realtime/real_time_player_agent.gd")
const Decision = preload("res://game/realtime/real_time_decision_model.gd")
const Court = preload("res://game/presentation/court_space.gd")
const REPORT_PATH := "user://phase8e6r1_validation.json"
const RATING_KEYS := ["shot-3pt", "mid-range-shot", "layup", "speed-with-ball", "ball-handle", "pass-accuracy", "hands"]

var model = Decision.new()
var checks: Array[String] = []
var failures: Array[String] = []
var legacy_comparisons: Array[Dictionary] = []
var fixture_results := {}


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_finish("BasketballDataRepository unavailable.")
		return
	var inputs: Dictionary = Factory.build_inputs(repository)
	if inputs.has("error"):
		_finish(String(inputs.error))
		return
	if inputs.home_roster.pfa_team_code != "CHF" or inputs.away_roster.pfa_team_code != "KYW":
		_finish("Focused fixtures require CHF and KYW.")
		return
	_validate_policy_fixtures()
	_validate_mappings()
	_validate_utility_reconstruction()
	_validate_immutability()
	_validate_rating_provenance(repository, inputs)
	_validate_determinism()
	_validate_legacy_comparison()
	var report := {
		"status": "PASS" if failures.is_empty() else "FAIL",
		"contract_version": Decision.READ_REACT_CONTRACT_VERSION,
		"checks": checks, "failures": failures,
		"fixtures": fixture_results, "legacy_comparisons": legacy_comparisons,
	}
	var file = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if file == null:
		push_error("8E.6R.1 validator could not write report: " + error_string(FileAccess.get_open_error()))
		get_tree().quit(1)
		return
	file.store_string(JSON.stringify(report, "\t") + "\n")
	file.flush()
	var write_error = file.get_error()
	file.close()
	if write_error != OK:
		push_error("8E.6R.1 validator could not finish report: " + error_string(write_error))
		get_tree().quit(1)
		return
	print("PHASE8E6R1_RESULT=" + JSON.stringify(report))
	get_tree().quit(0 if failures.is_empty() else 1)


func _validate_policy_fixtures() -> void:
	var none = _evaluate_fixture("NONE", "EARLY", false, {
		"SHOOT_DECISION_REQUESTED": 0.90, "PULL_UP": -1.0, "DRIVE": 1.00,
		"PASS_ROLLER": 0.65, "KICK_OUT": 0.70, "RESET": 0.40,
	})
	var none_pass = none.continuation_policy == "REQUIRED" \
		and not none.legal_continuation_reads.is_empty() \
		and none.selected_class in ["TRANSFER", "RESET"] \
		and none.selected_read not in ["CATCH_AND_SHOOT", "PULL_UP", "RIM_FINISH", "ATTACK_CLOSEOUT", "TURN_CORNER"] \
		and none.continuation_selected and none.continuation_satisfied == "UNPROVEN"
	_record_fixture("A_NONE_EARLY_UNDESIRABLE", none, none_pass)

	var small = _evaluate_fixture("SMALL", "EARLY", false, {
		"SHOOT_DECISION_REQUESTED": 0.60, "PULL_UP": -1.0, "DRIVE": 0.55,
		"PASS_ROLLER": 0.50, "KICK_OUT": 0.58, "RESET": 0.30,
	})
	var small_kick = _candidate(small, "KICK_OUT")
	var small_shot = _candidate(small, "CATCH_AND_SHOOT")
	var small_pass = small.continuation_policy == "PREFERRED" \
		and small_kick.utility_components.continuation_policy > 0.0 \
		and small_kick.utility > small_kick.utility_components.legacy_base \
		and small_shot.legal and small.selected_read == "KICK_OUT"
	_record_fixture("B_SMALL_EARLY_UNDESIRABLE", small, small_pass)

	var small_desirable = _evaluate_fixture("SMALL", "EARLY", true, {
		"SHOOT_DECISION_REQUESTED": 0.95, "PULL_UP": -1.0, "DRIVE": 0.40,
		"PASS_ROLLER": 0.35, "KICK_OUT": 0.70, "RESET": 0.30,
	})
	var desirable_pass = small_desirable.continuation_policy == "OPTIONAL" \
		and _candidate(small_desirable, "CATCH_AND_SHOOT").legal \
		and small_desirable.selected_read == "CATCH_AND_SHOOT" \
		and "SHOT_DESIRABLE" in small_desirable.reason_codes
	_record_fixture("C_SMALL_DESIRABLE_SHOT", small_desirable, desirable_pass)

	for level in ["GOOD", "GREAT"]:
		var attack = _evaluate_fixture(level, "EARLY", false, {
			"SHOOT_DECISION_REQUESTED": 0.50, "PULL_UP": -1.0, "DRIVE": 0.90,
			"PASS_ROLLER": 0.35, "KICK_OUT": 0.40, "RESET": 0.10,
		})
		var attack_pass = attack.continuation_policy == "OPTIONAL" \
			and _candidate(attack, "TURN_CORNER").legal \
			and attack.selected_read == "TURN_CORNER"
		_record_fixture("D_" + level + "_ATTACK", attack, attack_pass)

	var late = _evaluate_fixture("NONE", "LATE", false, {
		"SHOOT_DECISION_REQUESTED": 0.70, "PULL_UP": -1.0, "DRIVE": 0.55,
		"PASS_ROLLER": 0.45, "KICK_OUT": 0.50, "RESET": 0.20,
	})
	_record_fixture("F_LATE_OPTIONAL", late, late.continuation_policy == "OPTIONAL")

	var emergency_context = _fixture_context("NONE", "EMERGENCY", false)
	emergency_context.shot_clock_seconds = 3.0
	var emergency = model.build_read_react_contract(emergency_context, {
		"SHOOT_DECISION_REQUESTED": 0.85, "PULL_UP": -1.0, "DRIVE": 0.50,
		"PASS_ROLLER": 0.45, "KICK_OUT": 0.60, "RESET": 0.82,
	})
	_record_fixture("G_EMERGENCY", emergency, emergency.continuation_policy == "DISCOURAGED" \
		and emergency.selected_read == "CATCH_AND_SHOOT")

	var no_continuation_context = _fixture_context("NONE", "EARLY", false)
	no_continuation_context.candidate_capabilities.roller_available = false
	no_continuation_context.candidate_capabilities.kick_out_available = false
	no_continuation_context.candidate_capabilities.reset_legal = false
	no_continuation_context.candidate_capabilities.teammate_available = false
	var no_continuation = model.build_read_react_contract(no_continuation_context, {
		"SHOOT_DECISION_REQUESTED": 0.90, "PULL_UP": -1.0, "DRIVE": 0.70,
		"PASS_ROLLER": 0.80, "KICK_OUT": 0.80, "RESET": 0.80,
	})
	_record_fixture("H_NO_LEGAL_CONTINUATION", no_continuation,
		no_continuation.continuation_unavailable
		and no_continuation.selected_read == "CATCH_AND_SHOOT"
		and _candidate(no_continuation, "CATCH_AND_SHOOT").legal)


func _evaluate_fixture(level: String, phase: String, desirable: bool, scores: Dictionary) -> Dictionary:
	return model.build_read_react_contract(_fixture_context(level, phase, desirable), scores)


func _fixture_context(level: String, phase: String, desirable: bool) -> Dictionary:
	var level_scores := {"NONE": 0.20, "SMALL": 0.70, "GOOD": 1.10, "GREAT": 1.50}
	var context := {
		"contract_version": Decision.READ_REACT_CONTRACT_VERSION,
		"decision_id": "fixture:%s:%s:%s" % [level, phase, str(desirable)],
		"decision_context_id": "fixture:%s:%s:%s" % [level, phase, str(desirable)],
		"shot_clock_seconds": 24.0 if phase == "EARLY" else (7.0 if phase == "LATE" else 3.0),
		"clock_phase": phase,
		"handler_position": [0.20, 0.50],
		"rim_position": [0.032, 0.467],
		"candidate_capabilities": {
			"roller_available": true, "kick_out_available": true,
			"teammate_available": true, "possession_controlled": true,
			"reset_legal": phase != "EMERGENCY",
			"explicit_closeout": false, "closeout_state": "",
		},
		"coaching": {"offensive_philosophy": "balanced", "pace": "normal", "value_ball": false},
		"advantage": {
			"level": level, "score": level_scores.get(level, 0.0),
			"owner_id": "handler" if level != "NONE" else "",
			"owner_type": "HANDLER" if level != "NONE" else "NONE",
			"type": "COMPOSITE" if level != "NONE" else "NONE",
			"location": "LEFT_WING", "lane": 0.1,
			"handler_separation_feet": 6.0, "rim_protection_feet": 8.0,
			"open_teammate": 0.3, "clock_phase": phase,
		},
		"shot_context": {
			"eligible": true, "desirable": desirable,
			"quality": 0.80 if desirable else 0.20,
			"zone": "left_wing_three", "shot_points": 3,
			"rating": 90.0, "rating_key": "shot-3pt",
			"rating_source": {"status": "direct"},
			"openness": 0.9, "defender_gap_feet": 10.0,
			"clock_phase": phase,
		},
	}
	return context


func _record_fixture(name: String, result: Dictionary, passed: bool) -> void:
	fixture_results[name] = {
		"status": "PASS" if passed else "FAIL",
		"selected_read": result.get("selected_read", ""),
		"selected_class": result.get("selected_class", ""),
		"legacy_decision": result.get("legacy_decision", ""),
		"continuation_policy": result.get("continuation_policy", ""),
		"legal_continuation_reads": result.get("legal_continuation_reads", []),
		"continuation_unavailable": result.get("continuation_unavailable", false),
		"continuation_selected": result.get("continuation_selected", false),
		"continuation_satisfied": result.get("continuation_satisfied", ""),
		"reason_codes": result.get("reason_codes", []),
	}
	if passed:
		checks.append(name)
	else:
		failures.append(name + " failed")


func _validate_mappings() -> void:
	var mapping := {
		"CATCH_AND_SHOOT": "SHOOT_DECISION_REQUESTED",
		"PULL_UP": "PULL_UP",
		"RIM_FINISH": "DRIVE",
		"ATTACK_CLOSEOUT": "DRIVE",
		"TURN_CORNER": "DRIVE",
		"HIT_ROLLER": "PASS_ROLLER",
		"KICK_OUT": "KICK_OUT",
		"RESET": "RESET",
		"START_SECONDARY_ACTION": "RESET",
	}
	var valid = true
	for read in mapping:
		if model.legacy_decision_for_read(read) != mapping[read]:
			valid = false
			failures.append("Legacy mapping mismatch for " + read)
	var read_context = _fixture_context("GOOD", "EARLY", true)
	read_context.candidate_capabilities.explicit_closeout = false
	var read_contract = model.build_read_react_contract(read_context, {
		"SHOOT_DECISION_REQUESTED": 0.30, "PULL_UP": 0.20,
		"DRIVE": 0.90, "PASS_ROLLER": 0.60, "KICK_OUT": 0.60, "RESET": 0.20,
	})
	for candidate in read_contract.candidates:
		if mapping.has(candidate.read) \
		and String(candidate.legacy_decision) != String(mapping[candidate.read]):
			valid = false
			failures.append("Candidate mapping mismatch for " + String(candidate.read))
	if not _candidate(read_contract, "CATCH_AND_SHOOT").legal \
	or not _candidate(read_contract, "TURN_CORNER").legal \
	or not _candidate(read_contract, "HIT_ROLLER").legal \
	or not _candidate(read_contract, "KICK_OUT").legal \
	or not _candidate(read_contract, "START_SECONDARY_ACTION").legal:
		valid = false
		failures.append("Candidate mapping fixture lacked executable supported reads")
	if valid:
		checks.append("read-to-legacy mappings")
	var closeout_context = _fixture_context("GOOD", "EARLY", false)
	closeout_context.candidate_capabilities.explicit_closeout = true
	closeout_context.candidate_capabilities.closeout_state = "CLOSING_HARD"
	var closeout = model.build_read_react_contract(closeout_context, _fixture_scores())
	if not _candidate(closeout, "ATTACK_CLOSEOUT").legal \
	or _candidate(closeout, "ATTACK_CLOSEOUT").legacy_decision != "DRIVE":
		failures.append("Explicit closeout candidate mapping failed")
	else:
		checks.append("explicit closeout classification")
	var rim_context = _fixture_context("GOOD", "EARLY", true)
	rim_context.handler_position = [0.07, 0.50]
	rim_context.shot_context.shot_points = 2
	rim_context.shot_context.zone = "rim"
	var rim_contract = model.build_read_react_contract(rim_context, _fixture_scores())
	if not _candidate(rim_contract, "RIM_FINISH").legal \
	or _candidate(rim_contract, "RIM_FINISH").legacy_decision != "DRIVE":
		failures.append("Rim-finish candidate mapping failed")
	else:
		checks.append("rim-finish legacy mapping")
	var pullup_context = _fixture_context("GOOD", "EARLY", true)
	pullup_context.handler_position = [0.20, 0.50]
	pullup_context.shot_context.shot_points = 2
	pullup_context.shot_context.zone = "midrange"
	var pullup_contract = model.build_read_react_contract(pullup_context, _fixture_scores())
	if not _candidate(pullup_contract, "PULL_UP").legal \
	or _candidate(pullup_contract, "PULL_UP").legacy_decision != "PULL_UP":
		failures.append("Pull-up candidate mapping failed")
	else:
		checks.append("pull-up legacy mapping")


func _validate_utility_reconstruction() -> void:
	var result = _evaluate_fixture("SMALL", "EARLY", false, _fixture_scores())
	var valid = true
	for candidate in result.candidates:
		var parts: Dictionary = candidate.utility_components
		var reconstructed = float(parts.legacy_base) + float(parts.shot_quality) \
			+ float(parts.advantage) + float(parts.clock) + float(parts.coaching) \
			+ float(parts.continuation_policy)
		if absf(reconstructed - float(parts.total)) > 0.000001 \
		or absf(float(candidate.utility) - float(parts.total)) > 0.000001:
			valid = false
			failures.append("Utility reconstruction mismatch for " + String(candidate.read))
	if valid:
		checks.append("utility reconstruction")


func _validate_immutability() -> void:
	var handler = _agent("handler", "CHF", "PG", {
		"shot-3pt": 85, "speed-with-ball": 70, "ball-handle": 72, "pass-accuracy": 75,
	})
	var teammate = _agent("teammate", "CHF", "SG", {"shot-3pt": 80, "hands": 70})
	teammate.role = "SPACER"
	var defender = _agent("defender", "KYW", "SG", {"block": 60})
	handler.position = Vector2(0.20, 0.50)
	teammate.position = Vector2(0.16, 0.10)
	defender.position = Vector2(0.24, 0.52)
	var context = model.build_read_react_context(
		handler, [handler, teammate], [defender], Court.rim(true),
		null, "ISOLATION", 3, 24.0
	)
	var before = JSON.stringify(context)
	handler.position = Vector2(0.30, 0.40)
	handler.attributes["shot-3pt"] = 20
	teammate.position = Vector2(0.40, 0.40)
	defender.position = Vector2(0.70, 0.70)
	var after_mutation = JSON.stringify(context)
	var second = model.build_read_react_context(
		handler, [handler, teammate], [defender], Court.rim(true),
		null, "ISOLATION", 3, 24.0
	)
	if before != after_mutation or second.handler_position == context.handler_position \
	or second.handler_ratings["shot-3pt"].value == context.handler_ratings["shot-3pt"].value:
		failures.append("Decision context did not preserve an immutable state snapshot")
	else:
		checks.append("immutable decision-context snapshot")


func _validate_rating_provenance(repository, inputs: Dictionary) -> void:
	var counts := {"direct": 0, "derived": 0, "fallback": 0}
	for roster in [inputs.home_roster, inputs.away_roster]:
		for entry in roster.entries:
			var overall = repository.get_rating(entry.stint_key)
			var attributes = repository.get_attributes(entry.stint_key)
			var agent = Agent.new()
			agent.configure(entry, roster.pfa_team_code,
				int(overall.overall) if overall != null else -1,
				attributes.values if attributes != null else {}, Vector2(0.5, 0.5))
			var source: Dictionary = agent.attribute_source("shot-3pt")
			var status = String(source.get("status", "fallback"))
			counts[status] = int(counts.get(status, 0)) + 1
			var context = model.build_read_react_context(
				agent, [agent], [], Court.rim(true), null, "ISOLATION", 3, 24.0
			)
			var shot: Dictionary = context.shot_context
			if int(shot.rating) != agent.get_attribute("shot-3pt", 50) \
			or shot.rating_source != source:
				failures.append("Shot-context rating source/value mismatch for " + agent.player_id)
	if counts != {"direct": 6, "derived": 14, "fallback": 0}:
		failures.append("Expected constructed-agent shot-3pt provenance 6/14/0, got " + str(counts))
	else:
		checks.append("20-player rating provenance direct=6 derived=14 fallback=0")
	fixture_results["rating_provenance"] = counts


func _validate_determinism() -> void:
	var context = _fixture_context("SMALL", "EARLY", false)
	var first = model.build_read_react_contract(context, _fixture_scores())
	var second = model.build_read_react_contract(context, _fixture_scores())
	if JSON.stringify(first) != JSON.stringify(second):
		failures.append("Contract result was not deterministic")
	else:
		checks.append("deterministic candidates, utilities, selection, reasons, and tie explanation")
	var tie_scores := {
		"SHOOT_DECISION_REQUESTED": 0.5, "PULL_UP": 0.5, "DRIVE": 0.5,
		"PASS_ROLLER": 0.5, "KICK_OUT": 0.5, "RESET": 0.5,
	}
	var tie = model.build_read_react_contract(_fixture_context("GOOD", "EARLY", true), tie_scores)
	if tie.tie_break.tie_break_rule != "LEGACY_ORDER_COMPATIBILITY" \
	or tie.tie_break.tie_break_winner != "HIT_ROLLER" \
	or tie.selected_read != "HIT_ROLLER":
		failures.append("Deterministic legacy-compatible tie-break was not exposed")
	else:
		checks.append("tie tolerance and deterministic legacy-order explanation")


func _validate_legacy_comparison() -> void:
	var handler = _agent("handler", "CHF", "PG", {
		"shot-3pt": 88, "mid-range-shot": 80, "layup": 82,
		"speed-with-ball": 78, "ball-handle": 76, "pass-accuracy": 75,
	})
	handler.position = Court.zone("LEFT_WING", true)
	var spacer = _agent("spacer", "CHF", "SG", {"shot-3pt": 82, "hands": 75})
	spacer.role = "SPACER"
	spacer.position = Court.zone("RIGHT_WING", true)
	var roller = _agent("roller", "CHF", "C", {"hands": 70})
	roller.role = "ROLL"
	roller.position = Court.zone("PAINT", true)
	var defender = _agent("defender", "KYW", "SG", {"block": 65})
	defender.position = handler.position + Vector2(0.03, 0.02)
	for pair in [["ISOLATION", 3, 24.0], ["DRIVE", 2, 24.0], ["PICK_AND_ROLL", 2, 12.0], ["ISOLATION", 3, 3.0]]:
		var legacy = model.evaluate_handler(
			handler, [handler, spacer, roller], [defender],
			Court.rim(true), null, String(pair[0]), int(pair[1]), float(pair[2]),
			{"game_seed": 1, "possession_id": "fixture:1", "decision_tick": 10, "action_number": 1}
		)
		var contract: Dictionary = legacy.read_react_contract
		var classification = String(contract.legacy_comparison)
		legacy_comparisons.append({
			"action": pair[0], "shot_points": pair[1], "clock": pair[2],
			"legacy_winner": legacy.selected, "contract_legacy_decision": contract.legacy_decision,
			"selected_read": contract.selected_read, "classification": classification,
		})
		if classification == "UNEXPECTED_BEHAVIOR_CHANGE":
			failures.append("Legacy comparison unexpected mismatch: " + JSON.stringify(legacy_comparisons.back()))
	if legacy_comparisons.all(func(row): return row.classification != "UNEXPECTED_BEHAVIOR_CHANGE"):
		checks.append("legacy behavior comparison classified")
	var old_context := {
		"advantage": {"level": "NONE"},
		"shot": {"quality": 0.20, "desirable": false},
		"clock_tier": "EARLY", "shot_points": 3,
	}
	var old_scores := {
		"SHOOT_DECISION_REQUESTED": 0.90, "PULL_UP": -1.0, "DRIVE": 1.00,
		"PASS_ROLLER": 0.65, "KICK_OUT": 0.70, "RESET": 0.40,
	}
	var old_result = model.select_unified_decision(old_context, old_scores)
	var new_context = _fixture_context("NONE", "EARLY", false)
	var corrected = model.build_read_react_contract(new_context, old_result.scores)
	var classification = model._classify_legacy_comparison(
		String(old_result.selected), String(corrected.legacy_decision),
		String(corrected.continuation_policy), bool(corrected.continuation_selected)
	)
	legacy_comparisons.append({
		"fixture": "NONE_EARLY_UNDESIRABLE", "legacy_winner": old_result.selected,
		"contract_legacy_decision": corrected.legacy_decision,
		"selected_read": corrected.selected_read, "classification": classification,
	})
	if classification != "EXPECTED_CONTRACT_CORRECTION" \
	or corrected.selected_class not in ["TRANSFER", "RESET"]:
		failures.append("Required continuation mismatch was not classified as an expected contract correction")


func _fixture_scores() -> Dictionary:
	return {
		"SHOOT_DECISION_REQUESTED": 0.70, "PULL_UP": 0.30, "DRIVE": 0.60,
		"PASS_ROLLER": 0.55, "KICK_OUT": 0.62, "RESET": 0.40,
	}


func _candidate(contract: Dictionary, read: String) -> Dictionary:
	for candidate in contract.get("candidates", []):
		if String(candidate.get("read", "")) == read:
			return candidate
	return {}


func _agent(id: String, team: String, slot: String, attributes: Dictionary):
	var agent = Agent.new()
	agent.player_id = id
	agent.player_name = id
	agent.team_code = team
	agent.slot = slot
	agent.attributes = attributes.duplicate(true)
	agent.position = Vector2(0.5, 0.5)
	agent.target_position = agent.position
	return agent


func _finish(message: String) -> void:
	if not message.is_empty():
		failures.append(message)
		print("PHASE8E6R1_RESULT=" + JSON.stringify({
			"status": "FAIL", "contract_version": Decision.READ_REACT_CONTRACT_VERSION,
			"checks": checks, "failures": failures,
		}))
	get_tree().quit(1)
