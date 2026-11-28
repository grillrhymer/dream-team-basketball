class_name PresentationCuePlanner
extends RefCounted

var home_team_code: String = ""
var away_team_code: String = ""
var team_details: Dictionary = {}


func configure(home_code: String, away_code: String, teams: Dictionary) -> void:
	home_team_code = home_code
	away_team_code = away_code
	team_details = teams.duplicate(true)


func plan_chunk(
	chunk: Dictionary,
	snapshot: Dictionary,
	broadcast_packages: Array[Dictionary],
	previous_score: Dictionary,
	presentation_commands: Array[Dictionary]
) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var packages_by_event: Dictionary = {}
	var commands_by_event: Dictionary = {}
	for package in broadcast_packages:
		var event_id = String(package.get("event_id", ""))
		if not event_id.is_empty():
			packages_by_event[event_id] = package
	for command in presentation_commands:
		var event_id = String(command.get("event_id", ""))
		if event_id.is_empty():
			continue
		if not commands_by_event.has(event_id):
			commands_by_event[event_id] = []
		commands_by_event[event_id].append(command)

	var score_before = previous_score.duplicate(true)
	for event_value in chunk.get("events", []):
		var event: Dictionary = event_value
		var event_id = String(event.get("event_id", ""))
		var kind = String(event.get("kind", ""))
		for command_value in commands_by_event.get(event_id, []):
			var command: Dictionary = command_value
			var command_cue = _presentation_command_cue(command, snapshot)
			if not command_cue.is_empty():
				result.append(command_cue)

		var package: Dictionary = packages_by_event.get(event_id, {})
		var cue = _event_cue(event, snapshot, package, score_before)
		result.append(cue)
		var score_after: Dictionary = event.get("score_after", {})
		if not score_after.is_empty():
			score_before = score_after.duplicate(true)
	return result


func _event_cue(
	event: Dictionary,
	snapshot: Dictionary,
	package: Dictionary,
	score_before: Dictionary
) -> Dictionary:
	var kind = String(event.get("kind", ""))
	var event_id = String(event.get("event_id", ""))
	var metadata: Dictionary = event.get("metadata", {})
	var team_code = String(event.get("team_code", ""))
	var camera_state = _camera_state(kind, snapshot)
	var audio_cues: Array[String] = []
	var effect = ""
	var track_ball = false
	var crowd_level = "ambient"
	var crowd_team_code = ""
	var crowd_bias = "neutral"

	match kind:
		"shot_made":
			audio_cues.append("shot_release")
			audio_cues.append("basket_made")
			var points = int(metadata.get("shot_value", 0))
			effect = "made_three" if points == 3 else "made_basket"
			track_ball = true
			crowd_team_code = team_code
			crowd_level = "major" if team_code == home_team_code and points == 3 else (
				"strong" if team_code == home_team_code else "mild"
			)
			crowd_bias = "home" if team_code == home_team_code else "visitor"
		"shot_missed":
			audio_cues.append("shot_release")
			audio_cues.append("shot_missed")
			effect = "shot_missed"
			track_ball = true
			crowd_team_code = home_team_code
			crowd_level = "mild" if team_code != home_team_code else "ambient"
			crowd_bias = "home"
		"free_throw_made":
			audio_cues.append("free_throw_made")
			effect = "free_throw_made"
			camera_state = "FREE_THROW"
			crowd_team_code = team_code
			crowd_level = "mild" if team_code == home_team_code else "subdued"
			crowd_bias = "home" if team_code == home_team_code else "visitor"
		"free_throw_missed":
			audio_cues.append("free_throw_missed")
			effect = "free_throw_missed"
			camera_state = "FREE_THROW"
		"foul":
			audio_cues.append("whistle")
			effect = "foul"
			camera_state = "STOPPAGE"
			crowd_team_code = home_team_code
			crowd_level = "mild" if team_code != home_team_code else "ambient"
			crowd_bias = "home"
		"shot_clock_violation":
			audio_cues.append("whistle")
			audio_cues.append("shot_clock_buzzer")
			effect = "stoppage"
			camera_state = "STOPPAGE"
		"block":
			audio_cues.append("block")
			effect = "block"
			track_ball = true
			crowd_team_code = team_code
			crowd_level = "strong" if team_code == home_team_code else "mild"
			crowd_bias = "home" if team_code == home_team_code else "visitor"
		"steal":
			audio_cues.append("steal")
			effect = "steal"
			track_ball = true
			crowd_team_code = team_code
			crowd_level = "strong" if team_code == home_team_code else "mild"
			crowd_bias = "home" if team_code == home_team_code else "visitor"
		"rebound":
			audio_cues.append("rebound")
		"timeout":
			audio_cues.append("timeout_signal")
			camera_state = "STOPPAGE"
			crowd_team_code = home_team_code
			crowd_level = "mild" if team_code == home_team_code else "ambient"
			crowd_bias = "home"
		"period_start":
			camera_state = "TRANSITION"
		"jump_ball":
			camera_state = "JUMP_BALL"
		"inbound", "restart":
			camera_state = "INBOUND"
		"timeout_resume":
			camera_state = "LIVE_PLAY"
		"period_end":
			audio_cues.append("period_horn")
			effect = "period_end"
			camera_state = "PERIOD_BREAK"
			crowd_team_code = home_team_code
			crowd_level = "mild"
			crowd_bias = "home"
		"overtime_start":
			effect = "overtime"
			camera_state = "JUMP_BALL"
			crowd_team_code = home_team_code
			crowd_level = "major"
			crowd_bias = "home"
		"game_final":
			audio_cues.append("game_final_horn")
			effect = "game_final"
			camera_state = "GAME_FINAL"
			crowd_team_code = String(metadata.get("winner_team_code", ""))
			crowd_level = "major" if crowd_team_code == home_team_code else "mild"
			crowd_bias = "home" if crowd_team_code == home_team_code else "visitor"
		"player_disqualified":
			effect = "foul_out"
			camera_state = "STOPPAGE"
		"turnover":
			camera_state = "LIVE_PLAY"
			track_ball = true

	var score_context = _score_context(score_before, event.get("score_after", {}))
	var package_kind = String(package.get("kind", ""))
	if kind == "shot_made" and score_context == "lead_change":
		effect = "lead_change"
	elif kind == "shot_made" and score_context == "tie":
		effect = "tie_basket"

	return {
		"cue_id": event_id if not event_id.is_empty() else kind,
		"event_id": event_id,
		"sequence": int(event.get("sequence", -1)),
		"source_kind": kind,
		"team_code": team_code,
		"authoritative": true,
		"presentation_only": false,
		"audio_cues": audio_cues,
		"camera_state": camera_state,
		"track_ball": track_ball,
		"crowd_level": crowd_level,
		"crowd_team_code": crowd_team_code,
		"crowd_bias": crowd_bias,
		"effect": effect,
		"score_context": score_context,
		"broadcast_package_kind": package_kind,
		"team_color": _team_color(crowd_team_code),
	}


func _presentation_command_cue(command: Dictionary, snapshot: Dictionary) -> Dictionary:
	if not bool(command.get("presentation_only", false)) \
	or String(command.get("kind", "")) != "PASS_BALL":
		return {}
	var metadata: Dictionary = command.get("metadata", {})
	var reason = String(metadata.get("reason", ""))
	if reason not in ["visual_assist_connection", "visual_inbound_delivery"]:
		return {}
	return {
		"cue_id": String(command.get("event_id", "")) + ":visual_pass",
		"event_id": String(command.get("event_id", "")),
		"sequence": int(command.get("event_sequence", -1)),
		"source_kind": "visual_pass",
		"team_code": String(command.get("team_code", "")),
		"authoritative": false,
		"presentation_only": true,
		"audio_cues": ["presentation_pass", "presentation_catch"],
		"camera_state": "",
		"track_ball": false,
		"crowd_level": "ambient",
		"crowd_team_code": "",
		"crowd_bias": "neutral",
		"effect": "",
		"score_context": "",
		"broadcast_package_kind": "",
		"team_color": "",
		"presentation_reason": reason,
		"snapshot_flow": String(snapshot.get("flow", "")),
	}


func _camera_state(kind: String, snapshot: Dictionary) -> String:
	match kind:
		"period_start": return "TRANSITION"
		"jump_ball": return "JUMP_BALL"
		"shot_made", "shot_missed", "rebound", "block", "steal", "turnover":
			return "LIVE_PLAY"
		"free_throw_made", "free_throw_missed": return "FREE_THROW"
		"inbound", "restart": return "INBOUND"
		"timeout", "foul", "shot_clock_violation", "player_disqualified":
			return "STOPPAGE"
		"period_end": return "PERIOD_BREAK"
		"overtime_start": return "JUMP_BALL"
		"game_final": return "GAME_FINAL"
		"timeout_resume": return "LIVE_PLAY"
	var flow = String(snapshot.get("flow", ""))
	if bool(snapshot.get("final", false)) or flow == "GAME_FINAL":
		return "GAME_FINAL"
	if flow == "FREE_THROW_PENDING":
		return "FREE_THROW"
	if flow == "THROW_IN_PENDING":
		return "INBOUND"
	if flow == "PERIOD_END" or flow == "HALFTIME":
		return "PERIOD_BREAK"
	if flow == "LIVE_BALL":
		return "LIVE_PLAY"
	return "STOPPAGE"


func _score_context(score_before: Dictionary, score_after_value) -> String:
	if not score_after_value is Dictionary or score_after_value.is_empty():
		return ""
	var home_before = int(score_before.get(home_team_code, 0))
	var away_before = int(score_before.get(away_team_code, 0))
	var home_after = int(score_after_value.get(home_team_code, home_before))
	var away_after = int(score_after_value.get(away_team_code, away_before))
	var prior_margin = home_before - away_before
	var current_margin = home_after - away_after
	if current_margin == 0:
		return "tie" if prior_margin != 0 else ""
	if prior_margin * current_margin < 0:
		return "lead_change"
	return ""


func _team_color(team_code: String) -> String:
	if team_code.is_empty():
		return "#b7c8dc"
	var details: Dictionary = team_details.get(team_code, {})
	var color = details.get("primary_color", details.get("color", "#b7c8dc"))
	return color.to_html(false) if color is Color else String(color)
