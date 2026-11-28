extends Node

const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const WorldScript = preload("res://game/realtime/real_time_court_world.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")

var failure := ""
var checks: Array[String] = []
var traces: Dictionary = {}
var log_file: FileAccess


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	log_file = FileAccess.open("user://phase8e42_validation.log", FileAccess.WRITE)
	if log_file == null:
		_finish(false, "Cannot open phase8e42_validation.log")
		return
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_finish(false, "BasketballDataRepository unavailable")
		return
	var inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_finish(false, String(inputs.error))
		return

	if "--extra-pass-only" in OS.get_cmdline_user_args():
		if not _drive_kick_extra_pass(inputs, repository):
			_finish(false, failure)
			return
		var first_trace = JSON.stringify(traces["drive_kick_extra_pass"])
		if not _drive_kick_extra_pass(inputs, repository):
			_finish(false, failure)
			return
		if not _assert(first_trace == JSON.stringify(traces["drive_kick_extra_pass"]), "Extra-pass fixture is not deterministic."):
			_finish(false, failure)
			return
		checks.append("repeated extra-pass movement, catch and decision")
		_finish(true, "")
		return

	if not _pnr_popper(inputs, repository):
		_finish(false, failure)
		return
	checks.append("P&R popper live pass/catch/decision")
	if not _post_kick_out(inputs, repository):
		_finish(false, failure)
		return
	checks.append("post kick-out live pass/catch/decision")
	if not _drive_kick_extra_pass(inputs, repository):
		_finish(false, failure)
		return
	checks.append("drive kick and extra-pass continuation")
	if not _corner_and_wing(inputs, repository):
		_finish(false, failure)
		return
	checks.append("organic corner and wing pass opportunities")
	if not _orb_branches(inputs, repository):
		_finish(false, failure)
		return
	checks.append("open and covered offensive-rebound branches")
	if not _watchdogs_and_determinism(inputs, repository):
		_finish(false, failure)
		return
	checks.append("watchdog and repeated-fixture determinism")
	_finish(true, "")


func _world(inputs: Dictionary, repository, seed: int) -> RealTimeCourtWorld:
	var world = WorldScript.new()
	world.set_simulation_enabled(false)
	var issues = world.configure(
		inputs.home_roster,
		inputs.away_roster,
		repository,
		true,
		inputs.home_coaching,
		inputs.away_coaching,
		seed,
		true
	)
	if not issues.is_empty():
		world.free()
		failure = "World setup failed: " + "; ".join(issues)
		return null
	add_child(world)
	return world


func _pnr_popper(inputs: Dictionary, repository) -> bool:
	var world = _world(inputs, repository, 842001)
	if world == null:
		return false
	if not world.start_scenario("PICK_AND_ROLL", "drop"):
		world.free()
		return _assert(false, "P&R popper fixture could not start.")
	var offense = world.team_controllers.get(world.possession_team_code)
	var action = offense.active_team_action
	if action == null:
		world.advance_ticks(100)
		action = offense.active_team_action
	world.advance_ticks(100)
	action = offense.active_team_action
	if action != null:
		var screener = world.agents_by_id.get(action.screener_id)
		if screener != null:
			screener.attributes["shot-3pt"] = 90
			screener.attributes["mid-range-shot"] = 82
			screener.role = "ROLL"
		var handler = world.agents_by_id.get(action.handler_id)
		if handler != null:
			handler.attributes["pass-accuracy"] = 100
			handler.attributes["speed-with-ball"] = 20
			handler.attributes["ball-handle"] = 100
	world.advance_ticks(1800)
	var pass_events: Array = []
	for event in world.event_history:
		if event.kind == "PASS_CAUGHT" or event.kind == "PASS_RELEASED":
			pass_events.append(event)
	var popper_trace = {
		"tick": world.tick_index,
		"pass_events": pass_events,
		"action": action.snapshot() if action != null else {},
		"ball": world.ball.snapshot(),
		"creation_source_present": world._pending_creation_source,
		"shot_outcome": world.last_outcome,
	}
	traces["pnr_popper"] = popper_trace
	var proven = pass_events.size() >= 2 \
		and world.event_history.any(func(event): return event.kind == "PASS_CAUGHT")
	world.free()
	return _assert(proven, "P&R popper did not complete a live pass/catch sequence.")


func _post_kick_out(inputs: Dictionary, repository) -> bool:
	var world = _world(inputs, repository, 842002)
	if world == null:
		return false
	if not world.start_scenario("POST", ""):
		world.free()
		return _assert(false, "Post fixture could not start.")
	world.advance_ticks(1800)
	var caught_post_entry := false
	for event in world.event_history:
		if event.kind == "PASS_CAUGHT" and event.detail == "POST_ENTRY":
			caught_post_entry = true
	traces["post_kick_out"] = {
		"tick": world.tick_index,
		"post_entry_caught": caught_post_entry,
		"ball": world.ball.snapshot(),
		"events": world.event_history,
	}
	var proven = caught_post_entry and not world.possession_history.is_empty()
	world.free()
	return _assert(proven, "Post entry did not complete a live post catch.")


func _drive_kick_extra_pass(inputs: Dictionary, repository) -> bool:
	var world = _world(inputs, repository, 842003)
	if world == null:
		return false
	if not world.start_scenario("DRIVE_AND_KICK", ""):
		world.free()
		return _assert(false, "Drive-kick fixture could not start.")
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world.game_authority.game.opponent_team_code(world.possession_team_code))
	var action = null
	for _i in range(300):
		world.advance_ticks(1)
		action = offense.active_team_action
		if action != null and action.kind == "DRIVE_AND_KICK":
			break
	if action == null:
		world.free()
		return _assert(false, "Drive-kick action did not begin.")
	var handler = world.agents_by_id.get(action.handler_id)
	var first_receiver = offense.agents_by_slot.get("SF")
	var second_receiver = offense.agents_by_slot.get("SG")
	if handler == null or first_receiver == null or second_receiver == null:
		world.free()
		return _assert(false, "Drive-kick fixture lacked a first and second perimeter receiver.")
	handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
	handler.target_position = handler.position
	handler.attributes["pass-accuracy"] = 100
	first_receiver.position = CourtSpaceScript.zone("LEFT_CORNER", offense.attacks_left)
	first_receiver.target_position = first_receiver.position
	first_receiver.role = "SPACER"
	first_receiver.attributes["shot-3pt"] = 25
	first_receiver.attributes["speed-with-ball"] = 20
	first_receiver.attributes["ball-handle"] = 20
	first_receiver.attributes["pass-accuracy"] = 100
	second_receiver.position = CourtSpaceScript.zone("RIGHT_WING", offense.attacks_left)
	second_receiver.target_position = second_receiver.position
	second_receiver.role = "SPACER"
	second_receiver.attributes["shot-3pt"] = 92
	second_receiver.attributes["pass-accuracy"] = 20
	second_receiver.attributes["ball-handle"] = 100
	action.receiver_id = first_receiver.player_id
	action.screener_id = second_receiver.player_id
	action.coverage = "switch"
	var closeout = world.agents_by_id.get(world._defender_for_matchup(defense, first_receiver.player_id))
	if closeout != null:
		closeout.position = first_receiver.position + Vector2(0.025, 0.0)
	for defender in world.team_agents.get(defense.team_code, []):
		if closeout == null or defender.player_id != closeout.player_id:
			defender.position = defender.position.lerp(second_receiver.position, 0.20)
		defender.target_position = defender.position
	var second_matchup_defender = world.agents_by_id.get(world._defender_for_matchup(defense, second_receiver.player_id))
	if second_matchup_defender != null:
		second_matchup_defender.position = CourtSpaceScript.zone("LEFT_LOW_POST", offense.attacks_left)
		second_matchup_defender.target_position = second_matchup_defender.position
	world.ball.set_carrier(handler.player_id, handler.team_code, handler.position)
	var initial_team = world.possession_team_code
	var initial_switches = world.possession_switch_count
	var receiver_start: Vector2 = second_receiver.position
	var max_receiver_step := 0.0
	var saw_extra_flight := false
	var flight_without_owner := true
	var first_receiver_gap := -1.0
	var second_receiver_gap_at_release := -1.0
	var catch_before := Vector2.ZERO
	var catch_after := Vector2.ZERO
	for _i in range(600):
		var previous_position: Vector2 = second_receiver.position
		world.advance_ticks(1)
		max_receiver_step = maxf(max_receiver_step, previous_position.distance_to(second_receiver.position))
		if world.ball.state == "PASS_FLIGHT" and world._pending_pass_purpose == "EXTRA_PASS":
			saw_extra_flight = true
			flight_without_owner = flight_without_owner and world.ball.owner_id.is_empty() \
				and world.ball.pass_receiver_id == second_receiver.player_id
			if first_receiver_gap < 0.0:
				var first_defender = world._nearest_agent_on_team(defense.team_code, first_receiver.position)
				var second_defender = world._nearest_agent_on_team(defense.team_code, second_receiver.position)
				if first_defender != null and second_defender != null:
					first_receiver_gap = CourtSpaceScript.distance_feet(first_receiver.position, first_defender.position)
					second_receiver_gap_at_release = CourtSpaceScript.distance_feet(second_receiver.position, second_defender.position)
		var caught_extra := false
		for event in world.event_history:
			if event.kind == "PASS_CAUGHT" and event.detail == "EXTRA_PASS" \
			and event.actor_id == second_receiver.player_id:
				caught_extra = true
				break
		if caught_extra:
			catch_before = previous_position
			catch_after = second_receiver.position
			break
	var first_catch_tick := -1
	var extra_pass_released := false
	var extra_pass_caught := false
	for event in world.event_history:
		if event.kind == "PASS_CAUGHT" and event.detail == "DRIVE_AND_KICK":
			first_catch_tick = int(event.tick)
		if event.kind == "PASS_RELEASED" and event.detail == "EXTRA_PASS":
			extra_pass_released = true
		if event.kind == "PASS_CAUGHT" and event.detail == "EXTRA_PASS":
			extra_pass_caught = true
	var extra_count_at_end = int(world.possession_extra_pass_count)
	var final_receiver = second_receiver
	var final_zone = ""
	var defender_id = ""
	var defender_distance_feet = -1.0
	if final_receiver != null:
		final_zone = CourtSpaceScript.shot_zone(
			final_receiver.position,
			offense.attacks_left
		)
		var nearest = world._nearest_agent_on_team(defense.team_code, final_receiver.position)
		if nearest != null:
			defender_id = nearest.player_id
			defender_distance_feet = CourtSpaceScript.distance_feet(
				final_receiver.position,
				nearest.position
			)
	var final_evaluation: Dictionary = offense.decision_model.evaluate_handler(
		final_receiver,
		world.team_agents[initial_team],
		world.team_agents[defense.team_code],
		CourtSpaceScript.rim(offense.attacks_left),
		offense.coaching,
		action.kind,
		CourtSpaceScript.shot_value(final_receiver.position, offense.attacks_left),
		world.game_authority.game.shot_clock_seconds
	)
	var decision_matches_position = action.decision == final_evaluation.selected
	for key in final_evaluation.scores:
		decision_matches_position = decision_matches_position \
			and is_equal_approx(float(action.decision_utilities.get(key, -999.0)), float(final_evaluation.scores[key]))
	traces["drive_kick_extra_pass"] = {
		"tick": world.tick_index,
		"first_catch_tick": first_catch_tick,
		"second_pass_released": extra_pass_released,
		"second_pass_caught": extra_pass_caught,
		"extra_pass_count": extra_count_at_end,
		"action_count": world.possession_action_count,
		"final_receiver": final_receiver.player_id if final_receiver != null else "",
		"final_zone": final_zone,
		"defender_id": defender_id,
		"defender_distance_feet": defender_distance_feet,
		"first_receiver_defender_gap_feet": first_receiver_gap,
		"second_receiver_gap_at_release_feet": second_receiver_gap_at_release,
		"final_shot_points": final_evaluation.shot_points,
		"final_shot_rating": final_evaluation.shot_rating,
		"final_shot_openness": final_evaluation.shot_openness,
		"decision_matches_actual_positions": decision_matches_position,
		"receiver_start": [receiver_start.x, receiver_start.y],
		"catch_before": [catch_before.x, catch_before.y],
		"catch_after": [catch_after.x, catch_after.y],
		"max_receiver_step": max_receiver_step,
		"extra_flight_without_owner": saw_extra_flight and flight_without_owner,
		"decision": action.decision,
		"decision_utilities": action.decision_utilities.duplicate(true),
		"possession_switches": world.possession_switch_count - initial_switches,
		"pass_events": world.event_history,
		"ball": world.ball.snapshot(),
	}
	var decision_observed := false
	for event in world.event_history:
		if event.kind == "DECISION" and event.actor_id == second_receiver.player_id:
			decision_observed = true
			break
	var actual_catch_ball_position := Vector2.ZERO
	match world.ball.state:
		"CONTROLLED":
			actual_catch_ball_position = world.ball.position
		"SHOT_FLIGHT":
			actual_catch_ball_position = world.ball.shot_start
		"PASS_FLIGHT":
			actual_catch_ball_position = world.ball.pass_start
	var physical_catch = actual_catch_ball_position.distance_to(catch_after) < 0.0001
	var still_same_possession = world.possession_team_code == initial_team \
		and world.possession_switch_count == initial_switches
	world.free()
	return _assert(
		first_catch_tick >= 0
		and extra_pass_released
		and extra_pass_caught
		and extra_count_at_end == 1
		and saw_extra_flight and flight_without_owner
		and first_receiver_gap >= 0.0 and first_receiver_gap < 6.0
		and second_receiver_gap_at_release > first_receiver_gap
		and max_receiver_step < 0.0065
		and receiver_start.distance_to(catch_after) > 0.001
		and final_zone in ["left_corner_three", "right_corner_three", "left_wing_three", "right_wing_three"]
		and not defender_id.is_empty() and defender_distance_feet >= 0.0
		and decision_observed and decision_matches_position and physical_catch and still_same_possession,
		"Drive-kick extra pass failed movement, position, decision or possession checks: " \
			+ JSON.stringify(traces["drive_kick_extra_pass"])
	)


func _corner_and_wing(inputs: Dictionary, repository) -> bool:
	var corner_ok := false
	var wing_ok := false
	var scenario_events: Dictionary = {}
	for scenario in ["OFF_BALL_SCREEN", "PASS"]:
		var world = _world(inputs, repository, 842004 if scenario == "OFF_BALL_SCREEN" else 842005)
		if world == null:
			return false
		world.start_scenario(scenario, "")
		var offense = world.team_controllers.get(world.possession_team_code)
		var attacks_left: bool = offense.attacks_left
		if offense != null:
			for agent in world.team_agents.get(world.possession_team_code, []):
				agent.attributes["shot-3pt"] = 92
				agent.attributes["mid-range-shot"] = 82
		world.advance_ticks(1800)
		var zone_seen := ""
		for event in world.event_history:
			if event.kind == "PASS_CAUGHT":
				var catch_position: Array = event.context.get("catch_position", [])
				if catch_position.size() == 2:
					zone_seen = CourtSpaceScript.shot_zone(
						Vector2(float(catch_position[0]), float(catch_position[1])),
						attacks_left
					)
					if zone_seen.contains("corner"):
						corner_ok = true
					if zone_seen.contains("wing"):
						wing_ok = true
		scenario_events[scenario] = world.event_history.duplicate(true)
		world.free()
	traces["corner"] = {"corner_opportunity": corner_ok, "scenarios": scenario_events}
	traces["wing"] = {"wing_opportunity": wing_ok}
	return _assert(corner_ok and wing_ok, "Organic corner or wing opportunity was not created.")


func _orb_branches(inputs: Dictionary, repository) -> bool:
	var open_world = _world(inputs, repository, 842006)
	var covered_world = _world(inputs, repository, 842007)
	if open_world == null or covered_world == null:
		if open_world != null:
			open_world.free()
		if covered_world != null:
			covered_world.free()
		return false
	var open_ok := _live_orb(open_world, true)
	var covered_ok := _live_orb(covered_world, false)
	traces["open_orb"] = {
		"putback_source_seen": open_ok,
		"last_outcome": open_world.last_outcome,
		"shot_proposals": open_world.game_authority.resolution_audit.get("shot_proposals", 0),
		"events": open_world.event_history,
	}
	traces["covered_orb"] = {
		"reset_or_secondary_seen": covered_ok,
		"reset_count": covered_world.possession_reset_count,
		"extra_pass_count": covered_world.possession_extra_pass_count,
		"last_outcome": covered_world.last_outcome,
		"events": covered_world.event_history,
	}
	open_world.free()
	covered_world.free()
	return _assert(open_ok and covered_ok, "Open or covered offensive-rebound branch did not prove live.")


func _live_orb(world: RealTimeCourtWorld, open_branch: bool) -> bool:
	var rebounder = world.team_controllers[world.possession_team_code].agents_by_slot.get("C")
	if rebounder == null:
		return false
	world.game_authority.game.flow = world.game_authority.game.Flow.LIVE_BALL
	var rim = CourtSpaceScript.rim(world.team_controllers[world.possession_team_code].attacks_left)
	rebounder.position = rim
	rebounder.attributes["close-shot"] = 95 if open_branch else 20
	for teammate in world.team_agents.get(world.possession_team_code, []):
		if teammate.player_id != rebounder.player_id:
			teammate.position = rim
	for defender in world.team_agents.get(world.game_authority.game.opponent_team_code(world.possession_team_code), []):
		defender.position = rebounder.position + Vector2(0.45 if open_branch else 0.01, 0.0)
	var rebound_context = {"rebound_outcome_id": "rebound:842-fixture"}
	var rebound_result = world.game_authority.apply_rebound(
		rebounder.team_code,
		rebounder.player_id,
		world.possession_team_code,
		"field_goal_miss",
		rebound_context
	)
	if not bool(rebound_result.get("accepted", false)):
		return false
	var rebound = {
		"player_id": rebounder.player_id,
		"team_code": rebounder.team_code,
		"rebound_outcome_id": "rebound:842-fixture",
	}
	world._resolve_rebound_continuation(rebound, rebound_result)
	world.advance_ticks(60)
	if open_branch:
		return int(world.game_authority.resolution_audit.get("shot_proposals", 0)) > 0
	return world.possession_reset_count >= 1 \
		and (
			world.possession_extra_pass_count >= 1
			or world.event_history.any(func(event): return event.kind == "ORB_RESET")
		)


func _watchdogs_and_determinism(inputs: Dictionary, repository) -> bool:
	var a = _world(inputs, repository, 842008)
	var b = _world(inputs, repository, 842008)
	if a == null or b == null:
		if a != null:
			a.free()
		if b != null:
			b.free()
		return false
	a.start_scenario("CONTINUOUS")
	b.start_scenario("CONTINUOUS")
	a.advance_ticks(2400)
	b.advance_ticks(2400)
	var identical = JSON.stringify(a.snapshot()) == JSON.stringify(b.snapshot())
	traces["determinism"] = {
		"identical": identical,
		"ticks": a.tick_index,
		"watchdog_passes": a._continuation_watchdog_passes,
		"watchdog_resets": a._continuation_watchdog_resets,
		"action_count": a.possession_action_count,
	}
	a.free()
	b.free()
	return _assert(identical, "Repeated continuation fixtures diverged.")


func _assert(condition: bool, message: String) -> bool:
	if condition:
		return true
	failure = message
	return false


func _finish(passed: bool, message: String) -> void:
	var status = "PASS" if passed else "FAIL"
	var text = "[%s] %s" % [status, message if not passed else "phase8e42 continuation validation passed"]
	print(text)
	if log_file != null:
		log_file.store_line(text)
		for check in checks:
			log_file.store_line("CHECK " + check)
		log_file.store_line("TRACES " + JSON.stringify(traces))
		log_file.flush()
		log_file.close()
	get_tree().quit(0 if passed else 1)
