class_name RealTimeCourtWorld
extends Node

signal possession_changed(team_code: String, handler_id: String)
signal scenario_finished(scenario: String)
signal lineup_changed(team_code: String)

const AgentScript = preload("res://game/realtime/real_time_player_agent.gd")
const TeamControllerScript = preload("res://game/realtime/real_time_team_controller.gd")
const BallStateScript = preload("res://game/realtime/real_time_ball_state.gd")
const GameAuthorityScript = preload("res://game/realtime/real_time_game_authority.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const SideCatchAuditScript = preload("res://game/realtime/side_catch_audit.gd")
const PassRegistryScript = preload("res://game/realtime/real_time_pass_registry.gd")
const ExecutionReceiptRegistryScript = preload("res://game/realtime/real_time_execution_receipt_registry.gd")

const FIXED_TICK_HZ := 60
const FIXED_STEP_SECONDS := 1.0 / float(FIXED_TICK_HZ)
const SETTLED_SPACING_TICKS := 48
const MAX_HALF_COURT_SETUP_TICKS := 180
const HALF_COURT_SPACING_TOLERANCE := 0.045
const ACTION_DECISION_HOLD_TICKS := 12
const CONTINUOUS_ACTIONS := [
	"PICK_AND_ROLL", "DRIVE", "ISOLATION", "OFF_BALL_SCREEN", "POST", "DRIVE_AND_KICK",
]
const SLOT_ORDER := ["PG", "SG", "SF", "PF", "C"]

var agents: Array = []
var agents_by_id: Dictionary = {}
var team_controllers: Dictionary = {}
var team_agents: Dictionary = {}
var home_team_code: String = ""
var away_team_code: String = ""
var data_repository
var possession_team_code: String = ""
var ball = BallStateScript.new()
var ball_owner_id: String:
	get:
		return ball.owner_id
	set(value):
		ball.owner_id = value
var ball_position: Vector2:
	get:
		return ball.position
	set(value):
		ball.position = value
var ball_state: String:
	get:
		return "CARRIED" if ball.state == "CONTROLLED" else ball.state
var ball_runtime_state: String:
	get:
		return ball.state
var world_phase: String = ""
var tick_index: int = 0
var phase_tick_count: int = 0
var possession_switch_count: int = 0
var possession_history: Array[Dictionary] = []
var event_history: Array[Dictionary] = []
var configuration_issues: Array[String] = []
var simulation_enabled: bool = true
var simulation_speed: float = 1.0
var selected_scenario: String = "CONTINUOUS"
var selected_coverage: String = ""
var scenario_completed: bool = false
var invariant_failure: String = ""
var real_time_seed: int = 80123
var random_draw_count: int:
	get:
		return game_authority.random_draw_count() if game_authority != null else 0
var outcomes_enabled: bool = false
var lifecycle_enabled: bool = false
var game_authority
var last_outcome: Dictionary = {}
var _tick_accumulator: float = 0.0
var _scenario_action_index: int = 0
var _active_action_ticks: int = 0
var _pending_pass_purpose: String = ""
var _pending_pass_context: Dictionary = {}
var _closeout_defender_id: String = ""
var _closeout_ticks: int = 0
var _pending_shot: Dictionary = {}
var _pending_turnover: Dictionary = {}
var _rebound_ticks: int = 0
var _rebound_source: String = ""
var _rebound_serial := 0
var _active_rebound_id := ""
var period_end_shot_in_flight := false
var _shot_resolution_committing := false
var _free_throw_ticks: int = 0
var _last_pass_assister_id: String = ""
var _pending_creation_source: String = ""
var _continuation_watchdog_passes: int = 0
var _continuation_watchdog_resets: int = 0
var _continuation_watchdog_actions: int = 0
var _inbounder_id: String = ""
var _inbound_receiver_id: String = ""
var _inbound_spot := Vector2.ZERO
var _inbound_receiver_target := Vector2.ZERO
var possession_action_count := 0
var possession_secondary_action_count := 0
var possession_third_plus_action_count := 0
var possession_ended_on_first_action := false
var possession_reset_count := 0
var possession_reversal_count := 0
var possession_extra_pass_count := 0
var possession_recent_actions: Array[String] = []
var possession_primary_action := ""
var possession_id := ""
var telemetry_action_number := 0
var telemetry_primary_action := ""
var telemetry_creation_source := ""
var _possession_serial := 0
var _event_sequence := 0
var _pass_observation: Dictionary = {}
var _catch_observation: Dictionary = {}
var side_catch_audit_enabled := true
var side_catch_audit = SideCatchAuditScript.new()
var _pass_selection_observation: Dictionary = {}
var pass_registry = PassRegistryScript.new()
var _active_pass: Dictionary = {}
var execution_receipts = ExecutionReceiptRegistryScript.new()
var execution_receipts_enabled := true
var semantic_observation_enabled := true
var _active_receipt_id := ""
var _receipt_by_action_id: Dictionary = {}
var _receipt_by_pass_id: Dictionary = {}
var _receipt_by_shot_id: Dictionary = {}
var _receipt_ids_by_possession: Dictionary = {}
var _semantic_receipt_by_pass_id: Dictionary = {}
var _semantic_receipt_by_shot_id: Dictionary = {}
var _semantic_parent_receipt_by_receipt_id: Dictionary = {}
var _semantic_parent_receipt_by_action_id: Dictionary = {}
var _semantic_pending_action_parent_by_possession: Dictionary = {}
var _semantic_rebound_receipt_by_possession: Dictionary = {}
var _semantic_closed_pass_ids: Dictionary = {}


func _ready() -> void:
	set_physics_process(simulation_enabled)


func has_pending_shot() -> bool:
	return not _pending_shot.is_empty()


func configure(
	home_roster,
	away_roster,
	repository,
	initial_attacks_left: bool = true,
	home_coaching = null,
	away_coaching = null,
	p_seed: int = 80123,
	enable_outcomes: bool = false,
	rules_config = null,
	defer_game_start: bool = false
) -> Array[String]:
	configuration_issues.clear()
	data_repository = repository
	agents.clear()
	agents_by_id.clear()
	team_controllers.clear()
	team_agents.clear()
	possession_history.clear()
	event_history.clear()
	possession_id = ""
	telemetry_action_number = 0
	telemetry_primary_action = ""
	telemetry_creation_source = ""
	_possession_serial = 0
	_event_sequence = 0
	_pass_observation.clear()
	_catch_observation.clear()
	_pass_selection_observation.clear()
	pass_registry.reset()
	_active_pass.clear()
	execution_receipts = ExecutionReceiptRegistryScript.new()
	_active_receipt_id = ""
	_receipt_by_action_id.clear()
	_receipt_by_pass_id.clear()
	_receipt_by_shot_id.clear()
	_receipt_ids_by_possession.clear()
	_semantic_receipt_by_pass_id.clear()
	_semantic_receipt_by_shot_id.clear()
	_semantic_parent_receipt_by_receipt_id.clear()
	_semantic_parent_receipt_by_action_id.clear()
	_semantic_pending_action_parent_by_possession.clear()
	_semantic_rebound_receipt_by_possession.clear()
	_semantic_closed_pass_ids.clear()
	side_catch_audit.reset()
	tick_index = 0
	phase_tick_count = 0
	possession_switch_count = 0
	possession_action_count = 0
	possession_secondary_action_count = 0
	possession_third_plus_action_count = 0
	possession_reset_count = 0
	possession_reversal_count = 0
	possession_extra_pass_count = 0
	possession_recent_actions.clear()
	possession_primary_action = ""
	_pending_creation_source = ""
	_continuation_watchdog_actions = 0
	_continuation_watchdog_passes = 0
	_continuation_watchdog_resets = 0
	_scenario_action_index = 0
	_active_action_ticks = 0
	_pending_pass_purpose = ""
	_pending_pass_context.clear()
	_closeout_defender_id = ""
	_closeout_ticks = 0
	_pending_shot.clear()
	_pending_turnover.clear()
	_rebound_ticks = 0
	_rebound_source = ""
	_rebound_serial = 0
	_active_rebound_id = ""
	period_end_shot_in_flight = false
	_free_throw_ticks = 0
	_last_pass_assister_id = ""
	_inbounder_id = ""
	_inbound_receiver_id = ""
	_tick_accumulator = 0.0
	scenario_completed = false
	invariant_failure = ""
	real_time_seed = p_seed
	outcomes_enabled = enable_outcomes
	lifecycle_enabled = enable_outcomes and defer_game_start
	game_authority = null
	last_outcome.clear()
	ball = BallStateScript.new()
	if repository == null:
		configuration_issues.append("BasketballDataRepository is unavailable.")
		return configuration_issues.duplicate()
	if home_roster == null or away_roster == null:
		configuration_issues.append("Both real-time court rosters are required.")
		return configuration_issues.duplicate()
	home_team_code = _roster_team_code(home_roster)
	away_team_code = _roster_team_code(away_roster)
	if home_team_code.is_empty() or away_team_code.is_empty() or home_team_code == away_team_code:
		configuration_issues.append("The real-time court requires two distinct PFA teams.")
		return configuration_issues.duplicate()

	var home_starters = _starters_by_slot(home_roster, home_team_code)
	var away_starters = _starters_by_slot(away_roster, away_team_code)
	if not configuration_issues.is_empty():
		return configuration_issues.duplicate()

	team_agents[home_team_code] = []
	team_agents[away_team_code] = []
	for pair in [[home_roster, home_team_code, home_starters], [away_roster, away_team_code, away_starters]]:
		var roster = pair[0]
		var team_code = String(pair[1])
		var starters: Dictionary = pair[2]
		for slot in SLOT_ORDER:
			var entry = starters[slot]
			var rating = repository.get_rating(entry.stint_key)
			var attributes = repository.get_attributes(entry.stint_key)
			var agent = AgentScript.new()
			agent.configure(
				entry,
				team_code,
				int(rating.overall) if rating != null else -1,
				attributes.values if attributes != null else {},
				Vector2(0.5, 0.5)
			)
			if agents_by_id.has(agent.player_id):
				configuration_issues.append("Duplicate active player ID %s." % agent.player_id)
				return configuration_issues.duplicate()
			agents.append(agent)
			agents_by_id[agent.player_id] = agent
			team_agents[team_code].append(agent)

	if agents.size() != 10:
		configuration_issues.append("The real-time court did not create exactly ten active agents.")
		return configuration_issues.duplicate()

	var home_controller = TeamControllerScript.new()
	home_controller.configure(home_team_code, team_agents[home_team_code], home_coaching)
	var away_controller = TeamControllerScript.new()
	away_controller.configure(away_team_code, team_agents[away_team_code], away_coaching)
	team_controllers[home_team_code] = home_controller
	team_controllers[away_team_code] = away_controller

	if outcomes_enabled:
		game_authority = GameAuthorityScript.new()
		var authority_result = game_authority.initialize(
			repository,
			home_roster,
			away_roster,
			home_coaching,
			away_coaching,
			p_seed,
			rules_config,
			defer_game_start
		)
		if not bool(authority_result.get("accepted", false)):
			configuration_issues.append(String(authority_result.get("error", "Game authority initialization failed.")))
			return configuration_issues.duplicate()

	possession_team_code = home_team_code
	home_controller.set_offense(String(home_starters["PG"].player_id), initial_attacks_left)
	away_controller.set_defense(not initial_attacks_left)
	for slot in SLOT_ORDER:
		var home_agent = home_controller.agents_by_slot[slot]
		home_agent.position = home_controller.initial_offense_position_for_slot(slot)
		home_agent.target_position = home_agent.position
		var away_agent = away_controller.agents_by_slot[slot]
		away_agent.position = away_controller.initial_defense_position_for_slot(slot, home_controller)
		away_agent.target_position = away_agent.position
		away_agent.matchup_player_id = String(home_controller.agents_by_slot[slot].player_id)
	ball.set_carrier(
		String(home_controller.agents_by_slot["PG"].player_id),
		home_team_code,
		home_controller.agents_by_slot["PG"].position
	)
	world_phase = "TRANSITION"
	if not lifecycle_enabled:
		_begin_telemetry_possession(home_team_code, false)
	_record_possession()
	_refresh_intents()
	return []


func start_scenario(scenario: String, coverage: String = "") -> bool:
	var allowed_scenarios := [
		"CONTINUOUS", "PICK_AND_ROLL", "DRIVE", "DRIVE_AND_KICK", "ISOLATION",
		"POST", "CUT", "OFF_BALL_SCREEN", "PASS",
	]
	if outcomes_enabled:
		allowed_scenarios.append_array([
			"OPEN_SHOT", "CONTESTED_SHOT", "THREE_POINT_SHOT", "RIM_ATTEMPT",
			"BLOCK_ATTEMPT", "SHOOTING_FOUL", "PASS_TURNOVER", "HANDLE_TURNOVER",
		])
	if not allowed_scenarios.has(scenario):
		push_error("Unsupported real-time scenario: " + scenario)
		return false
	if not coverage.is_empty() and not ["drop", "switch", "hedge", "ice"].has(coverage):
		push_error("Unsupported real-time screen coverage: " + coverage)
		return false
	if outcomes_enabled and ball.state in ["PASS_FLIGHT", "SHOT_FLIGHT", "REBOUNDABLE_BALL"]:
		push_warning("Complete the active ball outcome before starting another scenario.")
		return false
	if outcomes_enabled and game_authority.game.flow == game_authority.game.Flow.FREE_THROW_PENDING:
		push_warning("Complete the free-throw sequence before starting another scenario.")
		return false
	if ball.state == "PASS_FLIGHT":
		var passer = agents_by_id.get(ball.pass_source_id)
		_cancel_active_pass("CANCELED")
		if passer != null:
			ball.cancel_pass(passer.position)
	_pending_pass_purpose = ""
	_pending_creation_source = ""
	_closeout_ticks = 0
	_closeout_defender_id = ""
	for team_code in team_controllers:
		team_controllers[team_code].active_team_action = null
	if outcomes_enabled and world_phase == "DECISION_POINT":
		world_phase = "HALF_COURT"
	selected_scenario = scenario
	selected_coverage = coverage
	scenario_completed = false
	_scenario_action_index = 0
	_active_action_ticks = 0
	if world_phase == "HALF_COURT":
		phase_tick_count = SETTLED_SPACING_TICKS
	return true


func set_simulation_enabled(enabled: bool) -> void:
	simulation_enabled = enabled
	set_physics_process(enabled)


func set_simulation_speed(speed: float) -> void:
	if speed < 0.25 or speed > 4.0:
		push_error("Real-time court speed must be between 0.25x and 4x.")
		return
	_last_pass_assister_id = ""
	simulation_speed = speed


func advance_ticks(count: int) -> void:
	if count < 0:
		push_error("Real-time court tick count cannot be negative.")
		return
	for _index in range(count):
		_advance_fixed_step()


func force_demo_possession_change() -> void:
	if outcomes_enabled or agents.size() != 10 or possession_team_code.is_empty():
		return
	_switch_demo_possession()


func synchronize_restart(team_code: String, preferred_handler_id: String = "") -> void:
	if ball.state == "SHOT_FLIGHT" and not _shot_resolution_committing:
		_fail_invariant("A restart cannot clear or replace an unresolved shot in flight.")
		return
	_pending_shot.clear()
	_pending_turnover.clear()
	_pending_pass_purpose = ""
	_pending_creation_source = ""
	_last_pass_assister_id = ""
	for controller in team_controllers.values():
		controller.active_team_action = null
	_adopt_authoritative_possession(team_code, preferred_handler_id, ball.position)


func synchronize_substitutions(substitutions: Array) -> void:
	_apply_foul_substitutions(substitutions)


func begin_inbound() -> bool:
	if not lifecycle_enabled or game_authority == null \
	or game_authority.game.flow != game_authority.game.Flow.THROW_IN_PENDING:
		_fail_invariant("Inbound setup requires a pending lifecycle throw-in.")
		return false
	var team_code = String(game_authority.game.restart_team_code)
	var previous_offense = team_controllers.get(possession_team_code)
	if previous_offense == null or not team_controllers.has(team_code):
		_fail_invariant("Inbound has no valid team controller.")
		return false
	var attacks_left: bool = previous_offense.attacks_left if team_code == possession_team_code else not previous_offense.attacks_left
	var spot = String(game_authority.game.restart_spot_name)
	_inbound_spot = CourtSpaceScript.inbound_zone("INBOUND", attacks_left) \
		if spot == "ENDLINE" else CourtSpaceScript.zone(spot, attacks_left)
	_inbound_receiver_target = _inbound_spot.lerp(Vector2(0.5, 0.5), 0.25)
	var inbounder = _nearest_agent_on_team(team_code, _inbound_spot)
	var offense = team_controllers[team_code]
	var receiver = offense.agents_by_slot.get("PG")
	if receiver == inbounder:
		receiver = offense.agents_by_slot.get("SG")
	if inbounder == null or receiver == null or receiver == inbounder:
		_fail_invariant("Inbound requires distinct active inbounder and receiver.")
		return false
	synchronize_restart(team_code, inbounder.player_id)
	if not invariant_failure.is_empty():
		return false
	_inbounder_id = inbounder.player_id
	_inbound_receiver_id = receiver.player_id
	world_phase = "INBOUND_SETUP"
	phase_tick_count = 0
	_record_event("INBOUND_SETUP", team_code, _inbounder_id, spot)
	_refresh_intents()
	return true


func validate_invariants() -> Array[String]:
	var issues: Array[String] = []
	if agents.size() != 10 or agents_by_id.size() != 10:
		issues.append("Expected ten unique active agents.")
	if ball.state == "PASS_FLIGHT":
		if not ball.owner_id.is_empty():
			issues.append("A pass in flight must not have a ball owner.")
		if not agents_by_id.has(ball.pass_source_id) or not agents_by_id.has(ball.pass_receiver_id):
			issues.append("A pass in flight must reference active source and receiver agents.")
	elif ball.state == "SHOT_FLIGHT":
		var pending_shooter = String(_pending_shot.get("shooter_id", ""))
		var pending_shot_id = String(_pending_shot.get("shot_id", ""))
		if not ball.owner_id.is_empty() \
		or ball.shot_source_id.is_empty() \
		or pending_shooter.is_empty() \
		or ball.shot_source_id != pending_shooter \
		or pending_shot_id.is_empty() \
		or not ball.shot_outcome_id.is_empty() and ball.shot_outcome_id != pending_shot_id:
			issues.append("A shot in flight must reference an active shooter and pending outcome.")
	elif ball.state == "REBOUNDABLE_BALL":
		if not ball.owner_id.is_empty() or _pending_shot.size() > 0:
			issues.append("A reboundable ball must not have an owner or pending shot.")
	elif ball.state == "CONTROLLED":
		var owner = agents_by_id.get(ball.owner_id)
		if owner == null or owner.team_code != possession_team_code:
			issues.append("The controlled ball owner must be an active player on the possession team.")
	else:
		issues.append("Unsupported ball state: %s." % ball.state)
	if game_authority != null and game_authority.game != null:
		if game_authority.game.flow == game_authority.game.Flow.LIVE_BALL \
		and game_authority.game.possession_team_code != possession_team_code:
			issues.append("Real-Time possession does not match the authoritative GameState.")
		for team_code in [home_team_code, away_team_code]:
			var state = game_authority.game.team_state(team_code)
			if state == null or state.active_player_ids.size() != 5 \
			or team_agents.get(team_code, []).size() != 5:
				issues.append("Real-Time lineup does not match the authoritative five-player lineup.")
				continue
			var authoritative_ids: Array[String] = state.active_player_ids.duplicate()
			var world_ids: Array[String] = []
			for agent in team_agents.get(team_code, []):
				world_ids.append(agent.player_id)
			authoritative_ids.sort()
			world_ids.sort()
			if authoritative_ids != world_ids:
				issues.append("Real-Time active players do not match the authoritative GameState lineup.")
			if state.disqualified_ids.has(ball.owner_id) and ball.owner_id in state.active_player_ids:
				issues.append("A disqualified player still owns the live ball.")
			var totals = game_authority.box_score.team_totals(team_code)
			if int(totals.get("points", 0)) != state.score:
				issues.append("Authoritative score does not reconcile with accepted box-score points.")
	if not invariant_failure.is_empty():
		issues.append(invariant_failure)
	return issues


func snapshot() -> Dictionary:
	var sorted_agents = agents.duplicate()
	sorted_agents.sort_custom(func(a, b): return a.player_id < b.player_id)
	var agent_snapshots: Array[Dictionary] = []
	for agent in sorted_agents:
		agent_snapshots.append(agent.snapshot())
	var teams: Array[Dictionary] = []
	var sorted_team_codes: Array[String] = [home_team_code, away_team_code]
	sorted_team_codes.sort()
	for team_code in sorted_team_codes:
		var controller = team_controllers.get(team_code)
		teams.append({
			"team_code": team_code,
			"phase": controller.phase if controller != null else "",
			"attacks_left": controller.attacks_left if controller != null else false,
			"handler_id": controller.handler_id if controller != null else "",
			"active_team_action": (
				controller.active_team_action.snapshot()
				if controller != null and controller.active_team_action != null
				else {}
			),
			"action_history": controller.action_history.duplicate(true) if controller != null else [],
		})
	return {
		"tick_index": tick_index,
		"elapsed_seconds": float(tick_index) / float(FIXED_TICK_HZ),
		"real_time_seed": real_time_seed,
		"random_draw_count": random_draw_count,
		"outcomes_enabled": outcomes_enabled,
		"last_outcome": last_outcome.duplicate(true),
		"game_authority": game_authority.snapshot() if game_authority != null else {},
		"home_team_code": home_team_code,
		"away_team_code": away_team_code,
		"possession_team_code": possession_team_code,
		"ball": ball.snapshot(),
		"ball_owner_id": ball_owner_id,
		"ball_state": ball_state,
		"ball_x": ball_position.x,
		"ball_y": ball_position.y,
		"world_phase": world_phase,
		"phase_tick_count": phase_tick_count,
		"possession_switch_count": possession_switch_count,
		"possession_action_count": possession_action_count,
		"possession_secondary_action_count": possession_secondary_action_count,
		"possession_third_plus_action_count": possession_third_plus_action_count,
		"possession_reset_count": possession_reset_count,
		"possession_reversal_count": possession_reversal_count,
		"possession_extra_pass_count": possession_extra_pass_count,
		"continuation_watchdog_passes": _continuation_watchdog_passes,
		"continuation_watchdog_resets": _continuation_watchdog_resets,
		"possession_recent_actions": possession_recent_actions.duplicate(),
		"possession_primary_action": possession_primary_action,
		"possession_history": possession_history.duplicate(true),
		"event_history": event_history.duplicate(true),
		"scenario": selected_scenario,
		"scenario_completed": scenario_completed,
		"teams": teams,
		"agents": agent_snapshots,
	}


func _physics_process(delta: float) -> void:
	if not simulation_enabled or agents.size() != 10:
		return
	_tick_accumulator += delta * simulation_speed
	var steps := 0
	while _tick_accumulator >= FIXED_STEP_SECONDS and steps < 8:
		_advance_fixed_step()
		_tick_accumulator -= FIXED_STEP_SECONDS
		steps += 1


func _advance_fixed_step() -> void:
	if agents.size() != 10 or scenario_completed or not invariant_failure.is_empty():
		return
	tick_index += 1
	phase_tick_count += 1
	if world_phase in ["SHOT_FLIGHT", "REBOUND", "FREE_THROW", "INBOUND_SETUP", "INBOUND_PASS"]:
		pass
	elif world_phase == "TRANSITION":
		var handler = agents_by_id.get(ball_owner_id)
		var offense = team_controllers.get(possession_team_code)
		if handler != null and offense != null \
		and _handler_reached_frontcourt(handler.position, offense.attacks_left):
			_enter_half_court()
	elif world_phase == "HALF_COURT":
		var offense = team_controllers.get(possession_team_code)
		if offense != null and offense.active_team_action == null \
		and phase_tick_count >= SETTLED_SPACING_TICKS \
		and (
			_offense_spacing_established(offense)
			or phase_tick_count >= MAX_HALF_COURT_SETUP_TICKS
		):
			_start_next_scenario_action()
		elif offense != null and offense.active_team_action != null:
			_advance_team_action(offense, team_controllers.get(_opponent_team_code(possession_team_code)))

	_refresh_intents()
	for agent in agents:
		var movement_multiplier := 1.0
		if agent.team_code == possession_team_code:
			movement_multiplier = _pace_movement_multiplier(
				team_controllers.get(possession_team_code)
			)
		agent.advance_fixed_step(
			FIXED_STEP_SECONDS,
			_separation_for(agent),
			true,
			movement_multiplier
		)
	if world_phase == "INBOUND_SETUP":
		_advance_inbound_setup()
	match ball.state:
		"PASS_FLIGHT":
			if world_phase == "INBOUND_PASS":
				_advance_inbound_pass()
			else:
				_advance_pass_flight()
		"SHOT_FLIGHT":
			_advance_shot_flight()
		"REBOUNDABLE_BALL":
			_advance_rebound()
		"CONTROLLED":
			if world_phase == "FREE_THROW":
				_advance_free_throw()
			elif world_phase == "INBOUND_SETUP":
				var inbounder = agents_by_id.get(_inbounder_id)
				if inbounder != null:
					ball.position = inbounder.position
			else:
				var owner = agents_by_id.get(ball.owner_id)
				if owner != null:
					ball.update_dribble(owner.position, tick_index, FIXED_STEP_SECONDS)
	if _closeout_ticks > 0:
		_closeout_ticks -= 1
		if _closeout_ticks == 0:
			_closeout_defender_id = ""
	if _continuation_watchdog_resets >= 6:
		_fail_invariant("Secondary-offense watchdog detected repeated reset/reversal looping.")
		return
	if _continuation_watchdog_passes >= 12:
		_fail_invariant("Secondary-offense watchdog detected never-ending continuation passes.")
		return
	if _continuation_watchdog_actions >= 12:
		_fail_invariant("Secondary-offense watchdog detected an action-count loop.")
		return
	_check_ball_invariant()


func _advance_inbound_setup() -> void:
	var inbounder = agents_by_id.get(_inbounder_id)
	var receiver = agents_by_id.get(_inbound_receiver_id)
	if inbounder == null or receiver == null:
		_fail_invariant("Inbound participants are no longer active.")
		return
	if inbounder.position.distance_to(_inbound_spot) > 0.035 \
	or receiver.position.distance_to(_inbound_receiver_target) > 0.07:
		if phase_tick_count > 900:
			_fail_invariant("Inbound players could not reach their positions.")
		return
	var duration = int(clampf(inbounder.position.distance_to(receiver.position) * 65.0, 16.0, 48.0))
	if not _open_pass_identity(_inbounder_id, _inbound_receiver_id, "INBOUND", "INBOUND"):
		return
	if not ball.begin_pass(_inbounder_id, _inbound_receiver_id, inbounder.position, receiver.position, duration, "inbound:%d" % tick_index, _active_pass.pass_id):
		_abandon_unreleased_pass()
		_fail_invariant("Inbound pass could not be released.")
		return
	world_phase = "INBOUND_PASS"
	_record_event("INBOUND_PASS_RELEASED", possession_team_code, _inbounder_id, _inbound_receiver_id, _active_pass)


func _advance_inbound_pass() -> void:
	var receiver = agents_by_id.get(_inbound_receiver_id)
	if receiver == null:
		_fail_invariant("Inbound receiver is no longer active.")
		return
	if not ball.advance_pass(receiver.position):
		return
	if not _close_pass_identity(receiver.player_id, "CAUGHT"):
		return
	if not ball.receive(receiver.player_id, receiver.team_code, receiver.position):
		_fail_invariant("Inbound pass could not be caught.")
		return
	var inbound = game_authority.complete_inbound()
	if not bool(inbound.get("accepted", false)):
		_fail_invariant(String(inbound.get("error", "Inbound completion was rejected.")))
		return
	if not game_authority.record_pass(_inbounder_id, _inbound_receiver_id, receiver.team_code, "INBOUND", {
		"possession_id": possession_id, "primary_action": telemetry_primary_action,
		"action_number": telemetry_action_number, "creation_source": "INBOUND",
		"pass_id": _active_pass.pass_id, "pass_type": "INBOUND",
		"release_tick": _active_pass.release_tick, "intended_receiver_id": _inbound_receiver_id,
		"game_seed": real_time_seed,
	}):
		_fail_invariant("Inbound pass could not be recorded: " + game_authority.last_error)
		return
	_record_event("INBOUND_PASS_CAUGHT", receiver.team_code, receiver.player_id, _inbounder_id, _active_pass)
	_active_pass.clear()
	_adopt_authoritative_possession(receiver.team_code, receiver.player_id, receiver.position)
	var offense = team_controllers.get(receiver.team_code)
	var defense = team_controllers.get(_opponent_team_code(receiver.team_code))
	if offense != null and defense != null:
		offense.set_offense(receiver.player_id, offense.attacks_left)
		defense.set_defense(not offense.attacks_left)
		world_phase = "TRANSITION"
		phase_tick_count = 0
		_refresh_intents()
	_inbounder_id = ""
	_inbound_receiver_id = ""


func _enter_half_court() -> void:
	world_phase = "HALF_COURT"
	phase_tick_count = 0
	var offense = team_controllers.get(possession_team_code)
	var defense = team_controllers.get(_opponent_team_code(possession_team_code))
	if offense != null:
		offense.enter_half_court()
	if defense != null:
		defense.enter_half_court()
	_record_event("HALF_COURT_ENTRY", possession_team_code, ball_owner_id, "")


func _start_next_scenario_action() -> void:
	var kind = ""
	if selected_scenario == "CONTINUOUS":
		kind = _select_continuous_action()
	else:
		if _scenario_action_index > 0:
			return
		if outcomes_enabled and selected_scenario in [
			"OPEN_SHOT", "CONTESTED_SHOT", "THREE_POINT_SHOT", "RIM_ATTEMPT",
			"BLOCK_ATTEMPT", "SHOOTING_FOUL", "PASS_TURNOVER", "HANDLE_TURNOVER",
		]:
			_start_controlled_outcome_scenario(selected_scenario)
			return
		kind = selected_scenario
	_start_team_action(kind)


func _select_continuous_action() -> String:
	if not outcomes_enabled:
		return CONTINUOUS_ACTIONS[
			posmod(_scenario_action_index, CONTINUOUS_ACTIONS.size())
		]
	var offense = team_controllers.get(possession_team_code)
	var handler = agents_by_id.get(ball.owner_id)
	if offense == null or handler == null:
		return CONTINUOUS_ACTIONS[0]
	var lineup: Array = team_agents.get(possession_team_code, [])
	var family_weights = offense.decision_model.action_family_weights(
		handler, lineup, offense.coaching
	)
	family_weights = offense.decision_model.action_family_weights_with_memory(
		handler, lineup, offense.coaching,
		possession_recent_actions,
		possession_action_count
	)
	var weights: Array[float] = []
	for family in CONTINUOUS_ACTIONS:
		weights.append(float(family_weights.get(family, 0.0)))
	var index = game_authority.resolver.random.weighted_index(weights)
	return CONTINUOUS_ACTIONS[index]


func _offense_spacing_established(offense) -> bool:
	for agent in team_agents.get(offense.team_code, []):
		if agent.position.distance_to(agent.target_position) > HALF_COURT_SPACING_TOLERANCE:
			return false
	return true


func _pace_movement_multiplier(offense) -> float:
	if offense == null or offense.coaching == null:
		return 1.0
	match String(offense.coaching.pace):
		"slow":
			return 0.88
		"fast":
			return 1.12
	return 1.0


func _start_team_action(kind: String) -> void:
	var offense = team_controllers.get(possession_team_code)
	var defense = team_controllers.get(_opponent_team_code(possession_team_code))
	if offense == null or defense == null:
		_fail_invariant("Cannot start an action without both team controllers.")
		return
	var handler = agents_by_id.get(ball.owner_id)
	if handler == null:
		_fail_invariant("Cannot start an action without a controlled-ball handler.")
		return
	var coverage = selected_coverage
	if coverage.is_empty():
		coverage = String(defense.coaching.coverage) if defense.coaching != null else "drop"
	if selected_coverage.is_empty() and defense.coaching != null \
	and defense.coaching.defensive_scheme == "switch":
		coverage = "switch"
	offense.handler_id = handler.player_id
	var team_action = offense.select_team_action(kind, coverage)
	if team_action == null:
		_fail_invariant("Team action selection did not produce an action.")
		return
	team_action.spacing_established = _offense_spacing_established(offense)
	team_action.setup_ticks = phase_tick_count
	team_action.handler_id = ball.owner_id
	team_action.pass_edges.clear()
	team_action.coverage = coverage
	team_action.set_phase("SETUP")
	team_action.screen_position = _screen_position(handler, offense.attacks_left)
	team_action.drive_target = CourtSpaceScript.rim(offense.attacks_left)
	team_action.on_ball_defender_id = _defender_for_matchup(defense, handler.player_id)
	var screener = agents_by_id.get(team_action.screener_id)
	team_action.screener_defender_id = (
		_defender_for_matchup(defense, screener.player_id) if screener != null else ""
	)
	team_action.record_intent("SETUP: %s" % kind)
	if team_action.coverage == "ice" and not _is_side_screen(handler.position):
		team_action.record_intent("ICE deferred: the selected screen is not on a side.")
		team_action.coverage = "drop"
	offense.update_action_record()
	_scenario_action_index += 1
	possession_action_count += 1
	_continuation_watchdog_actions += 1
	_continuation_watchdog_passes = 0
	_continuation_watchdog_resets = 0
	if possession_action_count == 1:
		possession_primary_action = kind
	if possession_recent_actions.is_empty() or possession_recent_actions.back() != kind:
		possession_recent_actions.append(kind)
	if possession_recent_actions.size() > 6:
		possession_recent_actions.pop_front()
	if possession_action_count == 2:
		possession_secondary_action_count += 1
	elif possession_action_count >= 3:
		possession_third_plus_action_count += 1
	_active_action_ticks = 0
	telemetry_action_number += 1
	if telemetry_primary_action.is_empty():
		telemetry_primary_action = kind
	telemetry_creation_source = ""
	_record_event("ACTION_SELECTED", possession_team_code, handler.player_id, kind)
	var pending_parent_id := String(
		_semantic_pending_action_parent_by_possession.get(possession_id, "")
	)
	if semantic_observation_enabled and not pending_parent_id.is_empty():
		var parent_receipt := execution_receipts.get_receipt(pending_parent_id)
		var parent_possession_id := String(
			parent_receipt.get("identity", {}).get("possession_id", {}).get("value", "")
		)
		if parent_possession_id == possession_id:
			var parent_action_id := String(
				parent_receipt.get("identity", {}).get("action_id", {}).get("value", "")
			)
			var parent_action_number := int(
				parent_receipt.get("identity", {}).get("action_number", {}).get("value", -1)
			)
			var is_distinct_action: bool = team_action.action_id != parent_action_id \
				and telemetry_action_number > parent_action_number
			var selected_event: Dictionary = event_history.back().duplicate(true)
			selected_event["action_id"] = team_action.action_id
			if is_distinct_action:
				_semantic_parent_receipt_by_action_id[team_action.action_id] = {
					"receipt_id": pending_parent_id,
					"source_event_id": _event_sequence,
					"action_id": team_action.action_id,
					"action_number": telemetry_action_number,
				}
				_record_semantic_event(pending_parent_id, selected_event, "SECONDARY_ACTION_STARTED", {
					"semantic_status": "MATCHED",
					"semantic_endpoint": "SECONDARY_ACTION_STARTED",
					"semantic_class_observed": "RESET",
					"semantic_match": true,
					"execution_matched": true,
					"continuation_observed": true,
					"possession_survived": true,
					"branch": {
						"parent_receipt_id": pending_parent_id,
						"child_action_id": team_action.action_id,
						"branch_tick": tick_index,
						"branch_reason": "Distinct next action selected in the same possession.",
						"action_number": telemetry_action_number,
						"possession_id": possession_id,
					},
				})
			else:
				_record_semantic_event(pending_parent_id, selected_event, "ACTION_BOUNDARY_UNPROVEN", {
					"semantic_status": "UNPROVEN",
					"semantic_failure_reason": "SECONDARY_ACTION_IDENTITY_DID_NOT_ADVANCE",
				})
		_semantic_pending_action_parent_by_possession.erase(possession_id)
	if kind in ["PASS", "POST"]:
		_pending_pass_purpose = "POST_ENTRY" if kind == "POST" else "SCENARIO_PASS"


func _start_controlled_outcome_scenario(scenario: String) -> void:
	var offense = team_controllers.get(possession_team_code)
	var defense = team_controllers.get(_opponent_team_code(possession_team_code))
	if offense == null or defense == null or game_authority == null:
		_fail_invariant("Controlled outcome scenario has no authoritative team state.")
		return
	var handler = agents_by_id.get(ball.owner_id)
	if handler == null:
		_fail_invariant("Controlled outcome scenario has no active ball handler.")
		return
	var rim = CourtSpaceScript.rim(offense.attacks_left)
	var toward_court = 1.0 if rim.x < 0.5 else -1.0
	if scenario == "PASS_TURNOVER":
		var receiver = offense.agents_by_slot.get("SF")
		if receiver == null or receiver.player_id == handler.player_id:
			receiver = offense.agents_by_slot.get("SG")
		if receiver == null or receiver.player_id == handler.player_id:
			_fail_invariant("Pass-turnover scenario has no eligible receiver.")
			return
		handler.position = Vector2(0.50, 0.50)
		receiver.position = Vector2(0.78, 0.50)
		for defender_agent in team_agents.get(defense.team_code, []):
			defender_agent.position = Vector2(0.66, 0.52)
			defender_agent.target_position = defender_agent.position
		var interceptor = _nearest_agent_on_team(defense.team_code, Vector2(0.64, 0.50))
		if interceptor != null:
			interceptor.position = Vector2(0.64, 0.50)
		ball.set_carrier(handler.player_id, possession_team_code, handler.position)
		_start_pass(handler, receiver, null, "CONTROLLED_PASS_TURNOVER")
		_scenario_action_index = 1
		return
	if scenario == "HANDLE_TURNOVER":
		var defender_agent = _nearest_agent_on_team(defense.team_code, handler.position)
		if defender_agent == null:
			_fail_invariant("Handle-turnover scenario has no eligible defender.")
			return
		handler.position = Vector2(0.50, 0.50)
		defender_agent.position = handler.position + Vector2(0.012, 0.0)
		ball.set_carrier(handler.player_id, possession_team_code, handler.position)
		var action = offense.select_team_action("ISOLATION", "drop")
		action.handler_id = handler.player_id
		action.set_phase("DEVELOPING")
		_scenario_action_index = 1
		_resolve_ball_handler_decision(offense, defense, action)
		return

	var shooter = handler
	var preferred_rating = "mid-range-shot"
	var distance = 16.0
	match scenario:
		"THREE_POINT_SHOT":
			preferred_rating = "shot-3pt"
			distance = 24.0
		"RIM_ATTEMPT", "BLOCK_ATTEMPT":
			preferred_rating = "layup"
			distance = 4.0
		"SHOOTING_FOUL":
			preferred_rating = "draw-foul"
			distance = 10.0
		"CONTESTED_SHOT":
			distance = 16.0
	for candidate in team_agents.get(possession_team_code, []):
		if candidate.get_attribute(preferred_rating, 50) > shooter.get_attribute(preferred_rating, 50):
			shooter = candidate
	var shooter_position = Vector2(
		clampf(rim.x + toward_court * distance / 94.0, 0.02, 0.98),
		rim.y
	)
	shooter.position = shooter_position
	shooter.target_position = shooter_position
	shooter.velocity = Vector2.ZERO
	for attacker in team_agents.get(possession_team_code, []):
		if attacker == shooter:
			continue
		attacker.target_position = attacker.position
	var contest_distance = 1.5 if scenario in ["BLOCK_ATTEMPT", "SHOOTING_FOUL"] \
		else (2.5 if scenario in ["CONTESTED_SHOT", "RIM_ATTEMPT"] else 12.0)
	var best_defender = _nearest_agent_on_team(defense.team_code, shooter_position)
	if scenario == "BLOCK_ATTEMPT":
		for candidate in team_agents.get(defense.team_code, []):
			if best_defender == null \
			or candidate.get_attribute("block", 50) > best_defender.get_attribute("block", 50):
				best_defender = candidate
	for defender_agent in team_agents.get(defense.team_code, []):
		if defender_agent == best_defender:
			defender_agent.position = Vector2(
				clampf(shooter_position.x - toward_court * contest_distance / 94.0, 0.02, 0.98),
				shooter_position.y
			)
		else:
			var offset = 0.15 if defender_agent.slot in ["SG", "SF"] else -0.15
			defender_agent.position = Vector2(
				clampf(shooter_position.x - toward_court * 0.12, 0.02, 0.98),
				clampf(shooter_position.y + offset, 0.02, 0.98)
			)
		defender_agent.target_position = defender_agent.position
	offense.set_offense(shooter.player_id, offense.attacks_left)
	defense.set_defense(not offense.attacks_left)
	for slot in SLOT_ORDER:
		var defender_agent = defense.agents_by_slot.get(slot)
		var matchup = offense.agents_by_slot.get(slot)
		if defender_agent != null and matchup != null:
			defender_agent.matchup_player_id = matchup.player_id
	world_phase = "HALF_COURT"
	phase_tick_count = SETTLED_SPACING_TICKS
	ball.set_carrier(shooter.player_id, possession_team_code, shooter.position)
	_start_shot(shooter, null, scenario.to_lower())


func _advance_team_action(offense, defense) -> void:
	var action = offense.active_team_action
	if action == null:
		return
	action.advance_tick()
	_active_action_ticks += 1
	var handler = agents_by_id.get(action.handler_id)
	var screener = agents_by_id.get(action.screener_id)
	if handler == null:
		_fail_invariant("Active team action references a missing handler.")
		return
	match action.phase:
		"SETUP":
			if action.kind in ["PICK_AND_ROLL", "OFF_BALL_SCREEN"]:
				if screener == null:
					_fail_invariant("Screen action references a missing screener.")
					return
				if screener.position.distance_to(action.screen_position) < 0.025 \
				or action.phase_elapsed_ticks >= 90:
					action.set_phase("INITIATED")
					action.record_intent("Screen established at tick %d" % tick_index)
					if action.coverage == "switch":
						_switch_defensive_matchups(defense, action)
					offense.update_action_record()
			elif action.kind == "POST":
				if _active_action_ticks >= 12 and ball.owner_id == handler.player_id:
					var post = agents_by_id.get(action.screener_id)
					if post != null and _start_pass(handler, post, action, "POST_ENTRY"):
						action.set_phase("PASS_FLIGHT")
						action.record_intent("Entry pass to post player")
			elif action.kind == "PASS":
				if _active_action_ticks >= 10:
					var receiver = agents_by_id.get(action.receiver_id)
					if receiver == null or receiver.player_id == handler.player_id:
						receiver = _choose_receiver(handler, offense, defense, "", "SPACER")
					if receiver != null and _start_pass(handler, receiver, action, "SCENARIO_PASS"):
						action.set_phase("PASS_FLIGHT")
			elif action.kind == "CUT":
				if _active_action_ticks >= 8:
					action.set_phase("INITIATED")
					action.record_intent("Cutter begins route to basket")
			elif _active_action_ticks >= 12:
				action.set_phase("INITIATED")
			if action.phase == "INITIATED" and action.kind in [
				"DRIVE", "DRIVE_AND_KICK", "ISOLATION", "CUT",
			]:
				action.record_intent("Action initiated")
				offense.update_action_record()
		"INITIATED":
			if action.phase_elapsed_ticks >= 12:
				action.set_phase("DEVELOPING")
				action.record_intent("Action developing")
				offense.update_action_record()
		"DEVELOPING":
			if action.kind == "POST":
				if action.phase_elapsed_ticks >= 48:
					if outcomes_enabled:
						_resolve_ball_handler_decision(offense, defense, action)
					else:
						_enter_decision_point(offense, action, "POST_UP_DECISION")
			elif action.kind == "CUT":
				var cutter = agents_by_id.get(action.screener_id)
				if cutter != null and cutter.position.distance_to(action.drive_target) < 0.10:
					var receiver = cutter
					if ball.owner_id == handler.player_id and _start_pass(handler, receiver, action, "CUT_PASS"):
						action.set_phase("PASS_FLIGHT")
				elif action.phase_elapsed_ticks >= 180:
					_enter_decision_point(offense, action, "CUT_ROUTE_DECISION")
			elif action.kind == "DRIVE_AND_KICK" and action.phase_elapsed_ticks >= 24:
				var preferred = agents_by_id.get(action.receiver_id)
				if preferred != null and ball.owner_id == handler.player_id \
				and _start_pass(handler, preferred, action, "DRIVE_AND_KICK"):
					action.set_phase("PASS_FLIGHT")
			elif action.kind == "PICK_AND_ROLL":
				if action.phase_elapsed_ticks >= 14 and screener != null:
					var roller_target = _roller_target(action, offense.attacks_left)
					screener.target_position = roller_target
					screener.role = "ROLL"
					screener.intent = "ROLL_TO_RIM"
				if action.phase_elapsed_ticks >= 25:
					_resolve_ball_handler_decision(offense, defense, action)
			elif action.kind == "OFF_BALL_SCREEN":
				if action.phase_elapsed_ticks >= 38:
					var cutter = agents_by_id.get(action.receiver_id)
					if cutter != null and ball.owner_id == handler.player_id \
					and _start_pass(handler, cutter, action, "OFF_BALL_SCREEN_PASS"):
						action.set_phase("PASS_FLIGHT")
			elif action.kind == "PASS":
				if ball.state == "CONTROLLED":
					_enter_decision_point(offense, action, "RECEIVER_DECISION")
			elif action.kind in ["DRIVE", "ISOLATION"]:
				if action.phase_elapsed_ticks >= 30:
					_resolve_ball_handler_decision(offense, defense, action)
		"PASS_FLIGHT":
			pass
		"DECISION_POINT":
			if action.phase_elapsed_ticks >= ACTION_DECISION_HOLD_TICKS:
				_finish_current_action(offense)
		"DRIVE_TO_RIM":
			if ball.state == "CONTROLLED" and ball.owner_id == handler.player_id:
				var rim = CourtSpaceScript.rim(offense.attacks_left)
				if CourtSpaceScript.distance_feet(handler.position, rim) <= 8.0 \
				or action.phase_elapsed_ticks >= 180:
					_start_shot(handler, action, "drive")
		_:
			pass


func _resolve_ball_handler_decision(offense, defense, action) -> void:
	if action == null or ball.state != "CONTROLLED" or ball.owner_id != action.handler_id:
		return
	var handler = agents_by_id.get(ball.owner_id)
	if handler == null:
		return
	if outcomes_enabled and not action.try_begin_outcome_evaluation():
		return
	var audit_defenders: Array = team_agents.get(defense.team_code, [])
	var audit_rim = CourtSpaceScript.rim(offense.attacks_left)
	var audit_clock: float = game_authority.game.shot_clock_seconds if game_authority != null else 24.0
	var audit_advantage: Dictionary = {}
	if (side_catch_audit_enabled and outcomes_enabled and game_authority != null) \
	or not _catch_observation.is_empty():
		audit_advantage = offense.decision_model.evaluate_offensive_advantage(
			handler, team_agents[possession_team_code], audit_defenders, audit_rim, audit_clock, action.kind
		)
		if side_catch_audit_enabled and outcomes_enabled and game_authority != null \
		and telemetry_action_number == 1:
			side_catch_audit.record_first_action({
				"game_seed": real_time_seed, "possession_id": possession_id,
				"offensive_team": possession_team_code, "action_1_family": telemetry_primary_action,
				"action_1_advantage": audit_advantage.duplicate(true),
				"shot_clock_at_decision": audit_clock, "decision_tick": tick_index,
			})
	if outcomes_enabled and action.kind in [
		"DRIVE", "DRIVE_AND_KICK", "ISOLATION", "PICK_AND_ROLL", "POST", "CUT",
	]:
		var defenders: Array = team_agents.get(defense.team_code, [])
		var contact = game_authority.resolve_drive_foul(
			handler, defenders, CourtSpaceScript.rim(offense.attacks_left)
		)
		if bool(contact.get("foul", false)):
			var fouling_team = possession_team_code if bool(contact.offensive_foul) \
				else defense.team_code
			var foul_result = game_authority.apply_non_shooting_foul(
				fouling_team,
				String(contact.fouling_player_id),
				possession_team_code,
				String(contact.fouled_player_id),
				contact
			)
			if not bool(foul_result.get("accepted", false)):
				_fail_invariant(String(foul_result.get("error", "Non-shooting foul was rejected.")))
				return
			_apply_foul_substitutions(foul_result.get("substitutions", []))
			last_outcome = {
				"kind": "non_shooting_foul",
				"foul": contact.duplicate(true),
				"result": foul_result.duplicate(true),
			}
			_record_event("FOUL", fouling_team, String(contact.fouling_player_id), "")
			_resolve_authoritative_stoppage(handler.player_id)
			return
		var turnover_context = game_authority.resolve_handle_turnover(handler, defenders)
		if bool(turnover_context.get("turnover", false)):
			var turnover_result = game_authority.apply_turnover(
				possession_team_code,
				handler.player_id,
				String(turnover_context.get("stealer_id", "")),
				String(turnover_context.get("turnover_type", "live_ball")),
				turnover_context
			)
			if not bool(turnover_result.get("accepted", false)):
				_fail_invariant(String(turnover_result.get("error", "Ball-handler turnover was rejected.")))
				return
			last_outcome = turnover_context.duplicate(true)
			last_outcome["result"] = turnover_result.duplicate(true)
			_record_event("TURNOVER", possession_team_code, handler.player_id, "ball_handle")
			_adopt_authoritative_possession(
				String(turnover_result.team_code),
				String(turnover_context.get("stealer_id", "")),
				ball.position
			)
			_complete_outcome_scenario()
			return
	var decision_metadata := {
		"decision_id": "decision:%d:%s:%s:%d:%d" % [
			real_time_seed, possession_id, action.action_id,
			action.phase_generation, tick_index,
		],
		"decision_id_source": "stable tuple string from game_seed, possession_id, action_id, phase_generation, and tick",
		"decision_id_source_fields": [
			"game_seed", "possession_id", "action_id", "action_phase_generation", "decision_tick",
		],
		"game_seed": real_time_seed,
		"possession_id": possession_id,
		"decision_tick": tick_index,
		"action_number": telemetry_action_number,
		"action_id": action.action_id,
		"action_phase_generation": action.phase_generation,
		"handler_id": handler.player_id,
		"handler_team_id": handler.team_code,
		"primary_action": telemetry_primary_action,
		"creation_source": telemetry_creation_source,
		"action_phase": action.phase,
	}
	var decision = offense.decision_model.evaluate_handler(
		handler,
		team_agents[possession_team_code],
		team_agents[_opponent_team_code(possession_team_code)],
		CourtSpaceScript.rim(offense.attacks_left),
		offense.coaching,
		action.kind,
		CourtSpaceScript.shot_value(handler.position, offense.attacks_left),
		game_authority.game.shot_clock_seconds if game_authority != null else 24.0,
		decision_metadata
	)
	_active_receipt_id = ""
	if execution_receipts_enabled:
		var previous_receipt_id := String(_receipt_by_action_id.get(action.action_id, ""))
		var action_parent_link: Dictionary = _semantic_parent_receipt_by_action_id.get(
			action.action_id, {}
		)
		if not previous_receipt_id.is_empty():
			var previous_receipt := execution_receipts.get_receipt(previous_receipt_id)
			if String(previous_receipt.get("lifecycle_state", "")) not in ExecutionReceiptRegistryScript.TERMINAL_STATES:
				var superseded_event_id := _event_sequence + 1
				execution_receipts.observe(previous_receipt_id, {
					"receipt_id": previous_receipt_id,
					"decision_id": previous_receipt.get("decision_reference", {}).get("decision_id", ""),
					"event_type": "DECISION_SUPERSEDED_BY_SUCCESSOR",
					"next_state": "SUPERSEDED",
					"source_system": "RealTimeCourtWorld",
					"source_event_id": superseded_event_id,
					"related_action_id": action.action_id,
					"superseding_action_id": action.action_id,
					"tick": tick_index,
					"reason": "A later authoritative decision replaced the prior decision on the same live action.",
					"provenance": "AUTHORITATIVE",
					"evidence": {"action_id": action.action_id},
				})
		var read_contract: Dictionary = decision.get("read_react_contract", {})
		_active_receipt_id = execution_receipts.create_root(
			read_contract, String(decision.get("selected", "")), decision_metadata
		)
		_receipt_by_action_id[action.action_id] = _active_receipt_id
		if not _receipt_ids_by_possession.has(possession_id):
			_receipt_ids_by_possession[possession_id] = []
		_receipt_ids_by_possession[possession_id].append(_active_receipt_id)
		if not previous_receipt_id.is_empty() and not _active_receipt_id.is_empty():
			execution_receipts.set_relationship(
				previous_receipt_id, "successor", _active_receipt_id, {
					"source_system": "RealTimeCourtWorld",
					"source_event_id": _event_sequence + 1,
					"linkage": "same live action_id and the immediately emitted successor DECISION event",
				}
			)
		var parent_receipt_id := previous_receipt_id
		var parent_source_event_id = _event_sequence + 1
		var parent_linkage := "same live action_id and the immediately emitted successor DECISION event"
		if parent_receipt_id.is_empty() and not action_parent_link.is_empty():
			parent_receipt_id = String(action_parent_link.get("receipt_id", ""))
			parent_source_event_id = action_parent_link.get("source_event_id")
			parent_linkage = "distinct ACTION_SELECTED event in the same live possession"
		if not parent_receipt_id.is_empty() and not _active_receipt_id.is_empty():
			var parent_receipt := execution_receipts.get_receipt(parent_receipt_id)
			var parent_possession_id := String(
				parent_receipt.get("identity", {}).get("possession_id", {}).get("value", "")
			)
			if not parent_receipt.is_empty() and parent_possession_id == possession_id:
				var relationship_evidence := {
					"source_system": "RealTimeCourtWorld",
					"source_event_id": parent_source_event_id,
					"linkage": parent_linkage,
				}
				execution_receipts.set_relationship(
					_active_receipt_id, "parent", parent_receipt_id, relationship_evidence
				)
				_semantic_parent_receipt_by_receipt_id[_active_receipt_id] = parent_receipt_id
		if not action_parent_link.is_empty():
			_semantic_parent_receipt_by_action_id.erase(action.action_id)
	action.decision = String(decision.selected)
	action.decision_reason = String(decision.reason)
	action.decision_utilities = decision.scores.duplicate(true)
	handler.set_decision_utilities(action.decision, decision.scores, action.decision_reason)
	action.record_intent("Decision point: %s" % action.decision)
	offense.update_action_record()
	var decision_context: Dictionary = {
		"advantage": audit_advantage, "shot_clock_seconds": audit_clock,
		"utilities": decision.scores.duplicate(true), "selected": action.decision,
	}
	if not _catch_observation.is_empty() \
	and String(_catch_observation.get("receiver_id", "")) == handler.player_id \
	and String(_catch_observation.get("possession_id", "")) == possession_id:
		var defenders: Array = team_agents[_opponent_team_code(possession_team_code)]
		var rim = CourtSpaceScript.rim(offense.attacks_left)
		var clock: float = game_authority.game.shot_clock_seconds if game_authority != null else 24.0
		var points = CourtSpaceScript.shot_value(handler.position, offense.attacks_left)
		var defender = _nearest_defender_in_feet(handler.position, defenders)
		var gap = CourtSpaceScript.distance_feet(handler.position, defender.position) if defender != null else -1.0
		var contest = clampf((8.0 - gap) / 8.0, 0.0, 1.0) if gap >= 0.0 else -1.0
		var contest_bucket = "unknown"
		if contest >= 0.75:
			contest_bucket = "heavy_contest"
		elif contest >= 0.5:
			contest_bucket = "contested"
		elif contest >= 0.25:
			contest_bucket = "light_contest"
		elif contest >= 0.0:
			contest_bucket = "open"
		decision_context = _catch_observation.duplicate(true)
		decision_context.merge({
			"decision_tick": tick_index,
			"decision_latency_ticks": tick_index - int(_catch_observation.catch_tick),
			"position": [handler.position.x, handler.position.y],
			"zone": CourtSpaceScript.shot_zone(handler.position, offense.attacks_left),
			"role": handler.role,
			"defender_id": defender.player_id if defender != null else "",
			"defender_distance_feet": gap,
			"contest": contest,
			"contest_bucket": contest_bucket,
			"shot_clock_seconds": clock,
			"coaching_philosophy": String(offense.coaching.offensive_philosophy) if offense.coaching != null else "balanced",
			"shot_rating": decision.shot_rating,
			"shot_rating_present": handler.attributes.has("shot-3pt") if points == 3 else handler.attributes.has("mid-range-shot"),
			"shot_desirable_guard": decision.shot_desirable_guard,
			"speed_with_ball": handler.get_attribute("speed-with-ball", 50),
			"ball_handle": handler.get_attribute("ball-handle", 50),
			"pass_accuracy": handler.get_attribute("pass-accuracy", 50),
			"advantage": audit_advantage,
			"shot_desirability": offense.decision_model.evaluate_shot_desirability(
				handler, defenders, rim, points, clock, offense.coaching
			),
			"utilities": decision.scores.duplicate(true),
			"lane_clearance": decision.open_lane,
			"nearest_rim_help": decision.nearest_help,
			"selected": action.decision,
		}, true)
	_record_event("DECISION", possession_team_code, handler.player_id, action.decision, decision_context)
	if action.kind == "PICK_AND_ROLL" and action.decision == "PASS_ROLLER":
		var roller = agents_by_id.get(action.roller_id)
		if roller != null and ("%s|%s" % [handler.player_id, roller.player_id]) in action.pass_edges:
			_finish_current_action(offense)
			return
		if roller != null and _start_pass(handler, roller, action, "PNR_ROLL_PASS"):
			action.set_phase("PASS_FLIGHT")
			return
	if outcomes_enabled and action.decision == "SHOOT_DECISION_REQUESTED":
		_start_shot(handler, action, action.kind.to_lower())
		return
	if outcomes_enabled and action.decision == "PULL_UP":
		_start_shot(handler, action, action.kind.to_lower() + "_pull_up")
		return
	if outcomes_enabled and action.decision == "DRIVE":
		action.set_phase("DRIVE_TO_RIM")
		action.record_intent("Attack the rim after the drive decision")
		offense.update_action_record()
		if not _active_receipt_id.is_empty():
			_observe_receipt_state(_active_receipt_id, "ACCEPTED", "DRIVE_ACTION_ACCEPTED", {
				"execution_action_type": "DRIVE",
				"source_event_id": _event_sequence,
				"related_action_id": action.action_id,
				"initiator_id": handler.player_id,
				"team_id": handler.team_code,
				"ball_owner_id": ball.owner_id,
				"start_position": [handler.position.x, handler.position.y],
				"target_position": [handler.target_position.x, handler.target_position.y],
			})
			_observe_receipt_state(_active_receipt_id, "ACTIVE", "DRIVE_ACTION_ACTIVE", {
				"execution_action_type": "DRIVE",
				"source_event_id": _event_sequence,
				"related_action_id": action.action_id,
				"initiator_id": handler.player_id,
				"team_id": handler.team_code,
				"ball_owner_id": ball.owner_id,
			})
		return
	if action.decision in ["KICK_OUT", "PASS_ROLLER"] and action.kind != "ISOLATION":
		var preferred_role = "SPACER" if action.decision == "KICK_OUT" else "ROLL"
		var receiver = _choose_receiver(
			handler, offense, defense, action.receiver_id if preferred_role == "SPACER" else action.roller_id,
			preferred_role
		)
		var pass_purpose = "DECISION_PASS"
		if action.kind == "DRIVE_AND_KICK" or _pending_creation_source == "DRIVE_KICK":
			pass_purpose = "EXTRA_PASS"
		if receiver != null and ("%s|%s" % [handler.player_id, receiver.player_id]) in action.pass_edges:
			_finish_current_action(offense)
			return
		if receiver != null and _start_pass(handler, receiver, action, pass_purpose):
			action.set_phase("PASS_FLIGHT")
			return
	if action.decision == "RESET":
		if _begin_reset_reversal(offense, defense, action):
			return
	_enter_decision_point(offense, action, action.decision)


func _begin_reset_reversal(offense, defense, action) -> bool:
	if offense == null or defense == null or action == null:
		return false
	var handler = agents_by_id.get(action.handler_id)
	if handler == null:
		return false
	var side = "LEFT_WING"
	if handler.position.y >= 0.5:
		side = "RIGHT_WING"
	var receiver = null
	var receiver_target = CourtSpaceScript.zone(side, offense.attacks_left)
	var best_distance = INF
	for candidate in team_agents.get(offense.team_code, []):
		if candidate.player_id == handler.player_id:
			continue
		var distance = candidate.position.distance_to(receiver_target)
		if distance < best_distance:
			best_distance = distance
			receiver = candidate
	if receiver == null:
		return false
	possession_reset_count += 1
	possession_reversal_count += 1
	_record_event("RESET", possession_team_code, handler.player_id, "continuation")
	_record_event("BALL_REVERSAL", possession_team_code, handler.player_id, "reversal_pass")
	if _start_pass(handler, receiver, action, "RESET_REVERSAL"):
		action.set_phase("PASS_FLIGHT")
		action.record_intent("Reset reversal pass released")
		offense.update_action_record()
		return true
	return false


func _begin_reset_continuation(offense, action) -> void:
	if offense == null or action == null:
		return
	possession_reset_count += 1
	possession_reversal_count += 1
	var handler = agents_by_id.get(action.handler_id)
	if handler != null:
		handler.target_position = CourtSpaceScript.zone("TOP", offense.attacks_left)
	for agent in team_agents.get(offense.team_code, []):
		if agent.player_id == action.handler_id:
			continue
		if agent.slot == "SG":
			agent.target_position = CourtSpaceScript.zone("RIGHT_WING", offense.attacks_left)
		elif agent.slot == "SF":
			agent.target_position = CourtSpaceScript.zone("LEFT_WING", offense.attacks_left)
	action.record_intent("RESET: possession preserved")
	action.record_intent("REVERSAL: weak-side spacing becomes available")
	_record_event("RESET", possession_team_code, action.handler_id, "continuation")
	_record_event("BALL_REVERSAL", possession_team_code, action.handler_id, "secondary_action")
	_finish_current_action(offense)


func _enter_decision_point(offense, action, decision: String) -> void:
	if action == null:
		return
	action.decision = decision
	action.decision_reason = "Basketball decision requested; no shot, foul, turnover, or scoring outcome is resolved."
	if decision == "RESET":
		var handler = agents_by_id.get(action.handler_id)
		if handler != null:
			handler.target_position = CourtSpaceScript.zone("TOP", offense.attacks_left)
		for agent in team_agents.get(offense.team_code, []):
			if agent.player_id == action.handler_id:
				continue
			if agent.slot == "SG":
				agent.target_position = CourtSpaceScript.zone("RIGHT_WING", offense.attacks_left)
			elif agent.slot == "SF":
				agent.target_position = CourtSpaceScript.zone("LEFT_WING", offense.attacks_left)
		_record_event("RESET", possession_team_code, action.handler_id, "continuation")
		_record_event("BALL_REVERSAL", possession_team_code, action.handler_id, "secondary_action")
	action.set_phase("DECISION_POINT")
	action.record_intent("Decision point reached: " + decision)
	offense.update_action_record()
	_record_event("DECISION_POINT", possession_team_code, action.handler_id, decision)
	_prepare_box_out_readiness(offense, action)
	if selected_scenario != "CONTINUOUS":
		scenario_completed = true
		world_phase = "DECISION_POINT"
		scenario_finished.emit(selected_scenario)


func _finish_current_action(offense) -> void:
	var finished_action = offense.active_team_action if offense != null else null
	var finished_kind = offense.active_team_action.kind if offense.active_team_action != null else ""
	var finished_action_id = finished_action.action_id if finished_action != null else ""
	var finished_receipt_id := String(_receipt_by_action_id.get(finished_action_id, ""))
	var finished_receipt := execution_receipts.get_receipt(finished_receipt_id)
	var finished_read_class := String(
		finished_receipt.get("decision_reference", {}).get("selected_read_class", "")
	)
	offense.finish_team_action()
	_last_pass_assister_id = ""
	_record_event("ACTION_COMPLETED", possession_team_code, ball.owner_id, finished_kind)
	if not finished_receipt_id.is_empty():
		if finished_read_class in ["ATTACK", "RESET"]:
			var completed_event: Dictionary = event_history.back().duplicate(true) if not event_history.is_empty() else {}
			completed_event["related_action_id"] = finished_action_id
			_observe_receipt_state(finished_receipt_id, "COMPLETED", "ACTION_COMPLETED", {
				"source_event_id": completed_event.get("sequence"),
				"related_action_id": finished_action_id,
				"resulting_ball_owner": ball.owner_id,
				"resulting_possession_team": possession_team_code,
				"terminal_position": [ball.position.x, ball.position.y],
				"evidence": {"kind": "ACTION_COMPLETED", "detail": finished_kind},
			})
		if semantic_observation_enabled and finished_read_class == "RESET":
			_semantic_pending_action_parent_by_possession[possession_id] = finished_receipt_id
	if selected_scenario != "CONTINUOUS":
		scenario_completed = true
		world_phase = "DECISION_POINT"
		scenario_finished.emit(selected_scenario)
		return
	if outcomes_enabled:
		if _scenario_action_index >= CONTINUOUS_ACTIONS.size():
			_scenario_action_index = 0
		phase_tick_count = 0
		return
	if _scenario_action_index >= CONTINUOUS_ACTIONS.size():
		_switch_demo_possession()
		return
	phase_tick_count = 0


func _open_pass_identity(source: String, receiver: String, purpose: String, pass_type: String) -> bool:
	if not _active_pass.is_empty():
		_fail_invariant("Cannot release a pass while another pass ID is active.")
		return false
	var source_label = "INBOUND" if pass_type == "INBOUND" else _telemetry_pass_source(purpose)
	var opened = pass_registry.open({
		"game_seed": real_time_seed, "possession_id": possession_id,
		"source_id": source, "intended_receiver_id": receiver, "purpose": purpose,
		"pass_type": pass_type, "creation_source": source_label,
		"action_number": telemetry_action_number, "primary_action": telemetry_primary_action,
		"release_tick": tick_index,
	})
	if opened.has("error"):
		_fail_invariant(String(opened.error))
		return false
	_active_pass = opened
	return true


func _close_pass_identity(receiver: String, outcome: String) -> bool:
	if _active_pass.is_empty() or ball.pass_id != String(_active_pass.get("pass_id", "")):
		_fail_invariant("Ball flight does not match an active pass identity.")
		return false
	var error = pass_registry.close(
		String(_active_pass.pass_id), real_time_seed, possession_id, receiver, outcome
	)
	if not error.is_empty():
		_fail_invariant(error)
		return false
	_active_pass["status"] = outcome
	_active_pass["actual_receiver_id"] = receiver
	return true


func _cancel_active_pass(outcome: String) -> void:
	if _active_pass.is_empty():
		return
	if not _close_pass_identity("", outcome):
		return
	_record_event("PASS_TERMINATED", possession_team_code, String(_active_pass.source_id), outcome, _active_pass)
	_active_pass.clear()


func _abandon_unreleased_pass() -> void:
	var error = pass_registry.close(
		String(_active_pass.pass_id), real_time_seed, possession_id, "", "CANCELED"
	)
	if not error.is_empty():
		_fail_invariant(error)
	_active_pass.clear()


func _start_pass(passer, receiver, action, purpose: String) -> bool:
	if passer == null or receiver == null or passer.team_code != receiver.team_code:
		return false
	if passer.player_id == receiver.player_id:
		_fail_invariant(
			"Self-pass rejected tick=%d possession=%s team=%s player=%s purpose=%s action=%s target_score=%s" % [
				tick_index, possession_id, passer.team_code, passer.player_id, purpose,
				action.action_id if action != null else "", str(passer.decision_utilities.get(receiver.player_id, "unavailable")),
			]
		)
		return false
	if ball.state != "CONTROLLED" or ball.owner_id != passer.player_id:
		return false
	var pending_turnover: Dictionary = {}
	var target_receiver = receiver
	var pass_context: Dictionary = {}
	if outcomes_enabled:
		pass_context = game_authority.resolve_pass(
			passer,
			receiver,
			team_agents.get(_opponent_team_code(passer.team_code), []),
			"%s:%s:%d" % [
				action.action_id if action != null else "pass",
				purpose,
				action.phase_generation if action != null else tick_index,
			]
		)
		if not bool(pass_context.get("accepted", true)):
			_fail_invariant(
				String(pass_context.get("error", "Pass-risk resolution was rejected."))
			)
			return false
		if bool(pass_context.get("turnover", false)):
			var interceptor_id = String(pass_context.get("interceptor_id", ""))
			target_receiver = agents_by_id.get(interceptor_id)
			if target_receiver == null:
				target_receiver = _nearest_agent_on_team(
					_opponent_team_code(passer.team_code), receiver.position
				)
			if target_receiver == null:
				_fail_invariant("Turnover pass has no eligible defensive receiver.")
				return false
			pending_turnover = pass_context.duplicate(true)
	var distance = passer.position.distance_to(receiver.position)
	if target_receiver != receiver:
		distance = passer.position.distance_to(target_receiver.position)
	var duration_ticks = int(clampf(distance * 65.0, 16.0, 48.0))
	var action_id = action.action_id if action != null else "pass:%d" % tick_index
	if not _open_pass_identity(passer.player_id, receiver.player_id, purpose, "LIVE_PASS"):
		return false
	if not ball.begin_pass(
		passer.player_id,
		target_receiver.player_id,
		ball.position,
		target_receiver.position,
		duration_ticks,
		action_id,
		_active_pass.pass_id
	):
		_abandon_unreleased_pass()
		return false
	if action != null:
		action.pass_edges.append("%s|%s" % [passer.player_id, receiver.player_id])
	_pending_pass_purpose = purpose
	_pending_turnover = pending_turnover
	_pending_pass_context = pass_context.duplicate(true)
	_pending_pass_context["possession_id"] = possession_id
	_pending_pass_context["primary_action"] = telemetry_primary_action
	_pending_pass_context["action_number"] = telemetry_action_number
	_pending_pass_context["creation_source"] = _telemetry_pass_source(purpose)
	_pending_pass_context["pass_id"] = _active_pass.pass_id
	_pending_pass_context["game_seed"] = real_time_seed
	_pending_pass_context["pass_type"] = "LIVE_PASS"
	_pending_pass_context["release_tick"] = tick_index
	_pending_pass_context["intended_receiver_id"] = receiver.player_id
	var defenders: Array = team_agents.get(_opponent_team_code(passer.team_code), [])
	var nearest = _nearest_defender_in_feet(receiver.position, defenders)
	var offense = team_controllers.get(passer.team_code)
	var defense = team_controllers.get(_opponent_team_code(passer.team_code))
	var primary_defender = agents_by_id.get(_defender_for_matchup(defense, receiver.player_id)) \
		if defense != null else null
	var selected_target: Dictionary = {}
	if int(_pass_selection_observation.get("tick", -1)) == tick_index \
	and String(_pass_selection_observation.get("passer_id", "")) == passer.player_id \
	and String(_pass_selection_observation.get("receiver_id", "")) == receiver.player_id:
		selected_target = _pass_selection_observation.duplicate(true)
		selected_target["pass_id"] = _active_pass.pass_id
	_pass_selection_observation.clear()
	_pass_observation = {
		"pass_id": _active_pass.pass_id,
		"pass_type": "LIVE_PASS",
		"game_seed": real_time_seed,
		"action_number": telemetry_action_number,
		"primary_action": telemetry_primary_action,
		"release_creation_source": _active_pass.creation_source,
		"intended_receiver_id": receiver.player_id,
		"possession_id": possession_id,
		"source_id": passer.player_id,
		"receiver_id": receiver.player_id,
		"purpose": purpose,
		"release_tick": tick_index,
		"receiver_release_position": [receiver.position.x, receiver.position.y],
		"receiver_release_velocity": [receiver.velocity.x, receiver.velocity.y],
		"release_defender_id": nearest.player_id if nearest != null else "",
		"release_defender_distance_feet": CourtSpaceScript.distance_feet(receiver.position, nearest.position) if nearest != null else -1.0,
		"release_defender_position": [nearest.position.x, nearest.position.y] if nearest != null else [],
		"pass_start": [ball.pass_start.x, ball.pass_start.y],
		"pass_distance_feet": CourtSpaceScript.distance_feet(passer.position, receiver.position),
		"resolver_lane_clearance_raw": pass_context.get("clearance_feet"),
		"receiver_target_at_release": [receiver.target_position.x, receiver.target_position.y],
		"receiver_action_at_release": receiver.action,
		"receiver_zone_at_release": CourtSpaceScript.shot_zone(receiver.position, offense.attacks_left) if offense != null else "",
		"primary_defender_id": primary_defender.player_id if primary_defender != null else "",
		"primary_defender_assignment": primary_defender.matchup_player_id if primary_defender != null else "",
		"target_selection": selected_target,
	}
	passer.complete_action("pass-released")
	target_receiver.selected_decision = "INTERCEPT_PASS" if not pending_turnover.is_empty() \
		else "RECEIVE_PASS"
	if action != null:
		action.record_intent("Pass flight started to %s" % target_receiver.player_id)
	telemetry_creation_source = _telemetry_pass_source(purpose)
	_record_event("PASS_RELEASED", passer.team_code, target_receiver.player_id, purpose, _pass_observation)
	return true


func _advance_pass_flight() -> void:
	var receiver = agents_by_id.get(ball.pass_receiver_id)
	var passer_id = ball.pass_source_id
	if receiver == null:
		var passer = agents_by_id.get(ball.pass_source_id)
		_cancel_active_pass("CANCELED")
		if passer != null:
			ball.cancel_pass(passer.position)
		_fail_invariant("Pass receiver left the active court before the catch.")
		return
	if not ball.advance_pass(receiver.position):
		return
	var purpose = _pending_pass_purpose
	var closure = "CAUGHT"
	if not _pending_turnover.is_empty():
		closure = "INTERCEPTED" if not String(_pending_turnover.get("stealer_id", "")).is_empty() else "LOST"
	if not _close_pass_identity(receiver.player_id, closure):
		return
	if not ball.receive(receiver.player_id, receiver.team_code, receiver.position):
		_fail_invariant("Ball arrival did not transfer control to the intended receiver.")
		return
	_pending_pass_purpose = ""
	if not _pending_turnover.is_empty():
		var turnover_context = _pending_turnover.duplicate(true)
		turnover_context["pass_id"] = _active_pass.pass_id
		turnover_context["pass_type"] = "LIVE_PASS"
		turnover_context["pass_status"] = closure
		_pending_turnover.clear()
		_pending_pass_context.clear()
		_pass_observation.clear()
		passer_id = String(turnover_context.get("passer_id", passer_id))
		var turnover_team = possession_team_code
		var stealer_id = String(turnover_context.get("stealer_id", ""))
		var result = game_authority.apply_turnover(
			turnover_team,
			passer_id,
			stealer_id,
			String(turnover_context.get("turnover_type", "live_ball")),
			turnover_context
		)
		if not bool(result.get("accepted", false)):
			_fail_invariant(String(result.get("error", "Pass turnover was rejected.")))
			return
		last_outcome = turnover_context.duplicate(true)
		last_outcome["result"] = result.duplicate(true)
		_record_event(
			"STEAL" if not stealer_id.is_empty() else "PASS_TURNOVER",
			receiver.team_code,
			receiver.player_id,
			String(turnover_context.get("turnover_type", "")),
			_active_pass
		)
		_active_pass.clear()
		_adopt_authoritative_possession(receiver.team_code, receiver.player_id, ball.position)
		_complete_outcome_scenario()
		return
	if outcomes_enabled:
		var pass_offense = team_controllers.get(possession_team_code)
		var pass_action = pass_offense.active_team_action if pass_offense != null else null
		if purpose == "PNR_ROLL_PASS" and pass_action != null and pass_offense != null:
			_pending_pass_context["creation_source"] = (
				"PICK_AND_ROLL_POPPER"
				if pass_action.screener_id == receiver.player_id \
				and CourtSpaceScript.shot_zone(receiver.position, pass_offense.attacks_left) != "rim"
				else "PICK_AND_ROLL_HANDLER"
			)
		elif purpose == "DECISION_PASS" and pass_action != null and pass_action.kind == "POST":
			_pending_pass_context["creation_source"] = "POST_KICK_OUT"
		var pass_recorded = game_authority.record_pass(
			passer_id,
			receiver.player_id,
			receiver.team_code,
			purpose,
			_pending_pass_context
		)
		if not pass_recorded:
			_fail_invariant("Completed pass could not be recorded: " + game_authority.last_error)
			return
		_last_pass_assister_id = passer_id
	_pending_pass_context.clear()
	if purpose in ["EXTRA_PASS", "RESET_REVERSAL", "ORB_RESET_PASS"]:
		possession_extra_pass_count += 1
		_continuation_watchdog_passes += 1
	elif purpose == "DECISION_PASS":
		_continuation_watchdog_passes += 1
	if purpose in ["RESET_REVERSAL", "ORB_RESET_PASS"]:
		_continuation_watchdog_resets += 1
	var offense = team_controllers.get(possession_team_code)
	if offense == null:
		_fail_invariant("Pass catch has no active offense controller.")
		return
	match purpose:
		"PNR_ROLL_PASS":
			if offense.active_team_action != null \
			and offense.active_team_action.screener_id == receiver.player_id \
			and CourtSpaceScript.shot_zone(receiver.position, offense.attacks_left) != "rim":
				_pending_creation_source = "PICK_AND_ROLL_POPPER"
			else:
				_pending_creation_source = "PICK_AND_ROLL_HANDLER"
		"POST_ENTRY":
			_pending_creation_source = "POST"
		"DECISION_PASS":
			if offense.active_team_action != null and offense.active_team_action.kind == "POST":
				_pending_creation_source = "POST_KICK_OUT"
		"DRIVE_AND_KICK", "EXTRA_PASS":
			_pending_creation_source = "DRIVE_KICK"
		"OFF_BALL_SCREEN_PASS":
			_pending_creation_source = "OFF_BALL_SCREEN"
	telemetry_creation_source = _telemetry_pass_source(purpose)
	_catch_observation = _pass_observation.duplicate(true)
	_pass_observation.clear()
	_catch_observation["catch_tick"] = tick_index
	_catch_observation["creation_source"] = telemetry_creation_source
	_catch_observation["catch_position"] = [receiver.position.x, receiver.position.y]
	_catch_observation["catch_velocity"] = [receiver.velocity.x, receiver.velocity.y]
	var catch_defender = _nearest_defender_in_feet(
		receiver.position, team_agents.get(_opponent_team_code(possession_team_code), [])
	)
	var catch_gap = CourtSpaceScript.distance_feet(receiver.position, catch_defender.position) \
		if catch_defender != null else -1.0
	var release_gap = float(_catch_observation.get("release_defender_distance_feet", -1.0))
	var same_defender = catch_defender != null \
		and String(_catch_observation.get("release_defender_id", "")) == catch_defender.player_id
	var closeout = "unknown"
	if catch_gap >= 0.0:
		if not same_defender:
			closeout = "defender_changed"
		elif release_gap >= 0.0 and release_gap - catch_gap >= 3.0:
			closeout = "closing_hard"
		elif release_gap >= 0.0 and release_gap - catch_gap >= 0.5:
			closeout = "recovering"
		elif catch_gap >= 8.0:
			closeout = "distant"
		else:
			closeout = "already_present"
	_catch_observation["catch_defender_id"] = catch_defender.player_id if catch_defender != null else ""
	_catch_observation["catch_defender_distance_feet"] = catch_gap
	_catch_observation["catch_defender_position"] = [catch_defender.position.x, catch_defender.position.y] if catch_defender != null else []
	_catch_observation["closeout"] = closeout
	_catch_observation["receiver_team"] = receiver.team_code
	_catch_observation["receiver_slot"] = receiver.slot
	_catch_observation["receiver_role"] = receiver.role
	_catch_observation["receiver_display_name"] = receiver.player_name
	_catch_observation["catch_zone"] = CourtSpaceScript.shot_zone(receiver.position, offense.attacks_left)
	_catch_observation["catch_shot_value"] = CourtSpaceScript.shot_value(receiver.position, offense.attacks_left)
	_catch_observation["three_point_rating"] = receiver.get_attribute("shot-3pt", 50)
	_catch_observation["three_point_rating_source"] = "DIRECT" if receiver.attributes.has("shot-3pt") else "FALLBACK"
	_catch_observation["midrange_rating"] = receiver.get_attribute("mid-range-shot", 50)
	_catch_observation["finishing_rating"] = receiver.get_attribute("layup", 50)
	_catch_observation["ball_handling_rating"] = receiver.get_attribute("ball-handle", 50)
	_catch_observation["passing_rating"] = receiver.get_attribute("pass-accuracy", 50)
	_catch_observation["defensive_team"] = _opponent_team_code(possession_team_code)
	_catch_observation["period"] = game_authority._score_period_index() + 1 if game_authority != null else null
	_catch_observation["game_clock"] = game_authority.game.game_clock_seconds if game_authority != null else null
	_catch_observation["shot_clock"] = game_authority.game.shot_clock_seconds if game_authority != null else null
	_record_event("PASS_CAUGHT", receiver.team_code, receiver.player_id, purpose, _catch_observation)
	_active_pass.clear()
	if offense.active_team_action != null:
		var action = offense.active_team_action
		action.handler_id = receiver.player_id
		action.record_intent("Pass caught by %s" % receiver.player_id)
		if purpose == "DRIVE_AND_KICK" and not action.screener_id.is_empty():
			action.receiver_id = action.screener_id
		if purpose == "POST_ENTRY":
			action.set_phase("DEVELOPING")
			action.record_intent("Post player establishes position")
		else:
			if outcomes_enabled:
				action.set_phase("RECEIVER_DECISION")
				_resolve_ball_handler_decision(
					offense, team_controllers.get(_opponent_team_code(possession_team_code)), action
				)
			else:
				_enter_decision_point(offense, action, "RECEIVER_DECISION")
	elif purpose == "ORB_RESET_PASS":
		_start_team_action("DRIVE_AND_KICK")
	elif selected_scenario != "CONTINUOUS":
		_complete_outcome_scenario()
	var defense = team_controllers.get(_opponent_team_code(possession_team_code))
	_closeout_defender_id = _nearest_agent_on_team(defense.team_code, receiver.position).player_id \
		if defense != null and _nearest_agent_on_team(defense.team_code, receiver.position) != null else ""
	_closeout_ticks = 48
	_catch_observation.clear()


func _telemetry_pass_source(purpose: String) -> String:
	var offense = team_controllers.get(possession_team_code)
	if purpose == "DECISION_PASS" and offense != null \
	and offense.active_team_action != null and offense.active_team_action.kind == "POST":
		return "POST_KICK_OUT"
	if purpose == "PNR_ROLL_PASS" and _pending_creation_source.is_empty():
		return "PNR_ROLL_PASS"
	return {
		"PNR_ROLL_PASS": _pending_creation_source,
		"POST_ENTRY": "POST",
		"DECISION_PASS": _pending_creation_source,
		"DRIVE_AND_KICK": "DRIVE_KICK",
		"EXTRA_PASS": "EXTRA_PASS",
		"OFF_BALL_SCREEN_PASS": "OFF_BALL_SCREEN",
		"ORB_RESET_PASS": "ORB_RESET",
		"RESET_REVERSAL": "RESET_REVERSAL",
	}.get(purpose, "")


func _start_shot(handler, action, creation: String) -> void:
	if not outcomes_enabled or game_authority == null or handler == null:
		return
	var offense = team_controllers.get(possession_team_code)
	var defense = team_controllers.get(_opponent_team_code(possession_team_code))
	if offense == null or defense == null:
		_fail_invariant("Cannot propose a shot without both team controllers.")
		return
	_continuation_watchdog_actions = 0
	_continuation_watchdog_passes = 0
	_continuation_watchdog_resets = 0
	var points = CourtSpaceScript.shot_value(handler.position, offense.attacks_left)
	var shot_zone = CourtSpaceScript.shot_zone(handler.position, offense.attacks_left)
	var creation_source = creation.to_upper()
	if creation == "putback":
		creation_source = "PUTBACK"
		_pending_creation_source = ""
	elif not _pending_creation_source.is_empty():
		creation_source = _pending_creation_source
		_pending_creation_source = ""
	elif action != null:
		match action.kind:
			"PICK_AND_ROLL":
				creation_source = "PICK_AND_ROLL_HANDLER"
			"DRIVE":
				creation_source = "DRIVE_FINISH"
			"DRIVE_AND_KICK":
				creation_source = "DRIVE_KICK"
			"ISOLATION":
				creation_source = "ISOLATION"
			"OFF_BALL_SCREEN":
				creation_source = "OFF_BALL_SCREEN"
			"POST":
				creation_source = "POST_KICK_OUT" if creation.contains("pass") else "POST"
	if creation != "putback" and action != null and action.phase == "DRIVE_TO_RIM":
		creation_source = "DRIVE_FINISH"
	elif creation != "putback" and action != null and action.phase == "RECEIVER_DECISION" \
	and telemetry_creation_source == "EXTRA_PASS":
		creation_source = "EXTRA_PASS"
	telemetry_creation_source = creation_source
	var proposal = game_authority.propose_shot({
		"shooter": handler,
		"defenders": team_agents.get(defense.team_code, []),
		"rim": CourtSpaceScript.rim(offense.attacks_left),
		"points": points,
		"shot_zone": shot_zone,
		"team_code": possession_team_code,
		"assister_id": _last_pass_assister_id if _last_pass_assister_id != handler.player_id else "",
		"creation": creation,
		"creation_source": creation_source,
		"possession_id": possession_id,
		"primary_action": telemetry_primary_action,
		"action_number": telemetry_action_number,
		"coaching": offense.coaching,
	})
	if not bool(proposal.get("accepted", false)):
		_fail_invariant(String(proposal.get("error", "Shot proposal was rejected.")))
		return
	if String(proposal.get("creation_source", "")) != creation_source \
	or String(proposal.get("possession_id", "")) != possession_id:
		_fail_invariant("Shot proposal creation-source or possession mismatch.")
		return
	_pending_shot = proposal.duplicate(true)
	var rim = CourtSpaceScript.rim(offense.attacks_left)
	var duration_ticks = int(clampf(
		CourtSpaceScript.distance_feet(handler.position, rim) * 1.4,
		16.0,
		52.0
	))
	var action_id = action.action_id if action != null else "putback:%d" % tick_index
	if not ball.begin_shot(
		handler.player_id,
		ball.position,
		rim,
		duration_ticks,
		action_id,
		String(proposal.get("shot_id", ""))
	):
		_pending_shot.clear()
		_fail_invariant("Ball state rejected a valid shot-flight transition.")
		return
	world_phase = "SHOT_FLIGHT"
	phase_tick_count = 0
	_rebound_ticks = 0
	if action != null:
		action.set_phase("SHOT_FLIGHT")
		action.record_intent("Shot released toward the rim; resolution waits for ball arrival.")
		offense.update_action_record()
	handler.complete_action("shot-released")
	_record_event("SHOT_RELEASED", possession_team_code, handler.player_id, creation, {
		"shot_id": proposal.shot_id, "shot_zone": shot_zone, "shot_value": points,
		"shot_contest": proposal.get("attempt", {}).get("contest"),
		"proposal_creation_source": proposal.creation_source,
	})
	_refresh_intents()


func _advance_shot_flight() -> void:
	if not ball.advance_shot():
		return
	var proposal = _pending_shot.duplicate(true)
	if period_end_shot_in_flight:
		proposal["period_end_shot"] = true
	var shooter_id = String(proposal.get("shooter_id", ""))
	var result = game_authority.apply_shot(proposal)
	if not bool(result.get("accepted", false)):
		_fail_invariant(String(result.get("error", "Shot outcome was rejected.")))
		return
	var committed: Dictionary = result.get("outcome", {})
	if String(committed.get("shot_id", "")) != String(proposal.get("shot_id", "")) \
	or String(committed.get("creation_source", "")) != String(proposal.get("creation_source", "")) \
	or String(committed.get("possession_id", "")) != String(proposal.get("possession_id", "")):
		_fail_invariant("Authoritative shot outcome provenance does not match its proposal.")
		return
	_shot_resolution_committing = true
	last_outcome = result.duplicate(true)
	_last_pass_assister_id = ""
	_apply_foul_substitutions(result.get("substitutions", []))
	_complete_action_after_outcome()
	_record_event(
		"SHOT_MADE" if bool(result.get("made", false)) else "SHOT_MISSED",
		String(proposal.get("team_code", "")),
		shooter_id,
		String(proposal.get("shot_type", "")),
		{"shot_id": proposal.get("shot_id", ""), "outcome": result.get("outcome", {})}
	)
	if period_end_shot_in_flight:
		if bool(result.get("fouled", false)):
			_begin_free_throw_phase()
		else:
			var team_code = String(proposal.get("team_code", ""))
			var shooter = agents_by_id.get(shooter_id)
			var shooter_position = shooter.position if shooter != null else ball.position
			ball.set_carrier(shooter_id, team_code, shooter_position)
			world_phase = "PERIOD_END"
		_pending_shot.clear()
		_shot_resolution_committing = false
		return
	if bool(result.get("fouled", false)):
		_begin_free_throw_phase()
		_pending_shot.clear()
		_shot_resolution_committing = false
	elif bool(result.get("made", false)):
		if lifecycle_enabled:
			begin_inbound()
			_pending_shot.clear()
			_shot_resolution_committing = false
			return
		var inbound = game_authority.complete_inbound()
		if not bool(inbound.get("accepted", false)):
			_fail_invariant(String(inbound.get("error", "Made-basket inbound was rejected.")))
			return
		_adopt_authoritative_possession(
			String(inbound.get("team_code", "")), "", ball.position
		)
		_complete_outcome_scenario()
		_pending_shot.clear()
		_shot_resolution_committing = false
	else:
		_begin_rebound("field_goal_miss")
		_pending_shot.clear()
		_shot_resolution_committing = false


func _begin_rebound(source: String) -> void:
	if game_authority == null or game_authority.game.flow != game_authority.game.Flow.LIVE_BALL:
		_fail_invariant("A live rebound requires an authoritative live-ball state.")
		return
	var offense = team_controllers.get(possession_team_code)
	var rim = CourtSpaceScript.rim(offense.attacks_left if offense != null else true)
	ball.set_reboundable(rim, possession_team_code)
	world_phase = "REBOUND"
	phase_tick_count = 0
	_rebound_ticks = 0
	_rebound_source = source
	_rebound_serial += 1
	_active_rebound_id = "rebound:%d" % _rebound_serial
	_refresh_intents()


func _advance_rebound() -> void:
	_rebound_ticks += 1
	if _rebound_ticks < 36:
		return
	var candidates: Array[Dictionary] = []
	for agent in agents:
		candidates.append({
			"agent": agent,
			"team_code": agent.team_code,
			"distance_feet": CourtSpaceScript.distance_feet(agent.position, ball.position),
		})
	var rebound = game_authority.propose_rebound(
		candidates,
		possession_team_code,
		_active_rebound_id
	)
	if rebound.is_empty():
		_fail_invariant("Rebound resolution had no eligible active-player candidates.")
		return
	var rebound_result = game_authority.apply_rebound(
		String(rebound.team_code),
		String(rebound.player_id),
		possession_team_code,
		_rebound_source,
		rebound
	)
	if not bool(rebound_result.get("accepted", false)):
		_fail_invariant(String(rebound_result.get("error", "Rebound outcome was rejected.")))
		return
	last_outcome = rebound.duplicate(true)
	last_outcome["result"] = rebound_result.duplicate(true)
	_record_event(
		"OFFENSIVE_REBOUND" if bool(rebound_result.offensive) else "DEFENSIVE_REBOUND",
		String(rebound.team_code),
		String(rebound.player_id),
		_rebound_source
	)
	_rebound_ticks = 0
	_active_rebound_id = ""
	_resolve_rebound_continuation(rebound, rebound_result)
	_complete_outcome_scenario()


func _resolve_rebound_continuation(rebound: Dictionary, rebound_result: Dictionary) -> void:
	var rebounder = agents_by_id.get(String(rebound.player_id))
	_adopt_authoritative_possession(
		String(rebound.team_code), String(rebound.player_id), ball.position
	)
	if bool(rebound_result.offensive) and rebounder != null:
		var offense = team_controllers.get(possession_team_code)
		var rim = CourtSpaceScript.rim(offense.attacks_left)
		var defender_gap := 40.0
		for defender in team_agents.get(_opponent_team_code(possession_team_code), []):
			defender_gap = minf(
				defender_gap,
				CourtSpaceScript.distance_feet(rebounder.position, defender.position)
			)
		var close_rating = rebounder.get_attribute("close-shot", 50)
		var putback_quality = (
			float(close_rating) * 0.004
			+ clampf((defender_gap - 2.0) / 8.0, 0.0, 1.0) * 0.55
			+ clampf((8.0 - CourtSpaceScript.distance_feet(rebounder.position, rim)) / 8.0, 0.0, 1.0) * 0.20
		)
		var strong_putback = (
			CourtSpaceScript.distance_feet(rebounder.position, rim) <= 8.0
			and defender_gap >= 3.5
			and putback_quality >= 0.48
		)
		if strong_putback:
			_start_shot(rebounder, null, "putback")
			return
		possession_reset_count += 1
		_record_event("ORB_RESET", possession_team_code, rebounder.player_id, "covered_rebound")
		rebounder.target_position = CourtSpaceScript.zone("TOP", offense.attacks_left)
		var reset_receiver = null
		var best_distance = INF
		for teammate in team_agents.get(possession_team_code, []):
			if teammate.player_id == rebounder.player_id:
				continue
			var receiver_target = (
				CourtSpaceScript.zone("RIGHT_WING", offense.attacks_left)
				if teammate.slot == "SG"
				else CourtSpaceScript.zone("LEFT_WING", offense.attacks_left)
			)
			teammate.target_position = receiver_target
			var distance = teammate.position.distance_to(receiver_target)
			if distance < best_distance:
				best_distance = distance
				reset_receiver = teammate
		if reset_receiver != null:
			_start_pass(rebounder, reset_receiver, null, "ORB_RESET_PASS")


func _advance_free_throw() -> void:
	_free_throw_ticks += 1
	if _free_throw_ticks < 72:
		return
	var team = game_authority.game.team_state(game_authority.game.free_throw_team_code)
	var shooter_id = game_authority.game.free_throw_shooter_id
	var shooter = agents_by_id.get(shooter_id)
	if team == null or shooter == null or shooter_id not in team.active_player_ids:
		_fail_invariant("Pending free throw has no active Real-Time shooter.")
		return
	var result = game_authority.apply_free_throw(shooter)
	if not bool(result.get("accepted", false)):
		_fail_invariant(String(result.get("error", "Free-throw attempt was rejected.")))
		return
	last_outcome = result.duplicate(true)
	_free_throw_ticks = 0
	_record_event(
		"FREE_THROW_MADE" if bool(result.get("made", false)) else "FREE_THROW_MISSED",
		String(team.team_code),
		shooter_id,
		"attempt"
	)
	if game_authority.game.flow == game_authority.game.Flow.FREE_THROW_PENDING:
		ball.set_carrier(shooter_id, String(team.team_code), shooter.position)
		_refresh_intents()
	elif period_end_shot_in_flight:
		world_phase = "PERIOD_END"
	elif game_authority.game.flow == game_authority.game.Flow.DEAD_BALL \
	and game_authority.game.restart_reason == "made-free-throw":
		if lifecycle_enabled:
			var restart = game_authority.begin_free_throw_restart()
			if not bool(restart.get("accepted", false)):
				_fail_invariant(String(restart.get("error", "Free-throw restart was rejected.")))
				return
			begin_inbound()
			return
		var inbound = game_authority.complete_free_throw_restart()
		if not bool(inbound.get("accepted", false)):
			_fail_invariant(String(inbound.get("error", "Free-throw inbound was rejected.")))
			return
		_adopt_authoritative_possession(
			String(inbound.get("team_code", "")), "", ball.position
		)
		_complete_outcome_scenario()
	elif game_authority.game.flow == game_authority.game.Flow.LIVE_BALL:
		_begin_rebound("free_throw_miss")
	else:
		_fail_invariant("Accepted free throw left the game in an unsupported flow state.")


func _begin_free_throw_phase() -> void:
	var shooter_id = String(game_authority.game.free_throw_shooter_id)
	var team_code = String(game_authority.game.free_throw_team_code)
	var shooter = agents_by_id.get(shooter_id)
	if shooter == null or shooter.team_code != team_code:
		_fail_invariant("Free-throw sequence references a missing active shooter.")
		return
	var offense = team_controllers.get(team_code)
	if offense == null:
		_fail_invariant("Free-throw sequence has no shooting-team controller.")
		return
	possession_team_code = team_code
	var ft_line = CourtSpaceScript.zone("FT_LINE", offense.attacks_left)
	shooter.position = ft_line
	shooter.target_position = ft_line
	shooter.velocity = Vector2.ZERO
	ball.set_carrier(shooter_id, team_code, shooter.position)
	world_phase = "FREE_THROW"
	phase_tick_count = 0
	_free_throw_ticks = 0
	_refresh_intents()


func _resolve_authoritative_stoppage(fallback_handler_id: String) -> void:
	var current_flow = game_authority.game.flow
	if current_flow == game_authority.game.Flow.FREE_THROW_PENDING:
		_begin_free_throw_phase()
		return
	if current_flow == game_authority.game.Flow.THROW_IN_PENDING:
		if lifecycle_enabled:
			begin_inbound()
			return
		var inbound = game_authority.complete_inbound()
		if not bool(inbound.get("accepted", false)):
			_fail_invariant(String(inbound.get("error", "Foul restart inbound was rejected.")))
			return
		_adopt_authoritative_possession(
			String(inbound.get("team_code", "")), "", ball.position
		)
		_complete_outcome_scenario()
		return
	var team_code = String(game_authority.game.possession_team_code)
	_adopt_authoritative_possession(team_code, fallback_handler_id, ball.position)
	_complete_outcome_scenario()


func _adopt_authoritative_possession(team_code: String, preferred_handler_id: String, position: Vector2) -> void:
	if not _active_pass.is_empty():
		_cancel_active_pass("CANCELED")
		if not invariant_failure.is_empty():
			return
	if team_code.is_empty() or not team_controllers.has(team_code):
		_fail_invariant("Authoritative possession transition has no valid team.")
		return
	var previous_team = possession_team_code
	var previous_offense = team_controllers.get(previous_team)
	var changed = previous_team != team_code
	var offense = team_controllers[team_code]
	var defense = team_controllers[_opponent_team_code(team_code)]
	var handler = agents_by_id.get(preferred_handler_id)
	if handler == null or handler.team_code != team_code:
		handler = _nearest_agent_on_team(team_code, position)
	if handler == null:
		_fail_invariant("Authoritative possession has no active player handler.")
		return
	if changed:
		_end_telemetry_possession("control_change")
	var attacks_left = previous_offense.attacks_left if not changed and previous_offense != null \
		else (not previous_offense.attacks_left if previous_offense != null else true)
	possession_team_code = team_code
	if possession_id.is_empty():
		_begin_telemetry_possession(team_code, changed and game_authority != null \
			and game_authority.game.flow == game_authority.game.Flow.LIVE_BALL)
	offense.set_offense(handler.player_id, attacks_left)
	defense.set_defense(not attacks_left)
	for slot in SLOT_ORDER:
		var defender = defense.agents_by_slot.get(slot)
		var matchup = offense.agents_by_slot.get(slot)
		if defender != null and matchup != null:
			defender.matchup_player_id = matchup.player_id
	world_phase = "TRANSITION" if changed else "HALF_COURT"
	phase_tick_count = 0 if changed else SETTLED_SPACING_TICKS
	_scenario_action_index = 0 if changed else _scenario_action_index
	scenario_completed = false
	_pending_pass_purpose = ""
	_pending_turnover.clear()
	if changed:
		_last_pass_assister_id = ""
		possession_action_count = 0
		possession_secondary_action_count = 0
		possession_third_plus_action_count = 0
		possession_ended_on_first_action = false
		possession_reset_count = 0
		possession_reversal_count = 0
		possession_extra_pass_count = 0
		_continuation_watchdog_passes = 0
		_continuation_watchdog_resets = 0
		_continuation_watchdog_actions = 0
		_pending_creation_source = ""
		possession_recent_actions.clear()
		possession_primary_action = ""
	_closeout_ticks = 0
	_closeout_defender_id = ""
	ball.set_carrier(handler.player_id, team_code, handler.position)
	if changed:
		possession_switch_count += 1
		_record_possession()
		_record_event("POSSESSION_CHANGED", team_code, handler.player_id, "")
		possession_changed.emit(team_code, handler.player_id)
	elif ball.position.distance_to(handler.position) < 0.0001:
		ball.position = handler.position
	_refresh_intents()


func _complete_action_after_outcome() -> void:
	var offense = team_controllers.get(possession_team_code)
	if offense != null and offense.active_team_action != null:
		offense.finish_team_action()


func _complete_outcome_scenario() -> void:
	if selected_scenario == "CONTINUOUS":
		return
	if scenario_completed:
		return
	scenario_completed = true
	scenario_finished.emit(selected_scenario)


func _apply_foul_substitutions(substitutions: Array) -> void:
	for change in substitutions:
		var team_code = String(change.get("team_code", ""))
		var outgoing_id = String(change.get("out", ""))
		var incoming_id = String(change.get("in", ""))
		var outgoing = agents_by_id.get(outgoing_id)
		var team_state = game_authority.game.team_state(team_code)
		var entry = null
		if team_state != null:
			for roster_entry in team_state.roster.entries:
				if roster_entry.player_id == incoming_id:
					entry = roster_entry
					break
		if outgoing == null or entry == null:
			_fail_invariant("Foul-out substitution could not resolve both Real-Time players.")
			return
		var rating = data_repository.get_rating(entry.stint_key)
		var attributes = data_repository.get_attributes(entry.stint_key)
		var replacement = AgentScript.new()
		replacement.configure(
			entry,
			team_code,
			int(rating.overall) if rating != null else -1,
			attributes.values if attributes != null else {},
			outgoing.position
		)
		replacement.slot = outgoing.slot
		replacement.role = outgoing.role
		var team_list: Array = team_agents.get(team_code, [])
		var lineup_index = team_list.find(outgoing)
		var all_index = agents.find(outgoing)
		if lineup_index < 0 or all_index < 0:
			_fail_invariant("Foul-out substitution could not find the outgoing active agent.")
			return
		outgoing.cancel_action("disqualified")
		team_list[lineup_index] = replacement
		agents[all_index] = replacement
		agents_by_id.erase(outgoing_id)
		agents_by_id[incoming_id] = replacement
		var controller = team_controllers.get(team_code)
		if controller != null:
			controller.agents_by_slot[outgoing.slot] = replacement
			controller.agents_by_id.erase(outgoing_id)
			controller.agents_by_id[incoming_id] = replacement
		for agent in team_agents.get(_opponent_team_code(team_code), []):
			if agent.matchup_player_id == outgoing_id:
				agent.matchup_player_id = incoming_id
		lineup_changed.emit(team_code)


func _choose_receiver(passer, offense, defense, preferred_id: String, preferred_role: String):
	if passer == null or offense == null or defense == null:
		return null
	if preferred_id.is_empty() and offense.coaching != null:
		preferred_id = String(offense.coaching.featured_player_id)
	var selection = offense.decision_model.choose_pass_target(
		passer,
		team_agents[possession_team_code],
		team_agents[_opponent_team_code(possession_team_code)],
		CourtSpaceScript.rim(offense.attacks_left),
		offense.coaching,
		game_authority.game.shot_clock_seconds if game_authority != null else 24.0,
		preferred_id,
		preferred_role
	)
	if side_catch_audit_enabled:
		_pass_selection_observation = selection.duplicate(true)
		_pass_selection_observation["tick"] = tick_index
		_pass_selection_observation["passer_id"] = passer.player_id
	passer.set_decision_utilities(
		"PASS_TO",
		selection.scores,
		String(selection.reason)
	)
	return agents_by_id.get(String(selection.receiver_id))


func _refresh_intents() -> void:
	if team_controllers.size() != 2:
		return
	var offense = team_controllers.get(possession_team_code)
	var defense = team_controllers.get(_opponent_team_code(possession_team_code))
	if offense == null or defense == null:
		return
	if world_phase in ["INBOUND_SETUP", "INBOUND_PASS"]:
		_refresh_inbound_intents(offense)
		return
	if world_phase in ["SHOT_FLIGHT", "REBOUND", "FREE_THROW"]:
		_refresh_outcome_intents(offense, defense)
		return
	var team_action = offense.active_team_action
	for agent in agents:
		if agent.team_code == possession_team_code:
			var target = offense.offense_target_for_slot(agent.slot)
			var role = offense.role_for_slot(agent.slot, agent.player_id)
			var intent = "HALF_COURT_SPACING"
			var action_kind = "HOLD_SPACING"
			var reason = "Maintain assigned spacing."
			var target_player_id = ""
			var requires_ball = false
			if world_phase == "TRANSITION":
				intent = "TRANSITION_OFFENSE"
				action_kind = "DRIBBLE_ADVANCE" if agent.player_id == ball.owner_id else "FILL_LANE"
				reason = "Advance into front court while preserving lane spacing."
			elif team_action != null:
				var action_values = _offensive_action_intent(agent, team_action, offense)
				target = action_values.target
				role = action_values.role
				intent = action_values.intent
				action_kind = action_values.action
				reason = action_values.reason
				target_player_id = action_values.target_player_id
				requires_ball = action_values.requires_ball
			agent.set_intent(
				target,
				role,
				intent,
				action_kind,
				"",
				reason,
				team_action.action_id if team_action != null else "",
				target_player_id,
				requires_ball,
				agent.player_id == ball.owner_id,
				team_action.phase_elapsed_ticks if team_action != null else 0
			)
		else:
			_refresh_defensive_intent(agent, offense, defense, team_action)


func _refresh_inbound_intents(offense) -> void:
	for agent in agents:
		var target = agent.position
		var role = "INBOUND_DEFENSE"
		var intent = "MATCH_INBOUND"
		if agent.team_code == possession_team_code:
			role = "INBOUND_SPACING"
			intent = "SPACE_FOR_INBOUND"
			var slot_index = SLOT_ORDER.find(agent.slot)
			var offset = Vector2(0.0, float(slot_index - 2) * 0.06)
			target = _inbound_receiver_target + offset
			if agent.player_id == _inbounder_id:
				role = "INBOUNDER"
				intent = "INBOUND_BALL"
				target = _inbound_spot
			elif agent.player_id == _inbound_receiver_id:
				role = "INBOUND_RECEIVER"
				intent = "RECEIVE_INBOUND"
				target = _inbound_receiver_target
		else:
			var matchup = offense.agents_by_slot.get(agent.slot)
			if matchup != null:
				target = matchup.position.lerp(Vector2(0.5, 0.5), 0.08)
		agent.set_intent(target, role, intent, "INBOUND", "", "Organize for the pending throw-in.", "", "", agent.player_id == _inbounder_id, agent.player_id == ball.owner_id)


func _refresh_outcome_intents(offense, defense) -> void:
	var shooter_id = String(_pending_shot.get("shooter_id", ""))
	if world_phase == "FREE_THROW" and game_authority != null:
		shooter_id = String(game_authority.game.free_throw_shooter_id)
	for agent in agents:
		var target = agent.position
		var role = "BOX_OUT_READY"
		var intent = "PREPARE_REBOUND"
		var action_kind = "BOX_OUT_PREP"
		var reason = "Read the live ball and establish rebound position."
		var target_player_id = agent.matchup_player_id
		var requires_ball = false
		if world_phase == "FREE_THROW":
			if agent.player_id == shooter_id:
				target = CourtSpaceScript.zone("FT_LINE", offense.attacks_left)
				role = "FREE_THROW_SHOOTER"
				intent = "SET_FOR_FREE_THROW"
				action_kind = "FREE_THROW"
				reason = "Set at the free-throw line for the pending attempt."
				requires_ball = true
			elif agent.team_code == possession_team_code:
				target = CourtSpaceScript.zone(
					"LANE_MATE_NEXT_L" if agent.slot in ["PF", "C"] else "LANE_THIRD_L",
					offense.attacks_left
				)
				role = "LANE_PLAYER"
				intent = "HOLD_FREE_THROW_LANE"
				action_kind = "HOLD_POSITION"
			else:
				target = CourtSpaceScript.zone(
					"LANE_OPP_NEAR_R" if agent.slot in ["PF", "C"] else "LANE_THIRD_R",
					offense.attacks_left
				)
				role = "LANE_PLAYER"
				intent = "HOLD_FREE_THROW_LANE"
				action_kind = "HOLD_POSITION"
		else:
			var toward_ball = (ball.position - agent.position).normalized()
			if agent.team_code == possession_team_code:
				role = "CRASHER"
				intent = "ATTACK_REBOUND"
				action_kind = "CRASH_GLASS"
				target_player_id = shooter_id
				target = ball.position - toward_ball * 0.015
			else:
				role = "BOX_OUT"
				intent = "BOX_OUT_AND_REBOUND"
				action_kind = "BOX_OUT"
				var matchup = agents_by_id.get(agent.matchup_player_id)
				target_player_id = matchup.player_id if matchup != null else ""
				target = ball.position - toward_ball * 0.025
		agent.set_intent(
			target,
			role,
			intent,
			action_kind,
			target_player_id,
			reason,
			"",
			target_player_id,
			requires_ball,
			agent.player_id == ball.owner_id,
			0
		)


func _offensive_action_intent(agent, action, offense) -> Dictionary:
	var base_target = offense.offense_target_for_slot(agent.slot)
	var result := {
		"target": base_target,
		"role": "SPACER",
		"intent": "ACTION_SPACING",
		"action": "RELOCATE",
		"reason": "Maintain spacing around the active team action.",
		"target_player_id": "",
		"requires_ball": false,
	}
	if action.phase == "DECISION_POINT" and offense.coaching != null \
	and offense.coaching.crash_glass and agent.player_id != action.handler_id:
		result.role = "CRASHER"
		result.target = CourtSpaceScript.rim(offense.attacks_left)
		result.intent = "PREPARE_OFFENSIVE_REBOUND"
		result.action = "CRASH_GLASS_PREP"
		result.reason = "Prepare to attack the glass; no rebound winner is selected."
		return result
	var handler = agents_by_id.get(action.handler_id)
	var screener = agents_by_id.get(action.screener_id)
	if agent.player_id == action.handler_id:
		if action.phase == "DRIVE_TO_RIM":
			result.role = "BALL_HANDLER"
			result.target = CourtSpaceScript.rim(offense.attacks_left)
			result.intent = "ATTACK_RIM"
			result.action = "DRIVE"
			result.reason = "Continue the selected drive toward a field-goal attempt."
			result.requires_ball = true
			return result
		if action.kind == "POST":
			result.role = "POST"
			result.target = _post_target(offense.attacks_left, agent.slot)
			result.intent = "POST_UP_WITH_CONTROL"
			result.action = "POST_UP"
			result.reason = "Establish post position and hold before the decision point."
			result.requires_ball = true
			return result
		result.role = "BALL_HANDLER"
		result.target = handler.position if handler != null else base_target
		result.intent = "READ_DEFENSE"
		result.action = "HOLD_BALL" if action.phase in ["SETUP", "PASS_FLIGHT", "DECISION_POINT"] else "DRIVE"
		result.reason = "Controlled handler reads the evolving defensive coverage."
		result.requires_ball = action.phase != "PASS_FLIGHT"
		if action.kind in ["DRIVE", "DRIVE_AND_KICK", "ISOLATION", "PICK_AND_ROLL"]:
			result.target = _handler_action_target(handler, action, offense.attacks_left)
		return result
	if action.kind in ["PICK_AND_ROLL", "OFF_BALL_SCREEN"] and agent.player_id == action.screener_id:
		result.role = "ROLL" if action.kind == "PICK_AND_ROLL" \
			and action.phase not in ["SETUP", "INITIATED"] else "SCREENER"
		result.target_player_id = action.handler_id
		result.target = action.screen_position if action.phase in ["SETUP", "INITIATED"] \
			else _roller_target(action, offense.attacks_left)
		result.intent = "SET_SCREEN" if action.phase in ["SETUP", "INITIATED"] else "ROLL_TO_RIM"
		result.action = "SET_SCREEN" if action.phase in ["SETUP", "INITIATED"] else "ROLL"
		result.reason = "Create a legal screen then roll into space; no contact outcome is resolved."
		return result
	if action.kind == "POST" and agent.player_id == action.screener_id:
		result.role = "POST"
		result.target = _post_target(offense.attacks_left, agent.slot)
		result.intent = "ESTABLISH_POST_POSITION"
		result.action = "POST_UP"
		result.target_player_id = action.handler_id
		result.reason = "Establish a post target for a real entry pass."
		return result
	if action.kind == "CUT" and agent.player_id == action.screener_id:
		result.role = "CUTTER"
		result.target = action.drive_target
		result.intent = "CUT_TO_RIM"
		result.action = "CUT"
		result.target_player_id = action.handler_id
		result.reason = "Cut toward the basket without simulating a finish."
		return result
	if action.kind == "OFF_BALL_SCREEN" and agent.player_id == action.receiver_id:
		result.role = "CUTTER"
		result.target = _off_ball_receiver_target(agent, action, offense.attacks_left)
		result.intent = "USE_OFF_BALL_SCREEN"
		result.action = "CUT"
		result.target_player_id = action.screener_id
		result.reason = "Use an off-ball screen to relocate into a passing lane."
		return result
	if action.kind == "DRIVE_AND_KICK" and agent.player_id == action.receiver_id:
		result.role = "SPACER"
		result.target = _relocation_target(agent, offense.attacks_left)
		result.intent = "RELOCATE_FOR_KICKOUT"
		result.action = "RELOCATE"
		result.reason = "Relocate to create a kick-out passing option."
	return result


func _refresh_defensive_intent(defender, offense, defense, action) -> void:
	var matchup_id = defender.matchup_player_id
	var matchup = agents_by_id.get(matchup_id)
	if matchup == null:
		matchup = offense.agents_by_slot.get(defender.slot)
		matchup_id = matchup.player_id if matchup != null else ""
	var target = defense.defense_target_for_slot(defender.slot, offense)
	var role = defense.role_for_slot(defender.slot, defender.player_id)
	var intent = "RETREAT_AND_MATCH" if world_phase == "TRANSITION" else "DENY_AND_HELP"
	var action_kind = "RETREAT" if world_phase == "TRANSITION" else "DEFEND_MATCHUP"
	var reason = "Track the assigned offensive player and protect the basket."
	if matchup != null and world_phase != "TRANSITION" and defense.coaching != null:
		var pressure_gap = 0.035
		if defense.coaching.defensive_emphasis == "perim":
			pressure_gap = 0.020
		elif defense.coaching.defensive_emphasis == "prop":
			pressure_gap = 0.050
		target = _defender_pressure_target(matchup.position, offense.attacks_left, pressure_gap)
	if world_phase != "TRANSITION" and defense.coaching != null \
	and defense.coaching.defensive_scheme == "zone23":
		target = _zone_target(defender.slot, offense.attacks_left)
		role = "ZONE_DEFENDER"
		intent = "HOLD_AND_SHIFT_IN_2_3_ZONE"
		action_kind = "ZONE_SHIFT"
		reason = "Protect the assigned 2-3 zone while tracking ball movement."
		if action != null and action.phase in ["DEVELOPING", "DECISION_POINT"] \
		and defender.player_id == _help_defender_id(defense, action):
			var driver = agents_by_id.get(action.handler_id)
			if driver != null:
				target = driver.position.lerp(CourtSpaceScript.rim(offense.attacks_left), 0.22)
				intent = "ZONE_HELP_AND_RECOVER"
				action_kind = "ZONE_HELP"
		defender.set_intent(
			target,
			role,
			intent,
			action_kind,
			matchup_id,
			reason,
			action.action_id if action != null else "",
			matchup_id,
			false,
			false,
			action.phase_elapsed_ticks if action != null else 0
		)
		return
	if matchup != null and action != null:
		if action.phase == "DECISION_POINT":
			target = defender.position.lerp(matchup.position, 0.18)
			role = "BOX_OUT_READY"
			intent = "PREPARE_BOX_OUT"
			action_kind = "BOX_OUT_PREP"
			reason = "Prepare box-out positioning only; rebound resolution is deferred."
		elif defender.player_id == action.on_ball_defender_id:
			target = _defender_pressure_target(matchup.position, offense.attacks_left, 0.025)
			role = "ON_BALL_DEFENDER"
			intent = "CONTAIN_HANDLER"
			action_kind = "CONTAIN"
			reason = "Contain the ball handler while preserving legal defensive spacing."
		elif defender.player_id == action.screener_defender_id \
		and action.kind == "PICK_AND_ROLL":
			if action.coverage == "drop":
				target = _drop_target(matchup.position, offense.attacks_left)
				role = "DROP_COVERAGE"
				intent = "DROP_AND_PROTECT_RIM"
				action_kind = "DROP"
			elif action.coverage == "hedge" and action.phase in ["INITIATED", "DEVELOPING"]:
				target = matchup.position.lerp(
					agents_by_id.get(action.handler_id).position, 0.45
				)
				role = "HEDGE_DEFENDER"
				intent = "HEDGE_THEN_RECOVER"
				action_kind = "HEDGE"
			elif action.coverage == "ice":
				target = _ice_target(matchup.position, action, offense.attacks_left)
				role = "ICE_DEFENDER"
				intent = "ICE_BASELINE_SIDE"
				action_kind = "ICE"
			else:
				target = _defender_pressure_target(matchup.position, offense.attacks_left, 0.025)
				role = "SWITCHED_MATCHUP" if action.coverage == "switch" else "SCREEN_DEFENDER"
				intent = "SWITCH_ASSIGNMENT" if action.coverage == "switch" else "CONTAIN_SCREEN"
				action_kind = "SWITCH" if action.coverage == "switch" else "CONTAIN"
			reason = "%s coverage during the active ball screen." % action.coverage
		elif action.kind in ["DRIVE", "DRIVE_AND_KICK", "ISOLATION", "PICK_AND_ROLL"] \
		and action.phase in ["DEVELOPING", "DECISION_POINT"]:
			if defender.player_id == _help_defender_id(defense, action):
				var driver = agents_by_id.get(action.handler_id)
				if driver != null:
					target = driver.position.lerp(CourtSpaceScript.rim(offense.attacks_left), 0.20)
					role = "HELP_DEFENDER"
					intent = "HELP_AND_RECOVER"
					action_kind = "HELP"
					reason = "Show help toward the driving lane, then recover to assignment."
		if defender.player_id == _closeout_defender_id and _closeout_ticks > 0:
			target = matchup.position
			role = "CLOSEOUT_DEFENDER"
			intent = "CLOSE_OUT_TO_RECEIVER"
			action_kind = "CLOSEOUT"
			reason = "Close out to the receiver after a completed pass."
		if defense.coaching != null \
		and String(defense.coaching.defensive_focus_player_id) == matchup.player_id:
			target = _defender_pressure_target(
				matchup.position,
				offense.attacks_left,
				0.016
			)
			reason += " Apply the selected defensive focus."
	defender.set_intent(
		target,
		role,
		intent,
		action_kind,
		matchup_id,
		reason,
		action.action_id if action != null else "",
		matchup_id,
		false,
		false,
		action.phase_elapsed_ticks if action != null else 0
	)


func _handler_action_target(handler, action, attacks_left: bool) -> Vector2:
	if handler == null or action.phase in ["SETUP", "INITIATED", "PASS_FLIGHT", "DECISION_POINT"]:
		return handler.position if handler != null else CourtSpaceScript.slot_position("PG", attacks_left)
	if action.kind == "ISOLATION":
		return CourtSpaceScript.rim(attacks_left).lerp(handler.position, 0.25)
	if action.kind == "PICK_AND_ROLL":
		var rim = CourtSpaceScript.rim(attacks_left)
		var direction = (rim - handler.position).normalized()
		return handler.position + direction * 0.10
	return CourtSpaceScript.rim(attacks_left).lerp(handler.position, 0.20)


func _screen_position(handler, attacks_left: bool) -> Vector2:
	var rim = CourtSpaceScript.rim(attacks_left)
	var toward_rim = (rim - handler.position).normalized()
	var lateral = Vector2(-toward_rim.y, toward_rim.x)
	var value = handler.position - toward_rim * 0.035 + lateral * 0.07
	return Vector2(clampf(value.x, 0.05, 0.95), clampf(value.y, 0.05, 0.95))


func _roller_target(action, attacks_left: bool) -> Vector2:
	var rim = CourtSpaceScript.rim(attacks_left)
	var roller = agents_by_id.get(action.roller_id)
	if roller != null and roller.get_attribute("shot-3pt", 50) >= 78:
		return CourtSpaceScript.zone(
			"RIGHT_WING" if roller.position.y > 0.5 else "LEFT_WING",
			attacks_left
		)
	return Vector2(clampf(rim.x + (0.08 if attacks_left else -0.08), 0.03, 0.97), rim.y)


func _off_ball_receiver_target(receiver, action, attacks_left: bool) -> Vector2:
	if receiver != null and receiver.get_attribute("shot-3pt", 50) >= 72:
		match receiver.slot:
			"SG":
				return CourtSpaceScript.zone("RIGHT_CORNER", attacks_left)
			"SF":
				return CourtSpaceScript.zone("LEFT_CORNER", attacks_left)
			"PF":
				return CourtSpaceScript.zone("LEFT_ELBOW", attacks_left)
			"C":
				return CourtSpaceScript.zone("RIGHT_ELBOW", attacks_left)
		return CourtSpaceScript.zone("TOP", attacks_left)
	if receiver != null:
		match receiver.slot:
			"PF", "C":
				return CourtSpaceScript.zone("HIGH_POST", attacks_left)
			_:
				return CourtSpaceScript.zone("LEFT_MID" if receiver.slot == "SF" else "RIGHT_MID", attacks_left)
	return CourtSpaceScript.zone("TOP", attacks_left)


func _post_target(attacks_left: bool, slot: String) -> Vector2:
	var target = CourtSpaceScript.zone("LEFT_LOW_POST" if slot in ["PF", "SF"] else "RIGHT_LOW_POST", attacks_left)
	return target


func _zone_target(slot: String, attacks_left: bool) -> Vector2:
	match slot:
		"PG":
			return CourtSpaceScript.zone("TOP", attacks_left)
		"SG":
			return CourtSpaceScript.zone("RIGHT_WING", attacks_left)
		"SF":
			return CourtSpaceScript.zone("LEFT_WING", attacks_left)
		"PF":
			return CourtSpaceScript.zone("LEFT_LOW_POST", attacks_left)
		_:
			return CourtSpaceScript.zone("RIGHT_LOW_POST", attacks_left)


func _relocation_target(agent, attacks_left: bool) -> Vector2:
	match agent.slot:
		"PG":
			return CourtSpaceScript.zone("TOP", attacks_left)
		"SG":
			return CourtSpaceScript.zone("RIGHT_CORNER", attacks_left)
		"SF":
			return CourtSpaceScript.zone("LEFT_WING", attacks_left)
		"PF":
			return CourtSpaceScript.zone("LEFT_CORNER", attacks_left)
		"C":
			return CourtSpaceScript.zone("RIGHT_ELBOW", attacks_left)
		_:
			return CourtSpaceScript.zone("TOP", attacks_left)


func _defender_pressure_target(matchup_position: Vector2, attacks_left: bool, gap: float) -> Vector2:
	var rim = CourtSpaceScript.rim(attacks_left)
	var toward_rim = (rim - matchup_position).normalized()
	return Vector2(
		clampf(matchup_position.x + toward_rim.x * gap, 0.02, 0.98),
		clampf(matchup_position.y + toward_rim.y * gap, 0.02, 0.98)
	)


func _drop_target(matchup_position: Vector2, attacks_left: bool) -> Vector2:
	return matchup_position.lerp(CourtSpaceScript.rim(attacks_left), 0.30)


func _ice_target(matchup_position: Vector2, action, attacks_left: bool) -> Vector2:
	var handler = agents_by_id.get(action.handler_id)
	if handler == null:
		return _drop_target(matchup_position, attacks_left)
	var baseline_y = 0.04 if handler.position.y > 0.5 else 0.96
	var to_baseline = Vector2(CourtSpaceScript.rim(attacks_left).x, baseline_y)
	return handler.position.lerp(to_baseline, 0.28)


func _is_side_screen(position: Vector2) -> bool:
	return position.y < 0.35 or position.y > 0.65


func _defender_for_matchup(defense, offensive_player_id: String) -> String:
	for defender in team_agents.get(defense.team_code, []):
		if defender.matchup_player_id == offensive_player_id:
			return defender.player_id
	return ""


func _switch_defensive_matchups(defense, action) -> void:
	var handler_defender = agents_by_id.get(action.on_ball_defender_id)
	var screener_defender = agents_by_id.get(action.screener_defender_id)
	if handler_defender == null or screener_defender == null:
		return
	var old_handler = handler_defender.matchup_player_id
	handler_defender.matchup_player_id = screener_defender.matchup_player_id
	screener_defender.matchup_player_id = old_handler
	action.record_intent("Switch coverage exchanged handler and screener assignments")
	_record_event("DEFENSIVE_SWITCH", defense.team_code, handler_defender.player_id, "")


func _help_defender_id(defense, action) -> String:
	var result_id = ""
	var best_distance = INF
	var driver = agents_by_id.get(action.handler_id)
	if driver == null:
		return ""
	for defender in team_agents.get(defense.team_code, []):
		if defender.player_id == action.on_ball_defender_id \
		or defender.player_id == action.screener_defender_id:
			continue
		var distance = defender.position.distance_to(driver.position)
		if distance < best_distance:
			best_distance = distance
			result_id = defender.player_id
	return result_id


func _prepare_box_out_readiness(offense, action) -> void:
	var defense = team_controllers.get(_opponent_team_code(possession_team_code))
	if defense == null:
		return
	if offense.coaching != null and offense.coaching.crash_glass:
		for attacker in team_agents.get(offense.team_code, []):
			if attacker.player_id == action.handler_id:
				continue
			attacker.role = "CRASHER"
			attacker.intent = "PREPARE_OFFENSIVE_REBOUND"
			attacker.intent_reason = "Prepare to attack the glass; no rebound winner is selected."
			attacker.action = "CRASH_GLASS_PREP"
	for defender in team_agents.get(defense.team_code, []):
		var matchup = agents_by_id.get(defender.matchup_player_id)
		if matchup == null:
			continue
		defender.role = "BOX_OUT_READY"
		defender.intent = "PREPARE_BOX_OUT"
		defender.intent_reason = "Prepare positioning only; no rebound is selected or awarded."
		defender.action = "BOX_OUT_PREP"
		defender.target_player_id = matchup.player_id
		action.record_intent("Defense prepared box-out positioning; rebound resolution is deferred")


func _separation_for(agent) -> Vector2:
	var separation := Vector2.ZERO
	for other in agents:
		if other == agent:
			continue
		var offset: Vector2 = agent.position - other.position
		var distance_squared = offset.length_squared()
		if distance_squared > 0.000001 and distance_squared < 0.0016:
			separation += offset.normalized() * (0.04 - sqrt(distance_squared))
	return separation


func _handler_reached_frontcourt(position: Vector2, attacks_left: bool) -> bool:
	return position.x <= 0.49 if attacks_left else position.x >= 0.51


func _ball_position_for_owner() -> Vector2:
	var owner = agents_by_id.get(ball.owner_id)
	if owner == null:
		return ball.position
	return Vector2(
		clampf(owner.position.x + (0.012 if owner.position.x < 0.9 else -0.012), 0.02, 0.98),
		clampf(owner.position.y + 0.018, 0.02, 0.98)
	)


func _nearest_agent_on_team(team_code: String, target: Vector2):
	var result = null
	var best_distance = INF
	var candidates: Array = team_agents.get(team_code, []).duplicate()
	candidates.sort_custom(func(a, b): return a.player_id < b.player_id)
	for agent in candidates:
		var distance = agent.position.distance_squared_to(target)
		if distance < best_distance:
			best_distance = distance
			result = agent
	return result


func _nearest_defender_in_feet(target: Vector2, defenders: Array):
	var result = null
	var best_distance = INF
	for defender in defenders:
		var distance = CourtSpaceScript.distance_feet(target, defender.position)
		if distance < best_distance:
			best_distance = distance
			result = defender
	return result


func request_demo_possession_handoff() -> bool:
	if ball.state in ["PASS_FLIGHT", "SHOT_FLIGHT", "REBOUNDABLE_BALL"]:
		return false
	_switch_demo_possession()
	return possession_switch_count >= 1


func _switch_demo_possession() -> void:
	var previous_team = possession_team_code
	var new_team = _opponent_team_code(previous_team)
	if new_team.is_empty():
		return
	if ball.state == "PASS_FLIGHT":
		var passer = agents_by_id.get(ball.pass_source_id)
		_cancel_active_pass("CANCELED")
		if passer != null:
			ball.cancel_pass(passer.position)
	var old_ball_position = ball.position
	var new_handler = _nearest_agent_on_team(new_team, old_ball_position)
	if new_handler == null:
		_fail_invariant("Could not find an active player for the demo possession transition.")
		return
	_end_telemetry_possession("control_change")
	possession_team_code = new_team
	_begin_telemetry_possession(new_team, true)
	var offense = team_controllers[new_team]
	var defense = team_controllers[previous_team]
	var previous_offense = defense
	offense.set_offense(new_handler.player_id, not previous_offense.attacks_left)
	defense.set_defense(offense.attacks_left)
	for slot in SLOT_ORDER:
		var defender = defense.agents_by_slot[slot]
		var matchup = offense.agents_by_slot[slot]
		defender.matchup_player_id = matchup.player_id
	world_phase = "TRANSITION"
	phase_tick_count = 0
	possession_switch_count += 1
	scenario_completed = false
	_pending_pass_purpose = ""
	_closeout_ticks = 0
	_closeout_defender_id = ""
	ball.set_carrier(new_handler.player_id, new_team, new_handler.position)
	_scenario_action_index = 0
	possession_action_count = 0
	possession_secondary_action_count = 0
	possession_third_plus_action_count = 0
	possession_reset_count = 0
	possession_reversal_count = 0
	possession_extra_pass_count = 0
	possession_recent_actions.clear()
	possession_primary_action = ""
	_pending_creation_source = ""
	_continuation_watchdog_passes = 0
	_continuation_watchdog_resets = 0
	_continuation_watchdog_actions = 0
	_record_possession()
	_record_event("DEMO_POSSESSION_HANDOFF", new_team, new_handler.player_id, "")
	_refresh_intents()
	possession_changed.emit(possession_team_code, ball_owner_id)


func _record_possession() -> void:
	var offense = team_controllers.get(possession_team_code)
	possession_history.append({
		"team_code": possession_team_code,
		"handler_id": ball_owner_id,
		"attacks_left": offense.attacks_left if offense != null else false,
	})


func _begin_telemetry_possession(team_code: String, transition: bool) -> void:
	_possession_serial += 1
	possession_id = "%d:%d" % [real_time_seed, _possession_serial]
	telemetry_action_number = 0
	telemetry_primary_action = ""
	telemetry_creation_source = ""
	_pass_observation.clear()
	_catch_observation.clear()
	_record_event("POSSESSION_STARTED", team_code, "", "", {"transition": transition})


func _end_telemetry_possession(reason: String) -> void:
	if possession_id.is_empty():
		return
	var ending_possession_id := possession_id
	if not _active_pass.is_empty():
		_cancel_active_pass("CANCELED")
	_record_event("POSSESSION_ENDED", possession_team_code, "", reason)
	if execution_receipts_enabled:
		for receipt_id in _receipt_ids_by_possession.get(ending_possession_id, []):
			_close_semantic_observation(
				String(receipt_id),
				"Possession ended before authoritative terminal evidence was observed."
			)
	possession_id = ""
	telemetry_action_number = 0
	telemetry_primary_action = ""
	telemetry_creation_source = ""
	_pass_observation.clear()
	_catch_observation.clear()


func _record_event(kind: String, team_code: String, actor_id: String, detail: String, data: Dictionary = {}) -> void:
	_event_sequence += 1
	var event = {
		"game_seed": real_time_seed,
		"sequence": _event_sequence,
		"tick": tick_index,
		"kind": kind,
		"team_code": team_code,
		"actor_id": actor_id,
		"detail": detail,
		"possession_id": possession_id,
		"offensive_team": possession_team_code if not possession_id.is_empty() else "",
		"action_number": telemetry_action_number,
		"primary_action": telemetry_primary_action,
		"creation_source": telemetry_creation_source,
	}
	if not data.is_empty():
		event["context"] = data.duplicate(true)
	event_history.append(event)
	if event_history.size() > 256:
		event_history.pop_front()
	if side_catch_audit_enabled and outcomes_enabled and game_authority != null:
		if kind == "PASS_CAUGHT" and (
			game_authority.game.flow != game_authority.game.Flow.LIVE_BALL \
			or game_authority.game.possession_team_code != team_code
		):
			return
		var audit_error = side_catch_audit.observe(event)
		if not audit_error.is_empty():
			_fail_invariant("Side-catch audit: " + audit_error)
	_observe_execution_receipt_event(event)
	_observe_semantic_receipt_event(event)


func _observe_execution_receipt_event(event: Dictionary, explicit_receipt_id: String = "") -> void:
	if not execution_receipts_enabled:
		return
	var kind := String(event.get("kind", ""))
	var event_context: Dictionary = event.get("context", {}).duplicate(true) \
		if event.get("context", {}) is Dictionary else {}
	var receipt_id := explicit_receipt_id
	if receipt_id.is_empty():
		match kind:
			"DECISION":
				receipt_id = _active_receipt_id
			"PASS_RELEASED":
				var action_id := _active_receipt_action_id()
				receipt_id = String(_receipt_by_action_id.get(action_id, ""))
			"PASS_CAUGHT", "PASS_TERMINATED":
				receipt_id = String(_receipt_by_pass_id.get(String(event_context.get("pass_id", "")), ""))
			"SHOT_RELEASED":
				var shot_action_id := _active_receipt_action_id()
				receipt_id = String(_receipt_by_action_id.get(shot_action_id, ""))
			"SHOT_MADE", "SHOT_MISSED":
				receipt_id = String(_receipt_by_shot_id.get(String(event_context.get("shot_id", "")), ""))
			"RESET":
				var reset_action_id := _active_receipt_action_id()
				receipt_id = String(_receipt_by_action_id.get(reset_action_id, ""))
	if receipt_id.is_empty():
		return
	var receipt := execution_receipts.get_receipt(receipt_id)
	if receipt.is_empty():
		return
	var selected_read := String(receipt.get("decision_reference", {}).get("selected_read", ""))
	var selected_class := String(receipt.get("decision_reference", {}).get("selected_read_class", ""))
	var linked_action_id := _active_receipt_action_id()
	var base := {
		"receipt_id": receipt_id,
		"decision_id": String(receipt.get("decision_reference", {}).get("decision_id", "")),
		"source_system": "RealTimeCourtWorld",
		"source_event_id": event.get("sequence"),
		"related_action_id": linked_action_id,
		"tick": event.get("tick"),
		"ordering_marker": event.get("sequence"),
		"provenance": "OBSERVED" if kind == "DECISION" else "AUTHORITATIVE",
		"evidence": {
			"game_event_kind": kind,
			"team_code": event.get("team_code"),
			"actor_id": event.get("actor_id"),
			"detail": event.get("detail"),
			"context": event_context,
		},
	}
	match kind:
		"DECISION":
			base["event_type"] = "DECISION_DISPATCH_OBSERVED"
			base["next_state"] = "DISPATCH_OBSERVED"
			base["reason"] = "The existing CourtWorld decision event was emitted."
			execution_receipts.observe(receipt_id, base)
		"PASS_RELEASED":
			if not bool(receipt.decision_reference.get("mapping_consistent", false)) \
			or selected_class != "TRANSFER":
				return
			var pass_id := String(event_context.get("pass_id", ""))
			if pass_id.is_empty():
				return
			_receipt_by_pass_id[pass_id] = receipt_id
			base["pass_id"] = pass_id
			base["target_id"] = event_context.get("intended_receiver_id", event.get("actor_id"))
			base["initiator_id"] = event_context.get("source_id")
			base["ball_owner_id"] = event_context.get("source_id")
			base["start_position"] = event_context.get("pass_start")
			base["target_position"] = event_context.get("receiver_release_position")
			base["team_id"] = event.get("team_code")
			base["execution_action_type"] = "PASS"
			base["event_type"] = "PASS_ACCEPTED"
			base["next_state"] = "ACCEPTED"
			base["reason"] = "Authoritative live pass release was observed."
			if not execution_receipts.observe(receipt_id, base).is_empty():
				return
			base["event_type"] = "PASS_FLIGHT_ACTIVE"
			base["next_state"] = "ACTIVE"
			execution_receipts.observe(receipt_id, base)
		"PASS_CAUGHT":
			if selected_class != "TRANSFER":
				return
			var caught_pass_id := String(event_context.get("pass_id", ""))
			if caught_pass_id.is_empty() or String(receipt.execution_reference.get("pass_id", {}).get("value", "")) != caught_pass_id:
				return
			base["event_type"] = "PASS_CAUGHT"
			base["next_state"] = "COMPLETED"
			base["pass_id"] = caught_pass_id
			base["pass_outcome"] = "CAUGHT"
			base["resulting_ball_owner"] = event.get("actor_id")
			base["resulting_possession_team"] = event.get("team_code")
			base["terminal_position"] = event_context.get("position")
			base["reason"] = "Authoritative intended pass catch was observed."
			execution_receipts.observe(receipt_id, base)
		"PASS_TERMINATED":
			if selected_class != "TRANSFER":
				return
			var ended_pass_id := String(event_context.get("pass_id", ""))
			if ended_pass_id.is_empty() or String(receipt.execution_reference.get("pass_id", {}).get("value", "")) != ended_pass_id:
				return
			var pass_outcome := String(event.get("detail", ""))
			base["event_type"] = "PASS_" + pass_outcome
			base["next_state"] = "CANCELED" if pass_outcome == "CANCELED" else "FAILED"
			base["pass_id"] = ended_pass_id
			base["pass_outcome"] = pass_outcome
			base["reason"] = pass_outcome
			execution_receipts.observe(receipt_id, base)
		"SHOT_RELEASED":
			if not bool(receipt.decision_reference.get("mapping_consistent", false)) \
			or selected_class != "TERMINAL_ATTEMPT":
				return
			var shot_id := String(event_context.get("shot_id", ""))
			if shot_id.is_empty():
				return
			base["shot_id"] = shot_id
			base["initiator_id"] = event.get("actor_id")
			base["team_id"] = event.get("team_code")
			base["start_position"] = [ball.shot_start.x, ball.shot_start.y]
			base["target_position"] = [ball.shot_target.x, ball.shot_target.y]
			base["ball_owner_id"] = event.get("actor_id")
			base["execution_action_type"] = "SHOT"
			base["reason"] = "Authoritative shot release was observed."
			var receipt_state := String(receipt.get("lifecycle_state", ""))
			if receipt_state in ["ACCEPTED", "ACTIVE"]:
				base["event_type"] = "SHOT_RELEASED"
				var detail_error := execution_receipts.record_execution_detail(receipt_id, base)
				if not detail_error.is_empty():
					push_error("Shot release detail was rejected: " + detail_error)
					return
			elif receipt_state in ["MAPPED", "DISPATCH_OBSERVED"]:
				base["event_type"] = "SHOT_ACCEPTED"
				base["next_state"] = "ACCEPTED"
				var shot_accept_error := execution_receipts.observe(receipt_id, base)
				if not shot_accept_error.is_empty():
					push_error("Shot release receipt was rejected: " + shot_accept_error)
					return
				base["event_type"] = "SHOT_FLIGHT_ACTIVE"
				base["next_state"] = "ACTIVE"
				var shot_active_error := execution_receipts.observe(receipt_id, base)
				if not shot_active_error.is_empty():
					push_error("Shot-flight receipt was rejected: " + shot_active_error)
					return
			else:
				push_error("Shot release arrived outside an active receipt lifecycle: " + receipt_state)
				return
			_receipt_by_shot_id[shot_id] = receipt_id
		"SHOT_MADE", "SHOT_MISSED":
			if selected_class != "TERMINAL_ATTEMPT":
				return
			var terminal_shot_id := String(event_context.get("shot_id", ""))
			var recorded_shot_id: Variant = receipt.execution_reference.get("shot_id", {}).get("value")
			if terminal_shot_id.is_empty() or recorded_shot_id == null:
				push_error(
					"Shot terminal event is missing its stable shot identity: receipt=%s value=%s"
					% [receipt_id, str(recorded_shot_id)]
				)
				return
			if str(recorded_shot_id) != terminal_shot_id:
				push_error(
					"Shot terminal event identity mismatch: receipt=%s event=%s"
					% [str(recorded_shot_id), terminal_shot_id]
				)
				return
			base["event_type"] = kind
			base["next_state"] = "COMPLETED"
			base["shot_id"] = terminal_shot_id
			base["shot_outcome"] = "MADE" if kind == "SHOT_MADE" else "MISSED"
			base["resulting_possession_team"] = event.get("team_code")
			base["terminal_position"] = [ball.position.x, ball.position.y]
			var shot_outcome: Dictionary = event_context.get("outcome", {}) \
				if event_context.get("outcome", {}) is Dictionary else {}
			for outcome_key in ["score_delta", "turnover_attribution"]:
				if shot_outcome.has(outcome_key):
					base[outcome_key] = shot_outcome[outcome_key]
			base["evidence"] = event_context
			var terminal_error := execution_receipts.observe(receipt_id, base)
			if not terminal_error.is_empty():
				push_error("Shot terminal receipt was rejected: " + terminal_error)
				return
			_receipt_by_shot_id.erase(terminal_shot_id)
			var terminal_action_id := String(receipt.get("identity", {}).get("action_id", {}).get("value", ""))
			if String(_receipt_by_action_id.get(terminal_action_id, "")) == receipt_id:
				_receipt_by_action_id.erase(terminal_action_id)
		"RESET":
			if not bool(receipt.decision_reference.get("mapping_consistent", false)) \
			or selected_class != "RESET":
				return
			base["event_type"] = "RESET_ACCEPTED"
			base["next_state"] = "ACCEPTED"
			base["execution_action_type"] = selected_read
			base["initiator_id"] = event.get("actor_id")
			base["team_id"] = event.get("team_code")
			base["ball_owner_id"] = ball.owner_id
			base["start_position"] = [ball.position.x, ball.position.y]
			base["reason"] = "Authoritative reset event was observed."
			if not execution_receipts.observe(receipt_id, base).is_empty():
				return
			base["event_type"] = "RESET_ACTIVE"
			base["next_state"] = "ACTIVE"
			execution_receipts.observe(receipt_id, base)


func _observe_receipt_state(receipt_id: String, next_state: String, event_type: String, evidence: Dictionary) -> void:
	if not execution_receipts_enabled or receipt_id.is_empty():
		return
	var receipt := execution_receipts.get_receipt(receipt_id)
	if receipt.is_empty() or not bool(receipt.decision_reference.get("mapping_consistent", false)):
		return
	var observation := evidence.duplicate(true)
	observation.merge({
		"receipt_id": receipt_id,
		"decision_id": String(receipt.decision_reference.get("decision_id", "")),
		"event_type": event_type,
		"next_state": next_state,
		"source_system": "RealTimeCourtWorld",
		"source_event_id": observation.get("source_event_id"),
		"related_action_id": observation.get("related_action_id"),
		"tick": tick_index,
		"ordering_marker": _event_sequence,
		"reason": observation.get("reason", event_type),
		"provenance": "AUTHORITATIVE",
	}, true)
	var receipt_error := execution_receipts.observe(receipt_id, observation)
	if not receipt_error.is_empty():
		push_error("Execution receipt state was rejected: " + receipt_error)
	if not semantic_observation_enabled:
		return
	receipt = execution_receipts.get_receipt(receipt_id)
	var semantic_event := {
		"sequence": observation.get("source_event_id", _event_sequence),
		"tick": tick_index,
		"kind": event_type,
		"team_code": String(evidence.get("team_id", possession_team_code)),
		"actor_id": String(evidence.get("initiator_id", "")),
		"detail": String(evidence.get("reason", event_type)),
		"possession_id": possession_id,
		"action_id": String(observation.get(
			"related_action_id",
			receipt.get("identity", {}).get("action_id", {}).get("value", "")
		)),
		"action_number": telemetry_action_number,
		"context": evidence.duplicate(true),
	}
	var semantic_fields: Dictionary = {}
	if event_type == "DRIVE_ACTION_ACTIVE":
		semantic_fields = {
			"semantic_endpoint": "DRIVE_STARTED",
			"semantic_class_observed": "ATTACK",
			"semantic_match": null,
			"execution_matched": true,
			"continuation_observed": false,
		}
	elif event_type == "ACTION_COMPLETED" \
	and String(receipt.get("decision_reference", {}).get("selected_read_class", "")) == "RESET":
		semantic_fields = {
			"semantic_endpoint": "POSSESSION_RESET",
			"semantic_class_observed": "RESET",
			"semantic_status": (
				"MATCHED"
				if String(receipt.get("decision_reference", {}).get("selected_read", "")) == "RESET"
				else "UNPROVEN"
			),
			"semantic_match": (
				true
				if String(receipt.get("decision_reference", {}).get("selected_read", "")) == "RESET"
				else null
			),
			"execution_matched": (
				true
				if String(receipt.get("decision_reference", {}).get("selected_read", "")) == "RESET"
				else false
			),
			"possession_survived": true,
		}
	_record_semantic_event(receipt_id, semantic_event, event_type, semantic_fields)


func _observe_semantic_receipt_event(event: Dictionary) -> void:
	if not semantic_observation_enabled or not execution_receipts_enabled:
		return
	var kind := String(event.get("kind", ""))
	var event_context: Dictionary = event.get("context", {}).duplicate(true) \
		if event.get("context", {}) is Dictionary else {}
	var event_possession_id := String(event.get("possession_id", ""))
	if kind == "POSSESSION_ENDED":
		for receipt_id_value in _receipt_ids_by_possession.get(event_possession_id, []):
			var ended_receipt_id := String(receipt_id_value)
			var ended_receipt := execution_receipts.get_receipt(ended_receipt_id)
			var semantic_result: Dictionary = ended_receipt.get("semantic_result", {})
			var ended_fields := {
				"possession_ended": true,
				"possession_survived": false,
			}
			if String(semantic_result.get("semantic_endpoint", "")) in ["", "DRIVE_STARTED"]:
				ended_fields["semantic_endpoint"] = "POSSESSION_ENDED"
			_record_semantic_event(ended_receipt_id, event, "POSSESSION_ENDED", ended_fields, {}, true)
		return
	if kind == "OFFENSIVE_REBOUND":
		var possession_receipts: Array = _receipt_ids_by_possession.get(event_possession_id, [])
		if not possession_receipts.is_empty():
			_semantic_rebound_receipt_by_possession[event_possession_id] = String(
				possession_receipts.back()
			)
		return
	var receipt_id := ""
	var action_id := _active_receipt_action_id()
	match kind:
		"DECISION":
			receipt_id = _active_receipt_id
		"PASS_RELEASED":
			receipt_id = String(_receipt_by_action_id.get(action_id, ""))
		"PASS_CAUGHT", "PASS_TERMINATED", "PASS_TURNOVER", "STEAL":
			var semantic_pass_id := String(event_context.get("pass_id", ""))
			if _semantic_closed_pass_ids.has(semantic_pass_id):
				push_error("Semantic pass event arrived after closure: " + semantic_pass_id)
				return
			receipt_id = String(_semantic_receipt_by_pass_id.get(semantic_pass_id, ""))
			if receipt_id.is_empty() and not action_id.is_empty():
				receipt_id = String(_receipt_by_action_id.get(action_id, ""))
		"SHOT_RELEASED":
			receipt_id = String(_receipt_by_action_id.get(action_id, ""))
			if receipt_id.is_empty() \
			and String(event_context.get("proposal_creation_source", "")) == "PUTBACK":
				receipt_id = String(
					_semantic_rebound_receipt_by_possession.get(event_possession_id, "")
				)
		"SHOT_MADE", "SHOT_MISSED":
			receipt_id = String(
				_semantic_receipt_by_shot_id.get(String(event_context.get("shot_id", "")), "")
			)
		"RESET", "FOUL", "TURNOVER":
			receipt_id = String(_receipt_by_action_id.get(action_id, ""))
		_:
			return
	if receipt_id.is_empty():
		return
	var receipt := execution_receipts.get_receipt(receipt_id)
	if receipt.is_empty():
		return
	match kind:
		"DECISION":
			_record_semantic_event(receipt_id, event, "READ_SELECTED", {}, {
				"selected_read": receipt.get("decision_reference", {}).get("selected_read", ""),
				"selected_read_class": receipt.get("decision_reference", {}).get("selected_read_class", ""),
				"selected_legacy_decision": event.get("detail", ""),
				"creation_source": event.get("creation_source", ""),
				"decision_context": event_context,
			})
			var parent_receipt_id := String(
				_semantic_parent_receipt_by_receipt_id.get(receipt_id, "")
			)
			if not parent_receipt_id.is_empty():
				_observe_semantic_parent_branch(parent_receipt_id, receipt_id, event)
		"PASS_RELEASED":
			_observe_semantic_pass_release(receipt_id, event)
		"PASS_CAUGHT":
			_observe_semantic_pass_catch(receipt_id, event)
		"PASS_TERMINATED", "PASS_TURNOVER", "STEAL":
			_observe_semantic_pass_failure(receipt_id, event)
		"SHOT_RELEASED":
			_observe_semantic_shot_release(receipt_id, event)
		"SHOT_MADE", "SHOT_MISSED":
			_observe_semantic_shot_resolution(receipt_id, event)
		"RESET":
			var read_class := String(receipt.decision_reference.get("selected_read_class", ""))
			var selected_read := String(receipt.decision_reference.get("selected_read", ""))
			var fields := {
				"semantic_endpoint": "POSSESSION_RESET" if read_class == "RESET" else "RESET_CREATED",
				"semantic_class_observed": "RESET",
				"possession_survived": true,
			}
			if read_class == "ATTACK":
				fields["semantic_status"] = "MATCHED"
				fields["semantic_match"] = true
				fields["execution_matched"] = true
			elif read_class == "TERMINAL_ATTEMPT":
				fields["semantic_status"] = "MISMATCHED"
				fields["semantic_match"] = false
				fields["execution_matched"] = false
				fields["semantic_failure_reason"] = "RESET_OCCURRED_BEFORE_TERMINAL_ATTEMPT"
			elif read_class == "RESET" and selected_read == "RESET":
				fields["semantic_status"] = "MATCHED"
				fields["semantic_match"] = true
				fields["execution_matched"] = true
				fields["continuation_observed"] = false
			elif read_class == "RESET":
				fields["semantic_status"] = "UNPROVEN"
				fields["semantic_match"] = null
				fields["execution_matched"] = false
				fields["semantic_failure_reason"] = "SECONDARY_ACTION_NOT_STARTED"
			_record_semantic_event(receipt_id, event, "RESET_OBSERVED", fields)
		"FOUL":
			if String(receipt.decision_reference.get("selected_read_class", "")) == "ATTACK" \
			and String(receipt.get("semantic_result", {}).get("semantic_endpoint", "")) == "DRIVE_STARTED":
				_record_semantic_event(receipt_id, event, "FOUL_CREATED", {
					"semantic_status": "MATCHED",
					"semantic_endpoint": "FOUL_CREATED",
					"semantic_class_observed": "ATTACK",
					"semantic_match": true,
					"execution_matched": true,
				})
		"TURNOVER":
			_observe_semantic_turnover(receipt_id, event)


func _observe_semantic_pass_release(receipt_id: String, event: Dictionary) -> void:
	var context: Dictionary = event.get("context", {})
	var pass_id := String(context.get("pass_id", ""))
	if pass_id.is_empty() or String(context.get("pass_type", "")) != "LIVE_PASS":
		return
	if _semantic_closed_pass_ids.has(pass_id):
		push_error("Semantic pass ID was reused after closure: " + pass_id)
		return
	_semantic_receipt_by_pass_id[pass_id] = receipt_id
	var receipt := execution_receipts.get_receipt(receipt_id)
	var read := String(receipt.get("decision_reference", {}).get("selected_read", ""))
	var read_class := String(receipt.get("decision_reference", {}).get("selected_read_class", ""))
	var intended_receiver := String(context.get("intended_receiver_id", ""))
	var failure_reason := ""
	if read == "HIT_ROLLER":
		var offense = team_controllers.get(possession_team_code)
		var action = offense.active_team_action if offense != null else null
		var expected_roller := String(action.roller_id) if action != null else ""
		if expected_roller.is_empty():
			expected_roller = String(
				receipt.get("decision_reference", {}).get("mapped_target", {}).get("value", "")
			)
		if not expected_roller.is_empty() and intended_receiver != expected_roller:
			failure_reason = "RECEIVER_MISMATCH"
	elif read == "KICK_OUT":
		var role := String(context.get("receiver_role", ""))
		var zone := String(context.get("receiver_zone_at_release", "")).to_lower()
		if role != "SPACER" and not zone.contains("wing") and not zone.contains("corner"):
			failure_reason = "KICK_OUT_TARGET_NOT_PERIMETER"
	var fields := {
		"semantic_endpoint": "PASS_RELEASED" if read_class == "TRANSFER" else "TRANSFER_CREATED",
		"semantic_class_observed": "TRANSFER",
		"creation_source": String(context.get("release_creation_source", "")),
		"branch": {
			"parent_decision_id": receipt.get("decision_reference", {}).get("decision_id", ""),
			"parent_receipt_id": receipt_id,
			"branch_tick": event.get("tick"),
			"branch_reason": "Authoritative live pass release.",
			"creation_source": context.get("release_creation_source", ""),
			"action_number": context.get("action_number"),
			"possession_id": context.get("possession_id", event.get("possession_id", "")),
			"pass_id": pass_id,
			"intended_receiver_id": intended_receiver,
		},
	}
	if read_class == "TERMINAL_ATTEMPT":
		fields["semantic_status"] = "MISMATCHED"
		fields["semantic_match"] = false
		fields["execution_matched"] = false
		fields["semantic_failure_reason"] = "PASS_RELEASED_INSTEAD_OF_TERMINAL_ATTEMPT"
	elif not failure_reason.is_empty():
		fields["semantic_status"] = "MISMATCHED"
		fields["semantic_match"] = false
		fields["execution_matched"] = false
		fields["semantic_failure_reason"] = failure_reason
		fields["transfer_failure_state"] = failure_reason
	_record_semantic_event(receipt_id, event, "PASS_RELEASED", fields, {
		"pass_id": pass_id,
		"target_id": intended_receiver,
		"actor_id": context.get("source_id", ""),
	})
	if not failure_reason.is_empty():
		return
	var parent_receipt_id := String(
		_semantic_parent_receipt_by_receipt_id.get(receipt_id, "")
	)
	if not parent_receipt_id.is_empty():
		_record_semantic_parent_transfer_branch(parent_receipt_id, receipt_id, event)


func _observe_semantic_pass_catch(receipt_id: String, event: Dictionary) -> void:
	var context: Dictionary = event.get("context", {})
	var pass_id := String(context.get("pass_id", ""))
	if pass_id.is_empty() or String(context.get("pass_type", "")) != "LIVE_PASS":
		return
	var receipt := execution_receipts.get_receipt(receipt_id)
	var identity: Dictionary = receipt.get("identity", {})
	var expected_possession := String(identity.get("possession_id", {}).get("value", ""))
	var intended_receiver := String(context.get("intended_receiver_id", ""))
	var actual_receiver := String(event.get("actor_id", ""))
	var read := String(receipt.get("decision_reference", {}).get("selected_read", ""))
	var read_class := String(receipt.get("decision_reference", {}).get("selected_read_class", ""))
	var failure_reason := ""
	if String(event.get("possession_id", "")) != expected_possession:
		failure_reason = "POSSESSION_CHANGED_BEFORE_CATCH"
	elif actual_receiver != intended_receiver:
		failure_reason = "RECEIVER_MISMATCH"
	else:
		var recorded_pass_value = receipt.get("execution_reference", {}).get(
			"pass_id", {}
		).get("value")
		if recorded_pass_value != null and String(recorded_pass_value) != pass_id:
			failure_reason = "PASS_ID_MISMATCH"
	if failure_reason.is_empty() and read == "HIT_ROLLER":
		var offense = team_controllers.get(possession_team_code)
		var action = offense.active_team_action if offense != null else null
		if action != null and action.roller_id != actual_receiver:
			failure_reason = "RECEIVER_MISMATCH"
	elif failure_reason.is_empty() and read == "KICK_OUT":
		var role := String(context.get("receiver_role", ""))
		var zone := String(context.get("catch_zone", "")).to_lower()
		if role != "SPACER" and not zone.contains("wing") and not zone.contains("corner"):
			failure_reason = "KICK_OUT_TARGET_NOT_PERIMETER"
	var prior_semantic: Dictionary = receipt.get("semantic_result", {})
	if failure_reason.is_empty():
		for prior_evidence_value in prior_semantic.get("evidence", []):
			var prior_evidence: Dictionary = prior_evidence_value
			if String(prior_evidence.get("event_type", "")) == "PASS_RELEASED" \
			and not String(prior_evidence.get("pass_id", "")).is_empty() \
			and String(prior_evidence.get("pass_id", "")) != pass_id:
				failure_reason = "PASS_ID_MISMATCH"
				break
	if failure_reason.is_empty() \
	and String(prior_semantic.get("semantic_status", "")) == "MISMATCHED":
		failure_reason = String(prior_semantic.get("semantic_failure_reason", ""))
	var fields := {
		"semantic_endpoint": "PASS_CAUGHT" if read_class == "TRANSFER" else (
			"TRANSFER_CREATED" if read_class == "ATTACK" else "POSSESSION_RESET"
		),
		"semantic_class_observed": "TRANSFER",
		"possession_survived": failure_reason.is_empty(),
		"creation_source": String(context.get("creation_source", "")),
		"branch": {
			"parent_decision_id": receipt.get("decision_reference", {}).get("decision_id", ""),
			"parent_receipt_id": receipt_id,
			"branch_tick": event.get("tick"),
			"branch_reason": "Authoritative pass catch.",
			"creation_source": context.get("creation_source", ""),
			"action_number": context.get("action_number"),
			"possession_id": context.get("possession_id", event.get("possession_id", "")),
			"pass_id": pass_id,
			"intended_receiver_id": intended_receiver,
			"actual_receiver_id": actual_receiver,
		},
	}
	if failure_reason.is_empty():
		if read_class == "TRANSFER":
			fields["semantic_status"] = "MATCHED"
			fields["semantic_match"] = true
			fields["execution_matched"] = true
		elif read_class == "ATTACK":
			fields["semantic_status"] = "MATCHED"
			fields["semantic_match"] = true
			fields["execution_matched"] = true
	elif failure_reason in ["PASS_ID_MISMATCH", "RECEIVER_MISMATCH", "POSSESSION_CHANGED_BEFORE_CATCH"]:
		fields["semantic_status"] = "MISMATCHED"
		fields["semantic_match"] = false
		fields["execution_matched"] = false
		fields["semantic_failure_reason"] = failure_reason
		fields["transfer_failure_state"] = failure_reason
	_record_semantic_event(receipt_id, event, "PASS_CAUGHT", fields, {
		"pass_id": pass_id,
		"target_id": actual_receiver,
	})
	_semantic_receipt_by_pass_id.erase(pass_id)
	_semantic_closed_pass_ids[pass_id] = "CAUGHT"
	if failure_reason.is_empty():
		_propagate_semantic_transfer_catch(receipt_id, event)


func _observe_semantic_pass_failure(receipt_id: String, event: Dictionary) -> void:
	var context: Dictionary = event.get("context", {})
	var pass_id := String(context.get("pass_id", ""))
	var detail := String(event.get("detail", ""))
	var failure_reason := "PASS_CANCELED" if detail == "CANCELED" else (
		"PASS_INTERCEPTED" if detail == "INTERCEPTED" or String(event.get("kind", "")) == "STEAL"
		else "BAD_PASS_TURNOVER"
	)
	var next_status := "CANCELED" if failure_reason == "PASS_CANCELED" else "FAILED"
	_record_semantic_event(receipt_id, event, failure_reason, {
		"semantic_status": next_status,
		"semantic_endpoint": "TURNOVER_CREATED" if next_status == "FAILED" else "PASS_RELEASED",
		"semantic_class_observed": "TERMINAL_POSSESSION" if next_status == "FAILED" else "TRANSFER",
		"semantic_match": false,
		"execution_matched": false,
		"possession_ended": next_status == "FAILED",
		"semantic_failure_reason": failure_reason,
		"transfer_failure_state": failure_reason,
	}, {
		"pass_id": pass_id,
		"target_id": event.get("actor_id", ""),
	})
	_semantic_receipt_by_pass_id.erase(pass_id)
	if not pass_id.is_empty():
		_semantic_closed_pass_ids[pass_id] = failure_reason


func _observe_semantic_shot_release(receipt_id: String, event: Dictionary) -> void:
	var context: Dictionary = event.get("context", {})
	var receipt := execution_receipts.get_receipt(receipt_id)
	var identity: Dictionary = receipt.get("identity", {})
	var read := String(receipt.get("decision_reference", {}).get("selected_read", ""))
	var read_class := String(receipt.get("decision_reference", {}).get("selected_read_class", ""))
	var decision_id := String(receipt.get("decision_reference", {}).get("decision_id", ""))
	var shot_id := String(context.get("shot_id", ""))
	var source := String(context.get("proposal_creation_source", event.get("creation_source", "")))
	var action_id := _active_receipt_action_id()
	if action_id.is_empty() and source == "PUTBACK":
		var putback_event: Dictionary = event.duplicate(true)
		putback_event["action_id"] = ""
		_record_semantic_event(receipt_id, putback_event, "PUTBACK_SHOT_RELEASED", {
			"shot_after_offensive_rebound": true,
			"shot_action_number": event.get("action_number", telemetry_action_number),
			"creation_source": source,
			"branch": {
				"parent_receipt_id": receipt_id,
				"branch_tick": event.get("tick"),
				"branch_reason": "Putback shot followed an authoritative offensive rebound.",
				"creation_source": source,
				"action_number": event.get("action_number", telemetry_action_number),
				"possession_id": event.get("possession_id", ""),
				"shot_id": shot_id,
			},
		}, {"shot_id": shot_id})
		return
	var same_possession := String(event.get("possession_id", "")) \
		== String(identity.get("possession_id", {}).get("value", ""))
	var same_action := action_id == String(identity.get("action_id", {}).get("value", ""))
	var handler_id := String(identity.get("handler_id", {}).get("value", ""))
	var actor_matches := String(event.get("actor_id", "")) == handler_id
	var matched := same_possession and same_action and not shot_id.is_empty() and actor_matches
	var endpoint := "SHOT_RELEASED"
	var observed_class := "TERMINAL_ATTEMPT"
	var semantic_status := "MATCHED"
	var failure_reason := ""
	if read == "CATCH_AND_SHOOT":
		matched = matched \
			and String(receipt.get("decision_reference", {}).get("mapped_legacy_decision", "")) \
				== "SHOOT_DECISION_REQUESTED" \
			and int(context.get("shot_value", 0)) == 3
		if not matched:
			failure_reason = "CATCH_AND_SHOOT_RELEASE_IDENTITY_OR_MAPPING_MISMATCH"
	elif read == "PULL_UP":
		matched = matched \
			and String(receipt.get("decision_reference", {}).get("mapped_legacy_decision", "")) == "PULL_UP" \
			and String(event.get("detail", "")).to_lower().contains("pull_up")
		if not matched:
			failure_reason = "PULL_UP_RELEASE_NOT_PROVEN"
	elif read == "RIM_FINISH":
		matched = matched and source == "DRIVE_FINISH"
		if matched:
			endpoint = "RIM_FINISH_CREATED"
		if not matched:
			failure_reason = "RIM_FINISH_DID_NOT_REACH_DRIVE_FINISH_RELEASE"
	elif read_class == "ATTACK":
		if source == "DRIVE_FINISH":
			endpoint = "RIM_FINISH_CREATED"
		elif String(event.get("detail", "")).to_lower().contains("pull_up"):
			endpoint = "PULL_UP_CREATED"
		else:
			endpoint = "SHOT_RELEASED"
		observed_class = "TERMINAL_ATTEMPT"
	elif read_class == "RESET":
		matched = false
		semantic_status = "MISMATCHED"
		failure_reason = "RESET_TERMINATED_BY_SHOT"
	if not matched and failure_reason.is_empty():
		semantic_status = "MISMATCHED"
		failure_reason = "SHOT_RELEASE_IDENTITY_MISMATCH"
	var parent_receipt_id := String(
		_semantic_parent_receipt_by_receipt_id.get(receipt_id, "")
	)
	var parent_read := ""
	var after_transfer := false
	var after_attack := read_class == "ATTACK"
	var after_reset := read_class == "RESET"
	if not parent_receipt_id.is_empty():
		var parent_receipt := execution_receipts.get_receipt(parent_receipt_id)
		parent_read = String(parent_receipt.get("decision_reference", {}).get("selected_read", ""))
		var parent_class := String(parent_receipt.get("decision_reference", {}).get("selected_read_class", ""))
		after_transfer = parent_class == "TRANSFER"
		after_attack = after_attack or parent_class == "ATTACK"
		after_reset = after_reset or parent_class == "RESET"
	var after_rebound := _semantic_rebound_receipt_by_possession.has(
		String(event.get("possession_id", ""))
	)
	if after_rebound:
		_semantic_rebound_receipt_by_possession.erase(String(event.get("possession_id", "")))
	_semantic_receipt_by_shot_id[shot_id] = receipt_id
	var fields := {
		"semantic_status": semantic_status,
		"semantic_endpoint": endpoint,
		"semantic_class_observed": observed_class,
		"semantic_match": matched,
		"execution_matched": matched,
		"terminal_attempt_observed": true,
		"semantic_failure_reason": failure_reason,
		"shot_origin_decision_id": decision_id,
		"shot_parent_read": parent_read if not parent_read.is_empty() else read,
		"shot_action_number": event.get("action_number", telemetry_action_number),
		"shot_after_transfer": after_transfer,
		"shot_after_attack": after_attack,
		"shot_after_reset": after_reset,
		"shot_after_offensive_rebound": after_rebound,
		"creation_source": source,
		"parent_creation_source": String(
			execution_receipts.get_receipt(parent_receipt_id)
				.get("semantic_result", {}).get("creation_source", "")
		) if not parent_receipt_id.is_empty() else "",
		"branch": {
			"parent_decision_id": decision_id,
			"parent_receipt_id": receipt_id,
			"branch_tick": event.get("tick"),
			"branch_reason": "Authoritative shot release.",
			"creation_source": source,
			"action_id": action_id,
			"action_number": event.get("action_number", telemetry_action_number),
			"possession_id": event.get("possession_id", ""),
			"shot_id": shot_id,
		},
	}
	_record_semantic_event(receipt_id, event, "SHOT_RELEASED", fields, {
		"shot_id": shot_id,
		"action_id": action_id,
	})
	if matched:
		_propagate_semantic_shot_branch(receipt_id, event, endpoint, source)


func _observe_semantic_shot_resolution(receipt_id: String, event: Dictionary) -> void:
	var context: Dictionary = event.get("context", {})
	var outcome: Dictionary = context.get("outcome", {}) \
		if context.get("outcome", {}) is Dictionary else {}
	var made := String(event.get("kind", "")) == "SHOT_MADE"
	var fields := {
		"semantic_endpoint": "SHOT_RESOLVED",
		"terminal_attempt_observed": true,
		"basketball_success": bool(outcome.get("made", made))
			if not bool(outcome.get("fouled", false)) else null,
		"creation_source": String(outcome.get("creation_source", "")),
	}
	_record_semantic_event(receipt_id, event, "SHOT_RESOLVED", fields, {
		"shot_id": context.get("shot_id", ""),
		"shot_outcome": "MADE" if made else "MISSED",
		"score_delta": outcome.get("score_delta"),
		"creation_source": outcome.get("creation_source", ""),
	})
	_semantic_receipt_by_shot_id.erase(String(context.get("shot_id", "")))


func _observe_semantic_turnover(receipt_id: String, event: Dictionary) -> void:
	var receipt := execution_receipts.get_receipt(receipt_id)
	var read_class := String(receipt.get("decision_reference", {}).get("selected_read_class", ""))
	var semantic: Dictionary = receipt.get("semantic_result", {})
	var matched := read_class == "ATTACK" \
		and String(semantic.get("semantic_endpoint", "")) == "DRIVE_STARTED"
	var fields := {
		"semantic_status": "MATCHED" if matched else "MISMATCHED",
		"semantic_endpoint": "TURNOVER_CREATED",
		"semantic_class_observed": "TERMINAL_POSSESSION",
		"semantic_match": matched,
		"execution_matched": matched,
		"basketball_success": false,
		"possession_ended": true,
		"possession_survived": false,
		"continuation_observed": false,
	}
	if not matched:
		fields["semantic_failure_reason"] = "TURNOVER_BEFORE_EXPECTED_ENDPOINT"
	_record_semantic_event(receipt_id, event, "TURNOVER_CREATED", fields)


func _close_semantic_observation(receipt_id: String, reason: String) -> void:
	var close_error := execution_receipts.close_observation(receipt_id, tick_index, reason)
	if not close_error.is_empty():
		push_error("Semantic observation window could not close: " + close_error)
		return
	if not semantic_observation_enabled:
		return
	var receipt := execution_receipts.get_receipt(receipt_id)
	var semantic: Dictionary = receipt.get("semantic_result", {})
	if String(receipt.get("decision_reference", {}).get("selected_read_class", "")) != "ATTACK" \
	or String(semantic.get("semantic_endpoint", "")) != "DRIVE_STARTED" \
	or bool(semantic.get("terminal_attempt_observed", false)) \
	or bool(semantic.get("possession_ended", false)):
		return
	var close_event := {
		"kind": "OBSERVATION_WINDOW_CLOSED",
		"sequence": _event_sequence,
		"tick": tick_index,
		"possession_id": String(receipt.get("identity", {}).get(
			"possession_id", {}
		).get("value", "")),
		"action_id": String(receipt.get("identity", {}).get(
			"action_id", {}
		).get("value", "")),
		"context": {"reason": reason},
	}
	_record_semantic_event(receipt_id, close_event, "STALLED", {
		"semantic_status": "UNRESOLVED",
		"semantic_endpoint": "STALLED",
		"semantic_class_observed": "ATTACK",
		"semantic_match": null,
		"execution_matched": true,
		"continuation_observed": false,
		"new_decision_boundary_observed": false,
		"semantic_failure_reason": "",
	})


func _observe_semantic_parent_branch(
	parent_receipt_id: String, child_receipt_id: String, event: Dictionary
) -> void:
	var child_id := child_receipt_id
	var parent_id := parent_receipt_id
	var depth := 0
	while not parent_id.is_empty() and depth < 16:
		var parent := execution_receipts.get_receipt(parent_id)
		var child := execution_receipts.get_receipt(child_id)
		if parent.is_empty() or child.is_empty():
			return
		var parent_possession := String(
			parent.get("identity", {}).get("possession_id", {}).get("value", "")
		)
		var child_possession := String(
			child.get("identity", {}).get("possession_id", {}).get("value", "")
		)
		if parent_possession != child_possession or parent_possession.is_empty():
			return
		var parent_semantic: Dictionary = parent.get("semantic_result", {})
		var parent_class := String(parent.get("decision_reference", {}).get("selected_read_class", ""))
		var parent_read := String(parent.get("decision_reference", {}).get("selected_read", ""))
		var child_class := String(child.get("decision_reference", {}).get("selected_read_class", ""))
		var endpoint := String(parent_semantic.get("semantic_endpoint", ""))
		var fields := {}
		var branch: Dictionary = parent_semantic.get("branch", {}).duplicate(true) \
			if parent_semantic.get("branch", {}) is Dictionary else {}
		branch.merge({
			"parent_decision_id": parent.get("decision_reference", {}).get("decision_id", ""),
			"parent_receipt_id": parent_id,
			"child_decision_id": child.get("decision_reference", {}).get("decision_id", ""),
			"child_receipt_id": child_id,
			"branch_tick": event.get("tick"),
			"branch_reason": "Same-possession child decision boundary observed.",
			"action_number": child.get("identity", {}).get("action_number", {}).get("value"),
			"possession_id": child_possession,
			"parent_creation_source": parent_semantic.get("creation_source", ""),
			"child_creation_source": child.get("decision_reference", {}).get(
				"decision_context", {}
			).get("creation_source", ""),
		}, true)
		if not bool(parent_semantic.get("terminal_attempt_observed", false)) \
		and not bool(parent_semantic.get("possession_ended", false)):
			if parent_class == "TRANSFER" and endpoint == "PASS_CAUGHT":
				fields = {
					"semantic_status": "MATCHED",
					"semantic_endpoint": "RECEIVER_DECISION",
					"semantic_class_observed": "TRANSFER",
					"semantic_match": true,
					"execution_matched": true,
					"continuation_observed": true,
					"new_decision_boundary_observed": true,
					"possession_survived": true,
					"semantic_failure_reason": "",
				}
			elif parent_class == "RESET" and endpoint == "SECONDARY_ACTION_STARTED":
				fields = {
					"semantic_status": "MATCHED",
					"semantic_endpoint": "NEW_DECISION_BOUNDARY",
					"semantic_class_observed": "RESET",
					"semantic_match": true,
					"execution_matched": true,
					"continuation_observed": true,
					"new_decision_boundary_observed": true,
					"possession_survived": true,
					"semantic_failure_reason": "",
				}
			elif parent_class == "RESET" and endpoint == "POSSESSION_RESET":
				var parent_action_id := String(
					parent.get("identity", {}).get("action_id", {}).get("value", "")
				)
				var child_action_id := String(
					child.get("identity", {}).get("action_id", {}).get("value", "")
				)
				if parent_read == "START_SECONDARY_ACTION" and parent_action_id == child_action_id:
					fields = {
						"semantic_status": "UNPROVEN",
						"semantic_endpoint": "NEW_DECISION_BOUNDARY",
						"semantic_class_observed": "RESET",
						"semantic_match": null,
						"execution_matched": false,
						"continuation_observed": true,
						"new_decision_boundary_observed": true,
						"possession_survived": true,
						"semantic_failure_reason": "SECONDARY_ACTION_NOT_STARTED",
					}
				else:
					fields = {
						"semantic_status": "MATCHED",
						"semantic_endpoint": "NEW_DECISION_BOUNDARY",
						"semantic_class_observed": "RESET",
						"semantic_match": true,
						"execution_matched": true,
						"continuation_observed": true,
						"new_decision_boundary_observed": true,
						"possession_survived": true,
						"semantic_failure_reason": "",
					}
			elif parent_class == "ATTACK" and endpoint == "TRANSFER_CREATED" \
			and child_class == "TRANSFER" \
			and bool(child.get("semantic_result", {}).get("continuation_observed", false)):
				fields = {
					"semantic_status": "MATCHED",
					"semantic_class_observed": "TRANSFER",
					"semantic_match": true,
					"execution_matched": true,
					"continuation_observed": true,
					"new_decision_boundary_observed": true,
					"possession_survived": true,
					"semantic_failure_reason": "",
				}
			elif parent_class == "ATTACK" and endpoint == "DRIVE_STARTED" \
			and child_class == "TRANSFER":
				fields = {
					"semantic_status": "UNRESOLVED",
					"semantic_endpoint": "TRANSFER_CREATED",
					"semantic_class_observed": "TRANSFER",
					"semantic_match": null,
					"branch": branch,
				}
			elif parent_class == "ATTACK" and endpoint == "DRIVE_STARTED" \
			and child_class == "RESET":
				fields = {
					"semantic_status": "UNRESOLVED",
					"semantic_endpoint": "RESET_CREATED",
					"semantic_class_observed": "RESET",
					"semantic_match": null,
					"branch": branch,
				}
			elif parent_class == "ATTACK" and endpoint == "RESET_CREATED" \
			and child_class == "RESET" \
			and bool(child.get("semantic_result", {}).get("continuation_observed", false)):
				fields = {
					"semantic_status": "MATCHED",
					"semantic_class_observed": "RESET",
					"semantic_match": true,
					"execution_matched": true,
					"continuation_observed": true,
					"new_decision_boundary_observed": true,
					"possession_survived": true,
					"semantic_failure_reason": "",
				}
		if not fields.is_empty():
			fields["branch"] = branch
			_record_semantic_event(parent_id, event, "CHILD_DECISION_BOUNDARY", fields, {
				"child_receipt_id": child_id,
				"child_decision_id": child.get("decision_reference", {}).get("decision_id", ""),
			})
		child_id = parent_id
		parent_id = String(_semantic_parent_receipt_by_receipt_id.get(child_id, ""))
		depth += 1


func _record_semantic_parent_transfer_branch(
	parent_receipt_id: String, child_receipt_id: String, event: Dictionary
) -> void:
	var child := execution_receipts.get_receipt(child_receipt_id)
	var current_parent_id := parent_receipt_id
	var depth := 0
	while not current_parent_id.is_empty() and depth < 16:
		var parent := execution_receipts.get_receipt(current_parent_id)
		if parent.is_empty() or child.is_empty():
			return
		var parent_class := String(parent.get("decision_reference", {}).get("selected_read_class", ""))
		var parent_semantic: Dictionary = parent.get("semantic_result", {})
		var endpoint := String(parent_semantic.get("semantic_endpoint", ""))
		if parent_class == "ATTACK" and endpoint in ["DRIVE_STARTED", "TRANSFER_CREATED"]:
			var branch: Dictionary = parent_semantic.get("branch", {}).duplicate(true) \
				if parent_semantic.get("branch", {}) is Dictionary else {}
			branch.merge({
				"parent_decision_id": parent.get("decision_reference", {}).get("decision_id", ""),
				"parent_receipt_id": current_parent_id,
				"child_decision_id": child.get("decision_reference", {}).get("decision_id", ""),
				"child_receipt_id": child_receipt_id,
				"branch_tick": event.get("tick"),
				"branch_reason": "Attack branch selected a live transfer.",
				"creation_source": event.get("creation_source", ""),
				"action_number": event.get("action_number"),
				"possession_id": event.get("possession_id", ""),
				"pass_id": event.get("context", {}).get("pass_id", ""),
				"intended_receiver_id": event.get("context", {}).get("intended_receiver_id", ""),
			}, true)
			_record_semantic_event(current_parent_id, event, "TRANSFER_CREATED", {
				"semantic_status": "UNRESOLVED",
				"semantic_endpoint": "TRANSFER_CREATED",
				"semantic_class_observed": "TRANSFER",
				"semantic_match": null,
				"branch": branch,
			}, {
				"child_receipt_id": child_receipt_id,
				"pass_id": event.get("context", {}).get("pass_id", ""),
			})
		child = parent
		current_parent_id = String(_semantic_parent_receipt_by_receipt_id.get(
			String(child.get("receipt_id", "")), ""
		))
		depth += 1


func _propagate_semantic_transfer_catch(receipt_id: String, event: Dictionary) -> void:
	var child_id := receipt_id
	var parent_id := String(_semantic_parent_receipt_by_receipt_id.get(child_id, ""))
	var depth := 0
	while not parent_id.is_empty() and depth < 16:
		var parent := execution_receipts.get_receipt(parent_id)
		if parent.is_empty():
			return
		var parent_class := String(parent.get("decision_reference", {}).get("selected_read_class", ""))
		var endpoint := String(parent.get("semantic_result", {}).get("semantic_endpoint", ""))
		if parent_class == "ATTACK" and endpoint == "TRANSFER_CREATED":
			_record_semantic_event(parent_id, event, "TRANSFER_CAUGHT", {
				"semantic_status": "MATCHED",
				"semantic_endpoint": "TRANSFER_CREATED",
				"semantic_class_observed": "TRANSFER",
				"semantic_match": true,
				"execution_matched": true,
				"possession_survived": true,
				"semantic_failure_reason": "",
			}, {"child_receipt_id": child_id})
		child_id = parent_id
		parent_id = String(_semantic_parent_receipt_by_receipt_id.get(child_id, ""))
		depth += 1


func _propagate_semantic_shot_branch(
	receipt_id: String, event: Dictionary, endpoint: String, creation_source: String
) -> void:
	var child_id := receipt_id
	var parent_id := String(_semantic_parent_receipt_by_receipt_id.get(child_id, ""))
	var depth := 0
	while not parent_id.is_empty() and depth < 16:
		var parent := execution_receipts.get_receipt(parent_id)
		if parent.is_empty():
			return
		var child_receipt := execution_receipts.get_receipt(child_id)
		var child_semantic: Dictionary = child_receipt.get("semantic_result", {})
		var parent_class := String(parent.get("decision_reference", {}).get("selected_read_class", ""))
		if parent_class in ["ATTACK", "TRANSFER", "RESET"]:
			var parent_semantic: Dictionary = parent.get("semantic_result", {})
			var parent_branch: Dictionary = parent_semantic.get("branch", {}).duplicate(true) \
				if parent_semantic.get("branch", {}) is Dictionary else {}
			parent_branch.merge({
				"parent_decision_id": parent.get("decision_reference", {}).get("decision_id", ""),
				"parent_receipt_id": parent_id,
				"child_decision_id": child_receipt.get("decision_reference", {}).get("decision_id", ""),
				"child_receipt_id": child_id,
				"branch_tick": event.get("tick"),
				"branch_reason": "Downstream shot release with explicit receipt ancestry.",
				"creation_source": creation_source,
				"action_number": event.get("action_number"),
				"possession_id": event.get("possession_id", ""),
				"shot_id": event.get("context", {}).get("shot_id", ""),
			}, true)
			_record_semantic_event(parent_id, event, endpoint, {
				"semantic_status": "MATCHED",
				"semantic_endpoint": endpoint,
				"semantic_class_observed": "TERMINAL_ATTEMPT",
				"semantic_match": true,
				"execution_matched": true,
				"terminal_attempt_observed": true,
				"shot_origin_decision_id": child_receipt.get("decision_reference", {}).get("decision_id", ""),
				"shot_parent_read": String(
					parent.get("decision_reference", {}).get("selected_read", "")
				),
				"shot_action_number": event.get("action_number", telemetry_action_number),
				"shot_after_transfer": parent_class == "TRANSFER"
					or bool(child_semantic.get("shot_after_transfer", false)),
				"shot_after_attack": parent_class == "ATTACK"
					or bool(child_semantic.get("shot_after_attack", false)),
				"shot_after_reset": parent_class == "RESET"
					or bool(child_semantic.get("shot_after_reset", false)),
				"creation_source": creation_source,
				"parent_creation_source": String(parent_semantic.get("creation_source", "")),
				"branch": parent_branch,
			}, {"child_receipt_id": child_id, "shot_id": event.get("context", {}).get("shot_id", "")})
		child_id = parent_id
		parent_id = String(_semantic_parent_receipt_by_receipt_id.get(child_id, ""))
		depth += 1


func _record_semantic_event(
	receipt_id: String, source_event: Dictionary, semantic_event_type: String,
	result_fields: Dictionary = {}, extra_evidence: Dictionary = {},
	derive_event_id_for_link: bool = false
) -> void:
	if not semantic_observation_enabled or receipt_id.is_empty():
		return
	var receipt := execution_receipts.get_receipt(receipt_id)
	if receipt.is_empty():
		return
	var context: Dictionary = source_event.get("context", {}).duplicate(true) \
		if source_event.get("context", {}) is Dictionary else {}
	var identity: Dictionary = receipt.get("identity", {})
	var action_id := String(source_event.get(
		"action_id", identity.get("action_id", {}).get("value", "")
	))
	var event_sequence = source_event.get(
		"sequence", source_event.get("source_event_id", _event_sequence)
	)
	var linked_child_event := derive_event_id_for_link \
		or not String(extra_evidence.get("child_receipt_id", "")).is_empty()
	var semantic_source_event_id = event_sequence
	var source_event_provenance := (
		"OBSERVED" if String(source_event.get("kind", "")) == "DECISION" else "AUTHORITATIVE"
	)
	if linked_child_event:
		semantic_source_event_id = "semantic-link:%s:%s:%s" % [
			receipt_id, semantic_event_type, str(event_sequence),
		]
		source_event_provenance = "DERIVED"
	var creation_source := String(source_event.get("creation_source", ""))
	if creation_source.is_empty():
		creation_source = String(context.get(
			"proposal_creation_source", context.get("creation_source", "")
		))
	var evidence := {
		"game_event_kind": source_event.get("kind", semantic_event_type),
		"detail": source_event.get("detail", ""),
		"event_context": context,
		"selected_read": receipt.get("decision_reference", {}).get("selected_read", ""),
		"selected_read_class": receipt.get("decision_reference", {}).get("selected_read_class", ""),
		"action_phase": String(
			team_controllers.get(possession_team_code).active_team_action.phase
		) if team_controllers.get(possession_team_code) != null \
			and team_controllers.get(possession_team_code).active_team_action != null else "",
		"ball_owner_id": ball.owner_id,
		"ball_state": ball.state,
		"game_seed": context.get("game_seed", real_time_seed),
		"authoritative_source_event_id": event_sequence,
	}
	evidence.merge(extra_evidence, true)
	var observation := {
		"event_type": semantic_event_type,
		"source_system": "RealTimeCourtWorld",
		"source_event_id": semantic_source_event_id,
		"authoritative_source_event_id": event_sequence,
		"source_event_id_provenance": source_event_provenance,
		"ordering_marker": source_event.get("sequence", event_sequence),
		"tick": source_event.get("tick", tick_index),
		"actor_id": extra_evidence.get("actor_id", source_event.get("actor_id", "")),
		"target_id": extra_evidence.get("target_id", context.get(
			"intended_receiver_id", context.get("receiver_id", "")
		)),
		"pass_id": extra_evidence.get("pass_id", context.get("pass_id", "")),
		"shot_id": extra_evidence.get("shot_id", context.get("shot_id", "")),
		"possession_id": source_event.get("possession_id", possession_id),
		"action_id": action_id,
		"action_number": source_event.get("action_number", telemetry_action_number),
		"creation_source": creation_source,
		"provenance": source_event_provenance,
		"evidence": evidence,
	}
	observation.merge(result_fields, true)
	var error := execution_receipts.record_semantic_observation(receipt_id, observation)
	if not error.is_empty() and error != "DUPLICATE":
		push_error("Semantic receipt observation was rejected: %s (%s)" % [receipt_id, error])


func _active_receipt_action_id() -> String:
	var offense = team_controllers.get(possession_team_code)
	var action = offense.active_team_action if offense != null else null
	return String(action.action_id) if action != null else ""


func _check_ball_invariant() -> void:
	var issues = validate_invariants()
	if not issues.is_empty():
		_fail_invariant(issues[0])


func _fail_invariant(message: String) -> void:
	if invariant_failure.is_empty():
		invariant_failure = message
		var shot_trace = {
			"tick": tick_index,
			"world_phase": world_phase,
			"ball_state": ball.state,
			"ball_owner": ball.owner_id,
			"shot_source": ball.shot_source_id,
			"pending_shot": _pending_shot.duplicate(true),
			"possession_team": possession_team_code,
			"period_end_shot": period_end_shot_in_flight,
		}
		if game_authority != null and game_authority.game != null:
			var game = game_authority.game
			shot_trace["game_flow"] = game.flow
			shot_trace["period"] = game.period_index
			shot_trace["game_clock"] = game.game_clock_seconds
			shot_trace["shot_clock"] = game.shot_clock_seconds
			shot_trace["game_possession"] = game.possession_team_code
		print("SHOT_LIFECYCLE_FAIL=" + JSON.stringify(shot_trace))
		push_error("Real-time court invariant failed: " + message)
		set_simulation_enabled(false)


func _opponent_team_code(team_code: String) -> String:
	if team_code == home_team_code:
		return away_team_code
	if team_code == away_team_code:
		return home_team_code
	return ""


func _roster_team_code(roster) -> String:
	return String(roster.pfa_team_code) if not String(roster.pfa_team_code).is_empty() \
		else String(roster.owner_team_code)


func _starters_by_slot(roster, team_code: String) -> Dictionary:
	var result: Dictionary = {}
	for entry in roster.entries:
		if entry == null or not entry.is_starter:
			continue
		var slot = String(entry.assigned_slot)
		if not SLOT_ORDER.has(slot):
			configuration_issues.append("%s has a starter with invalid slot %s." % [team_code, slot])
			continue
		if result.has(slot):
			configuration_issues.append("%s has duplicate starters for slot %s." % [team_code, slot])
			continue
		result[slot] = entry
	for slot in SLOT_ORDER:
		if not result.has(slot):
			configuration_issues.append("%s is missing its %s starter." % [team_code, slot])
	return result
