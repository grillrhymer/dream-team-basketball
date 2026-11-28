class_name SimulationContext
extends RefCounted

var game: GameState
var box_score
var offense: TeamGameState
var defense: TeamGameState
var offense_profiles: Dictionary = {}
var defense_profiles: Dictionary = {}


func offensive_profiles() -> Array[Dictionary]:
	return _active_profiles(offense, offense_profiles)


func defensive_profiles() -> Array[Dictionary]:
	return _active_profiles(defense, defense_profiles)


func _active_profiles(team: TeamGameState, profiles: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if team == null:
		return result
	for player_id in team.active_player_ids:
		if profiles.has(player_id):
			result.append(profiles[player_id])
	return result


func margin_for_offense() -> int:
	return offense.score - defense.score
