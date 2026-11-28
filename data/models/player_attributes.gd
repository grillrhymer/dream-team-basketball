class_name PlayerAttributes
extends RefCounted

var source_key: String = ""
var values: Dictionary = {}


func _init(p_source_key: String = "", p_values: Dictionary = {}) -> void:
	source_key = p_source_key
	values = p_values


func get_attribute(key: String, fallback: int = -1) -> int:
	if values.has(key):
		return int(values[key])
	return fallback
