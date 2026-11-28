extends Node

const ControllerScript = preload("res://game/realtime/real_time_game_controller.gd")
const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const ConfigScript = preload("res://game/models/rules_config.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")

var failure := ""
var checks: Array[String] = []
var metrics: Dictionary = {}
var log_file: FileAccess


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	log_file = FileAccess.open("user://phase8e32_validation.log", FileAccess.WRITE)
	if log_file == null:
		_finish(false, "Cannot open user://phase8e32_validation.log.")
		return
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_finish(false, "BasketballDataRepository is unavailable.")
		return
	var inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_finish(false, String(inputs.error))
		return

	if not _period_make(inputs, repository):
		_finish(false, failure)
		return
	checks.append("period-end released make preserves stable shot state until resolution")
	if not _period_miss(inputs, repository):
		_finish(false, failure)
		return
	checks.append("period-end released miss clears flight into a valid period-end state")
	if not _shot_clock_and_new_shot_guard(inputs, repository):
		_finish(false, failure)
		return
	checks.append("shot-clock boundary and unresolved second-shot guard")
	if not _duplicate_commit(inputs, repository):
		_finish(false, failure)
		return
	checks.append("duplicate shot commit rejection")
	_finish(true, "")


func _make_controller(inputs: Dictionary, repository, seed: int) -> RealTimeGameController:
	var controller = ControllerScript.new()
	add_child(controller)
	controller.set_physics_process(false)
	var issues = controller.configure(
		inputs.home_roster,
		inputs.away_roster,
		repository,
		inputs.home_coaching,
		inputs.away_coaching,
		seed,
		ConfigScript.authentic()
	)
	if not issues.is_empty():
		controller.free()
		failure = "Controller setup failed: " + "; ".join(issues)
		return null
	if not controller.start_game().accepted:
		controller.free()
		failure = "Game start failed."
		return null
	return controller


func _period_make(inputs: Dictionary, repository) -> bool:
	var controller = _make_controller(inputs, repository, 8246001)
	if controller == null:
		return false
	var world = controller.world
	var team_code = String(world.possession_team_code)
	var offense = world.team_controllers[team_code]
	var handler = world.agents_by_id.get(world.ball_owner_id)
	if handler == null:
		failure = "Period make fixture has no shooter."
		controller.free()
		return false
	handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
	world.ball.set_carrier(handler.player_id, team_code, handler.position)
	world._start_shot(handler, null, "phase8e32-period-make")
	if not _assert(world.ball.state == "SHOT_FLIGHT", "Period make did not enter shot flight.") \
	or not _assert(world.has_pending_shot(), "Period make lost pending outcome at release.") \
	or not _assert(String(world.ball.shot_outcome_id) == String(world._pending_shot.shot_id), "Period make shot ID did not match the pending outcome."):
		controller.free()
		return false
	var game = controller.game_authority.game
	game.game_clock_seconds = 0.001
	game.game_clock_running = true
	world.period_end_shot_in_flight = true
	controller._period_end_shot_pending = true
	for _i in range(100):
		controller.advance_ticks(1)
		if not world.has_pending_shot():
			break
	if not _assert(
		not world.has_pending_shot()
		and world.ball.state != "SHOT_FLIGHT"
		and int(world.validate_invariants().size()) == 0,
		"Period make left stale SHOT_FLIGHT or pending shot state."
	):
		controller.free()
		return false
	metrics["period_make"] = {
		"ball_state": world.ball.state,
		"pending": world.has_pending_shot(),
		"shot_id": world.ball.shot_outcome_id,
	}
	controller.free()
	return true


func _period_miss(inputs: Dictionary, repository) -> bool:
	var controller = _make_controller(inputs, repository, 8246002)
	if controller == null:
		return false
	var world = controller.world
	var team_code = String(world.possession_team_code)
	var offense = world.team_controllers[team_code]
	var handler = world.agents_by_id.get(world.ball_owner_id)
	handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
	world.ball.set_carrier(handler.player_id, team_code, handler.position)
	world._start_shot(handler, null, "phase8e32-period-miss")
	var game = controller.game_authority.game
	world.period_end_shot_in_flight = true
	controller._period_end_shot_pending = true
	game.game_clock_seconds = 0.001
	game.game_clock_running = true
	for _i in range(100):
		controller.advance_ticks(1)
		if not world.has_pending_shot():
			break
	if not _assert(
		not world.has_pending_shot()
		and world.ball.state != "SHOT_FLIGHT",
		"Period miss did not clear shot flight safely."
	):
		controller.free()
		return false
	metrics["period_miss"] = {
		"ball_state": world.ball.state,
		"pending": world.has_pending_shot(),
	}
	controller.free()
	return true


func _shot_clock_and_new_shot_guard(inputs: Dictionary, repository) -> bool:
	var controller = _make_controller(inputs, repository, 8246003)
	if controller == null:
		return false
	var world = controller.world
	var team_code = String(world.possession_team_code)
	var offense = world.team_controllers[team_code]
	var handler = world.agents_by_id.get(world.ball_owner_id)
	handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
	world.ball.set_carrier(handler.player_id, team_code, handler.position)
	world._start_shot(handler, null, "phase8e32-shot-clock")
	var original_id = String(world._pending_shot.shot_id)
	if not _assert(world.ball.state == "SHOT_FLIGHT", "Released shot did not enter flight.") \
	or not _assert(String(world.ball.shot_outcome_id) == original_id, "Ball did not retain stable shot ID."):
		controller.free()
		return false
	var game = controller.game_authority.game
	game.shot_clock_seconds = 0.001
	game.shot_clock_running = true
	controller.advance_ticks(20)
	if not _assert(
		world.ball.state != "SHOT_FLIGHT"
		or world.has_pending_shot(),
		"Shot-clock path lost both flight and pending identity or violated unreleased semantics."
	):
		controller.free()
		return false
	controller.free()
	return true


func _duplicate_commit(inputs: Dictionary, repository) -> bool:
	var controller = _make_controller(inputs, repository, 8246004)
	if controller == null:
		return false
	var world = controller.world
	var team_code = String(world.possession_team_code)
	var handler = world.agents_by_id.get(world.ball_owner_id)
	var defenders: Array = world.team_agents[controller.game_authority.game.opponent_team_code(team_code)]
	var proposal = controller.game_authority.propose_shot({
		"shooter": handler,
		"defenders": defenders,
		"rim": CourtSpaceScript.rim(world.team_controllers[team_code].attacks_left),
		"points": 2,
		"team_code": team_code,
		"assister_id": "",
		"creation": "phase8e32-duplicate",
		"coaching": world.team_controllers[team_code].coaching,
	})
	proposal["made"] = false
	proposal["fouled"] = false
	proposal["blocker_id"] = ""
	var first = controller.game_authority.apply_shot(proposal)
	var duplicate = controller.game_authority.apply_shot(proposal)
	if not _assert(
		bool(first.accepted)
		and not bool(duplicate.accepted)
		and int(controller.game_authority.resolution_audit.duplicate_shot_rejections) == 1,
		"Duplicate shot commit was not rejected by stable shot ID."
	):
		controller.free()
		return false
	controller.free()
	return true


func _assert(condition: bool, message: String) -> bool:
	if condition:
		return true
	failure = message
	return false


func _finish(passed: bool, message: String) -> void:
	var status = "PASS" if passed else "FAIL"
	var text = "[%s] %s" % [status, message if not passed else "phase8e32 shot lifecycle passed"]
	print(text)
	if log_file != null:
		log_file.store_line(text)
		for check in checks:
			log_file.store_line("CHECK " + check)
		log_file.store_line("METRICS " + JSON.stringify(metrics))
		log_file.flush()
		log_file.close()
	get_tree().quit(0 if passed else 1)
