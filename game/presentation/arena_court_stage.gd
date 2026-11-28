class_name ArenaCourtStage
extends Control

signal court_layout_changed

const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const CourtSurfaceScript = preload("res://game/presentation/court_surface.gd")
const DEFAULT_COURT_FRAME := Rect2(0.08, 0.20, 0.84, 0.60)

var court_surface
var environment_texture: Texture2D
var environment_court_source_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0)
var court_source_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0)
var court_fit_mode: String = "neutral_court"
var court_code: String = ""
var arena_name: String = ""
var team_color: Color = Color("#344054")
var away_team_color: Color = Color("#f2f4f7")
var team_accent: Color = Color("#b7c8dc")
var _environment_has_playable_court: bool = false
var _last_environment_court_rect: Rect2 = Rect2()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	custom_minimum_size = Vector2(620.0, 250.0)
	court_surface = CourtSurfaceScript.new()
	add_child(court_surface)
	queue_redraw()


func configure_profile(details: Dictionary, away_details: Dictionary = {}) -> void:
	court_code = String(details.get("code", ""))
	arena_name = String(details.get("arena", ""))
	team_color = _color_from(details.get("primary_color", details.get("color", "#344054")))
	away_team_color = _color_from(away_details.get(
		"primary_color",
		away_details.get("color", "#f2f4f7")
	))
	team_accent = _color_from(details.get("accent_color", team_color))
	var arena_art = details.get("arena_art")
	var court_art = details.get("court")
	environment_texture = arena_art if arena_art is Texture2D else court_art
	environment_court_source_rect = _rect_from(
		details.get("environment_court_source_rect", DEFAULT_COURT_FRAME),
		DEFAULT_COURT_FRAME
	)
	court_source_rect = _rect_from(
		details.get("court_source_rect", Rect2(0.0, 0.0, 1.0, 1.0)),
		Rect2(0.0, 0.0, 1.0, 1.0)
	)
	var calibration: Dictionary = details.get("court_calibration", {})
	var calibrated = bool(calibration.get("calibration_valid", false))
	court_fit_mode = String(details.get("court_fit_mode", "neutral_canonical_overlay"))
	_environment_has_playable_court = environment_texture is Texture2D \
		and calibration.get("playable_region_identified", false)
	if calibrated and court_art is Texture2D:
		court_surface.set_court_artwork(court_art, court_source_rect, court_code)
	else:
		court_surface.set_court_artwork(null, Rect2(0.0, 0.0, 1.0, 1.0), court_code)
	court_surface.set_presentation_identity(
		team_color,
		team_accent,
		_texture_from(details.get("logo_small"), details.get("logo"))
	)
	_layout_court_surface()
	queue_redraw()


func layout_audit() -> Dictionary:
	var playable_rect = CourtSpaceScript.court_rect(Rect2(Vector2.ZERO, court_surface.size))
	var x_scale = playable_rect.size.x / CourtSpaceScript.COURT_ASPECT
	var y_scale = playable_rect.size.y
	return {
		"court_code": court_code,
		"fit_mode": court_fit_mode,
		"environment_texture_loaded": environment_texture is Texture2D,
		"canonical_rect": Rect2(court_surface.position, court_surface.size),
		"canonical_aspect": (
			playable_rect.size.x / playable_rect.size.y
			if playable_rect.size.y > 0.0 else 0.0
		),
		"normalized_mapping_isotropic": absf(x_scale - y_scale) <= 0.01,
		"playable_source_rect": environment_court_source_rect,
		"source_court_masked": _environment_has_playable_court and not court_surface.court_artwork,
	}


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_layout_court_surface()
		queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("#0a1119"), true)
	var environment_rect = _draw_environment()
	var frame = environment_rect
	if frame.size.x <= 0.0 or frame.size.y <= 0.0:
		frame = Rect2(
			Vector2(size.x * DEFAULT_COURT_FRAME.position.x, size.y * DEFAULT_COURT_FRAME.position.y),
			Vector2(size.x * DEFAULT_COURT_FRAME.size.x, size.y * DEFAULT_COURT_FRAME.size.y)
		)
	if _environment_has_playable_court:
		draw_rect(frame, Color("#26303b"), true)
	else:
		_draw_crowd_regions()
		draw_rect(frame, Color("#26303b"), true)

	var frame_style = Color(team_color.r, team_color.g, team_color.b, 0.72)
	draw_rect(frame, frame_style, false, 2.0, true)
	_draw_bench_and_table_regions(frame)


func _draw_environment() -> Rect2:
	if not environment_texture is Texture2D:
		_last_environment_court_rect = Rect2()
		return Rect2()
	var texture_size = Vector2(environment_texture.get_width(), environment_texture.get_height())
	if texture_size.x <= 0.0 or texture_size.y <= 0.0:
		_last_environment_court_rect = Rect2()
		return Rect2()
	var scale = maxf(size.x / texture_size.x, size.y / texture_size.y)
	var destination_size = texture_size * scale
	var destination = Rect2((size - destination_size) * 0.5, destination_size)
	draw_texture_rect(environment_texture, destination, false)
	_last_environment_court_rect = _mapped_environment_court_rect()
	return _last_environment_court_rect


func _draw_crowd_regions() -> void:
	var band_height = minf(30.0, size.y * 0.12)
	draw_rect(Rect2(0.0, 0.0, size.x, band_height), Color("#121c27"), true)
	draw_rect(Rect2(0.0, size.y - band_height, size.x, band_height), Color("#121c27"), true)
	var crowd_colors = [Color("#303d4b"), Color("#596778"), Color("#26323e")]
	for row in range(3):
		var y_top = 5.0 + row * 7.0
		var y_bottom = size.y - band_height + 5.0 + row * 7.0
		for seat in range(34):
			var x = 7.0 + seat * (size.x - 14.0) / 34.0
			var color = crowd_colors[posmod(seat + row, crowd_colors.size())]
			draw_rect(Rect2(x, y_top, 6.0, 4.0), color, true)
			draw_rect(Rect2(x, y_bottom, 6.0, 4.0), color, true)


func _draw_bench_and_table_regions(frame: Rect2) -> void:
	var table_width = minf(size.x * 0.25, 160.0)
	var table_height = 8.0
	var table_x = frame.position.x + (frame.size.x - table_width) * 0.5
	var table_y = maxf(2.0, frame.position.y - table_height - 2.0)
	draw_rect(Rect2(table_x, table_y, table_width, table_height), Color("#101722"), true)
	draw_rect(
		Rect2(table_x, table_y, table_width, table_height),
		Color(team_accent.r, team_accent.g, team_accent.b, 0.9),
		false,
		1.0
	)
	var font = ThemeDB.fallback_font
	if font != null:
		draw_string(
			font,
			Vector2(table_x + 4.0, table_y - 2.0),
			"SCORER'S TABLE",
			HORIZONTAL_ALIGNMENT_CENTER,
			table_width - 8.0,
			8,
			Color("#e4e9ef")
		)
	var bench_width = minf(frame.size.x * 0.22, 118.0)
	var bench_height = 7.0
	var bottom_y = minf(size.y - bench_height - 2.0, frame.end.y + 2.0)
	for index in range(2):
		var fraction = 0.18 if index == 0 else 0.82
		var bench_x = frame.position.x + frame.size.x * fraction - bench_width * 0.5
		var bench_color = team_color if index == 0 else away_team_color
		draw_rect(Rect2(bench_x, bottom_y, bench_width, bench_height), Color("#101722"), true)
		draw_rect(
			Rect2(bench_x, bottom_y, bench_width, bench_height),
			Color(bench_color.r, bench_color.g, bench_color.b, 0.8),
			false,
			1.0
		)


func _layout_court_surface() -> void:
	if not is_instance_valid(court_surface) or size.x <= 0.0 or size.y <= 0.0:
		return
	var environment_rect = _mapped_environment_court_rect()
	if environment_rect.size.x <= 0.0 or environment_rect.size.y <= 0.0:
		environment_rect = Rect2(
			Vector2(size.x * DEFAULT_COURT_FRAME.position.x, size.y * DEFAULT_COURT_FRAME.position.y),
			Vector2(size.x * DEFAULT_COURT_FRAME.size.x, size.y * DEFAULT_COURT_FRAME.size.y)
		)
	var area = environment_rect
	if _environment_has_playable_court:
		area = Rect2(
			environment_rect.position + Vector2(0.0, environment_rect.size.y * 0.04),
			Vector2(environment_rect.size.x, environment_rect.size.y * 0.92)
		)
	var court_rect = CourtSpaceScript.court_rect(area)
	court_surface.scale = Vector2.ONE
	court_surface.position = court_rect.position
	court_surface.size = court_rect.size
	court_layout_changed.emit()


func _mapped_environment_court_rect() -> Rect2:
	if not environment_texture is Texture2D:
		return Rect2()
	var texture_size = Vector2(environment_texture.get_width(), environment_texture.get_height())
	if texture_size.x <= 0.0 or texture_size.y <= 0.0:
		return Rect2()
	var scale = maxf(size.x / texture_size.x, size.y / texture_size.y)
	var destination_size = texture_size * scale
	var destination_position = (size - destination_size) * 0.5
	var source_pixels = Rect2(
		environment_court_source_rect.position * texture_size,
		environment_court_source_rect.size * texture_size
	)
	var mapped = Rect2(
		destination_position + source_pixels.position * scale,
		source_pixels.size * scale
	)
	return mapped.intersection(Rect2(Vector2.ZERO, size))


func _rect_from(value, fallback: Rect2) -> Rect2:
	return value if value is Rect2 else fallback


func _texture_from(primary, fallback) -> Texture2D:
	if primary is Texture2D:
		return primary
	return fallback if fallback is Texture2D else null


func _color_from(value) -> Color:
	if value is Color:
		return value
	return Color.from_string(String(value), Color("#344054"))
