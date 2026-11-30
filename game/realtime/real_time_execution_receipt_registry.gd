class_name RealTimeExecutionReceiptRegistry
extends RefCounted

const CONTRACT_VERSION := "8E.6R.2-execution-receipts"
const SCHEMA_VERSION := "1.1"
const SEMANTIC_CONTRACT_VERSION := "8E.6R.3-live-semantics"
const READ_CLASSES := {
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
const LEGACY_MAPPINGS := {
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
const TERMINAL_STATES := [
	"COMPLETED", "REJECTED", "FAILED", "SUPERSEDED", "CANCELED", "UNRESOLVED",
]
const LEGAL_TRANSITIONS := {
	"CREATED": ["MAPPED", "UNRESOLVED"],
	"MAPPED": ["DISPATCH_OBSERVED", "REJECTED", "SUPERSEDED", "CANCELED", "UNRESOLVED"],
	"DISPATCH_OBSERVED": ["ACCEPTED", "REJECTED", "SUPERSEDED", "CANCELED", "UNRESOLVED"],
	"ACCEPTED": ["ACTIVE", "COMPLETED", "FAILED", "SUPERSEDED", "CANCELED", "UNRESOLVED"],
	"ACTIVE": ["COMPLETED", "FAILED", "SUPERSEDED", "CANCELED", "UNRESOLVED"],
}

var receipts: Dictionary = {}
var _decision_receipts: Dictionary = {}
var _event_keys: Dictionary = {}
var diagnostics: Array[Dictionary] = []
var duplicate_event_count := 0
var contradictory_event_count := 0
var cross_receipt_attribution_errors := 0
var rejected_transition_count := 0


func create_root(contract: Dictionary, returned_legacy_decision: String, metadata: Dictionary = {}) -> String:
	var context: Dictionary = contract.get("context", {}).duplicate(true)
	var decision_id := String(contract.get("decision_id", context.get("decision_id", "")))
	var decision_id_source := String(metadata.get(
		"decision_id_source", context.get("decision_id_source", "unavailable")
	))
	var decision_id_source_fields: Array = metadata.get(
		"decision_id_source_fields", context.get("decision_id_source_fields", [])
	)
	if decision_id.is_empty():
		decision_id = "decision:" + _sha256(JSON.stringify([
			metadata.get("game_seed"), metadata.get("possession_id"),
			metadata.get("action_id"), metadata.get("action_phase_generation"),
			metadata.get("decision_tick"),
			metadata.get("handler_id"),
		]))
		decision_id_source = "deterministic_receipt_identity"
		decision_id_source_fields = [
			"game_seed", "possession_id", "action_id", "action_phase_generation",
			"decision_tick", "handler_id",
		]
	var action_id_value = metadata.get("action_id")
	var tick_value = metadata.get("decision_tick", context.get("decision_tick"))
	var receipt_id := "receipt:" + _sha256(JSON.stringify([
		decision_id, action_id_value, tick_value,
	]))
	if _decision_receipts.has(decision_id):
		var existing_id := String(_decision_receipts[decision_id])
		var existing: Dictionary = receipts[existing_id]
		if String(existing.get("receipt_id", "")) == receipt_id:
			return existing_id
		_diagnostic(existing, "DUPLICATE_ROOT_IDENTITY", {
			"decision_id": decision_id,
			"conflicting_receipt_id": receipt_id,
			"provenance": "DERIVED",
		})
		return existing_id

	var read := String(contract.get("selected_read", ""))
	var selected_candidate: Dictionary = {}
	var candidates: Array = contract.get("candidates", [])
	for candidate_value in candidates:
		if candidate_value is Dictionary and String(candidate_value.get("read", "")) == read:
			selected_candidate = candidate_value.duplicate(true)
			break
	var mapped_legacy := String(selected_candidate.get(
		"legacy_decision",
		contract.get("legacy_decision", LEGACY_MAPPINGS.get(read, ""))
	))
	var map_expected := String(LEGACY_MAPPINGS.get(read, ""))
	var map_consistent := not read.is_empty() and not mapped_legacy.is_empty() \
		and mapped_legacy == map_expected and returned_legacy_decision == map_expected
	var selected_rank := -1
	for index in range(candidates.size()):
		if candidates[index] is Dictionary and String(candidates[index].get("read", "")) == read:
			selected_rank = 1
			break
	var identity := {
		"contract_version": _field(
			String(contract.get("contract_version", "")), "OBSERVED", "R.1 decision contract"
		),
		"schema_version": SCHEMA_VERSION,
		"decision_id": _field(decision_id, "DERIVED", decision_id_source, decision_id_source_fields),
		"receipt_id": _field(
			receipt_id, "DERIVED", "sha256(decision_id, action_id, decision_tick)",
			["decision_id", "action_id", "decision_tick"]
		),
		"possession_id": _field(
			metadata.get("possession_id", context.get("possession_id")),
			"AUTHORITATIVE" if metadata.has("possession_id") else (
				"OBSERVED" if context.has("possession_id") else "UNAVAILABLE"
			),
			"RealTimeCourtWorld" if metadata.has("possession_id") else (
				"R.1 decision context" if context.has("possession_id") else ""
			)
		),
		"action_id": _field(
			action_id_value, "AUTHORITATIVE" if not _is_unavailable(action_id_value) else "UNAVAILABLE",
			"RealTimeCourtWorld active action" if not _is_unavailable(action_id_value) else ""
		),
		"action_phase_generation": _field(
			metadata.get("action_phase_generation"),
			"AUTHORITATIVE" if metadata.has("action_phase_generation") else "UNAVAILABLE",
			"RealTimeCourtWorld active action" if metadata.has("action_phase_generation") else ""
		),
		"game_seed": _field(
			metadata.get("game_seed"),
			"AUTHORITATIVE" if metadata.has("game_seed") else "UNAVAILABLE",
			"RealTimeCourtWorld" if metadata.has("game_seed") else ""
		),
		"team_action_id": _field(
			metadata.get("team_action_id", context.get("team_action_id")),
			"AUTHORITATIVE" if metadata.has("team_action_id") else "OBSERVED",
			"RealTimeCourtWorld" if metadata.has("team_action_id") else "R.1 decision context"
		),
		"sequence_id": _field(metadata.get("sequence_id"), "UNAVAILABLE", ""),
		"handler_id": _field(
			metadata.get("handler_id", context.get("handler_id")),
			"AUTHORITATIVE" if metadata.has("handler_id") else "OBSERVED",
			"RealTimeCourtWorld" if metadata.has("handler_id") else "R.1 decision context"
		),
		"handler_team_id": _field(
			metadata.get("handler_team_id", context.get("offensive_team")),
			"AUTHORITATIVE" if metadata.has("handler_team_id") else "OBSERVED",
			"RealTimeCourtWorld" if metadata.has("handler_team_id") else "R.1 decision context"
		),
		"decision_tick": _field(
			tick_value, "AUTHORITATIVE" if metadata.has("decision_tick") else "OBSERVED",
			"RealTimeCourtWorld" if metadata.has("decision_tick") else "R.1 decision context"
		),
		"action_number": _field(
			metadata.get("action_number", context.get("action_number")),
			"AUTHORITATIVE" if metadata.has("action_number") else "OBSERVED",
			"RealTimeCourtWorld" if metadata.has("action_number") else "R.1 decision context"
		),
		"clock_phase": _field(contract.get("context", {}).get("clock_phase"), "OBSERVED", "R.1 decision context"),
		"selected_read": _field(read, "OBSERVED", "R.1 decision contract"),
		"selected_read_class": _field(
			String(contract.get("selected_class", "")), "OBSERVED", "R.1 decision contract"
		),
	}
	var receipt := {
		"contract_version": CONTRACT_VERSION,
		"schema_version": SCHEMA_VERSION,
		"receipt_id": receipt_id,
		"identity": identity,
		"lifecycle_state": "CREATED",
		"creation_state": "CREATED",
		"last_known_lifecycle_state": "CREATED",
		"decision_reference": {
			"provenance": "OBSERVED",
			"source": "R.1 decision contract",
			"contract_version": String(contract.get("contract_version", "")),
			"decision_id": decision_id,
			"decision_context": context,
			"selected_read": read,
			"selected_read_class": String(contract.get("selected_class", "")),
			"selected_candidate_rank": selected_rank,
			"selected_utility": selected_candidate.get("utility", contract.get("selected_utility")),
			"selected_utility_total": selected_candidate.get("utility_components", {}).get(
				"total", selected_candidate.get("utility", contract.get("selected_utility"))
			),
			"utility_components": selected_candidate.get("utility_components", {}).duplicate(true),
			"selection_reasons": contract.get("reason_codes", []).duplicate(true),
			"tie_break": contract.get("tie_break", {}).duplicate(true),
			"continuation_policy": String(contract.get("continuation_policy", "")),
			"advantage": contract.get("advantage", {}).duplicate(true),
			"candidate_legal": bool(selected_candidate.get("legal", false)),
			"candidate_legality_reason": String(selected_candidate.get("legality_reason", "")),
			"mapped_legacy_decision": mapped_legacy,
			"mapping_expected": map_expected,
			"mapping_consistent": map_consistent,
		},
		"legacy_dispatch_reference": {
			"provenance": "OBSERVED",
			"source": "R.1 mapping and RealTimeCourtWorld decision dispatch",
			"mapped_legacy_decision": mapped_legacy,
			"returned_legacy_decision": returned_legacy_decision,
			"mapped_target": _field(selected_candidate.get("target_player_id"), "OBSERVED", "R.1 candidate"),
			"mapped_location": _field(
				selected_candidate.get("target_location"),
				"OBSERVED" if not _is_unavailable(selected_candidate.get("target_location")) else "UNAVAILABLE",
				"R.1 candidate" if not _is_unavailable(selected_candidate.get("target_location")) else ""
			),
			"mapped_action_type": _field(selected_candidate.get("class"), "OBSERVED", "R.1 candidate"),
			"dispatch_observed": false,
			"dispatch_tick": _field(null, "UNAVAILABLE", ""),
			"dispatch_id": _field(null, "UNAVAILABLE", ""),
			"mapping_source": "R.1 candidate legacy_decision and documented read mapping",
		},
		"execution_reference": {
			"provenance": "AUTHORITATIVE when populated; otherwise field-level provenance applies",
			"execution_action_type": _field(null, "UNAVAILABLE", ""),
			"execution_action_types": [],
			"authoritative_executor": _field(null, "UNAVAILABLE", ""),
			"initiator": _field(null, "UNAVAILABLE", ""),
			"target_or_receiver": _field(selected_candidate.get("target_player_id"), "OBSERVED", "R.1 candidate"),
			"team": _field(metadata.get("handler_team_id"), "AUTHORITATIVE" if metadata.has("handler_team_id") else "UNAVAILABLE", "RealTimeCourtWorld" if metadata.has("handler_team_id") else ""),
			"ball_owner_at_acceptance": _field(null, "UNAVAILABLE", ""),
			"start_position": _field(null, "UNAVAILABLE", ""),
			"target_position": _field(null, "UNAVAILABLE", ""),
			"start_tick": _field(null, "UNAVAILABLE", ""),
			"execution_event_id": _field(null, "UNAVAILABLE", ""),
			"pass_id": _field(null, "UNAVAILABLE", ""),
			"shot_id": _field(null, "UNAVAILABLE", ""),
			"drive_or_action_id": _field(action_id_value, "AUTHORITATIVE" if not _is_unavailable(action_id_value) else "UNAVAILABLE", "RealTimeCourtWorld active action" if not _is_unavailable(action_id_value) else ""),
			"possession_id": identity.possession_id.duplicate(true),
			"originating_decision_id": _field(
				decision_id, "DERIVED", decision_id_source, decision_id_source_fields
			),
			"acceptance_evidence": _field(null, "UNAVAILABLE", ""),
			"evidence": [],
		},
		"terminal_observation": {
			"provenance": "AUTHORITATIVE when populated; otherwise field-level provenance applies",
			"terminal_state": _field(null, "UNAVAILABLE", ""),
			"terminal_event_type": _field(null, "UNAVAILABLE", ""),
			"terminal_tick": _field(null, "UNAVAILABLE", ""),
			"terminal_position": _field(null, "UNAVAILABLE", ""),
			"resulting_ball_owner": _field(null, "UNAVAILABLE", ""),
			"resulting_possession_team": _field(null, "UNAVAILABLE", ""),
			"score_delta": _field(null, "UNAVAILABLE", ""),
			"turnover_attribution": _field(null, "UNAVAILABLE", ""),
			"shot_outcome": _field(null, "UNAVAILABLE", ""),
			"pass_outcome": _field(null, "UNAVAILABLE", ""),
			"failure_or_rejection_reason": _field(null, "UNAVAILABLE", ""),
			"superseding_action_id": _field(null, "UNAVAILABLE", ""),
			"terminal_evidence_source": _field(null, "UNAVAILABLE", ""),
			"evidence": {},
		},
		"semantic_result": {
			"contract_version": SEMANTIC_CONTRACT_VERSION,
			"semantic_status": "UNRESOLVED",
			"semantic_endpoint": "",
			"semantic_class_expected": String(contract.get("selected_class", "")),
			"semantic_class_observed": "",
			"semantic_match": null,
			"execution_matched": null,
			"basketball_success": null,
			"continuation_observed": false,
			"new_decision_boundary_observed": false,
			"terminal_attempt_observed": false,
			"possession_survived": false,
			"possession_ended": false,
			"semantic_failure_reason": "",
			"transfer_failure_state": "",
			"shot_origin_decision_id": null,
			"shot_parent_read": "",
			"shot_action_number": null,
			"shot_after_transfer": false,
			"shot_after_attack": false,
			"shot_after_reset": false,
			"shot_after_offensive_rebound": false,
			"creation_source": "",
			"parent_creation_source": "",
			"branch": {},
			"evidence": [],
		},
		"relationships": {
			"provenance": "OBSERVED only with explicit source linkage",
			"originating_decision_id": _field(
				decision_id, "DERIVED", decision_id_source, decision_id_source_fields
			),
			"parent_receipt_id": _field(null, "UNAVAILABLE", ""),
			"successor_receipt_id": _field(null, "UNAVAILABLE", ""),
			"superseding_receipt_id": _field(null, "UNAVAILABLE", ""),
			"resulting_decision_id": _field(null, "UNAVAILABLE", ""),
			"originating_action_id": _field(action_id_value, "AUTHORITATIVE" if not _is_unavailable(action_id_value) else "UNAVAILABLE", "RealTimeCourtWorld active action" if not _is_unavailable(action_id_value) else ""),
			"resulting_action_id": _field(null, "UNAVAILABLE", ""),
		},
		"child_events": [],
		"diagnostics": [],
		"_event_keys": {},
	}
	receipts[receipt_id] = receipt
	_decision_receipts[decision_id] = receipt_id
	if not map_consistent:
		_diagnostic(receipt, "LEGACY_MAPPING_MISMATCH", {
			"selected_read": read,
			"mapped_legacy_decision": mapped_legacy,
			"expected_legacy_decision": map_expected,
			"returned_legacy_decision": returned_legacy_decision,
			"provenance": "OBSERVED",
		})
	_append_lifecycle_event(receipt, "MAPPED", "MAPPING_RECORDED", {
		"source_system": "RealTimeExecutionReceiptRegistry",
		"source_event_id": null,
		"tick": tick_value,
		"reason": "R.1 selected read mapped through the documented legacy mapping.",
		"provenance": "OBSERVED",
		"evidence": {"mapped_legacy_decision": mapped_legacy, "returned_legacy_decision": returned_legacy_decision},
	})
	return receipt_id


func observe(receipt_id: String, event: Dictionary) -> String:
	if not receipts.has(receipt_id):
		cross_receipt_attribution_errors += 1
		diagnostics.append({
			"code": "UNKNOWN_RECEIPT", "receipt_id": receipt_id,
			"event_type": String(event.get("event_type", "")),
		})
		return "Unknown receipt ID: " + receipt_id
	var receipt: Dictionary = receipts[receipt_id]
	var event_type := String(event.get("event_type", ""))
	var claim_error := _claim_event(receipt_id, receipt, event)
	if not claim_error.is_empty():
		return claim_error
	var event_id = event.get("source_event_id")
	var next_state := String(event.get("next_state", ""))
	if next_state.is_empty():
		_diagnostic(receipt, "UNCLASSIFIED_EVENT", event)
		return "Event has no lifecycle classification."
	var current := String(receipt.get("lifecycle_state", ""))
	if current in TERMINAL_STATES:
		contradictory_event_count += 1
		_diagnostic(receipt, "EVIDENCE_AFTER_TERMINAL", event)
		_append_child(receipt, {
			"event_type": "CONTRADICTION_DIAGNOSTIC",
			"previous_state": current,
			"resulting_state": current,
			"tick": event.get("tick"),
			"source_system": event.get("source_system", "UNAVAILABLE"),
			"source_event_id": event_id,
			"reason": "Terminal receipt is immutable; later evidence conflicts or arrives after closure.",
			"provenance": String(event.get("provenance", "UNAVAILABLE")),
			"evidence": event.duplicate(true),
		})
		return "Receipt is terminal; contradictory evidence preserved as diagnostic."
	if next_state not in LEGAL_TRANSITIONS.get(current, []):
		rejected_transition_count += 1
		_diagnostic(receipt, "ILLEGAL_TRANSITION", {
			"event": event.duplicate(true),
			"current_state": current,
			"requested_state": next_state,
		})
		return "Illegal receipt lifecycle transition: %s -> %s" % [current, next_state]
	if next_state in ["ACCEPTED", "ACTIVE", "COMPLETED", "FAILED", "REJECTED", "SUPERSEDED", "CANCELED"] \
	and String(event.get("provenance", "")) != "AUTHORITATIVE":
		rejected_transition_count += 1
		_diagnostic(receipt, "NON_AUTHORITATIVE_LIFECYCLE_EVIDENCE", event)
		return "Lifecycle transition requires authoritative evidence."
	_append_lifecycle_event(receipt, next_state, event_type, event)
	if next_state == "DISPATCH_OBSERVED":
		receipt.legacy_dispatch_reference.dispatch_observed = true
		receipt.legacy_dispatch_reference.dispatch_tick = _field(
			event.get("tick"), "OBSERVED" if event.has("tick") else "UNAVAILABLE",
			String(event.get("source_system", ""))
		)
		receipt.legacy_dispatch_reference.dispatch_id = _field(
			event_id, "AUTHORITATIVE" if not _is_unavailable(event_id) else "UNAVAILABLE",
			String(event.get("source_system", ""))
		)
	if next_state in ["ACCEPTED", "ACTIVE"]:
		_capture_execution_evidence(receipt, event)
	if next_state in TERMINAL_STATES:
		_capture_terminal_evidence(receipt, next_state, event)
		_sync_semantic_lifecycle(receipt, next_state, event)
	return ""


func record_execution_detail(receipt_id: String, event: Dictionary) -> String:
	if not receipts.has(receipt_id):
		cross_receipt_attribution_errors += 1
		return "Unknown receipt ID: " + receipt_id
	var receipt: Dictionary = receipts[receipt_id]
	var current := String(receipt.get("lifecycle_state", ""))
	if current not in ["ACCEPTED", "ACTIVE"]:
		_diagnostic(receipt, "EXECUTION_DETAIL_OUTSIDE_ACTIVE_LIFECYCLE", {
			"current_state": current,
			"event": event.duplicate(true),
		})
		return "Execution detail requires an accepted or active receipt."
	if String(event.get("provenance", "")) != "AUTHORITATIVE":
		_diagnostic(receipt, "NON_AUTHORITATIVE_EXECUTION_DETAIL", event)
		return "Execution detail requires authoritative evidence."
	var event_type := String(event.get("event_type", ""))
	if event_type.is_empty():
		return "Execution detail requires an event type."
	var claim_error := _claim_event(receipt_id, receipt, event)
	if not claim_error.is_empty():
		return claim_error
	_append_child(receipt, {
		"event_type": event_type,
		"previous_state": current,
		"resulting_state": current,
		"tick": event.get("tick"),
		"ordering_marker": event.get("ordering_marker"),
		"source_system": event.get("source_system", "UNAVAILABLE"),
		"source_event_id": event.get("source_event_id"),
		"source_event_id_provenance": "AUTHORITATIVE" if not _is_unavailable(event.get("source_event_id")) else "UNAVAILABLE",
		"related_action_or_event_id": event.get("related_action_id", event.get("source_event_id")),
		"reason": event.get("reason", ""),
		"provenance": event.get("provenance", "UNAVAILABLE"),
		"evidence": event.get("evidence", {}).duplicate(true) if event.get("evidence", {}) is Dictionary else {},
	})
	_capture_execution_evidence(receipt, event, false)
	return ""
	

func close_observation(receipt_id: String, tick: Variant = null, reason: String = "Observation window closed.") -> String:
	if not receipts.has(receipt_id):
		return "Unknown receipt ID: " + receipt_id
	var receipt: Dictionary = receipts[receipt_id]
	if String(receipt.lifecycle_state) in TERMINAL_STATES:
		return ""
	return observe(receipt_id, {
		"receipt_id": receipt_id,
		"decision_id": receipt.decision_reference.decision_id,
		"event_type": "OBSERVATION_WINDOW_CLOSED",
		"next_state": "UNRESOLVED",
		"source_system": "RealTimeExecutionReceiptRegistry",
		"source_event_id": null,
		"tick": tick,
		"reason": reason,
		"provenance": "OBSERVED",
		"evidence": {"reason": reason},
	})


func set_relationship(receipt_id: String, relation: String, related_receipt_id: String, evidence: Dictionary) -> String:
	if not receipts.has(receipt_id) or not receipts.has(related_receipt_id):
		return "Relationship references an unknown receipt."
	if not evidence.has("source_system") or not evidence.has("source_event_id") \
	or not evidence.has("linkage"):
		return "Relationship requires explicit runtime linkage evidence."
	var relation_key: String = {
		"parent": "parent_receipt_id",
		"successor": "successor_receipt_id",
		"superseding": "superseding_receipt_id",
	}.get(relation, "")
	if relation_key.is_empty():
		return "Unsupported receipt relationship: " + relation
	var receipt: Dictionary = receipts[receipt_id]
	receipt.relationships[relation_key] = _field(
		related_receipt_id, "OBSERVED", String(evidence.source_system)
	)
	receipt.relationships[relation_key]["evidence"] = evidence.duplicate(true)
	return ""


func record_semantic_observation(receipt_id: String, observation: Dictionary) -> String:
	if not receipts.has(receipt_id):
		cross_receipt_attribution_errors += 1
		diagnostics.append({
			"code": "UNKNOWN_SEMANTIC_RECEIPT", "receipt_id": receipt_id,
			"event_type": String(observation.get("event_type", "")),
		})
		return "Unknown receipt ID: " + receipt_id
	var receipt: Dictionary = receipts[receipt_id]
	var event := observation.duplicate(true)
	var semantic_event_type := String(event.get("event_type", ""))
	if semantic_event_type.is_empty():
		return "Semantic observation requires an event type."
	event["event_type"] = "SEMANTIC_" + semantic_event_type
	event["receipt_id"] = receipt_id
	event["decision_id"] = String(receipt.decision_reference.get("decision_id", ""))
	event["source_system"] = String(event.get("source_system", "RealTimeCourtWorld"))
	event["provenance"] = String(event.get("provenance", "UNAVAILABLE"))
	var claim_error := _claim_event(receipt_id, receipt, event)
	if claim_error == "DUPLICATE":
		return "DUPLICATE"
	if not claim_error.is_empty():
		return claim_error
	var evidence := {
		"event_type": semantic_event_type,
		"source_system": event.source_system,
		"source_event_id": event.get("source_event_id"),
		"authoritative_source_event_id": event.get(
			"authoritative_source_event_id", event.get("source_event_id")
		),
		"event_sequence": event.get("ordering_marker", event.get("source_event_id")),
		"tick": event.get("tick"),
		"actor_id": event.get("actor_id"),
		"target_id": event.get("target_id"),
		"pass_id": event.get("pass_id"),
		"shot_id": event.get("shot_id"),
		"possession_id": event.get("possession_id"),
		"action_id": event.get("action_id"),
		"action_number": event.get("action_number"),
		"creation_source": event.get("creation_source", ""),
		"provenance": event.provenance,
		"evidence": event.get("evidence", {}).duplicate(true)
			if event.get("evidence", {}) is Dictionary else {},
	}
	_append_child(receipt, {
		"event_type": event.event_type,
		"previous_state": receipt.lifecycle_state,
		"resulting_state": receipt.lifecycle_state,
		"tick": event.get("tick"),
		"ordering_marker": event.get("ordering_marker"),
		"source_system": event.source_system,
		"source_event_id": event.get("source_event_id"),
		"source_event_id_provenance": String(event.get(
			"source_event_id_provenance",
			"AUTHORITATIVE" if not _is_unavailable(event.get("source_event_id")) else "UNAVAILABLE"
		)),
		"related_action_or_event_id": event.get("related_action_id", event.get("source_event_id")),
		"reason": event.get("reason", semantic_event_type),
		"provenance": event.provenance,
		"evidence": event.duplicate(true),
	})
	var semantic: Dictionary = receipt.semantic_result
	for field in [
		"semantic_status", "semantic_endpoint", "semantic_class_observed",
		"semantic_match", "execution_matched", "basketball_success",
		"continuation_observed", "new_decision_boundary_observed",
		"terminal_attempt_observed", "possession_survived", "possession_ended",
		"semantic_failure_reason", "transfer_failure_state",
		"shot_origin_decision_id", "shot_parent_read", "shot_action_number",
		"shot_after_transfer", "shot_after_attack", "shot_after_reset",
		"shot_after_offensive_rebound", "creation_source",
		"parent_creation_source", "branch",
	]:
		if event.has(field):
			var value = event[field]
			semantic[field] = value.duplicate(true) if value is Dictionary or value is Array else value
	semantic.evidence.append(evidence)
	return ""


func get_receipt(receipt_id: String) -> Dictionary:
	return receipts.get(receipt_id, {}).duplicate(true)


func all_receipts() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for receipt_id in receipts:
		result.append(receipts[receipt_id].duplicate(true))
	return result


func counts() -> Dictionary:
	var result := {
		"root_receipts": receipts.size(), "child_events": 0,
		"completed": 0, "rejected": 0, "failed": 0, "superseded": 0,
		"canceled": 0, "unresolved": 0, "active_or_nonterminal": 0,
		"duplicate_events": duplicate_event_count,
		"contradictory_events": contradictory_event_count,
		"cross_receipt_attribution_errors": cross_receipt_attribution_errors,
		"rejected_transitions": rejected_transition_count,
		"authoritative_ids": 0, "derived_ids": 0, "unavailable_ids": 0,
	}
	for receipt in receipts.values():
		result.child_events += receipt.child_events.size()
		var state := String(receipt.lifecycle_state).to_lower()
		if result.has(state):
			result[state] += 1
		else:
			result.active_or_nonterminal += 1
		for key in ["decision_id", "receipt_id", "game_seed", "possession_id", "action_id", "team_action_id", "sequence_id", "handler_id"]:
			var source := String(receipt.identity.get(key, {}).get("provenance", "UNAVAILABLE")).to_lower()
			if source == "authoritative":
				result.authoritative_ids += 1
			elif source == "derived":
				result.derived_ids += 1
			else:
				result.unavailable_ids += 1
	return result


func serialize_canonical(receipt_id: String) -> String:
	if not receipts.has(receipt_id):
		return ""
	var receipt: Dictionary = receipts[receipt_id].duplicate(true)
	receipt.erase("_event_keys")
	return JSON.stringify(receipt, "", true)


func _append_lifecycle_event(receipt: Dictionary, next_state: String, event_type: String, event: Dictionary) -> void:
	var previous_state := String(receipt.get("lifecycle_state", ""))
	receipt.lifecycle_state = next_state
	receipt.last_known_lifecycle_state = next_state
	if event.has("tick") and event.get("tick") != null:
		receipt.last_lifecycle_tick = event.get("tick")
	else:
		receipt.last_lifecycle_tick = null
	_append_child(receipt, {
		"receipt_id": receipt.receipt_id,
		"event_sequence_index": receipt.child_events.size(),
		"event_type": event_type,
		"previous_state": previous_state,
		"resulting_state": next_state,
		"tick": event.get("tick"),
		"ordering_marker": event.get("ordering_marker"),
		"source_system": event.get("source_system", "UNAVAILABLE"),
		"source_event_id": event.get("source_event_id"),
		"source_event_id_provenance": "AUTHORITATIVE" if not _is_unavailable(event.get("source_event_id")) else "UNAVAILABLE",
		"related_action_or_event_id": event.get("related_action_id", event.get("source_event_id")),
		"reason": event.get("reason", ""),
		"provenance": event.get("provenance", "UNAVAILABLE"),
		"evidence": event.get("evidence", {}).duplicate(true) if event.get("evidence", {}) is Dictionary else {},
	})


func _append_child(receipt: Dictionary, child: Dictionary) -> void:
	child["event_sequence_index"] = receipt.child_events.size()
	child["receipt_id"] = receipt.receipt_id
	receipt.child_events.append(child.duplicate(true))


func _claim_event(receipt_id: String, receipt: Dictionary, event: Dictionary) -> String:
	if String(event.get("receipt_id", "")) != receipt_id:
		cross_receipt_attribution_errors += 1
		_diagnostic(receipt, "CROSS_RECEIPT_ATTRIBUTION", event)
		return "Event receipt ID does not match target receipt."
	var event_decision := String(event.get("decision_id", ""))
	if not event_decision.is_empty() and event_decision != String(receipt.decision_reference.decision_id):
		cross_receipt_attribution_errors += 1
		_diagnostic(receipt, "DECISION_ID_MISMATCH", event)
		return "Event decision ID does not match receipt decision."
	var event_type := String(event.get("event_type", ""))
	var event_id = event.get("source_event_id")
	var key := _event_key(event, event_type, event_id)
	if _event_keys.has(key):
		var event_owner := String(_event_keys[key])
		if event_owner != receipt_id:
			cross_receipt_attribution_errors += 1
			_diagnostic(receipt, "EVENT_REUSED_ACROSS_RECEIPTS", {
				"source_event_key": key,
				"original_receipt_id": event_owner,
				"attempted_receipt_id": receipt_id,
				"event": event.duplicate(true),
			})
			return "Authoritative event is already attributed to another receipt."
		duplicate_event_count += 1
		return "DUPLICATE"
	_event_keys[key] = receipt_id
	receipt._event_keys[key] = true
	return ""


func _capture_execution_evidence(receipt: Dictionary, event: Dictionary, is_acceptance: bool = true) -> void:
	var execution: Dictionary = receipt.execution_reference
	var action_type := _field(
		event.get("execution_action_type", event.get("event_type")),
		"OBSERVED",
		String(event.get("source_system", ""))
	)
	if execution.execution_action_type.get("value") == null:
		execution.execution_action_type = action_type
	elif execution.execution_action_type.get("value") != action_type.get("value"):
		var action_types: Array = execution.get("execution_action_types", [])
		if not action_types.any(func(item): return item.get("value") == action_type.get("value")):
			action_types.append(action_type)
		execution.execution_action_types = action_types
	for pair in [
		["authoritative_executor", "authoritative_executor"],
		["initiator", "initiator_id"],
		["target_or_receiver", "target_id"],
		["team", "team_id"],
		["ball_owner_at_acceptance", "ball_owner_id"],
		["start_position", "start_position"],
		["target_position", "target_position"],
		["start_tick", "tick"],
		["execution_event_id", "source_event_id"],
		["pass_id", "pass_id"],
		["shot_id", "shot_id"],
		["drive_or_action_id", "related_action_id"],
	]:
		var destination := str(pair[0])
		var source_key := str(pair[1])
		if event.has(source_key) and event.get(source_key) != null:
			execution[destination] = _field(
				event[source_key], "AUTHORITATIVE", String(event.get("source_system", ""))
			)
	if is_acceptance and execution.acceptance_evidence.get("value") == null:
		execution.acceptance_evidence = _field(
			event.get("evidence", {}).duplicate(true) if event.get("evidence", {}) is Dictionary else {},
			String(event.get("provenance", "OBSERVED")), String(event.get("source_system", ""))
		)
	execution.evidence.append({
		"event_type": event.get("event_type"),
		"source_system": event.get("source_system"),
		"source_event_id": event.get("source_event_id"),
		"tick": event.get("tick"),
		"provenance": event.get("provenance"),
	})


func _capture_terminal_evidence(receipt: Dictionary, state: String, event: Dictionary) -> void:
	var terminal: Dictionary = receipt.terminal_observation
	terminal.terminal_state = _field(state, String(event.get("provenance", "UNAVAILABLE")), String(event.get("source_system", "")))
	terminal.terminal_event_type = _field(event.get("event_type"), String(event.get("provenance", "UNAVAILABLE")), String(event.get("source_system", "")))
	for pair in [
		["terminal_tick", "tick"], ["terminal_position", "terminal_position"],
		["resulting_ball_owner", "resulting_ball_owner"],
		["resulting_possession_team", "resulting_possession_team"],
		["score_delta", "score_delta"], ["turnover_attribution", "turnover_attribution"],
		["shot_outcome", "shot_outcome"], ["pass_outcome", "pass_outcome"],
		["failure_or_rejection_reason", "reason"],
		["superseding_action_id", "superseding_action_id"],
	]:
		var destination := str(pair[0])
		var source_key := str(pair[1])
		if event.has(source_key) and event.get(source_key) != null:
			terminal[destination] = _field(event[source_key], str(event.get("provenance", "OBSERVED")), str(event.get("source_system", "")))
	terminal.terminal_evidence_source = _field(
		event.get("source_system"), str(event.get("provenance", "UNAVAILABLE")),
		str(event.get("source_system", ""))
	)
	terminal.terminal_evidence_source.source_event_id = event.get("source_event_id")
	terminal.terminal_evidence_source.source_event_id_provenance = (
		"AUTHORITATIVE" if not _is_unavailable(event.get("source_event_id")) else "UNAVAILABLE"
	)
	terminal.evidence = event.get("evidence", {}).duplicate(true) if event.get("evidence", {}) is Dictionary else {}


func _sync_semantic_lifecycle(receipt: Dictionary, state: String, event: Dictionary) -> void:
	var semantic: Dictionary = receipt.semantic_result
	if state not in ["REJECTED", "FAILED", "CANCELED", "SUPERSEDED"]:
		return
	if not String(semantic.get("semantic_status", "UNRESOLVED")) in ["UNRESOLVED", "SUPERSEDED"]:
		return
	match state:
		"REJECTED":
			semantic.semantic_status = "REJECTED"
			semantic.semantic_match = false
			semantic.execution_matched = false
		"FAILED":
			semantic.semantic_status = "FAILED"
			semantic.semantic_match = false
			semantic.execution_matched = false
		"CANCELED":
			semantic.semantic_status = "CANCELED"
			semantic.semantic_match = false
			semantic.execution_matched = false
		"SUPERSEDED":
			semantic.semantic_status = "SUPERSEDED"
	if String(semantic.get("semantic_failure_reason", "")).is_empty():
		semantic.semantic_failure_reason = String(event.get("reason", ""))


func _event_key(event: Dictionary, event_type: String, event_id) -> String:
	var pass_id := String(event.get("pass_id", ""))
	var shot_id := String(event.get("shot_id", ""))
	if String(event.get("source_event_id_provenance", "")) == "DERIVED" \
	and not _is_unavailable(event_id):
		return "%s|%s|%s" % [
			String(event.get("source_system", "")), str(event_id), event_type,
		]
	if not pass_id.is_empty():
		return "%s|%s|pass:%s" % [String(event.get("source_system", "")), event_type, pass_id]
	if not shot_id.is_empty():
		return "%s|%s|shot:%s" % [String(event.get("source_system", "")), event_type, shot_id]
	if not _is_unavailable(event_id):
		return "%s|%s|%s" % [
			String(event.get("source_system", "")), str(event_id), event_type,
		]
	return "derived|%s|%s|%s|%s|%s" % [
		String(event.get("receipt_id", "")), event_type, str(event.get("tick", "")),
		str(event.get("ordering_marker", "")),
		str(event.get("related_action_id", "")),
	]


func _diagnostic(receipt: Dictionary, code: String, evidence: Dictionary) -> void:
	var record := {
		"code": code,
		"receipt_id": receipt.get("receipt_id"),
		"tick": evidence.get("tick"),
		"evidence": evidence.duplicate(true),
	}
	receipt.diagnostics.append(record.duplicate(true))
	diagnostics.append(record)


func _field(
	value: Variant, provenance: String, source: String, source_fields: Array = []
) -> Dictionary:
	if provenance == "UNAVAILABLE" or _is_unavailable(value):
		return {"value": null, "provenance": "UNAVAILABLE", "source": ""}
	var result := {"value": value.duplicate(true) if value is Dictionary or value is Array else value, "provenance": provenance, "source": source}
	if provenance == "DERIVED":
		result["derivation"] = {
			"name": source,
			"source_fields": source_fields.duplicate(),
			"version": "8E.6R.2-id-v1",
		}
	return result


func _is_unavailable(value: Variant) -> bool:
	return value == null or (value is String and value.is_empty())


func _sha256(value: String) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(value.to_utf8_buffer())
	return context.finish().hex_encode()
