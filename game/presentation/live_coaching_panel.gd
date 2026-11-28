class_name LiveCoachingPanel
extends PanelContainer

signal change_requested(field: String, value: Variant)

var option_controls: Dictionary = {}
var check_controls: Dictionary = {}
var timeout_button: Button
var timeout_status: Label


func _ready() -> void:
	custom_minimum_size.x = 280.0


func configure(own_roster, opponent_roster, player_metadata: Dictionary, coaching: Dictionary) -> void:
	for child in get_children():
		child.queue_free()
	option_controls.clear()
	check_controls.clear()
	var content = VBoxContainer.new()
	content.add_theme_constant_override("separation", 6)
	add_child(content)
	var heading = Label.new()
	heading.text = "COACHING"
	heading.add_theme_font_size_override("font_size", 18)
	content.add_child(heading)
	var note = Label.new()
	note.text = "Changes requested during a play apply after its presentation. Active lineups and benches follow RulesService substitutions."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(note)
	_add_section_heading(content, "OFFENSE")
	_add_option(content, "Offense", "offense", ["balanced", "bombs", "paint"], coaching.get("offense", "balanced"))
	_add_option(content, "Pace", "pace", ["slow", "normal", "fast"], coaching.get("pace", "normal"))
	_add_section_heading(content, "DEFENSE")
	_add_option(content, "Defense", "defense", ["balanced", "prop", "perim"], coaching.get("defense", "balanced"))
	_add_section_heading(content, "ROTATION & PLAYER FOCUS")
	_add_player_option(content, "Featured player", "featured_player", own_roster, player_metadata, coaching.get("featured_player", ""))
	_add_player_option(content, "Defensive focus", "defensive_focus", opponent_roster, player_metadata, coaching.get("defensive_focus", ""))
	_add_checkbox(content, "Crash the glass", "crash_glass", bool(coaching.get("crash_glass", false)))
	_add_checkbox(content, "Value the ball", "value_ball", bool(coaching.get("value_ball", false)))
	_add_section_heading(content, "TIMEOUTS")
	timeout_button = Button.new()
	timeout_button.text = "Request Timeout"
	timeout_button.pressed.connect(func(): change_requested.emit("timeout_request", true))
	content.add_child(timeout_button)
	timeout_status = Label.new()
	timeout_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(timeout_status)


func update_values(coaching: Dictionary, timeout_legal: bool, timeout_reason: String = "") -> void:
	for field in option_controls:
		var control: OptionButton = option_controls[field]
		var value = String(coaching.get(field, ""))
		for index in range(control.item_count):
			if String(control.get_item_metadata(index)) == value:
				control.select(index)
				break
	for field in check_controls:
		var control: CheckBox = check_controls[field]
		control.set_pressed_no_signal(bool(coaching.get(field, false)))
	if is_instance_valid(timeout_button):
		timeout_button.disabled = not timeout_legal
	if is_instance_valid(timeout_status):
		timeout_status.text = "" if timeout_legal else timeout_reason


func _add_option(
	parent: VBoxContainer,
	label_text: String,
	field: String,
	values: Array,
	selected_value: String
) -> void:
	var option = OptionButton.new()
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for value in values:
		option.add_item(String(value).capitalize())
		option.set_item_metadata(option.item_count - 1, String(value))
	option.item_selected.connect(_on_option_selected.bind(field, option))
	option_controls[field] = option
	_add_labeled_control(parent, label_text, option)
	_select_value(option, selected_value)


func _add_player_option(
	parent: VBoxContainer,
	label_text: String,
	field: String,
	roster,
	player_metadata: Dictionary,
	selected_value: String
) -> void:
	var option = OptionButton.new()
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	option.add_item("None")
	option.set_item_metadata(0, "")
	for entry in roster.entries:
		var player_id = String(entry.player_id)
		var info: Dictionary = player_metadata.get(player_id, {})
		var display_name = String(info.get("display_name", entry.player_name))
		var slot = String(info.get("slot", entry.assigned_slot))
		var jersey_number = String(info.get("jersey_number", ""))
		if not jersey_number.is_empty():
			display_name = "#%s %s" % [jersey_number, display_name]
		if not slot.is_empty():
			display_name += " - " + slot
		option.add_item(display_name)
		option.set_item_metadata(option.item_count - 1, player_id)
	option.item_selected.connect(_on_option_selected.bind(field, option))
	option_controls[field] = option
	_add_labeled_control(parent, label_text, option)
	_select_value(option, String(selected_value))


func _add_checkbox(parent: VBoxContainer, label_text: String, field: String, initial: bool) -> void:
	var check = CheckBox.new()
	check.text = label_text
	check.set_pressed_no_signal(initial)
	check.toggled.connect(_on_check_toggled.bind(field))
	check_controls[field] = check
	parent.add_child(check)


func _add_labeled_control(parent: VBoxContainer, label_text: String, control: Control) -> void:
	var row = VBoxContainer.new()
	var label = Label.new()
	label.text = label_text
	row.add_child(label)
	row.add_child(control)
	parent.add_child(row)


func _add_section_heading(parent: VBoxContainer, text: String) -> void:
	var separator = HSeparator.new()
	parent.add_child(separator)
	var heading = Label.new()
	heading.text = text
	heading.add_theme_font_size_override("font_size", 11)
	heading.add_theme_color_override("font_color", Color("#b7c8dc"))
	parent.add_child(heading)


func _select_value(control: OptionButton, value: String) -> void:
	for index in range(control.item_count):
		if String(control.get_item_metadata(index)) == value:
			control.select(index)
			return
	control.select(0)


func _on_option_selected(index: int, field: String, control: OptionButton) -> void:
	change_requested.emit(field, control.get_item_metadata(index))


func _on_check_toggled(pressed: bool, field: String) -> void:
	change_requested.emit(field, pressed)
