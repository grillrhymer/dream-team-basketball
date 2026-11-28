class_name BroadcastPackageOverlay
extends Control

const PacingProfileScript = preload("res://game/presentation/presentation_pacing_profile.gd")

var panel: PanelContainer
var title_label: Label
var detail_label: Label
var stat_label: Label
var lineup_row: HBoxContainer
var home_lineup_label: Label
var away_lineup_label: Label
var playback_speed: float = 1.0
var paused: bool = false
var last_package: Dictionary = {}
var _run_id: int = 0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 80
	_build_panel()
	hide()


func show_pregame(details: Dictionary) -> void:
	var home: Dictionary = details.get("home", {})
	var away: Dictionary = details.get("away", {})
	var arena = String(home.get("arena", ""))
	var package = {
		"kind": "pregame",
		"team_color": String(home.get("color", "#b7c8dc")),
		"title": "PFA  ·  GAME NIGHT",
		"detail": "%s  vs  %s" % [
			String(away.get("name", away.get("code", "Away"))),
			String(home.get("name", home.get("code", "Home"))),
		],
		"stat_line": "HOME COURT" + ("  ·  " + arena if not arena.is_empty() else ""),
		"keep_visible": true,
	}
	_show_package(package)
	panel.offset_bottom = 192.0
	home_lineup_label.text = _lineup_text(home)
	away_lineup_label.text = _lineup_text(away)
	lineup_row.show()


func play_packages(packages: Array[Dictionary], immediate: bool = false) -> bool:
	var run_id = _run_id
	for index in range(packages.size()):
		if run_id != _run_id:
			return false
		var package: Dictionary = packages[index]
		_show_package(package)
		if immediate:
			continue
		var duration_class = String(package.get("duration_class", "micro"))
		if not await _wait_duration(duration_class, run_id):
			return false
		if run_id != _run_id:
			return false
		if not bool(package.get("keep_visible", false)):
			clear()
			run_id = _run_id
	if immediate and not packages.is_empty():
		var last: Dictionary = packages[-1]
		if not bool(last.get("keep_visible", false)):
			clear()
			run_id = _run_id
	return run_id == _run_id


func pause() -> void:
	paused = true


func resume() -> void:
	paused = false


func set_speed(value: float) -> void:
	playback_speed = clampf(value, 0.1, 8.0)


func clear() -> void:
	_run_id += 1
	paused = false
	last_package.clear()
	lineup_row.hide()
	hide()


func _build_panel() -> void:
	panel = PanelContainer.new()
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.14
	panel.anchor_bottom = 0.14
	panel.offset_left = -245.0
	panel.offset_right = 245.0
	panel.offset_top = 0.0
	panel.offset_bottom = 78.0
	add_child(panel)
	var style = StyleBoxFlat.new()
	style.bg_color = Color("#101722")
	style.bg_color.a = 0.94
	style.set_border_width_all(2)
	style.border_color = Color("#b7c8dc")
	style.set_corner_radius_all(7)
	panel.add_theme_stylebox_override("panel", style)
	var content = VBoxContainer.new()
	content.add_theme_constant_override("separation", 2)
	panel.add_child(content)
	title_label = Label.new()
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_label.add_theme_font_size_override("font_size", 17)
	title_label.add_theme_color_override("font_color", Color("#ffffff"))
	title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	content.add_child(title_label)
	detail_label = Label.new()
	detail_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	detail_label.add_theme_font_size_override("font_size", 12)
	detail_label.add_theme_color_override("font_color", Color("#d0d7e0"))
	detail_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	content.add_child(detail_label)
	stat_label = Label.new()
	stat_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stat_label.add_theme_font_size_override("font_size", 10)
	stat_label.add_theme_color_override("font_color", Color("#9fb0c2"))
	content.add_child(stat_label)
	lineup_row = HBoxContainer.new()
	lineup_row.add_theme_constant_override("separation", 10)
	content.add_child(lineup_row)
	home_lineup_label = _new_lineup_label()
	away_lineup_label = _new_lineup_label()
	lineup_row.add_child(away_lineup_label)
	lineup_row.add_child(home_lineup_label)
	lineup_row.hide()


func _new_lineup_label() -> Label:
	var label = Label.new()
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 9)
	label.add_theme_color_override("font_color", Color("#cbd5e1"))
	return label


func _show_package(package: Dictionary) -> void:
	last_package = package.duplicate(true)
	panel.offset_bottom = 78.0
	var style = panel.get_theme_stylebox("panel").duplicate() as StyleBoxFlat
	style.border_color = Color.from_string(
		String(package.get("team_color", "#b7c8dc")),
		Color("#b7c8dc")
	)
	panel.add_theme_stylebox_override("panel", style)
	title_label.text = String(package.get("title", ""))
	detail_label.text = String(package.get("detail", ""))
	stat_label.text = String(package.get("stat_line", ""))
	stat_label.visible = not stat_label.text.is_empty()
	if String(package.get("kind", "")) != "pregame":
		lineup_row.hide()
	show()


func _wait_duration(duration_class: String, run_id: int) -> bool:
	var progress = 0.0
	var category = PacingProfileScript.broadcast_category(duration_class)
	while progress < 1.0 and run_id == _run_id:
		if paused:
			await get_tree().process_frame
			continue
		var duration = PacingProfileScript.duration(category, playback_speed)
		progress += get_process_delta_time() / maxf(0.06, duration)
		await get_tree().process_frame
	return run_id == _run_id


func _lineup_text(team: Dictionary) -> String:
	var lines: Array[String] = [String(team.get("name", team.get("code", "")))]
	for player in team.get("lineup", []):
		var number = String(player.get("jersey_number", ""))
		var number_text = "#" + number + " " if not number.is_empty() else ""
		lines.append("%s%s · %s" % [
			number_text,
			String(player.get("name", "Player")),
			String(player.get("slot", "")),
		])
	return "\n".join(lines)
