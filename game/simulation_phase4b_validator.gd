extends Node

const DraftServiceScript = preload("res://data/draft_roster_service.gd")
const CoachingServiceScript = preload("res://coaching/coaching_service.gd")
const RulesServiceScript = preload("res://game/rules_service.gd")
const RulesConfigScript = preload("res://game/models/rules_config.gd")
const SimulationScript = preload("res://game/basketball_simulation.gd")

var log_file: FileAccess


func _ready() -> void:
	log_file = FileAccess.open("user://phase4b_validation.log", FileAccess.WRITE)
	_log("PHASE 4B VALIDATION STARTED")
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_fail("The data repository is unavailable.")
		return

	var draft = DraftServiceScript.new()
	draft.set_repository(repository)
	var nba_codes: Array[String] = []
	for code in (repository.seasons.get(2026, {}) as Dictionary).keys():
		nba_codes.append(String(code))
	nba_codes.sort()
	var rosters = draft.run_season_draft(nba_codes, 20261122)
	if rosters.size() < 2:
		_fail("Could not construct two real Phase 2 rosters.")
		return
	var home_roster = rosters[0]
	var away_roster = rosters[1]
	var coaching = CoachingServiceScript.new()
	coaching.set_repository(repository)
	var home_coaching = coaching.initialize_team_coaching(home_roster.pfa_team_code, home_roster.pfa_team_code)
	var away_coaching = coaching.initialize_team_coaching(away_roster.pfa_team_code, away_roster.pfa_team_code)
	coaching.set_preferred_rotation(home_coaching, home_roster)
	coaching.set_preferred_rotation(away_coaching, away_roster)

	var rules_checks = _validate_rules_boundaries(repository, home_roster, away_roster, home_coaching, away_coaching)
	_log("rules_boundary_checks=" + str(rules_checks))
	var compatibility_box_valid = _validate_reference_box_score_policy(
		repository, home_roster, away_roster, home_coaching, away_coaching
	)
	_log("compatibility_adjustment_reconciles_without_player_stats=" + str(compatibility_box_valid))
	var and_one_valid = _validate_and_one(
		repository, home_roster, away_roster, home_coaching, away_coaching
	)
	_log("and_one_rules_and_box_score=" + str(and_one_valid))

	var config = RulesConfigScript.short_game(8.0)
	var home_coaching_before = _coaching_source_snapshot(home_coaching)
	var away_coaching_before = _coaching_source_snapshot(away_coaching)
	var stepped = _run_step_simulation(repository, home_roster, away_roster, home_coaching, away_coaching, 80123, config)
	if stepped == null:
		return
	var source_unchanged_after_step = home_coaching_before == _coaching_source_snapshot(home_coaching) \
		and away_coaching_before == _coaching_source_snapshot(away_coaching)
	var full = _run_full_simulation(repository, home_roster, away_roster, home_coaching, away_coaching, 80123, config)
	if full == null:
		return
	var source_unchanged_after_full = home_coaching_before == _coaching_source_snapshot(home_coaching) \
		and away_coaching_before == _coaching_source_snapshot(away_coaching)
	var parity = stepped.winner_team_code == full.winner_team_code \
		and stepped.final_score == full.final_score \
		and stepped.period_scores == full.period_scores \
		and stepped.game_state_snapshot == full.game_state_snapshot \
		and JSON.stringify(stepped.box_score) == JSON.stringify(full.box_score) \
		and JSON.stringify(stepped.outcomes) == JSON.stringify(full.outcomes) \
		and stepped.rng_draw_count == full.rng_draw_count
	_log("step_full_mode_identical=" + str(parity))
	_log("rng_draw_count=" + str(stepped.rng_draw_count))
	_log("coaching_updates_applied=" + str(stepped.coaching_update_count))
	_log("coaching_source_isolation=" + str(source_unchanged_after_step and source_unchanged_after_full))

	var metrics = _box_metrics(stepped)
	_log("seed=80123 score=%s winner=%s steps=%d" % [
		str(stepped.final_score), stepped.winner_team_code, stepped.outcomes.size(),
	])
	_log("box_metrics=" + str(metrics))
	var box_score_valid = _validate_box_score(stepped)
	var integrity = stepped.completed and stepped.accepted and parity \
		and int(metrics.fga) > 0 and int(metrics.fgm) > 0 \
		and int(metrics.three_attempted) > 0 and int(metrics.assists) > 0 \
		and int(metrics.turnovers) > 0 and int(metrics.rebounds) > 0 \
		and int(metrics.free_throw_attempted) >= 0 \
		and box_score_valid and stepped.coaching_update_count > 0 \
		and source_unchanged_after_step and source_unchanged_after_full
	_log("box_score_reconciled_seed_80123=" + str(box_score_valid))
	var periods_valid = _validate_period_starts(stepped)
	_log("period_starts_valid=" + str(periods_valid))

	var aggregate = metrics.duplicate(true)
	var seeds_valid = true
	for seed in [80124, 80125]:
		var result = _run_full_simulation(repository, home_roster, away_roster, home_coaching, away_coaching, seed, config)
		if result == null:
			seeds_valid = false
			break
		if not result.completed or not result.accepted:
			seeds_valid = false
		var seed_box_valid = _validate_box_score(result)
		seeds_valid = seeds_valid and seed_box_valid
		var next_metrics = _box_metrics(result)
		for key in aggregate.keys():
			aggregate[key] += int(next_metrics.get(key, 0))
		_log("seed=%d score=%s winner=%s steps=%d" % [
			seed, str(result.final_score), result.winner_team_code, result.outcomes.size(),
		])
		_log("seed=%d box_score_reconciled=%s rng_draws=%d" % [
			seed, str(seed_box_valid), result.rng_draw_count,
		])
	_log("three_seed_aggregate=" + str(aggregate))

	var pass_ok = rules_checks and compatibility_box_valid and and_one_valid \
		and integrity and periods_valid and seeds_valid \
		and int(aggregate.fga) > 0 and int(aggregate.three_made) <= int(aggregate.three_attempted) \
		and int(aggregate.ftm) <= int(aggregate.fta) and int(aggregate.rebounds) > 0
	_log("phase4b_result=" + ("PASS" if pass_ok else "FAIL"))
	if not pass_ok:
		push_error("PHASE 4B VALIDATION RESULT: FAIL")
	else:
		print("PHASE 4B VALIDATION RESULT: PASS")
	if log_file != null:
		log_file.flush()
		log_file.close()
	get_tree().quit()


func _run_step_simulation(repository, home_roster, away_roster, home_coaching, away_coaching, seed: int, config):
	var simulation = SimulationScript.new()
	simulation.set_repository(repository)
	var initialized = simulation.initialize_game(home_roster, away_roster, home_coaching, away_coaching, seed, config)
	if not initialized.accepted:
		_fail("Step simulation initialization failed: " + str(initialized.issues))
		return null
	for _index in range(10000):
		if simulation.game.final:
			break
		var result = simulation.step()
		if not result.accepted:
			_fail("Step simulation failed: " + String(result.error))
			return null
	var result = simulation.current_result()
	if not result.completed:
		_fail("Step simulation did not reach a final GameState: " + result.error)
		return null
	return result


func _run_full_simulation(repository, home_roster, away_roster, home_coaching, away_coaching, seed: int, config):
	var simulation = SimulationScript.new()
	simulation.set_repository(repository)
	var initialized = simulation.initialize_game(home_roster, away_roster, home_coaching, away_coaching, seed, config)
	if not initialized.accepted:
		_fail("Full simulation initialization failed: " + str(initialized.issues))
		return null
	var result = simulation.simulate_to_completion()
	if not result.completed or not result.accepted:
		_fail("Full simulation failed: " + result.error)
		return null
	return result


func _validate_rules_boundaries(repository, home_roster, away_roster, home_coaching, away_coaching) -> bool:
	var rules = RulesServiceScript.new()
	rules.set_repository(repository)
	var config = RulesConfigScript.short_game(8.0)
	var initialized = rules.initialize_game(home_roster, away_roster, home_coaching, away_coaching, config)
	if initialized.game == null:
		_log("rules_test_init_issues=" + str(initialized.issues))
		return false
	var game = initialized.game
	var pregame_clock = rules.start_game_clock(game)
	var pregame_advance = rules.advance_game_clock(game, 1.0)
	var initial_contract = game.flow == game.Flow.PRE_GAME \
		and not game.jump_ball_pending and not game.game_clock_running \
		and not pregame_clock.accepted and not pregame_advance.accepted
	if not rules.start_period(game).accepted:
		return false
	var jump_state = game.flow == game.Flow.JUMP_BALL and game.jump_ball_pending \
		and not game.game_clock_running and not game.shot_clock_running
	if not rules.submit_opening_jump(game, game.home.team_code).accepted:
		return false
	jump_state = jump_state and game.flow == game.Flow.LIVE_BALL \
		and game.possession_team_code == game.home.team_code and game.game_clock_running
	game.shot_clock_seconds = 20.0
	var game_clock_before = game.game_clock_seconds
	var shot_clock_before = game.shot_clock_seconds
	var advance = rules.advance_game_clock(game, 5.0)
	var clocks_valid = advance.accepted \
		and is_equal_approx(game_clock_before - game.game_clock_seconds, 5.0) \
		and is_equal_approx(shot_clock_before - game.shot_clock_seconds, 5.0)

	var live_timeout = rules.request_timeout(game, game.home.team_code, false)
	var valid_timeout = not live_timeout.accepted
	var dead = rules.stop_game_clock(game, "validator-stop")
	var timeout = rules.request_timeout(game, game.home.team_code)
	valid_timeout = valid_timeout and dead.accepted and timeout.accepted
	var resumed = rules.resume_after_timeout(game)
	var timeout_valid = valid_timeout and resumed.accepted

	var foul_game = rules.initialize_game(home_roster, away_roster, home_coaching, away_coaching, config).game
	if not rules.start_period(foul_game).accepted \
	or not rules.submit_opening_jump(foul_game, foul_game.home.team_code).accepted:
		return false
	var fouler = foul_game.away.active_player_ids[0]
	var penalty_checks = true
	for index in range(4):
		var foul = rules.record_foul(foul_game, foul_game.away.team_code, fouler, "personal")
		penalty_checks = penalty_checks and foul.accepted and not bool(foul.state_changes.get("penalty", true))
		if index < 3:
			penalty_checks = penalty_checks and rules.begin_restart(
				foul_game, foul_game.home.team_code, "foul"
			).accepted and rules.complete_inbound(foul_game).accepted
	var fourth_foul_restart = rules.begin_restart(foul_game, foul_game.home.team_code, "foul")
	var fourth_foul_inbound = rules.complete_inbound(foul_game)
	penalty_checks = penalty_checks and fourth_foul_restart.accepted and fourth_foul_inbound.accepted
	var bonus_foul = rules.record_foul(foul_game, foul_game.away.team_code, fouler, "personal")
	penalty_checks = penalty_checks and bonus_foul.accepted and bool(bonus_foul.state_changes.get("penalty", false))

	var ft_game = rules.initialize_game(home_roster, away_roster, home_coaching, away_coaching, config).game
	if not rules.start_period(ft_game).accepted \
	or not rules.submit_opening_jump(ft_game, ft_game.home.team_code).accepted:
		return false
	var shooting_foul = rules.record_foul(
		ft_game, ft_game.away.team_code, ft_game.away.active_player_ids[0], "shooting"
	)
	var ft_started = rules.begin_free_throw_sequence(ft_game, ft_game.home.team_code, ft_game.home.active_player_ids[0], 1)
	var ft_missed = rules.submit_free_throw_attempt(ft_game, false)
	var missed_ft_live = shooting_foul.accepted and ft_started.accepted and ft_missed.accepted \
		and ft_game.flow == ft_game.Flow.LIVE_BALL

	var sub_game = rules.initialize_game(home_roster, away_roster, home_coaching, away_coaching, config).game
	if not rules.start_period(sub_game).accepted \
	or not rules.submit_opening_jump(sub_game, sub_game.home.team_code).accepted \
	or not rules.stop_game_clock(sub_game, "substitution-test").accepted:
		return false
	var old_active = sub_game.home.active_player_ids.duplicate()
	var old_bench = sub_game.home.available_bench_ids.duplicate()
	var invalid_sub = rules.substitute_player(sub_game, sub_game.home.team_code, "not-active", "not-bench")
	var rejected_sub_unchanged = not invalid_sub.accepted \
		and old_active == sub_game.home.active_player_ids \
		and old_bench == sub_game.home.available_bench_ids
	for index in range(6):
		rules.record_player_foul(sub_game, sub_game.home.team_code, old_active[0], "controlled")
	var replacement_id = sub_game.home.available_bench_ids[0]
	var replacement = rules.substitute_player(sub_game, sub_game.home.team_code, old_active[0], replacement_id)
	var foulout_replaced = replacement.accepted and sub_game.home.active_player_ids.size() == 5

	_log("pregame_and_period_start_contract=" + str(initial_contract and jump_state))
	_log("clock_advance_single_decrement=" + str(clocks_valid))
	_log("timeout_legality=" + str(timeout_valid))
	_log("foul_penalty_boundary=" + str(penalty_checks))
	_log("missed_final_ft_live=" + str(missed_ft_live))
	_log("rejected_substitution_preserves_state=" + str(rejected_sub_unchanged))
	_log("foulout_replacement=" + str(foulout_replaced))
	return initial_contract and jump_state and clocks_valid and timeout_valid and penalty_checks and missed_ft_live \
		and rejected_sub_unchanged and foulout_replaced


func _validate_reference_box_score_policy(repository, home_roster, away_roster, home_coaching, away_coaching) -> bool:
	var simulation = SimulationScript.new()
	simulation.set_repository(repository)
	var config = RulesConfigScript.short_game(8.0)
	config.overtime_resolution_policy = \
		RulesConfigScript.OvertimeResolutionPolicy.REFERENCE_THREE_OT_FORCED_HOME_WIN
	var initialized = simulation.initialize_game(
		home_roster, away_roster, home_coaching, away_coaching, 80126, config
	)
	if not initialized.accepted:
		return false
	var game = simulation.game
	var rules = simulation.rules_service
	if not rules.start_period(game).accepted \
	or not rules.submit_opening_jump(game, game.home.team_code).accepted:
		return false
	for period in range(4):
		if period > 0:
			if not rules.start_period(game).accepted:
				return false
			if not rules.complete_inbound(game).accepted:
				return false
		if not rules.advance_game_clock(game, game.game_clock_seconds).accepted \
		or not rules.complete_period(game).accepted:
			return false
	for overtime in range(3):
		if not rules.start_period(game).accepted \
		or not rules.submit_overtime_jump(game, game.home.team_code).accepted \
		or not rules.advance_game_clock(game, game.game_clock_seconds).accepted:
			return false
		var completion = rules.complete_period(game)
		if not completion.accepted:
			return false
		if overtime == 2 and (
			completion.consequence.get("type", "") != "reference_overtime_forced_home_win"
			or bool(completion.state_changes.get("score_adjustment", {}).get("player_stat_credit", true))
		):
			return false
	var result = simulation.current_result()
	var player_points = 0
	for team_code in [game.home.team_code, game.away.team_code]:
		for line in result.box_score.players[team_code].values():
			player_points += int(line.points)
	return result.completed and result.accepted and game.home.score == 1 \
		and game.away.score == 0 and result.score_adjustments.size() == 1 \
		and player_points == 0 and result.box_score.score_adjustments.size() == 1


func _validate_and_one(repository, home_roster, away_roster, home_coaching, away_coaching) -> bool:
	var simulation = SimulationScript.new()
	simulation.set_repository(repository)
	var initialized = simulation.initialize_game(
		home_roster,
		away_roster,
		home_coaching,
		away_coaching,
		80127,
		RulesConfigScript.short_game(8.0)
	)
	if not initialized.accepted:
		return false
	var game = simulation.game
	var rules = simulation.rules_service
	if not rules.start_period(game).accepted \
	or not rules.submit_opening_jump(game, game.home.team_code).accepted:
		return false
	var clock = rules.advance_game_clock(game, 2.0)
	if not clock.accepted:
		return false
	var shooter_id = game.home.active_player_ids[0]
	var assister_id = game.home.active_player_ids[1]
	var fouler_id = game.away.active_player_ids[0]
	var outcome = simulation._apply_and_one({
		"team_code": game.home.team_code,
		"shooter_id": shooter_id,
		"fouling_team_code": game.away.team_code,
		"fouler_id": fouler_id,
		"points": 2,
		"shot_type": "rim",
		"assister_id": assister_id,
		"seconds": 2.0,
	}, clock)
	var player_line = simulation.box_score.line(game.home.team_code, shooter_id)
	var assist_line = simulation.box_score.line(game.home.team_code, assister_id)
	var foul_line = simulation.box_score.line(game.away.team_code, fouler_id)
	var team_points = int(simulation.box_score.team_totals(game.home.team_code).points)
	return bool(outcome.get("accepted", false)) \
		and outcome.get("outcome", {}).get("kind", "") == "and_one" \
		and int(player_line.get("points", 0)) == int(game.home.score) \
		and int(player_line.get("fgm", 0)) == 1 \
		and int(player_line.get("fga", 0)) == 1 \
		and int(assist_line.get("assists", 0)) == 1 \
		and int(foul_line.get("personal_fouls", 0)) == 1 \
		and team_points == game.home.score


func _validate_period_starts(result) -> bool:
	var seen: Dictionary = {}
	var first_tip = false
	for outcome in result.outcomes:
		if outcome.get("kind") == "jump_ball":
			if int(outcome.get("period", 0)) == 1:
				first_tip = true
		elif outcome.get("kind") == "period_start":
			seen[int(outcome.get("period", 0))] = true
	return first_tip and seen.has(2) and seen.has(3) and seen.has(4)


func _box_metrics(result) -> Dictionary:
	var totals: Dictionary = {
		"points": 0, "fgm": 0, "fga": 0, "three_made": 0, "three_attempted": 0,
		"ftm": 0, "fta": 0, "assists": 0, "turnovers": 0, "steals": 0,
		"blocks": 0, "rebounds": 0, "offensive_rebounds": 0, "personal_fouls": 0,
	}
	var team_totals: Dictionary = result.box_score.get("team_totals", {}) as Dictionary
	for team_code in team_totals.keys():
		for key in totals.keys():
			totals[key] += int(team_totals[team_code].get(key, 0))
	totals["free_throw_attempted"] = totals.fta
	return totals


func _validate_box_score(result) -> bool:
	if not result.completed or not result.accepted:
		return false
	var score_box: Dictionary = result.box_score
	var player_table: Dictionary = score_box.get("players", {}) as Dictionary
	var team_totals: Dictionary = score_box.get("team_totals", {}) as Dictionary
	var adjustments: Array = score_box.get("score_adjustments", []) as Array
	var state: Dictionary = JSON.parse_string(result.game_state_snapshot) as Dictionary
	if player_table.is_empty() or team_totals.is_empty() or state.is_empty():
		return false
	var stats = [
		"points", "minutes", "fgm", "fga", "three_made", "three_attempted",
		"ftm", "fta", "rebounds", "offensive_rebounds", "defensive_rebounds",
		"assists", "steals", "blocks", "turnovers", "personal_fouls",
	]
	var adjustment_points: Dictionary = {}
	for adjustment in adjustments:
		var team_code = String(adjustment.get("team_code", ""))
		if bool(adjustment.get("player_stat_credit", true)) or int(adjustment.get("points", 0)) <= 0:
			return false
		adjustment_points[team_code] = int(adjustment_points.get(team_code, 0)) \
			+ int(adjustment.points)
	var state_teams: Dictionary = {}
	for team_state in state.get("teams", []):
		state_teams[String(team_state.get("team", ""))] = team_state
	for team_code in result.final_score.keys():
		if not player_table.has(team_code) or not team_totals.has(team_code) \
		or not state_teams.has(team_code):
			return false
		var lines: Dictionary = player_table[team_code] as Dictionary
		var totals: Dictionary = team_totals[team_code] as Dictionary
		var sums: Dictionary = {}
		for stat in stats:
			sums[stat] = 0.0 if stat == "minutes" else 0
		for line in lines.values():
			for stat in stats:
				sums[stat] += line.get(stat, 0)
		for stat in stats:
			if stat == "minutes":
				if not is_equal_approx(float(sums[stat]), float(totals.get(stat, 0.0))):
					return false
			elif int(sums[stat]) != int(totals.get(stat, 0)):
				return false
		var points = int(totals.get("points", 0))
		if points + int(adjustment_points.get(team_code, 0)) != int(result.final_score[team_code]):
			return false
		if int(totals.fgm) > int(totals.fga) \
		or int(totals.three_made) > int(totals.three_attempted) \
		or int(totals.three_attempted) > int(totals.fga) \
		or int(totals.ftm) > int(totals.fta) \
		or int(totals.assists) > int(totals.fgm) \
		or int(totals.rebounds) != int(totals.offensive_rebounds) + int(totals.defensive_rebounds):
			return false
		if 2 * int(totals.fgm) + int(totals.three_made) + int(totals.ftm) != points:
			return false
		var player_foul_total = 0
		for count in state_teams[team_code].get("player_fouls", {}).values():
			player_foul_total += int(count)
		if player_foul_total != int(totals.personal_fouls):
			return false
	return true


func _coaching_source_snapshot(state) -> String:
	return JSON.stringify({
		"team_code": state.team_code,
		"pfa_team_code": state.pfa_team_code,
		"head_coach_style": state.head_coach_style,
		"head_coach_menu": state.head_coach_menu.duplicate(true),
		"assistant_coach_tag": state.assistant_coach_tag,
		"offensive_philosophy": state.offensive_philosophy,
		"defensive_scheme": state.defensive_scheme,
		"defensive_emphasis": state.defensive_emphasis,
		"coverage": state.coverage,
		"pace": state.pace,
		"featured_player_id": state.featured_player_id,
		"defensive_focus_player_id": state.defensive_focus_player_id,
		"crash_glass": state.crash_glass,
		"value_ball": state.value_ball,
		"hype_left": state.hype_left,
		"exotic_adjustment": state.exotic_adjustment,
		"timeout_requested": state.timeout_requested,
		"preferred_starter_ids": state.preferred_starter_ids.duplicate(),
		"preferred_bench_ids": state.preferred_bench_ids.duplicate(),
	})


func _fail(message: String) -> void:
	_log(message)
	push_error(message)
	if log_file != null:
		log_file.flush()
		log_file.close()
	get_tree().quit()


func _log(message: String) -> void:
	print(message)
	if log_file != null:
		log_file.store_line(message)
		log_file.flush()
