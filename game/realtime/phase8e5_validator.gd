extends "res://game/realtime/phase8e42_validator.gd"

const Controller8E5 = preload("res://game/realtime/real_time_game_controller.gd")
const Config8E5 = preload("res://game/models/rules_config.gd")
const Telemetry8E5 = preload("res://game/realtime/phase8e1_telemetry.gd")

var failures: Array[String] = []

class ProbeWorld:
	extends RefCounted
	var event_history: Array = []

class ProbeController:
	extends RefCounted
	var world = ProbeWorld.new()
	var error := ""
	func _fail(message: String) -> void:
		error = message


func _run() -> void:
	log_file = FileAccess.open("user://phase8e5_validation.log", FileAccess.WRITE)
	if log_file == null:
		push_error("Cannot open phase8e5_validation.log")
		get_tree().quit(1)
		return
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_finish_8e5("BasketballDataRepository unavailable")
		return
	var inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_finish_8e5(String(inputs.error))
		return
	_validate_short_game(inputs, repository)
	_validate_short_game(inputs, repository, false)
	if traces.has("short_game") and traces.has("short_game_audit_disabled"):
		var enabled = traces.short_game
		var disabled = traces.short_game_audit_disabled
		if JSON.stringify(enabled.get("outcomes")) != JSON.stringify(disabled.get("outcomes")) \
		or JSON.stringify(enabled.get("score")) != JSON.stringify(disabled.get("score")) \
		or JSON.stringify(enabled.get("event_identity")) != JSON.stringify(disabled.get("event_identity")):
			failures.append("Audit enabled/disabled changed the short-game results or event sequence")
	for zone in ["RIGHT_CORNER", "RIGHT_WING"]:
		var normal_shot := false
		for style in ["balanced", "bombs", "paint"]:
			for clock in [24.0, 3.0]:
				var name = "%s_%s_%.0f" % [zone, style, clock]
				traces[name] = _side_catch(inputs, repository, zone, clock, style, false)
				if not bool(traces[name].get("caught_and_decided", false)):
					failures.append(name + " did not produce a live side-catch decision")
				var context: Dictionary = traces[name].get("decision", {}).get("context", {})
				if clock == 24.0 and bool(traces[name].get("autonomous_shot", false)) \
				and String(context.get("contest_bucket", "")) == "open" \
				and float(context.get("shot_rating", 0.0)) >= 72.0:
					normal_shot = true
		var repeat = _side_catch(inputs, repository, zone, 24.0, "balanced", false)
		if JSON.stringify(traces["%s_balanced_24" % zone]) != JSON.stringify(repeat):
			failures.append(zone + " is not deterministic")
		traces[zone + "_closeout"] = _side_catch(inputs, repository, zone, 24.0, "balanced", true)
		if not normal_shot:
			failures.append(zone + " did not autonomously select a shot at a normal clock")
	traces["LEFT_WING_weak"] = _side_catch(inputs, repository, "LEFT_WING", 24.0, "balanced", false, "SF")
	traces["LEFT_CORNER"] = _side_catch(inputs, repository, "LEFT_CORNER", 24.0, "balanced", false, "PF")
	var swapped = inputs.duplicate()
	swapped.home_roster = inputs.away_roster
	swapped.away_roster = inputs.home_roster
	swapped.home_coaching = inputs.away_coaching
	swapped.away_coaching = inputs.home_coaching
	traces["RIGHT_WING_weak"] = _side_catch(swapped, repository, "RIGHT_WING", 24.0, "balanced", false)
	traces["none_continuation"] = _side_catch(inputs, repository, "RIGHT_CORNER", 24.0, "balanced", true, "SG", true)
	for name in ["LEFT_WING_weak", "LEFT_CORNER"]:
		if not bool(traces[name].get("caught_and_decided", false)):
			failures.append(name + " did not produce the expected in-bounds live catch")
	traces["extra_pass_chain"] = _extra_pass_chain(inputs, repository)
	var extra_repeat = _extra_pass_chain(inputs, repository)
	if JSON.stringify(traces.extra_pass_chain) != JSON.stringify(extra_repeat):
		failures.append("Extra-pass attribution trace is not deterministic")
	_validate_extra_pass_chain()
	_validate_orb_chain(inputs, repository)
	_validate_period_identity(inputs, repository)
	_validate_turnover_identity(inputs, repository)
	_validate_chain_reconstruction()
	_validate_controls()
	_validate_negative_attribution()
	_validate_pass_lane(inputs, repository)
	_validate_destination_value(inputs, repository)
	_validate_pass_cycle(inputs, repository)
	_validate_secondary_paths(inputs, repository)
	_validate_post_kick_shot(inputs, repository)
	_validate_audit_records()
	_validate_safety_repairs(inputs, repository)
	for pair in [
		["RIGHT_CORNER_balanced_24", "DRIVE_KICK"],
		["extra_pass_chain", "EXTRA_PASS"],
		["post_kick_shot", "POST_KICK_OUT"],
		["PICK_AND_ROLL_path", "PICK_AND_ROLL_POPPER"],
		["safety_repairs", "PUTBACK"],
	]:
		_validate_source_chain(String(pair[0]), String(pair[1]))
	_finish_8e5("")


func _validate_short_game(inputs: Dictionary, repository, audit_enabled: bool = true) -> void:
	var controller = Controller8E5.new()
	add_child(controller)
	controller.set_physics_process(false)
	var issues: Array[String] = controller.configure(
		inputs.home_roster, inputs.away_roster, repository,
		inputs.home_coaching, inputs.away_coaching, 850101, Config8E5.short_game(0.25)
	)
	if not issues.is_empty():
		failures.append("short-game configuration: " + "; ".join(issues))
		controller.free()
		return
	controller.world.side_catch_audit_enabled = audit_enabled
	var started = controller.start_game()
	if not bool(started.get("accepted", false)):
		failures.append("short-game start: " + String(started.get("error", "")))
		controller.free()
		return
	var collector = Telemetry8E5.new()
	var tracker: Dictionary = collector._new_tracker(controller)
	collector._poll_events(tracker, controller)
	var all_events: Array = controller.world.event_history.duplicate(true)
	var last_sequence := int(tracker.last_event_sequence)
	while controller.tick_index < 45000 and not controller.game_authority.game.final \
	and controller.error.is_empty():
		controller.advance_ticks(30)
		collector._poll_events(tracker, controller)
		collector._sample_halfcourt(tracker, controller)
		for event in controller.world.event_history:
			if int(event.sequence) > last_sequence:
				all_events.append(event.duplicate(true))
				last_sequence = int(event.sequence)
	var game = controller.game_authority.game
	var event_identity: Array = []
	for event in all_events:
		event_identity.append([
			event.sequence, event.tick, event.kind, event.team_code, event.actor_id,
			event.detail, event.possession_id, event.action_number, event.creation_source,
		])
	traces["short_game" if audit_enabled else "short_game_audit_disabled"] = {
		"final": game.final,
		"error": controller.error,
		"tick": controller.tick_index,
		"possession_count": tracker.possessions.size(),
		"active_possession": tracker.active_possession,
		"possessions": tracker.possessions,
		"events": all_events,
		"event_identity": event_identity,
		"score": controller.game_authority.score_map(),
		"outcomes": controller.game_authority.outcomes.duplicate(true),
		"audit": controller.world.side_catch_audit.snapshot() if audit_enabled else null,
	}
	if not game.final or not controller.error.is_empty():
		failures.append("short-game attribution failed: " + controller.error)
	if not tracker.active_possession.is_empty():
		failures.append("short-game left a possession open at FINAL")
	collector.free()
	controller.free()


func _side_catch(inputs: Dictionary, repository, zone: String, clock: float, style: String, closeout: bool, slot: String = "SG", follow_continuation: bool = false) -> Dictionary:
	var world = _world(inputs, repository, 850201)
	if world == null:
		return {"error": failure}
	var scenario = "DRIVE_AND_KICK" if zone.ends_with("CORNER") else "PASS"
	world.start_scenario(scenario, "")
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense = world.team_controllers.get(world.game_authority.game.opponent_team_code(world.possession_team_code))
	offense.coaching.offensive_philosophy = style
	var action = null
	for _i in range(300):
		world.advance_ticks(1)
		action = offense.active_team_action
		if action != null and action.kind == scenario:
			break
	if action == null:
		world.free()
		return {"error": "No drive-and-kick action"}
	var handler = world.agents_by_id.get(action.handler_id)
	var receiver = offense.agents_by_slot.get(slot)
	var target = CourtSpaceScript.zone(zone, offense.attacks_left)
	handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
	handler.target_position = handler.position
	receiver.position = target + Vector2(0.02 if offense.attacks_left else -0.02, 0.0)
	receiver.target_position = target
	receiver.role = "SPACER"
	action.receiver_id = receiver.player_id
	var rim = CourtSpaceScript.rim(offense.attacks_left)
	for defender in world.team_agents[defense.team_code]:
		defender.position = rim + Vector2(
			0.08 if offense.attacks_left else -0.08,
			0.02 if target.y < rim.y else -0.02
		)
		defender.target_position = defender.position
	if closeout:
		var matchup = world.agents_by_id.get(world._defender_for_matchup(defense, receiver.player_id))
		var distance = 0.40 if zone.ends_with("CORNER") else 0.22
		matchup.position = target + Vector2(0.0, distance if target.y < 0.5 else -distance)
		matchup.target_position = matchup.position
	for teammate in world.team_agents[offense.team_code]:
		if teammate != handler and teammate != receiver:
			teammate.position = rim + Vector2(0.08 if offense.attacks_left else -0.08, 0.0)
			teammate.target_position = teammate.position
	world.ball.set_carrier(handler.player_id, handler.team_code, handler.position)
	world.game_authority.game.shot_clock_seconds = clock
	var initial_id = world.possession_id
	var receiver_start = receiver.position
	var max_step := 0.0
	for _i in range(300):
		var previous: Vector2 = receiver.position
		world.advance_ticks(1)
		max_step = maxf(max_step, previous.distance_to(receiver.position))
		if world.event_history.any(func(event):
			return event.kind == "DECISION" and event.actor_id == receiver.player_id
		):
			break
	var catch_event: Dictionary = {}
	var decision_event: Dictionary = {}
	var release_event: Dictionary = {}
	for event in world.event_history:
		if event.kind == "PASS_RELEASED" and event.actor_id == receiver.player_id:
			release_event = event
		elif event.kind == "PASS_CAUGHT" and event.actor_id == receiver.player_id:
			catch_event = event
		elif event.kind == "DECISION" and event.actor_id == receiver.player_id:
			decision_event = event
	var context: Dictionary = decision_event.get("context", {})
	var catch_position = context.get("position", [])
	var moved_to_catch = catch_position.size() == 2 \
		and receiver_start.distance_to(Vector2(catch_position[0], catch_position[1])) > 0.001
	var expected_zone = zone.to_lower() + "_three"
	var shot = String(decision_event.get("detail", "")) == "SHOOT_DECISION_REQUESTED" \
		and String(context.get("zone", "")) == expected_zone
	var autonomous_shot = shot and world.ball.state == "SHOT_FLIGHT"
	if follow_continuation:
		world.selected_scenario = "CONTINUOUS"
		for _i in range(1200):
			world.advance_ticks(1)
			if world.possession_id != initial_id or not world.invariant_failure.is_empty() \
			or world.event_history.any(func(event):
				return event.kind == "ACTION_SELECTED" and int(event.action_number) == 2
			):
				break
	elif autonomous_shot:
		for _i in range(120):
			if not world.has_pending_shot():
				break
			world.advance_ticks(1)
	var result = {
		"caught_and_decided": not release_event.is_empty() and not catch_event.is_empty() \
			and not decision_event.is_empty() and String(catch_event.get("possession_id", "")) == initial_id \
			and String(decision_event.get("possession_id", "")) == initial_id \
			and String(context.get("zone", "")) == expected_zone \
			and moved_to_catch and max_step < 0.0065,
		"autonomous_shot": autonomous_shot,
		"receiver_start": [receiver_start.x, receiver_start.y],
		"maximum_step": max_step,
		"release": release_event,
		"catch": catch_event,
		"decision": decision_event,
		"outcomes": world.game_authority.outcomes,
		"ball_state": world.ball.state,
		"world_error": world.invariant_failure,
		"zone_at_decision": context.get("zone", ""),
		"events": world.event_history.duplicate(true),
		"audit": world.side_catch_audit.snapshot(),
	}
	world.game_authority.rules.free()
	world.game_authority.rules = null
	world.free()
	return result


func _extra_pass_chain(inputs: Dictionary, repository, seed: int = 850301, follow_rebound: bool = false) -> Dictionary:
	var world = _world(inputs, repository, seed)
	if world == null:
		return {"error": failure}
	world.start_scenario("DRIVE_AND_KICK", "")
	var offense = world.team_controllers[world.possession_team_code]
	var defense = world.team_controllers[world.game_authority.game.opponent_team_code(world.possession_team_code)]
	offense.coaching.offensive_philosophy = "balanced"
	var action = null
	for _i in range(300):
		world.advance_ticks(1)
		action = offense.active_team_action
		if action != null and action.kind == "DRIVE_AND_KICK":
			break
	if action == null:
		world.game_authority.rules.free()
		world.game_authority.rules = null
		world.free()
		return {"error": "No drive-and-kick action"}
	var handler = world.agents_by_id[action.handler_id]
	var first = offense.agents_by_slot["PF"]
	var second = offense.agents_by_slot["SF"]
	handler.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
	handler.target_position = handler.position
	first.position = CourtSpaceScript.zone("LEFT_CORNER", offense.attacks_left)
	first.target_position = first.position
	second.position = CourtSpaceScript.zone("LEFT_WING", offense.attacks_left)
	second.target_position = second.position
	action.receiver_id = first.player_id
	action.screener_id = second.player_id
	for defender in world.team_agents[defense.team_code]:
		defender.position = CourtSpaceScript.zone("HIGH_POST", offense.attacks_left)
		defender.target_position = defender.position
	var closeout = world.agents_by_id.get(world._defender_for_matchup(defense, first.player_id))
	closeout.position = first.position + Vector2(0.025, 0.0)
	closeout.target_position = closeout.position
	var second_defender = world.agents_by_id.get(world._defender_for_matchup(defense, second.player_id))
	second_defender.position = CourtSpaceScript.zone("RIGHT_CORNER", offense.attacks_left)
	second_defender.target_position = second_defender.position
	world.ball.set_carrier(handler.player_id, handler.team_code, handler.position)
	world.game_authority.game.shot_clock_seconds = 3.0
	var id = world.possession_id
	var first_start = first.position
	var second_start = second.position
	var max_step := 0.0
	for _i in range(600):
		var before: Vector2 = second.position
		world.advance_ticks(1)
		max_step = maxf(max_step, before.distance_to(second.position))
		if world.event_history.any(func(event):
			return event.kind == "DECISION" and event.actor_id == second.player_id
		):
			break
		if world.scenario_completed or not world.invariant_failure.is_empty():
			break
	var proposal = world._pending_shot.duplicate(true)
	for _i in range(100):
		if not world.has_pending_shot():
			break
		world.advance_ticks(1)
	if follow_rebound:
		world.selected_scenario = "CONTINUOUS"
		for _i in range(600):
			world.advance_ticks(1)
			if world.possession_id != id or not world.invariant_failure.is_empty():
				break
			if world.event_history.any(func(event):
				return event.kind == "SHOT_RELEASED" and int(event.action_number) >= 2
			):
				break
	var result = {
		"possession_id": id,
		"first_id": first.player_id,
		"second_id": second.player_id,
		"first_start": [first_start.x, first_start.y],
		"second_start": [second_start.x, second_start.y],
		"max_step": max_step,
		"extra_pass_count": world.possession_extra_pass_count,
		"shot_proposal": proposal,
		"events": world.event_history.duplicate(true),
		"outcomes": world.game_authority.outcomes.duplicate(true),
		"audit": world.side_catch_audit.snapshot(),
		"world_error": world.invariant_failure,
	}
	world.game_authority.rules.free()
	world.game_authority.rules = null
	world.free()
	return result


func _validate_orb_chain(inputs: Dictionary, repository) -> void:
	var candidate = _extra_pass_chain(inputs, repository, 850301, true)
	var repeated = _extra_pass_chain(inputs, repository, 850301, true)
	var id = String(candidate.get("possession_id", ""))
	var missed := false
	var orb := false
	var reset := false
	var reset_caught := false
	var next_action := false
	var subsequent_extra := false
	var later_shot := false
	var consistent := true
	for event in candidate.get("events", []):
		if event.kind == "SHOT_MISSED":
			missed = true
		elif event.kind == "OFFENSIVE_REBOUND":
			orb = missed
		elif event.kind == "ORB_RESET":
			reset = orb
		elif event.kind == "PASS_CAUGHT" and event.detail == "ORB_RESET_PASS":
			reset_caught = reset
		elif event.kind == "ACTION_SELECTED" and int(event.action_number) == 2:
			next_action = reset_caught and String(event.creation_source).is_empty()
		elif event.kind == "PASS_CAUGHT" and event.detail == "EXTRA_PASS" and next_action:
			subsequent_extra = true
		elif event.kind == "SHOT_RELEASED" and int(event.action_number) == 2:
			later_shot = subsequent_extra and String(event.creation_source) != "PUTBACK"
		if event.kind in ["SHOT_MISSED", "OFFENSIVE_REBOUND", "ORB_RESET", "PASS_CAUGHT", "ACTION_SELECTED", "SHOT_RELEASED"] \
		and (String(event.possession_id) != id or String(event.offensive_team) != "CHF"):
			consistent = false
	traces["orb_chain"] = candidate
	if not (missed and orb and reset and reset_caught and next_action and subsequent_extra and later_shot and consistent) \
	or JSON.stringify(candidate) != JSON.stringify(repeated):
		failures.append("Live missed-shot, ORB-reset, extra-pass and secondary-shot attribution failed")


func _validate_period_identity(inputs: Dictionary, repository) -> void:
	var controller = Controller8E5.new()
	add_child(controller)
	controller.set_physics_process(false)
	var issues: Array[String] = controller.configure(
		inputs.home_roster, inputs.away_roster, repository,
		inputs.home_coaching, inputs.away_coaching, 850401, Config8E5.short_game(0.25)
	)
	if not issues.is_empty() or not controller.start_game().accepted:
		failures.append("Period attribution fixture could not start")
		controller.free()
		return
	var world = controller.world
	var initial_id = world.possession_id
	var initial_team = world.possession_team_code
	var handler = world.agents_by_id.get(world.ball_owner_id)
	if handler == null or initial_id.is_empty():
		failures.append("Period attribution fixture has no active possession")
		controller.free()
		return
	handler.position = CourtSpaceScript.zone("TOP", world.team_controllers[initial_team].attacks_left)
	world.ball.set_carrier(handler.player_id, initial_team, handler.position)
	world._start_shot(handler, null, "phase8e5-period")
	var proposal = world._pending_shot.duplicate(true)
	var game = controller.game_authority.game
	game.game_clock_seconds = 0.001
	game.game_clock_running = true
	var collector = Telemetry8E5.new()
	var tracker: Dictionary = collector._new_tracker(controller)
	collector._poll_events(tracker, controller)
	for _i in range(1200):
		controller.advance_ticks(1)
		collector._poll_events(tracker, controller)
		if not controller.error.is_empty() or (not world.possession_id.is_empty() \
		and world.possession_id != initial_id):
			break
	var released := false
	var resolved := false
	var ended := false
	var new_id := ""
	for event in world.event_history:
		if event.kind == "SHOT_RELEASED" and event.possession_id == initial_id:
			released = true
		elif event.kind in ["SHOT_MADE", "SHOT_MISSED"] and event.possession_id == initial_id:
			resolved = released and not ended and event.offensive_team == initial_team
		elif event.kind == "POSSESSION_ENDED" and event.possession_id == initial_id:
			ended = resolved
		elif event.kind == "POSSESSION_STARTED" and ended:
			new_id = String(event.possession_id)
	traces["period_boundary"] = {
		"original_id": initial_id, "original_team": initial_team,
		"new_id": new_id, "shot_proposal": proposal,
		"error": controller.error, "events": world.event_history.duplicate(true),
		"outcomes": controller.game_authority.outcomes.duplicate(true),
	}
	if not released or not resolved or not ended or new_id.is_empty() or new_id == initial_id \
	or String(proposal.get("possession_id", "")) != initial_id or not controller.error.is_empty():
		failures.append("Released-shot period-boundary attribution failed")
	collector.free()
	controller.free()


func _validate_turnover_identity(inputs: Dictionary, repository) -> void:
	var found := false
	for seed in range(850501, 850549):
		var world = _world(inputs, repository, seed)
		if world == null:
			failures.append("Turnover fixture configuration failed")
			return
		var old_id = world.possession_id
		world.start_scenario("PASS_TURNOVER")
		world.advance_ticks(900)
		var turned_over := false
		var closed := false
		var began := false
		for event in world.event_history:
			if event.kind in ["TURNOVER", "STEAL", "PASS_TURNOVER"] \
			and event.possession_id == old_id and event.offensive_team == "CHF":
				turned_over = true
			elif event.kind == "POSSESSION_ENDED" and event.possession_id == old_id:
				closed = turned_over
			elif event.kind == "POSSESSION_STARTED" and event.possession_id != old_id:
				began = closed and event.offensive_team == "KYW" \
					and bool(event.get("context", {}).get("transition", false))
		found = began and world.world_phase == "TRANSITION" and world.invariant_failure.is_empty()
		if found:
			traces["turnover_boundary"] = {
				"seed": seed, "events": world.event_history.duplicate(true),
				"world_phase": world.world_phase,
			}
		world.game_authority.rules.free()
		world.game_authority.rules = null
		world.free()
		if found:
			break
	if not found:
		failures.append("Live turnover-to-transition attribution was not observed")


func _validate_extra_pass_chain() -> void:
	var trace: Dictionary = traces.extra_pass_chain
	var id = String(trace.get("possession_id", ""))
	var catch_count := 0
	var found_release := false
	var found_decision := false
	var all_attributed := true
	for event in trace.get("events", []):
		if String(event.get("possession_id", "")) != id \
		or String(event.get("offensive_team", "")) != "CHF":
			all_attributed = false
		if event.kind == "PASS_CAUGHT" and event.detail == "EXTRA_PASS":
			catch_count += 1
		if event.kind == "SHOT_RELEASED" and event.creation_source == "EXTRA_PASS":
			found_release = true
		if event.kind == "DECISION" and event.actor_id == trace.second_id:
			found_decision = event.detail == "SHOOT_DECISION_REQUESTED" \
				and event.context.zone == "left_wing_three" \
				and event.creation_source == "EXTRA_PASS"
	var proposal: Dictionary = trace.get("shot_proposal", {})
	var committed := false
	for outcome in trace.get("outcomes", []):
		if outcome.get("kind", "") in ["shot", "and_one", "shooting_foul"] \
		and String(outcome.get("possession_id", "")) == id \
		and String(outcome.get("creation_source", "")) == "EXTRA_PASS" \
		and String(outcome.get("shot_zone", "")) == "left_wing_three":
			committed = true
	if not all_attributed or catch_count != 1 or int(trace.get("extra_pass_count", 0)) != 1 \
	or not found_release or not found_decision or not committed \
	or String(proposal.get("possession_id", "")) != id \
	or String(proposal.get("creation_source", "")) != "EXTRA_PASS" \
	or float(trace.get("max_step", 1.0)) >= 0.0065:
		failures.append("Extra-pass-to-wing live shot attribution failed")


func _validate_controls() -> void:
	for zone in ["RIGHT_CORNER", "RIGHT_WING"]:
		var balanced: Dictionary = traces["%s_balanced_24" % zone].decision.get("context", {})
		var bombs: Dictionary = traces["%s_bombs_24" % zone].decision.get("context", {})
		var paint: Dictionary = traces["%s_paint_24" % zone].decision.get("context", {})
		var late: Dictionary = traces["%s_balanced_3" % zone].decision.get("context", {})
		var close: Dictionary = traces[zone + "_closeout"].decision.get("context", {})
		if balanced.is_empty() or bombs.is_empty() or paint.is_empty() or late.is_empty() or close.is_empty():
			failures.append(zone + " lacks a decision control")
			continue
		if float(bombs.utilities.SHOOT_DECISION_REQUESTED) <= float(balanced.utilities.SHOOT_DECISION_REQUESTED):
			failures.append(zone + " bombs did not increase shot utility")
		if float(paint.utilities.DRIVE) <= float(balanced.utilities.DRIVE):
			failures.append(zone + " paint did not increase drive utility")
		if float(late.utilities.SHOOT_DECISION_REQUESTED) <= float(balanced.utilities.SHOOT_DECISION_REQUESTED):
			failures.append(zone + " low clock did not increase shot utility")
		if float(close.defender_distance_feet) >= float(balanced.defender_distance_feet) \
		or float(close.utilities.SHOOT_DECISION_REQUESTED) >= float(balanced.utilities.SHOOT_DECISION_REQUESTED):
			failures.append(zone + " close defender did not reduce shot utility")
		if float(close.release_defender_distance_feet) < 8.0 \
		or float(close.defender_distance_feet) >= 5.0 \
		or String(close.closeout) != "closing_hard":
			failures.append(zone + " did not demonstrate a distant defender closing before the decision")
	var weak: Dictionary = traces["RIGHT_WING_weak"].decision.get("context", {})
	var strong: Dictionary = traces["RIGHT_WING_balanced_24"].decision.get("context", {})
	if weak.is_empty() or strong.is_empty() \
	or not bool(weak.get("shot_rating_present", false)) \
	or not bool(strong.get("shot_rating_present", false)) \
	or float(weak.shot_rating) >= float(strong.shot_rating) \
	or float(weak.shot_desirability.quality) >= float(strong.shot_desirability.quality):
		failures.append("Weak-shooter live control lacks a lower explicit rating and shot desirability")


func _validate_negative_attribution() -> void:
	var source: Array = traces["RIGHT_CORNER_balanced_24"].events
	var start: Dictionary = {}
	var action: Dictionary = {}
	for event in source:
		if event.kind == "POSSESSION_STARTED":
			start = event.duplicate(true)
		elif event.kind == "ACTION_SELECTED":
			action = event.duplicate(true)
			break
	if start.is_empty() or action.is_empty():
		failures.append("Cannot construct attribution self-checks from the live trace")
		return
	start.sequence = 1
	action.sequence = 2
	var ended = action.duplicate(true)
	ended.sequence = 3
	ended.kind = "POSSESSION_ENDED"
	var after_end = action.duplicate(true)
	after_end.sequence = 4
	after_end.kind = "RESET"
	var wrong_team = action.duplicate(true)
	wrong_team.team_code = "KYW"
	var wrong_id = action.duplicate(true)
	wrong_id.possession_id = "wrong"
	var wrong_seed = action.duplicate(true)
	wrong_seed.game_seed = 1
	var backward_tick = action.duplicate(true)
	backward_tick.sequence = 3
	backward_tick.kind = "RESET"
	backward_tick.tick = -1
	var decreasing = action.duplicate(true)
	decreasing.sequence = 3
	decreasing.kind = "RESET"
	decreasing.action_number = 0
	var stale = start.duplicate(true)
	stale.creation_source = "PUTBACK"
	var reused = start.duplicate(true)
	reused.sequence = 4
	reused.tick = ended.tick
	var self_catch = action.duplicate(true)
	self_catch.sequence = 3
	self_catch.kind = "PASS_CAUGHT"
	self_catch.context = {"source_id": self_catch.actor_id}
	var cases = {
		"valid": [start, action, ended],
		"wrong_team": [start, wrong_team],
		"wrong_id": [start, wrong_id],
		"wrong_seed": [start, wrong_seed],
		"backward_tick": [start, action, backward_tick],
		"decreasing_action": [start, action, decreasing],
		"after_close": [start, action, ended, after_end],
		"stale_source": [stale],
		"reused_id": [start, action, ended, reused],
		"self_pass": [start, action, self_catch],
	}
	var collector = Telemetry8E5.new()
	var results := {}
	for label in cases:
		var probe = ProbeController.new()
		probe.world.event_history = cases[label]
		var tracker = {
			"active_possession": {}, "possessions": [], "last_event_sequence": 0,
			"last_event_tick": -1, "seen_possession_ids": {}, "game_seed": 850201,
			"action_family_counts": {"CHF": {}},
		}
		collector._poll_events(tracker, probe)
		results[label] = probe.error
		if (label == "valid") != probe.error.is_empty():
			failures.append("Attribution self-check unexpected result: " + label + " " + probe.error)
	traces["attribution_negative_controls"] = results
	collector.free()


func _validate_chain_reconstruction() -> void:
	var collector = Telemetry8E5.new()
	for name in ["orb_chain", "turnover_boundary", "period_boundary"]:
		if not traces.has(name):
			failures.append(name + " is unavailable for telemetry reconstruction")
			continue
		var events: Array = traces[name].get("events", [])
		if events.is_empty():
			failures.append(name + " has no events for telemetry reconstruction")
			continue
		var probe = ProbeController.new()
		probe.world.event_history = events
		var tracker = {
			"active_possession": {}, "possessions": [], "last_event_sequence": 0,
			"last_event_tick": -1, "seen_possession_ids": {}, "game_seed": int(events[0].game_seed),
			"action_family_counts": {"CHF": {}, "KYW": {}},
		}
		collector._poll_events(tracker, probe)
		traces[name]["reconstruction_error"] = probe.error
		if not probe.error.is_empty():
			failures.append(name + " failed telemetry reconstruction: " + probe.error)
	collector.free()


func _validate_pass_lane(inputs: Dictionary, repository) -> void:
	var world = _world(inputs, repository, 850601)
	if world == null:
		failures.append("Pass-lane fixture configuration failed")
		return
	var offense = world.team_controllers[world.possession_team_code]
	var defense = world.team_controllers[world.game_authority.game.opponent_team_code(world.possession_team_code)]
	var passer = offense.agents_by_slot["PG"]
	var receiver = offense.agents_by_slot["SG"]
	var defenders: Array = world.team_agents[defense.team_code]
	passer.position = CourtSpaceScript.zone("TOP", offense.attacks_left)
	receiver.position = CourtSpaceScript.zone("RIGHT_WING", offense.attacks_left)
	var teammates: Array = world.team_agents[offense.team_code]
	var lineup := {}
	for agent in world.agents:
		lineup[agent.player_id] = {
			"team": agent.team_code, "slot": agent.slot,
			"rating_present": agent.attributes.has("shot-3pt"),
			"rating": agent.get_attribute("shot-3pt", 50),
		}
	var defender_index := 0
	for teammate in teammates:
		if teammate != passer:
			defenders[defender_index].position = teammate.position
			defender_index += 1
	var blocker = defenders[4]
	blocker.position = passer.position.lerp(receiver.position, 0.5)
	var blocked_lane = world.game_authority.resolver._distance_to_segment(
		blocker.position, passer.position, receiver.position
	)
	var rim = CourtSpaceScript.rim(offense.attacks_left)
	var blocked = offense.decision_model.choose_pass_target(passer, teammates, defenders, rim, offense.coaching, 24.0)
	blocker.position = CourtSpaceScript.zone("LEFT_CORNER", offense.attacks_left)
	var clear_lane = world.game_authority.resolver._distance_to_segment(
		blocker.position, passer.position, receiver.position
	)
	var clear = offense.decision_model.choose_pass_target(passer, teammates, defenders, rim, offense.coaching, 24.0)
	traces["pass_lane"] = {
		"blocked_feet": blocked_lane, "clear_feet": clear_lane,
		"blocked_score": blocked.scores[receiver.player_id],
		"clear_score": clear.scores[receiver.player_id],
		"lineup": lineup,
	}
	if clear_lane <= blocked_lane + 5.0 \
	or is_equal_approx(float(blocked.scores[receiver.player_id]), float(clear.scores[receiver.player_id])):
		failures.append("Pass-target score does not respond to a blocked versus clear passing lane")
	world.game_authority.rules.free()
	world.game_authority.rules = null
	world.free()


func _validate_secondary_paths(inputs: Dictionary, repository) -> void:
	for scenario in ["POST", "PICK_AND_ROLL"]:
		var found := false
		var seed = 850703 if scenario == "POST" else 850701
		var world = _world(inputs, repository, seed)
		if world == null:
			failures.append(scenario + " fixture configuration failed")
			continue
		world.start_scenario(scenario, "drop" if scenario == "PICK_AND_ROLL" else "")
		var offense = world.team_controllers[world.possession_team_code]
		var original_value_ball = offense.coaching.value_ball
		if scenario == "PICK_AND_ROLL":
			offense.coaching.value_ball = true
			for _tick in range(300):
				world.advance_ticks(1)
				if offense.active_team_action != null:
					break
			var action = offense.active_team_action
			if action != null:
				var roller = world.agents_by_id.get(action.roller_id)
				if roller != null:
					roller.attributes["shot-3pt"] = 90
				var handler = world.agents_by_id.get(action.handler_id)
				if handler != null:
					handler.attributes["speed-with-ball"] = 20
					handler.attributes["pass-accuracy"] = 100
				for defender in world.team_agents[world.game_authority.game.opponent_team_code(world.possession_team_code)]:
					var matchup = world.agents_by_id.get(defender.matchup_player_id)
					if matchup != null:
						defender.position = CourtSpaceScript.orient(Vector2(0.90, 0.5), offense.attacks_left) \
							if matchup.player_id == action.roller_id else matchup.target_position
						defender.target_position = defender.position
			for _tick in range(300):
				world.advance_ticks(1)
				if action == null or action.phase == "DEVELOPING" and action.phase_elapsed_ticks == 24:
					break
			if action != null:
				var handler = world.agents_by_id.get(action.handler_id)
				var defense = world.team_agents[world.game_authority.game.opponent_team_code(world.possession_team_code)]
				var preview = offense.decision_model.evaluate_handler(
					handler, world.team_agents[world.possession_team_code], defense,
					CourtSpaceScript.rim(offense.attacks_left), offense.coaching,
					action.kind, CourtSpaceScript.shot_value(handler.position, offense.attacks_left), 24.0
				)
				traces["pnr_preview"] = {
					"decision": preview, "roller": action.roller_id, "phase": action.phase,
					"roles": world.team_agents[world.possession_team_code].map(func(agent): return {
						"id": agent.player_id, "role": agent.role, "position": [agent.position.x, agent.position.y],
					}),
				}
		world.advance_ticks(900)
		for event in world.event_history:
			if event.kind == "PASS_CAUGHT" \
			and ((scenario == "POST" and event.creation_source == "POST_KICK_OUT") \
			or (scenario == "PICK_AND_ROLL" and event.creation_source == "PICK_AND_ROLL_POPPER")):
				var context: Dictionary = event.get("context", {})
				var position = context.get("catch_position", [])
				if position.size() == 2:
					var attack_left = world.team_controllers[event.offensive_team].attacks_left
					var zone = CourtSpaceScript.shot_zone(Vector2(position[0], position[1]), attack_left)
					var decided = world.event_history.any(func(candidate):
						return candidate.kind == "DECISION" and candidate.actor_id == event.actor_id \
							and candidate.tick == event.tick and candidate.possession_id == event.possession_id
					)
					found = found or ((zone.ends_with("_three") or zone == "midrange") and decided)
		traces[scenario + "_path"] = {
			"seed": seed, "perimeter_catch": found, "events": world.event_history.duplicate(true),
			"outcomes": world.game_authority.outcomes.duplicate(true), "error": world.invariant_failure,
		}
		if not world.invariant_failure.is_empty():
			failures.append(scenario + " fixture invariant: " + world.invariant_failure)
		offense.coaching.value_ball = original_value_ball
		world.game_authority.rules.free()
		world.game_authority.rules = null
		world.free()
		if not found:
			failures.append(scenario + " perimeter creation-source catch was not proven")
		if scenario == "PICK_AND_ROLL" and not traces[scenario + "_path"].outcomes.any(func(outcome):
			return outcome.get("creation_source") == "PICK_AND_ROLL_POPPER" and not String(outcome.get("shot_id", "")).is_empty()
		):
			failures.append("P&R popper authoritative shot source was not proven")


func _validate_post_kick_shot(inputs: Dictionary, repository) -> void:
	var world = _world(inputs, repository, 850703)
	if world == null:
		failures.append("Post shot source fixture configuration failed")
		return
	world.start_scenario("POST", "")
	var offense = world.team_controllers[world.possession_team_code]
	var original_value_ball = offense.coaching.value_ball
	var entry := false
	for _i in range(500):
		world.advance_ticks(1)
		if world.event_history.any(func(event):
			return event.kind == "PASS_CAUGHT" and event.detail == "POST_ENTRY"
		):
			entry = true
			break
	if entry:
		offense.coaching.value_ball = true
		world.game_authority.game.shot_clock_seconds = 5.0
		var rim = CourtSpaceScript.rim(offense.attacks_left)
		var defenders: Array = world.team_agents[world.game_authority.game.opponent_team_code(world.possession_team_code)]
		for i in range(defenders.size()):
			defenders[i].position = rim + Vector2(0.06 if offense.attacks_left else -0.06, (i - 2) * 0.02)
			defenders[i].target_position = defenders[i].position
		for _i in range(700):
			world.advance_ticks(1)
			if world.game_authority.outcomes.any(func(outcome):
				return outcome.get("creation_source") == "POST_KICK_OUT" and outcome.has("shot_id")
			) or not world.invariant_failure.is_empty():
				break
	var source_outcomes: Array = world.game_authority.outcomes.filter(func(outcome):
		return outcome.get("creation_source") == "POST_KICK_OUT" and outcome.has("shot_id")
	)
	traces["post_kick_shot"] = {
		"entry": entry, "events": world.event_history.duplicate(true),
		"outcomes": source_outcomes.duplicate(true), "audit": world.side_catch_audit.snapshot(),
		"error": world.invariant_failure,
	}
	if not entry or source_outcomes.is_empty() or not world.invariant_failure.is_empty():
		failures.append("Autonomous post kick-out authoritative shot source was not proven")
	offense.coaching.value_ball = original_value_ball
	world.game_authority.rules.free()
	world.game_authority.rules = null
	world.free()


func _validate_destination_value(inputs: Dictionary, repository) -> void:
	var world = _world(inputs, repository, 850602)
	if world == null:
		failures.append("Pass-destination fixture configuration failed")
		return
	var offense = world.team_controllers[world.possession_team_code]
	var defense = world.team_controllers[world.game_authority.game.opponent_team_code(world.possession_team_code)]
	var passer = offense.agents_by_slot["PG"]
	var good = offense.agents_by_slot["SG"]
	var guarded = offense.agents_by_slot["PF"]
	var defenders: Array = world.team_agents[defense.team_code]
	var sides := {}
	for left in [true, false]:
		passer.position = CourtSpaceScript.zone("TOP", left)
		good.position = CourtSpaceScript.zone("RIGHT_WING" if left else "LEFT_WING", left)
		guarded.position = CourtSpaceScript.zone("LEFT_WING" if left else "RIGHT_WING", left)
		defenders[0].position = passer.position.lerp(guarded.position, 0.5)
		defenders[1].position = guarded.position + Vector2(0.0, -0.02)
		for index in range(2, defenders.size()):
			defenders[index].position = CourtSpaceScript.orient(Vector2(0.48, 0.98), left)
		var selection = offense.decision_model.choose_pass_target(
			passer, [passer, good, guarded], defenders, CourtSpaceScript.rim(left), offense.coaching, 24.0
		)
		var good_detail: Dictionary = selection.details[good.player_id]
		var bad_detail: Dictionary = selection.details[guarded.player_id]
		var saved_rating = good.attributes["shot-3pt"]
		good.attributes["shot-3pt"] = 20
		var weak = offense.decision_model.choose_pass_target(
			passer, [passer, good, guarded], defenders, CourtSpaceScript.rim(left), offense.coaching, 24.0
		)
		good.attributes["shot-3pt"] = saved_rating
		var old_defender_position: Vector2 = defenders[2].position
		defenders[2].position = good.position + Vector2(0.0, 0.02)
		var closed = offense.decision_model.choose_pass_target(
			passer, [passer, good, guarded], defenders, CourtSpaceScript.rim(left), offense.coaching, 24.0
		)
		defenders[2].position = old_defender_position
		sides["left" if left else "right"] = {
			"chosen": selection.receiver_id, "good_id": good.player_id, "guarded_id": guarded.player_id,
			"good_score": selection.scores[good.player_id], "guarded_score": selection.scores[guarded.player_id],
			"good": good_detail, "guarded": bad_detail,
			"same_receiver_weak_score": weak.scores[good.player_id],
			"same_receiver_closed_score": closed.scores[good.player_id],
			"same_receiver_weak": weak.details[good.player_id],
			"same_receiver_closed": closed.details[good.player_id],
		}
		if selection.receiver_id != good.player_id \
		or selection.scores.has(passer.player_id) \
		or float(selection.scores[good.player_id]) <= float(selection.scores[guarded.player_id]) \
		or float(good_detail.lane_clearance_feet) <= float(bad_detail.lane_clearance_feet) \
		or float(good_detail.defender_gap_feet) <= float(bad_detail.defender_gap_feet) \
		or float(good_detail.shot_rating) <= float(bad_detail.shot_rating) \
		or float(selection.scores[good.player_id]) <= float(weak.scores[good.player_id]) \
		or float(selection.scores[good.player_id]) <= float(closed.scores[good.player_id]):
			failures.append("Blocked guarded destination did not rank below the clear open shooter")
	traces["destination_value"] = sides
	world.game_authority.rules.free()
	world.game_authority.rules = null
	world.free()


func _validate_pass_cycle(inputs: Dictionary, repository) -> void:
	var world = _world(inputs, repository, 850701)
	if world == null:
		failures.append("Pass-cycle fixture configuration failed")
		return
	world.start_scenario("PICK_AND_ROLL", "drop")
	world.advance_ticks(900)
	var passes := 0
	var completed := false
	for event in world.event_history:
		if event.kind == "PASS_CAUGHT" and event.detail == "DECISION_PASS":
			passes += 1
		if event.kind == "ACTION_COMPLETED" and event.detail == "PICK_AND_ROLL":
			completed = true
	traces["pass_cycle"] = {
		"caught_passes": passes, "completed": completed,
		"error": world.invariant_failure, "events": world.event_history.duplicate(true),
	}
	if passes < 2 or not completed or not world.invariant_failure.is_empty():
		failures.append("Repeated-pass cycle did not finish its action safely")
	world.game_authority.rules.free()
	world.game_authority.rules = null
	world.free()


func _validate_audit_records() -> void:
	for name in ["RIGHT_CORNER_balanced_24", "RIGHT_WING_balanced_24", "RIGHT_CORNER_closeout", "RIGHT_WING_weak"]:
		var audit: Dictionary = traces.get(name, {}).get("audit", {})
		var records: Array = audit.get("side_catches", [])
		if records.size() != 1:
			failures.append(name + " did not produce exactly one side-catch audit record")
			continue
		var record: Dictionary = records[0]
		if record.receiver_id == record.passer_id or record.decision_tick == null \
		or record.get("decision_context", {}).get("utilities", {}).is_empty() \
		or record.get("decision_context", {}).get("shot_desirability", {}).is_empty() \
		or record.get("receiver_distance_moved_during_pass") == null \
		or int(record.catch_shot_value) != 3:
			failures.append(name + " side-catch record is incomplete or invalid")
	var chain: Array = traces.get("extra_pass_chain", {}).get("audit", {}).get("side_catches", [])
	if chain.size() != 2 or chain[1].get("parent_side_catch_record_id") != chain[0].get("record_id") \
	or int(chain[1].get("side_catch_chain_depth", 0)) != 2 \
	or chain[1].get("immediate_creation_source") != "EXTRA_PASS" \
	or chain[0].get("resulting_receiver_id") != chain[1].get("receiver_id"):
		failures.append("Extra-pass side-catch audit parent/child linkage failed")
	var short_audit: Dictionary = traces.get("short_game", {}).get("audit", {})
	if short_audit.get("action_one", []).is_empty():
		failures.append("Short game produced no Action-1 audit records")
	var great: Array = traces.get("RIGHT_WING_balanced_24", {}).get("audit", {}).get("action_one", [])
	if great.is_empty() or great[0].action_1_advantage.get("level") != "GREAT" \
	or great[0].decision != "SHOOT_DECISION_REQUESTED" \
	or not traces.RIGHT_WING_balanced_24.autonomous_shot:
		failures.append("GREAT first-action opportunity did not select an autonomous early shot")
	var none: Array = traces.get("none_continuation", {}).get("audit", {}).get("action_one", [])
	if none.is_empty() or none[0].action_1_advantage.get("level") != "NONE" \
	or not none[0].continued_to_action_2 or none[0].shot_during_action_1:
		failures.append("NONE first-action opportunity did not continue to action two without a shot")


func _validate_safety_repairs(inputs: Dictionary, repository) -> void:
	var world = _world(inputs, repository, 850801)
	if world == null:
		failures.append("Safety fixture configuration failed")
		return
	world.start_scenario("DRIVE_AND_KICK", "")
	var offense = world.team_controllers[world.possession_team_code]
	var actual = offense.agents_by_slot["SG"]
	var stale = offense.agents_by_slot["PG"]
	world.ball.set_carrier(actual.player_id, actual.team_code, actual.position)
	offense.handler_id = stale.player_id
	world._start_team_action("DRIVE_AND_KICK")
	var action = offense.active_team_action
	var correct_roles = action != null and action.handler_id == actual.player_id \
		and action.receiver_id != actual.player_id and action.screener_id != actual.player_id
	world._pending_creation_source = "DRIVE_KICK"
	world._start_shot(actual, null, "putback")
	var proposal: Dictionary = world._pending_shot.duplicate(true)
	var putback_correct = proposal.get("creation_source") == "PUTBACK" \
		and world.telemetry_creation_source == "PUTBACK"
	for _i in range(120):
		if not world.has_pending_shot():
			break
		world.advance_ticks(1)
	var outcome_correct = world.game_authority.outcomes.any(func(outcome):
		return outcome.get("shot_id") == proposal.get("shot_id") \
			and outcome.get("creation_source") == "PUTBACK"
	)
	var source_events = world.event_history.duplicate(true)
	var source_outcomes = world.game_authority.outcomes.duplicate(true)
	var self_player = world.team_agents[world.possession_team_code][0]
	world.ball.set_carrier(self_player.player_id, self_player.team_code, self_player.position)
	var ball_rejected = not world.ball.begin_pass(self_player.player_id, self_player.player_id, self_player.position, self_player.position, 1, "self-test")
	var authority_rejected = not world.game_authority.record_pass(self_player.player_id, self_player.player_id, self_player.team_code, "self-test")
	var world_rejected = not world._start_pass(self_player, self_player, null, "self-test") \
		and world.invariant_failure.contains("Self-pass rejected")
	traces["safety_repairs"] = {
		"stale_handler_roles_correct": correct_roles, "putback_proposal_correct": putback_correct,
		"putback_outcome_correct": outcome_correct, "ball_rejected": ball_rejected,
		"authority_rejected": authority_rejected, "world_invariant_rejected": world_rejected,
		"diagnostic": world.invariant_failure, "proposal": proposal,
		"events": source_events, "outcomes": source_outcomes,
	}
	if not (correct_roles and putback_correct and outcome_correct and ball_rejected and authority_rejected and world_rejected):
		failures.append("Self-pass or stale-context putback safety fixture failed")
	world.game_authority.rules.free()
	world.game_authority.rules = null
	world.free()


func _validate_source_chain(trace_name: String, source: String) -> void:
	var trace: Dictionary = traces.get(trace_name, {})
	var caught = source == "PUTBACK"
	var released := false
	var committed := false
	var shot_id := ""
	var team := ""
	for event in trace.get("events", []):
		if event.kind == "PASS_CAUGHT" and event.creation_source == source:
			caught = true
		elif event.kind == "SHOT_RELEASED" and event.creation_source == source:
			var context: Dictionary = event.get("context", {})
			released = context.get("proposal_creation_source") == source
			shot_id = String(context.get("shot_id", ""))
			team = String(event.team_code)
		elif event.kind in ["SHOT_MADE", "SHOT_MISSED"] and released:
			var outcome: Dictionary = event.get("context", {}).get("outcome", {})
			committed = String(outcome.get("shot_id", "")) == shot_id \
				and String(outcome.get("creation_source", "")) == source
	var authoritative = trace.get("outcomes", []).any(func(outcome):
		return String(outcome.get("shot_id", "")) == shot_id \
			and String(outcome.get("creation_source", "")) == source
	)
	var collector = Telemetry8E5.new()
	var counts = collector._team_outcome_counts(trace.get("outcomes", []), team, {})
	collector.free()
	var telemetry = int(counts.shot_creation_counts.get(source, 0)) > 0
	if not (caught and released and committed and authoritative and telemetry):
		failures.append("%s source reconciliation failed: %s" % [source, trace_name])


func _finish_8e5(message: String) -> void:
	if not message.is_empty():
		failures.append(message)
	var passed = failures.is_empty()
	var result = {"status": "PASS" if passed else "FAIL", "failures": failures, "traces": traces}
	log_file.store_string(JSON.stringify(result, "\t") + "\n")
	log_file.close()
	print("PHASE8E5_RESULT=" + result.status + " " + JSON.stringify(failures))
	get_tree().quit(0 if passed else 1)
