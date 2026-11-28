class_name PlayerIdentity
extends RefCounted

var stable_id: String = ""
var name: String = ""
var coarse_position: String = ""


func _init(p_stable_id: String = "", p_name: String = "", p_coarse_position: String = "") -> void:
	stable_id = p_stable_id
	name = p_name
	coarse_position = p_coarse_position
