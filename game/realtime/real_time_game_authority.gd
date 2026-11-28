class_name RealTimeGameAuthority
extends RefCounted

const RulesScript = preload("res://game/rules_service.gd")
const RulesConfigScript = preload("res://game/models/rules_config.gd")
const BoxScoreScript = preload("res://game/simulation/models/box_score_state.gd")
const EventBuilderScript = preload("res://game/events/gameplay_event_builder.gd")
const ResolverScript = preload("res://game/realtime/real_time_outcome_resolver.gd")

var rules
var game
var box_score = BoxScoreScript.new()
var event_builder = EventBuilderScript.new()
var resolver = ResolverScript.new()
var event_chunks: Array[Dictionary] = []
var gameplay_events: Array[Dictionary] = []
var outcomes: Array[Dictionary] = []
var last_error: String = ""
var lifecycle_mode: bool = false
var resolution_audit: Dictionary = {}
var _shot_serial := 0
var _rebound_serial := 0
var _pass_serial := 0
var _resolved_shot_ids: Dictionary = {}
var _resolved_rebound_ids: Dictionary = {}
var _resolved_pass_ids: Dictionary = {}
var _committed_pass_ids: Dictionary = {}
var _game_seed := 0


func initialize(
	repository,
	home_roster,
	away_roster,
	home_coaching,
	away_coaching,
	seed: int,
	config = null,
	defer_start: bool = false
) -> Dictionary:
	rules = RulesScript.new()
	rules.set_repository(repository)
	resolver.configure(seed)
	_game_seed = seed
	event_builder.reset()
	event_chunks.clear()
	gameplay_events.clear()
	outcomes.clear()
	resolution_audit = {
		"shot_proposals": 0,
		"shot_commits": 0,
		"duplicate_shot_rejections": 0,
		"pass_risk_evaluations": 0,
		"pass_commits": 0,
		"rebound_proposals": 0,
		"rebound_commits": 0,
		"drive_foul_evaluations": 0,
		"shot_foul_evaluations": 0,
		"shot_foul_commits": 0,
		"non_shooting_foul_commits": 0,
		"free_throw_commits": 0,
	}
	_shot_serial = 0
	_rebound_serial = 0
	_pass_serial = 0
	_resolved_shot_ids.clear()
	_resolved_rebound_ids.clear()
	_resolved_pass_ids.clear()
	_committed_pass_ids.clear()
	last_error = ""
	lifecycle_mode = defer_start
	var initialized = rules.initialize_game(
		home_roster,
		away_roster,
		_copy_coaching(home_coaching),
		_copy_coaching(away_coaching),
		config if config != null else RulesConfigScript.short_game(8.0)
	)
	if initialized.game == null:
		return _reject("Could not initialize Real-Time GameState: " + "; ".join(initialized.issues))
	game = initialized.game
	box_score.initialize(game)
	if defer_start:
		return {"accepted": true}
	var before = game.snapshot()
	var period_transition = rules.start_period(game)
	if not period_transition.accepted:
		return _reject("Could not start the Real-Time period: " + period_transition.reason)
	var jump_transition = rules.submit_opening_jump(game, home_roster.pfa_team_code)
	if not jump_transition.accepted:
		return _reject("Could not establish the Real-Time opening possession: " + jump_transition.reason)
	var outcome = {
		"kind": "jump_ball",
		"winner_team_code": home_roster.pfa_team_code,
		"transitions": [
			_transition_record(period_transition),
			_transition_record(jump_transition),
		],
	}
	if not _record_chunk(outcome, before, game.snapshot()):
		return _reject("Could not record Real-Time game initialization: " + last_error)
	return {"accepted": true}


func propose_shot(context: Dictionary) -> Dictionary:
	var shooter = context.get("shooter")
	if shooter == null:
		return {"accepted": false, "error": "A shot proposal requires an active shooter."}
	var proposal = resolver.resolve_shot(
		shooter,
		context.get("defenders", []),
		context.get("rim", Vector2(0.5, 0.5)),
		int(context.get("points", 2)),
		String(context.get("team_code", "")),
		String(context.get("assister_id", "")),
		String(context.get("creation", "")),
		context.get("coaching")
	)
	_shot_serial += 1
	proposal["shot_id"] = "shot:%d" % _shot_serial
	proposal["shot_zone"] = String(context.get("shot_zone", ""))
	proposal["creation_source"] = String(context.get("creation_source", context.get("creation", "")))
	proposal["possession_id"] = String(context.get("possession_id", ""))
	proposal["primary_action"] = String(context.get("primary_action", ""))
	proposal["action_number"] = int(context.get("action_number", 0))
	resolution_audit["shot_proposals"] += 1
	if float(proposal.get("attempt", {}).get("foul_probability", 0.0)) > 0.0:
		resolution_audit["shot_foul_evaluations"] += 1
	proposal["accepted"] = true
	return proposal


func resolve_pass(
	passer,
	receiver,
	defenders: Array,
	attempt_id: String = ""
) -> Dictionary:
	var resolved_id = attempt_id
	if resolved_id.is_empty():
		_pass_serial += 1
		resolved_id = "pass-risk:%d" % _pass_serial
	if _resolved_pass_ids.has(resolved_id):
		return {"accepted": false, "error": "Pass-risk outcome was already resolved: " + resolved_id}
	_resolved_pass_ids[resolved_id] = true
	resolution_audit["pass_risk_evaluations"] += 1
	var result = resolver.resolve_pass(passer, receiver, defenders)
	result["pass_outcome_id"] = resolved_id
	return result


func resolve_handle_turnover(handler, defenders: Array) -> Dictionary:
	return resolver.resolve_handle_turnover(handler, defenders)


func resolve_drive_foul(handler, defenders: Array, rim: Vector2) -> Dictionary:
	resolution_audit["drive_foul_evaluations"] += 1
	return resolver.resolve_drive_foul(handler, defenders, rim)


func propose_rebound(
	candidates: Array[Dictionary],
	offense_team_code: String,
	rebound_id: String = ""
) -> Dictionary:
	var resolved_id = rebound_id
	if resolved_id.is_empty():
		_rebound_serial += 1
		resolved_id = "rebound:%d" % _rebound_serial
	resolution_audit["rebound_proposals"] += 1
	var result = resolver.resolve_rebound(candidates, offense_team_code)
	if not result.is_empty():
		result["rebound_outcome_id"] = resolved_id
	return result


func apply_shot(proposal: Dictionary) -> Dictionary:
	var shot_id = String(proposal.get("shot_id", ""))
	if not shot_id.is_empty() and _resolved_shot_ids.has(shot_id):
		resolution_audit["duplicate_shot_rejections"] += 1
		return _reject("Shot outcome was already committed: " + shot_id)
	if not _is_live_possession(
		String(proposal.get("team_code", "")),
		bool(proposal.get("period_end_shot", false))
	):
		return _reject("Field-goal outcome requires live possession by the shooting team.")
	var team_code = String(proposal.get("team_code", ""))
	var shooter_id = String(proposal.get("shooter_id", ""))
	var shooter_team = game.team_state(team_code)
	if shooter_team == null or shooter_id not in shooter_team.active_player_ids \
	or not box_score.has_player(team_code, shooter_id):
		return _reject("Field-goal shooter is not active and recorded for the possession team.")
	var points = int(proposal.get("points", 0))
	if points not in [2, 3]:
		return _reject("Field-goal outcome has an unsupported point value.")
	var before = game.snapshot()
	var transitions: Array[Dictionary] = []
	var substitutions: Array[Dictionary] = []
	var accepted_transition
	var outcome = proposal.duplicate(true)
	outcome.erase("accepted")
	var made = bool(outcome.get("made", false))
	var fouled = bool(outcome.get("fouled", false))
	var fouler_id = String(outcome.get("fouler_id", ""))
	var defense_team_code = game.opponent_team_code(team_code)

	if fouled and made:
		accepted_transition = rules.resolve_and_one(
			game,
			team_code,
			points,
			defense_team_code,
			fouler_id,
			bool(proposal.get("period_end_shot", false))
		)
		if not accepted_transition.accepted:
			return _reject("And-one transition rejected: " + accepted_transition.reason)
		transitions.append(_transition_record(accepted_transition))
		if not box_score.record_score(
			team_code,
			shooter_id,
			points,
			_score_period_index(),
			_field_goal_statistics(outcome, true)
		):
			return _reject("Accepted and-one could not be committed to the box score.")
		if not _record_assist(team_code, shooter_id, String(outcome.get("assister_id", ""))):
			return _reject("Accepted and-one assist could not be committed to the box score.")
		var foul_result = _commit_accepted_foul(
			defense_team_code, fouler_id, accepted_transition, transitions, substitutions
		)
		if not foul_result.accepted:
			return foul_result
		outcome["kind"] = "and_one"
		outcome["foul_family"] = "and-one"
		outcome["fouling_team_code"] = defense_team_code
		outcome["free_throws"] = 1
		var free_throw_transition = rules.begin_free_throw_sequence(game, team_code, shooter_id, 1)
		if not free_throw_transition.accepted:
			return _reject("And-one free throw was rejected: " + free_throw_transition.reason)
		transitions.append(_transition_record(free_throw_transition))
	elif fouled:
		accepted_transition = rules.record_foul(game, defense_team_code, fouler_id, "shooting")
		if not accepted_transition.accepted:
			return _reject("Shooting-foul transition rejected: " + accepted_transition.reason)
		transitions.append(_transition_record(accepted_transition))
		var foul_result = _commit_accepted_foul(
			defense_team_code, fouler_id, accepted_transition, transitions, substitutions
		)
		if not foul_result.accepted:
			return foul_result
		var attempts = 3 if points == 3 else 2
		var free_throw_transition = rules.begin_free_throw_sequence(
			game, team_code, shooter_id, attempts
		)
		if not free_throw_transition.accepted:
			return _reject("Shooting-foul free throws were rejected: " + free_throw_transition.reason)
		transitions.append(_transition_record(free_throw_transition))
		outcome["kind"] = "shooting_foul"
		outcome["foul_family"] = "shooting"
		outcome["fouling_team_code"] = defense_team_code
		outcome["free_throws"] = attempts
	else:
		accepted_transition = rules.resolve_field_goal_attempt(
			game,
			team_code,
			points,
			made,
			bool(proposal.get("period_end_shot", false))
		)
		if not accepted_transition.accepted:
			return _reject("Field-goal transition rejected: " + accepted_transition.reason)
		transitions.append(_transition_record(accepted_transition))
		if made:
			if not box_score.record_score(
				team_code,
				shooter_id,
				points,
				_score_period_index(),
				_field_goal_statistics(outcome, true)
			):
				return _reject("Accepted field goal could not be committed to the box score.")
			if not _record_assist(team_code, shooter_id, String(outcome.get("assister_id", ""))):
				return _reject("Accepted field-goal assist could not be committed to the box score.")
		elif not box_score.record(team_code, shooter_id, _field_goal_statistics(outcome, false)):
			return _reject("Accepted field-goal attempt could not be committed to the box score.")
		var blocker_id = String(outcome.get("blocker_id", ""))
		if not blocker_id.is_empty() and not box_score.record(
			defense_team_code, blocker_id, {"blocks": 1}
		):
			return _reject("Accepted block could not be committed to the box score.")
		outcome["kind"] = "shot"
		outcome["fouled"] = false

	outcome["transitions"] = transitions
	outcome["shot_score_before"] = _scores_from_snapshot(before)
	outcome["shot_score_after"] = _score_map()
	if not _record_chunk(outcome, before, game.snapshot(), substitutions):
		return _reject("Could not record accepted field-goal outcome: " + last_error)
	if not shot_id.is_empty():
		_resolved_shot_ids[shot_id] = true
	resolution_audit["shot_commits"] += 1
	if bool(outcome.get("fouled", false)):
		resolution_audit["shot_foul_commits"] += 1
	return {
		"accepted": true,
		"made": made,
		"fouled": fouled,
		"blocked": not String(outcome.get("blocker_id", "")).is_empty(),
		"flow": game.flow,
		"possession_team_code": game.possession_team_code,
		"substitutions": substitutions.duplicate(true),
		"outcome": outcome.duplicate(true),
	}


func apply_turnover(
	team_code: String,
	player_id: String,
	stealer_id: String,
	turnover_type: String,
	debug_context: Dictionary = {}
) -> Dictionary:
	if not _is_live_possession(team_code):
		return _reject("Turnover requires live possession by the team losing the ball.")
	var before = game.snapshot()
	var gaining_team = game.opponent_team_code(team_code)
	var transition = rules.change_possession(game, gaining_team, "turnover")
	if not transition.accepted:
		return _reject("Turnover possession change rejected: " + transition.reason)
	if not box_score.record(team_code, player_id, {"turnovers": 1}):
		return _reject("Accepted turnover could not be committed to the box score.")
	if not stealer_id.is_empty():
		if not box_score.record(gaining_team, stealer_id, {"steals": 1}):
			return _reject("Accepted steal could not be committed to the box score.")
	var outcome = {
		"kind": "turnover",
		"team_code": team_code,
		"defense_team_code": gaining_team,
		"player_id": player_id,
		"stealer_id": stealer_id,
		"turnover_type": turnover_type,
		"attempt": debug_context.duplicate(true),
		"transition": _transition_record(transition),
	}
	if not _record_chunk(outcome, before, game.snapshot()):
		return _reject("Could not record accepted turnover: " + last_error)
	return {
		"accepted": true,
		"team_code": gaining_team,
		"transition": _transition_record(transition),
	}


func apply_rebound(
	team_code: String,
	player_id: String,
	offense_team_code: String,
	source: String,
	debug_context: Dictionary = {}
) -> Dictionary:
	var rebound_id = String(debug_context.get("rebound_outcome_id", ""))
	if not rebound_id.is_empty() and _resolved_rebound_ids.has(rebound_id):
		return _reject("Rebound outcome was already committed: " + rebound_id)
	if game.flow != game.Flow.LIVE_BALL or game.team_state(team_code) == null:
		return _reject("Rebound requires a live ball and a valid rebounder team.")
	var before = game.snapshot()
	var offensive = team_code == offense_team_code
	var transition = (
		rules.reset_shot_clock(game, "offensive-rebound")
		if offensive
		else rules.change_possession(game, team_code, "defensive-rebound")
	)
	if not transition.accepted:
		return _reject("Rebound transition rejected: " + transition.reason)
	var statistics = {
		"rebounds": 1,
		"offensive_rebounds": 1 if offensive else 0,
		"defensive_rebounds": 0 if offensive else 1,
	}
	if not box_score.record(team_code, player_id, statistics):
		return _reject("Accepted rebound could not be committed to the box score.")
	var outcome = {
		"kind": "rebound",
		"team_code": team_code,
		"player_id": player_id,
		"offensive": offensive,
		"source": source,
		"attempt": debug_context.duplicate(true),
		"transition": _transition_record(transition),
	}
	if not _record_chunk(outcome, before, game.snapshot()):
		return _reject("Could not record accepted rebound: " + last_error)
	if not rebound_id.is_empty():
		_resolved_rebound_ids[rebound_id] = true
	resolution_audit["rebound_commits"] += 1
	return {"accepted": true, "offensive": offensive, "team_code": team_code}


func apply_non_shooting_foul(
	fouling_team_code: String,
	fouler_id: String,
	offensive_team_code: String,
	fouled_player_id: String,
	debug_context: Dictionary = {}
) -> Dictionary:
	if not _is_live_possession(offensive_team_code):
		return _reject("Non-shooting foul requires live possession.")
	var offensive_foul = fouling_team_code == offensive_team_code
	if not offensive_foul and fouling_team_code != game.opponent_team_code(offensive_team_code):
		return _reject("Non-shooting foul team is not in this game.")
	var before = game.snapshot()
	var family = "offensive" if offensive_foul else "personal"
	var foul_transition = rules.record_foul(game, fouling_team_code, fouler_id, family)
	if not foul_transition.accepted:
		return _reject("Non-shooting foul transition rejected: " + foul_transition.reason)
	var transitions: Array[Dictionary] = [_transition_record(foul_transition)]
	var substitutions: Array[Dictionary] = []
	var foul_result = _commit_accepted_foul(
		fouling_team_code, fouler_id, foul_transition, transitions, substitutions
	)
	if not foul_result.accepted:
		return foul_result
	var outcome_kind = "offensive_foul" if offensive_foul else "foul"
	var free_throws = 0
	var turnover = false
	if offensive_foul:
		if not box_score.record(fouling_team_code, fouler_id, {"turnovers": 1}):
			return _reject("Accepted offensive foul could not be committed as a turnover.")
		var restart = rules.begin_restart(game, game.opponent_team_code(offensive_team_code), "foul", "ENDLINE")
		if not restart.accepted:
			return _reject("Offensive-foul restart rejected: " + restart.reason)
		transitions.append(_transition_record(restart))
		if not lifecycle_mode:
			var inbound = rules.complete_inbound(game)
			if not inbound.accepted:
				return _reject("Offensive-foul inbound rejected: " + inbound.reason)
			transitions.append(_transition_record(inbound))
		turnover = true
	else:
		if bool(foul_transition.state_changes.get("penalty", false)):
			free_throws = 2
			var free_throw_transition = rules.begin_free_throw_sequence(
				game, offensive_team_code, fouled_player_id, free_throws
			)
			if not free_throw_transition.accepted:
				return _reject("Penalty free throws were rejected: " + free_throw_transition.reason)
			transitions.append(_transition_record(free_throw_transition))
		else:
			var retain = rules.retain_possession_after_foul(
				game, offensive_team_code, "defensive-personal-frontcourt"
			)
			if not retain.accepted:
				return _reject("Retained possession after foul was rejected: " + retain.reason)
			transitions.append(_transition_record(retain))
	var outcome = {
		"kind": outcome_kind,
		"team_code": offensive_team_code,
		"player_id": fouler_id,
		"fouler_id": fouler_id,
		"fouled_player_id": fouled_player_id,
		"defender_id": fouled_player_id,
		"foul_family": family,
		"foul_type": "offensive" if offensive_foul else "defensive-personal",
		"fouling_team_code": fouling_team_code,
		"free_throws": free_throws,
		"turnover": turnover,
		"attempt": debug_context.duplicate(true),
		"transitions": transitions,
	}
	if not _record_chunk(outcome, before, game.snapshot(), substitutions):
		return _reject("Could not record accepted foul: " + last_error)
	resolution_audit["non_shooting_foul_commits"] += 1
	return {
		"accepted": true,
		"offensive_foul": offensive_foul,
		"free_throws": free_throws,
		"possession_team_code": game.possession_team_code,
		"substitutions": substitutions.duplicate(true),
	}


func apply_free_throw(shooter_agent) -> Dictionary:
	if game.flow != game.Flow.FREE_THROW_PENDING:
		return _reject("No free-throw attempt is pending.")
	var team_code = game.free_throw_team_code
	var team = game.team_state(team_code)
	var shooter_id = String(shooter_agent.player_id) if shooter_agent != null else ""
	if team == null or shooter_id != game.free_throw_shooter_id \
	or shooter_id not in team.active_player_ids:
		return _reject("Free-throw shooter is not active for the pending attempt.")
	var before = game.snapshot()
	var attempt_number = game.free_throw_attempt_index
	var proposal = resolver.resolve_free_throw(shooter_agent)
	var transition = rules.submit_free_throw_attempt(game, bool(proposal.made))
	if not transition.accepted:
		return _reject("Free-throw attempt rejected: " + transition.reason)
	var statistics = {"fta": 1, "ftm": 1 if proposal.made else 0}
	if proposal.made:
		if not box_score.record_score(team_code, shooter_id, 1, _score_period_index(), statistics):
			return _reject("Accepted free throw could not be committed to the box score.")
	elif not box_score.record(team_code, shooter_id, statistics):
		return _reject("Accepted free-throw attempt could not be committed to the box score.")
	var outcome = {
		"kind": "free_throw_attempt",
		"team_code": team_code,
		"shooter_id": shooter_id,
		"attempt_number": attempt_number,
		"total_attempts": attempt_number + game.pending_free_throws,
		"attempt": proposal.duplicate(true),
		"transition": _transition_record(transition),
	}
	if not _record_chunk(outcome, before, game.snapshot()):
		return _reject("Could not record accepted free throw: " + last_error)
	resolution_audit["free_throw_commits"] += 1
	return {
		"accepted": true,
		"made": bool(proposal.made),
		"flow": game.flow,
		"remaining": game.pending_free_throws,
		"possession_team_code": game.possession_team_code,
		"restart_team_code": game.restart_team_code,
	}


func record_pass(
	passer_id: String,
	receiver_id: String,
	team_code: String,
	purpose: String,
	context: Dictionary = {}
) -> bool:
	if passer_id == receiver_id:
		last_error = "Cannot record a self-pass for %s." % passer_id
		return false
	var identity = String(context.get("pass_id", ""))
	if identity.is_empty() or _committed_pass_ids.has(identity) \
	or int(context.get("game_seed", -1)) != _game_seed \
	or String(context.get("possession_id", "")).is_empty() \
	or String(context.get("intended_receiver_id", "")) != receiver_id \
	or context.get("pass_type") not in ["INBOUND", "LIVE_PASS"]:
		last_error = "Cannot record a missing, reused, or mismatched pass identity: " + identity
		return false
	var state = game.snapshot()
	var outcome = {
		"kind": "pass",
		"team_code": team_code,
		"passer_id": passer_id,
		"receiver_id": receiver_id,
		"purpose": purpose,
		"possession_id": String(context.get("possession_id", "")),
		"primary_action": String(context.get("primary_action", "")),
		"action_number": int(context.get("action_number", 0)),
		"creation_source": String(context.get("creation_source", "")),
		"game_seed": context.get("game_seed"),
		"pass_id": String(context.get("pass_id", "")),
		"pass_type": String(context.get("pass_type", "")),
		"release_tick": context.get("release_tick"),
		"intended_receiver_id": String(context.get("intended_receiver_id", "")),
		"attempt": context.duplicate(true),
	}
	var pass_id = String(context.get("pass_outcome_id", ""))
	if not pass_id.is_empty():
		outcome["pass_outcome_id"] = pass_id
	var accepted = _record_chunk(outcome, state, state)
	if accepted:
		_committed_pass_ids[identity] = true
		resolution_audit["pass_commits"] += 1
	return accepted


func complete_inbound() -> Dictionary:
	if game.flow != game.Flow.THROW_IN_PENDING:
		return _reject("No inbound is pending.")
	var before = game.snapshot()
	var team_code = game.restart_team_code
	var transition = rules.complete_inbound(game)
	if not transition.accepted:
		return _reject("Inbound completion rejected: " + transition.reason)
	var outcome = {
		"kind": "inbound",
		"team_code": team_code,
		"transitions": [_transition_record(transition)],
	}
	if not _record_chunk(outcome, before, game.snapshot()):
		return _reject("Could not record accepted inbound: " + last_error)
	return {"accepted": true, "team_code": team_code}


func complete_free_throw_restart() -> Dictionary:
	if game.flow != game.Flow.DEAD_BALL or game.restart_reason != "made-free-throw":
		return _reject("No made-free-throw restart is pending.")
	var before = game.snapshot()
	var team_code = game.restart_team_code
	var restart = rules.begin_restart(game, team_code, "free-throw", "ENDLINE")
	if not restart.accepted:
		return _reject("Made-free-throw restart rejected: " + restart.reason)
	var inbound = rules.complete_inbound(game)
	if not inbound.accepted:
		return _reject("Made-free-throw inbound rejected: " + inbound.reason)
	var outcome = {
		"kind": "restart",
		"team_code": team_code,
		"transitions": [
			_transition_record(restart),
			_transition_record(inbound),
		],
	}
	if not _record_chunk(outcome, before, game.snapshot()):
		return _reject("Could not record made-free-throw restart: " + last_error)
	return {"accepted": true, "team_code": team_code}


func begin_free_throw_restart() -> Dictionary:
	if game.flow != game.Flow.DEAD_BALL or game.restart_reason != "made-free-throw":
		return _reject("No made-free-throw restart is pending.")
	var before = game.snapshot()
	var team_code = game.restart_team_code
	var restart = rules.begin_restart(game, team_code, "free-throw", "ENDLINE")
	if not restart.accepted:
		return _reject("Made-free-throw restart rejected: " + restart.reason)
	if not _record_chunk({"kind": "restart", "team_code": team_code, "transitions": [_transition_record(restart)]}, before, game.snapshot()):
		return _reject("Could not record made-free-throw restart: " + last_error)
	return {"accepted": true, "team_code": team_code}


func score_map() -> Dictionary:
	return _score_map()


func _score_period_index() -> int:
	return 3 + game.overtime_number if game.phase == "overtime" else game.period_index


func current_flow_name() -> String:
	return _flow_name(game.flow) if game != null else ""


func random_draw_count() -> int:
	return resolver.draw_count()


func snapshot() -> Dictionary:
	if game == null:
		return {}
	return {
		"score": _score_map(),
		"period": _score_period_index() + 1,
		"game_clock_seconds": game.game_clock_seconds,
		"shot_clock_seconds": game.shot_clock_seconds,
		"flow": _flow_name(game.flow),
		"possession_team_code": game.possession_team_code,
		"free_throw_team_code": game.free_throw_team_code,
		"free_throw_shooter_id": game.free_throw_shooter_id,
		"pending_free_throws": game.pending_free_throws,
		"box_score": box_score.final_snapshot(game),
		"event_chunks": event_chunks.duplicate(true),
		"gameplay_events": gameplay_events.duplicate(true),
		"outcomes": outcomes.duplicate(true),
		"random_draw_count": random_draw_count(),
		"resolution_audit": resolution_audit.duplicate(true),
		"game_state": _parse_snapshot(game.snapshot()),
	}


func _commit_accepted_foul(
	team_code: String,
	player_id: String,
	transition,
	transitions: Array[Dictionary],
	substitutions: Array[Dictionary]
) -> Dictionary:
	if not box_score.record(team_code, player_id, {"personal_fouls": 1}):
		return _reject("Accepted personal foul could not be committed to the box score.")
	if not bool(transition.state_changes.get("disqualified", false)):
		return {"accepted": true}
	var team = game.team_state(team_code)
	var bench_ids: Array[String] = team.available_bench_ids.duplicate()
	bench_ids.sort()
	if bench_ids.is_empty():
		return _reject("A disqualified player has no eligible bench replacement.")
	var outgoing_entry = _roster_entry(team_code, player_id)
	var incoming_id = bench_ids[0]
	if outgoing_entry != null:
		for candidate_id in bench_ids:
			var candidate = _roster_entry(team_code, candidate_id)
			if candidate != null and candidate.assigned_slot == outgoing_entry.assigned_slot:
				incoming_id = candidate_id
				break
	var replacement = rules.substitute_player(game, team_code, player_id, incoming_id)
	if not replacement.accepted:
		return _reject("Foul-out replacement rejected: " + replacement.reason)
	var transition_record = _transition_record(replacement)
	transitions.append(transition_record)
	substitutions.append({
		"team_code": team_code,
		"out": player_id,
		"in": incoming_id,
		"reason": "foul_out_replacement",
		"transition": transition_record,
	})
	return {
		"accepted": true,
		"substitution": {"team_code": team_code, "out": player_id, "in": incoming_id},
	}


func _record_chunk(
	outcome: Dictionary,
	before: String,
	after: String,
	substitutions: Array[Dictionary] = []
) -> bool:
	outcome["event_source"] = "REAL_TIME"
	outcome["sequence"] = outcomes.size()
	if not outcome.has("period"):
		outcome["period"] = _score_period_index() + 1
	outcomes.append(outcome.duplicate(true))
	var chunk = event_builder.build_chunk(
		outcome, before, after, event_chunks.size(), substitutions
	)
	if not bool(chunk.get("valid", false)):
		last_error = String(chunk.get("error", "GameplayEventBuilder rejected a Real-Time outcome."))
		return false
	event_chunks.append(chunk.duplicate(true))
	gameplay_events.append_array((chunk.get("events", []) as Array).duplicate(true))
	return true


func _field_goal_statistics(shot: Dictionary, made: bool) -> Dictionary:
	var three = String(shot.get("shot_type", "")) == "three"
	var statistics := {
		"fga": 1,
		"fgm": 1 if made else 0,
		"three_attempted": 1 if three else 0,
		"three_made": 1 if made and three else 0,
	}
	return statistics


func _record_assist(team_code: String, shooter_id: String, assister_id: String) -> bool:
	if assister_id.is_empty() or assister_id == shooter_id:
		return true
	return box_score.record(team_code, assister_id, {"assists": 1})


func _is_live_possession(team_code: String, period_end_shot: bool = false) -> bool:
	return game != null and not game.final and game.flow == game.Flow.LIVE_BALL \
		and (
			game.game_clock_running
			or (
				period_end_shot
				and game.game_clock_seconds <= 0.0
				and not game.game_clock_running
				and game.stoppage_reason == "period-end-shot-in-flight"
			)
		) and game.possession_team_code == team_code


func _score_map() -> Dictionary:
	return {
		game.home.team_code: game.home.score,
		game.away.team_code: game.away.score,
	}


func _scores_from_snapshot(snapshot: String) -> Dictionary:
	var value = _parse_snapshot(snapshot)
	var result: Dictionary = {}
	for team in value.get("teams", []):
		result[String(team.get("team", ""))] = int(team.get("score", 0))
	return result


func _parse_snapshot(snapshot: String) -> Dictionary:
	var value = JSON.parse_string(snapshot)
	return value if typeof(value) == TYPE_DICTIONARY else {}


func _transition_record(transition) -> Dictionary:
	return {
		"accepted": transition.accepted,
		"reason": transition.reason,
		"state_changes": transition.state_changes.duplicate(true),
		"required_next_action": transition.required_next_action,
		"consequence": transition.consequence.duplicate(true),
	}


func _flow_name(flow: int) -> String:
	var names = [
		"PRE_GAME", "PERIOD_START", "JUMP_BALL", "LIVE_BALL", "DEAD_BALL",
		"THROW_IN_PENDING", "FREE_THROW_PENDING", "TIMEOUT", "PERIOD_END",
		"HALFTIME", "OVERTIME_START", "GAME_FINAL",
	]
	return names[flow] if flow >= 0 and flow < names.size() else ""


func _roster_entry(team_code: String, player_id: String):
	var team = game.team_state(team_code)
	if team == null or team.roster == null:
		return null
	for entry in team.roster.entries:
		if entry.player_id == player_id:
			return entry
	return null


func _copy_coaching(coaching):
	if coaching != null and coaching.has_method("copy_state"):
		return coaching.copy_state()
	return coaching


func _reject(message: String) -> Dictionary:
	last_error = message
	return {"accepted": false, "error": message}
