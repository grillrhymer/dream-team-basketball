extends Node
class_name Phase8E2Validator

const ControllerScript = preload("res://game/realtime/real_time_game_controller.gd")
const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const ConfigScript = preload("res://game/models/rules_config.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const TeamActionScript = preload("res://game/realtime/real_time_team_action.gd")
const WorldScript = preload("res://game/realtime/real_time_court_world.gd")

const BASE_SEED := 8242001
const STEP := 1.0 / 60.0
const LIVE_SAMPLE_TICKS := 6000

var failure := ""
var log_file: FileAccess
var checks: Array[String] = []
var metrics: Dictionary = {}


func _ready() -> void:
	call_deferred("_run_validation")


func _run_validation() -> void:
	log_file = FileAccess.open("user://phase8e2_validation.log", FileAccess.WRITE)
	if log_file == null:
		_finish(false, "Cannot open user://phase8e2_validation.log.")
		return
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_finish(false, "BasketballDataRepository is unavailable.")
		return
	var inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_finish(false, String(inputs.error))
		return
	if not _validate_geometry():
		_finish(false, failure)
		return
	checks.append("rim, interior, midrange, wing, corner, top, both arc boundaries, and attack directions")

	var controller = _make_controller(inputs, repository, BASE_SEED, 0.75)
	if controller == null:
		_finish(false, failure)
		return
	if not _validate_decisions_and_coaching(controller):
		controller.free()
		_finish(false, failure)
		return
	if not _validate_live_three_point(controller):
		controller.free()
		_finish(false, failure)
		return
	checks.append("open-shot selection, weak/strong perimeter ratings, action reachability, coaching, and pace")
	controller.free()

	controller = _make_controller(inputs, repository, BASE_SEED + 1, 0.75)
	if controller == null:
		_finish(false, failure)
		return
	if not _validate_outcome_guards(controller):
		controller.free()
		_finish(false, failure)
		return
	checks.append("one-shot, one-pass-risk, one-rebound, one-foul-evaluation, and event/stat commits")
	controller.free()
	if not _validate_shot_foul_evaluation_audit(inputs, repository):
		_finish(false, failure)
		return
	checks.append("eligible shot-foul evaluation audit")

	if not _validate_clock_boundaries(inputs, repository):
		_finish(false, failure)
		return
	checks.append("released shots across shot-clock and period boundaries; unreleased expiration")

	controller = _make_controller(inputs, repository, BASE_SEED + 2, 0.75)
	if controller == null:
		_finish(false, failure)
		return
	if not _validate_spacing_and_secondary_actions(controller, inputs, repository):
		controller.free()
		_finish(false, failure)
		return
	metrics["short_live_sample"] = {
		"ticks": controller.tick_index,
		"possessions": controller.world.possession_switch_count,
		"shot_attempts": int(controller.game_authority.resolution_audit.shot_commits),
		"three_point_attempts": int(
			controller.game_authority.box_score.team_totals(
				controller.game_authority.game.home.team_code
			).three_attempted
		) + int(
			controller.game_authority.box_score.team_totals(
				controller.game_authority.game.away.team_code
			).three_attempted
		),
		"resolution_audit": controller.game_authority.resolution_audit.duplicate(true),
	}
	controller.free()
	checks.append("physical half-court setup, developed action phases, and secondary action")
	_finish(true, "")


func _validate_geometry() -> bool:
	for attacks_left in [true, false]:
		var rim = CourtSpaceScript.rim(attacks_left)
		if not _assert(CourtSpaceScript.shot_value(rim, attacks_left) == 2, "Rim geometry must be a two-point shot."):
			return false
		var interior = rim + Vector2(6.0 / 94.0, 0.0)
		if not _assert(CourtSpaceScript.shot_value(interior, attacks_left) == 2, "Interior geometry must be a two-point shot."):
			return false
		var midrange = rim + Vector2(16.0 / 94.0 * (1.0 if attacks_left else -1.0), 0.0)
		if not _assert(
			CourtSpaceScript.shot_zone(midrange, attacks_left) == "midrange"
			and CourtSpaceScript.shot_value(midrange, attacks_left) == 2,
			"Midrange geometry must remain a two-point shot."
		):
			return false
		if not _assert(
			CourtSpaceScript.shot_zone(
				CourtSpaceScript.zone("LEFT_WING", attacks_left), attacks_left
			).ends_with("wing_three"),
			"Wing position was not classified as a three."
		):
			return false
		if not _assert(
			CourtSpaceScript.shot_zone(
				CourtSpaceScript.zone("LEFT_CORNER", attacks_left), attacks_left
			).ends_with("corner_three"),
			"Corner position was not classified as a corner three."
		):
			return false
		if not _assert(
			CourtSpaceScript.shot_zone(
				CourtSpaceScript.zone("TOP", attacks_left), attacks_left
			) == "top_three",
			"Top position was not classified as a three."
		):
			return false
		var toward_center = 1.0 if attacks_left else -1.0
		var inside_arc = rim + Vector2(toward_center * 23.74 / 94.0, 0.0)
		var on_arc = rim + Vector2(toward_center * 23.75 / 94.0, 0.0)
		var outside_arc = rim + Vector2(toward_center * 23.76 / 94.0, 0.0)
		if not _assert(
			CourtSpaceScript.shot_value(inside_arc, attacks_left) == 2
			and CourtSpaceScript.shot_value(on_arc, attacks_left) == 3
			and CourtSpaceScript.shot_value(outside_arc, attacks_left) == 3,
			"Three-point arc boundary classification failed."
		):
			return false
		var below_corner_line = rim + Vector2(0.0, 21.99 / 50.0)
		var on_corner_line = rim + Vector2(0.0, 22.0 / 50.0)
		if not _assert(
			CourtSpaceScript.shot_value(below_corner_line, attacks_left) == 2
			and CourtSpaceScript.shot_value(on_corner_line, attacks_left) == 3,
			"Corner three-point line boundary classification failed."
		):
			return false
	var backcourt_left = Vector2(0.8, 0.5)
	var backcourt_right = Vector2(0.2, 0.5)
	return _assert(
		CourtSpaceScript.shot_value(backcourt_left, true) == 2
		and CourtSpaceScript.shot_value(backcourt_right, false) == 2,
		"Backcourt geometry must not be classified as a three."
	)


func _validate_decisions_and_coaching(controller) -> bool:
	var world = controller.world
	var team_code = String(world.possession_team_code)
	var offense = world.team_controllers[team_code]
	var handler = world.agents_by_id.get(world.ball.owner_id)
	if not _assert(handler != null, "Decision test has no controlled-ball handler."):
		return false
	handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
	var model = offense.decision_model
	var balanced = controller.game_authority.game.team_state(team_code).coaching.copy_state()
	balanced.set_offense("balanced")
	balanced.set_pace("normal")
	handler.attributes["shot-3pt"] = 90
	var strong = model.evaluate_handler(
		handler, [], [], CourtSpaceScript.rim(offense.attacks_left), balanced, "ISOLATION", 3
	)
	handler.attributes["shot-3pt"] = 40
	var weak = model.evaluate_handler(
		handler, [], [], CourtSpaceScript.rim(offense.attacks_left), balanced, "ISOLATION", 3
	)
	if not _assert(
		strong.selected == "SHOOT_DECISION_REQUESTED"
		and weak.selected != "SHOOT_DECISION_REQUESTED"
		and float(strong.scores.SHOOT_DECISION_REQUESTED)
			> float(weak.scores.SHOOT_DECISION_REQUESTED),
		"Open perimeter shot selection did not distinguish strong from weak shooters."
	):
		return false
	handler.attributes["shot-3pt"] = 90
	var bombs = balanced.copy_state()
	bombs.set_offense("bombs")
	var paint = balanced.copy_state()
	paint.set_offense("paint")
	var balanced_scores = model.evaluate_handler(
		handler, [], [], CourtSpaceScript.rim(offense.attacks_left), balanced, "ISOLATION", 3
	).scores
	var bombs_scores = model.evaluate_handler(
		handler, [], [], CourtSpaceScript.rim(offense.attacks_left), bombs, "ISOLATION", 3
	).scores
	var paint_scores = model.evaluate_handler(
		handler, [], [], CourtSpaceScript.rim(offense.attacks_left), paint, "ISOLATION", 3
	).scores
	if not _assert(
		float(bombs_scores.SHOOT_DECISION_REQUESTED)
			> float(balanced_scores.SHOOT_DECISION_REQUESTED)
		and float(paint_scores.DRIVE) > float(balanced_scores.DRIVE),
		"Bombs and paint coaching did not influence shot/drive utilities directionally."
	):
		return false

	var lineup: Array = world.team_agents[team_code]
	var balanced_weights = model.action_family_weights(handler, lineup, balanced)
	var fast = balanced.copy_state()
	fast.set_pace("fast")
	var slow = balanced.copy_state()
	slow.set_pace("slow")
	var bombs_weights = model.action_family_weights(handler, lineup, bombs)
	var paint_weights = model.action_family_weights(handler, lineup, paint)
	var fast_weights = model.action_family_weights(handler, lineup, fast)
	var slow_weights = model.action_family_weights(handler, lineup, slow)
	offense.coaching = fast
	var fast_movement_multiplier = world._pace_movement_multiplier(offense)
	offense.coaching = slow
	var slow_movement_multiplier = world._pace_movement_multiplier(offense)
	offense.coaching = balanced
	for family in WorldScript.CONTINUOUS_ACTIONS:
		if not _assert(float(balanced_weights.get(family, 0.0)) > 0.0, "Action family has no selection weight: " + family):
			return false
	if not _assert(
		float(bombs_weights.OFF_BALL_SCREEN) > float(balanced_weights.OFF_BALL_SCREEN)
		and float(paint_weights.POST) > float(balanced_weights.POST)
		and float(paint_weights.DRIVE) > float(balanced_weights.DRIVE),
		"Coaching styles did not change action-family weights in the expected direction."
	):
		return false
	if not _assert(
		float(fast_weights.DRIVE) > float(balanced_weights.DRIVE)
		and float(slow_weights.PICK_AND_ROLL) > float(balanced_weights.PICK_AND_ROLL)
		and is_equal_approx(fast_movement_multiplier, 1.12)
		and is_equal_approx(slow_movement_multiplier, 0.88),
		"Pace settings did not change action or movement behavior directionally."
	):
		return false
	var seen: Dictionary = {}
	offense.coaching = balanced
	for _i in range(600):
		seen[world._select_continuous_action()] = true
	for family in WorldScript.CONTINUOUS_ACTIONS:
		if not _assert(seen.has(family), "Continuous selector never selected action family: " + family):
			return false
	metrics["action_family_reachability_draws"] = 600
	metrics["action_families_selected"] = seen.keys()
	metrics["coaching_scores"] = {
		"balanced_three_shoot": balanced_scores.SHOOT_DECISION_REQUESTED,
		"bombs_three_shoot": bombs_scores.SHOOT_DECISION_REQUESTED,
		"balanced_drive": balanced_scores.DRIVE,
		"paint_drive": paint_scores.DRIVE,
	}
	return true


func _validate_live_three_point(controller) -> bool:
	var world = controller.world
	var team_code = String(world.possession_team_code)
	var offense = world.team_controllers[team_code]
	var shooter = world.agents_by_id.get(world.ball.owner_id)
	if not _assert(shooter != null, "Three-point test has no controlled-ball shooter."):
		return false
	shooter.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
	shooter.attributes["shot-3pt"] = 90
	world.ball.set_carrier(shooter.player_id, team_code, shooter.position)
	for defender in world.team_agents[controller.game_authority.game.opponent_team_code(team_code)]:
		defender.position = Vector2(0.5, 0.5)
	var action = offense.select_team_action("OFF_BALL_SCREEN", "drop")
	if not _assert(action != null, "Three-point decision test could not create an offensive action."):
		return false
	action.handler_id = shooter.player_id
	action.set_phase("DEVELOPING")
	world._resolve_ball_handler_decision(
		offense,
		world.team_controllers[
			controller.game_authority.game.opponent_team_code(team_code)
		],
		action
	)
	if not _assert(
		world.has_pending_shot()
		and int(world._pending_shot.get("points", 0)) == 3
		and String(world._pending_shot.get("shot_zone", "")).ends_with("_three"),
		"Live shot creation did not preserve the three-point zone/value."
	):
		return false
	for _i in range(100):
		if not world.has_pending_shot():
			break
		controller.advance_ticks(1)
	var totals = controller.game_authority.box_score.team_totals(team_code)
	if not _assert(
		not world.has_pending_shot()
		and int(totals.three_attempted) == 1
		and int(controller.game_authority.resolution_audit.shot_commits) == 1,
		"Live three-point release did not commit exactly one three-point attempt."
	):
		return false
	metrics["live_three_point_attempt"] = {
		"attempted": int(totals.three_attempted),
		"shot_zone": String(
			controller.game_authority.outcomes.back().get("shot_zone", "")
		),
	}
	return true


func _validate_outcome_guards(controller) -> bool:
	var authority = controller.game_authority
	var game = authority.game
	var world = controller.world
	var team_code = String(world.possession_team_code)
	var opponent_code = game.opponent_team_code(team_code)
	var handler = world.agents_by_id.get(world.ball.owner_id)
	var receiver = world.team_agents[team_code][1]
	var defenders: Array = world.team_agents[opponent_code]
	var draws_before = authority.random_draw_count()
	var first_pass = authority.resolve_pass(
		handler, receiver, defenders, "phase8e2:single-pass-risk"
	)
	var draws_after_first_pass = authority.random_draw_count()
	var duplicate_pass = authority.resolve_pass(
		handler, receiver, defenders, "phase8e2:single-pass-risk"
	)
	if not _assert(
		bool(first_pass.get("accepted", true))
		and not bool(duplicate_pass.get("accepted", true))
		and authority.random_draw_count() == draws_after_first_pass
		and draws_after_first_pass >= draws_before,
		"Pass risk was evaluated more than once for the same attempt."
	):
		return false

	var action = TeamActionScript.new()
	action.configure("guard:drive", "DRIVE", handler.player_id, "", "", "drop")
	action.set_phase("DEVELOPING")
	var defender = defenders[0]
	handler.position = CourtSpaceScript.rim(world.team_controllers[team_code].attacks_left)
	defender.position = handler.position + Vector2(1.0 / 94.0, 0.0)
	draws_before = authority.random_draw_count()
	if action.try_begin_outcome_evaluation():
		authority.resolve_drive_foul(
			handler, [defender], CourtSpaceScript.rim(
				world.team_controllers[team_code].attacks_left
			)
		)
	var draws_after_first_foul = authority.random_draw_count()
	if action.try_begin_outcome_evaluation():
		authority.resolve_drive_foul(
			handler, [defender], CourtSpaceScript.rim(
				world.team_controllers[team_code].attacks_left
			)
		)
	if not _assert(
		authority.random_draw_count() == draws_after_first_foul
		and int(authority.resolution_audit.drive_foul_evaluations) == 1
		and draws_after_first_foul > draws_before,
		"One action phase rolled the drive-foul outcome multiple times."
	):
		return false

	var shooter_line_before = authority.box_score.line(team_code, handler.player_id)
	var fga_before = int(shooter_line_before.get("fga", 0))
	var outcomes_before = authority.outcomes.size()
	var proposal = authority.propose_shot({
		"shooter": handler,
		"defenders": defenders,
		"rim": CourtSpaceScript.rim(world.team_controllers[team_code].attacks_left),
		"points": 2,
		"team_code": team_code,
		"assister_id": "",
		"creation": "phase8e2-guard",
		"coaching": world.team_controllers[team_code].coaching,
	})
	proposal["made"] = false
	proposal["fouled"] = false
	proposal["blocker_id"] = ""
	var shot_result = authority.apply_shot(proposal)
	var duplicate_shot = authority.apply_shot(proposal)
	var shooter_line_after = authority.box_score.line(team_code, handler.player_id)
	if not _assert(
		bool(shot_result.get("accepted", false))
		and not bool(duplicate_shot.get("accepted", true))
		and int(shooter_line_after.get("fga", 0)) == fga_before + 1
		and authority.outcomes.size() == outcomes_before + 1
		and int(authority.resolution_audit.shot_commits) == 1
		and int(authority.resolution_audit.duplicate_shot_rejections) == 1,
		"One shot proposal did not produce exactly one authoritative attempt."
	):
		return false

	var rebounder = world.team_agents[team_code][0]
	var rebound_context := {"rebound_outcome_id": "phase8e2:single-rebound"}
	var rebound_before = authority.box_score.team_totals(team_code)
	var rebound = authority.apply_rebound(
		team_code, rebounder.player_id, team_code, "phase8e2-guard", rebound_context
	)
	var duplicate_rebound = authority.apply_rebound(
		team_code, rebounder.player_id, team_code, "phase8e2-guard", rebound_context
	)
	var rebound_after = authority.box_score.team_totals(team_code)
	if not _assert(
		bool(rebound.get("accepted", false))
		and not bool(duplicate_rebound.get("accepted", true))
		and int(rebound_after.offensive_rebounds)
			== int(rebound_before.offensive_rebounds) + 1
		and int(authority.resolution_audit.rebound_commits) == 1,
		"One reboundable state produced more than one rebound commit."
	):
		return false
	metrics["outcome_guards"] = authority.resolution_audit.duplicate(true)
	return true


func _validate_shot_foul_evaluation_audit(inputs: Dictionary, repository) -> bool:
	var controller = _make_controller(inputs, repository, BASE_SEED + 20, 0.75)
	if controller == null:
		return false
	var world = controller.world
	var team_code = String(world.possession_team_code)
	var offense = world.team_controllers[team_code]
	var shooter = world.agents_by_id.get(world.ball.owner_id)
	if not _assert(shooter != null, "Shot-foul audit has no shooter."):
		controller.free()
		return false
	shooter.position = CourtSpaceScript.zone("PAINT", offense.attacks_left)
	var defender = world.team_agents[
		controller.game_authority.game.opponent_team_code(team_code)
	][0]
	defender.position = shooter.position + Vector2(1.0 / 94.0, 0.0)
	var proposal = controller.game_authority.propose_shot({
		"shooter": shooter,
		"defenders": [defender],
		"rim": CourtSpaceScript.rim(offense.attacks_left),
		"points": 2,
		"team_code": team_code,
		"assister_id": "",
		"creation": "phase8e2-shot-foul-audit",
		"coaching": offense.coaching,
	})
	var attempt: Dictionary = proposal.get("attempt", {})
	var passed = _assert(
		float(attempt.get("foul_probability", 0.0)) > 0.0
		and float(attempt.get("foul_roll", -1.0)) >= 0.0
		and int(controller.game_authority.resolution_audit.shot_foul_evaluations) == 1,
		"Eligible shot-foul roll was not captured exactly once in the audit."
	)
	if passed:
		metrics["shot_foul_evaluation"] = {
			"probability": float(attempt.foul_probability),
			"roll": float(attempt.foul_roll),
			"evaluations": int(
				controller.game_authority.resolution_audit.shot_foul_evaluations
			),
		}
	controller.free()
	return passed


func _validate_clock_boundaries(inputs: Dictionary, repository) -> bool:
	var controller = _make_controller(inputs, repository, BASE_SEED + 10, 0.75)
	if controller == null:
		return false
	var game = controller.game_authority.game
	var world = controller.world
	var offense = world.team_controllers[String(world.possession_team_code)]
	var handler = world.agents_by_id.get(world.ball.owner_id)
	handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
	world.ball.set_carrier(handler.player_id, handler.team_code, handler.position)
	world._start_shot(handler, null, "phase8e2-shot-clock-boundary")
	game.shot_clock_seconds = STEP
	game.shot_clock_running = true
	game.game_clock_seconds = 60.0
	game.game_clock_running = true
	controller.advance_ticks(1)
	if not _assert(
		game.flow == game.Flow.LIVE_BALL
		and game.shot_clock_seconds == 0.0
		and not game.shot_clock_running
		and world.has_pending_shot(),
		"A released shot did not survive shot-clock expiration."
	):
		controller.free()
		return false
	for _i in range(100):
		if not world.has_pending_shot():
			break
		controller.advance_ticks(1)
	if not _assert(
		int(controller.game_authority.resolution_audit.shot_commits) == 1
		and not _has_event(controller.game_authority.gameplay_events, "shot_clock_violation"),
		"A timely released shot did not resolve exactly once after shot-clock zero."
	):
		controller.free()
		return false
	controller.free()

	controller = _make_controller(inputs, repository, BASE_SEED + 11, 0.75)
	if controller == null:
		return false
	game = controller.game_authority.game
	world = controller.world
	offense = world.team_controllers[String(world.possession_team_code)]
	handler = world.agents_by_id.get(world.ball.owner_id)
	handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
	world.ball.set_carrier(handler.player_id, handler.team_code, handler.position)
	world._start_shot(handler, null, "phase8e2-period-boundary")
	game.game_clock_seconds = STEP
	game.game_clock_running = true
	game.shot_clock_running = false
	controller.advance_ticks(1)
	if not _assert(
		game.game_clock_seconds == 0.0
		and controller._period_end_shot_pending
		and world.has_pending_shot(),
		"Period expiration did not preserve the released shot."
	):
		controller.free()
		return false
	for _i in range(500):
		if not controller._period_end_shot_pending:
			break
		controller.advance_ticks(1)
	if not _assert(
		not controller._period_end_shot_pending
		and game.period_index == 1
		and int(controller.game_authority.resolution_audit.shot_commits) == 1,
		"Released shot did not resolve before period completion."
	):
		controller.free()
		return false
	controller.free()

	controller = _make_controller(inputs, repository, BASE_SEED + 12, 0.75)
	if controller == null:
		return false
	game = controller.game_authority.game
	game.shot_clock_seconds = STEP
	game.shot_clock_running = true
	game.game_clock_seconds = 60.0
	game.game_clock_running = true
	controller.advance_ticks(1)
	if not _assert(
		game.flow == game.Flow.THROW_IN_PENDING
		and not controller.world.has_pending_shot()
		and _has_event(controller.game_authority.gameplay_events, "shot_clock_violation"),
		"Unreleased ball did not trigger a shot-clock violation."
	):
		controller.free()
		return false
	controller.free()

	controller = _make_controller(inputs, repository, BASE_SEED + 13, 0.75)
	if controller == null:
		return false
	game = controller.game_authority.game
	game.game_clock_seconds = STEP
	game.game_clock_running = true
	game.shot_clock_running = false
	controller.advance_ticks(1)
	var passed_unreleased_period = game.period_index == 1 \
		and not controller._period_end_shot_pending \
		and int(controller.game_authority.resolution_audit.shot_commits) == 0
	controller.free()
	return _assert(
		passed_unreleased_period,
		"Unreleased shot incorrectly survived period expiration."
	)


func _validate_spacing_and_secondary_actions(
	controller,
	inputs: Dictionary,
	repository
) -> bool:
	if not _assert(controller.error.is_empty(), "Short live sample failed: " + controller.error):
		return false
	var history: Array = controller.world.event_history
	var last_halfcourt_tick := -1
	var first_action_delay := -1
	var action_started_from_spacing := false
	var event_cursor := 0
	for _i in range(LIVE_SAMPLE_TICKS):
		controller.advance_ticks(1)
		history = controller.world.event_history
		while event_cursor < history.size():
			var event: Dictionary = history[event_cursor]
			event_cursor += 1
			var kind = String(event.get("kind", ""))
			if kind == "HALF_COURT_ENTRY":
				last_halfcourt_tick = int(event.get("tick", 0))
			elif kind == "ACTION_SELECTED" and first_action_delay < 0 and last_halfcourt_tick >= 0:
				first_action_delay = int(event.get("tick", 0)) - last_halfcourt_tick
	for team_code in controller.world.team_controllers:
		for action_snapshot in controller.world.team_controllers[team_code].action_history:
			if bool(action_snapshot.get("spacing_established", false)) \
			and int(action_snapshot.get("setup_ticks", 0)) >= 48:
				action_started_from_spacing = true
	if not _assert(controller.error.is_empty(), "Short live sample failed: " + controller.error):
		return false
	if not _assert(
		first_action_delay >= 48 and action_started_from_spacing,
		"Half-court action started before the minimum spacing/setup was established."
	):
		return false
	var history_phases: Array = []
	for team_code in controller.world.team_controllers:
		for action_snapshot in controller.world.team_controllers[team_code].action_history:
			var phases: Array = action_snapshot.get("phase_history", [])
			if "SETUP" in phases and "INITIATED" in phases and "DEVELOPING" in phases:
				history_phases = phases
				break
	if not _assert(
		not history_phases.is_empty(),
		"No action physically progressed through setup and development."
	):
		return false

	var secondary_controller = _make_controller(
		inputs, repository, BASE_SEED + 3, 0.75
	)
	if not _assert(secondary_controller != null, failure):
		return false
	var world = secondary_controller.world
	var offense = world.team_controllers.get(world.possession_team_code)
	if offense == null or world.ball.state != "CONTROLLED":
		secondary_controller.free()
		return _assert(false, "Secondary-action test has no live controlled possession.")
	world.world_phase = "HALF_COURT"
	offense.enter_half_court()
	world._start_team_action("ISOLATION")
	var action = offense.active_team_action
	if not _assert(action != null, "Could not create a completed primary action for continuation test."):
		secondary_controller.free()
		return false
	action.set_phase("DECISION_POINT")
	world._finish_current_action(offense)
	var switches_before = world.possession_switch_count
	var selected_secondary := false
	for _i in range(600):
		world.advance_ticks(1)
		if world.possession_switch_count != switches_before:
			break
		if world.event_history.size() > 0:
			var latest: Dictionary = world.event_history.back()
			if String(latest.get("kind", "")) == "ACTION_SELECTED":
				selected_secondary = true
				break
	if not _assert(
		selected_secondary and world.possession_switch_count == switches_before,
		"A completed non-terminal action did not allow a secondary action in the same possession."
	):
		secondary_controller.free()
		return false
	secondary_controller.free()
	metrics["half_court_setup_ticks"] = first_action_delay
	metrics["secondary_action_selected"] = selected_secondary
	return true


func _make_controller(inputs: Dictionary, repository, seed: int, period_minutes: float):
	var controller = ControllerScript.new()
	add_child(controller)
	controller.set_physics_process(false)
	var config = ConfigScript.short_game(period_minutes)
	config.ot_minutes = period_minutes
	var issues: Array[String] = controller.configure(
		inputs.home_roster,
		inputs.away_roster,
		repository,
		inputs.home_coaching,
		inputs.away_coaching,
		seed,
		config
	)
	if not issues.is_empty():
		failure = "Controller setup failed: " + "; ".join(issues)
		controller.free()
		return null
	var started = controller.start_game()
	if not bool(started.get("accepted", false)):
		failure = "Controller start failed: " + String(started.get("error", ""))
		controller.free()
		return null
	return controller


func _has_event(events: Array, kind: String) -> bool:
	for event in events:
		if String(event.get("kind", "")) == kind:
			return true
	return false


func _assert(condition: bool, message: String) -> bool:
	if not condition:
		failure = message
	return condition


func _finish(success: bool, message: String) -> void:
	var result = {
		"status": "PASS" if success else "FAIL",
		"checks": checks,
		"metrics": metrics,
	}
	var line = "PHASE8E2 %s" % result.status
	if not message.is_empty():
		line += " " + message
	print(line)
	print("PHASE8E2_METRICS=" + JSON.stringify(result))
	if log_file != null:
		log_file.store_line(line)
		log_file.store_line("PHASE8E2_METRICS=" + JSON.stringify(result))
		log_file.close()
	get_tree().quit(0 if success else 1)
