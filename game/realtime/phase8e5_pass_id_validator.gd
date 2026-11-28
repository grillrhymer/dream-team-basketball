extends "res://debug/phase8e5_single_audit.gd"

const Registry = preload("res://game/realtime/real_time_pass_registry.gd")
const SideFixture = preload("res://game/realtime/phase8e5_validator.gd")
const BallState = preload("res://game/realtime/real_time_ball_state.gd")

var checks: Array[String] = []
var errors: Array[String] = []


func _run() -> void:
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		errors.append("Repository unavailable")
	else:
		var inputs = Factory.build_inputs(repository)
		if inputs.has("error"):
			errors.append(String(inputs.error))
		else:
			_validate_registry()
			_validate_matcher()
			_validate_ball()
			_validate_inbound_then_post(inputs, repository)
			_validate_same_pair_flight(inputs, repository)
			_validate_live_chain(inputs, repository)
			_validate_short_game_runner(inputs, repository)
	var report = {"status": "PASS" if errors.is_empty() else "FAIL", "checks": checks, "errors": errors}
	var file = FileAccess.open("user://phase8e5_pass_id_validation.json", FileAccess.WRITE)
	if file == null:
		push_error("Cannot write pass-ID validation artifact.")
		get_tree().quit(1)
		return
	file.store_string(JSON.stringify(report, "\t") + "\n")
	file.close()
	print("PASS_ID_VALIDATION=" + JSON.stringify(report))
	get_tree().quit(0 if errors.is_empty() else 1)


func _fixture_data(pass_type: String, purpose: String, tick: int) -> Dictionary:
	return {
		"game_seed": 990001, "possession_id": "990001:1", "source_id": "A",
		"intended_receiver_id": "B", "pass_type": pass_type, "purpose": purpose,
		"creation_source": "INBOUND" if pass_type == "INBOUND" else "POST_KICK_OUT",
		"action_number": 0 if pass_type == "INBOUND" else 1,
		"primary_action": "" if pass_type == "INBOUND" else "POST",
		"release_tick": tick,
	}


func _validate_registry() -> void:
	var registry = Registry.new()
	var first = registry.open(_fixture_data("INBOUND", "INBOUND", 10))
	var e1 = registry.close(first.pass_id, 990001, "990001:1", "B", "CAUGHT")
	var second = registry.open(_fixture_data("LIVE_PASS", "DECISION_PASS", 20))
	var wrong_receiver = registry.close(second.pass_id, 990001, "990001:1", "C", "CAUGHT")
	var e2 = registry.close(second.pass_id, 990001, "990001:1", "B", "CAUGHT")
	var duplicate = registry.close(second.pass_id, 990001, "990001:1", "B", "CAUGHT")
	var third = registry.open(_fixture_data("LIVE_PASS", "DECISION_PASS", 30))
	var e3 = registry.close(third.pass_id, 990001, "990001:1", "B", "CAUGHT")
	var canceled = registry.open(_fixture_data("LIVE_PASS", "EXTRA_PASS", 40))
	var cancel_error = registry.close(canceled.pass_id, 990001, "990001:1", "", "CANCELED")
	var late = registry.close(canceled.pass_id, 990001, "990001:1", "B", "CAUGHT")
	var deflected = registry.open(_fixture_data("LIVE_PASS", "EXTRA_PASS", 50))
	var deflect_error = registry.close(deflected.pass_id, 990001, "990001:1", "D", "INTERCEPTED")
	var after_deflection = registry.close(deflected.pass_id, 990001, "990001:1", "B", "CAUGHT")
	var repeat = Registry.new()
	var repeated: Array = []
	for item in [
		_fixture_data("INBOUND", "INBOUND", 10), _fixture_data("LIVE_PASS", "DECISION_PASS", 20),
		_fixture_data("LIVE_PASS", "DECISION_PASS", 30), _fixture_data("LIVE_PASS", "EXTRA_PASS", 40),
		_fixture_data("LIVE_PASS", "EXTRA_PASS", 50),
	]:
		repeated.append(repeat.open(item).pass_id)
	if e1.is_empty() and e2.is_empty() and e3.is_empty() and cancel_error.is_empty() \
	and deflect_error.is_empty() and not wrong_receiver.is_empty() and not duplicate.is_empty() \
	and not late.is_empty() and not after_deflection.is_empty() \
	and repeated == [first.pass_id, second.pass_id, third.pass_id, canceled.pass_id, deflected.pass_id] \
	and first.pass_id != second.pass_id and second.pass_id != third.pass_id:
		checks.append("unique deterministic IDs; same-pair repeats; wrong receiver; closed/canceled/intercepted rejection")
	else:
		errors.append("Pass registry lifecycle or deterministic identity failed")


func _install_match_fixture(record: Dictionary) -> Dictionary:
	var id = String(record.pass_id)
	var key = _pass_key(int(record.game_seed), String(record.possession_id), id)
	var inbound = record.pass_type == "INBOUND"
	pass_events[key] = {
		"status": "OPEN", "pass_type": record.pass_type, "source_id": record.source_id,
		"intended_receiver_id": record.intended_receiver_id, "purpose": record.purpose,
		"release_tick": record.release_tick,
	}
	pending_passes[key] = {
		"game_seed": record.game_seed, "possession_id": record.possession_id, "pass_id": id,
		"team_code": "CHF", "passer_id": record.source_id, "receiver_id": record.intended_receiver_id,
		"intended_receiver_id": record.intended_receiver_id, "pass_type": record.pass_type,
		"purpose": record.purpose, "creation_source": record.creation_source,
		"release_tick": record.release_tick, "primary_action": record.primary_action,
		"action_number": record.action_number,
	}
	return {
		"game_seed": record.game_seed, "possession_id": record.possession_id,
		"kind": "INBOUND_PASS_CAUGHT" if inbound else "PASS_CAUGHT",
		"actor_id": record.intended_receiver_id, "team_code": "CHF",
		"detail": record.source_id if inbound else record.purpose,
		"creation_source": record.creation_source, "primary_action": record.primary_action,
		"action_number": record.action_number,
		"context": {
			"pass_id": id, "pass_type": record.pass_type, "source_id": record.source_id,
			"purpose": record.purpose,
		},
	}


func _validate_matcher() -> void:
	var registry = Registry.new()
	var inbound = registry.open(_fixture_data("INBOUND", "INBOUND", 10))
	var live1 = registry.open(_fixture_data("LIVE_PASS", "DECISION_PASS", 20))
	var live2 = registry.open(_fixture_data("LIVE_PASS", "DECISION_PASS", 30))
	var inbound_event = _install_match_fixture(inbound)
	var live1_event = _install_match_fixture(live1)
	var live2_event = _install_match_fixture(live2)
	var wrong = live1_event.duplicate(true)
	wrong.actor_id = "C"
	var wrong_rejected = not _reconcile_catch(wrong).is_empty()
	var live_matched = _reconcile_catch(live1_event).is_empty()
	var repeated_rejected = not _reconcile_catch(live1_event).is_empty()
	var second_matched = _reconcile_catch(live2_event).is_empty()
	var inbound_matched = _reconcile_catch(inbound_event).is_empty()
	if wrong_rejected and live_matched and repeated_rejected and second_matched and inbound_matched \
	and pending_passes.is_empty():
		checks.append("inbound and two same-pair live passes matched only by seed/possession/pass ID")
	else:
		errors.append("Runner matched the wrong inbound/live pass or accepted a duplicate/wrong receiver")
	pending_passes.clear()
	pass_events.clear()
	seen_pass_ids.clear()


func _validate_ball() -> void:
	var ball = BallState.new()
	ball.set_carrier("A", "CHF", Vector2(0.2, 0.2))
	var started = ball.begin_pass("A", "B", ball.position, Vector2(0.4, 0.4), 2, "action", "pass:12")
	var identity_in_flight = ball.pass_id == "pass:12"
	var wrong_rejected = not ball.receive("C", "CHF", Vector2(0.4, 0.4))
	var caught = ball.receive("B", "CHF", Vector2(0.4, 0.4))
	if started and identity_in_flight and wrong_rejected and caught and ball.pass_id.is_empty():
		checks.append("ball flight retains pass ID and rejects wrong receiver")
	else:
		errors.append("Ball flight identity/receiver check failed")


func _validate_live_chain(inputs: Dictionary, repository) -> void:
	var fixture = SideFixture.new()
	add_child(fixture)
	var first: Dictionary = fixture._extra_pass_chain(inputs, repository)
	var second: Dictionary = fixture._extra_pass_chain(inputs, repository)
	var records: Array = first.get("audit", {}).get("side_catches", [])
	if JSON.stringify(first) != JSON.stringify(second) or records.size() != 2:
		errors.append("Live extra-pass fixture is missing or nondeterministic")
	elif String(records[0].pass_id).is_empty() or records[0].pass_id == records[1].pass_id \
	or records[1].parent_pass_id != records[0].pass_id \
	or records[0].resulting_pass_id != records[1].pass_id \
	or records[1].decision_context.get("pass_id") != records[1].pass_id \
	or records[1].target_selection.get("pass_id") != records[1].pass_id:
		errors.append("Live extra-pass parent/child identity linkage failed")
	else:
		checks.append("live extra-pass release/catch/decision and parent-child IDs repeat deterministically")
	fixture.free()


func _validate_same_pair_flight(inputs: Dictionary, repository) -> void:
	var fixture = SideFixture.new()
	add_child(fixture)
	var world = fixture._world(inputs, repository, 990003)
	if world == null:
		errors.append("Same-pair flight fixture could not configure")
		fixture.free()
		return
	var offense = world.team_controllers[world.possession_team_code]
	var a = offense.agents_by_slot["PG"]
	var b = offense.agents_by_slot["SG"]
	a.position = Vector2(0.35, 0.25)
	b.position = Vector2(0.35, 0.75)
	a.attributes["pass-accuracy"] = 100
	b.attributes["pass-accuracy"] = 100
	a.attributes["hands"] = 100
	b.attributes["hands"] = 100
	for defender in world.team_agents[world.game_authority.game.opponent_team_code(world.possession_team_code)]:
		defender.position = Vector2(0.95, 0.5)
	world.ball.set_carrier(a.player_id, a.team_code, a.position)
	var ids: Array = []
	var failed := false
	for pair in [[a, b], [b, a], [a, b]]:
		if not world._start_pass(pair[0], pair[1], null, "DECISION_PASS"):
			failed = true
			break
		var id = String(world.ball.pass_id)
		ids.append(id)
		for _i in range(60):
			world.tick_index += 1
			world._advance_pass_flight()
			if world.ball.state != "PASS_FLIGHT":
				break
		if world.ball.owner_id != pair[1].player_id or not world.invariant_failure.is_empty() \
		or world.pass_registry.records[id].status != "CAUGHT":
			failed = true
			break
	if not failed and world._start_pass(b, a, null, "DECISION_PASS"):
		var canceled_id = String(world.ball.pass_id)
		world._cancel_active_pass("CANCELED")
		world.ball.cancel_pass(b.position)
		var rejected = world.pass_registry.close(canceled_id, 990003, world.possession_id, a.player_id, "CAUGHT")
		if rejected.is_empty() or world.pass_registry.records[canceled_id].status != "CANCELED":
			failed = true
	else:
		failed = true
	if failed or ids.size() != 3 or ids[0] == ids[2]:
		errors.append("Real same-pair pass flight or cancellation identity failed: " + world.invariant_failure)
	else:
		checks.append("two same-pair live passes physically fly and catch with distinct IDs; canceled flight closes")
	world.game_authority.rules.free()
	world.game_authority.rules = null
	world.free()
	fixture.free()


func _validate_inbound_then_post(inputs: Dictionary, repository) -> void:
	var controller = Controller.new()
	add_child(controller)
	controller.set_physics_process(false)
	var issues: Array[String] = controller.configure(
		inputs.home_roster, inputs.away_roster, repository,
		inputs.home_coaching, inputs.away_coaching, 990004, Config.short_game(0.25)
	)
	if not issues.is_empty() or not controller.start_game().accepted:
		errors.append("Inbound/post fixture could not start")
		controller.free()
		return
	var world = controller.world
	var authority = controller.game_authority
	var game = authority.game
	var team = world.possession_team_code
	var restart = authority.rules.begin_restart(game, team, "timeout", "ENDLINE")
	if not restart.accepted or not world.begin_inbound():
		errors.append("Inbound/post fixture could not set up inbound")
		controller.free()
		return
	var tracker = _new_tracker(controller)
	_check_tick(tracker, controller)
	var inbounder = world.agents_by_id[world._inbounder_id]
	var receiver = world.agents_by_id[world._inbound_receiver_id]
	inbounder.position = world._inbound_spot
	receiver.position = world._inbound_receiver_target
	for defender in world.team_agents[game.opponent_team_code(team)]:
		defender.position = Vector2(0.98 if inbounder.position.x < 0.5 else 0.02, 0.5)
	inbounder.attributes["pass-accuracy"] = 100
	receiver.attributes["pass-accuracy"] = 100
	inbounder.attributes["hands"] = 100
	receiver.attributes["hands"] = 100
	world._advance_inbound_setup()
	_check_tick(tracker, controller)
	var inbound_id = String(world.ball.pass_id)
	for _i in range(60):
		if world.ball.state != "PASS_FLIGHT":
			break
		world.tick_index += 1
		world._advance_inbound_pass()
		_check_tick(tracker, controller)
	var valid = controller.error.is_empty() and world.ball.owner_id == receiver.player_id
	if valid:
		valid = world._start_pass(receiver, inbounder, null, "DECISION_PASS")
		_check_tick(tracker, controller)
	for _i in range(60):
		if not valid or world.ball.state != "PASS_FLIGHT":
			break
		world.tick_index += 1
		world._advance_pass_flight()
		_check_tick(tracker, controller)
	valid = valid and controller.error.is_empty() and world.ball.owner_id == inbounder.player_id
	var post_id := ""
	if valid:
		world._start_team_action("POST")
		var action = world.team_controllers[team].active_team_action
		valid = action != null and world._start_pass(inbounder, receiver, action, "DECISION_PASS")
		_check_tick(tracker, controller)
		post_id = String(world.ball.pass_id)
	for _i in range(60):
		if not valid or world.ball.state != "PASS_FLIGHT":
			break
		world.tick_index += 1
		world._advance_pass_flight()
		_check_tick(tracker, controller)
	var inbound_outcome: Dictionary = {}
	var post_outcome: Dictionary = {}
	for outcome in authority.outcomes:
		if outcome.get("pass_id") == inbound_id:
			inbound_outcome = outcome
		if outcome.get("pass_id") == post_id:
			post_outcome = outcome
	valid = valid and controller.error.is_empty() and not inbound_id.is_empty() \
		and not post_id.is_empty() and inbound_id != post_id \
		and inbound_outcome.get("pass_type") == "INBOUND" \
		and post_outcome.get("pass_type") == "LIVE_PASS" \
		and post_outcome.get("creation_source") == "POST_KICK_OUT" \
		and inbound_outcome.get("passer_id") == post_outcome.get("passer_id") \
		and inbound_outcome.get("receiver_id") == post_outcome.get("receiver_id") \
		and pending_passes.is_empty()
	if valid:
		checks.append("real same-pair inbound and post kick-out reconcile independently")
	else:
		errors.append("Real inbound/post same-pair fixture failed: " + controller.error + " " + world.invariant_failure)
	controller.free()
	outcome_cursor = 0
	gameplay_cursor = 0
	pending_passes.clear()
	pass_events.clear()
	seen_pass_ids.clear()
	measured_fga = {"CHF": 0, "KYW": 0}
	measured_rebounds = {"CHF": 0, "KYW": 0}
	measured_points = {"CHF": 0, "KYW": 0}


func _validate_short_game_runner(inputs: Dictionary, repository) -> void:
	var controller = Controller.new()
	add_child(controller)
	controller.set_physics_process(false)
	var issues: Array[String] = controller.configure(
		inputs.home_roster, inputs.away_roster, repository,
		inputs.home_coaching, inputs.away_coaching, 990002, Config.short_game(0.25)
	)
	if not issues.is_empty() or not controller.start_game().accepted:
		errors.append("Short-game runner fixture could not start")
		controller.free()
		return
	var tracker = _new_tracker(controller)
	_check_tick(tracker, controller)
	while controller.tick_index < 45000 and not controller.game_authority.game.final \
	and controller.error.is_empty():
		controller.advance_ticks(1)
		_check_tick(tracker, controller)
	if not controller.error.is_empty() or not controller.game_authority.game.final \
	or not pending_passes.is_empty() or not tracker.active_possession.is_empty():
		errors.append("Real runner pass/reconciliation short-game failed: " + controller.error)
	else:
		var all_closed := true
		for key in pass_events:
			all_closed = all_closed and pass_events[key].status != "OPEN"
		var pass_record: Dictionary = {}
		for outcome in controller.game_authority.outcomes:
			if outcome.get("kind") == "pass" and outcome.get("pass_type") == "LIVE_PASS":
				pass_record = outcome
				break
		var duplicate_rejected = not pass_record.is_empty() and not controller.game_authority.record_pass(
			String(pass_record.passer_id), String(pass_record.receiver_id), String(pass_record.team_code),
			String(pass_record.purpose), pass_record.attempt
		)
		if all_closed and duplicate_rejected:
			checks.append("actual runner reconciles inbound/live identities and closes passes through short-game FINAL")
		else:
			errors.append("Actual runner left an open pass or authority accepted duplicate identity")
	controller.free()
