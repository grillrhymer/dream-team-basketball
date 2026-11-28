class_name PlayerRating
extends RefCounted

var source_key: String = ""
var overall: int = -1
var available: bool = false


func _init(p_source_key: String = "", p_overall: int = -1) -> void:
	source_key = p_source_key
	overall = p_overall
	available = p_overall >= 0
