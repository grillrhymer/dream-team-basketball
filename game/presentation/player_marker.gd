class_name CourtPlayerMarker
extends Control

var player_id: String = ""
var team_code: String = ""
var player_name: String = ""
var jersey_number: String = ""
var position_slot: String = ""
var team_color: Color = Color("#344054")
var team_accent_color: Color = Color("#f2f4f7")
var home_away_style_id: String = ""
var nameplate_offset: Vector2 = Vector2.ZERO
var has_ball: bool = false
var is_featured: bool = false
var is_defensive_focus: bool = false
var _number_label: Label
var _name_label: Label


func _ready() -> void:
	custom_minimum_size = Vector2(80.0, 58.0)
	size = custom_minimum_size
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_number_label = Label.new()
	_number_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	_number_label.position = Vector2(0.0, 2.0)
	_number_label.size = Vector2(size.x, 29.0)
	_number_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_number_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_number_label.add_theme_font_size_override("font_size", 15)
	_number_label.add_theme_color_override("font_color", Color.WHITE)
	add_child(_number_label)
	_name_label = Label.new()
	_name_label.position = Vector2(0.0, 38.0)
	_name_label.size = Vector2(size.x, 20.0)
	_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_name_label.add_theme_font_size_override("font_size", 10)
	_name_label.add_theme_color_override("font_color", Color.WHITE)
	_name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_name_label.z_index = 1
	add_child(_name_label)
	_apply_nameplate_style()
	_refresh_labels()


func configure(
	player_data: Dictionary,
	color: Color,
	accent_color: Color = Color.WHITE
) -> void:
	player_id = String(player_data.get("player_id", ""))
	team_code = String(player_data.get("team_code", ""))
	player_name = String(player_data.get("display_name", ""))
	jersey_number = String(player_data.get("jersey_number", ""))
	position_slot = String(player_data.get("slot", ""))
	team_color = color
	team_accent_color = accent_color
	home_away_style_id = String(player_data.get("home_away_role", ""))
	if is_instance_valid(_number_label):
		var color_luminance = 0.2126 * team_color.r + 0.7152 * team_color.g + 0.0722 * team_color.b
		_number_label.add_theme_color_override(
			"font_color",
			Color("#101319") if color_luminance > 0.58 else Color.WHITE
		)
	var number_text = "#" + jersey_number if not jersey_number.is_empty() else "No jersey number"
	tooltip_text = "%s | %s | %s | %s" % [
		player_name, number_text, position_slot, team_code,
	]
	_apply_nameplate_style()
	_refresh_labels()
	queue_redraw()


func set_ball_owner(value: bool) -> void:
	if has_ball == value:
		return
	has_ball = value
	queue_redraw()


func set_coaching_highlights(featured: bool, defensive_focus: bool) -> void:
	if is_featured == featured and is_defensive_focus == defensive_focus:
		return
	is_featured = featured
	is_defensive_focus = defensive_focus
	queue_redraw()


func set_nameplate_offset(offset: Vector2) -> void:
	nameplate_offset = offset
	if is_instance_valid(_name_label):
		_name_label.position = Vector2(0.0, 38.0) + nameplate_offset


func _draw() -> void:
	var center = Vector2(size.x * 0.5, 16.0)
	draw_circle(center, 16.0, Color("#101319"))
	draw_circle(center, 13.0, team_color)
	draw_arc(center, 15.0, 0.0, TAU, 32, team_accent_color, 2.5, true)
	if is_featured:
		draw_arc(center, 20.0, 0.0, TAU, 40, Color("#ffd166"), 2.5, true)
	if is_defensive_focus:
		draw_arc(center, 23.0, 0.0, TAU, 40, Color("#56d7d0"), 2.5, true)
	if has_ball:
		draw_arc(center, 27.0, 0.0, TAU, 40, Color(1.0, 0.82, 0.24), 3.0, true)


func _refresh_labels() -> void:
	if not is_instance_valid(_number_label):
		return
	_number_label.text = jersey_number if not jersey_number.is_empty() else _initials(player_name)
	var parts = player_name.split(" ", false)
	var short_name = parts[-1] if not parts.is_empty() else player_name
	_name_label.text = "%s %s" % [team_code.left(3), short_name.left(9)]
	_name_label.position = Vector2(0.0, 38.0) + nameplate_offset


func _apply_nameplate_style() -> void:
	if not is_instance_valid(_name_label):
		return
	var style = StyleBoxFlat.new()
	var background = Color("#101319")
	background.a = 0.94
	style.bg_color = background
	style.set_border_width_all(1)
	style.border_color = team_accent_color
	style.content_margin_left = 2.0
	style.content_margin_right = 2.0
	_name_label.add_theme_stylebox_override("normal", style)


func _initials(full_name: String) -> String:
	var parts = full_name.split(" ", false)
	if parts.is_empty():
		return "?"
	if parts.size() == 1:
		return String(parts[0]).left(2).to_upper()
	return String(parts[0]).left(1).to_upper() + String(parts[-1]).left(1).to_upper()

