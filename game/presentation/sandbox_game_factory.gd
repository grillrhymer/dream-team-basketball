extends RefCounted

const DraftServiceScript = preload("res://data/draft_roster_service.gd")
const CoachingServiceScript = preload("res://coaching/coaching_service.gd")
const RulesConfigScript = preload("res://game/models/rules_config.gd")
const SimulationScript = preload("res://game/basketball_simulation.gd")

const ROSTER_SEED := 20261122
const GAME_SEED := 80123


static func build_inputs(repository) -> Dictionary:
	var draft = DraftServiceScript.new()
	draft.set_repository(repository)
	var team_codes: Array[String] = []
	for code in (repository.seasons.get(2026, {}) as Dictionary).keys():
		team_codes.append(String(code))
	team_codes.sort()
	var rosters = draft.run_season_draft(team_codes, ROSTER_SEED)
	if rosters.size() < 2:
		return {"error": "The deterministic season draft did not produce two teams."}
	var home_roster = rosters[0]
	var away_roster = rosters[1]
	var coaching = CoachingServiceScript.new()
	coaching.set_repository(repository)
	var home_coaching = coaching.initialize_team_coaching(
		home_roster.pfa_team_code, home_roster.pfa_team_code
	)
	var away_coaching = coaching.initialize_team_coaching(
		away_roster.pfa_team_code, away_roster.pfa_team_code
	)
	coaching.set_preferred_rotation(home_coaching, home_roster)
	coaching.set_preferred_rotation(away_coaching, away_roster)
	return {
		"home_roster": home_roster,
		"away_roster": away_roster,
		"home_coaching": home_coaching,
		"away_coaching": away_coaching,
	}


static func generate_game(repository, game_seed: int = GAME_SEED) -> Dictionary:
	var inputs = build_inputs(repository)
	if inputs.has("error"):
		return inputs
	var simulation = SimulationScript.new()
	simulation.set_repository(repository)
	var initialized = simulation.initialize_game(
		inputs.home_roster,
		inputs.away_roster,
		inputs.home_coaching,
		inputs.away_coaching,
		game_seed,
		RulesConfigScript.short_game(8.0)
	)
	if not initialized.accepted:
		return {"error": "Game initialization failed: " + str(initialized.issues)}
	var result = simulation.simulate_to_completion()
	if not result.completed or not result.accepted:
		return {"error": "The deterministic validation game failed: " + result.error}
	return {
		"simulation": simulation,
		"result": result,
		"inputs": inputs,
	}


static func build_player_metadata(repository, inputs: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for roster in [inputs.home_roster, inputs.away_roster]:
		for entry in roster.entries:
			result[entry.player_id] = {
				"player_id": entry.player_id,
				"team_code": roster.pfa_team_code,
				"name": entry.player_name,
				"slot": entry.assigned_slot,
				"jersey_number": repository.get_jersey_number(entry.stint_key),
				"historical_position": entry.historical_position,
				"season": entry.season,
				"nba_team_code": entry.nba_team_code,
			}
	return result


static func build_team_colors(repository, inputs: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for roster in [inputs.home_roster, inputs.away_roster]:
		var franchise = repository.get_pfa_franchise(roster.pfa_team_code)
		var color = "#2f7bff" if roster == inputs.home_roster else "#e03232"
		if franchise != null and not franchise.colors.is_empty():
			color = franchise.colors[0]
		result[roster.pfa_team_code] = color
	return result


static func build_coaching_by_team(inputs: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for pair in [
		[inputs.home_roster, inputs.home_coaching],
		[inputs.away_roster, inputs.away_coaching],
	]:
		var roster = pair[0]
		var coaching = pair[1]
		if not roster.owner_team_code.is_empty():
			result[roster.owner_team_code] = coaching
		if not roster.pfa_team_code.is_empty():
			result[roster.pfa_team_code] = coaching
	return result
