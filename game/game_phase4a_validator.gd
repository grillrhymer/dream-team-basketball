extends Node

const DraftServiceScript = preload("res://data/draft_roster_service.gd")
const CoachingServiceScript = preload("res://coaching/coaching_service.gd")
const RulesServiceScript = preload("res://game/rules_service.gd")
const RulesConfigScript = preload("res://game/models/rules_config.gd")

var log_file: FileAccess
var repository
var home_roster
var away_roster
var home_coaching
var away_coaching
var config
var results: Dictionary = {}


func _ready() -> void:
	log_file = FileAccess.open("user://phase4a_validation.log", FileAccess.WRITE)
	_log("PHASE 4A VALIDATION STARTED")
	repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_finish(false, "Phase 1 repository is unavailable.")
		return

	var draft = DraftServiceScript.new()
	draft.set_repository(repository)
	var nba_codes: Array[String] = []
	for code in (repository.seasons.get(2026, {}) as Dictionary).keys():
		nba_codes.append(String(code))
	nba_codes.sort()
	var rosters = draft.run_season_draft(nba_codes, 20261122)
	if rosters.size() < 2:
		_finish(false, "Could not construct two Phase 2 test rosters.")
		return
	home_roster = rosters[0]
	away_roster = rosters[1]
	var coaching = CoachingServiceScript.new()
	coaching.set_repository(repository)
	home_coaching = coaching.initialize_team_coaching(home_roster.pfa_team_code, home_roster.pfa_team_code)
	away_coaching = coaching.initialize_team_coaching(away_roster.pfa_team_code, away_roster.pfa_team_code)
	config = RulesConfigScript.short_game(8.0)

	results["initialization"] = _test_initialization()
	results["opening_and_clocks"] = _test_opening_and_clocks()
	results["shot_clock_and_restarts"] = _test_shot_clock_and_restarts()
	results["fouls_and_substitutions"] = _test_fouls_and_substitutions()
	results["free_throws"] = _test_free_throws()
	results["timeouts"] = _test_timeouts()
	results["periods_and_overtime"] = _test_periods_and_overtime()
	results["final_and_determinism"] = _test_final_and_determinism()

	var pass_ok = true
	for name in results:
		pass_ok = pass_ok and bool(results[name])
	_log("phase4a_result=" + ("PASS" if pass_ok else "FAIL"))
	_finish(pass_ok)


func _test_initialization() -> bool:
	var setup = _new_game(config)
	if setup.game == null:
		return _record("initialization", false)
	var game = setup.game
	var valid = game.flow == game.Flow.PRE_GAME \
		and game.phase == "pregame" \
		and game.period_index == 0 \
		and game.game_clock_seconds == config.reg_period_minutes * 60.0 \
		and not game.game_clock_running \
		and not game.shot_clock_running \
		and not game.jump_ball_pending \
		and game.home.coaching == home_coaching \
		and game.away.coaching == away_coaching
	for team in [game.home, game.away]:
		valid = valid and team.active_player_ids.size() == 5 and team.score == 0
		for foul_count in team.player_fouls.values():
			valid = valid and int(foul_count) == 0
		for period_fouls in team.team_fouls_regulation:
			valid = valid and int(period_fouls) == 0
	_log("initialization_flow=" + str(game.flow))
	return _record("initialization", valid)


func _test_opening_and_clocks() -> bool:
	var setup = _new_game(config)
	if setup.game == null:
		return _record("opening_and_clocks", false)
	var rules = setup.rules
	var game = setup.game
	var before = game.snapshot()
	var early_clock = rules.start_game_clock(game)
	var early_advance = rules.advance_game_clock(game, 1.0)
	var early_jump = rules.submit_opening_jump(game, game.home.team_code)
	var pregame_valid = not early_clock.accepted and not early_advance.accepted \
		and not early_jump.accepted and game.snapshot() == before

	var started = rules.start_period(game)
	var jump_state_valid = started.accepted \
		and game.flow == game.Flow.JUMP_BALL \
		and game.jump_ball_pending \
		and not game.game_clock_running \
		and not game.shot_clock_running \
		and game.game_clock_seconds == config.reg_period_minutes * 60.0
	var invalid_winner = rules.submit_opening_jump(game, "INVALID")
	var jumped = rules.submit_opening_jump(game, game.home.team_code)
	var live_valid = not invalid_winner.accepted and jumped.accepted \
		and game.flow == game.Flow.LIVE_BALL \
		and not game.jump_ball_pending \
		and game.possession_team_code == game.home.team_code \
		and game.game_clock_running \
		and game.shot_clock_running

	var before_advance = game.game_clock_seconds
	var shot_before = game.shot_clock_seconds
	var advanced = rules.advance_game_clock(game, 5.0)
	var advance_valid = advanced.accepted \
		and is_equal_approx(game.game_clock_seconds, before_advance - 5.0) \
		and is_equal_approx(game.shot_clock_seconds, shot_before - 5.0)
	var stopped = rules.stop_game_clock(game, "validator-stop")
	var stopped_snapshot = game.snapshot()
	var illegal_start = rules.start_game_clock(game)
	var illegal_advance = rules.advance_game_clock(game, 1.0)
	var stop_valid = stopped.accepted and not illegal_start.accepted \
		and not illegal_advance.accepted and game.snapshot() == stopped_snapshot

	var restart = rules.begin_restart(game, game.away.team_code, "violation")
	var inbound = rules.complete_inbound(game)
	var inbound_valid = restart.accepted and inbound.accepted \
		and game.flow == game.Flow.LIVE_BALL \
		and game.possession_team_code == game.away.team_code \
		and game.game_clock_running \
		and game.shot_clock_seconds == config.shot_clock_seconds
	var valid = pregame_valid and jump_state_valid and live_valid and advance_valid and stop_valid and inbound_valid
	_log("opening_pregame_rejections=" + str(pregame_valid))
	_log("opening_jump_clock_contract=" + str(jump_state_valid and live_valid))
	_log("clock_advance_stop=" + str(advance_valid and stop_valid))
	_log("inbound_starts_live_clock=" + str(inbound_valid))
	return _record("opening_and_clocks", valid)


func _test_shot_clock_and_restarts() -> bool:
	var setup = _new_game(config)
	if setup.game == null:
		return _record("shot_clock_and_restarts", false)
	var rules = setup.rules
	var game = setup.game
	if not _start_opening(rules, game, game.home.team_code):
		return _record("shot_clock_and_restarts", false)

	game.shot_clock_seconds = 10.0
	game.shot_clock_running = true
	var normal_reset = rules.reset_shot_clock(game, "change-of-possession")
	var changed = rules.change_possession(game, game.away.team_code, "turnover")
	var possession_reset = changed.accepted and game.possession_team_code == game.away.team_code \
		and game.shot_clock_seconds == config.shot_clock_seconds
	var offensive_reset = rules.reset_shot_clock(game, "offensive-rebound")
	var offensive_valid = offensive_reset.accepted \
		and game.shot_clock_seconds == config.offensive_rebound_shot_clock_seconds
	var stopped = rules.stop_game_clock(game, "dead-ball-reset")
	var dead_reset = rules.reset_shot_clock(game, "change-of-possession")
	var dead_valid = stopped.accepted and dead_reset.accepted \
		and not game.shot_clock_running and game.shot_clock_seconds == config.shot_clock_seconds

	var exp_setup = _new_game(config)
	var exp_rules = exp_setup.rules
	var exp_game = exp_setup.game
	var expiration_valid = false
	if _start_opening(exp_rules, exp_game, exp_game.home.team_code):
		exp_game.shot_clock_seconds = 1.0
		var expiration = exp_rules.advance_game_clock(exp_game, 1.0)
		expiration_valid = expiration.accepted \
			and exp_game.flow == exp_game.Flow.DEAD_BALL \
			and exp_game.restart_reason == "shot-clock-violation" \
			and exp_game.restart_team_code == exp_game.away.team_code \
			and not exp_game.game_clock_running
		var violation_restart = exp_rules.begin_restart(
			exp_game, exp_game.restart_team_code, exp_game.restart_reason, exp_game.restart_spot_name
		)
		var violation_inbound = exp_rules.complete_inbound(exp_game)
		expiration_valid = expiration_valid and violation_restart.accepted and violation_inbound.accepted

	var basket_setup = _new_game(config)
	var basket_rules = basket_setup.rules
	var basket_game = basket_setup.game
	var made_basket_valid = false
	if _start_opening(basket_rules, basket_game, basket_game.home.team_code):
		var made = basket_rules.resolve_field_goal_attempt(
			basket_game, basket_game.home.team_code, 3, true
		)
		made_basket_valid = made.accepted \
			and basket_game.home.score == 3 \
			and basket_game.flow == basket_game.Flow.THROW_IN_PENDING \
			and not basket_game.game_clock_running \
			and basket_game.restart_team_code == basket_game.away.team_code \
			and basket_rules.complete_inbound(basket_game).accepted

	var short_config = RulesConfigScript.short_game(0.25)
	var short_setup = _new_game(short_config)
	var short_rules = short_setup.rules
	var short_game = short_setup.game
	var short_clock_valid = false
	if _start_opening(short_rules, short_game, short_game.home.team_code):
		var initialized_shot = is_equal_approx(short_game.shot_clock_seconds, 15.0) \
			and not short_game.shot_clock_running
		short_rules.advance_game_clock(short_game, 5.0)
		var shot_stays_stopped = is_equal_approx(short_game.shot_clock_seconds, 15.0)
		var ended = short_rules.advance_game_clock(short_game, 30.0)
		var ended_valid = ended.accepted and short_game.game_clock_seconds == 0.0 \
			and short_game.flow == short_game.Flow.PERIOD_END
		var completed = short_rules.complete_period(short_game)
		short_clock_valid = initialized_shot and shot_stays_stopped and ended_valid \
			and completed.accepted and short_game.game_clock_seconds >= 0.0

	var valid = normal_reset.accepted and possession_reset and offensive_valid and dead_valid \
		and expiration_valid and made_basket_valid and short_clock_valid
	_log("shot_clock_resets=" + str(normal_reset.accepted and possession_reset and offensive_valid and dead_valid))
	_log("shot_clock_expiration_restart=" + str(expiration_valid))
	_log("made_basket_restart=" + str(made_basket_valid))
	_log("short_period_clock_interaction=" + str(short_clock_valid))
	return _record("shot_clock_and_restarts", valid)


func _test_fouls_and_substitutions() -> bool:
	var setup = _new_game(config)
	if setup.game == null:
		return _record("fouls_and_substitutions", false)
	var rules = setup.rules
	var game = setup.game
	if not _start_opening(rules, game, game.home.team_code):
		return _record("fouls_and_substitutions", false)
	var fouling_team = game.away
	var penalty_valid = true
	for index in range(5):
		var player_id = fouling_team.active_player_ids[index]
		var foul = rules.record_foul(game, fouling_team.team_code, player_id, "personal")
		var expected_penalty = index >= config.team_foul_penalty_regulation
		penalty_valid = penalty_valid and foul.accepted \
			and bool(foul.state_changes.get("penalty", false)) == expected_penalty
		if index < 4:
			var restart = rules.begin_restart(game, game.home.team_code, "foul")
			var inbound = rules.complete_inbound(game)
			penalty_valid = penalty_valid and restart.accepted and inbound.accepted
	if penalty_valid:
		var continue_play = rules.begin_restart(game, game.home.team_code, "foul")
		continue_play = continue_play.accepted and rules.complete_inbound(game).accepted
		var end_period = rules.advance_game_clock(game, game.game_clock_seconds)
		var complete = rules.complete_period(game)
		var next_period = rules.start_period(game)
		var next_inbound = rules.complete_inbound(game)
		penalty_valid = continue_play and end_period.accepted and complete.accepted \
			and next_period.accepted and next_inbound.accepted \
			and game.home.team_fouls_regulation[1] == 0 \
			and game.away.team_fouls_regulation[1] == 0

	var sixth_setup = _new_game(config)
	var sixth_rules = sixth_setup.rules
	var sixth_game = sixth_setup.game
	var foulout_valid = false
	if _start_opening(sixth_rules, sixth_game, sixth_game.home.team_code):
		var disqualified_id = sixth_game.home.active_player_ids[0]
		var increments_valid = true
		for index in range(config.disqualify_at):
			var result = sixth_rules.record_player_foul(
				sixth_game, sixth_game.home.team_code, disqualified_id
			)
			increments_valid = increments_valid and result.accepted
		var removed = disqualified_id in sixth_game.home.disqualified_ids \
			and disqualified_id not in sixth_game.home.active_player_ids
		var replacement_id = sixth_game.home.available_bench_ids[0]
		var replacement = sixth_rules.substitute_player(
			sixth_game, sixth_game.home.team_code, disqualified_id, replacement_id
		)
		foulout_valid = increments_valid and removed and replacement.accepted \
			and sixth_game.home.active_player_ids.size() == 5

	var no_bench_setup = _new_game(config)
	var deferred_foulout_valid = false
	if _start_opening(no_bench_setup.rules, no_bench_setup.game, no_bench_setup.game.home.team_code):
		var no_bench_team = no_bench_setup.game.home
		for bench_player_id in no_bench_team.available_bench_ids:
			no_bench_team.disqualified_ids[bench_player_id] = true
		var active_player_id: String = no_bench_team.active_player_ids[0]
		var last_foul
		for index in range(config.disqualify_at):
			last_foul = no_bench_setup.rules.record_player_foul(
				no_bench_setup.game, no_bench_team.team_code, active_player_id
			)
		deferred_foulout_valid = last_foul.accepted \
			and bool(last_foul.state_changes.get("disqualification_deferred", false)) \
			and active_player_id not in no_bench_team.disqualified_ids \
			and active_player_id in no_bench_team.active_player_ids \
			and no_bench_team.active_player_ids.size() == 5

	var sub_setup = _new_game(config)
	var sub_rules = sub_setup.rules
	var sub_game = sub_setup.game
	var substitution_valid = false
	if _start_opening(sub_rules, sub_game, sub_game.home.team_code):
		sub_rules.stop_game_clock(sub_game, "substitution-test")
		var active_before = sub_game.home.active_player_ids.duplicate()
		var bench_before = sub_game.home.available_bench_ids.duplicate()
		var invalid_out = sub_rules.substitute_player(
			sub_game, sub_game.home.team_code, "invalid-out", bench_before[0]
		)
		var invalid_in = sub_rules.substitute_player(
			sub_game, sub_game.home.team_code, active_before[0], "invalid-in"
		)
		var valid_sub = sub_rules.substitute_player(
			sub_game, sub_game.home.team_code, active_before[0], bench_before[0]
		)
		var duplicate = sub_rules.substitute_player(
			sub_game, sub_game.home.team_code, active_before[0], bench_before[0]
		)
		var disqualified_bench = sub_game.home.available_bench_ids[0]
		sub_game.home.disqualified_ids[disqualified_bench] = true
		var rejected_disqualified = sub_rules.substitute_player(
			sub_game, sub_game.home.team_code, sub_game.home.active_player_ids[0], disqualified_bench
		)
		substitution_valid = not invalid_out.accepted and not invalid_in.accepted \
			and valid_sub.accepted and not duplicate.accepted and not rejected_disqualified.accepted \
			and sub_game.home.active_player_ids.size() == 5 \
			and active_before.slice(1) + [bench_before[0]] == sub_game.home.active_player_ids
		substitution_valid = substitution_valid and bench_before[0] not in sub_game.home.available_bench_ids

	_log("regulation_team_foul_penalty=" + str(penalty_valid))
	_log("sixth_foul_disqualification_replacement=" + str(foulout_valid))
	_log("sixth_foul_without_replacement_preserves_lineup=" + str(deferred_foulout_valid))
	_log("substitution_boundaries=" + str(substitution_valid))
	return _record(
		"fouls_and_substitutions",
		penalty_valid and foulout_valid and deferred_foulout_valid and substitution_valid
	)


func _test_free_throws() -> bool:
	var setup = _new_game(config)
	if setup.game == null:
		return _record("free_throws", false)
	var rules = setup.rules
	var game = setup.game
	if not _start_opening(rules, game, game.home.team_code):
		return _record("free_throws", false)
	var invalid_start = rules.begin_free_throw_sequence(
		game, game.home.team_code, game.home.active_player_ids[0], 2
	)
	var foul = rules.record_foul(
		game, game.away.team_code, game.away.active_player_ids[0], "shooting"
	)
	var shooter = game.home.active_player_ids[0]
	var started = rules.begin_free_throw_sequence(game, game.home.team_code, shooter, 2)
	var first_make = rules.submit_free_throw_attempt(game, true)
	var progression = game.flow == game.Flow.FREE_THROW_PENDING \
		and game.pending_free_throws == 1 and game.home.score == 1
	var last_miss = rules.submit_free_throw_attempt(game, false)
	var missed_live = last_miss.accepted and game.home.score == 1 \
		and game.flow == game.Flow.LIVE_BALL and game.game_clock_running
	var extra_attempt = rules.submit_free_throw_attempt(game, true)
	var miss_valid = not invalid_start.accepted and foul.accepted and started.accepted \
		and first_make.accepted and progression and missed_live and not extra_attempt.accepted

	var made_setup = _new_game(config)
	var made_rules = made_setup.rules
	var made_game = made_setup.game
	var made_valid = false
	if _start_opening(made_rules, made_game, made_game.home.team_code):
		var shooting_foul = made_rules.record_foul(
			made_game, made_game.away.team_code, made_game.away.active_player_ids[0], "shooting"
		)
		var made_start = made_rules.begin_free_throw_sequence(
			made_game, made_game.home.team_code, made_game.home.active_player_ids[0], 1
		)
		var made_attempt = made_rules.submit_free_throw_attempt(made_game, true)
		made_valid = shooting_foul.accepted and made_start.accepted and made_attempt.accepted \
			and made_game.home.score == 1 \
			and made_game.flow == made_game.Flow.DEAD_BALL \
			and made_game.restart_team_code == made_game.away.team_code

	var and_one_setup = _new_game(config)
	var and_one_rules = and_one_setup.rules
	var and_one_game = and_one_setup.game
	var and_one_valid = false
	if _start_opening(and_one_rules, and_one_game, and_one_game.home.team_code):
		var and_one = and_one_rules.resolve_and_one(
			and_one_game,
			and_one_game.home.team_code,
			2,
			and_one_game.away.team_code,
			and_one_game.away.active_player_ids[0]
		)
		and_one_valid = and_one.accepted and and_one_game.home.score == 2 \
			and and_one_game.flow == and_one_game.Flow.DEAD_BALL \
			and and_one.state_changes.get("foul", {}).get("player_fouls", 0) == 1 \
			and and_one.consequence.get("type", "") == "and-one"
		and_one_valid = and_one_valid and and_one_rules.begin_free_throw_sequence(
			and_one_game, and_one_game.home.team_code, and_one_game.home.active_player_ids[0], 1
		).accepted

	_log("free_throw_sequence_progression=" + str(miss_valid))
	_log("made_free_throw_authoritative_score_restart=" + str(made_valid))
	_log("and_one_combined_rules_transition=" + str(and_one_valid))
	return _record("free_throws", miss_valid and made_valid and and_one_valid)


func _test_timeouts() -> bool:
	var setup = _new_game(config)
	if setup.game == null:
		return _record("timeouts", false)
	var rules = setup.rules
	var game = setup.game
	if not _start_opening(rules, game, game.home.team_code):
		return _record("timeouts", false)
	home_coaching.request_timeout()
	var used_before = game.home.timeouts_regulation_used
	var invalid_live = rules.request_timeout(game, game.away.team_code, false)
	var accepted = rules.request_timeout(game, game.home.team_code, true)
	var stopped = accepted.accepted and game.flow == game.Flow.TIMEOUT \
		and not game.game_clock_running and not game.shot_clock_running \
		and game.home.timeouts_regulation_used == used_before + 1 \
		and not home_coaching.timeout_requested
	var resumed = rules.resume_after_timeout(game)
	var resume_valid = resumed.accepted and game.flow == game.Flow.DEAD_BALL \
		and game.restart_team_code == game.home.team_code
	var inbound = rules.begin_restart(game, game.restart_team_code, "timeout", game.restart_spot_name)
	var inbound_result = rules.complete_inbound(game)
	var inbound_valid = inbound.accepted and inbound_result.accepted \
		and game.flow == game.Flow.LIVE_BALL and game.possession_team_code == game.home.team_code

	var pending_setup = _new_game(config)
	var pending_rules = pending_setup.rules
	var pending_game = pending_setup.game
	var pending_valid = false
	if _start_opening(pending_rules, pending_game, pending_game.home.team_code):
		var restart = pending_rules.begin_restart(pending_game, pending_game.away.team_code, "violation")
		var timeout = pending_rules.request_timeout(pending_game, pending_game.home.team_code)
		var resume = pending_rules.resume_after_timeout(pending_game)
		var timeout_restart = pending_rules.begin_restart(
			pending_game, pending_game.restart_team_code, "timeout", pending_game.restart_spot_name
		)
		var throw_in = pending_rules.complete_inbound(pending_game)
		pending_valid = restart.accepted and timeout.accepted and resume.accepted \
			and pending_game.possession_team_code == pending_game.away.team_code \
			and timeout_restart.accepted and throw_in.accepted

	var inventory_setup = _new_game(config)
	var inventory_rules = inventory_setup.rules
	var inventory_game = inventory_setup.game
	var inventory_valid = false
	if _start_opening(inventory_rules, inventory_game, inventory_game.home.team_code):
		inventory_game.home.timeouts_regulation_used = config.timeouts_regulation
		var before = inventory_game.snapshot()
		var exhausted = inventory_rules.request_timeout(
			inventory_game, inventory_game.home.team_code, true
		)
		inventory_valid = not exhausted.accepted and before == inventory_game.snapshot()

	var valid = not invalid_live.accepted and stopped and resume_valid and inbound_valid \
		and pending_valid and inventory_valid
	_log("timeout_request_resume=" + str(stopped and resume_valid))
	_log("timeout_restart_preserved=" + str(pending_valid))
	_log("timeout_inventory_rejection=" + str(inventory_valid))
	return _record("timeouts", valid)


func _test_periods_and_overtime() -> bool:
	var untied_setup = _new_game(config)
	var untied_rules = untied_setup.rules
	var untied_game = untied_setup.game
	var untied_valid = false
	if _start_opening(untied_rules, untied_game, untied_game.home.team_code):
		var score = untied_rules.apply_controlled_score(untied_game, untied_game.home.team_code, 2)
		untied_valid = score.accepted
		for period in range(4):
			if period > 0:
				untied_valid = untied_valid and _start_next_period(untied_rules, untied_game)
			untied_valid = untied_valid and _end_current_period(untied_rules, untied_game)
		untied_valid = untied_valid and untied_game.final \
			and untied_game.winner_team_code == untied_game.home.team_code

	var unlimited_setup = _new_game(config)
	var unlimited_rules = unlimited_setup.rules
	var unlimited_game = unlimited_setup.game
	var unlimited_valid = _finish_regulation_tied(unlimited_rules, unlimited_game)
	for _overtime in range(4):
		unlimited_valid = unlimited_valid and _start_next_period(unlimited_rules, unlimited_game)
		unlimited_valid = unlimited_valid and _end_current_period(unlimited_rules, unlimited_game)
		unlimited_valid = unlimited_valid and not unlimited_game.final
	unlimited_valid = unlimited_valid and unlimited_game.overtime_number == 5
	unlimited_valid = unlimited_valid and _start_next_period(unlimited_rules, unlimited_game)
	var lead = unlimited_rules.apply_controlled_score(
		unlimited_game, unlimited_game.home.team_code, 2
	)
	unlimited_valid = unlimited_valid and lead.accepted \
		and _end_current_period(unlimited_rules, unlimited_game) \
		and unlimited_game.final and not unlimited_game.overtime_cap_resolved

	var reference_config = RulesConfigScript.short_game(8.0)
	reference_config.overtime_resolution_policy = \
		RulesConfigScript.OvertimeResolutionPolicy.REFERENCE_THREE_OT_FORCED_HOME_WIN
	var reference_setup = _new_game(reference_config)
	var reference_rules = reference_setup.rules
	var reference_game = reference_setup.game
	var reference_valid = _finish_regulation_tied(reference_rules, reference_game)
	for _overtime in range(3):
		reference_valid = reference_valid and _start_next_period(reference_rules, reference_game)
		reference_valid = reference_valid and _end_current_period(reference_rules, reference_game)
		if _overtime < 2:
			reference_valid = reference_valid and not reference_game.final
	reference_valid = reference_valid and reference_game.final \
		and reference_game.home.score == 1 and reference_game.away.score == 0 \
		and reference_game.overtime_cap_resolved \
		and reference_game.terminal_score_adjustments.size() == 1
	if reference_valid:
		var adjustment = reference_game.terminal_score_adjustments[0]
		reference_valid = adjustment.type == "reference_overtime_forced_home_win" \
			and adjustment.team_code == reference_game.home.team_code \
			and int(adjustment.points) == 1 and not bool(adjustment.player_stat_credit)

	var invalid_policy = RulesConfigScript.short_game(8.0)
	invalid_policy.overtime_resolution_policy = 99
	var invalid_config_rejected = not invalid_policy.validate_config().is_empty()
	var invalid_compat_cap = RulesConfigScript.short_game(8.0)
	invalid_compat_cap.overtime_resolution_policy = \
		RulesConfigScript.OvertimeResolutionPolicy.REFERENCE_THREE_OT_FORCED_HOME_WIN
	invalid_compat_cap.overtime_cap = 2
	invalid_config_rejected = invalid_config_rejected \
		and not invalid_compat_cap.validate_config().is_empty()
	var overtime_rules_valid = _test_overtime_fouls_and_timeouts()

	_log("regulation_endings=" + str(untied_valid and unlimited_game.phase == "final"))
	_log("unlimited_overtime_beyond_three=" + str(unlimited_valid))
	_log("reference_three_ot_adjustment=" + str(reference_valid))
	_log("invalid_overtime_policy_rejected=" + str(invalid_config_rejected))
	_log("overtime_fouls_timeouts=" + str(overtime_rules_valid))
	return _record("periods_and_overtime", untied_valid and unlimited_valid \
		and reference_valid and invalid_config_rejected and overtime_rules_valid)


func _test_overtime_fouls_and_timeouts() -> bool:
	var setup = _new_game(config)
	var rules = setup.rules
	var game = setup.game
	if not _finish_regulation_tied(rules, game) or not _start_next_period(rules, game):
		return false
	var team_fouls_valid = true
	for index in range(4):
		var player_id = game.away.active_player_ids[index]
		var foul = rules.record_foul(game, game.away.team_code, player_id, "personal")
		team_fouls_valid = team_fouls_valid and foul.accepted \
			and bool(foul.state_changes.get("penalty", false)) == (index == 3)
		if index < 3:
			var restart = rules.begin_restart(game, game.home.team_code, "foul")
			var inbound = rules.complete_inbound(game)
			team_fouls_valid = team_fouls_valid and restart.accepted and inbound.accepted
	if game.away.team_fouls_overtime.size() != 1 \
	or int(game.away.team_fouls_overtime[0]) != 4:
		team_fouls_valid = false
	var restart_after_foul = rules.begin_restart(game, game.home.team_code, "foul")
	var inbound_after_foul = rules.complete_inbound(game)
	var end_overtime = rules.advance_game_clock(game, game.game_clock_seconds)
	var overtime_completed = rules.complete_period(game)
	var next_overtime = _start_next_period(rules, game)
	var reset_valid = restart_after_foul.accepted and inbound_after_foul.accepted \
		and end_overtime.accepted and overtime_completed.accepted and next_overtime \
		and game.overtime_number == 2 and game.away.team_fouls_overtime.size() == 1
	var next_foul = rules.record_foul(
		game, game.away.team_code, game.away.active_player_ids[0], "personal"
	)
	reset_valid = reset_valid and next_foul.accepted \
		and game.away.team_fouls_overtime.size() == 2 \
		and int(game.away.team_fouls_overtime[1]) == 1
	var timeout_valid = rules.begin_restart(game, game.home.team_code, "foul").accepted \
		and rules.complete_inbound(game).accepted
	for _timeout_index in range(config.timeouts_overtime):
		var timeout = rules.request_timeout(game, game.home.team_code, true)
		var resumed = rules.resume_after_timeout(game)
		var restart = rules.begin_restart(
			game, game.restart_team_code, "timeout", game.restart_spot_name
		)
		var inbound = rules.complete_inbound(game)
		timeout_valid = timeout_valid and timeout.accepted and resumed.accepted \
			and restart.accepted and inbound.accepted
	var timeout_snapshot = game.snapshot()
	var exhausted_timeout = rules.request_timeout(game, game.home.team_code, true)
	timeout_valid = timeout_valid and game.home.timeouts_overtime_used == config.timeouts_overtime \
		and not exhausted_timeout.accepted and game.snapshot() == timeout_snapshot
	return team_fouls_valid and reset_valid and timeout_valid


func _test_final_and_determinism() -> bool:
	var first_setup = _new_game(config)
	var second_setup = _new_game(config)
	if first_setup.game == null or second_setup.game == null:
		return _record("final_and_determinism", false)
	var first_rules = first_setup.rules
	var first = first_setup.game
	var second_rules = second_setup.rules
	var second = second_setup.game
	var deterministic = _start_opening(first_rules, first, first.home.team_code) \
		and _start_opening(second_rules, second, second.home.team_code)
	deterministic = deterministic and first_rules.apply_controlled_score(
		first, first.home.team_code, 2
	).accepted and second_rules.apply_controlled_score(second, second.home.team_code, 2).accepted
	deterministic = deterministic and first_rules.advance_game_clock(first, 9.0).accepted \
		and second_rules.advance_game_clock(second, 9.0).accepted \
		and first.snapshot() == second.snapshot()

	var final_setup = _new_game(config)
	var final_rules = final_setup.rules
	var final_game = final_setup.game
	var final_valid = false
	if _start_opening(final_rules, final_game, final_game.home.team_code):
		final_rules.apply_controlled_score(final_game, final_game.home.team_code, 2)
		for period in range(4):
			if period > 0:
				_start_next_period(final_rules, final_game)
			_end_current_period(final_rules, final_game)
		var before = final_game.snapshot()
		var rejected = [
			final_rules.apply_controlled_score(final_game, final_game.home.team_code, 1),
			final_rules.start_game_clock(final_game),
			final_rules.stop_game_clock(final_game),
			final_rules.advance_game_clock(final_game, 1.0),
			final_rules.change_possession(final_game, final_game.away.team_code, "controlled"),
			final_rules.reset_shot_clock(final_game, "change-of-possession"),
			final_rules.complete_period(final_game),
		]
		final_valid = final_game.final
		for transition in rejected:
			final_valid = final_valid and not transition.accepted
		final_valid = final_valid and final_game.snapshot() == before

	_log("controlled_transition_determinism=" + str(deterministic))
	_log("final_state_is_immutable=" + str(final_valid))
	return _record("final_and_determinism", deterministic and final_valid)


func _new_game(rules_config):
	var rules = RulesServiceScript.new()
	rules.set_repository(repository)
	var initialized = rules.initialize_game(
		home_roster, away_roster, home_coaching, away_coaching, rules_config
	)
	if initialized.game == null:
		_log("game_initialization_issues=" + str(initialized.issues))
	return {"rules": rules, "game": initialized.game}


func _start_opening(rules, game, winner: String) -> bool:
	var start = rules.start_period(game)
	var jump = rules.submit_opening_jump(game, winner)
	return start.accepted and jump.accepted


func _start_next_period(rules, game) -> bool:
	var start = rules.start_period(game)
	if not start.accepted:
		return false
	if game.flow == game.Flow.JUMP_BALL:
		var jump = rules.submit_overtime_jump(game, game.home.team_code)
		return jump.accepted and game.game_clock_running
	if game.flow == game.Flow.THROW_IN_PENDING:
		var inbound = rules.complete_inbound(game)
		return inbound.accepted and game.game_clock_running \
			and not game.possession_team_code.is_empty()
	return false


func _end_current_period(rules, game) -> bool:
	if game.flow != game.Flow.LIVE_BALL or not game.game_clock_running:
		return false
	var clock = rules.advance_game_clock(game, game.game_clock_seconds)
	if not clock.accepted or game.flow != game.Flow.PERIOD_END:
		return false
	return rules.complete_period(game).accepted


func _finish_regulation_tied(rules, game) -> bool:
	if not _start_opening(rules, game, game.home.team_code):
		return false
	for period in range(4):
		if period > 0 and not _start_next_period(rules, game):
			return false
		if not _end_current_period(rules, game):
			return false
	return game.phase == "overtime" and game.overtime_number == 1 \
		and game.flow == game.Flow.OVERTIME_START \
		and game.jump_ball_pending and not game.game_clock_running


func _record(name: String, passed: bool) -> bool:
	results[name] = passed
	_log(name + "=" + str(passed))
	return passed


func _finish(passed: bool, message: String = "") -> void:
	if not message.is_empty():
		_log(message)
	_log("PHASE 4A RESULT: " + ("PASS" if passed else "FAIL"))
	if log_file != null:
		log_file.flush()
		log_file.close()
	if not passed:
		push_error("PHASE 4A RESULT: FAIL")
	get_tree().quit()


func _log(message: String) -> void:
	print(message)
	if log_file != null:
		log_file.store_line(message)
		log_file.flush()
