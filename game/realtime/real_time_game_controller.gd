class_name RealTimeGameController
extends Node

signal state_changed
signal event_emitted(event: Dictionary)
signal game_completed(result: Dictionary)

const WorldScript = preload("res://game/realtime/real_time_court_world.gd")
const RotationScript = preload("res://game/simulation/rotation_service.gd")
const SelectorScript = preload("res://game/simulation/player_selector.gd")
const ConfigScript = preload("res://game/models/rules_config.gd")
const CoachingServiceScript = preload("res://coaching/coaching_service.gd")
const CoachingContextScript = preload("res://coaching/models/coaching_context.gd")
const STEP := 1.0 / 60.0

var world
var game_authority
var completion_result: Dictionary = {}
var started := false
var paused := false
var speed := 1.0
var seed := 80123
var tick_index := 0
var error := ""
var execution_mode := "REAL_TIME"
var cpu_team_codes: Array[String] = []
var coaching_update_count := 0
var _accumulator := 0.0
var _profiles: Dictionary = {}
var _rotation = RotationScript.new()
var _emitted_events := 0
var _coaching_service
var _cpu_previous_opponent_fga: Dictionary = {}
var _period_end_shot_pending := false


func configure(home_roster, away_roster, repository, home_coaching = null, away_coaching = null, seed: int = 80123, rules_config = null) -> Array[String]:
	if world != null:
		_release_rules()
		world.free()
	world = null
	game_authority = null
	started = false
	paused = false
	speed = 1.0
	self.seed = seed
	tick_index = 0
	error = ""
	_accumulator = 0.0
	_emitted_events = 0
	completion_result.clear()
	_profiles.clear()
	cpu_team_codes.clear()
	_cpu_previous_opponent_fga.clear()
	coaching_update_count = 0
	_period_end_shot_pending = false
	if rules_config == null:
		rules_config = ConfigScript.authentic()
	if rules_config.overtime_resolution_policy != ConfigScript.OvertimeResolutionPolicy.UNLIMITED_UNTIL_WINNER:
		return ["Real-Time games require unlimited overtime without a forced winner."]
	world = WorldScript.new()
	world.set_simulation_enabled(false)
	add_child(world)
	var issues: Array[String] = world.configure(home_roster, away_roster, repository, true, home_coaching, away_coaching, seed, true, rules_config, true)
	if not issues.is_empty():
		return issues
	game_authority = world.game_authority
	_coaching_service = CoachingServiceScript.new()
	_coaching_service.set_repository(repository)
	var selector = SelectorScript.new()
	selector.set_repository(repository)
	for team in [game_authority.game.home, game_authority.game.away]:
		_profiles[team.team_code] = selector.profiles_for_roster(team.roster)
		world.team_controllers[team.team_code].coaching = team.coaching
	set_cpu_controlled(game_authority.game.away.team_code, true)
	return []


func _exit_tree() -> void:
	_release_rules()


func _release_rules() -> void:
	if world != null and world.game_authority != null and world.game_authority.rules != null:
		world.game_authority.rules.free()
		world.game_authority.rules = null
	if _coaching_service != null:
		_coaching_service.free()
		_coaching_service = null


func set_cpu_controlled(team_code: String, enabled: bool) -> Dictionary:
	if game_authority == null or game_authority.game.team_state(team_code) == null:
		return {"accepted": false, "error": "A configured game team is required."}
	var team = game_authority.game.team_state(team_code)
	if enabled:
		if team_code not in cpu_team_codes:
			cpu_team_codes.append(team_code)
		if team.coaching == null:
			team.coaching = _coaching_service.initialize_team_coaching(team_code, team.pfa_team_code)
			world.team_controllers[team_code].coaching = team.coaching
	else:
		cpu_team_codes.erase(team_code)
		_cpu_previous_opponent_fga.erase(team_code)
	return {"accepted": true}


func start_game() -> Dictionary:
	if game_authority == null:
		return {"accepted": false, "error": "Controller is not configured."}
	if started:
		return {"accepted": false, "error": "Game has already started."}
	started = true
	if not _start_period():
		return {"accepted": false, "error": error}
	_publish_events()
	state_changed.emit()
	return {"accepted": true}


func advance_ticks(count: int) -> void:
	if count < 0:
		push_error("Tick count cannot be negative.")
		return
	if paused or not started or game_authority == null:
		return
	for _i in range(count):
		if paused or not error.is_empty() or game_authority.game.final:
			break
		_tick()


func set_paused(value: bool) -> void:
	paused = value
	state_changed.emit()


func set_speed(value: float) -> void:
	if value not in [1.0, 2.0, 4.0]:
		push_error("Real-Time speed must be 1x, 2x, or 4x.")
		return
	speed = value
	state_changed.emit()


func _physics_process(delta: float) -> void:
	if paused or not started or game_authority == null or game_authority.game.final or not error.is_empty():
		return
	_accumulator += delta * speed
	while _accumulator >= STEP:
		_accumulator -= STEP
		advance_ticks(1)
		if not error.is_empty() or game_authority.game.final:
			break


func _tick() -> void:
	var game = game_authority.game
	tick_index += 1
	if _period_end_shot_pending:
		_advance_period_end_shot()
	elif game.flow in [game.Flow.PERIOD_START, game.Flow.HALFTIME, game.Flow.OVERTIME_START]:
		_start_period()
	elif game.flow == game.Flow.PERIOD_END:
		_complete_period()
	elif game.flow == game.Flow.LIVE_BALL:
		var before = game.snapshot()
		var clock_before: float = game.game_clock_seconds
		var transition = game_authority.rules.advance_game_clock(
			game, STEP, world.has_pending_shot()
		)
		if not _check(transition, "Clock advance"):
			return
		var elapsed: float = clock_before - game.game_clock_seconds
		for team in [game.home, game.away]:
			game_authority.box_score.add_minutes(game, team.team_code, team.active_player_ids, elapsed)
		if game.flow == game.Flow.PERIOD_END:
			_record({"kind": "clock_boundary", "boundary": "period_end", "seconds": elapsed, "transition": game_authority._transition_record(transition)}, before)
			_complete_period()
		elif bool(transition.state_changes.get("period_end_pending", false)):
			_period_end_shot_pending = true
			world.period_end_shot_in_flight = true
			_record({
				"kind": "clock_boundary",
				"boundary": "period_end_shot_in_flight",
				"seconds": elapsed,
				"transition": game_authority._transition_record(transition),
			}, before)
			world.advance_ticks(1)
			if not world.has_pending_shot() \
			and game.flow != game.Flow.FREE_THROW_PENDING:
				_finish_period_end_shot()
		elif game.flow == game.Flow.DEAD_BALL:
			_resolve_shot_clock(before, transition, elapsed)
		else:
			world.advance_ticks(1)
	elif game.flow in [game.Flow.FREE_THROW_PENDING, game.Flow.THROW_IN_PENDING]:
		world.advance_ticks(1)
	elif game.flow != game.Flow.TIMEOUT:
		_fail("Unsupported game flow: " + game_authority.current_flow_name())
	if not world.invariant_failure.is_empty():
		_fail(world.invariant_failure)
	_publish_events()
	state_changed.emit()


func _advance_period_end_shot() -> void:
	var game = game_authority.game
	if world.has_pending_shot() or game.flow == game.Flow.FREE_THROW_PENDING:
		world.advance_ticks(1)
	if not world.has_pending_shot() and game.flow != game.Flow.FREE_THROW_PENDING:
		_finish_period_end_shot()


func _finish_period_end_shot() -> void:
	var game = game_authority.game
	game.flow = game.Flow.PERIOD_END
	game.game_clock_seconds = 0.0
	game.game_clock_running = false
	game.shot_clock_running = false
	game.stoppage_reason = "time-expired"
	world.period_end_shot_in_flight = false
	_period_end_shot_pending = false
	_complete_period()


func _start_period() -> bool:
	var game = game_authority.game
	var before = game.snapshot()
	var start = game_authority.rules.start_period(game)
	if not _check(start, "Period start"):
		return false
	for team in [game.home, game.away]:
		game_authority.box_score._ensure_period(team.team_code, game_authority._score_period_index())
	var substitutions: Array[Dictionary] = []
	if game.period_index > 0 or game.phase == "overtime":
		for team in [game.home, game.away]:
			var rotation = _rotation.apply_period_rotation(game, team, game_authority.box_score, game_authority.rules, _profiles[team.team_code])
			if not bool(rotation.accepted):
				return _fail(String(rotation.error))
			for change in rotation.substitutions:
				change["team_code"] = team.team_code
				change["reason"] = "overtime_rotation" if game.phase == "overtime" else "period_rotation"
				substitutions.append(change)
		world.synchronize_substitutions(substitutions)
		if not world.invariant_failure.is_empty():
			return _fail(world.invariant_failure)
	var transitions: Array[Dictionary] = [game_authority._transition_record(start)]
	var outcome: Dictionary
	if game.flow == game.Flow.JUMP_BALL:
		var jumpers = [world.team_controllers[game.home.team_code].agents_by_slot["C"].player_id, world.team_controllers[game.away.team_code].agents_by_slot["C"].player_id]
		var winner: String = game.home.team_code if game_authority.resolver.random.value() < 0.5 else game.away.team_code
		var jump = game_authority.rules.submit_overtime_jump(game, winner) if game.phase == "overtime" else game_authority.rules.submit_opening_jump(game, winner)
		if not _check(jump, "Jump ball"):
			return false
		transitions.append(game_authority._transition_record(jump))
		outcome = {"kind": "jump_ball", "winner_team_code": winner, "jumpers": jumpers, "transitions": transitions}
	else:
		outcome = {"kind": "period_start", "team_code": game.restart_team_code, "transitions": transitions}
	if not _record(outcome, before, substitutions):
		return false
	if game.flow == game.Flow.THROW_IN_PENDING:
		return world.begin_inbound()
	world.synchronize_restart(game.possession_team_code)
	return world.invariant_failure.is_empty()


func _complete_period() -> bool:
	var game = game_authority.game
	var before = game.snapshot()
	var period = 4 + game.overtime_number if game.phase == "overtime" else game.period_index + 1
	var transition = game_authority.rules.complete_period(game)
	if not _check(transition, "Period completion"):
		return false
	if not game.final and not _apply_cpu_coaching():
		return false
	if not _record({"kind": "period_end", "period": period, "transition": game_authority._transition_record(transition)}, before):
		return false
	world._end_telemetry_possession("period_end")
	if game.final:
		completion_result = _result()
		game_completed.emit(completion_result.duplicate(true))
	return true


func _resolve_shot_clock(before: String, clock_transition, elapsed: float) -> bool:
	var game = game_authority.game
	var team_code: String = game.restart_team_code
	var restart = game_authority.rules.begin_restart(game, team_code, "shot-clock-violation", game.restart_spot_name)
	if not _check(restart, "Shot-clock restart"):
		return false
	if not _record({"kind": "violation", "violation": "shot-clock", "seconds": elapsed, "transitions": [game_authority._transition_record(clock_transition)], "restart": game_authority._transition_record(restart)}, before):
		return false
	return world.begin_inbound()


func request_timeout(team_code: String, in_control: bool = false) -> Dictionary:
	if not started or game_authority == null:
		return {"accepted": false, "error": "Game is not started."}
	var game = game_authority.game
	if game.flow == game.Flow.LIVE_BALL and (not in_control or world.ball.state != "CONTROLLED" or world.possession_team_code != team_code):
		return {"accepted": false, "error": "A live timeout requires control of the ball."}
	var before = game.snapshot()
	var transition = game_authority.rules.request_timeout(game, team_code, in_control)
	if not transition.accepted:
		return {"accepted": false, "error": transition.reason}
	if not _record({"kind": "timeout", "team_code": team_code, "transition": game_authority._transition_record(transition)}, before):
		return {"accepted": false, "error": error}
	_publish_events()
	state_changed.emit()
	return {"accepted": true}


func resume_after_timeout() -> Dictionary:
	if game_authority == null:
		return {"accepted": false, "error": "Controller is not configured."}
	var game = game_authority.game
	if game.flow != game.Flow.TIMEOUT:
		return {"accepted": false, "error": "No timeout is active."}
	var before = game.snapshot()
	if not _apply_cpu_coaching():
		return {"accepted": false, "error": error}
	var resume = game_authority.rules.resume_after_timeout(game)
	if not resume.accepted:
		return {"accepted": false, "error": resume.reason}
	var team_code: String = game.restart_team_code
	var restart = game_authority.rules.begin_restart(game, team_code, "timeout", game.restart_spot_name)
	if not _check(restart, "Timeout restart"):
		return {"accepted": false, "error": error}
	if not _record({"kind": "timeout_resume", "team_code": team_code, "transitions": [game_authority._transition_record(resume), game_authority._transition_record(restart)]}, before):
		return {"accepted": false, "error": error}
	if not world.begin_inbound():
		_fail(world.invariant_failure)
		return {"accepted": false, "error": error}
	_publish_events()
	state_changed.emit()
	return {"accepted": true}


func _apply_cpu_coaching() -> bool:
	var game = game_authority.game
	for team_code in cpu_team_codes:
		var own = game.team_state(team_code)
		var opponent = game.team_state(game.opponent_team_code(team_code))
		if own.coaching == null:
			return _fail("CPU team has no coaching state: " + team_code)
		var context = CoachingContextScript.new()
		context.own_roster = own.roster
		context.opponent_roster = opponent.roster
		context.own_state = own.coaching.copy_state()
		context.opponent_state = opponent.coaching
		context.quarter = game.period_index
		context.is_overtime = game.phase == "overtime"
		context.game_clock = game.game_clock_seconds
		context.own_score = own.score
		context.opponent_score = opponent.score
		var own_totals = game_authority.box_score.team_totals(team_code)
		var opponent_totals = game_authority.box_score.team_totals(opponent.team_code)
		context.own_fga = int(own_totals.fga)
		context.own_tpa = int(own_totals.three_attempted)
		context.opponent_fga = int(opponent_totals.fga)
		context.opponent_tpa = int(opponent_totals.three_attempted)
		for entry in own.roster.entries:
			var fga = int(game_authority.box_score.line(team_code, entry.player_id).get("fga", 0))
			context.own_usage[entry.player_id] = fga
			if String(_profiles[team_code][entry.player_id].slot) in ["C", "PF"]:
				context.own_big_fga += fga
		for entry in opponent.roster.entries:
			var fga = int(game_authority.box_score.line(opponent.team_code, entry.player_id).get("fga", 0))
			context.opponent_usage[entry.player_id] = fga
			if String(_profiles[opponent.team_code][entry.player_id].slot) in ["C", "PF"]:
				context.opponent_big_fga += fga
		context.evaluation_event_count = game_authority.outcomes.size()
		context.previous_evaluation_count = int(_cpu_previous_opponent_fga.get(team_code, 0))
		context.timeout_requests_left = maxi(0, game.config.timeouts_overtime - own.timeouts_overtime_used) if context.is_overtime else maxi(0, game.config.timeouts_regulation - own.timeouts_regulation_used)
		var validation = _coaching_service.apply_cpu_coaching(context)
		if not validation.valid:
			return _fail("CPU coaching update failed: " + str(validation.issues))
		own.coaching = context.own_state
		world.team_controllers[team_code].coaching = own.coaching
		_cpu_previous_opponent_fga[team_code] = context.opponent_fga
		coaching_update_count += 1
	return true


func substitute_player(team_code: String, outgoing_id: String, incoming_id: String) -> Dictionary:
	if game_authority == null:
		return {"accepted": false, "error": "Controller is not configured."}
	var game = game_authority.game
	var before = game.snapshot()
	var transition = game_authority.rules.substitute_player(game, team_code, outgoing_id, incoming_id)
	if not transition.accepted:
		return {"accepted": false, "error": transition.reason}
	var changes: Array[Dictionary] = [{"team_code": team_code, "out": outgoing_id, "in": incoming_id, "reason": "coaching", "transition": game_authority._transition_record(transition)}]
	world.synchronize_substitutions(changes)
	if game.flow == game.Flow.THROW_IN_PENDING:
		world.begin_inbound()
	else:
		world.synchronize_restart(world.possession_team_code)
	if not world.invariant_failure.is_empty():
		_fail(world.invariant_failure)
		return {"accepted": false, "error": error}
	if not _record({"kind": "clock_boundary", "boundary": "substitution"}, before, changes):
		return {"accepted": false, "error": error}
	_publish_events()
	state_changed.emit()
	return {"accepted": true}


func update_coaching(team_code: String, coaching) -> Dictionary:
	if game_authority == null or coaching == null:
		return {"accepted": false, "error": "Configured game and coaching are required."}
	var game = game_authority.game
	var team = game.team_state(team_code)
	if team == null or game.flow not in [game.Flow.PRE_GAME, game.Flow.TIMEOUT, game.Flow.PERIOD_END, game.Flow.PERIOD_START, game.Flow.HALFTIME, game.Flow.OVERTIME_START, game.Flow.DEAD_BALL, game.Flow.THROW_IN_PENDING, game.Flow.JUMP_BALL]:
		return {"accepted": false, "error": "Coaching updates require a valid team and a stoppage."}
	var opponent = game.team_state(game.opponent_team_code(team_code))
	var issues = game_authority.rules._validate_initial_team(team.roster, coaching, opponent.roster, team_code)
	if not issues.is_empty():
		return {"accepted": false, "error": "; ".join(issues)}
	team.coaching = game_authority._copy_coaching(coaching)
	world.team_controllers[team_code].coaching = team.coaching
	state_changed.emit()
	return {"accepted": true}


func snapshot() -> Dictionary:
	if game_authority == null:
		return {"started": started, "paused": paused, "speed": speed, "error": error}
	var game = game_authority.game
	return {
		"started": started, "paused": paused, "speed": speed, "completed": game.final,
		"error": error, "seed": seed, "tick_index": tick_index, "execution_mode": execution_mode,
		"score": game_authority.score_map(), "winner": game.winner_team_code,
		"period_scores": game_authority.box_score.period_scores.duplicate(true),
		"box_score": game_authority.box_score.final_snapshot(game),
		"gameplay_events": game_authority.gameplay_events.duplicate(true),
		"game_state": JSON.parse_string(game.snapshot()), "flow": game_authority.current_flow_name(),
		"game_clock_seconds": game.game_clock_seconds, "shot_clock_seconds": game.shot_clock_seconds,
		"possession_team_code": game.possession_team_code,
		"random_draw_count": game_authority.random_draw_count(),
		"cpu_team_codes": cpu_team_codes.duplicate(), "coaching_update_count": coaching_update_count,
	}


func _result() -> Dictionary:
	var result = snapshot()
	result["final_game_state"] = result.game_state.duplicate(true)
	result["event_chunks"] = game_authority.event_chunks.duplicate(true)
	result["outcomes"] = game_authority.outcomes.duplicate(true)
	return result


func _record(outcome: Dictionary, before: String, substitutions: Array[Dictionary] = []) -> bool:
	if not game_authority._record_chunk(outcome, before, game_authority.game.snapshot(), substitutions):
		return _fail("Event recording failed: " + game_authority.last_error)
	return true


func _check(transition, operation: String) -> bool:
	if not transition.accepted:
		return _fail(operation + " rejected: " + transition.reason)
	return true


func _fail(message: String) -> bool:
	if error.is_empty():
		error = message
	push_error(message)
	return false


func _publish_events() -> void:
	while _emitted_events < game_authority.gameplay_events.size():
		event_emitted.emit(game_authority.gameplay_events[_emitted_events].duplicate(true))
		_emitted_events += 1
