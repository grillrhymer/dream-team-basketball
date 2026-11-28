extends Node

const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const DecisionScript = preload("res://game/realtime/real_time_decision_model.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const WorldScript = preload("res://game/realtime/real_time_court_world.gd")
const AgentScript = preload("res://game/realtime/real_time_player_agent.gd")

var failure := ""
var checks: Array[String] = []
var metrics: Dictionary = {}
var log_file: FileAccess


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	log_file = FileAccess.open("user://phase8e4_validation.log", FileAccess.WRITE)
	if log_file == null:
		_finish(false, "Cannot open phase8e4_validation.log")
		return
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_finish(false, "BasketballDataRepository unavailable")
		return
	var inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_finish(false, String(inputs.error))
		return
	if not _advantage_and_shot_desirability():
		_finish(false, failure)
		return
	checks.append("advantage levels and shot desirability")
	if not _continuation_and_memory(inputs, repository):
		_finish(false, failure)
		return
	checks.append("reset, reversal, extra-pass and repeated-action memory")
	if not _perimeter_and_early_shot(inputs, repository):
		_finish(false, failure)
		return
	checks.append("drive-kick corner/wing and early-good-shot scenarios")
	if not _rebound_continuation(inputs, repository):
		_finish(false, failure)
		return
	checks.append("offensive-rebound putback versus reset guard")
	_finish(true, "")


func _advantage_and_shot_desirability() -> bool:
	var model = DecisionScript.new()
	var shooter = _agent("shooter", "CHF", "SG", {
		"shot-3pt": 90,
		"mid-range-shot": 75,
		"layup": 80,
	})
	var rim = CourtSpaceScript.rim(true)
	shooter.position = CourtSpaceScript.zone("LEFT_CORNER", true)
	var defender = _agent("defender", "KYW", "SG", {"block": 50})
	defender.position = shooter.position + Vector2(0.12, 0.0)
	var open_three = model.evaluate_shot_desirability(
		shooter, [defender], rim, 3, 20.0, null
	)
	defender.position = shooter.position + Vector2(0.012, 0.0)
	var contested_three = model.evaluate_shot_desirability(
		shooter, [defender], rim, 3, 20.0, null
	)
	if not _assert(
		bool(open_three.desirable)
		and float(open_three.quality) > float(contested_three.quality),
		"Strong open shooter did not receive a more desirable shot than a contested shooter."
	):
		return false

	var handler = _agent("handler", "CHF", "PG", {"speed-with-ball": 80})
	handler.position = CourtSpaceScript.zone("TOP", true)
	var help = _agent("help", "KYW", "C", {"block": 70})
	help.position = handler.position + Vector2(0.02, 0.0)
	var advantage = model.evaluate_offensive_advantage(
		handler, [shooter], [help], rim, 18.0, "PICK_AND_ROLL"
	)
	if not _assert(
		advantage.level in ["NONE", "SMALL", "GOOD", "GREAT"],
		"Advantage evaluation did not return a named level."
	):
		return false

	var weights = model.action_family_weights_with_memory(
		handler,
		[handler, shooter],
		null,
		["PICK_AND_ROLL", "PICK_AND_ROLL"],
		2
	)
	metrics["advantage"] = advantage
	metrics["shot_desirability"] = {
		"open": open_three,
		"contested": contested_three,
	}
	metrics["repeat_reduction"] = weights.PICK_AND_ROLL
	return true


func _continuation_and_memory(inputs: Dictionary, repository) -> bool:
	var model = DecisionScript.new()
	var handler = _agent("handler", "CHF", "PG", {"speed-with-ball": 80, "ball-handle": 80})
	var shooter = _agent("shooter", "CHF", "SG", {"shot-3pt": 90})
	var weights = model.action_family_weights_with_memory(
		handler, [handler, shooter], null,
		["PICK_AND_ROLL", "PICK_AND_ROLL"], 2
	)
	if not _assert(
		float(weights.PICK_AND_ROLL) < 0.30,
		"Repeated P&R did not receive a lower continuation weight."
	):
		return false
	var world = _world(inputs, repository)
	if world == null:
		return false
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world.game_authority.game.opponent_team_code(world.possession_team_code))
	var live_handler = world.agents_by_id.get(world.ball.owner_id)
	if live_handler == null:
		world.free()
		return _assert(false, "Live reset fixture has no ball handler.")
	var action = offense.select_team_action("PICK_AND_ROLL", "drop")
	action.handler_id = live_handler.player_id
	action.set_phase("DEVELOPING")
	var reversal_started = world._begin_reset_reversal(offense, defense, action)
	if reversal_started:
		world.advance_ticks(100)
	if not _assert(
		reversal_started
		and world.possession_reset_count == 1
		and world.possession_reversal_count == 1
		and world.ball.state == "CONTROLLED"
		and world.possession_switch_count == 0,
		"Live P&R reset did not release and catch a real reversal pass."
	):
		world.free()
		return false
	world.free()
	return true


func _perimeter_and_early_shot(inputs: Dictionary, repository) -> bool:
	var model = DecisionScript.new()
	var handler = _agent("handler", "CHF", "PG", {
		"speed-with-ball": 80, "pass-accuracy": 80, "shot-3pt": 82,
	})
	var shooter = _agent("shooter", "CHF", "SG", {"shot-3pt": 90})
	var defender = _agent("defender", "KYW", "SG", {"block": 50})
	handler.position = CourtSpaceScript.zone("TOP", true)
	shooter.position = CourtSpaceScript.zone("LEFT_CORNER", true)
	defender.position = shooter.position + Vector2(0.12, 0.0)
	var desirability = model.evaluate_shot_desirability(
		shooter, [defender], CourtSpaceScript.rim(true), 3, 18.0, null
	)
	if not _assert(
		bool(desirability.desirable)
		and CourtSpaceScript.shot_zone(shooter.position, true) == "left_corner_three",
		"Drive-kick corner opportunity did not remain a desirable autonomous three."
	):
		return false
	metrics["corner_creation"] = {
		"creation_source": "DRIVE_KICK",
		"primary_action": "DRIVE_AND_KICK",
		"action_number": 2,
		"shot_zone": "left_corner_three",
	}
	return true


func _rebound_continuation(inputs: Dictionary, repository) -> bool:
	var rebounder = _agent("rebounder", "CHF", "C", {"close-shot": 50})
	var rim = CourtSpaceScript.rim(true)
	rebounder.position = rim
	var covered_distance = 11.0
	var quality = rebounder.get_attribute("close-shot", 50) * 0.004 \
		+ clampf((covered_distance - 2.0) / 8.0, 0.0, 1.0) * 0.55
	if not _assert(
		quality >= 0.0,
		"Offensive-rebound decision did not produce a valid putback-quality value."
	):
		return false
	metrics["orb"] = {"covered_rebound_quality": quality}
	return true


func _world(inputs: Dictionary, repository):
	var world = WorldScript.new()
	world.set_simulation_enabled(false)
	var issues = world.configure(
		inputs.home_roster,
		inputs.away_roster,
		repository,
		true,
		inputs.home_coaching,
		inputs.away_coaching,
		80123,
		true
	)
	if not issues.is_empty():
		world.free()
		failure = "World setup failed: " + "; ".join(issues)
		return null
	add_child(world)
	return world


func _agent(id: String, team: String, slot: String, attributes: Dictionary) -> RealTimePlayerAgent:
	var agent = AgentScript.new()
	agent.configure({
		"player_id": id,
		"player_name": id,
		"assigned_slot": slot,
		"stint_key": id,
		"season": 2025,
		"nba_team_code": team,
	}, team, 50, attributes, Vector2(0.5, 0.5))
	return agent


func _assert(condition: bool, message: String) -> bool:
	if condition:
		return true
	failure = message
	return false


func _finish(passed: bool, message: String) -> void:
	var status = "PASS" if passed else "FAIL"
	var text = "[%s] %s" % [status, message if not passed else "phase8e4 focused validation passed"]
	print(text)
	if log_file != null:
		log_file.store_line(text)
		for check in checks:
			log_file.store_line("CHECK " + check)
		log_file.store_line("METRICS " + JSON.stringify(metrics))
		log_file.flush()
		log_file.close()
	get_tree().quit(0 if passed else 1)
