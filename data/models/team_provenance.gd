class_name TeamProvenance
extends RefCounted

var nba_code: String = ""
var city: String = ""
var name: String = ""
var color: String = ""


func _init(p_code: String = "", p_city: String = "", p_name: String = "", p_color: String = "") -> void:
	nba_code = p_code
	city = p_city
	name = p_name
	color = p_color
