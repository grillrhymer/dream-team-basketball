class_name BroadcastPresentationPlanner
extends RefCounted

const PacingProfileScript = preload("res://game/presentation/presentation_pacing_profile.gd")

var player_metadata: Dictionary = {}
var team_details: Dictionary = {}


func configure(metadata: Dictionary, teams: Dictionary) -> void:
	player_metadata = metadata.duplicate(true)
	team_details = teams.duplicate(true)


func plan_chunk(chunk: Dictionary, box_score) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for event_value in chunk.get("events", []):
		var event: Dictionary = event_value
		var package = plan_event(event, box_score)
		if not package.is_empty():
			result.append(package)
	return result


func plan_event(event: Dictionary, box_score = null) -> Dictionary:
	var kind = String(event.get("kind", ""))
	var metadata: Dictionary = event.get("metadata", {})
	var team_code = String(event.get("team_code", ""))
	if team_code.is_empty():
		team_code = String(metadata.get("resulting_possession", ""))
	var player_id = String(event.get("player_id", ""))
	var secondary_id = String(event.get("secondary_player_id", ""))
	var player_name = _player_name(player_id)
	var team_name = _team_name(team_code)
	var title = ""
	var detail = ""
	var duration_class = "micro"
	var keep_visible = false
	var stat_line = ""

	match kind:
		"shot_made":
			var points = int(metadata.get("shot_value", 0))
			title = "%s  +%d" % [player_name, points] if points > 0 else player_name
			detail = "THREE POINTER" if points == 3 else "MADE BASKET"
			if not secondary_id.is_empty():
				detail += "  ·  Assist: " + _player_name(secondary_id)
			duration_class = "standard"
			stat_line = _stat_line(box_score, team_code, player_id)
			kind = "made_three" if points == 3 else "made_basket"
		"rebound":
			if not bool(metadata.get("offensive", false)):
				return {}
			title = player_name + "  ·  OFFENSIVE REBOUND"
			detail = team_name
			duration_class = "micro"
			stat_line = _stat_line(box_score, team_code, player_id)
			kind = "offensive_rebound"
		"steal":
			title = player_name + "  ·  STEAL"
			detail = team_name
			stat_line = _stat_line(box_score, team_code, player_id)
			kind = "steal"
		"block":
			title = player_name + "  ·  BLOCK"
			detail = "On " + _player_name(secondary_id) if not secondary_id.is_empty() else team_name
			stat_line = _stat_line(box_score, team_code, player_id)
			kind = "block"
		"turnover":
			title = player_name + "  ·  TURNOVER"
			detail = String(metadata.get("turnover_type", ""))
			kind = "turnover"
		"jump_ball":
			title = "OPENING TIP"
			detail = "Possession awarded to " + team_name
			kind = "opening_jump"
		"foul":
			title = String(metadata.get("foul_type", "Foul")).replace("_", " ").to_upper()
			detail = "Foul by " + player_name
			if not secondary_id.is_empty():
				detail += "  ·  On " + _player_name(secondary_id)
			var awarded = int(metadata.get("free_throws_awarded", 0))
			if awarded > 0:
				detail += "  ·  %d FT%s" % [awarded, "" if awarded == 1 else "s"]
			if bool(metadata.get("penalty_in_effect", false)):
				detail += "  ·  BONUS"
			duration_class = "stoppage"
			stat_line = "Player fouls: %d  ·  Team fouls: %d" % [
				int(metadata.get("player_foul_total_after", 0)),
				int(metadata.get("team_foul_count_after", 0)),
			]
			kind = "foul"
		"player_disqualified":
			title = player_name + "  ·  FOUL OUT"
			detail = "Disqualified by the authoritative game state."
			duration_class = "stoppage"
			stat_line = "Player fouls: %d" % int(metadata.get("foul_total", 0))
			kind = "foul_out"
		"free_throw_made", "free_throw_missed":
			var made = kind == "free_throw_made" and bool(metadata.get("made", true))
			title = player_name + ("  ·  FREE THROW MADE" if made else "  ·  FREE THROW MISSED")
			var attempt = int(metadata.get("attempt_number", 0))
			var total = int(metadata.get("total_attempts", 0))
			detail = "%s  ·  %s" % [
				team_name,
				"Attempt %d of %d" % [attempt, total] if attempt > 0 and total > 0 else "Free throw",
			]
			duration_class = "stoppage"
			stat_line = _stat_line(box_score, team_code, player_id)
			kind = "free_throw"
		"substitution":
			title = "SUBSTITUTION  ·  " + team_name
			detail = "%s out  /  %s in" % [_player_name(player_id), _player_name(secondary_id)]
			duration_class = "stoppage"
			kind = "substitution"
		"timeout":
			title = team_name + "  ·  TIMEOUT"
			detail = "%s  ·  %s  ·  %s" % [
				_score_text(event.get("score_after", {})),
				"Q%d" % int(event.get("period", 0)),
				_clock_text(float(event.get("game_clock_seconds", 0.0))),
			]
			var timeouts_used = _timeout_usage_total(
				metadata.get("regulation_timeouts_used_after", 0)
			)
			stat_line = "TIMEOUTS USED  ·  %d" % timeouts_used
			duration_class = "stoppage"
			keep_visible = true
			kind = "timeout"
		"inbound", "restart":
			title = "BALL IN PLAY"
			detail = team_name + "  ·  " + String(metadata.get("restart_spot", "Restart"))
			duration_class = "micro"
			kind = "inbound"
		"period_end":
			title = "END OF PERIOD"
			detail = "Q%d  ·  %s" % [
				int(metadata.get("completed_period", event.get("period", 0))),
				_score_text(event.get("score_after", {})),
			]
			duration_class = "structural"
			keep_visible = true
			kind = "period_end"
		"overtime_start":
			var overtime_number = int(metadata.get("overtime_number", 1))
			title = _overtime_label(overtime_number)
			detail = "OVERTIME  ·  " + _score_text(event.get("score_after", {}))
			duration_class = "structural"
			keep_visible = true
			kind = "overtime"
		"game_final":
			var winner = String(metadata.get("winner_team_code", ""))
			title = "FINAL  ·  " + _team_name(winner)
			detail = _score_text(event.get("score_after", {}))
			duration_class = "structural"
			keep_visible = true
			kind = "game_final"
		_:
			return {}

	var team = team_details.get(team_code, {})
	var color = team.get("primary_color", team.get("color", "#d0d7e0"))
	if color is Color:
		color = color.to_html(false)
	return {
		"kind": kind,
		"source_event_kind": String(event.get("kind", "")),
		"event_id": String(event.get("event_id", "")),
		"event_sequence": int(event.get("sequence", -1)),
		"team_code": team_code,
		"team_name": team_name,
		"team_color": String(color),
		"player_id": player_id,
		"player_name": player_name,
		"secondary_player_id": secondary_id,
		"title": title,
		"detail": detail,
		"stat_line": stat_line,
		"score_after": (event.get("score_after", {}) as Dictionary).duplicate(true),
		"period": int(event.get("period", 0)),
		"game_clock_seconds": float(event.get("game_clock_seconds", 0.0)),
		"duration_class": duration_class,
		"duration_seconds": PacingProfileScript.duration(
			PacingProfileScript.broadcast_category(duration_class)
		),
		"keep_visible": keep_visible,
	}


func _player_name(player_id: String) -> String:
	if player_id.is_empty():
		return "Player"
	return String(player_metadata.get(player_id, {}).get("display_name", player_id))


func _team_name(team_code: String) -> String:
	if team_code.is_empty():
		return "PFA"
	return String(team_details.get(team_code, {}).get("name", team_code))


func _stat_line(box_score, team_code: String, player_id: String) -> String:
	if box_score == null or team_code.is_empty() or player_id.is_empty():
		return ""
	var line: Dictionary = box_score.line(team_code, player_id)
	if line.is_empty():
		return ""
	return "PTS %d  ·  REB %d  ·  AST %d  ·  STL %d  ·  BLK %d" % [
		int(line.get("points", 0)),
		int(line.get("rebounds", 0)),
		int(line.get("assists", 0)),
		int(line.get("steals", 0)),
		int(line.get("blocks", 0)),
	]


func _score_text(score: Dictionary) -> String:
	if score.is_empty():
		return ""
	var codes: Array = score.keys()
	codes.sort()
	if codes.size() < 2:
		return str(score[codes[0]]) if not codes.is_empty() else ""
	return "%s %d  –  %s %d" % [
		String(codes[0]), int(score[codes[0]]),
		String(codes[1]), int(score[codes[1]]),
	]


func _overtime_label(number: int) -> String:
	if number <= 1:
		return "OVERTIME"
	if number == 2:
		return "2OT"
	if number == 3:
		return "3OT"
	return "%dOT" % number


func _clock_text(seconds: float) -> String:
	var safe_seconds = maxf(0.0, seconds)
	var whole = int(floor(safe_seconds))
	return "%d:%02d" % [int(whole / 60), whole % 60]


func _timeout_usage_total(value: Variant) -> int:
	if value is Dictionary:
		var total = 0
		for category in ["regulation", "fourth", "late_fourth", "overtime"]:
			total += int(value.get(category, 0))
		return total
	if value is int or value is float:
		return int(value)
	push_error("Unsupported timeout usage metadata: " + type_string(typeof(value)))
	return 0
