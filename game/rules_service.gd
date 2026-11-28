extends Node

const GameStateScript = preload("res://game/models/game_state.gd")
const TeamGameStateScript = preload("res://game/models/team_game_state.gd")
const RuleTransitionResultScript = preload("res://game/models/rule_transition_result.gd")
const RulesConfigScript = preload("res://game/models/rules_config.gd")

var repo = null


func set_repository(repo_node) -> void:
	repo = repo_node


func _ensure_repository() -> bool:
	if repo == null:
		repo = get_node_or_null("/root/BasketballDataRepository")
	return repo != null


func initialize_game(home_roster, away_roster, home_coaching, away_coaching, config = null) -> Dictionary:
	var issues: Array[String] = []
	if not _ensure_repository():
		issues.append("BasketballDataRepository is unavailable.")
	if home_roster == null or away_roster == null:
		issues.append("Both rosters are required.")
	else:
		if home_roster.pfa_team_code == away_roster.pfa_team_code:
			issues.append("The two teams must be distinct.")
		if home_roster.size() < 5:
			issues.append("Home roster is missing required entries.")
		if away_roster.size() < 5:
			issues.append("Away roster is missing required entries.")

	if config == null:
		config = RulesConfigScript.authentic()
	issues.append_array(config.validate_config())

	if not issues.is_empty():
		return {"game": null, "issues": issues}

	var home_team_code = home_roster.pfa_team_code if not home_roster.pfa_team_code.is_empty() else home_roster.owner_team_code
	var away_team_code = away_roster.pfa_team_code if not away_roster.pfa_team_code.is_empty() else away_roster.owner_team_code

	var home_validation = _validate_initial_team(home_roster, home_coaching, away_roster, home_team_code)
	var away_validation = _validate_initial_team(away_roster, away_coaching, home_roster, away_team_code)
	issues.append_array(home_validation)
	issues.append_array(away_validation)
	if not issues.is_empty():
		return {"game": null, "issues": issues}

	var game = GameStateScript.new()
	game.config = config
	game.phase = "pregame"
	game.period_index = 0
	game.overtime_number = 0
	game.game_clock_seconds = config.reg_period_minutes * 60.0
	game.shot_clock_seconds = config.shot_clock_seconds
	game.flow = game.Flow.PRE_GAME
	game.jump_ball_pending = false
	game.final = false

	game.home = _make_team_state(home_roster, home_coaching, home_team_code)
	game.away = _make_team_state(away_roster, away_coaching, away_team_code)

	return {"game": game, "issues": []}


func _validate_initial_team(roster, coaching, opponent_roster, team_code: String) -> Array[String]:
	var issues: Array[String] = []
	var starters: Array[String] = []
	var roster_ids: Dictionary = {}
	for entry in roster.entries:
		if entry == null or entry.player_id.is_empty():
			issues.append(team_code + " has an invalid roster entry.")
			continue
		if roster_ids.has(entry.player_id):
			issues.append(team_code + " contains duplicate player ID " + entry.player_id)
		roster_ids[entry.player_id] = true
		if entry.is_starter:
			starters.append(entry.player_id)
	if starters.size() != 5:
		issues.append(team_code + " must have exactly five starters.")

	if coaching != null:
		if not coaching.featured_player_id.is_empty() and not roster_ids.has(coaching.featured_player_id):
			issues.append(team_code + " featured player is not on the roster.")
		if not coaching.defensive_focus_player_id.is_empty():
			var opponent_ids: Dictionary = {}
			for entry in opponent_roster.entries:
				opponent_ids[entry.player_id] = true
			if not opponent_ids.has(coaching.defensive_focus_player_id):
				issues.append(team_code + " defensive focus is not on the opponent roster.")
	return issues


func _make_team_state(roster, coaching, team_code: String) -> TeamGameState:
	var state = TeamGameStateScript.new()
	state.team_code = team_code
	state.pfa_team_code = roster.pfa_team_code
	state.roster = roster
	state.coaching = coaching
	for entry in roster.entries:
		if entry.is_starter:
			state.active_player_ids.append(entry.player_id)
		else:
			state.available_bench_ids.append(entry.player_id)
		state.player_fouls[entry.player_id] = 0
	return state


func start_period(game: GameState) -> RuleTransitionResult:
	if game.final:
		return _reject("The game is already final.")
	if game.flow not in [game.Flow.PRE_GAME, game.Flow.PERIOD_START, game.Flow.HALFTIME, game.Flow.OVERTIME_START]:
		return _reject("A period can only start from a period-start or pregame state.")
	if game.phase == "pregame":
		game.phase = "regulation"
		game.period_index = 0
		game.game_clock_seconds = game.config.reg_period_minutes * 60.0
		game.shot_clock_seconds = minf(game.config.shot_clock_seconds, game.game_clock_seconds)
		game.flow = game.Flow.JUMP_BALL
		game.jump_ball_pending = true
		game.game_clock_running = false
		game.shot_clock_running = false
		game.stoppage_reason = "opening-tip"
		return _accept("Opening period initialized.", {"flow": "JUMP_BALL"}, "Provide opening jump-ball winner.")
	if game.phase == "overtime":
		game.flow = game.Flow.JUMP_BALL
		game.jump_ball_pending = true
		game.stoppage_reason = "period-tip"
		game.shot_clock_seconds = minf(game.config.shot_clock_seconds, game.game_clock_seconds)
		game.shot_clock_running = false
		game.game_clock_running = false
		return _accept("Overtime start initialized.", {"flow": "JUMP_BALL"}, "Provide overtime jump-ball winner.")
	var starter = game.quarter_starter_team_code
	if starter.is_empty() or game.team_state(starter) == null:
		return _reject("The next regulation period has no valid endline starter.")
	return begin_restart(game, starter, "quarter-start", "ENDLINE")


func submit_opening_jump(game: GameState, winner_team_code: String) -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot submit a jump ball after the game is final.")
	if game.phase != "regulation" or game.flow != game.Flow.JUMP_BALL or not game.jump_ball_pending:
		return _reject("No jump ball is pending.")
	if game.team_state(winner_team_code) == null:
		return _reject("Jump-ball winner is not one of the game teams.")
	game.jump_ball_pending = false
	game.possession_team_code = winner_team_code
	game.first_possession_team_code = winner_team_code
	game.opening_tip_winner_team_code = winner_team_code
	game.quarter_starter_team_code = winner_team_code
	game.alternating_possession_team_code = game.opponent_team_code(winner_team_code)
	game.flow = game.Flow.LIVE_BALL
	game.stoppage_reason = ""
	game.game_clock_running = true
	game.shot_clock_seconds = minf(game.config.shot_clock_seconds, game.game_clock_seconds)
	game.shot_clock_running = game.game_clock_seconds > 24.0
	return _accept("Jump-ball winner accepted.", {"possession": winner_team_code, "flow": "LIVE_BALL"})


func submit_overtime_jump(game: GameState, winner_team_code: String) -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot submit an overtime jump after the game is final.")
	if game.phase != "overtime" or game.flow != game.Flow.JUMP_BALL or not game.jump_ball_pending:
		return _reject("Overtime jump ball is only valid in overtime.")
	if game.team_state(winner_team_code) == null:
		return _reject("Jump-ball winner is not one of the game teams.")
	game.jump_ball_pending = false
	game.possession_team_code = winner_team_code
	game.quarter_starter_team_code = winner_team_code
	game.alternating_possession_team_code = game.opponent_team_code(winner_team_code)
	game.flow = game.Flow.LIVE_BALL
	game.stoppage_reason = ""
	game.game_clock_running = true
	game.shot_clock_seconds = minf(game.config.shot_clock_seconds, game.game_clock_seconds)
	game.shot_clock_running = game.game_clock_seconds > 24.0
	return _accept("Overtime jump-ball winner accepted.", {"possession": winner_team_code, "flow": "LIVE_BALL"})


func start_game_clock(game: GameState) -> RuleTransitionResult:
	if game.final:
		return _reject("The game clock cannot run after the game is final.")
	if game.flow != game.Flow.LIVE_BALL:
		return _reject("The game clock can run only with a live ball.")
	if game.possession_team_code.is_empty():
		return _reject("No possession team is assigned.")
	if game.game_clock_running:
		return _reject("The game clock is already running.")
	game.game_clock_running = true
	game.shot_clock_running = game.game_clock_seconds > 24.0
	return _accept("Game and shot clocks started.")


func stop_game_clock(game: GameState, reason: String = "controlled-stop") -> RuleTransitionResult:
	if game.final:
		return _reject("The final state has no active clock.")
	if game.flow != game.Flow.LIVE_BALL or not game.game_clock_running:
		return _reject("The game clock can stop only during live play.")
	game.game_clock_running = false
	game.shot_clock_running = false
	game.stoppage_reason = reason
	game.flow = game.Flow.DEAD_BALL
	return _accept("Clocks stopped.", {"reason": reason})


func advance_game_clock(
	game: GameState,
	seconds: float,
	shot_in_flight: bool = false
) -> RuleTransitionResult:
	if seconds < 0 or is_nan(seconds) or is_inf(seconds):
		return _reject("Clock advancement must be finite and non-negative.")
	if game.final:
		return _reject("Cannot advance the clock after the game is final.")
	if game.flow != game.Flow.LIVE_BALL:
		return _reject("The game clock can advance only during live play.")
	if not game.game_clock_running:
		return _reject("Game clock is stopped.")
	game.game_clock_seconds = max(0.0, game.game_clock_seconds - seconds)
	if game.shot_clock_running:
		if shot_in_flight and game.shot_clock_seconds <= seconds:
			game.shot_clock_seconds = 0.0
			game.shot_clock_running = false
		else:
			game.shot_clock_seconds = max(0.0, game.shot_clock_seconds - seconds)
	if game.game_clock_seconds <= 0:
		game.game_clock_running = false
		game.shot_clock_running = false
		if shot_in_flight:
			game.flow = game.Flow.LIVE_BALL
			game.stoppage_reason = "period-end-shot-in-flight"
			return _accept(
				"Period clock reached zero with a released shot in flight.",
				{"period_end_pending": true},
				"Resolve the released shot before completing the period."
			)
		game.flow = game.Flow.PERIOD_END
		game.stoppage_reason = "time-expired"
		return _accept("Clock reached zero.", {"period_end": true}, "Resolve period end.")
	if game.game_clock_seconds <= 24.0:
		game.shot_clock_running = false
	if game.shot_clock_running and game.shot_clock_seconds <= 0:
		game.game_clock_running = false
		game.shot_clock_running = false
		game.flow = game.Flow.DEAD_BALL
		game.stoppage_reason = "shot-clock-expiration"
		game.restart_reason = "shot-clock-violation"
		game.restart_spot_name = "SIDELINE_FT_EXT_UP"
		game.restart_team_code = game.opponent_team_code(game.possession_team_code)
		return _accept("Shot clock reached zero.", {"shot_clock_expired": true}, "Resolve the shot-clock violation.")
	return _accept("Game clock advanced.")


func reset_shot_clock(game: GameState, event: String) -> RuleTransitionResult:
	if game.final:
		return _reject("Shot clock cannot reset after the game is final.")
	var value = game.config.shot_clock_seconds
	match event:
		"change-of-possession", "violation-backcourt", "jump-not-defensive-held", "flagrant", "punching":
			value = game.config.shot_clock_seconds
		"offensive-rebound", "loose-foul-frontcourt", "retain-after-oob":
			value = game.config.offensive_rebound_shot_clock_seconds
		"defensive-personal-frontcourt", "defensive-three-seconds", "defensive-tech", "kicked-frontcourt", "retained-jump-frontcourt":
			value = max(game.shot_clock_seconds, game.config.offensive_rebound_shot_clock_seconds)
		"defensive-last-touch-oob", "offensive-tech", "retoss", "suspension", "airball", "defensive-held-jump":
			return _accept("Shot clock remains unchanged.", {"last_reset_reason": event})
		_:
			value = game.config.shot_clock_seconds
	game.shot_clock_seconds = min(value, game.game_clock_seconds)
	game.shot_clock_running = game.flow == game.Flow.LIVE_BALL and game.game_clock_seconds > 24.0
	return _accept("Shot clock reset.", {"value": game.shot_clock_seconds, "reason": event})


func expire_shot_clock(game: GameState) -> RuleTransitionResult:
	if game.final or game.flow == game.Flow.GAME_FINAL:
		return _reject("Shot clock cannot expire after the game is final.")
	if game.game_clock_seconds <= 24.0:
		return _reject("The shot clock is inactive with 24 seconds or less in the period.")
	if game.flow != game.Flow.LIVE_BALL or not game.shot_clock_running:
		return _reject("Shot-clock expiration requires a running shot clock and live ball.")
	if game.shot_clock_seconds > 0:
		return _reject("Shot clock has not expired.")
	game.flow = game.Flow.DEAD_BALL
	game.game_clock_running = false
	game.shot_clock_running = false
	game.stoppage_reason = "shot-clock-expiration"
	game.restart_reason = "shot-clock-violation"
	game.restart_spot_name = "SIDELINE_FT_EXT_UP"
	game.restart_team_code = game.opponent_team_code(game.possession_team_code)
	return _accept("Shot-clock expiration boundary established.", {"restart": "violation"})


func complete_period(game: GameState) -> RuleTransitionResult:
	if game.final:
		return _reject("The game is already final.")
	if game.flow != game.Flow.PERIOD_END or game.game_clock_seconds > 0.0:
		return _reject("A period can complete only after the game clock reaches zero.")
	if game.game_clock_running or game.shot_clock_running:
		return _reject("Both clocks must be stopped before a period completes.")
	if game.phase == "overtime":
		if game.home.score == game.away.score:
			if (
				game.config.overtime_resolution_policy
				== RulesConfigScript.OvertimeResolutionPolicy.REFERENCE_THREE_OT_FORCED_HOME_WIN
				and game.overtime_number >= game.config.overtime_cap
			):
				var adjustment = {
					"type": "reference_overtime_forced_home_win",
					"team_code": game.home.team_code,
					"points": 1,
					"player_stat_credit": false,
				}
				game.home.score += 1
				game.overtime_cap_resolved = true
				game.terminal_score_adjustments.append(adjustment.duplicate(true))
				var final_transition = _finish_game(game)
				final_transition.reason = "Reference compatibility overtime adjustment applied."
				final_transition.state_changes["score_adjustment"] = adjustment
				final_transition.consequence = adjustment.duplicate(true)
				return final_transition
			game.phase = "overtime"
			game.overtime_number += 1
			game.game_clock_seconds = game.config.ot_minutes * 60.0
			game.shot_clock_seconds = minf(game.config.shot_clock_seconds, game.game_clock_seconds)
			game.flow = game.Flow.OVERTIME_START
			game.jump_ball_pending = true
			game.game_clock_running = false
			game.shot_clock_running = false
			game.possession_team_code = ""
			game.stoppage_reason = "overtime-start"
			return _accept("Another overtime is required.", {"overtime": game.overtime_number}, "Submit overtime jump-ball winner.")
		return _finish_game(game)
	if game.period_index < 3:
		game.period_index += 1
		game.game_clock_seconds = game.config.reg_period_minutes * 60.0
		game.shot_clock_seconds = minf(game.config.shot_clock_seconds, game.game_clock_seconds)
		game.flow = game.Flow.PERIOD_START
		if game.period_index == 2:
			game.flow = game.Flow.HALFTIME
		game.game_clock_running = false
		game.shot_clock_running = false
		game.possession_team_code = ""
		game.stoppage_reason = "period-break"
		game.restart_reason = "quarter-start"
		if game.period_index == 1 or game.period_index == 2:
			game.quarter_starter_team_code = game.opponent_team_code(game.first_possession_team_code)
		else:
			game.quarter_starter_team_code = game.first_possession_team_code
		game.restart_team_code = game.quarter_starter_team_code
		game.restart_spot_name = "ENDLINE"
		return _accept("Period ended; next period is ready.", {"period": game.period_index}, "Start next period.")
	if game.home.score == game.away.score:
		game.phase = "overtime"
		game.overtime_number = 1
		game.game_clock_seconds = game.config.ot_minutes * 60.0
		game.shot_clock_seconds = minf(game.config.shot_clock_seconds, game.game_clock_seconds)
		game.flow = game.Flow.OVERTIME_START
		game.jump_ball_pending = true
		game.game_clock_running = false
		game.shot_clock_running = false
		game.possession_team_code = ""
		game.stoppage_reason = "overtime-start"
		return _accept("Regulation tied; overtime begins.", {"overtime": 1}, "Submit overtime jump-ball winner.")
	return _finish_game(game)


func _finish_game(game: GameState) -> RuleTransitionResult:
	if game.home.score == game.away.score:
		return _reject("A tied score cannot become final.")
	if game.home.score > game.away.score:
		game.winner_team_code = game.home.team_code
	else:
		game.winner_team_code = game.away.team_code
	game.final = true
	game.phase = "final"
	game.flow = game.Flow.GAME_FINAL
	game.game_clock_running = false
	game.shot_clock_running = false
	game.jump_ball_pending = false
	game.possession_team_code = ""
	return _accept("Game is final.", {"winner": game.winner_team_code})


func begin_restart(game: GameState, team_code: String, reason: String, spot_name: String = "") -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot begin a restart after the game is final.")
	if game.team_state(team_code) == null:
		return _reject("Restart team is not in this game.")
	var valid_reason = reason in ["made-basket", "period-start", "foul", "violation", "shot-clock-violation", "timeout", "quarter-start", "free-throw"]
	if not valid_reason:
		return _reject("Unknown restart reason.")
	var resolved_spot = spot_name
	if resolved_spot.is_empty():
		match reason:
			"made-basket", "period-start", "quarter-start":
				resolved_spot = "ENDLINE"
			"violation", "shot-clock-violation", "backcourt-violation", "eight-second":
				resolved_spot = "MIDCOURT_UP" if reason != "shot-clock-violation" else "SIDELINE_FT_EXT_UP"
			"foul", "free-throw":
				resolved_spot = "SIDELINE_FT_EXT_UP"
			"timeout":
				resolved_spot = "SIDELINE_FT_EXT_UP"
	game.restart_team_code = team_code
	game.restart_reason = reason
	game.restart_spot_name = resolved_spot
	game.stoppage_reason = reason
	game.flow = game.Flow.THROW_IN_PENDING
	game.game_clock_running = false
	game.shot_clock_running = false
	game.possession_team_code = ""
	return _accept("Restart pending.", {"team": team_code, "reason": reason, "spot": resolved_spot}, "Complete inbound.")


func complete_inbound(game: GameState) -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot complete an inbound after the game is final.")
	if game.flow != game.Flow.THROW_IN_PENDING:
		return _reject("There is no inbound pending.")
	if game.restart_team_code.is_empty():
		return _reject("Restart team is not assigned.")
	game.possession_team_code = game.restart_team_code
	game.flow = game.Flow.LIVE_BALL
	game.stoppage_reason = ""
	game.game_clock_running = true
	game.shot_clock_seconds = minf(game.config.shot_clock_seconds, game.game_clock_seconds)
	game.shot_clock_running = game.game_clock_seconds > 24.0
	var change = {"possession": game.restart_team_code, "flow": "LIVE_BALL"}
	game.restart_reason = ""
	game.restart_spot_name = ""
	game.restart_team_code = ""
	return _accept("Inbound completed.", change)


func change_possession(game: GameState, new_team_code: String, reason: String) -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot change possession after the game is final.")
	if game.team_state(new_team_code) == null:
		return _reject("New possession team is not in this game.")
	if game.flow != game.Flow.LIVE_BALL:
		return _reject("Possession can change only during live play.")
	if reason not in ["turnover", "defensive-rebound", "violation", "offensive-foul", "controlled"]:
		return _reject("Unknown possession change reason.")
	game.possession_team_code = new_team_code
	game.flow = game.Flow.LIVE_BALL
	game.stoppage_reason = ""
	game.game_clock_running = true
	game.shot_clock_running = game.game_clock_seconds > 24.0
	game.shot_clock_seconds = minf(game.config.shot_clock_seconds, game.game_clock_seconds)
	return _accept("Possession changed.", {"team": new_team_code, "reason": reason})


func retain_possession_after_foul(game: GameState, team_code: String, shot_clock_event: String = "offensive-rebound") -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot retain possession after the game is final.")
	if game.flow != game.Flow.DEAD_BALL:
		return _reject("Retained possession after a foul requires a dead ball.")
	if game.team_state(team_code) == null:
		return _reject("Retained-possession team is not in this game.")
	game.possession_team_code = team_code
	game.flow = game.Flow.LIVE_BALL
	game.stoppage_reason = ""
	game.game_clock_running = true
	game.shot_clock_running = game.game_clock_seconds > 24.0
	var reset = reset_shot_clock(game, shot_clock_event)
	if not reset.accepted:
		return reset
	return _accept("Possession retained after a foul.", {"team": team_code, "shot_clock": game.shot_clock_seconds})


func record_team_foul(game: GameState, defending_team_code: String, foul_family: String, period_is_overtime: bool = false) -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot record a foul after the game is final.")
	if game.flow != game.Flow.LIVE_BALL:
		return _reject("A team foul can be recorded only during live play.")
	var team = game.team_state(defending_team_code)
	if team == null:
		return _reject("Foul team is not in this game.")
	if foul_family in ["offensive", "double"]:
		return _accept("Foul recorded; this family does not increment team fouls.", {"team_foul_increment": false})
	var period = game.period_index
	if period_is_overtime:
		while team.team_fouls_overtime.size() < max(1, game.overtime_number):
			team.team_fouls_overtime.append(0)
		var index = max(0, game.overtime_number - 1)
		team.team_fouls_overtime[index] += 1
		var count = team.team_fouls_overtime[index]
		var penalty = count > game.config.team_foul_penalty_overtime
		if game.game_clock_seconds <= 120.0 and count == game.config.team_foul_penalty_overtime:
			penalty = false
		game.flow = game.Flow.DEAD_BALL
		game.game_clock_running = false
		game.shot_clock_running = false
		return _accept("Overtime team foul recorded.", {"team_fouls": count, "penalty": penalty})
	period = clampi(period, 0, 3)
	team.team_fouls_regulation[period] += 1
	var reg_count = team.team_fouls_regulation[period]
	var penalty_reg = reg_count > game.config.team_foul_penalty_regulation
	if game.game_clock_seconds <= 120.0 and reg_count == game.config.team_foul_penalty_regulation:
		penalty_reg = false
	game.flow = game.Flow.DEAD_BALL
	game.game_clock_running = false
	game.shot_clock_running = false
	return _accept("Team foul recorded.", {"team_fouls": reg_count, "penalty": penalty_reg})


func record_player_foul(game: GameState, team_code: String, player_id: String, foul_family: String = "controlled") -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot record a player foul after the game is final.")
	var team = game.team_state(team_code)
	if team == null:
		return _reject("Foul team is not in this game.")
	if player_id not in team.active_player_ids:
		return _reject("Fouling player is not active.")
	var count = int(team.player_fouls.get(player_id, 0)) + 1
	team.player_fouls[player_id] = count
	if count >= game.config.disqualify_at:
		if not _has_eligible_bench_replacement(team):
			return _accept(
				"Player foul recorded; disqualification deferred because no eligible replacement is available.",
				{"disqualified": false, "fouls": count, "disqualification_deferred": true},
				"Keep the player active to preserve the minimum lineup."
			)
		team.disqualified_ids[player_id] = true
		if player_id in team.active_player_ids:
			team.active_player_ids.erase(player_id)
		game.flow = game.Flow.DEAD_BALL
		game.game_clock_running = false
		game.shot_clock_running = false
		return _accept("Player disqualified on sixth foul.", {"disqualified": true, "fouls": count}, "Use controlled substitution if a legal replacement is available.")
	return _accept("Player foul recorded.", {"disqualified": false, "fouls": count})


func _has_eligible_bench_replacement(team: TeamGameState) -> bool:
	for player_id in team.available_bench_ids:
		if not team.disqualified_ids.has(player_id):
			return true
	return false


func record_foul(game: GameState, team_code: String, player_id: String, foul_family: String) -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot record a foul after the game is final.")
	if foul_family not in ["shooting", "and-one", "offensive", "loose-defensive", "loose-offensive", "personal"]:
		return _reject("Unsupported foul family.")
	if game.flow != game.Flow.LIVE_BALL:
		return _reject("A foul can be recorded only during live play.")
	var team = game.team_state(team_code)
	if team == null:
		return _reject("Fouling team is not in this game.")
	if player_id not in team.active_player_ids:
		return _reject("Fouling player is not active.")
	var result = _apply_foul_state(game, team, player_id, foul_family)
	if not result.accepted:
		return result
	game.stoppage_reason = "foul-" + foul_family
	return result


func resolve_and_one(
	game: GameState,
	team_code: String,
	points: int,
	fouling_team_code: String,
	fouler_id: String,
	period_end_shot: bool = false
) -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot resolve an and-one after the game is final.")
	if game.flow != game.Flow.LIVE_BALL or (
		not game.game_clock_running and not (
			period_end_shot and _is_period_end_shot_in_flight(game)
		)
	):
		return _reject("An and-one requires a live ball and running game clock.")
	if game.possession_team_code != team_code or points not in [2, 3]:
		return _reject("And-one scoring team or point value is invalid.")
	var team = game.team_state(team_code)
	var fouling_team = game.team_state(fouling_team_code)
	if team == null or fouling_team == null or fouling_team_code != game.opponent_team_code(team_code):
		return _reject("And-one foul must be committed by the opposing game team.")
	if fouler_id not in fouling_team.active_player_ids:
		return _reject("And-one fouler is not active.")
	var foul = _apply_foul_state(game, fouling_team, fouler_id, "and-one")
	if not foul.accepted:
		return foul
	team.score += points
	game.flow = game.Flow.DEAD_BALL
	game.game_clock_running = false
	game.shot_clock_running = false
	game.stoppage_reason = "foul-and-one"
	var changes = foul.state_changes.duplicate(true)
	changes["team_code"] = team_code
	changes["points"] = points
	changes["foul"] = foul.state_changes.duplicate(true)
	return _accept(
		"And-one field goal and foul were applied together.",
		changes,
		"Begin the awarded free throw.",
		{"type": "and-one", "team_code": team_code, "fouling_team_code": fouling_team_code}
	)


func _apply_foul_state(
	game: GameState,
	team: TeamGameState,
	player_id: String,
	foul_family: String
) -> RuleTransitionResult:
	var counts_as_team_foul = foul_family not in ["offensive"]
	var penalty = false
	var team_foul_count = 0
	if counts_as_team_foul:
		var is_overtime = game.phase == "overtime"
		var prior_count = _current_team_foul_count(game, team, is_overtime)
		var quota = game.config.team_foul_penalty_overtime if is_overtime else game.config.team_foul_penalty_regulation
		penalty = prior_count >= quota
		if game.game_clock_seconds <= 120.0 and prior_count == quota - 1:
			penalty = false
		var foul_result = record_team_foul(game, team.team_code, foul_family, is_overtime)
		if not foul_result.accepted:
			return foul_result
		team_foul_count = int(foul_result.state_changes.get("team_fouls", 0))

	var player_result = record_player_foul(game, team.team_code, player_id, foul_family)
	if not player_result.accepted:
		return player_result
	game.flow = game.Flow.DEAD_BALL
	game.game_clock_running = false
	game.shot_clock_running = false
	return _accept("Foul recorded.", {
		"team_foul_counted": counts_as_team_foul,
		"team_fouls": team_foul_count,
		"penalty": penalty,
		"player_fouls": int(player_result.state_changes.get("fouls", 0)),
		"disqualified": bool(player_result.state_changes.get("disqualified", false)),
		"disqualification_deferred": bool(
			player_result.state_changes.get("disqualification_deferred", false)
		),
		"foul_family": foul_family,
	})


func _current_team_foul_count(game: GameState, team: TeamGameState, is_overtime: bool) -> int:
	if is_overtime:
		var index = max(0, game.overtime_number - 1)
		return int(team.team_fouls_overtime[index]) if index < team.team_fouls_overtime.size() else 0
	return int(team.team_fouls_regulation[clampi(game.period_index, 0, 3)])


func substitute_player(game: GameState, team_code: String, outgoing_id: String, incoming_id: String) -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot substitute after the game is final.")
	if game.flow not in [game.Flow.DEAD_BALL, game.Flow.THROW_IN_PENDING, game.Flow.JUMP_BALL, game.Flow.PERIOD_END, game.Flow.TIMEOUT]:
		return _reject("Substitution is only legal while play is stopped.")
	var team = game.team_state(team_code)
	if team == null:
		return _reject("Substitution team is not in this game.")
	var disqualified_outgoing = team.disqualified_ids.has(outgoing_id) and outgoing_id not in team.active_player_ids
	if outgoing_id not in team.active_player_ids and not disqualified_outgoing:
		return _reject("Outgoing player is not active.")
	if incoming_id in team.active_player_ids:
		return _reject("Incoming player is already active.")
	if not team.available_bench_ids.has(incoming_id):
		return _reject("Incoming player is not an available bench player.")
	if team.disqualified_ids.has(incoming_id):
		return _reject("Disqualified player cannot substitute.")
	var found = false
	for entry in team.roster.entries:
		if entry.player_id == incoming_id:
			found = true
			break
	if not found:
		return _reject("Incoming player is not on the roster.")
	var resulting_size = team.active_player_ids.size() + (1 if disqualified_outgoing else 0)
	if resulting_size != 5:
		return _reject("Substitution would not preserve a five-player lineup.")
	team.active_player_ids.erase(outgoing_id)
	team.active_player_ids.append(incoming_id)
	team.available_bench_ids.erase(incoming_id)
	if not disqualified_outgoing:
		team.available_bench_ids.append(outgoing_id)
	return _accept("Controlled substitution completed.", {"out": outgoing_id, "in": incoming_id})


func begin_free_throw_sequence(game: GameState, team_code: String, shooter_id: String, attempts: int) -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot begin free throws after the game is final.")
	if attempts < 1 or attempts > 3:
		return _reject("Free-throw attempts must be one, two, or three.")
	if game.flow != game.Flow.DEAD_BALL:
		return _reject("A free-throw sequence requires a dead ball.")
	var team = game.team_state(team_code)
	if team == null:
		return _reject("Free-throw team is not in this game.")
	if shooter_id not in team.active_player_ids:
		return _reject("Free-throw shooter is not active.")
	game.free_throw_team_code = team_code
	game.free_throw_shooter_id = shooter_id
	game.pending_free_throws = attempts
	game.free_throw_attempt_index = 1
	game.free_throw_last_attempt_made = false
	game.flow = game.Flow.FREE_THROW_PENDING
	game.game_clock_running = false
	game.shot_clock_running = false
	return _accept("Free-throw sequence initialized.", {"attempts": attempts})


func submit_free_throw_attempt(game: GameState, made: bool) -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot submit a free throw after the game is final.")
	if game.flow != game.Flow.FREE_THROW_PENDING:
		return _reject("No free-throw sequence is pending.")
	if game.pending_free_throws < 1:
		return _reject("Free-throw sequence is already complete.")
	var team = game.team_state(game.free_throw_team_code)
	if team == null:
		return _reject("Free-throw team is no longer valid.")
	game.free_throw_last_attempt_made = made
	if made:
		team.score += 1
	game.pending_free_throws -= 1
	game.free_throw_attempt_index += 1
	if game.pending_free_throws > 0:
		return _accept("Free-throw attempt applied.", {"made": made, "remaining": game.pending_free_throws})
	if made:
		game.flow = game.Flow.DEAD_BALL
		game.game_clock_running = false
		game.shot_clock_running = false
		game.restart_reason = "made-free-throw"
		game.restart_team_code = game.opponent_team_code(game.free_throw_team_code)
		game.restart_spot_name = "ENDLINE"
		return _accept("Free-throw sequence completed.", {"made": true, "remaining": 0}, "Resolve the made free-throw restart.")
	game.possession_team_code = game.free_throw_team_code
	game.flow = game.Flow.LIVE_BALL
	game.game_clock_running = true
	game.shot_clock_seconds = minf(game.config.shot_clock_seconds, game.game_clock_seconds)
	game.shot_clock_running = game.game_clock_seconds > 24.0
	game.restart_reason = ""
	game.restart_team_code = ""
	game.restart_spot_name = ""
	return _accept("Final free throw missed; live rebound is required.", {"made": false, "remaining": 0}, "Resolve the live rebound.")


func resolve_field_goal_attempt(
	game: GameState,
	team_code: String,
	points: int,
	made: bool,
	period_end_shot: bool = false
) -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot resolve a field-goal attempt after the game is final.")
	if game.flow != game.Flow.LIVE_BALL or (
		not game.game_clock_running and not (
			period_end_shot and _is_period_end_shot_in_flight(game)
		)
	):
		return _reject("A field-goal attempt requires a live ball and running game clock.")
	if game.possession_team_code != team_code:
		return _reject("The shooting team does not have possession.")
	if points not in [2, 3]:
		return _reject("A field-goal attempt must be worth two or three points.")
	if made:
		game.team_state(team_code).score += points
		if period_end_shot:
			game.flow = game.Flow.PERIOD_END
			game.game_clock_running = false
			game.shot_clock_running = false
			game.stoppage_reason = "time-expired"
			return _accept(
				"Field-goal attempt resolved after the period clock expired.",
				{"team": team_code, "points": points, "made": true, "period_end": true}
			)
		game.flow = game.Flow.THROW_IN_PENDING
		game.possession_team_code = ""
		game.game_clock_running = false
		game.shot_clock_running = false
		game.stoppage_reason = "made-basket"
		game.restart_reason = "made-basket"
		game.restart_team_code = game.opponent_team_code(team_code)
		game.restart_spot_name = "ENDLINE"
	elif period_end_shot:
		game.flow = game.Flow.PERIOD_END
		game.game_clock_running = false
		game.shot_clock_running = false
		game.stoppage_reason = "time-expired"
	return _accept("Field-goal attempt resolved.", {"team": team_code, "points": points, "made": made})


func apply_controlled_score(game: GameState, team_code: String, points: int) -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot score after the game is final.")
	if points not in [1, 2, 3]:
		return _reject("Unsupported controlled score value.")
	var team = game.team_state(team_code)
	if team == null:
		return _reject("Scoring team is not in this game.")
	if game.flow not in [game.Flow.LIVE_BALL, game.Flow.FREE_THROW_PENDING]:
		return _reject("Controlled score requires live-ball or free-throw state.")
	team.score += points
	return _accept("Controlled score applied.", {"points": points, "team": team_code})


func request_timeout(game: GameState, team_code: String, in_control: bool = false) -> RuleTransitionResult:
	var validation = validate_timeout_request(game, team_code, in_control)
	if not validation.accepted:
		return validation
	var team = game.team_state(team_code)
	var is_ot = game.phase == "overtime"
	if is_ot:
		team.timeouts_overtime_used += 1
	else:
		team.timeouts_regulation_used += 1
		if game.period_index == 3:
			team.timeouts_fourth_used += 1
			if game.game_clock_seconds <= 180:
				team.timeouts_late_fourth_used += 1
	game.game_clock_running = false
	game.shot_clock_running = false
	game.flow = game.Flow.TIMEOUT
	game.stoppage_reason = "timeout"
	if team.coaching != null:
		team.coaching.clear_timeout_request()
	return _accept("Timeout granted.", {"team": team_code}, "Restart from timeout.")


func validate_timeout_request(game: GameState, team_code: String, in_control: bool = false) -> RuleTransitionResult:
	if game.final:
		return _reject("Cannot request a timeout after the game is final.")
	var team = game.team_state(team_code)
	if team == null:
		return _reject("Timeout requester is not in this game.")
	var legal_stoppage = game.flow in [game.Flow.DEAD_BALL, game.Flow.THROW_IN_PENDING]
	var legal_live_request = game.flow == game.Flow.LIVE_BALL and in_control and game.possession_team_code == team_code
	if not legal_stoppage and not legal_live_request:
		return _reject("Timeout request is not in a valid stoppage context.")
	if game.phase == "overtime":
		if team.timeouts_overtime_used >= game.config.timeouts_overtime:
			return _reject("No overtime timeouts remain.")
	else:
		if team.timeouts_regulation_used >= game.config.timeouts_regulation:
			return _reject("No regulation timeouts remain.")
		if game.phase == "regulation" and game.period_index == 3:
			if team.timeouts_fourth_used >= game.config.timeouts_fourth:
				return _reject("Fourth-period timeout cap reached.")
			if game.game_clock_seconds <= 180 and team.timeouts_late_fourth_used >= game.config.timeouts_late_fourth:
				return _reject("Late-fourth timeout cap reached.")
	return _accept("Timeout request is legal.")


func resume_after_timeout(game: GameState) -> RuleTransitionResult:
	if game.flow != game.Flow.TIMEOUT:
		return _reject("No timeout is active.")
	var restart_team = game.possession_team_code
	if restart_team.is_empty():
		restart_team = game.restart_team_code
	if game.team_state(restart_team) == null:
		return _reject("Timeout cannot resume without a valid restart team.")
	game.flow = game.Flow.DEAD_BALL
	game.stoppage_reason = "timeout-resume"
	game.restart_reason = "timeout"
	game.restart_team_code = restart_team
	game.restart_spot_name = "SIDELINE_FT_EXT_UP"
	return _accept("Timeout ended; restart state prepared.", {"restart": "timeout"})


func snapshot(game: GameState) -> String:
	return game.snapshot()


func _is_period_end_shot_in_flight(game: GameState) -> bool:
	return game.game_clock_seconds <= 0.0 \
		and not game.game_clock_running \
		and game.stoppage_reason == "period-end-shot-in-flight"


func _accept(reason: String, changes: Dictionary = {}, next: String = "", consequence: Dictionary = {}) -> RuleTransitionResult:
	return RuleTransitionResultScript.new().accept(reason, changes, next, consequence)


func _reject(reason: String) -> RuleTransitionResult:
	return RuleTransitionResultScript.new().reject(reason)
