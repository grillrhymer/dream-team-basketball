class_name VisualizationAdapter
extends RefCounted

const CommandScript = preload("res://game/presentation/presentation_command.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const ChoreographyPlannerScript = preload("res://game/presentation/choreography_planner.gd")
const PacingProfileScript = preload("res://game/presentation/presentation_pacing_profile.gd")
const StateScript = preload("res://game/presentation/presentation_state.gd")

var state
var choreography_planner
var coaching_by_team: Dictionary = {}
var unsupported_events: Array[Dictionary] = []


func configure(
	initial_snapshot: Dictionary,
	player_metadata: Dictionary,
	coaching_by_team: Dictionary = {}
) -> void:
	unsupported_events.clear()
	self.coaching_by_team = coaching_by_team.duplicate()
	state = StateScript.new()
	state.configure(initial_snapshot, player_metadata)
	choreography_planner = ChoreographyPlannerScript.new()
	choreography_planner.configure(
		state.active_player_ids, player_metadata, self.coaching_by_team
	)


func translate_stream(chunks: Array) -> Array:
	var translated: Array = []
	for chunk in chunks:
		translated.append(translate_chunk(chunk))
	return translated


func translate_chunk(chunk: Dictionary) -> Array[Dictionary]:
	var commands: Array[Dictionary] = []
	if state == null:
		return commands
	if not bool(chunk.get("valid", false)):
		unsupported_events.append({
			"chunk_id": String(chunk.get("chunk_id", "")),
			"reason": String(chunk.get("error", "Invalid gameplay event chunk.")),
		})
	for event in chunk.get("events", []):
		_translate_event(event, chunk, commands)
	var after: Dictionary = chunk.get("state_after", {})
	state.reconcile(after)
	state.ensure_live_ball_owner()
	var reconciliation = state.to_dictionary()
	_emit(commands, "RECONCILE", {}, chunk, {
		"team_code": state.possession_team_code,
		"metadata": {
			"snapshot": after.duplicate(true),
			"presentation_state": _encode_state(reconciliation),
		},
	})
	return commands


func _translate_event(event: Dictionary, chunk: Dictionary, commands: Array[Dictionary]) -> void:
	state.period = int(event.get("period", state.period))
	state.game_clock_seconds = float(event.get("game_clock_seconds", state.game_clock_seconds))
	state.shot_clock_seconds = float(event.get("shot_clock_seconds", state.shot_clock_seconds))
	_emit(commands, "UPDATE_SCOREBOARD", event, chunk, {
		"team_code": String(event.get("team_code", "")),
		"metadata": {
			"score": event.get("score_after", {}).duplicate(true),
			"period": state.period,
			"game_clock_seconds": state.game_clock_seconds,
			"shot_clock_seconds": state.shot_clock_seconds,
			"possession_team_code": String(event.get("possession_after", state.possession_team_code)),
			"flow": String(event.get("flow_after", "")),
			"event_kind": String(event.get("kind", "")),
		},
	})
	match String(event.get("kind", "")):
		"game_start":
			_emit(commands, "SET_FORMATION", event, chunk, {
				"metadata": {
					"formation": "opening_jump",
					"targets": _opening_targets(event),
				},
			})
		"period_start":
			_emit(commands, "PERIOD_START", event, chunk, {
				"team_code": String(event.get("possession_after", state.possession_team_code)),
				"metadata": event.metadata.duplicate(true),
			})
		"jump_ball":
			var winner = String(event.get("team_code", ""))
			var winner_player = _jump_winner_player(event)
			var participants: Array = event.get("metadata", {}).get("participant_ids", [])
			_emit(commands, "SET_FORMATION", event, chunk, {
				"presentation_only": true,
				"metadata": {
					"formation": "center_jump",
					"targets": _jump_targets(event),
					"presentation_only": true,
				},
			})
			_emit(commands, "SHOW_JUMP_BALL", event, chunk, {
				"team_code": winner,
				"player_id": winner_player,
				"secondary_player_id": String(participants[0]) if participants.size() > 0 else "",
				"position": CourtSpaceScript.zone("CENTER"),
				"presentation_only": true,
				"metadata": {
					"winner_team_code": winner,
					"participant_ids": participants.duplicate(),
					"authoritative_winner_is_team_only": true,
				},
			})
			if not winner_player.is_empty():
				_emit(commands, "SET_BALL_OWNER", event, chunk, {
					"team_code": winner,
					"player_id": winner_player,
					"presentation_only": true,
					"metadata": {"source": "jump_ball_team_winner", "synthetic_player_choice": true},
				})
		"shot_made", "shot_missed":
			_translate_shot(event, chunk, commands)
		"rebound":
			_translate_rebound(event, chunk, commands)
		"turnover":
			var responsible = String(event.get("player_id", ""))
			_emit(commands, "TURNOVER", event, chunk, {
				"team_code": String(event.get("team_code", "")),
				"player_id": responsible,
				"position": _position_for(responsible, CourtSpaceScript.zone("TOP")),
				"metadata": event.metadata.duplicate(true),
			})
			var new_possession = String(event.get("possession_after", ""))
			if not new_possession.is_empty() and not _chunk_contains_kind(chunk, "steal"):
				_emit_transition(commands, event, chunk, new_possession, "")
		"steal":
			var stealer = String(event.get("player_id", ""))
			_emit(commands, "STEAL", event, chunk, {
				"team_code": String(event.get("team_code", "")),
				"player_id": stealer,
				"secondary_player_id": String(event.get("secondary_player_id", "")),
				"metadata": event.metadata.duplicate(true),
			})
			_emit_transition(commands, event, chunk, String(event.get("team_code", "")), stealer)
			if not stealer.is_empty():
				_emit(commands, "SET_BALL_OWNER", event, chunk, {
					"team_code": String(event.get("team_code", "")),
					"player_id": stealer,
					"metadata": {"source": "authoritative_steal"},
				})
		"block":
			var blocker = String(event.get("player_id", ""))
			_emit(commands, "BLOCK", event, chunk, {
				"team_code": String(event.get("team_code", "")),
				"player_id": blocker,
				"secondary_player_id": String(event.get("secondary_player_id", "")),
				"position": CourtSpaceScript.zone("PAINT", _attacks_left(String(event.get("metadata", {}).get("offensive_team_code", "")))),
				"metadata": event.metadata.duplicate(true),
			})
		"foul":
			_emit(commands, "WHISTLE", event, chunk, {
				"team_code": String(event.get("team_code", "")),
				"player_id": String(event.get("player_id", "")),
				"secondary_player_id": String(event.get("secondary_player_id", "")),
				"metadata": event.metadata.duplicate(true),
			})
		"free_throw_made", "free_throw_missed":
			_translate_free_throw(event, chunk, commands)
		"free_throw_sequence_complete":
			_emit(commands, "FREE_THROW_SEQUENCE_COMPLETE", event, chunk, {
				"team_code": String(event.get("team_code", "")),
				"player_id": String(event.get("player_id", "")),
				"metadata": event.metadata.duplicate(true),
			})
		"inbound":
			_translate_inbound(event, chunk, commands)
		"restart":
			_emit(commands, "RESTART", event, chunk, {
				"team_code": String(event.get("team_code", "")),
				"metadata": event.metadata.duplicate(true),
			})
		"shot_clock_violation":
			_emit(commands, "SHOT_CLOCK_VIOLATION", event, chunk, {
				"team_code": String(event.get("team_code", "")),
				"metadata": event.metadata.duplicate(true),
			})
		"substitution":
			_emit(commands, "SUBSTITUTE_PLAYER", event, chunk, {
				"team_code": String(event.get("team_code", "")),
				"player_id": String(event.get("player_id", "")),
				"secondary_player_id": String(event.get("secondary_player_id", "")),
				"metadata": event.metadata.duplicate(true),
			})
		"timeout":
			_emit(commands, "TIMEOUT", event, chunk, {
				"team_code": String(event.get("team_code", "")),
				"metadata": event.metadata.duplicate(true),
			})
		"timeout_resume":
			_emit(commands, "TIMEOUT_RESUME", event, chunk, {})
		"period_end":
			_emit(commands, "PERIOD_BREAK", event, chunk, {
				"metadata": event.metadata.duplicate(true),
			})
		"overtime_start":
			_emit(commands, "OVERTIME_START", event, chunk, {
				"metadata": event.metadata.duplicate(true),
			})
		"score_adjustment":
			_emit(commands, "SHOW_SCORE_EFFECT", event, chunk, {
				"team_code": String(event.get("team_code", "")),
				"metadata": event.metadata.duplicate(true),
			})
		"player_disqualified":
			_emit(commands, "PLAYER_DISQUALIFIED", event, chunk, {
				"team_code": String(event.get("team_code", "")),
				"player_id": String(event.get("player_id", "")),
				"metadata": event.metadata.duplicate(true),
			})
		"clock_boundary":
			_emit(commands, "CLOCK_BOUNDARY", event, chunk, {
				"metadata": event.metadata.duplicate(true),
			})
		"game_final":
			_emit(commands, "GAME_END", event, chunk, {
				"team_code": String(event.metadata.get("winner_team_code", "")),
				"metadata": event.metadata.duplicate(true),
			})
		_:
			var issue = {
				"event_id": String(event.get("event_id", "")),
				"kind": String(event.get("kind", "")),
				"chunk_id": String(chunk.get("chunk_id", "")),
			}
			unsupported_events.append(issue)
			_emit(commands, "UNSUPPORTED_EVENT", event, chunk, {
				"metadata": issue,
			})


func _translate_shot(event: Dictionary, chunk: Dictionary, commands: Array[Dictionary]) -> void:
	var team_code = String(event.get("team_code", ""))
	var shooter_id = String(event.get("player_id", ""))
	var assister_id = String(event.get("secondary_player_id", ""))
	var attacks_left = _attacks_left(team_code, int(event.get("period", state.period)))
	var shot_family = String(event.get("metadata", {}).get("shot_family", ""))
	var shot_position = CourtSpaceScript.shot_position(shot_family, int(event.get("sequence", 0)), attacks_left)
	_emit_choreography(commands, event, chunk, team_code, attacks_left, shot_position)
	if not assister_id.is_empty() and assister_id != shooter_id:
		_emit(commands, "SET_BALL_OWNER", event, chunk, {
			"team_code": team_code,
			"player_id": assister_id,
			"presentation_only": true,
			"metadata": {"source": "authoritative_assist", "synthetic_visual_handler": true},
		})
		_emit(commands, "PASS_BALL", event, chunk, {
			"team_code": team_code,
			"player_id": assister_id,
			"secondary_player_id": shooter_id,
			"position": shot_position,
			"presentation_only": true,
			"metadata": {"reason": "visual_assist_connection"},
		})
		_emit(commands, "PRESENTATION_BEAT", event, chunk, {
			"team_code": team_code,
			"presentation_only": true,
			"pacing_category": "catch_settle",
			"metadata": {"phase": "catch_settle", "presentation_only": true},
		})
	elif not shooter_id.is_empty():
		_emit(commands, "SET_BALL_OWNER", event, chunk, {
			"team_code": team_code,
			"player_id": shooter_id,
			"presentation_only": true,
			"metadata": {"source": "authoritative_shooter_visual_control"},
		})
	_emit(commands, "SHOOT_BALL", event, chunk, {
		"team_code": team_code,
		"player_id": shooter_id,
		"position": CourtSpaceScript.rim(attacks_left),
		"metadata": {
			"made": bool(event.get("metadata", {}).get("made", String(event.get("kind", "")) == "shot_made")),
			"shot_value": int(event.get("metadata", {}).get("shot_value", 0)),
			"shot_family": shot_family,
			"creation_family": String(event.get("metadata", {}).get("creation_family", "")),
			"authoritative_shot_event_id": String(event.get("event_id", "")),
			"shot_location_is_presentation_only": true,
		},
	})
	if bool(event.get("metadata", {}).get("made", String(event.get("kind", "")) == "shot_made")):
		_emit(commands, "SHOW_SCORE_EFFECT", event, chunk, {
			"team_code": team_code,
			"player_id": shooter_id,
			"metadata": {
				"points": int(event.get("metadata", {}).get("shot_value", 0)),
				"score": event.get("score_after", {}).duplicate(true),
				"source": "authoritative_made_shot",
			},
		})


func _translate_rebound(event: Dictionary, chunk: Dictionary, commands: Array[Dictionary]) -> void:
	var rebounder = String(event.get("player_id", ""))
	var team_code = String(event.get("team_code", ""))
	var offensive = bool(event.get("metadata", {}).get("offensive", false))
	_emit_rebound_contest(event, chunk, rebounder, commands)
	_emit(commands, "REBOUND_BALL", event, chunk, {
		"team_code": team_code,
		"player_id": rebounder,
		"position": _position_for(rebounder, CourtSpaceScript.zone("PAINT", _attacks_left(team_code))),
		"metadata": event.metadata.duplicate(true),
	})
	if offensive:
		_emit_formation(commands, event, chunk, team_code, rebounder, "half_court",
			CourtSpaceScript.zone("PAINT", _attacks_left(team_code)))
	else:
		_emit_transition(commands, event, chunk, team_code, rebounder)
		_emit(commands, "TRANSITION_POSSESSION", event, chunk, {
			"team_code": team_code,
			"player_id": rebounder,
			"metadata": {"source": "authoritative_defensive_rebound"},
		})


func _emit_rebound_contest(
	event: Dictionary,
	chunk: Dictionary,
	rebounder: String,
	commands: Array[Dictionary]
) -> void:
	_sync_choreography_rosters()
	var phases: Array[Dictionary] = choreography_planner.plan_rebound_contest(
		state.active_player_ids,
		state.player_positions,
		rebounder,
		state.ball_position
	)
	for phase in phases:
		_emit(commands, "SET_FORMATION", event, chunk, {
			"team_code": String(event.get("team_code", "")),
			"presentation_only": true,
			"pacing_category": String(phase.get("pacing_category", "rebound_contest")),
			"metadata": {
				"formation": "rebound_contest",
				"phase": String(phase.get("phase", "rebound_contest")),
				"targets": phase.get("targets", []).duplicate(true),
				"presentation_only": true,
			},
		})


func _translate_free_throw(event: Dictionary, chunk: Dictionary, commands: Array[Dictionary]) -> void:
	var shooter = String(event.get("player_id", ""))
	var team_code = String(event.get("team_code", ""))
	var attacks_left = _attacks_left(team_code, int(event.get("period", state.period)))
	_emit_formation(commands, event, chunk, team_code, shooter, "free_throw", CourtSpaceScript.zone("FT_LINE", attacks_left))
	if not shooter.is_empty():
		_emit(commands, "SET_BALL_OWNER", event, chunk, {
			"team_code": team_code,
			"player_id": shooter,
			"presentation_only": true,
			"metadata": {"source": "authoritative_free_throw_shooter"},
		})
	_emit(commands, "SHOW_FREE_THROW", event, chunk, {
		"team_code": team_code,
		"player_id": shooter,
		"position": CourtSpaceScript.rim(attacks_left),
		"metadata": {
			"made": bool(event.get("metadata", {}).get("made", String(event.get("kind", "")) == "free_throw_made")),
			"attempt_number": int(event.get("metadata", {}).get("attempt_number", 0)),
			"total_attempts": int(event.get("metadata", {}).get("total_attempts", 0)),
			"authoritative_free_throw_event_id": String(event.get("event_id", "")),
		},
	})
	if bool(event.get("metadata", {}).get("made", String(event.get("kind", "")) == "free_throw_made")):
		_emit(commands, "SHOW_SCORE_EFFECT", event, chunk, {
			"team_code": team_code,
			"player_id": shooter,
			"metadata": {
				"points": 1,
				"score": event.get("score_after", {}).duplicate(true),
				"source": "authoritative_made_free_throw",
			},
		})


func _translate_inbound(event: Dictionary, chunk: Dictionary, commands: Array[Dictionary]) -> void:
	var team_code = String(event.get("team_code", event.get("possession_after", "")))
	if team_code.is_empty():
		team_code = String(event.get("metadata", {}).get("resulting_possession", ""))
	var attack_left = _attacks_left(team_code, int(event.get("period", state.period)))
	var inbounder = _active_player(team_code, "C")
	var receiver = _active_player(team_code, "PG")
	if receiver == inbounder:
		receiver = _active_player(team_code, "SG")
	var restart_spot = String(event.get("metadata", {}).get("restart_spot", ""))
	var inbound_position = CourtSpaceScript.inbound_zone("INBOUND", attack_left)
	if CourtSpaceScript.ZONES.has(restart_spot):
		inbound_position = CourtSpaceScript.zone(restart_spot, attack_left)
	if String(event.get("metadata", {}).get("restart_reason", "")) == "made-basket":
		_emit_inbound_transition(commands, event, chunk, team_code, inbounder, attack_left)
	var targets = _formation_targets(team_code, event, "inbound")
	_set_target(targets, inbounder, inbound_position)
	_set_target(targets, receiver, CourtSpaceScript.inbound_zone("INBOUND_MEET", attack_left))
	_emit(commands, "SET_FORMATION", event, chunk, {
		"team_code": team_code,
		"presentation_only": true,
		"metadata": {
			"formation": "inbound",
			"targets": targets,
			"presentation_only": true,
		},
	})
	_emit(commands, "SHOW_INBOUND", event, chunk, {
		"team_code": team_code,
		"player_id": inbounder,
		"secondary_player_id": receiver,
		"position": inbound_position,
		"presentation_only": true,
		"metadata": {
			"restart_reason": String(event.get("metadata", {}).get("restart_reason", "")),
			"restart_spot": restart_spot,
			"receiver_id": receiver,
			"participant_choices_are_presentation_only": true,
		},
	})
	if not inbounder.is_empty() and not receiver.is_empty():
		_emit(commands, "PASS_BALL", event, chunk, {
			"team_code": team_code,
			"player_id": inbounder,
			"secondary_player_id": receiver,
			"position": CourtSpaceScript.inbound_zone("INBOUND_MEET", attack_left),
			"presentation_only": true,
			"metadata": {"reason": "visual_inbound_delivery"},
		})
		if String(event.get("metadata", {}).get("restart_reason", "")) == "made-basket":
			_emit_inbound_transition_arrival(
				commands,
				event,
				chunk,
				team_code,
				inbounder,
				attack_left
			)
		_emit(commands, "PRESENTATION_BEAT", event, chunk, {
			"team_code": team_code,
			"presentation_only": true,
			"pacing_category": "catch_settle",
			"metadata": {"phase": "catch_settle", "presentation_only": true},
		})


func _emit_inbound_transition_arrival(
	commands: Array[Dictionary],
	event: Dictionary,
	chunk: Dictionary,
	team_code: String,
	inbounder: String,
	attacks_left: bool
) -> void:
	_sync_choreography_rosters()
	var phases: Array[Dictionary] = choreography_planner.plan_transition(
		team_code,
		attacks_left,
		inbounder
	)
	if phases.size() < 2:
		return
	var phase: Dictionary = phases[1]
	_emit(commands, "SET_FORMATION", event, chunk, {
		"team_code": team_code,
		"presentation_only": true,
		"pacing_category": "transition_arrive",
		"metadata": {
			"formation": "transition",
			"phase": "transition_arrival",
			"targets": phase.get("targets", []).duplicate(true),
			"presentation_only": true,
		},
	})


func _emit_inbound_transition(
	commands: Array[Dictionary],
	event: Dictionary,
	chunk: Dictionary,
	team_code: String,
	inbounder: String,
	attacks_left: bool
) -> void:
	_sync_choreography_rosters()
	var phases: Array[Dictionary] = choreography_planner.plan_transition(
		team_code,
		attacks_left,
		inbounder
	)
	if phases.is_empty():
		return
	var phase: Dictionary = phases[0]
	_emit(commands, "SET_FORMATION", event, chunk, {
		"team_code": team_code,
		"presentation_only": true,
		"pacing_category": "transition_run",
		"metadata": {
			"formation": "transition",
			"phase": "transition_run",
			"targets": phase.get("targets", []).duplicate(true),
			"presentation_only": true,
		},
	})


func _emit_formation(
	commands: Array[Dictionary],
	event: Dictionary,
	chunk: Dictionary,
	offense_team: String,
	focus_player: String,
	formation: String,
	focus_position: Vector2 = Vector2(-1.0, -1.0)
) -> void:
	var targets = _formation_targets(offense_team, event, formation)
	if not focus_player.is_empty() and focus_position.x >= 0.0:
		_set_target(targets, focus_player, focus_position)
	_emit(commands, "SET_FORMATION", event, chunk, {
		"team_code": offense_team,
		"presentation_only": true,
		"metadata": {
			"formation": formation,
			"targets": targets,
			"presentation_only": true,
		},
	})


func _emit_choreography(
	commands: Array[Dictionary],
	event: Dictionary,
	chunk: Dictionary,
	offense_team: String,
	attacks_left: bool,
	shot_position: Vector2
) -> void:
	_sync_choreography_rosters()
	var phases: Array[Dictionary] = choreography_planner.plan_shot(
		event, offense_team, attacks_left, shot_position
	)
	if phases.is_empty():
		unsupported_events.append({
			"event_id": String(event.get("event_id", "")),
			"kind": String(event.get("kind", "")),
			"chunk_id": String(chunk.get("chunk_id", "")),
			"reason": "Could not plan shot choreography without both active lineups.",
		})
		return
	for phase in phases:
		_emit(commands, "SET_FORMATION", event, chunk, {
			"team_code": offense_team,
			"presentation_only": true,
			"pacing_category": String(phase.get("pacing_category", "action_development")),
			"metadata": {
				"formation": "action",
				"phase": String(phase.get("phase", "")),
				"targets": phase.get("targets", []).duplicate(true),
				"presentation_only": true,
			},
		})


func _emit_transition(
	commands: Array[Dictionary],
	event: Dictionary,
	chunk: Dictionary,
	team_code: String,
	rebounder_id: String
) -> void:
	_sync_choreography_rosters()
	var attacks_left = _attacks_left(team_code, int(event.get("period", state.period)))
	var phases: Array[Dictionary] = choreography_planner.plan_transition(
		team_code, attacks_left, rebounder_id
	)
	if phases.is_empty():
		unsupported_events.append({
			"event_id": String(event.get("event_id", "")),
			"kind": String(event.get("kind", "")),
			"chunk_id": String(chunk.get("chunk_id", "")),
			"reason": "Could not plan transition choreography without both active lineups.",
		})
		return
	for phase in phases:
		_emit(commands, "SET_FORMATION", event, chunk, {
			"team_code": team_code,
			"presentation_only": true,
			"pacing_category": String(phase.get("pacing_category", "transition_run")),
			"metadata": {
				"formation": "transition",
				"phase": String(phase.get("phase", "")),
				"targets": phase.get("targets", []).duplicate(true),
				"presentation_only": true,
			},
		})


func _formation_targets(
	offense_team: String,
	event: Dictionary,
	formation: String
) -> Array[Dictionary]:
	var targets: Array[Dictionary] = []
	var defense_team = state.away_team_code if offense_team == state.home_team_code else state.home_team_code
	var offense_attacks_left = _attacks_left(offense_team, int(event.get("period", state.period)))
	var offense_positions: Dictionary = {}
	var offense_ids: Array = state.active_player_ids.get(offense_team, [])
	for index in range(offense_ids.size()):
		var player_id = String(offense_ids[index])
		var info: Dictionary = state.player_metadata.get(player_id, {})
		var slot = String(info.get("slot", "PG"))
		var position = CourtSpaceScript.zone(String(CourtSpaceScript.SLOT_ZONES.get(slot, "TOP")), offense_attacks_left)
		position = _space_target(position, index)
		offense_positions[player_id] = position
		targets.append(_target(player_id, position))
	var defense_ids: Array = state.active_player_ids.get(defense_team, [])
	for index in range(defense_ids.size()):
		var player_id = String(defense_ids[index])
		var info: Dictionary = state.player_metadata.get(player_id, {})
		var slot = String(info.get("slot", "PG"))
		var matchup = _matchup_position(slot, offense_ids, offense_positions)
		var rim = CourtSpaceScript.rim(offense_attacks_left)
		var lateral = (1.0 if index % 2 == 0 else -1.0) * 0.014
		targets.append(_target(player_id, CourtSpaceScript.defender_position(matchup, rim, lateral)))
	if formation == "transition":
		for target in targets:
			var id = String(target.get("player_id", ""))
			var info: Dictionary = state.player_metadata.get(id, {})
			if String(info.get("team_code", "")) == offense_team:
				var shift = CourtSpaceScript.zone("BACK_CENTER", offense_attacks_left)
				var lane = float(index_of(offense_ids, id) - 2) * 0.14
				target.position = _point_data(Vector2(shift.x, clampf(shift.y + lane, 0.05, 0.95)))
	return targets


func _sync_choreography_rosters() -> void:
	choreography_planner.configure(
		state.active_player_ids, state.player_metadata, coaching_by_team
	)


func _opening_targets(event: Dictionary) -> Array[Dictionary]:
	var targets: Array[Dictionary] = []
	var participants: Array = event.get("metadata", {}).get("participant_ids", [])
	var participant_teams: Array = event.get("metadata", {}).get("participant_team_codes", [])
	var participant_by_id: Dictionary = {}
	for index in range(mini(participants.size(), participant_teams.size())):
		participant_by_id[String(participants[index])] = String(participant_teams[index])
	var ring_spots = [
		Vector2(0.5, 0.28), Vector2(0.5, 0.72), Vector2(0.38, 0.38),
		Vector2(0.38, 0.62), Vector2(0.62, 0.38), Vector2(0.62, 0.62),
		Vector2(0.5, 0.17), Vector2(0.5, 0.83),
	]
	var ring_index = 0
	for team_code in [state.home_team_code, state.away_team_code]:
		var fallback_jumper = _active_player(team_code, "C")
		for player_id_value in state.active_player_ids.get(team_code, []):
			var player_id = String(player_id_value)
			var position = ring_spots[posmod(ring_index, ring_spots.size())]
			if participant_by_id.get(player_id, "") == team_code \
			or (participant_by_id.is_empty() and player_id == fallback_jumper):
				position = CourtSpaceScript.zone("CENTER_JUMP_A" if team_code == state.home_team_code else "CENTER_JUMP_B")
			targets.append(_target(player_id, position))
			ring_index += 1
	return targets


func _jump_targets(event: Dictionary) -> Array[Dictionary]:
	var participants: Array = event.get("metadata", {}).get("participant_ids", [])
	var participant_teams: Array = event.get("metadata", {}).get("participant_team_codes", [])
	var participant_by_id: Dictionary = {}
	for index in range(mini(participants.size(), participant_teams.size())):
		participant_by_id[String(participants[index])] = String(participant_teams[index])
	var targets: Array[Dictionary] = []
	for team_code in [state.home_team_code, state.away_team_code]:
		for player_id_value in state.active_player_ids.get(team_code, []):
			var player_id = String(player_id_value)
			var position: Vector2 = state.player_positions.get(player_id, CourtSpaceScript.zone("CENTER"))
			if participant_by_id.has(player_id):
				position = CourtSpaceScript.zone(
					"CENTER_JUMP_A" if team_code == state.home_team_code else "CENTER_JUMP_B"
				)
			targets.append(_target(player_id, position))
	return targets


func _jump_winner_player(event: Dictionary) -> String:
	var participants: Array = event.get("metadata", {}).get("participant_ids", [])
	var participant_teams: Array = event.get("metadata", {}).get("participant_team_codes", [])
	var winner = String(event.get("team_code", ""))
	for index in range(mini(participants.size(), participant_teams.size())):
		if String(participant_teams[index]) == winner:
			return String(participants[index])
	return _active_player(winner, "C")


func _active_player(team_code: String, preferred_slot: String) -> String:
	var ids: Array = state.active_player_ids.get(team_code, [])
	for player_id_value in ids:
		var player_id = String(player_id_value)
		if String(state.player_metadata.get(player_id, {}).get("slot", "")) == preferred_slot:
			return player_id
	if ids.is_empty():
		return ""
	var sorted = ids.duplicate()
	sorted.sort()
	return String(sorted[0])


func _matchup_position(slot: String, offense_ids: Array, positions: Dictionary) -> Vector2:
	for player_id_value in offense_ids:
		var player_id = String(player_id_value)
		if String(state.player_metadata.get(player_id, {}).get("slot", "")) == slot:
			return positions.get(player_id, CourtSpaceScript.zone("TOP"))
	return CourtSpaceScript.zone("TOP")


func _attacks_left(team_code: String, period: int = -1) -> bool:
	var current_period = period if period > 0 else state.period
	var home_attacks_left = current_period <= 2
	return home_attacks_left if team_code == state.home_team_code else not home_attacks_left


func _position_for(player_id: String, fallback: Vector2) -> Vector2:
	return state.player_positions.get(player_id, fallback)


func _space_target(position: Vector2, index: int) -> Vector2:
	var adjusted = position
	adjusted.y += (float(index % 2) * 2.0 - 1.0) * 0.012
	return Vector2(clampf(adjusted.x, 0.02, 0.98), clampf(adjusted.y, 0.03, 0.97))


func _target(player_id: String, position: Vector2) -> Dictionary:
	return {"player_id": player_id, "position": _point_data(position)}


func _set_target(targets: Array[Dictionary], player_id: String, position: Vector2) -> void:
	if player_id.is_empty():
		return
	for target in targets:
		if String(target.get("player_id", "")) == player_id:
			target["position"] = _point_data(position)
			return
	targets.append(_target(player_id, position))


func _emit(
	commands: Array[Dictionary],
	kind: String,
	event: Dictionary,
	chunk: Dictionary,
	fields: Dictionary
) -> void:
	var command = CommandScript.new()
	command.kind = kind
	command.event_id = String(event.get("event_id", ""))
	command.event_sequence = int(event.get("sequence", -1))
	command.chunk_id = String(chunk.get("chunk_id", ""))
	command.chunk_sequence = int(chunk.get("sequence", -1))
	command.team_code = String(fields.get("team_code", event.get("team_code", "")))
	command.player_id = String(fields.get("player_id", ""))
	command.secondary_player_id = String(fields.get("secondary_player_id", ""))
	command.pacing_category = String(fields.get(
		"pacing_category",
		_pacing_category(kind, fields.get("metadata", {}))
	))
	command.duration_seconds = PacingProfileScript.duration(command.pacing_category)
	command.presentation_only = bool(fields.get("presentation_only", false))
	if fields.has("position"):
		command.position = fields.position
	command.metadata = fields.get("metadata", {}).duplicate(true)
	var serialized = command.to_dictionary()
	commands.append(serialized)
	if kind != "RECONCILE":
		state.apply_command(serialized)


func _pacing_category(kind: String, metadata_value) -> String:
	var metadata: Dictionary = metadata_value if metadata_value is Dictionary else {}
	if kind == "SET_FORMATION":
		var phase = String(metadata.get("phase", ""))
		if not phase.is_empty():
			match phase:
				"spacing": return "formation_settle"
				"screen_approach": return "screen_approach"
				"transition_run": return "transition_run"
				"transition_arrival": return "transition_arrive"
				"rebound_contest": return "rebound_contest"
				"shot_setup": return "shot_setup"
				"development", "setup", "pnr", "post", "screen", "drive", "iso":
					return "action_development"
		match String(metadata.get("formation", "")):
			"inbound": return "inbound_setup"
			"free_throw": return "free_throw_setup"
			_: return "formation_settle"
	match kind:
		"PASS_BALL": return "pass_flight"
		"SHOOT_BALL": return "shot_flight"
		"SHOW_FREE_THROW": return "free_throw_result"
		"REBOUND_BALL": return "rebound_secure"
		"SHOW_INBOUND": return "inbound_setup"
		"SHOW_JUMP_BALL": return "formation_settle"
	return "micro_adjustment"


func _point_data(point: Vector2) -> Dictionary:
	return {"x": point.x, "y": point.y}


func _encode_state(value: Dictionary) -> Dictionary:
	var result = value.duplicate(true)
	return result


func index_of(values: Array, value: String) -> int:
	return values.find(value)


func _chunk_contains_kind(chunk: Dictionary, expected_kind: String) -> bool:
	for event_value in chunk.get("events", []):
		if String(event_value.get("kind", "")) == expected_kind:
			return true
	return false
