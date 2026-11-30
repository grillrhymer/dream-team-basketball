extends Node

const RegistryScript = preload("res://game/realtime/real_time_execution_receipt_registry.gd")
const DecisionScript = preload("res://game/realtime/real_time_decision_model.gd")
const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const WorldScript = preload("res://game/realtime/real_time_court_world.gd")
const REPORT_PATH := "user://phase8e6r2_validation.json"
const READS := [
	"CATCH_AND_SHOOT", "PULL_UP", "RIM_FINISH", "ATTACK_CLOSEOUT",
	"TURN_CORNER", "HIT_ROLLER", "KICK_OUT", "RESET",
	"START_SECONDARY_ACTION",
]

var registry = RegistryScript.new()
var checks: Array[String] = []
var failures: Array[String] = []
var samples: Dictionary = {}
var read_results: Dictionary = {}
var compatibility: Dictionary = {}


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	_validate_read_contracts()
	_validate_terminal_attempt()
	_validate_transfer()
	_validate_attack_and_successor()
	_validate_reset_and_observation_window()
	_validate_rejection_failure_and_cancellation()
	_validate_identity_and_attribution()
	_validate_field_and_relationship_provenance()
	_validate_immutability_and_determinism()
	_validate_random_state()
	_validate_legacy_compatibility()
	var counts := registry.counts()
	var report := {
		"status": "PASS" if failures.is_empty() else "FAIL",
		"contract_version": RegistryScript.CONTRACT_VERSION,
		"schema_version": RegistryScript.SCHEMA_VERSION,
		"checks_total": checks.size() + failures.size(),
		"checks_passed": checks.size(),
		"checks_failed": failures.size(),
		"checks": checks,
		"failures": failures,
		"read_coverage": read_results,
		"attribution_counts": counts,
		"diagnostics": registry.diagnostics.duplicate(true),
		"sample_receipts": samples,
		"legacy_compatibility": compatibility,
		"receipt_id_strategy": "SHA-256 of ordered decision_id, action_id, and decision_tick fields.",
		"receipt_id_provenance": "DERIVED; source fields remain separately provenance-tagged.",
	}
	var file := FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if file == null:
		push_error("8E.6R.2 validator could not write report: " + error_string(FileAccess.get_open_error()))
		get_tree().quit(1)
		return
	file.store_string(JSON.stringify(report, "\t", true) + "\n")
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK:
		push_error("8E.6R.2 validator could not finish report: " + error_string(write_error))
		get_tree().quit(1)
		return
	print("PHASE8E6R2_RESULT=" + JSON.stringify(report))
	get_tree().quit(0 if failures.is_empty() else 1)


func _validate_read_contracts() -> void:
	var passed := true
	for index in range(READS.size()):
		var read := String(READS[index])
		var contract := _contract(read, "read-%d" % index)
		var mapped := String(RegistryScript.LEGACY_MAPPINGS[read])
		var receipt_id := registry.create_root(contract, mapped, _metadata("read-%d" % index))
		var receipt := registry.get_receipt(receipt_id)
		var valid: bool = receipt.get("contract_version") == RegistryScript.CONTRACT_VERSION \
			and receipt.get("schema_version") == RegistryScript.SCHEMA_VERSION \
			and receipt.get("lifecycle_state") == "MAPPED" \
			and receipt.get("decision_reference", {}).get("selected_read") == read \
			and receipt.get("decision_reference", {}).get("selected_read_class") == RegistryScript.READ_CLASSES[read] \
			and receipt.get("decision_reference", {}).get("mapped_legacy_decision") == mapped \
			and receipt.get("legacy_dispatch_reference", {}).get("returned_legacy_decision") == mapped \
			and receipt.get("decision_reference", {}).get("mapping_consistent", false) \
			and receipt.get("decision_reference", {}).get("selected_candidate_rank") == 1 \
			and receipt.get("terminal_observation", {}).get("terminal_state", {}).get("value") == null
		read_results[read] = {
			"status": "PASS" if valid else "FAIL",
			"class": RegistryScript.READ_CLASSES[read],
			"legacy_mapping": mapped,
			"receipt_id": receipt_id,
			"initial_state": receipt.get("lifecycle_state"),
			"execution_evidence": "UNAVAILABLE; fixture intentionally has no execution event.",
			"terminal_evidence": "UNAVAILABLE; selection does not imply execution.",
			"limitations": "Synthetic R.1-shaped contract fixture validates receipt handling; runtime selection frequency is not claimed.",
		}
		if not valid:
			passed = false
	_record("all nine read identities, classes, mappings, and selection-only receipts", passed)


func _validate_terminal_attempt() -> void:
	var receipt_id := _create("RIM_FINISH", "sample-terminal", "DRIVE")
	_emit(receipt_id, "DECISION", "DISPATCH_OBSERVED", "OBSERVED", "dispatch-terminal-1")
	var accepted := _event(receipt_id, "DRIVE_ACTION_ACCEPTED", "ACCEPTED", "AUTHORITATIVE", "drive-accepted-1")
	accepted["execution_action_type"] = "DRIVE"
	accepted["initiator_id"] = "player:handler"
	accepted["team_id"] = "CHF"
	if registry.observe(receipt_id, accepted).is_empty():
		accepted["event_type"] = "DRIVE_ACTION_ACTIVE"
		accepted["next_state"] = "ACTIVE"
		accepted["source_event_id"] = "drive-active-1"
		registry.observe(receipt_id, accepted)
	var shot_release := _event(
		receipt_id, "SHOT_RELEASED", "ACTIVE", "AUTHORITATIVE", "shot-release-1"
	)
	shot_release["shot_id"] = "shot:fixture:1"
	shot_release["execution_action_type"] = "SHOT"
	shot_release["initiator_id"] = "player:handler"
	var detail_error := registry.record_execution_detail(receipt_id, shot_release)
	var active_receipt := registry.get_receipt(receipt_id)
	_record("shot release detail augments an active drive without lifecycle regression",
		detail_error.is_empty()
		and active_receipt.get("lifecycle_state") == "ACTIVE"
		and active_receipt.get("execution_reference", {}).get("shot_id", {}).get("value") == "shot:fixture:1"
		and active_receipt.get("execution_reference", {}).get("execution_action_types", [])
			.any(func(item): return item.get("value") == "SHOT"))
	var terminal := _event(receipt_id, "SHOT_MADE", "COMPLETED", "AUTHORITATIVE", "shot-result-1")
	terminal["shot_id"] = "shot:fixture:1"
	terminal["shot_outcome"] = "MADE"
	terminal["score_delta"] = 3
	terminal["resulting_possession_team"] = "KYW"
	registry.observe(receipt_id, terminal)
	var receipt := registry.get_receipt(receipt_id)
	var release_event_id_is_authoritative := false
	for event in receipt.get("child_events", []):
		if event.get("event_type") == "SHOT_RELEASED":
			release_event_id_is_authoritative = event.get("source_event_id_provenance") == "AUTHORITATIVE"
	var complete: bool = receipt.get("lifecycle_state") == "COMPLETED" \
		and receipt.get("execution_reference", {}).get("shot_id", {}).get("value") == "shot:fixture:1" \
		and receipt.get("terminal_observation", {}).get("shot_outcome", {}).get("value") == "MADE"
	_record("authoritative terminal-attempt release and result", complete)
	_record("terminal event IDs retain authoritative provenance",
		release_event_id_is_authoritative
		and receipt.get("terminal_observation", {}).get("terminal_evidence_source", {})
			.get("source_event_id_provenance") == "AUTHORITATIVE")
	samples["completed_terminal_attempt"] = _sample(receipt)
	var terminal_before: Dictionary = receipt.get("terminal_observation", {}).duplicate(true)
	var contradiction := _event(receipt_id, "SHOT_MISSED", "FAILED", "AUTHORITATIVE", "shot-result-conflict")
	contradiction["shot_id"] = "shot:fixture:1"
	contradiction["shot_outcome"] = "MISSED"
	registry.observe(receipt_id, contradiction)
	receipt = registry.get_receipt(receipt_id)
	_record("terminal evidence immutable and contradictory result diagnosed",
		receipt.get("terminal_observation", {}) == terminal_before
		and not receipt.get("diagnostics", []).is_empty())
	var duplicate_result := registry.observe(receipt_id, terminal)
	_record("duplicate authoritative event delivery is idempotent", duplicate_result == "DUPLICATE")


func _validate_transfer() -> void:
	var receipt_id := _create("KICK_OUT", "sample-transfer", "KICK_OUT")
	_emit(receipt_id, "DECISION", "DISPATCH_OBSERVED", "OBSERVED", "dispatch-transfer")
	var release := _event(receipt_id, "PASS_RELEASED", "ACCEPTED", "AUTHORITATIVE", "pass-release-1")
	release["pass_id"] = "pass:fixture:1"
	release["execution_action_type"] = "PASS"
	release["initiator_id"] = "player:handler"
	release["target_id"] = "player:receiver"
	registry.observe(receipt_id, release)
	var active := release.duplicate(true)
	active["event_type"] = "PASS_FLIGHT_ACTIVE"
	active["next_state"] = "ACTIVE"
	active["source_event_id"] = "pass-flight-active-1"
	registry.observe(receipt_id, active)
	var caught := _event(receipt_id, "PASS_CAUGHT", "COMPLETED", "AUTHORITATIVE", "pass-catch-1")
	caught["pass_id"] = "pass:fixture:1"
	caught["pass_outcome"] = "CAUGHT"
	caught["resulting_ball_owner"] = "player:receiver"
	caught["resulting_possession_team"] = "CHF"
	registry.observe(receipt_id, caught)
	var receipt := registry.get_receipt(receipt_id)
	var complete: bool = receipt.get("lifecycle_state") == "COMPLETED" \
		and receipt.get("execution_reference", {}).get("pass_id", {}).get("value") == "pass:fixture:1" \
		and receipt.get("terminal_observation", {}).get("pass_outcome", {}).get("value") == "CAUGHT"
	_record("authoritative transfer release, flight, and catch attribution", complete)
	samples["completed_transfer"] = _sample(receipt)


func _validate_attack_and_successor() -> void:
	var attack_id := _create("TURN_CORNER", "sample-attack", "DRIVE")
	_emit(attack_id, "DECISION", "DISPATCH_OBSERVED", "OBSERVED", "dispatch-attack")
	var accept := _event(attack_id, "DRIVE_ACCEPTED", "ACCEPTED", "AUTHORITATIVE", "drive-accepted-1")
	accept["execution_action_type"] = "DRIVE"
	accept["related_action_id"] = "action:attack:1"
	registry.observe(attack_id, accept)
	var active := _event(attack_id, "DRIVE_ACTIVE", "ACTIVE", "AUTHORITATIVE", "drive-active-1")
	active["related_action_id"] = "action:attack:1"
	registry.observe(attack_id, active)
	var successor_id := _create("RESET", "sample-successor", "RESET")
	var superseded := _event(attack_id, "SUCCESSOR_DECISION", "SUPERSEDED", "AUTHORITATIVE", "successor-event-1")
	superseded["superseding_action_id"] = "action:attack:1"
	registry.observe(attack_id, superseded)
	registry.set_relationship(attack_id, "successor", successor_id, {
		"source_system": "fixture runtime handoff",
		"source_event_id": "successor-event-1",
		"linkage": "explicit action handoff fixture",
	})
	var receipt := registry.get_receipt(attack_id)
	var valid: bool = receipt.get("lifecycle_state") == "SUPERSEDED" \
		and receipt.get("relationships", {}).get("successor_receipt_id", {}).get("value") == successor_id
	_record("accepted attack remains distinct from explicit successor decision", valid)
	samples["accepted_attack_with_successor"] = _sample(receipt)


func _validate_reset_and_observation_window() -> void:
	var reset_id := _create("START_SECONDARY_ACTION", "sample-reset", "RESET")
	_emit(reset_id, "DECISION", "DISPATCH_OBSERVED", "OBSERVED", "dispatch-reset")
	_emit(reset_id, "RESET_ACCEPTED", "ACCEPTED", "AUTHORITATIVE", "reset-accepted")
	_emit(reset_id, "RESET_ACTIVE", "ACTIVE", "AUTHORITATIVE", "reset-active")
	var result := registry.close_observation(reset_id, 501, "No authoritative reset terminal event was observed.")
	var receipt := registry.get_receipt(reset_id)
	_record("secondary-action reset preserves read identity and becomes unresolved at close",
		result.is_empty()
		and receipt.get("decision_reference", {}).get("selected_read") == "START_SECONDARY_ACTION"
		and receipt.get("lifecycle_state") == "UNRESOLVED")
	samples["unresolved_secondary_action"] = _sample(receipt)
	var unavailable_id := _create("RESET", "sample-unavailable", "RESET", false)
	var unavailable := registry.get_receipt(unavailable_id)
	_record("unavailable authority identifiers remain explicitly unavailable",
		unavailable.get("identity", {}).get("possession_id", {}).get("provenance") == "UNAVAILABLE"
		and unavailable.get("identity", {}).get("action_id", {}).get("value") == null)
	samples["unavailable_authority_identifier"] = _sample(unavailable)


func _validate_rejection_failure_and_cancellation() -> void:
	var rejected_id := _create("PULL_UP", "sample-rejected", "PULL_UP")
	_emit(rejected_id, "DECISION", "DISPATCH_OBSERVED", "OBSERVED", "dispatch-rejected")
	_emit(rejected_id, "EXECUTOR_REJECTED", "REJECTED", "AUTHORITATIVE", "executor-rejected")
	var failed_id := _create("HIT_ROLLER", "sample-failed", "PASS_ROLLER")
	_emit(failed_id, "DECISION", "DISPATCH_OBSERVED", "OBSERVED", "dispatch-failed")
	_emit(failed_id, "PASS_ACCEPTED", "ACCEPTED", "AUTHORITATIVE", "pass-failed-accepted")
	_emit(failed_id, "PASS_ACTIVE", "ACTIVE", "AUTHORITATIVE", "pass-failed-active")
	_emit(failed_id, "PASS_INTERCEPTED", "FAILED", "AUTHORITATIVE", "pass-failed-terminal")
	var canceled_id := _create("KICK_OUT", "sample-canceled", "KICK_OUT")
	_emit(canceled_id, "DECISION", "DISPATCH_OBSERVED", "OBSERVED", "dispatch-canceled")
	_emit(canceled_id, "PASS_ACCEPTED", "ACCEPTED", "AUTHORITATIVE", "pass-canceled-accepted")
	_emit(canceled_id, "PASS_ACTIVE", "ACTIVE", "AUTHORITATIVE", "pass-canceled-active")
	_emit(canceled_id, "PASS_CANCELED", "CANCELED", "AUTHORITATIVE", "pass-canceled-terminal")
	_record("rejected, failed, and canceled lifecycle paths are explicit",
		registry.get_receipt(rejected_id).get("lifecycle_state") == "REJECTED"
		and registry.get_receipt(failed_id).get("lifecycle_state") == "FAILED"
		and registry.get_receipt(canceled_id).get("lifecycle_state") == "CANCELED")
	samples["rejected"] = _sample(registry.get_receipt(rejected_id))
	samples["failed"] = _sample(registry.get_receipt(failed_id))
	samples["canceled"] = _sample(registry.get_receipt(canceled_id))
	var illegal_id := _create("RIM_FINISH", "illegal-transition", "DRIVE")
	var illegal := _event(illegal_id, "ILLEGAL_COMPLETION", "COMPLETED", "AUTHORITATIVE", "illegal-complete")
	var error := registry.observe(illegal_id, illegal)
	_record("illegal lifecycle transition is rejected without changing state",
		not error.is_empty() and registry.get_receipt(illegal_id).get("lifecycle_state") == "MAPPED")


func _validate_identity_and_attribution() -> void:
	var receipt_id := _create("RESET", "identity-attribution", "RESET")
	var receipt := registry.get_receipt(receipt_id)
	var cross := _event(receipt_id, "FOREIGN_EVENT", "DISPATCH_OBSERVED", "OBSERVED", "foreign-event")
	cross["receipt_id"] = "receipt:unrelated"
	var cross_error := registry.observe(receipt_id, cross)
	var wrong_decision := _event(receipt_id, "WRONG_DECISION_EVENT", "DISPATCH_OBSERVED", "OBSERVED", "wrong-decision-event")
	wrong_decision["decision_id"] = "decision:another"
	var decision_error := registry.observe(receipt_id, wrong_decision)
	var reused_event := _event(
		receipt_id, "SHOT_RELEASED", "ACTIVE", "AUTHORITATIVE", "shot-release-1"
	)
	reused_event["shot_id"] = "shot:fixture:1"
	var reused_error := registry.observe(receipt_id, reused_event)
	_record("unrelated receipt and decision events cannot claim execution",
		not cross_error.is_empty() and not decision_error.is_empty()
		and not reused_error.is_empty()
		and registry.get_receipt(receipt_id).get("lifecycle_state") == "MAPPED")
	_record("authoritative, derived, and unavailable identity provenance is explicit",
		receipt.get("identity", {}).get("action_id", {}).get("provenance") == "AUTHORITATIVE"
		and receipt.get("identity", {}).get("receipt_id", {}).get("provenance") == "DERIVED"
		and receipt.get("identity", {}).get("decision_id", {}).get("derivation", {})
			.get("source_fields") == ["test_case_suffix"]
		and receipt.get("identity", {}).get("receipt_id", {}).get("derivation", {})
			.get("source_fields") == ["decision_id", "action_id", "decision_tick"]
		and receipt.get("identity", {}).get("sequence_id", {}).get("provenance") == "UNAVAILABLE")
	_record("receipt identity is stable for repeated decisions",
		_create("RESET", "identity-attribution", "RESET") == receipt_id)


func _validate_field_and_relationship_provenance() -> void:
	var context_contract := _contract("RESET", "context-only-possession")
	var context_id := registry.create_root(context_contract, "RESET")
	var context_identity: Dictionary = registry.get_receipt(context_id).get("identity", {})
	var context_possession: Dictionary = context_identity.get("possession_id", {})
	var missing_contract := _contract("RESET", "missing-possession")
	missing_contract.context.erase("possession_id")
	var missing_metadata := {
		"decision_id": "decision:missing-possession",
		"decision_id_source": "fixture identity",
		"decision_id_source_fields": ["test_case_suffix"],
	}
	var missing_id := registry.create_root(missing_contract, "RESET", missing_metadata)
	var missing_identity: Dictionary = registry.get_receipt(missing_id).get("identity", {})
	var missing_possession: Dictionary = missing_identity.get("possession_id", {})
	var missing_phase: Dictionary = missing_identity.get("action_phase_generation", {})
	_record("context-only possession carries OBSERVED provenance and source",
		context_possession.get("value") == "possession:context-only-possession"
		and context_possession.get("provenance") == "OBSERVED"
		and context_possession.get("source") == "R.1 decision context")
	_record("unavailable values serialize as null while supplied candidate location stays observed",
		missing_possession.get("value") == null
		and missing_possession.get("provenance") == "UNAVAILABLE"
		and missing_phase.get("value") == null
		and missing_phase.get("provenance") == "UNAVAILABLE"
		and registry.get_receipt(context_id).get("legacy_dispatch_reference", {})
			.get("mapped_location", {}).get("provenance") == "OBSERVED")
	var child_id := _create("RESET", "relationship-child", "RESET")
	var relationship_error := registry.set_relationship(
		context_id, "successor", child_id, {}
	)
	var relationship: Dictionary = registry.get_receipt(context_id).get("relationships", {})
	_record("unlinked successor is rejected without claiming a relationship",
		not relationship_error.is_empty()
		and relationship.get("successor_receipt_id", {}).get("value") == null
		and relationship.get("successor_receipt_id", {}).get("provenance") == "UNAVAILABLE")


func _validate_immutability_and_determinism() -> void:
	var source := _contract("RESET", "immutable-source")
	var metadata := _metadata("immutable-source")
	var receipt_id := registry.create_root(source, "RESET", metadata)
	var before := registry.serialize_canonical(receipt_id)
	source.context.handler_position[0] = 0.99
	source.candidates[0].utility_components.legacy_base = 99.0
	metadata.action_id = "mutated-action"
	var after := registry.serialize_canonical(receipt_id)
	_record("receipt deep-copies contract, candidate, and metadata inputs", before == after)
	var repeat_registry = RegistryScript.new()
	var repeat_id := repeat_registry.create_root(
		_contract("RESET", "immutable-source"),
		"RESET",
		_metadata("immutable-source")
	)
	_emit_to(repeat_registry, repeat_id, "DECISION", "DISPATCH_OBSERVED", "OBSERVED", "repeat-dispatch")
	_emit(receipt_id, "DECISION", "DISPATCH_OBSERVED", "OBSERVED", "repeat-dispatch")
	_record("canonical serialized receipt and child ordering are deterministic",
		repeat_registry.serialize_canonical(repeat_id) == registry.serialize_canonical(receipt_id))


func _validate_random_state() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 8675309
	var before := rng.state
	var receipt_id := _create("KICK_OUT", "rng-inert", "KICK_OUT")
	_emit(receipt_id, "DECISION", "DISPATCH_OBSERVED", "OBSERVED", "rng-dispatch")
	_emit(receipt_id, "PASS_ACCEPTED", "ACCEPTED", "AUTHORITATIVE", "rng-pass")
	_record("receipt create and observation do not advance an independent RNG state", rng.state == before)


func _validate_legacy_compatibility() -> void:
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		compatibility = {"status": "UNAVAILABLE", "reason": "BasketballDataRepository unavailable"}
		_record("runtime legacy comparison has loaded game repository", false)
		return
	var inputs := FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		compatibility = {"status": "UNAVAILABLE", "reason": String(inputs.error)}
		_record("runtime legacy comparison setup", false)
		return
	var baseline := _run_world_fixture(inputs, repository, false)
	var instrumented := _run_world_fixture(inputs, repository, true)
	if baseline.has("error") or instrumented.has("error"):
		compatibility = {
			"status": "FAIL",
			"baseline_error": baseline.get("error", ""),
			"instrumented_error": instrumented.get("error", ""),
		}
		_record("receipt enabled/disabled real-court fixture", false)
		return
	var equality: bool = baseline.decisions == instrumented.decisions \
		and baseline.events == instrumented.events \
		and baseline.authority == instrumented.authority \
		and baseline.ball_owner == instrumented.ball_owner \
		and baseline.ball_state == instrumented.ball_state \
		and baseline.ball_snapshot == instrumented.ball_snapshot \
		and baseline.possession_history == instrumented.possession_history \
		and baseline.last_outcome == instrumented.last_outcome \
		and baseline.rng_count == instrumented.rng_count \
		and instrumented.receipt_count == instrumented.decisions.size() \
		and instrumented.receipts_with_execution_evidence > 0 \
		and not _contains_receipt_marker(instrumented.events)
	compatibility = {
		"status": "PASS" if equality else "FAIL",
		"fixture": "PICK_AND_ROLL/drop, 1800 simulation ticks, seed 8660202",
		"returned_decisions_identical": baseline.decisions == instrumented.decisions,
		"authoritative_event_order_identical": baseline.events == instrumented.events,
		"score_identical": baseline.authority.score == instrumented.authority.score,
		"possession_identical": baseline.authority.possession_team_code == instrumented.authority.possession_team_code,
		"ball_ownership_identical": baseline.ball_owner == instrumented.ball_owner,
		"stats_identical": baseline.authority.box_score == instrumented.authority.box_score,
		"outcomes_identical": baseline.authority.outcomes == instrumented.authority.outcomes,
		"rng_count_baseline": baseline.rng_count,
		"rng_count_instrumented": instrumented.rng_count,
		"rng_identical": baseline.rng_count == instrumented.rng_count,
		"decision_count": instrumented.decisions.size(),
		"one_receipt_per_decision": instrumented.receipt_count == instrumented.decisions.size(),
		"receipts_with_execution_evidence": instrumented.receipts_with_execution_evidence,
		"receipt_lifecycle_counts": instrumented.receipt_lifecycle_counts,
		"sample_runtime_receipt": instrumented.sample_runtime_receipt,
		"receipt_count_baseline": baseline.receipt_count,
		"receipt_count_instrumented": instrumented.receipt_count,
		"event_history_contains_receipt_events": _contains_receipt_marker(instrumented.events),
	}
	_record("enabled/disabled runtime comparison preserves legacy and authoritative state", equality)


func _run_world_fixture(inputs: Dictionary, repository, receipts_enabled: bool) -> Dictionary:
	var world = WorldScript.new()
	world.set_simulation_enabled(false)
	var setup_issues = world.configure(
		inputs.home_roster, inputs.away_roster, repository, true,
		inputs.home_coaching, inputs.away_coaching, 8660202, true
	)
	if not setup_issues.is_empty():
		world.free()
		return {"error": "World setup failed: " + "; ".join(setup_issues)}
	world.execution_receipts_enabled = receipts_enabled
	add_child(world)
	if not world.start_scenario("PICK_AND_ROLL", "drop"):
		world.free()
		return {"error": "PICK_AND_ROLL/drop fixture could not start."}
	world.advance_ticks(1800)
	var authority: Dictionary = world.game_authority.snapshot()
	var decisions: Array = []
	for event in world.event_history:
		if event.get("kind") == "DECISION":
			decisions.append({
				"actor_id": event.get("actor_id"),
				"detail": event.get("detail"),
				"tick": event.get("tick"),
				"possession_id": event.get("possession_id"),
			})
	var receipt_lifecycle_counts: Dictionary = world.execution_receipts.counts()
	var receipts_with_execution_evidence := 0
	var runtime_receipt_sample: Dictionary = {}
	for receipt_value in world.execution_receipts.receipts.values():
		var runtime_receipt: Dictionary = receipt_value
		if runtime_receipt_sample.is_empty():
			runtime_receipt_sample = _sample(runtime_receipt)
		if not runtime_receipt.get("execution_reference", {}).get("evidence", []).is_empty():
			receipts_with_execution_evidence += 1
	var output := {
		"decisions": decisions,
		"events": world.event_history.duplicate(true),
		"authority": authority,
		"ball_owner": world.ball.owner_id,
		"ball_state": world.ball.state,
		"ball_snapshot": world.ball.snapshot(),
		"possession_history": world.possession_history.duplicate(true),
		"last_outcome": world.last_outcome.duplicate(true),
		"rng_count": world.random_draw_count,
		"receipt_count": world.execution_receipts.receipts.size(),
		"receipt_lifecycle_counts": receipt_lifecycle_counts,
		"receipts_with_execution_evidence": receipts_with_execution_evidence,
		"sample_runtime_receipt": runtime_receipt_sample,
	}
	world.free()
	return output


func _create(read: String, suffix: String, mapped: String, complete_metadata: bool = true) -> String:
	var contract := _contract(read, suffix)
	var metadata := _metadata(suffix) if complete_metadata else {
		"decision_id": "decision:%s" % suffix,
		"decision_id_source": "fixture decision identity",
	}
	if not complete_metadata:
		contract.context.erase("possession_id")
	return registry.create_root(contract, mapped, metadata)


func _contract(read: String, suffix: String) -> Dictionary:
	var read_class := String(RegistryScript.READ_CLASSES[read])
	var mapped := String(RegistryScript.LEGACY_MAPPINGS[read])
	var candidate := {
		"read": read,
		"class": read_class,
		"legal": true,
		"utility": 1.25,
		"utility_components": {
			"legacy_base": 1.25,
			"shot_quality": 0.0,
			"advantage": 0.0,
			"clock": 0.0,
			"coaching": 0.0,
			"continuation_policy": 0.0,
			"total": 1.25,
		},
		"reason_codes": ["FIXTURE_SELECTED"],
		"legacy_decision": mapped,
		"legality_reason": "deterministic validator fixture",
		"target_player_id": "player:receiver" if read in ["HIT_ROLLER", "KICK_OUT"] else "",
		"target_location": [0.78, 0.28],
	}
	return {
		"contract_version": DecisionScript.READ_REACT_CONTRACT_VERSION,
		"decision_id": "decision:%s" % suffix,
		"decision_context_id": "context:%s" % suffix,
		"context": {
			"decision_id": "decision:%s" % suffix,
			"decision_id_source": "fixture decision identity",
			"decision_id_source_fields": ["test_case_suffix"],
			"decision_context_id": "context:%s" % suffix,
			"decision_tick": 77,
			"possession_id": "possession:%s" % suffix,
			"action_number": 2,
			"handler_id": "player:handler",
			"offensive_team": "CHF",
			"clock_phase": "EARLY",
			"handler_position": [0.22, 0.50],
			"coaching": {"offensive_philosophy": "balanced"},
		},
		"selected_read": read,
		"selected_class": read_class,
		"legacy_decision": mapped,
		"selected_utility": 1.25,
		"reason_codes": ["FIXTURE_SELECTED"],
		"continuation_policy": "OPTIONAL",
		"advantage": {"level": "GOOD", "score": 1.1},
		"candidates": [candidate],
	}


func _metadata(suffix: String) -> Dictionary:
	return {
		"decision_id": "decision:%s" % suffix,
		"decision_id_source": "fixture decision identity",
		"decision_id_source_fields": ["test_case_suffix"],
		"game_seed": 8660202,
		"possession_id": "possession:%s" % suffix,
		"decision_tick": 77,
		"action_number": 2,
		"team_action_id": "team-action:%s" % suffix,
		"action_id": "action:%s" % suffix,
		"action_phase_generation": 3,
		"handler_id": "player:handler",
		"handler_team_id": "CHF",
	}


func _event(
	receipt_id: String, event_type: String, next_state: String,
	provenance: String, source_event_id: String
) -> Dictionary:
	var receipt := registry.get_receipt(receipt_id)
	return {
		"receipt_id": receipt_id,
		"decision_id": String(receipt.get("decision_reference", {}).get("decision_id", "")),
		"event_type": event_type,
		"next_state": next_state,
		"source_system": "phase8e6r2 fixture event source",
		"source_event_id": source_event_id,
		"related_action_id": receipt.get("identity", {}).get("action_id", {}).get("value"),
		"tick": 100 + receipt.child_events.size(),
		"ordering_marker": receipt.child_events.size(),
		"reason": event_type,
		"provenance": provenance,
		"evidence": {"fixture": true},
	}


func _emit(
	receipt_id: String, event_type: String, next_state: String,
	provenance: String, source_event_id: String
) -> String:
	return _emit_to(registry, receipt_id, event_type, next_state, provenance, source_event_id)


func _emit_to(
	target_registry, receipt_id: String, event_type: String, next_state: String,
	provenance: String, source_event_id: String
) -> String:
	var receipt: Dictionary = target_registry.get_receipt(receipt_id)
	var event := {
		"receipt_id": receipt_id,
		"decision_id": receipt.get("decision_reference", {}).get("decision_id", ""),
		"event_type": event_type,
		"next_state": next_state,
		"source_system": "phase8e6r2 fixture event source",
		"source_event_id": source_event_id,
		"related_action_id": receipt.get("identity", {}).get("action_id", {}).get("value"),
		"tick": 100 + receipt.child_events.size(),
		"ordering_marker": receipt.child_events.size(),
		"reason": event_type,
		"provenance": provenance,
		"evidence": {"fixture": true},
	}
	return target_registry.observe(receipt_id, event)


func _sample(receipt: Dictionary) -> Dictionary:
	var result := receipt.duplicate(true)
	result.erase("_event_keys")
	return result


func _contains_receipt_marker(events: Array) -> bool:
	for event in events:
		if not event is Dictionary:
			continue
		if event.has("receipt_id") or event.has("execution_receipt_id"):
			return true
		var context: Dictionary = event.get("context", {}) if event.get("context", {}) is Dictionary else {}
		if context.has("receipt_id") or context.has("execution_receipt_id"):
			return true
	return false


func _record(label: String, passed: bool) -> void:
	if passed:
		checks.append(label)
	else:
		failures.append(label)

