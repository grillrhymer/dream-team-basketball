class_name BasketballSimulation
extends RefCounted

const RulesServiceScript = preload("res://game/rules_service.gd")
const RulesConfigScript = preload("res://game/models/rules_config.gd")
const SimulationRandomScript = preload("res://game/simulation/simulation_random.gd")
const BoxScoreScript = preload("res://game/simulation/models/box_score_state.gd")
const ContextScript = preload("res://game/simulation/models/simulation_context.gd")
const ResultScript = preload("res://game/simulation/models/game_simulation_result.gd")
const EventBuilderScript = preload("res://game/events/gameplay_event_builder.gd")
const SelectorScript = preload("res://game/simulation/player_selector.gd")
const PossessionResolverScript = preload("res://game/simulation/possession_resolver.gd")
const RotationServiceScript = preload("res://game/simulation/rotation_service.gd")
const CoachingServiceScript = preload("res://coaching/coaching_service.gd")
const CoachingContextScript = preload("res://coaching/models/coaching_context.gd")

var repository = null
var rules_service: Node
var random
var box_score
var selector
var possession_resolver
var rotation_service
var coaching_service: Node
var game
var profiles_by_team: Dictionary = {}
var outcomes: Array[Dictionary] = []
var cpu_team_codes: Array[String] = []
var cpu_previous_fga: Dictionary = {}
var simulation_seed: int = 0
var coaching_update_count: int = 0
var failed_error: String = ""
var step_count: int = 0
var pending_putback: Dictionary = {}
var event_builder
var gameplay_events: Array[Dictionary] = []
var event_chunks: Array[Dictionary] = []
var step_state_before: String = ""
var step_outcome_start: int = 0
var step_substitutions: Array[Dictionary] = []
var step_in_progress: bool = false


func set_repository(repo) -> void:
	repository = repo


func initialize_game(
	home_roster,
	away_roster,
	home_coaching,
	away_coaching,
	seed: int,
	config = null,
	options: Dictionary = {}
) -> Dictionary:
	if repository == null or not repository.loaded:
		return {"accepted": false, "issues": ["BasketballDataRepository is unavailable or not loaded."]}
	if config == null:
		config = RulesConfigScript.authentic()
	rules_service = RulesServiceScript.new()
	rules_service.set_repository(repository)
	var game_home_coaching = home_coaching.copy_state() if home_coaching != null else null
	var game_away_coaching = away_coaching.copy_state() if away_coaching != null else null
	var initialized = rules_service.initialize_game(
		home_roster, away_roster, game_home_coaching, game_away_coaching, config
	)
	if initialized.game == null:
		return {"accepted": false, "issues": initialized.issues}

	game = initialized.game
	simulation_seed = seed
	coaching_update_count = 0
	random = SimulationRandomScript.new()
	random.configure(seed)
	box_score = BoxScoreScript.new()
	box_score.initialize(game)
	event_builder = EventBuilderScript.new()
	event_builder.reset()
	gameplay_events.clear()
	event_chunks.clear()
	step_state_before = game.snapshot()
	step_outcome_start = 0
	step_substitutions.clear()
	step_in_progress = false
	selector = SelectorScript.new()
	selector.set_repository(repository)
	possession_resolver = PossessionResolverScript.new()
	possession_resolver.set_repository(repository)
	rotation_service = RotationServiceScript.new()
	coaching_service = CoachingServiceScript.new()
	profiles_by_team = {
		game.home.team_code: selector.profiles_for_roster(game.home.roster),
		game.away.team_code: selector.profiles_for_roster(game.away.roster),
	}
	outcomes.clear()
	step_outcome_start = outcomes.size()
	cpu_previous_fga.clear()
	failed_error = ""
	step_count = 0
	pending_putback.clear()
	cpu_team_codes.clear()
	var configured_cpu_codes = options.get("cpu_team_codes", [game.home.team_code, game.away.team_code])
	for code in configured_cpu_codes:
		var team_code = String(code)
		if game.team_state(team_code) != null and not team_code in cpu_team_codes:
			cpu_team_codes.append(team_code)
	return {"accepted": true, "issues": [], "game": game}


func step() -> Dictionary:
	if game == null:
		return _fail("Simulation has not been initialized.")
	if not failed_error.is_empty():
		return {"accepted": false, "error": failed_error}
	if game.final:
		return {"accepted": true, "finished": true}
	step_count += 1
	if step_count > 10000:
		return _fail("Simulation exceeded the 10,000-step safety limit.")
	step_state_before = game.snapshot()
	step_outcome_start = outcomes.size()
	step_substitutions.clear()
	step_in_progress = true

	var step_result: Dictionary
	match game.flow:
		GameState.Flow.PRE_GAME, GameState.Flow.JUMP_BALL, GameState.Flow.OVERTIME_START:
			step_result = _start_and_resolve_jump()
		GameState.Flow.PERIOD_START, GameState.Flow.HALFTIME:
			step_result = _start_period()
		GameState.Flow.PERIOD_END:
			step_result = _complete_period()
		GameState.Flow.THROW_IN_PENDING:
			step_result = _complete_inbound()
		GameState.Flow.TIMEOUT:
			step_result = _resume_timeout()
		GameState.Flow.LIVE_BALL:
			step_result = _run_possession()
		GameState.Flow.DEAD_BALL:
			step_result = _resolve_pending_dead_ball()
		GameState.Flow.FREE_THROW_PENDING:
			step_result = _fail("A free-throw sequence was left pending between simulation steps.")
		GameState.Flow.GAME_FINAL:
			step_result = _fail("GameState reports GAME_FINAL without its final flag.")
		_:
			step_result = _fail("Simulation encountered an unsupported GameState flow.")
	if bool(step_result.get("accepted", false)):
		return _finalize_step_events(step_result)
	step_in_progress = false
	step_substitutions.clear()
	return step_result


func simulate_to_completion(max_steps: int = 10000):
	var result
	for _index in range(max_steps):
		var step_result = step()
		if not bool(step_result.get("accepted", false)):
			break
		if game != null and game.final:
			break
	result = _make_result()
	if game == null or not game.final:
		result.completed = false
		if not failed_error.is_empty():
			result.accepted = false
			result.error = failed_error
		elif max_steps <= step_count:
			result.accepted = false
			result.error = "Simulation exceeded the requested step limit."
		else:
			result.accepted = false
			result.error = "Simulation stopped before GameState became final."
	return result


func current_result():
	return _make_result()


func _start_and_resolve_jump(period_start_transition = null) -> Dictionary:
	var accepted_start_transition = period_start_transition
	if game.flow in [GameState.Flow.PRE_GAME, GameState.Flow.OVERTIME_START]:
		var start_result = rules_service.start_period(game)
		if not start_result.accepted:
			return _fail("Period start rejected: " + start_result.reason)
		accepted_start_transition = start_result
		if game.phase == "overtime":
			for team in [game.home, game.away]:
				var rotation = rotation_service.apply_period_rotation(
					game, team, box_score, rules_service, profiles_by_team[team.team_code]
				)
				if not rotation.accepted:
					return _fail("Overtime rotation failed: " + String(rotation.error))
				_track_substitutions(team.team_code, rotation, "overtime_rotation")
			var coaching_result = _apply_cpu_coaching()
			if not coaching_result.accepted:
				return _fail(String(coaching_result.error))
	if game.flow != GameState.Flow.JUMP_BALL or not game.jump_ball_pending:
		if game.flow == GameState.Flow.THROW_IN_PENDING:
			return _complete_inbound()
		return _fail("Jump-ball flow is missing its pending-jump state.")
	var home_wins = random.value() < 0.5
	var winner = game.home.team_code if home_wins else game.away.team_code
	var transition = rules_service.submit_overtime_jump(game, winner) if game.phase == "overtime" else rules_service.submit_opening_jump(game, winner)
	if not transition.accepted:
		return _fail("Jump-ball winner rejected: " + transition.reason)
	var jumpers = [
		_center_id(game.home),
		_center_id(game.away),
	]
	var outcome = {
		"kind": "jump_ball",
		"period": _period_number(),
		"winner_team_code": winner,
		"jumpers": jumpers,
		"transition": _transition_record(transition),
	}
	if accepted_start_transition != null:
		outcome["period_start_transition"] = _transition_record(accepted_start_transition)
	return _record_outcome(outcome)


func _start_period() -> Dictionary:
	var transition = rules_service.start_period(game)
	if not transition.accepted:
		return _fail("Period start rejected: " + transition.reason)
	var home_rotation = rotation_service.apply_period_rotation(
		game, game.home, box_score, rules_service, profiles_by_team[game.home.team_code]
	)
	if not home_rotation.accepted:
		return _fail("Home period rotation failed: " + String(home_rotation.error))
	_track_substitutions(game.home.team_code, home_rotation, "period_rotation")
	var away_rotation = rotation_service.apply_period_rotation(
		game, game.away, box_score, rules_service, profiles_by_team[game.away.team_code]
	)
	if not away_rotation.accepted:
		return _fail("Away period rotation failed: " + String(away_rotation.error))
	_track_substitutions(game.away.team_code, away_rotation, "period_rotation")
	var coaching_result = _apply_cpu_coaching()
	if not coaching_result.accepted:
		return _fail(String(coaching_result.error))
	if game.flow == GameState.Flow.JUMP_BALL:
		return _start_and_resolve_jump(transition)
	if game.flow == GameState.Flow.THROW_IN_PENDING:
		var inbound = _complete_inbound()
		if not inbound.accepted:
			return inbound
		return _record_outcome({
			"kind": "period_start",
			"period": _period_number(),
			"team_code": game.possession_team_code,
			"transition": _transition_record(transition),
			"inbound": inbound,
			"rotation": {
				game.home.team_code: game.home.active_player_ids.duplicate(),
				game.away.team_code: game.away.active_player_ids.duplicate(),
			},
		})
	return _fail("RulesService did not establish a legal period start.")


func _complete_period() -> Dictionary:
	var ending_period = _period_number()
	var transition = rules_service.complete_period(game)
	if not transition.accepted:
		return _fail("Period completion rejected: " + transition.reason)
	var outcome = {
		"kind": "period_end",
		"period": ending_period,
		"final": game.final,
		"transition": _transition_record(transition),
	}
	if game.final:
		outcome["winner_team_code"] = game.winner_team_code
	return _record_outcome(outcome)


func _complete_inbound() -> Dictionary:
	var transition = rules_service.complete_inbound(game)
	if not transition.accepted:
		return _fail("Inbound rejected: " + transition.reason)
	return _record_outcome({
		"kind": "inbound",
		"period": _period_number(),
		"team_code": game.possession_team_code,
		"transition": _transition_record(transition),
	})


func _run_possession() -> Dictionary:
	var timeout_outcome = _try_requested_timeout()
	if not timeout_outcome.is_empty():
		return timeout_outcome
	var context = _make_context()
	var proposal = possession_resolver.propose(context, random, pending_putback)
	if not bool(proposal.get("accepted", false)):
		return _fail("Possession proposal failed: " + String(proposal.get("error", "unknown error")))
	pending_putback.clear()
	var starting_clock = game.game_clock_seconds
	var advance = rules_service.advance_game_clock(game, float(proposal.seconds))
	if not advance.accepted:
		return _fail("Clock advancement rejected: " + advance.reason)
	var elapsed = starting_clock - game.game_clock_seconds
	box_score.add_minutes(game, context.offense.team_code, game.team_state(context.offense.team_code).active_player_ids, elapsed)
	box_score.add_minutes(game, context.defense.team_code, game.team_state(context.defense.team_code).active_player_ids, elapsed)
	if game.flow == GameState.Flow.PERIOD_END:
		return _record_outcome({
			"kind": "clock_boundary",
			"period": _period_number(),
			"seconds": elapsed,
			"boundary": "period_end",
			"transition": _transition_record(advance),
		})
	if bool(advance.state_changes.get("shot_clock_expired", false)):
		return _resolve_shot_clock_expiration(advance, elapsed)
	if game.flow != GameState.Flow.LIVE_BALL:
		return _fail("Clock advancement left the game outside a legal live-ball state.")

	proposal["seconds"] = elapsed
	match String(proposal.kind):
		"turnover":
			return _apply_turnover(proposal, advance)
		"shooting_foul":
			return _apply_shooting_foul(proposal, advance)
		"offensive_foul":
			return _apply_offensive_foul(proposal, advance)
		"and_one":
			return _apply_and_one(proposal, advance)
		"shot":
			return _apply_shot(proposal, advance)
	return _fail("Possession proposal returned an unsupported outcome.")


func _resolve_shot_clock_expiration(advance, elapsed: float) -> Dictionary:
	var defending_team = game.restart_team_code
	var restart = rules_service.begin_restart(
		game, defending_team, "shot-clock-violation", game.restart_spot_name
	)
	if not restart.accepted:
		return _fail("Shot-clock restart rejected: " + restart.reason)
	var inbound = rules_service.complete_inbound(game)
	if not inbound.accepted:
		return _fail("Shot-clock violation inbound rejected: " + inbound.reason)
	return _record_outcome({
		"kind": "violation",
		"violation": "shot_clock",
		"team_code": defending_team,
		"seconds": elapsed,
		"transition": _transition_record(advance),
		"restart": _transition_record(restart),
		"inbound": _transition_record(inbound),
	})


func _apply_turnover(proposal: Dictionary, clock_transition) -> Dictionary:
	var transition = rules_service.change_possession(
		game, String(proposal.defense_team_code), "turnover"
	)
	if not transition.accepted:
		return _fail("Turnover possession change rejected: " + transition.reason)
	if not box_score.record(String(proposal.team_code), String(proposal.handler_id), {"turnovers": 1}):
		return _fail("Turnover statistic references an unknown player.")
	if not String(proposal.stealer_id).is_empty():
		if not box_score.record(String(proposal.defense_team_code), String(proposal.stealer_id), {"steals": 1}):
			return _fail("Steal statistic references an unknown player.")
	return _record_outcome({
		"kind": "turnover",
		"team_code": proposal.team_code,
		"player_id": proposal.handler_id,
		"stealer_id": proposal.stealer_id,
		"seconds": proposal.seconds,
		"transitions": [_transition_record(clock_transition), _transition_record(transition)],
	})


func _apply_shooting_foul(proposal: Dictionary, clock_transition) -> Dictionary:
	var foul = _record_foul(
		String(proposal.fouling_team_code), String(proposal.fouler_id), "shooting"
	)
	if not foul.accepted:
		return _fail(String(foul.error))
	var free_throw_result = _take_free_throws(
		String(proposal.team_code), String(proposal.shooter_id), int(proposal.free_throws)
	)
	if not free_throw_result.accepted:
		return _fail(String(free_throw_result.error))
	return _record_outcome({
		"kind": "shooting_foul",
		"team_code": proposal.team_code,
		"shooter_id": proposal.shooter_id,
		"fouler_id": proposal.fouler_id,
		"shot_type": proposal.shot_type,
		"free_throws": proposal.free_throws,
		"free_throw_outcomes": free_throw_result.outcomes,
		"continuations": free_throw_result.continuations,
		"seconds": proposal.seconds,
		"transitions": [_transition_record(clock_transition)] + foul.transitions + free_throw_result.transitions,
	})


func _apply_offensive_foul(proposal: Dictionary, clock_transition) -> Dictionary:
	var team_code = String(proposal.team_code)
	var fouler_id = String(proposal.fouler_id)
	var foul = _record_foul(team_code, fouler_id, "offensive")
	if not foul.accepted:
		return _fail(String(foul.error))
	if not box_score.record(team_code, fouler_id, {"turnovers": 1}):
		return _fail("Offensive-foul turnover statistic references an unknown player.")
	var opponent = game.opponent_team_code(team_code)
	var restart = rules_service.begin_restart(game, opponent, "foul", "SIDELINE_FT_EXT_UP")
	if not restart.accepted:
		return _fail("Offensive-foul restart rejected: " + restart.reason)
	var inbound = rules_service.complete_inbound(game)
	if not inbound.accepted:
		return _fail("Offensive-foul inbound rejected: " + inbound.reason)
	return _record_outcome({
		"kind": "offensive_foul",
		"team_code": team_code,
		"player_id": fouler_id,
		"defender_id": proposal.get("defender_id", ""),
		"foul_family": "offensive",
		"foul_type": String(proposal.get("foul_family", "offensive")),
		"seconds": proposal.seconds,
		"transitions": [_transition_record(clock_transition)] + foul.transitions + [
			_transition_record(restart),
			_transition_record(inbound),
		],
	})


func _apply_and_one(proposal: Dictionary, clock_transition) -> Dictionary:
	var team_code = String(proposal.team_code)
	var shooter_id = String(proposal.shooter_id)
	var assister_id = String(proposal.assister_id)
	if not box_score.has_player(team_code, shooter_id):
		return _fail("And-one shooter is not on the active game rosters.")
	if not assister_id.is_empty() and (
		assister_id == shooter_id or not box_score.has_player(team_code, assister_id)
	):
		return _fail("And-one assist must be credited to a different rostered teammate.")
	var shot_score_before = _current_score_map()
	var transition = rules_service.resolve_and_one(
		game,
		team_code,
		int(proposal.points),
		String(proposal.fouling_team_code),
		String(proposal.fouler_id)
	)
	if not transition.accepted:
		return _fail("And-one transition rejected: " + transition.reason)
	var shot_score_after = _current_score_map()
	var values: Dictionary = {"fga": 1, "fgm": 1}
	if String(proposal.shot_type) == "three":
		values["three_attempted"] = 1
		values["three_made"] = 1
	if not box_score.record_score(team_code, shooter_id, int(proposal.points), _score_period_index(), values):
		return _fail("And-one field-goal statistic could not be recorded.")
	if not assister_id.is_empty() and not box_score.record(team_code, assister_id, {"assists": 1}):
		return _fail("And-one assist statistic could not be recorded.")
	var foul = _record_accepted_foul(
		String(proposal.fouling_team_code), String(proposal.fouler_id), transition
	)
	if not foul.accepted:
		return _fail(String(foul.error))
	var free_throw_result = _take_free_throws(team_code, shooter_id, 1)
	if not free_throw_result.accepted:
		return _fail(String(free_throw_result.error))
	return _record_outcome({
		"kind": "and_one",
		"team_code": team_code,
		"shooter_id": shooter_id,
		"fouler_id": proposal.fouler_id,
		"shot_type": proposal.shot_type,
		"creation": proposal.get("creation", ""),
		"points": proposal.points,
		"made": true,
		"assister_id": assister_id,
		"shot_score_before": shot_score_before,
		"shot_score_after": shot_score_after,
		"free_throw_outcomes": free_throw_result.outcomes,
		"continuations": free_throw_result.continuations,
		"seconds": proposal.seconds,
		"transitions": [_transition_record(clock_transition)] + foul.transitions + free_throw_result.transitions,
	})


func _apply_shot(proposal: Dictionary, clock_transition) -> Dictionary:
	var team_code = String(proposal.team_code)
	var shooter_id = String(proposal.shooter_id)
	var shot_transition = _apply_field_goal(
		team_code, shooter_id, int(proposal.points), String(proposal.shot_type), bool(proposal.made), String(proposal.assister_id)
	)
	if not shot_transition.accepted:
		return _fail(String(shot_transition.error))
	var transitions: Array[Dictionary] = [_transition_record(clock_transition)]
	transitions.append_array(shot_transition.transitions)
	if bool(proposal.made):
		var inbound = rules_service.complete_inbound(game)
		if not inbound.accepted:
			return _fail("Made-basket inbound rejected: " + inbound.reason)
		transitions.append(_transition_record(inbound))
		return _record_outcome({
			"kind": "shot",
			"team_code": team_code,
			"shooter_id": shooter_id,
			"shot_type": proposal.shot_type,
			"points": proposal.points,
			"made": true,
			"assister_id": proposal.assister_id,
			"creation": proposal.creation,
			"seconds": proposal.seconds,
			"transitions": transitions,
		})
	if not String(proposal.blocker_id).is_empty():
		if not box_score.record(game.opponent_team_code(team_code), String(proposal.blocker_id), {"blocks": 1}):
			return _fail("Block statistic references an unknown player.")
	if not String(proposal.loose_foul_family).is_empty():
		return _apply_loose_foul(proposal, transitions)
	return _apply_rebound(proposal, transitions)


func _apply_loose_foul(proposal: Dictionary, transitions: Array[Dictionary]) -> Dictionary:
	var foul = _record_foul(
		String(proposal.loose_foul_team),
		String(proposal.loose_fouler_id),
		String(proposal.loose_foul_family)
	)
	if not foul.accepted:
		return _fail(String(foul.error))
	transitions.append_array(foul.transitions)
	if String(proposal.loose_foul_family) == "loose-offensive":
		if not box_score.record(String(proposal.team_code), String(proposal.loose_fouler_id), {"turnovers": 1}):
			return _fail("Loose-ball turnover statistic references an unknown player.")
		var opponent = game.opponent_team_code(String(proposal.team_code))
		var restart = rules_service.begin_restart(game, opponent, "foul", "SIDELINE_FT_EXT_UP")
		if not restart.accepted:
			return _fail("Loose offensive-foul restart rejected: " + restart.reason)
		var inbound = rules_service.complete_inbound(game)
		if not inbound.accepted:
			return _fail("Loose offensive-foul inbound rejected: " + inbound.reason)
		transitions.append_array([_transition_record(restart), _transition_record(inbound)])
		return _record_outcome({
			"kind": "loose_offensive_foul",
			"foul_family": String(proposal.loose_foul_family),
			"shot": {
				"shooter_id": proposal.shooter_id,
				"shot_type": proposal.shot_type,
				"points": proposal.points,
				"made": false,
				"blocker_id": proposal.blocker_id,
				"creation": proposal.creation,
			},
			"team_code": proposal.team_code,
			"player_id": proposal.loose_fouler_id,
			"seconds": proposal.seconds,
			"transitions": transitions,
		})
	if bool(foul.penalty):
		var free_throw_result = _take_free_throws(String(proposal.team_code), String(proposal.shooter_id), 2)
		if not free_throw_result.accepted:
			return _fail(String(free_throw_result.error))
		transitions.append_array(free_throw_result.transitions)
		return _record_outcome({
			"kind": "loose_defensive_foul",
			"shot": {
				"shooter_id": proposal.shooter_id,
				"shot_type": proposal.shot_type,
				"points": proposal.points,
				"made": false,
				"blocker_id": proposal.blocker_id,
				"creation": proposal.creation,
			},
			"team_code": proposal.team_code,
			"fouling_team_code": proposal.loose_foul_team,
			"fouler_id": proposal.loose_fouler_id,
			"free_throw_outcomes": free_throw_result.outcomes,
			"continuations": free_throw_result.continuations,
			"seconds": proposal.seconds,
			"transitions": transitions,
		})
	var retained_team = String(proposal.team_code)
	var retain = rules_service.retain_possession_after_foul(game, retained_team)
	if not retain.accepted:
		return _fail("Retained possession rejected: " + retain.reason)
	transitions.append(_transition_record(retain))
	var rebounder_id = String(proposal.rebound.rebounder_id)
	if not box_score.record(retained_team, rebounder_id, {"rebounds": 1, "offensive_rebounds": 1}):
		return _fail("Offensive rebound statistic references an unknown player.")
	pending_putback = {"player_id": rebounder_id}
	return _record_outcome({
		"kind": "loose_defensive_foul",
		"shot": {
			"shooter_id": proposal.shooter_id,
			"shot_type": proposal.shot_type,
			"points": proposal.points,
			"made": false,
			"blocker_id": proposal.blocker_id,
			"creation": proposal.creation,
		},
		"team_code": retained_team,
		"fouling_team_code": proposal.loose_foul_team,
		"fouler_id": proposal.loose_fouler_id,
		"rebounder_id": rebounder_id,
		"offensive_rebound": true,
		"seconds": proposal.seconds,
		"transitions": transitions,
	})


func _apply_rebound(proposal: Dictionary, transitions: Array[Dictionary]) -> Dictionary:
	var rebound: Dictionary = proposal.rebound
	if rebound.is_empty():
		return _fail("A missed field goal did not produce a rebound resolution.")
	var rebound_team = String(rebound.team_code)
	var rebounder_id = String(rebound.rebounder_id)
	var transition
	if bool(rebound.offensive):
		transition = rules_service.reset_shot_clock(game, "offensive-rebound")
	else:
		transition = rules_service.change_possession(game, rebound_team, "defensive-rebound")
	if not transition.accepted:
		return _fail("Rebound rule transition rejected: " + transition.reason)
	var rebound_stats = {"rebounds": 1}
	rebound_stats["offensive_rebounds" if bool(rebound.offensive) else "defensive_rebounds"] = 1
	if not box_score.record(rebound_team, rebounder_id, rebound_stats):
		return _fail("Rebound statistic references an unknown player.")
	transitions.append(_transition_record(transition))
	if bool(rebound.offensive):
		pending_putback = {"player_id": rebounder_id}
	return _record_outcome({
		"kind": "miss_and_rebound",
		"shot": {
			"shooter_id": proposal.shooter_id,
			"shot_type": proposal.shot_type,
			"points": proposal.points,
			"made": false,
			"blocker_id": proposal.blocker_id,
			"creation": proposal.creation,
		},
		"team_code": rebound_team,
		"player_id": rebounder_id,
		"offensive": bool(rebound.offensive),
		"putback_pending": bool(rebound.offensive),
		"seconds": proposal.seconds,
		"transitions": transitions,
	})


func _apply_field_goal(
	team_code: String,
	shooter_id: String,
	points: int,
	shot_type: String,
	made: bool,
	assister_id: String = ""
) -> Dictionary:
	if not box_score.has_player(team_code, shooter_id):
		return {"accepted": false, "error": "Field-goal shooter is not on the active game rosters."}
	if made and not assister_id.is_empty() and (
		assister_id == shooter_id or not box_score.has_player(team_code, assister_id)
	):
		return {"accepted": false, "error": "Field-goal assist must be credited to a different rostered teammate."}
	var transition = rules_service.resolve_field_goal_attempt(game, team_code, points, made)
	if not transition.accepted:
		return {"accepted": false, "error": "Field-goal transition rejected: " + transition.reason}
	var values: Dictionary = {"fga": 1}
	if made:
		values["fgm"] = 1
	if shot_type == "three":
		values["three_attempted"] = 1
		if made:
			values["three_made"] = 1
	var recorded = box_score.record_score(team_code, shooter_id, points, _score_period_index(), values) if made else box_score.record(team_code, shooter_id, values)
	if not recorded:
		return {"accepted": false, "error": "Field-goal statistic could not be recorded."}
	var transitions: Array[Dictionary] = [_transition_record(transition)]
	if made and not assister_id.is_empty() and not box_score.record(team_code, assister_id, {"assists": 1}):
		return {"accepted": false, "error": "Assist statistic could not be recorded."}
	return {"accepted": true, "transitions": transitions}


func _take_free_throws(team_code: String, shooter_id: String, attempts: int) -> Dictionary:
	if not box_score.has_player(team_code, shooter_id):
		return {"accepted": false, "error": "Free-throw shooter is not on the game roster."}
	var start = rules_service.begin_free_throw_sequence(game, team_code, shooter_id, attempts)
	if not start.accepted:
		return {"accepted": false, "error": "Free-throw sequence rejected: " + start.reason}
	var transitions: Array[Dictionary] = [_transition_record(start)]
	var attempt_outcomes: Array[Dictionary] = []
	var continuations: Array[Dictionary] = []
	for index in range(attempts):
		var profile = profiles_by_team[team_code][shooter_id]
		var chance = clampf(float(profile.free_throw) / 100.0 * 0.98 + random.range_float(-0.03, 0.03), 0.4, 0.97)
		var made = random.value() < chance
		var attempt_score_before = _current_score_map()
		var transition = rules_service.submit_free_throw_attempt(game, made)
		if not transition.accepted:
			return {"accepted": false, "error": "Free-throw attempt rejected: " + transition.reason}
		var stats: Dictionary = {"fta": 1}
		if made:
			stats["ftm"] = 1
		var recorded = box_score.record_score(team_code, shooter_id, 1, _score_period_index(), stats) if made else box_score.record(team_code, shooter_id, stats)
		if not recorded:
			return {"accepted": false, "error": "Free-throw statistic could not be recorded."}
		attempt_outcomes.append({
			"attempt": index + 1,
			"made": made,
			"final_attempt": index + 1 == attempts,
			"score_before": attempt_score_before,
			"score_after": _current_score_map(),
			"flow_after": GameState.Flow.keys()[game.flow],
			"possession_after": game.possession_team_code,
		})
		transitions.append(_transition_record(transition))
	if game.flow == GameState.Flow.DEAD_BALL and game.restart_team_code != "":
		var inbound_team = game.restart_team_code
		var restart = rules_service.begin_restart(game, inbound_team, "free-throw", "ENDLINE")
		if not restart.accepted:
			return {"accepted": false, "error": "Made free-throw restart rejected: " + restart.reason}
		var inbound = rules_service.complete_inbound(game)
		if not inbound.accepted:
			return {"accepted": false, "error": "Made free-throw inbound rejected: " + inbound.reason}
		transitions.append_array([_transition_record(restart), _transition_record(inbound)])
	elif game.flow == GameState.Flow.LIVE_BALL:
		var rebound = _resolve_free_throw_rebound(team_code)
		if not rebound.accepted:
			return rebound
		transitions.append_array(rebound.transitions)
		continuations.append_array(rebound.outcomes)
	return {
		"accepted": true,
		"outcomes": attempt_outcomes,
		"continuations": continuations,
		"transitions": transitions,
	}


func _resolve_free_throw_rebound(offense_team_code: String) -> Dictionary:
	var defense_team_code = game.opponent_team_code(offense_team_code)
	var offense_team = game.team_state(offense_team_code)
	var defense_team = game.team_state(defense_team_code)
	var offense_candidates = _active_profiles(offense_team)
	var defense_candidates = _active_profiles(defense_team)
	if offense_candidates.size() != 5 or defense_candidates.size() != 5:
		return {"accepted": false, "error": "Free-throw rebound requires two valid active lineups."}
	var offense_rebound = random.value() < 0.18
	var team = offense_team if offense_rebound else defense_team
	var candidates = offense_candidates if offense_rebound else defense_candidates
	var rebounder = _best_rebounder(candidates, "offensive_rebound" if offense_rebound else "defensive_rebound")
	var transition
	if offense_rebound:
		transition = rules_service.reset_shot_clock(game, "offensive-rebound")
	else:
		transition = rules_service.change_possession(game, defense_team_code, "defensive-rebound")
	if not transition.accepted:
		return {"accepted": false, "error": "Free-throw rebound transition rejected: " + transition.reason}
	var stats = {"rebounds": 1}
	stats["offensive_rebounds" if offense_rebound else "defensive_rebounds"] = 1
	if not box_score.record(team.team_code, String(rebounder.id), stats):
		return {"accepted": false, "error": "Free-throw rebound statistic could not be recorded."}
	if offense_rebound:
		pending_putback = {"player_id": String(rebounder.id)}
	return {
		"accepted": true,
		"transitions": [_transition_record(transition)],
		"outcomes": [{
			"kind": "rebound",
			"team_code": team.team_code,
			"player_id": rebounder.id,
			"offensive": offense_rebound,
		}],
	}


func _record_foul(team_code: String, player_id: String, family: String) -> Dictionary:
	if not box_score.has_player(team_code, player_id):
		return {"accepted": false, "error": "Fouling player is not on the game roster."}
	var transition = rules_service.record_foul(game, team_code, player_id, family)
	if not transition.accepted:
		return {"accepted": false, "error": "Foul transition rejected: " + transition.reason}
	return _record_accepted_foul(team_code, player_id, transition)


func _record_accepted_foul(team_code: String, player_id: String, transition) -> Dictionary:
	if not box_score.record(team_code, player_id, {"personal_fouls": 1}):
		return {"accepted": false, "error": "Personal-foul statistic could not be recorded."}
	var transitions: Array[Dictionary] = [_transition_record(transition)]
	if bool(transition.state_changes.get("disqualified", false)):
		var replacement = rotation_service.replace_disqualified(
			game, game.team_state(team_code), player_id, rules_service, profiles_by_team[team_code]
		)
		if not replacement.accepted:
			return {"accepted": false, "error": String(replacement.error)}
		if step_in_progress:
			step_substitutions.append({
				"team_code": team_code,
				"out": String(replacement.get("out", player_id)),
				"in": String(replacement.get("in", "")),
				"reason": "foul_out_replacement",
				"transition": replacement.get("transition", {}).duplicate(true),
			})
		transitions.append({
			"accepted": true,
			"reason": "Foul-out replacement completed.",
			"state_changes": replacement,
		})
	return {
		"accepted": true,
		"penalty": bool(transition.state_changes.get("penalty", false)),
		"transitions": transitions,
	}


func _apply_cpu_coaching() -> Dictionary:
	for team_code in cpu_team_codes:
		var own = game.team_state(team_code)
		var opponent = game.team_state(game.opponent_team_code(team_code))
		if own.coaching == null:
			continue
		var context = CoachingContextScript.new()
		context.own_roster = own.roster
		context.opponent_roster = opponent.roster
		context.own_state = own.coaching
		context.opponent_state = opponent.coaching
		context.quarter = game.period_index
		context.is_overtime = game.phase == "overtime"
		context.game_clock = game.game_clock_seconds
		context.own_score = own.score
		context.opponent_score = opponent.score
		_fill_coaching_summary(context, own, opponent)
		context.evaluation_event_count = outcomes.size()
		context.previous_evaluation_count = int(cpu_previous_fga.get(team_code, 0))
		context.timeout_requests_left = max(0, game.config.timeouts_regulation - own.timeouts_regulation_used)
		var validation = coaching_service.apply_cpu_coaching(context)
		if not validation.valid:
			return {"accepted": false, "error": "CPU coaching update failed: " + str(validation.issues)}
		coaching_update_count += 1
		cpu_previous_fga[team_code] = context.own_fga
	return {"accepted": true}


func _fill_coaching_summary(context, own: TeamGameState, opponent: TeamGameState) -> void:
	var own_totals = box_score.team_totals(own.team_code)
	var opponent_totals = box_score.team_totals(opponent.team_code)
	context.own_fga = int(own_totals.fga)
	context.own_tpa = int(own_totals.three_attempted)
	context.opponent_fga = int(opponent_totals.fga)
	context.opponent_tpa = int(opponent_totals.three_attempted)
	for entry in own.roster.entries:
		var line = box_score.line(own.team_code, entry.player_id)
		context.own_usage[entry.player_id] = int(line.get("fga", 0))
		if String(profiles_by_team[own.team_code][entry.player_id].slot) in ["C", "PF"]:
			context.own_big_fga += int(line.get("fga", 0))
	for entry in opponent.roster.entries:
		var line = box_score.line(opponent.team_code, entry.player_id)
		context.opponent_usage[entry.player_id] = int(line.get("fga", 0))
		if String(profiles_by_team[opponent.team_code][entry.player_id].slot) in ["C", "PF"]:
			context.opponent_big_fga += int(line.get("fga", 0))


func _try_requested_timeout() -> Dictionary:
	for team in [game.home, game.away]:
		if team.coaching == null or not team.coaching.timeout_requested:
			continue
		var in_control = game.flow == GameState.Flow.LIVE_BALL and game.possession_team_code == team.team_code
		var request = rules_service.request_timeout(game, team.team_code, in_control)
		if not request.accepted:
			if game.flow == GameState.Flow.LIVE_BALL and not in_control:
				continue
			return _fail("Coaching timeout request rejected: " + request.reason)
		var resume = rules_service.resume_after_timeout(game)
		if not resume.accepted:
			return _fail("Timeout resume rejected: " + resume.reason)
		var restart_team = game.restart_team_code
		var restart = rules_service.begin_restart(game, restart_team, "timeout", game.restart_spot_name)
		if not restart.accepted:
			return _fail("Timeout restart rejected: " + restart.reason)
		var inbound = rules_service.complete_inbound(game)
		if not inbound.accepted:
			return _fail("Timeout inbound rejected: " + inbound.reason)
		return _record_outcome({
			"kind": "timeout",
			"team_code": team.team_code,
			"transitions": [
				_transition_record(request),
				_transition_record(resume),
				_transition_record(restart),
				_transition_record(inbound),
			],
		})
	return {}


func _resume_timeout() -> Dictionary:
	var resume = rules_service.resume_after_timeout(game)
	if not resume.accepted:
		return _fail("Timeout resume rejected: " + resume.reason)
	return _record_outcome({"kind": "timeout_resume", "transition": _transition_record(resume)})


func _resolve_pending_dead_ball() -> Dictionary:
	if game.restart_team_code.is_empty():
		return _fail("Simulation reached dead ball without a legal restart.")
	var reason = game.restart_reason
	if reason.is_empty():
		reason = "foul"
	var restart = rules_service.begin_restart(game, game.restart_team_code, reason, game.restart_spot_name)
	if not restart.accepted:
		return _fail("Dead-ball restart rejected: " + restart.reason)
	var inbound = _complete_inbound()
	if not inbound.accepted:
		return inbound
	return _record_outcome({
		"kind": "restart",
		"team_code": game.possession_team_code,
		"transitions": [_transition_record(restart), inbound.outcome],
	})


func _make_context():
	var context = ContextScript.new()
	context.game = game
	context.box_score = box_score
	context.offense = game.team_state(game.possession_team_code)
	context.defense = game.team_state(game.opponent_team_code(game.possession_team_code))
	context.offense_profiles = profiles_by_team[context.offense.team_code]
	context.defense_profiles = profiles_by_team[context.defense.team_code]
	return context


func _active_profiles(team: TeamGameState) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for player_id in team.active_player_ids:
		if profiles_by_team[team.team_code].has(player_id):
			result.append(profiles_by_team[team.team_code][player_id])
	return result


func _best_rebounder(candidates: Array[Dictionary], attribute: String) -> Dictionary:
	var best = candidates[0]
	for candidate in candidates:
		if float(candidate.get(attribute, 0.0)) > float(best.get(attribute, 0.0)):
			best = candidate
	return best


func _center_id(team: TeamGameState) -> String:
	var candidates = _active_profiles(team)
	for player in candidates:
		if String(player.slot) == "C":
			return String(player.id)
	return String(candidates[0].id) if not candidates.is_empty() else ""


func _score_period_index() -> int:
	return 4 + game.overtime_number - 1 if game.phase == "overtime" else game.period_index


func _period_number() -> int:
	return 4 + game.overtime_number if game.phase == "overtime" else game.period_index + 1


func _current_score_map() -> Dictionary:
	return {
		game.home.team_code: game.home.score,
		game.away.team_code: game.away.score,
	}


func _track_substitutions(team_code: String, rotation: Dictionary, reason: String) -> void:
	if not step_in_progress:
		return
	for change in rotation.get("substitutions", []):
		var transition: Dictionary = change.get("transition", {})
		if not bool(transition.get("accepted", false)):
			continue
		step_substitutions.append({
			"team_code": team_code,
			"out": String(change.get("out", "")),
			"in": String(change.get("in", "")),
			"reason": reason,
			"transition": transition.duplicate(true),
		})


func _transition_record(transition) -> Dictionary:
	return {
		"accepted": transition.accepted,
		"reason": transition.reason,
		"state_changes": transition.state_changes.duplicate(true),
		"required_next_action": transition.required_next_action,
		"consequence": transition.consequence.duplicate(true),
	}


func _record_outcome(outcome: Dictionary) -> Dictionary:
	outcome["sequence"] = outcomes.size()
	outcome["period"] = int(outcome.get("period", _period_number()))
	outcomes.append(outcome.duplicate(true))
	return {"accepted": true, "finished": game.final, "outcome": outcome}


func _finalize_step_events(step_result: Dictionary) -> Dictionary:
	var step_outcomes: Array[Dictionary] = []
	for index in range(step_outcome_start, outcomes.size()):
		step_outcomes.append(outcomes[index].duplicate(true))
	if step_outcomes.is_empty():
		step_in_progress = false
		step_substitutions.clear()
		return step_result
	var primary_outcome = step_outcomes.back().duplicate(true)
	primary_outcome["step_outcomes"] = step_outcomes
	var chunk = event_builder.build_chunk(
		primary_outcome,
		step_state_before,
		game.snapshot(),
		step_count,
		step_substitutions
	)
	event_chunks.append(chunk.duplicate(true))
	gameplay_events.append_array((chunk.get("events", []) as Array).duplicate(true))
	step_result["event_chunk"] = chunk
	if not bool(chunk.get("valid", false)):
		failed_error = String(chunk.get("error", "Gameplay event construction failed."))
		step_result["accepted"] = false
		step_result["error"] = failed_error
	step_in_progress = false
	step_substitutions.clear()
	return step_result


func _fail(message: String) -> Dictionary:
	failed_error = message
	return {"accepted": false, "error": message}


func _make_result():
	var result = ResultScript.new()
	result.seed_value = simulation_seed
	result.rng_draw_count = random.draw_count if random != null else 0
	result.coaching_update_count = coaching_update_count
	result.outcomes = outcomes.duplicate(true)
	result.gameplay_events = gameplay_events.duplicate(true)
	result.event_chunks = event_chunks.duplicate(true)
	if game == null:
		result.completed = false
		result.accepted = false
		result.error = failed_error if not failed_error.is_empty() else "Simulation has not been initialized."
		return result
	result.completed = game.final
	result.accepted = failed_error.is_empty()
	result.error = failed_error
	result.winner_team_code = game.winner_team_code
	result.final_score = {
		game.home.team_code: game.home.score,
		game.away.team_code: game.away.score,
	}
	result.box_score = box_score.final_snapshot(game) if box_score != null else {}
	result.score_adjustments = game.terminal_score_adjustments.duplicate(true)
	result.period_scores = (box_score.period_scores as Dictionary).duplicate(true) if box_score != null else {}
	result.game_state_snapshot = game.snapshot()
	if game.final and not _box_score_reconciles():
		result.accepted = false
		result.completed = false
		result.error = "Final box-score points do not reconcile with GameState."
	return result


func _box_score_reconciles() -> bool:
	if box_score == null or game == null:
		return false
	var points_by_team = {
		game.home.team_code: int(box_score.team_totals(game.home.team_code).points),
		game.away.team_code: int(box_score.team_totals(game.away.team_code).points),
	}
	for adjustment in game.terminal_score_adjustments:
		var team_code = String(adjustment.get("team_code", ""))
		if not points_by_team.has(team_code) or int(adjustment.get("points", 0)) <= 0:
			return false
		points_by_team[team_code] += int(adjustment.points)
	return (
		points_by_team[game.home.team_code] == game.home.score
		and points_by_team[game.away.team_code] == game.away.score
	)
