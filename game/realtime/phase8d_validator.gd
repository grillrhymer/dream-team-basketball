extends Node

const Controller = preload("res://game/realtime/real_time_game_controller.gd")
const Factory = preload("res://game/presentation/sandbox_game_factory.gd")
const Config = preload("res://game/models/rules_config.gd")
const WATCHDOG := 60000

var log_file: FileAccess
var failure := ""
var metrics: Dictionary = {}
var run_id := ""


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	log_file = FileAccess.open("res://phase8d_validation_current.log", FileAccess.WRITE)
	if log_file == null:
		push_error("Cannot open Phase 8D validation artifact: %s" % error_string(FileAccess.get_open_error()))
		get_tree().quit(1)
		return
	run_id = "%s-pid%d" % [Time.get_datetime_string_from_system(), OS.get_process_id()]
	log_file.store_line("PHASE8D START " + run_id)
	log_file.flush()
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_finish("Repository unavailable.")
		return
	var inputs = Factory.build_inputs(repository)
	if inputs.has("error"):
		_finish(String(inputs.error))
		return
	var a = _make(inputs, repository)
	var b = _make(inputs, repository)
	if a == null or b == null:
		_finish(failure)
		return
	if not _assert(a.game_authority.game.flow == a.game_authority.game.Flow.PRE_GAME, "Configuration must leave a real jump pending."):
		_finish(failure)
		return
	if not _assert(a.start_game().accepted and b.start_game().accepted, "Start failed."):
		_finish(failure)
		return
	if not _assert(a.game_authority.game.opening_tip_winner_team_code == a.game_authority.game.possession_team_code and a.game_authority.random_draw_count() == 1, "Opening jump was not sampled."):
		_finish(failure)
		return
	a.set_paused(true)
	var paused_before = JSON.stringify(a.snapshot())
	a.advance_ticks(100)
	a._physics_process(3.0)
	if not _assert(JSON.stringify(a.snapshot()) == paused_before, "Pause consumed ticks or randomness."):
		_finish(failure)
		return
	a.set_paused(false)
	for multiplier in [1.0, 2.0, 4.0]:
		a.set_speed(multiplier)
		var before_tick = a.tick_index
		var before_clock: float = a.game_authority.game.game_clock_seconds
		a._physics_process(1.0 / 60.0)
		if not _assert(a.tick_index - before_tick == int(multiplier), "Speed did not scale fixed-tick throughput."):
			_finish(failure)
			return
		if not _assert(absf(before_clock - a.game_authority.game.game_clock_seconds - multiplier / 60.0) < 0.000001, "Speed did not scale authoritative clock."):
			_finish(failure)
			return
		b.advance_ticks(int(multiplier))
	a.set_speed(1.0)
	if not _assert(JSON.stringify(a.snapshot()) == JSON.stringify(b.snapshot()), "Speed or pause changed deterministic state."):
		_finish(failure)
		return
	var game = a.game_authority.game
	var clock = game.game_clock_seconds
	var timeout = a.request_timeout(game.possession_team_code, true)
	if not _assert(timeout.accepted, "Controlled timeout rejected: " + String(timeout.get("error", ""))):
		_finish(failure)
		return
	a.advance_ticks(20)
	if not _assert(game.game_clock_seconds == clock, "Clock advanced during timeout."):
		_finish(failure)
		return
	if not _assert(a.update_coaching(game.home.team_code, inputs.home_coaching).accepted, "Stoppage coaching rejected."):
		_finish(failure)
		return
	if not _assert(a.resume_after_timeout().accepted, "Timeout resume failed."):
		_finish(failure)
		return
	# Reproduce the same timeout path in the second deterministic run.
	b.request_timeout(b.game_authority.game.possession_team_code, true)
	b.advance_ticks(20)
	b.update_coaching(b.game_authority.game.home.team_code, inputs.home_coaching)
	b.resume_after_timeout()
	var active_inbound: Dictionary = {}
	var inbound_reasons: Dictionary = {}
	for i in range(WATCHDOG):
		if game.flow == game.Flow.THROW_IN_PENDING:
			if active_inbound.is_empty():
				active_inbound = {
					"reason": game.restart_reason, "clock": game.game_clock_seconds,
					"shot": game.shot_clock_seconds, "events": a.game_authority.gameplay_events.size(),
					"flight": false, "receiver": "",
				}
			if a.world.ball.state == "PASS_FLIGHT":
				active_inbound.flight = true
				active_inbound.receiver = a.world.ball.pass_receiver_id
		a.advance_ticks(1)
		b.advance_ticks(1)
		if not a.error.is_empty() or not b.error.is_empty():
			_finish("Runtime error: " + a.error + " " + b.error)
			return
		if not active_inbound.is_empty():
			if game.flow == game.Flow.THROW_IN_PENDING:
				if not _assert(game.game_clock_seconds == active_inbound.clock and game.shot_clock_seconds == active_inbound.shot and a.game_authority.gameplay_events.size() == active_inbound.events, "Full-game inbound changed clocks or emitted completion before the catch."):
					_finish(failure)
					return
			elif game.flow == game.Flow.LIVE_BALL:
				var catch_kinds: Array = []
				for event in a.game_authority.gameplay_events.slice(active_inbound.events):
					catch_kinds.append(event.kind)
				if not _assert(active_inbound.flight and a.world.ball.owner_id == active_inbound.receiver and "inbound" in catch_kinds and "pass_completed" in catch_kinds, "Full-game inbound did not resolve on the receiver's catch."):
					_finish(failure)
					return
				var reason = String(active_inbound.reason)
				inbound_reasons[reason] = int(inbound_reasons.get(reason, 0)) + 1
				active_inbound.clear()
			else:
				_finish("Full-game inbound left pending flow without a catch.")
				return
		if i % 200 == 0:
			var issues = a.world.validate_invariants()
			if not issues.is_empty():
				_finish("World invariant: " + "; ".join(issues))
				return
		if a.game_authority.game.final and b.game_authority.game.final:
			break
	if not _assert(a.game_authority.game.final and b.game_authority.game.final, "Full-game watchdog expired: %s %s clock=%s score=%s world=%s" % [game.phase, game.overtime_number, game.game_clock_seconds, a.game_authority.score_map(), a.world.world_phase]):
		_finish(failure)
		return
	if not _assert(JSON.stringify(a.snapshot()) == JSON.stringify(b.snapshot()), "Full game is not deterministic."):
		_finish(failure)
		return
	var snapshot = a.snapshot()
	var kinds: Array = []
	for event in snapshot.gameplay_events:
		kinds.append(event.kind)
	if not _assert(kinds.count("game_start") == 1 and kinds.count("game_final") == 1 and kinds.count("period_end") >= 4 and kinds.count("period_start") >= 4 and "jump_ball" in kinds, "Lifecycle events missing."):
		_finish(failure)
		return
	var field_goals_made := 0
	var field_goals_attempted := 0
	var personal_fouls_committed := 0
	var free_throw_attempts_committed := 0
	for team in [game.home, game.away]:
		var totals = a.game_authority.box_score.team_totals(team.team_code)
		field_goals_made += int(totals.fgm)
		field_goals_attempted += int(totals.fga)
		personal_fouls_committed += int(totals.personal_fouls)
		free_throw_attempts_committed += int(totals.fta)
		var sum := 0
		for points in snapshot.period_scores[team.team_code]:
			sum += int(points)
		var expected_seconds = 4.0 * game.config.reg_period_minutes * 60.0 + game.overtime_number * game.config.ot_minutes * 60.0
		if not _assert(sum == team.score and totals.points == team.score and absf(float(totals.minutes) - expected_seconds * 5.0 / 60.0) < 0.0001, "Score, periods, or minutes do not reconcile."):
			_finish(failure)
			return
	var audit: Dictionary = a.game_authority.resolution_audit
	if not _assert(
		int(audit.shot_foul_commits) + int(audit.non_shooting_foul_commits)
			== personal_fouls_committed
		and int(audit.free_throw_commits) == free_throw_attempts_committed,
		"Foul/free-throw audit did not reconcile with personal-foul and FTA totals."
	):
		_finish(failure)
		return
	if not _assert(field_goals_attempted > field_goals_made and field_goals_made > 0 and "shot_attempt" in kinds and "shot_made" in kinds and "shot_missed" in kinds, "Full game must include authoritative made and missed field goals."):
		_finish(failure)
		return
	for reason in ["made-basket", "free-throw", "quarter-start", "timeout"]:
		if not _assert(inbound_reasons.has(reason), "Full game did not exercise the " + reason + " inbound."):
			_finish(failure)
			return
	if not _assert(snapshot.winner == (game.home.team_code if game.home.score > game.away.score else game.away.team_code) and not a.completion_result.is_empty(), "Final result/winner mismatch."):
		_finish(failure)
		return
	if not _boundaries(inputs, repository):
		_finish(failure)
		return
	if not _coaching_checkpoints(inputs, repository):
		_finish(failure)
		return
	metrics["full_game"] = {
		"seed": snapshot.seed,
		"ticks": snapshot.tick_index,
		"score": snapshot.score,
		"winner": snapshot.winner,
		"period_scores": snapshot.period_scores,
		"overtimes": game.overtime_number,
		"event_count": snapshot.gameplay_events.size(),
		"outcome_count": a.game_authority.outcomes.size(),
		"random_draw_count": snapshot.random_draw_count,
		"coaching_update_count": snapshot.coaching_update_count,
		"inbound_reasons": inbound_reasons,
		"team_totals": snapshot.box_score.team_totals,
	}
	a.free()
	b.free()
	_finish("")


func _boundaries(inputs: Dictionary, repository) -> bool:
	var c = _make(inputs, repository)
	if c == null or not c.start_game().accepted:
		return _assert(false, "Boundary setup failed.")
	var game = c.game_authority.game
	if not _assert(not c.update_coaching(game.home.team_code, inputs.home_coaching).accepted, "Live coaching update was accepted."):
		return false
	var losing_team: String = game.possession_team_code
	game.shot_clock_seconds = 0.001
	c.advance_ticks(1)
	var kinds: Array = []
	for event in c.game_authority.gameplay_events:
		kinds.append(event.kind)
	if not _assert(game.restart_team_code == game.opponent_team_code(losing_team) and "shot_clock_violation" in kinds and game.flow == game.Flow.THROW_IN_PENDING, "Shot-clock violation did not initiate a throw-in."):
		return false
	if not _await_inbound(c, "shot clock"):
		return false
	var offense_code: String = game.possession_team_code
	var fouler: String = c.world.ball.owner_id
	var opponent = game.team_state(game.opponent_team_code(offense_code))
	var foul = c.game_authority.apply_non_shooting_foul(offense_code, fouler, offense_code, opponent.active_player_ids[0])
	if not _assert(foul.accepted and game.flow == game.Flow.THROW_IN_PENDING, "Offensive foul did not leave an inbound pending."):
		return false
	c.world._resolve_authoritative_stoppage(fouler)
	if not _await_inbound(c, "offensive foul"):
		return false
	var team = game.team_state(game.possession_team_code)
	var out: String = team.active_player_ids[0]
	var incoming: String = team.available_bench_ids[0]
	if not _assert(not c.substitute_player(team.team_code, out, incoming).accepted, "Live substitution was accepted."):
		return false
	if not _assert(c.request_timeout(team.team_code, true).accepted and c.substitute_player(team.team_code, out, incoming).accepted, "Legal timeout substitution failed."):
		return false
	if not _assert(c.world.validate_invariants().is_empty(), "Timeout substitution left an invalid world."):
		return false
	if not _assert(c.resume_after_timeout().accepted and c.world.validate_invariants().is_empty(), "Substitution did not synchronize the world."):
		return false
	if not _await_inbound(c, "timeout"):
		return false
	c.free()

	var ot = _make(inputs, repository)
	if ot == null:
		return false
	ot.game_authority.game.config.reg_period_minutes = 1.0 / 60.0
	ot.game_authority.game.config.ot_minutes = 1.5
	if not ot.start_game().accepted:
		return _assert(false, "Overtime setup failed.")
	for i in range(WATCHDOG):
		ot.advance_ticks(1)
		if not ot.error.is_empty():
			return _assert(false, "Overtime runtime error: " + ot.error)
		if ot.game_authority.game.final:
			break
	var final_game = ot.game_authority.game
	var ot_scores = ot.game_authority.box_score.period_scores
	if not _assert(
		final_game.final and final_game.overtime_number > 0 and final_game.overtime_number <= 2,
		"Overtime did not reach a rules-declared final within two periods: final=%s period=%d overtime=%d score=%s clock=%.3f ticks=%d flow=%s."
		% [
			final_game.final,
			final_game.period_index,
			final_game.overtime_number,
			JSON.stringify(ot.game_authority.score_map()),
			final_game.game_clock_seconds,
			ot.tick_index,
			final_game.flow,
		]
	):
		return false
	for code in ot_scores:
		if not _assert(ot_scores[code].size() == 4 + final_game.overtime_number, "Scoreless overtime period bucket missing."):
			return false
	var ot_points := 0
	for code in ot_scores:
		for i in range(4, ot_scores[code].size()):
			ot_points += int(ot_scores[code][i])
	if not _assert(ot_points > 0 and ot_points == final_game.home.score + final_game.away.score, "Overtime scoring did not use overtime period buckets."):
		return false
	metrics["overtime_game"] = {
		"ticks": ot.tick_index,
		"overtimes": final_game.overtime_number,
		"score": ot.game_authority.score_map(),
		"winner": final_game.winner_team_code,
		"period_scores": ot_scores.duplicate(true),
	}
	ot.free()
	return true


func _coaching_checkpoints(inputs: Dictionary, repository) -> bool:
	var c = _make(inputs, repository)
	if c == null:
		return false
	var game = c.game_authority.game
	game.config.reg_period_minutes = 1.0 / 60.0
	var home = game.home.coaching.copy_state()
	var away = game.away.coaching.copy_state()
	home.set_defense("prop")
	away.set_defense("perim")
	if not _assert(c.update_coaching(game.home.team_code, home).accepted and c.update_coaching(game.away.team_code, away).accepted and c.start_game().accepted, "Coaching checkpoint setup failed."):
		return false
	for i in range(120):
		c.advance_ticks(1)
		if game.period_index == 1:
			break
	if not _assert(game.period_index == 1 and c.coaching_update_count == 1 and game.away.coaching.defensive_emphasis == "balanced" and game.home.coaching.defensive_emphasis == "prop", "Period break did not update only the CPU team."):
		return false
	if not _assert(c.world.team_controllers[game.away.team_code].coaching == game.away.coaching, "CPU coaching was not applied to the world."):
		return false
	c.advance_ticks(1)
	if not _await_inbound(c, "quarter start"):
		return false
	if not _assert(c.request_timeout(game.possession_team_code, true).accepted, "Coaching timeout setup failed."):
		return false
	var shooter: String = game.home.active_player_ids[0]
	if not _assert(c.game_authority.box_score.record(game.home.team_code, shooter, {"fga": 6, "three_attempted": 6}), "Coaching statistics setup failed."):
		return false
	var draws = c.game_authority.random_draw_count()
	if not _assert(c.resume_after_timeout().accepted and c.coaching_update_count == 2 and game.away.coaching.defensive_emphasis == "perim" and game.home.coaching.defensive_emphasis == "prop" and c.game_authority.random_draw_count() == draws, "Timeout checkpoint did not use box-score data without overwriting user coaching."):
		return false
	if not _await_inbound(c, "coaching timeout"):
		return false
	if not _assert(c.set_cpu_controlled(game.away.team_code, false).accepted and c.set_cpu_controlled(game.home.team_code, true).accepted and c.request_timeout(game.possession_team_code, true).accepted and c.resume_after_timeout().accepted and game.home.coaching.defensive_emphasis == "balanced" and game.away.coaching.defensive_emphasis == "perim", "Changing CPU control did not preserve the newly user-controlled team."):
		return false
	if not _await_inbound(c, "swapped coaching timeout"):
		return false
	metrics["coaching_checkpoints"] = {"period_break": "CPU balanced; user prop", "timeout_resume": "CPU perim from opponent three-point attempts; user prop", "rng_draws_at_resume": 0}
	c.free()
	return true


func _await_inbound(c, label: String) -> bool:
	var game = c.game_authority.game
	if not _assert(game.flow == game.Flow.THROW_IN_PENDING and not game.game_clock_running and not game.shot_clock_running, label + ": throw-in was not pending with stopped clocks."):
		return false
	var clock: float = game.game_clock_seconds
	var shot_clock: float = game.shot_clock_seconds
	var events_before: int = c.game_authority.gameplay_events.size()
	var saw_flight := false
	var receiver := ""
	for i in range(950):
		c.advance_ticks(1)
		if not c.error.is_empty():
			return _assert(false, label + ": " + c.error)
		if c.world.ball.state == "PASS_FLIGHT":
			saw_flight = true
			receiver = c.world.ball.pass_receiver_id
		if game.flow == game.Flow.LIVE_BALL:
			break
		if not _assert(game.flow == game.Flow.THROW_IN_PENDING and game.game_clock_seconds == clock and game.shot_clock_seconds == shot_clock and c.game_authority.gameplay_events.size() == events_before, label + ": clock or inbound event advanced before the catch."):
			return false
	if not _assert(saw_flight and game.flow == game.Flow.LIVE_BALL and c.world.ball.owner_id == receiver and game.game_clock_seconds == clock and game.shot_clock_running == (clock > 24.0), label + ": inbound did not become live on the catch."):
		return false
	var new_kinds: Array = []
	for event in c.game_authority.gameplay_events.slice(events_before):
		new_kinds.append(event.kind)
	return _assert("inbound" in new_kinds and "pass_completed" in new_kinds, label + ": catch did not record inbound and pass events.")


func _make(inputs: Dictionary, repository):
	var controller = Controller.new()
	add_child(controller)
	controller.set_physics_process(false)
	var config = Config.short_game(0.75)
	config.ot_minutes = 0.75
	var issues = controller.configure(inputs.home_roster, inputs.away_roster, repository, inputs.home_coaching, inputs.away_coaching, 80123, config)
	if not issues.is_empty():
		failure = "; ".join(issues)
		controller.free()
		return null
	return controller


func _assert(condition: bool, message: String) -> bool:
	if not condition:
		failure = message
	return condition


func _finish(message: String) -> void:
	var text = "PHASE8D PASS deterministic full game, overtime, clocks, pause, speed, inbounds, timeout, CPU coaching, substitutions, events and reconciliation" if message.is_empty() else "PHASE8D FAIL " + message
	var boundary_status = "PHASE8D BOUNDARIES: Released-shot clock-boundary behavior is covered by Phase 8E2 focused tests."
	log_file.store_line(text)
	log_file.store_line(boundary_status)
	if message.is_empty():
		log_file.store_line("PHASE8D_METRICS=" + JSON.stringify(metrics))
	log_file.store_line("PHASE8D END " + run_id)
	log_file.flush()
	var write_error = log_file.get_error()
	log_file.close()
	if write_error != OK:
		push_error("Cannot write Phase 8D validation artifact: %s" % error_string(write_error))
		get_tree().quit(1)
		return
	print(text)
	get_tree().quit(0 if message.is_empty() else 1)
