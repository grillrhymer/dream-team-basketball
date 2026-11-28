class_name LiveTeamRosterPanel
extends PanelContainer

var team_code: String = ""
var player_metadata: Dictionary = {}
var active_player_ids: Array[String] = []
var bench_player_ids: Array[String] = []
var unavailable_player_ids: Array[String] = []
var _team_accent: Color = Color("#777777")
var _logo: TextureRect
var _title: Label
var _active_chips: Array[Dictionary] = []
var _bench_chips: Array[Dictionary] = []
var _unavailable_label: Label


func _ready() -> void:
	custom_minimum_size = Vector2(280.0, 112.0)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var panel_style = StyleBoxFlat.new()
	panel_style.bg_color = Color("#111820")
	panel_style.set_border_width_all(1)
	panel_style.border_color = Color("#344054")
	panel_style.set_corner_radius_all(5)
	add_theme_stylebox_override("panel", panel_style)

	var content = VBoxContainer.new()
	content.add_theme_constant_override("separation", 3)
	add_child(content)
	var heading = HBoxContainer.new()
	heading.add_theme_constant_override("separation", 6)
	content.add_child(heading)
	_logo = TextureRect.new()
	_logo.custom_minimum_size = Vector2(24.0, 24.0)
	_logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	heading.add_child(_logo)
	_title = Label.new()
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.add_theme_font_size_override("font_size", 12)
	heading.add_child(_title)

	_active_chips = _build_section(content, "ON COURT")
	_bench_chips = _build_section(content, "BENCH")
	_unavailable_label = Label.new()
	_unavailable_label.add_theme_font_size_override("font_size", 9)
	_unavailable_label.add_theme_color_override("font_color", Color("#ff9a9a"))
	content.add_child(_unavailable_label)


func configure(details: Dictionary, metadata: Dictionary) -> void:
	team_code = String(details.get("team_code", details.get("code", "")))
	player_metadata = metadata
	_team_accent = _color_from(details.get("primary_color", details.get("color", "#777777")))
	if is_instance_valid(_title):
		_title.text = "%s  %s" % [team_code, String(details.get("name", team_code))]
		_title.add_theme_color_override("font_color", Color.WHITE)
		var texture = details.get("logo_small")
		if not texture is Texture2D:
			texture = details.get("logo")
		_logo.texture = texture if texture is Texture2D else null
		_logo.visible = texture is Texture2D
		_apply_accent_style()


func update_roster(active_ids: Array, bench_ids: Array, disqualified_ids: Array) -> void:
	active_player_ids.clear()
	bench_player_ids.clear()
	unavailable_player_ids.clear()
	var disqualified: Dictionary = {}
	for player_id in disqualified_ids:
		disqualified[String(player_id)] = true
	for player_id in active_ids:
		var id = String(player_id)
		if not disqualified.has(id):
			active_player_ids.append(id)
	for player_id in bench_ids:
		var id = String(player_id)
		if not disqualified.has(id):
			bench_player_ids.append(id)
	for player_id_value in player_metadata.keys():
		var player_id = String(player_id_value)
		var info: Dictionary = player_metadata[player_id_value]
		if String(info.get("team_code", "")) == team_code \
		and disqualified.has(player_id):
			unavailable_player_ids.append(player_id)
	_populate_chips(_active_chips, active_player_ids)
	_populate_chips(_bench_chips, bench_player_ids)
	if _unavailable_label != null:
		_unavailable_label.visible = not unavailable_player_ids.is_empty()
		_unavailable_label.text = "OUT: " + _short_names(unavailable_player_ids)


func _build_section(parent: VBoxContainer, title: String) -> Array[Dictionary]:
	var section = HBoxContainer.new()
	section.add_theme_constant_override("separation", 3)
	parent.add_child(section)
	var label = Label.new()
	label.text = title
	label.custom_minimum_size.x = 57.0
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 9)
	label.add_theme_color_override("font_color", Color("#cbd5e1"))
	section.add_child(label)
	var cards: Array[Dictionary] = []
	for _index in range(5):
		var chip = PanelContainer.new()
		chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		chip.custom_minimum_size.y = 31.0
		var style = StyleBoxFlat.new()
		style.bg_color = Color("#1b2733")
		style.set_border_width_all(1)
		style.border_color = Color("#344054")
		style.set_corner_radius_all(3)
		chip.add_theme_stylebox_override("panel", style)
		section.add_child(chip)
		var chip_content = VBoxContainer.new()
		chip_content.add_theme_constant_override("separation", 0)
		chip.add_child(chip_content)
		var jersey = Label.new()
		jersey.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		jersey.add_theme_font_size_override("font_size", 9)
		chip_content.add_child(jersey)
		var name_slot = Label.new()
		name_slot.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_slot.add_theme_font_size_override("font_size", 8)
		name_slot.add_theme_color_override("font_color", Color("#d0d7e0"))
		name_slot.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		chip_content.add_child(name_slot)
		cards.append({"panel": chip, "jersey": jersey, "name_slot": name_slot})
	return cards


func _populate_chips(cards: Array[Dictionary], ids: Array[String]) -> void:
	for index in range(cards.size()):
		var card: Dictionary = cards[index]
		var panel: PanelContainer = card.panel
		var visible = index < ids.size()
		panel.visible = visible
		if not visible:
			continue
		var player_id = ids[index]
		var info: Dictionary = player_metadata.get(player_id, {})
		var jersey_number = String(info.get("jersey_number", ""))
		var slot = String(info.get("slot", ""))
		card.jersey.text = jersey_number if not jersey_number.is_empty() else "No #"
		card.name_slot.text = "%s - %s" % [_short_name(String(info.get("display_name", player_id))), slot]
		card.name_slot.add_theme_color_override("font_color", Color("#d0d7e0"))
		var style = panel.get_theme_stylebox("panel").duplicate() as StyleBoxFlat
		style.border_color = _team_accent
		panel.add_theme_stylebox_override("panel", style)


func _apply_accent_style() -> void:
	var panel_style = get_theme_stylebox("panel").duplicate() as StyleBoxFlat
	panel_style.border_color = _team_accent
	panel_style.border_width_left = 3
	add_theme_stylebox_override("panel", panel_style)


func _short_names(ids: Array[String]) -> String:
	var names: Array[String] = []
	for player_id in ids:
		var info: Dictionary = player_metadata.get(player_id, {})
		names.append(_short_name(String(info.get("display_name", player_id))))
	return ", ".join(names)


func _short_name(full_name: String) -> String:
	var parts = full_name.split(" ", false)
	return String(parts[-1]) if not parts.is_empty() else full_name


func _color_from(value) -> Color:
	if value is Color:
		return value
	return Color.from_string(String(value), Color("#777777"))
