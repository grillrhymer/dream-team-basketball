class_name RuleTransitionResult
extends RefCounted

var accepted: bool = false
var reason: String = ""
var state_changes: Dictionary = {}
var required_next_action: String = ""
var consequence: Dictionary = {}


func accept(p_reason: String = "", p_changes: Dictionary = {}, p_next: String = "", p_consequence: Dictionary = {}) -> RuleTransitionResult:
	accepted = true
	reason = p_reason
	state_changes = p_changes
	required_next_action = p_next
	consequence = p_consequence
	return self


func reject(p_reason: String) -> RuleTransitionResult:
	accepted = false
	reason = p_reason
	state_changes = {}
	required_next_action = ""
	consequence = {}
	return self
