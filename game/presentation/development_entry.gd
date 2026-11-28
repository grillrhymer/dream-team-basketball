extends Control


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center = CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel = VBoxContainer.new()
	panel.custom_minimum_size = Vector2(420.0, 0.0)
	panel.add_theme_constant_override("separation", 14)
	center.add_child(panel)
	var title = Label.new()
	title.text = "Time Machine Basketball — Development"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 22)
	panel.add_child(title)
	var description = Label.new()
	description.text = "Development tools for the court sandboxes and watched Live Game presentation phases."
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	description.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	panel.add_child(description)
	var open_button = Button.new()
	open_button.text = "Open Court Sandbox"
	open_button.pressed.connect(_open_sandbox)
	panel.add_child(open_button)
	var open_realtime_button = Button.new()
	open_realtime_button.text = "Open Phase 8C Real-Time Court Sandbox"
	open_realtime_button.pressed.connect(_open_realtime_sandbox)
	panel.add_child(open_realtime_button)
	var live_realtime_button = Button.new()
	live_realtime_button.text = "Open Phase 8D Real-Time Live Game"
	live_realtime_button.pressed.connect(_open_realtime_live_game)
	panel.add_child(live_realtime_button)
	var validate_phase8b_button = Button.new()
	validate_phase8b_button.text = "Validate Phase 8B Actions"
	validate_phase8b_button.pressed.connect(_run_phase8b_validator)
	panel.add_child(validate_phase8b_button)
	var validate_phase8c_button = Button.new()
	validate_phase8c_button.text = "Validate Phase 8C Outcomes"
	validate_phase8c_button.pressed.connect(_run_phase8c_validator)
	panel.add_child(validate_phase8c_button)
	var live_game_button = Button.new()
	live_game_button.text = "Open Phase 7E Watch Test (Seed 80123)"
	live_game_button.pressed.connect(_open_live_game_test)
	panel.add_child(live_game_button)
	var validate_live_game_button = Button.new()
	validate_live_game_button.text = "Validate Live Game"
	validate_live_game_button.pressed.connect(_run_live_game_validator)
	panel.add_child(validate_live_game_button)
	var validate_phase7b_button = Button.new()
	validate_phase7b_button.text = "Validate PFA Presentation"
	validate_phase7b_button.pressed.connect(_run_phase7b_validator)
	panel.add_child(validate_phase7b_button)
	var validate_phase7c_button = Button.new()
	validate_phase7c_button.text = "Validate Arena & Broadcast"
	validate_phase7c_button.pressed.connect(_run_phase7c_validator)
	panel.add_child(validate_phase7c_button)


func _open_sandbox() -> void:
	var error = get_tree().change_scene_to_file("res://game/presentation/court_sandbox.tscn")
	if error != OK:
		push_error("Could not open the court choreography sandbox: " + error_string(error))


func _open_realtime_sandbox() -> void:
	var error = get_tree().change_scene_to_file("res://game/realtime/real_time_court_sandbox.tscn")
	if error != OK:
		push_error("Could not open the real-time court sandbox: " + error_string(error))


func _open_realtime_live_game() -> void:
	var error = get_tree().change_scene_to_file("res://game/presentation/real_time_live_game.tscn")
	if error != OK:
		push_error("Could not open the real-time Live Game: " + error_string(error))


func _open_live_game_test() -> void:
	var error = get_tree().change_scene_to_file("res://game/presentation/live_game_test_entry.tscn")
	if error != OK:
		push_error("Could not open Live Game test: " + error_string(error))


func _run_live_game_validator() -> void:
	var error = get_tree().change_scene_to_file("res://game/presentation/live_game_validator.tscn")
	if error != OK:
		push_error("Could not run Live Game validation: " + error_string(error))


func _run_phase7b_validator() -> void:
	var error = get_tree().change_scene_to_file("res://game/presentation/phase7b_validator.tscn")
	if error != OK:
		push_error("Could not run Phase 7B validation: " + error_string(error))


func _run_phase7c_validator() -> void:
	var error = get_tree().change_scene_to_file("res://game/presentation/phase7c_validator.tscn")
	if error != OK:
		push_error("Could not run Phase 7C validation: " + error_string(error))


func _run_phase8b_validator() -> void:
	var error = get_tree().change_scene_to_file("res://game/realtime/phase8b_validation.tscn")
	if error != OK:
		push_error("Could not run Phase 8B validation: " + error_string(error))


func _run_phase8c_validator() -> void:
	var error = get_tree().change_scene_to_file("res://game/realtime/phase8c_validation.tscn")
	if error != OK:
		push_error("Could not run Phase 8C validation: " + error_string(error))
