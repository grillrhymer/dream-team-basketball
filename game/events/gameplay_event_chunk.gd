class_name GameplayEventChunk
extends RefCounted

var chunk_id: String = ""
var sequence: int = 0
var simulation_step_sequence: int = 0
var outcome_sequence: int = 0
var outcome_sequences: Array[int] = []
var outcome_kind: String = ""
var valid: bool = true
var error: String = ""
var state_before: Dictionary = {}
var state_after: Dictionary = {}
var accepted_rule_transitions: Array[Dictionary] = []
var events: Array[Dictionary] = []


func to_dictionary() -> Dictionary:
	return {
		"chunk_id": chunk_id,
		"sequence": sequence,
		"simulation_step_sequence": simulation_step_sequence,
		"outcome_sequence": outcome_sequence,
		"outcome_sequences": outcome_sequences.duplicate(),
		"outcome_kind": outcome_kind,
		"valid": valid,
		"error": error,
		"state_before": state_before.duplicate(true),
		"state_after": state_after.duplicate(true),
		"accepted_rule_transitions": accepted_rule_transitions.duplicate(true),
		"events": events.duplicate(true),
	}
