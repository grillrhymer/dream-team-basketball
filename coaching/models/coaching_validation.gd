class_name CoachingValidation
extends RefCounted

var valid: bool = true
var issues: Array[String] = []


func add_issue(issue: String) -> void:
	valid = false
	if not issue in issues:
		issues.append(issue)
