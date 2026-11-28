class_name CourtSurface
extends Control

const PlayerMarkerScript = preload("res://game/presentation/player_marker.gd")
const BallPresenterScript = preload("res://game/presentation/ball_presenter.gd")
const RefereeCrewPresenterScript = preload("res://game/presentation/referee_crew_presenter.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const NAMEPLATE_OFFSETS := [
	Vector2.ZERO, Vector2(0.0, -24.0), Vector2(0.0, 24.0),
	Vector2(-46.0, -18.0), Vector2(46.0, -18.0),
	Vector2(-46.0, 18.0), Vector2(46.0, 18.0),
	Vector2(0.0, -46.0), Vector2(0.0, 46.0),
	Vector2(-92.0, 0.0), Vector2(92.0, 0.0),
	Vector2(-92.0, -24.0), Vector2(92.0, -24.0),
	Vector2(-92.0, 24.0), Vector2(92.0, 24.0),
	Vector2(-46.0, -48.0), Vector2(46.0, -48.0),
	Vector2(-46.0, 48.0), Vector2(46.0, 48.0),
	Vector2(0.0, -72.0), Vector2(0.0, 72.0),
]

var home_team_code: String = ""
var away_team_code: String = ""
var team_colors: Dictionary = {}
var team_accent_colors: Dictionary = {}
var player_metadata: Dictionary = {}
var active_player_ids: Dictionary = {}
var player_positions: Dictionary = {}
var player_markers: Array = []
var marker_by_id: Dictionary = {}
var ball_presenter
var ball_position: Vector2 = Vector2(0.5, 0.5)
var score: Dictionary = {}
var period: int = 0
var game_clock_seconds: float = 0.0
var shot_clock_seconds: float = 0.0
var possession_team_code: String = ""
var flow: String = "PRE_GAME"
var current_event_kind: String = ""
var winner_team_code: String = ""
var court_artwork: Texture2D
var court_artwork_source_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0)
var court_artwork_code: String = ""
var court_color: Color = Color("#b37b4c")
var court_line_color: Color = Color("#f5ead8")
var center_court_logo: Texture2D
var featured_player_ids: Dictionary = {}
var defensive_focus_player_ids: Dictionary = {}
var referee_crew


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(620.0, 330.0)
	_create_presenters()
	queue_redraw()


func initialize(
	home_code: String,
	away_code: String,
	colors: Dictionary,
	metadata: Dictionary,
	initial_snapshot: Dictionary,
	accent_colors: Dictionary = {}
) -> void:
	home_team_code = home_code
	away_team_code = away_code
	team_colors = colors.duplicate(true)
	team_accent_colors = accent_colors.duplicate(true)
	player_metadata = metadata.duplicate(true)
	_create_presenters()
	apply_snapshot(initial_snapshot)


func set_court_artwork(texture: Texture2D, source_rect: Rect2, franchise_code: String) -> void:
	court_artwork = texture
	court_artwork_source_rect = source_rect
	court_artwork_code = franchise_code
	queue_redraw()


func set_presentation_identity(
	primary_color: Color,
	accent_color: Color,
	logo: Texture2D
) -> void:
	court_color = Color("#b37b4c").lerp(primary_color, 0.12)
	court_line_color = Color("#f5ead8").lerp(accent_color, 0.18)
	center_court_logo = logo
	queue_redraw()


func set_coaching_highlights(featured_ids: Array, focus_ids: Array) -> void:
	featured_player_ids.clear()
	defensive_focus_player_ids.clear()
	for player_id in featured_ids:
		featured_player_ids[String(player_id)] = true
	for player_id in focus_ids:
		defensive_focus_player_ids[String(player_id)] = true
	_refresh_coaching_highlights()


func apply_command(command: Dictionary, immediate: bool = true) -> void:
	current_event_kind = String(command.get("kind", current_event_kind))
	match String(command.get("kind", "")):
		"SET_FORMATION":
			for target in command.get("metadata", {}).get("targets", []):
				set_player_position(
					String(target.get("player_id", "")),
					_decode_point(target.get("position", {}))
				)
		"MOVE_PLAYER":
			set_player_position(String(command.get("player_id", "")), _decode_point(command.get("position", {})))
		"SET_BALL_OWNER":
			set_ball_owner(String(command.get("player_id", "")))
		"PASS_BALL":
			var receiver = String(command.get("secondary_player_id", ""))
			if not receiver.is_empty():
				set_ball_owner(receiver)
			else:
				set_ball_position(_decode_point(command.get("position", {})))
		"SHOOT_BALL", "SHOW_FREE_THROW":
			set_ball_owner("")
			set_ball_position(_decode_point(command.get("position", {})))
			ball_presenter.set_state("made" if bool(command.get("metadata", {}).get("made", false)) else "flight")
		"SHOW_JUMP_BALL":
			set_ball_owner("")
			set_ball_position(_decode_point(command.get("position", {})))
			ball_presenter.set_state("jump_ball")
		"REBOUND_BALL":
			set_ball_position(_decode_point(command.get("position", {})))
			set_ball_owner(String(command.get("player_id", "")))
		"TURNOVER", "BLOCK", "LOOSE_BALL":
			set_ball_owner("")
			if command.has("position"):
				set_ball_position(_decode_point(command.get("position", {})))
			ball_presenter.set_state("loose")
		"SHOW_INBOUND":
			set_ball_owner("")
			set_ball_position(_decode_point(command.get("position", {})))
			ball_presenter.set_state("inbound")
		"SUBSTITUTE_PLAYER":
			var team_code = String(command.get("team_code", ""))
			var ids: Array = command.get("metadata", {}).get("active_player_ids_after", [])
			if not team_code.is_empty() and not ids.is_empty():
				active_player_ids[team_code] = ids.duplicate()
				_sync_markers()
		"UPDATE_SCOREBOARD":
			var metadata: Dictionary = command.get("metadata", {})
			score = metadata.get("score", score).duplicate(true)
			period = int(metadata.get("period", period))
			game_clock_seconds = float(metadata.get("game_clock_seconds", game_clock_seconds))
			shot_clock_seconds = float(metadata.get("shot_clock_seconds", shot_clock_seconds))
			possession_team_code = String(metadata.get("possession_team_code", possession_team_code))
			flow = String(metadata.get("flow", flow))
			current_event_kind = String(metadata.get("event_kind", current_event_kind))
		"RECONCILE":
			apply_snapshot(command.get("metadata", {}).get("presentation_state", {}))
		"GAME_END":
			winner_team_code = String(command.get("metadata", {}).get("winner_team_code", ""))
		_:
			pass
	_refresh_owner_highlight()
	_refresh_referee_crew()


func apply_snapshot(snapshot: Dictionary) -> void:
	if snapshot.is_empty():
		return
	var player_slots: Dictionary = snapshot.get("player_slots", {})
	for player_id_value in player_slots:
		var player_id = String(player_id_value)
		if not player_metadata.has(player_id):
			continue
		var info: Dictionary = player_metadata[player_id].duplicate(true)
		info["slot"] = String(player_slots[player_id_value])
		player_metadata[player_id] = info
	active_player_ids = snapshot.get("active_player_ids", active_player_ids).duplicate(true)
	_sync_markers()
	var positions: Dictionary = snapshot.get("player_positions", {})
	for player_id in positions:
		set_player_position(String(player_id), _decode_point(positions[player_id]))
	_layout_marker_positions()
	var saved_ball_position = _decode_point(snapshot.get("ball_position", {}))
	if saved_ball_position.x >= 0.0:
		set_ball_position(saved_ball_position)
	score = snapshot.get("score", score).duplicate(true)
	period = int(snapshot.get("period", period))
	game_clock_seconds = float(snapshot.get("game_clock_seconds", game_clock_seconds))
	shot_clock_seconds = float(snapshot.get("shot_clock_seconds", shot_clock_seconds))
	flow = String(snapshot.get("flow", flow))
	possession_team_code = String(snapshot.get("possession_team_code", possession_team_code))
	winner_team_code = String(snapshot.get("winner_team_code", winner_team_code))
	var owner = String(snapshot.get("ball_owner_id", ""))
	if snapshot.has("coaching_indicators"):
		var coaching: Dictionary = snapshot.get("coaching_indicators", {})
		featured_player_ids.clear()
		defensive_focus_player_ids.clear()
		for team_code in coaching:
			var team_indicators: Dictionary = coaching[team_code]
			var featured_id = String(team_indicators.get("featured_player_id", ""))
			var focus_id = String(team_indicators.get("defensive_focus_player_id", ""))
			if not featured_id.is_empty():
				featured_player_ids[featured_id] = true
			if not focus_id.is_empty():
				defensive_focus_player_ids[focus_id] = true
	set_ball_owner(owner)
	ball_presenter.set_state(String(snapshot.get("ball_state", "dead")), owner)
	_refresh_coaching_highlights()
	_refresh_referee_crew()


func set_player_position(player_id: String, position: Vector2) -> void:
	if player_id.is_empty() or position.x < 0.0:
		return
	player_positions[player_id] = position
	_layout_marker_positions()


func set_ball_position(position: Vector2) -> void:
	if position.x < 0.0:
		return
	ball_position = position
	if is_instance_valid(ball_presenter):
		ball_presenter.position = CourtSpaceScript.to_screen(position, Rect2(Vector2.ZERO, size)) - ball_presenter.size * 0.5


func set_ball_owner(player_id: String) -> void:
	if not player_id.is_empty() and not marker_by_id.has(player_id):
		return
	ball_presenter.set_state("held" if not player_id.is_empty() else "loose", player_id)
	if not player_id.is_empty():
		var marker_pos: Vector2 = player_positions.get(player_id, Vector2(0.5, 0.5))
		set_ball_position(marker_pos + Vector2(0.018, 0.025))
	_refresh_owner_highlight()


func marker_position(player_id: String) -> Vector2:
	return player_positions.get(player_id, Vector2(0.5, 0.5))


func marker_screen_position(player_id: String, normalized: Vector2) -> Vector2:
	var marker = marker_by_id.get(player_id)
	var marker_size = marker.size if is_instance_valid(marker) else Vector2(80.0, 58.0)
	return CourtSpaceScript.to_screen(normalized, Rect2(Vector2.ZERO, size)) \
		- Vector2(marker_size.x * 0.5, 16.0)


func ball_screen_position(normalized: Vector2) -> Vector2:
	var ball_size = ball_presenter.size if is_instance_valid(ball_presenter) else Vector2(20.0, 20.0)
	return CourtSpaceScript.to_screen(normalized, Rect2(Vector2.ZERO, size)) - ball_size * 0.5


func set_presenter_active_ids(team_code: String, ids: Array) -> void:
	active_player_ids[team_code] = ids.duplicate()
	_sync_markers()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		for player_id in player_positions:
			set_player_position(String(player_id), player_positions[player_id])
		set_ball_position(ball_position)
		_refresh_referee_crew()
		queue_redraw()


func _draw() -> void:
	var rect = CourtSpaceScript.court_rect(Rect2(Vector2.ZERO, size))
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return
	if is_instance_valid(court_artwork):
		var texture_size = Vector2(court_artwork.get_width(), court_artwork.get_height())
		var source_rect = Rect2(
			court_artwork_source_rect.position * texture_size,
			court_artwork_source_rect.size * texture_size
		)
		draw_texture_rect_region(court_artwork, rect, source_rect, Color.WHITE)
		return
	draw_rect(rect, court_color, true)
	draw_rect(rect, Color("#0d1720"), false, 8.0, true)
	draw_rect(rect.grow(-5.0), court_line_color, false, 2.0, true)
	_draw_line(Vector2(0.5, 0.0), Vector2(0.5, 1.0), court_line_color, 2.0)
	_draw_ellipse(Vector2(0.5, 0.5), Vector2(0.095, 0.18), court_line_color, 2.0)
	_draw_line(Vector2(0.0, 0.0), Vector2(1.0, 0.0), court_line_color, 2.0)
	_draw_line(Vector2(0.0, 1.0), Vector2(1.0, 1.0), court_line_color, 2.0)
	for side in [true, false]:
		var rim = CourtSpaceScript.rim(side)
		var baseline_x = 0.0 if side else 1.0
		var inner_x = 0.18 if side else 0.82
		_draw_line(Vector2(inner_x, 0.36), Vector2(inner_x, 0.64), court_line_color, 2.0)
		_draw_line(Vector2(baseline_x, 0.36), Vector2(inner_x, 0.36), court_line_color, 2.0)
		_draw_line(Vector2(baseline_x, 0.64), Vector2(inner_x, 0.64), court_line_color, 2.0)
		_draw_ellipse(Vector2(0.17 if side else 0.83, 0.5), Vector2(0.06, 0.113), court_line_color, 1.5)
		_draw_line(Vector2(rim.x, 0.43), Vector2(rim.x, 0.57), court_line_color, 2.0)
		_draw_line(Vector2(rim.x, rim.y - 0.022), Vector2(rim.x, rim.y + 0.022), Color("#fff1da"), 3.0)
		_draw_ellipse(rim, Vector2(0.02, 0.035), Color("#fff1da"), 2.0)
		_draw_three_point_arc(side)
	if is_instance_valid(center_court_logo):
		var logo_size = Vector2(minf(rect.size.x * 0.16, 82.0), minf(rect.size.y * 0.28, 54.0))
		var logo_rect = Rect2(rect.get_center() - logo_size * 0.5, logo_size)
		draw_texture_rect(center_court_logo, logo_rect, false, Color(1.0, 1.0, 1.0, 0.22))


func _create_presenters() -> void:
	if not is_inside_tree() or not player_markers.is_empty():
		return
	for _index in range(10):
		var marker = PlayerMarkerScript.new()
		add_child(marker)
		player_markers.append(marker)
	ball_presenter = BallPresenterScript.new()
	add_child(ball_presenter)
	ball_presenter.z_index = 5
	referee_crew = RefereeCrewPresenterScript.new()
	add_child(referee_crew)


func _sync_markers() -> void:
	if player_markers.is_empty():
		return
	marker_by_id.clear()
	var node_index = 0
	for team_code in [home_team_code, away_team_code]:
		var ids: Array = active_player_ids.get(team_code, [])
		ids = ids.duplicate()
		ids.sort_custom(func(a, b):
			var slot_a = String(player_metadata.get(String(a), {}).get("slot", ""))
			var slot_b = String(player_metadata.get(String(b), {}).get("slot", ""))
			var order = ["PG", "SG", "SF", "PF", "C"]
			var rank_a = order.find(slot_a)
			var rank_b = order.find(slot_b)
			if rank_a != rank_b:
				return rank_a < rank_b
			return String(a) < String(b)
		)
		for local_index in range(5):
			var marker = player_markers[node_index]
			node_index += 1
			if local_index >= ids.size():
				marker.visible = false
				continue
			var player_id = String(ids[local_index])
			var info: Dictionary = player_metadata.get(player_id, {})
			marker.configure(info, _team_color(team_code), _team_accent_color(team_code))
			marker.visible = true
			marker_by_id[player_id] = marker
			if player_positions.has(player_id):
				set_player_position(player_id, player_positions[player_id])
	_refresh_owner_highlight()


func _team_color(team_code: String) -> Color:
	var value = team_colors.get(team_code, "#344054")
	if value is Color:
		return value
	return Color.from_string(String(value), Color("#344054"))


func _team_accent_color(team_code: String) -> Color:
	var value = team_accent_colors.get(team_code, _team_color(team_code))
	if value is Color:
		return value
	return Color.from_string(String(value), _team_color(team_code))


func _refresh_coaching_highlights() -> void:
	for player_id in marker_by_id:
		var marker = marker_by_id[player_id]
		if is_instance_valid(marker):
			marker.set_coaching_highlights(
				featured_player_ids.has(String(player_id)),
				defensive_focus_player_ids.has(String(player_id))
			)


func _refresh_owner_highlight() -> void:
	for player_id in marker_by_id:
		var marker = marker_by_id[player_id]
		if is_instance_valid(marker):
			marker.set_ball_owner(String(player_id) == ball_presenter.owner_id)
	_refresh_coaching_highlights()


func _refresh_referee_crew() -> void:
	if not is_instance_valid(referee_crew):
		return
	referee_crew.update_from_state({
		"home_team_code": home_team_code,
		"away_team_code": away_team_code,
		"possession_team_code": possession_team_code,
		"period": period,
		"flow": flow,
		"ball_position": {"x": ball_position.x, "y": ball_position.y},
	}, _referee_event_name(current_event_kind))


func _referee_event_name(kind: String) -> String:
	match kind:
		"WHISTLE": return "foul"
		"SHOW_FREE_THROW": return "free_throw_made"
		"SHOW_JUMP_BALL": return "jump_ball"
		"SHOW_INBOUND": return "inbound"
		"RESTART": return "restart"
		"PERIOD_START": return "period_start"
		"PERIOD_BREAK": return "period_end"
		"OVERTIME_START": return "overtime_start"
		"GAME_END": return "game_final"
		"PLAYER_DISQUALIFIED": return "player_disqualified"
		"SHOT_CLOCK_VIOLATION": return "shot_clock_violation"
		"UPDATE_SCOREBOARD", "RECONCILE": return ""
		_: return kind.to_lower()


func _layout_marker_positions() -> void:
	if marker_by_id.is_empty() or size.x <= 0.0 or size.y <= 0.0:
		return
	var area = CourtSpaceScript.court_rect(Rect2(Vector2.ZERO, size))
	var area_end = area.position + area.size
	var occupied: Array[Rect2] = []
	var player_ids: Array = marker_by_id.keys()
	player_ids.sort()
	var anchors: Dictionary = {}
	for player_id_value in player_ids:
		var player_id = String(player_id_value)
		var marker = marker_by_id[player_id]
		if not is_instance_valid(marker):
			continue
		var normalized: Vector2 = player_positions.get(player_id, Vector2(0.5, 0.5))
		var anchor = CourtSpaceScript.to_screen(normalized, Rect2(Vector2.ZERO, size))
		marker.position = anchor - Vector2(marker.size.x * 0.5, 16.0)
		anchors[player_id] = anchor
		occupied.append(Rect2(anchor - Vector2(16.0, 16.0), Vector2(32.0, 32.0)).grow(2.0))
	for player_id_value in player_ids:
		var player_id = String(player_id_value)
		var marker = marker_by_id[player_id]
		if not is_instance_valid(marker) or not anchors.has(player_id):
			continue
		var anchor: Vector2 = anchors[player_id]
		var label_size = Vector2(marker.size.x, 19.0)
		var base_label = Rect2(anchor + Vector2(-label_size.x * 0.5, 22.0), label_size)
		var chosen_position = base_label.position
		for offset in NAMEPLATE_OFFSETS:
			var candidate = base_label.position + offset
			candidate.x = clampf(candidate.x, area.position.x, area_end.x - label_size.x)
			candidate.y = clampf(candidate.y, area.position.y, area_end.y - label_size.y)
			var label_rect = Rect2(candidate, label_size).grow(3.0)
			var overlaps_nameplate = false
			for previous in occupied:
				if label_rect.intersects(previous):
					overlaps_nameplate = true
					break
			if not overlaps_nameplate:
				chosen_position = candidate
				break
		marker.set_nameplate_offset(chosen_position - base_label.position)
		occupied.append(Rect2(chosen_position, label_size).grow(3.0))


func _draw_line(from: Vector2, to: Vector2, color: Color, width: float) -> void:
	var rect = CourtSpaceScript.court_rect(Rect2(Vector2.ZERO, size))
	draw_line(rect.position + from * rect.size, rect.position + to * rect.size, color, width, true)


func _draw_ellipse(center: Vector2, radii: Vector2, color: Color, width: float) -> void:
	var points := PackedVector2Array()
	for index in range(49):
		var angle = TAU * float(index) / 48.0
		points.append(center + Vector2(cos(angle) * radii.x, sin(angle) * radii.y))
	var rect = CourtSpaceScript.court_rect(Rect2(Vector2.ZERO, size))
	for index in range(points.size() - 1):
		draw_line(
			rect.position + points[index] * rect.size,
			rect.position + points[index + 1] * rect.size,
			color, width, true
		)


func _draw_three_point_arc(attacks_left: bool) -> void:
	var center = CourtSpaceScript.rim(attacks_left)
	var points := PackedVector2Array()
	var start_angle = -PI * 0.42 if attacks_left else PI * 0.58
	var end_angle = PI * 0.42 if attacks_left else PI * 1.42
	if not attacks_left:
		start_angle = PI * 0.58
		end_angle = PI * 1.42
	for index in range(41):
		var angle = lerpf(start_angle, end_angle, float(index) / 40.0)
		points.append(Vector2(center.x + cos(angle) * 0.33, center.y + sin(angle) * 0.39))
	var rect = CourtSpaceScript.court_rect(Rect2(Vector2.ZERO, size))
	for index in range(points.size() - 1):
		draw_line(
			rect.position + points[index] * rect.size,
			rect.position + points[index + 1] * rect.size,
			Color("#f5ead8"), 2.0, true
		)


func _decode_point(value) -> Vector2:
	if value is Dictionary:
		return Vector2(float(value.get("x", -1.0)), float(value.get("y", -1.0)))
	return Vector2(-1.0, -1.0)
