extends Control

const CourtSurfaceScript = preload("res://game/presentation/court_surface.gd")
const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const WorldScript = preload("res://game/realtime/real_time_court_world.gd")

const SCENARIOS := [
	"CONTINUOUS", "PICK_AND_ROLL", "DRIVE", "DRIVE_AND_KICK", "ISOLATION",
	"POST", "CUT", "OFF_BALL_SCREEN", "PASS", "OPEN_SHOT", "CONTESTED_SHOT",
	"THREE_POINT_SHOT", "RIM_ATTEMPT", "BLOCK_ATTEMPT", "SHOOTING_FOUL",
	"PASS_TURNOVER", "HANDLE_TURNOVER",
]
const COVERAGES := ["Coach default", "drop", "switch", "hedge", "ice"]
const SPEEDS := [0.5, 1.0, 2.0, 4.0]

var repository
var world
var court
var _status_label: Label
var _time_label: Label
var _score_label: Label
var _possession_label: Label
var _phase_label: Label
var _action_label: Label
var _debug_label: Label
var _outcome_label: Label
var _pause_button: Button
var _scenario_option: OptionButton
var _coverage_option: OptionButton
var _speed_option: OptionButton
var _debug_toggle: CheckButton
var _displayed_ball_owner: String = ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	_initialize_world()


func _exit_tree() -> void:
	if is_instance_valid(world):
		world.set_simulation_enabled(false)


func _process(_delta: float) -> void:
	if not is_instance_valid(world) or world.agents.size() != 10:
		return
	for agent in world.agents:
		court.set_player_position(agent.player_id, agent.position)
	var state = world.game_authority.game
	court.score = world.game_authority.score_map()
	court.period = state.period_index + 1
	court.game_clock_seconds = state.game_clock_seconds
	court.shot_clock_seconds = state.shot_clock_seconds
	court.possession_team_code = world.possession_team_code
	court.flow = "REAL_TIME_" + world.game_authority.current_flow_name()
	if _displayed_ball_owner != world.ball_owner_id:
		_displayed_ball_owner = world.ball_owner_id
		court.set_ball_owner(_displayed_ball_owner)
	court.set_ball_position(world.ball_position)
	_update_diagnostics()


func _build_ui() -> void:
	var margin = MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for edge in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		margin.add_theme_constant_override(edge, 12)
	add_child(margin)

	var layout = VBoxContainer.new()
	layout.add_theme_constant_override("separation", 8)
	margin.add_child(layout)

	var title = Label.new()
	title.text = "PHASE 8C — REAL-TIME OUTCOMES"
	title.add_theme_font_size_override("font_size", 22)
	layout.add_child(title)
	_status_label = Label.new()
	_status_label.text = "Preparing deterministic historical-roster demo…"
	layout.add_child(_status_label)

	var scenario_controls = HBoxContainer.new()
	scenario_controls.add_theme_constant_override("separation", 6)
	layout.add_child(scenario_controls)
	_scenario_option = _add_option(scenario_controls, "Scenario", SCENARIOS)
	_coverage_option = _add_option(scenario_controls, "Coverage", COVERAGES)
	_speed_option = _add_option(scenario_controls, "Speed", ["0.5x", "1x", "2x", "4x"])
	_speed_option.select(1)
	_add_button(scenario_controls, "Run Selected Scenario", _on_run_scenario_pressed)
	_pause_button = _add_button(scenario_controls, "Pause", _on_pause_pressed)
	_add_button(scenario_controls, "Step 1", _on_step_one_pressed)
	_add_button(scenario_controls, "Step 10", _on_step_ten_pressed)

	var controls = HBoxContainer.new()
	controls.add_theme_constant_override("separation", 6)
	layout.add_child(controls)
	_debug_toggle = CheckButton.new()
	_debug_toggle.text = "Show agent debug"
	_debug_toggle.toggled.connect(_on_debug_toggled)
	controls.add_child(_debug_toggle)
	var handoff_button = _add_button(
		controls, "Trigger Demo Possession Change (Phase 8B)", _on_possession_change_pressed
	)
	handoff_button.disabled = true
	_add_button(controls, "Restart Sandbox", _on_restart_pressed)
	_add_button(controls, "Development Menu", _on_menu_pressed)

	var body = HSplitContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.split_offset = -300
	layout.add_child(body)

	court = CourtSurfaceScript.new()
	court.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	court.size_flags_vertical = Control.SIZE_EXPAND_FILL
	court.custom_minimum_size = Vector2(560.0, 330.0)
	body.add_child(court)

	var side_panel = PanelContainer.new()
	side_panel.custom_minimum_size = Vector2(280.0, 0.0)
	body.add_child(side_panel)
	var diagnostics = VBoxContainer.new()
	diagnostics.add_theme_constant_override("separation", 8)
	side_panel.add_child(diagnostics)
	_time_label = _add_info_label(diagnostics, "Sandbox time: —")
	_score_label = _add_info_label(diagnostics, "Score: —")
	_possession_label = _add_info_label(diagnostics, "Ball owner: —")
	_phase_label = _add_info_label(diagnostics, "Team phases: —")
	_action_label = _add_info_label(diagnostics, "Team action: —")
	_debug_label = _add_info_label(diagnostics, "")
	_debug_label.visible = false
	_outcome_label = _add_info_label(diagnostics, "Last outcome: none")
	_outcome_label.custom_minimum_size = Vector2(260.0, 72.0)
	var note = Label.new()
	note.text = "Live action resolves shots, blocks, fouls, free throws, turnovers, steals, rebounds, scoring, box-score updates, and gameplay events through RulesService. The Phase 8D full-game clock and rotation loop is not included."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.size_flags_vertical = Control.SIZE_EXPAND_FILL
	diagnostics.add_child(note)


func _initialize_world() -> void:
	repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_set_status("BasketballDataRepository is unavailable.")
		return
	var inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_set_status(String(inputs.error))
		return
	world = WorldScript.new()
	var issues: Array[String] = world.configure(
		inputs.home_roster,
		inputs.away_roster,
		repository,
		true,
		inputs.get("home_coaching"),
		inputs.get("away_coaching"),
		80123,
		true
	)
	if not issues.is_empty():
		_set_status("Could not initialize the real-time court: " + "; ".join(issues))
		world.free()
		world = null
		return
	add_child(world)
	world.possession_changed.connect(_on_possession_changed)
	world.scenario_finished.connect(_on_scenario_finished)
	world.lineup_changed.connect(_on_lineup_changed)
	var metadata = _build_player_metadata(inputs, repository)
	var active_ids := {
		world.home_team_code: [],
		world.away_team_code: [],
	}
	var positions: Dictionary = {}
	var slots: Dictionary = {}
	for agent in world.agents:
		active_ids[agent.team_code].append(agent.player_id)
		positions[agent.player_id] = {"x": agent.position.x, "y": agent.position.y}
		slots[agent.player_id] = agent.slot
	court.initialize(
		world.home_team_code,
		world.away_team_code,
		FactoryScript.build_team_colors(repository, inputs),
		metadata,
		{
			"active_player_ids": active_ids,
			"player_positions": positions,
			"player_slots": slots,
			"possession_team_code": world.possession_team_code,
			"ball_owner_id": world.ball_owner_id,
			"ball_position": {"x": world.ball_position.x, "y": world.ball_position.y},
			"ball_state": world.ball_state,
			"score": world.game_authority.score_map(),
			"period": 1,
			"game_clock_seconds": world.game_authority.game.game_clock_seconds,
			"shot_clock_seconds": world.game_authority.game.shot_clock_seconds,
			"flow": "LIVE_BALL",
		}
	)
	_displayed_ball_owner = world.ball_owner_id
	_update_diagnostics()
	_set_status("Ten historical-roster agents are running autonomous Phase 8C outcomes at 60 fixed ticks per second.")


func _build_player_metadata(inputs: Dictionary, data_repository) -> Dictionary:
	var result: Dictionary = {}
	for roster in [inputs.home_roster, inputs.away_roster]:
		for entry in roster.entries:
			result[entry.player_id] = {
				"player_id": entry.player_id,
				"team_code": roster.pfa_team_code,
				"display_name": entry.player_name,
				"slot": entry.assigned_slot,
				"jersey_number": data_repository.get_jersey_number(entry.stint_key),
			}
	return result


func _update_diagnostics() -> void:
	if not is_instance_valid(world) or world.agents.size() != 10:
		return
	var offense = world.team_controllers.get(world.possession_team_code)
	var defense_code = world.away_team_code if world.possession_team_code == world.home_team_code \
		else world.home_team_code
	var defense = world.team_controllers.get(defense_code)
	var owner = world.agents_by_id.get(world.ball_owner_id)
	var elapsed = float(world.tick_index) / float(WorldScript.FIXED_TICK_HZ)
	_time_label.text = "Sandbox time: %05.2f s | tick %d | %.2fx" % [
		elapsed, world.tick_index, world.simulation_speed,
	]
	var scores = world.game_authority.score_map()
	var home_score = int(scores.get(world.home_team_code, 0))
	var away_score = int(scores.get(world.away_team_code, 0))
	var game_state = world.game_authority.game
	_score_label.text = "%s %d — %d %s | Q%d | shot clock %.1f" % [
		world.home_team_code,
		home_score,
		away_score,
		world.away_team_code,
		game_state.period_index + 1,
		game_state.shot_clock_seconds,
	]
	_possession_label.text = "Ball: %s (%s) | %s" % [
		owner.player_name if owner != null else "in flight",
		owner.team_code if owner != null else world.possession_team_code,
		world.ball_runtime_state,
	]
	_phase_label.text = "Scenario: %s%s\nOffense: %s %s\nDefense: %s %s" % [
		world.selected_scenario,
		" (complete)" if world.scenario_completed else "",
		world.possession_team_code,
		offense.phase if offense != null else "—",
		defense_code,
		defense.phase if defense != null else "—",
	]
	var action = offense.active_team_action if offense != null else null
	var latest_intent = (
		String(action.intent_history.back())
		if action != null and not action.intent_history.is_empty()
		else "No coordinated action is active."
	)
	_action_label.text = "Team action: %s\nPhase: %s | Coverage: %s\nDecision: %s" % [
		action.kind if action != null else "spacing",
		action.phase if action != null else world.world_phase,
		action.coverage if action != null else "—",
		action.decision if action != null else "—",
	]
	_action_label.text += "\nIntent: " + latest_intent
	var latest_outcomes: Array = world.game_authority.outcomes
	if latest_outcomes.is_empty():
		_outcome_label.text = "Last outcome: none | RNG draws %d" % world.random_draw_count
	else:
		var latest: Dictionary = latest_outcomes.back()
		var attempt: Dictionary = latest.get("attempt", {})
		_outcome_label.text = "Last outcome: %s\n%s\nRNG draws: %d | events: %d" % [
			String(latest.get("kind", "")),
			JSON.stringify(attempt),
			world.random_draw_count,
			world.game_authority.gameplay_events.size(),
		]
	if _debug_toggle.button_pressed:
		_update_debug_overlay()
	_pause_button.text = "Resume" if not world.simulation_enabled else "Pause"


func _update_debug_overlay() -> void:
	var lines: Array[String] = []
	for agent in world.agents:
		lines.append("%s %s  %s/%s" % [
			agent.slot,
			agent.player_name,
			agent.action,
			agent.current_action.status if agent.current_action != null else "—",
		])
	_debug_label.text = "\n".join(lines)


func _add_option(parent: Control, label_text: String, values: Array) -> OptionButton:
	var container = HBoxContainer.new()
	var label = Label.new()
	label.text = label_text + ":"
	container.add_child(label)
	var option = OptionButton.new()
	for value in values:
		option.add_item(String(value))
	container.add_child(option)
	parent.add_child(container)
	return option


func _add_button(parent: Control, text: String, callback: Callable) -> Button:
	var button = Button.new()
	button.text = text
	button.pressed.connect(callback)
	parent.add_child(button)
	return button


func _add_info_label(parent: Control, text: String) -> Label:
	var label = Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label


func _on_run_scenario_pressed() -> void:
	if not is_instance_valid(world):
		return
	var selected_index = _scenario_option.selected
	var scenario = SCENARIOS[selected_index]
	var coverage = "" if _coverage_option.selected == 0 \
		else COVERAGES[_coverage_option.selected]
	if not world.start_scenario(scenario, coverage):
		_set_status("Could not start scenario %s." % scenario)
		return
	var speed = SPEEDS[_speed_option.selected]
	world.set_simulation_speed(speed)
	world.set_simulation_enabled(true)
	_set_status("Running %s with %s coverage." % [
		scenario, coverage if not coverage.is_empty() else "coach default",
	])


func _on_pause_pressed() -> void:
	if not is_instance_valid(world):
		return
	world.set_simulation_enabled(not world.simulation_enabled)
	_pause_button.text = "Pause" if world.simulation_enabled else "Resume"


func _step_ticks(count: int) -> void:
	if not is_instance_valid(world):
		return
	world.set_simulation_enabled(false)
	world.advance_ticks(count)
	_update_diagnostics()


func _on_step_one_pressed() -> void:
	_step_ticks(1)


func _on_step_ten_pressed() -> void:
	_step_ticks(10)


func _on_debug_toggled(enabled: bool) -> void:
	_debug_label.visible = enabled
	if enabled and is_instance_valid(world):
		_update_debug_overlay()


func _on_possession_change_pressed() -> void:
	if is_instance_valid(world):
		world.force_demo_possession_change()


func _on_restart_pressed() -> void:
	var error = get_tree().reload_current_scene()
	if error != OK:
		push_error("Could not restart the real-time court sandbox: " + error_string(error))


func _on_menu_pressed() -> void:
	var error = get_tree().change_scene_to_file("res://game/presentation/development_entry.tscn")
	if error != OK:
		push_error("Could not return to the Development Menu: " + error_string(error))


func _on_possession_changed(_team_code: String, _handler_id: String) -> void:
	_update_diagnostics()


func _on_lineup_changed(_team_code: String) -> void:
	if not is_instance_valid(world) or not is_instance_valid(court):
		return
	var active_ids := {
		world.home_team_code: [],
		world.away_team_code: [],
	}
	var positions: Dictionary = {}
	var slots: Dictionary = {}
	for agent in world.agents:
		active_ids[agent.team_code].append(agent.player_id)
		positions[agent.player_id] = {"x": agent.position.x, "y": agent.position.y}
		slots[agent.player_id] = agent.slot
	court.apply_snapshot({
		"active_player_ids": active_ids,
		"player_positions": positions,
		"player_slots": slots,
	})
	_displayed_ball_owner = ""


func _on_scenario_finished(scenario: String) -> void:
	world.set_simulation_enabled(false)
	_set_status("%s completed an authoritative Phase 8C outcome." % scenario)


func _set_status(message: String) -> void:
	_status_label.text = message
