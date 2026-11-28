class_name DraftRoster
extends RefCounted

var owner_team_code: String = ""
var pfa_team_code: String = ""
var nba_team_code: String = ""
var entries: Array = []


func size() -> int:
	return entries.size()


func get_entry_for_slot(slot: String):
	for entry in entries:
		if entry.assigned_slot == slot:
			return entry
	return null


func player_ids() -> Array[String]:
	var result: Array[String] = []
	for entry in entries:
		if not entry.player_id in result:
			result.append(entry.player_id)
	return result
