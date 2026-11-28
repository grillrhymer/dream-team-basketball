class_name PFAFranchise
extends RefCounted

var code: String = ""
var city: String = ""
var name: String = ""
var division: String = ""
var colors: Array[String] = []
var arena: String = ""
var logo: String = ""
var logo_small: String = ""
var court: String = ""
var arena_art: String = ""
var replaced_nba_codes: Array[String] = []


func identity_name() -> String:
	return ("%s %s" % [city, name]).strip_edges()
