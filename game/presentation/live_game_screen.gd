class_name LiveGameScreen
extends Control

const ControllerScript = preload("res://game/presentation/live_game_controller.gd")
const PresentationPlayerScript = preload("res://game/presentation/presentation_player.gd")
const CoachingPanelScript = preload("res://game/presentation/live_coaching_panel.gd")
const TeamRosterPanelScript = preload("res://game/presentation/live_team_roster_panel.gd")
const ArenaCourtStageScript = preload("res://game/presentation/arena_court_stage.gd")
const BroadcastPackageOverlayScript = preload("res://game/presentation/broadcast_package_overlay.gd")
const AudioSystemScript = preload("res://game/presentation/live_game_audio_system.gd")
const CameraControllerScript = preload("res://game/presentation/broadcast_camera_controller.gd")
const ReactionLayerScript = preload("res://game/presentation/arena_reaction_layer.gd")
const PresentationDirectorScript = preload("res://game/presentation/live_game_presentation_director.gd")
const PacingProfileScript = preload("res://game/presentation/presentation_pacing_profile.gd")

var controller
var arena_stage
var court_surface
var presentation_player
var broadcast_overlay
var audio_system
var camera_controller
var reaction_layer
var presentation_director
var coaching_panel
var home_roster_panel
var away_roster_panel
var home_team_card: PanelContainer
var away_team_card: PanelContainer
var home_logo: TextureRect
var away_logo: TextureRect
var home_code_label: Label
var away_code_label: Label
var home_name_label: Label
var away_name_label: Label
var home_timeouts_label: Label
var away_timeouts_label: Label
var home_penalty_label: Label
var away_penalty_label: Label
var home_score_label: Label
var away_score_label: Label
var period_label: Label
var clock_label: Label
var shot_clock_label: Label
var possession_label: Label
var event_feed: RichTextLabel
var status_label: Label
var play_button: Button
var skip_button: Button
var speed_option: OptionButton


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	reaction_layer = ReactionLayerScript.new()
	arena_stage.add_child(reaction_layer)
	reaction_layer.configure(arena_stage, court_surface)
	audio_system = AudioSystemScript.new()
	add_child(audio_system)
	camera_controller = CameraControllerScript.new()
	add_child(camera_controller)
	camera_controller.configure(arena_stage, court_surface)
	presentation_director = PresentationDirectorScript.new()
	add_child(presentation_director)
	presentation_director.configure(audio_system, camera_controller, reaction_layer)
	controller = ControllerScript.new()
	add_child(controller)
	presentation_player = PresentationPlayerScript.new()
	add_child(presentation_player)
	controller.configure_presentation(
		court_surface,
		presentation_player,
		broadcast_overlay,
		presentation_director
	)
	controller.state_changed.connect(_on_state_changed)
	controller.snapshot_updated.connect(_on_snapshot_updated)
	controller.coaching_feedback.connect(_on_coaching_feedback)
	controller.result_ready.connect(_on_result_ready)
	_update_controls()


func start_game(
	repository,
	home_roster,
	away_roster,
	home_coaching,
	away_coaching,
	seed_value: int,
	rules_config,
	options: Dictionary = {}
) -> Dictionary:
	if controller == null:
		return {"accepted": false, "error": "Live Game screen is not ready."}
	var initialized: Dictionary = controller.start_game(
		repository,
		home_roster,
		away_roster,
		home_coaching,
		away_coaching,
		seed_value,
		rules_config,
		options
	)
	if not bool(initialized.get("accepted", false)):
		status_label.text = String(initialized.get("error", "Game initialization failed."))
		return initialized
	var home_code = controller.simulation.game.home.team_code
	var away_code = controller.simulation.game.away.team_code
	arena_stage.configure_profile(
		controller.team_details.get(home_code, {}),
		controller.team_details.get(away_code, {})
	)
	home_roster_panel.configure(
		controller.team_details.get(home_code, {}),
		controller.player_metadata
	)
	away_roster_panel.configure(
		controller.team_details.get(away_code, {}),
		controller.player_metadata
	)
	coaching_panel.configure(
		controller.home_roster,
		controller.away_roster,
		controller.player_metadata,
		controller.get_coaching_values(controller.controlled_team_code)
	)
	coaching_panel.change_requested.connect(controller.request_coaching_change)
	_refresh(controller.current_view_snapshot())
	presentation_director.begin_game()
	broadcast_overlay.show_pregame({
		"home": _pregame_team(home_code),
		"away": _pregame_team(away_code),
	})
	return initialized


func set_audio_preferences(
	master: float,
	arena: float,
	court: float,
	officiating: float = 0.8,
	muted: bool = false
) -> void:
	if not is_instance_valid(audio_system):
		return
	audio_system.set_mix_levels(master, arena, court, officiating)
	audio_system.set_muted(muted)


func set_camera_preferences(enabled: bool, reduced_motion: bool = false) -> void:
	if is_instance_valid(camera_controller):
		camera_controller.set_preferences(enabled, reduced_motion)


func presentation_diagnostics() -> Dictionary:
	var result = presentation_director.diagnostics() if is_instance_valid(presentation_director) else {}
	result["motion"] = (
		presentation_player.diagnostics()
		if is_instance_valid(presentation_player)
		else {}
	)
	result["pacing"] = {
		"speed": controller.playback_speed if is_instance_valid(controller) else 1.0,
		"speed_label": PacingProfileScript.speed_label(
			controller.playback_speed if is_instance_valid(controller) else 1.0
		),
		"breath_counts": (
			controller.presentation_breath_counts.duplicate(true)
			if is_instance_valid(controller)
			else {}
		),
		"breath_elapsed_seconds": (
			controller.presentation_elapsed_seconds
			if is_instance_valid(controller)
			else 0.0
		),
	}
	return result


func _build_ui() -> void:
	var root = VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 8)
	add_child(root)
	var header = HBoxContainer.new()
	header.custom_minimum_size.y = 64.0
	header.add_theme_constant_override("separation", 8)
	home_team_card = _build_team_card(true)
	header.add_child(home_team_card)
	var center_card = PanelContainer.new()
	center_card.custom_minimum_size.x = 180.0
	var center_content = VBoxContainer.new()
	center_content.add_theme_constant_override("separation", 0)
	center_card.add_child(center_content)
	period_label = _new_label(center_content, "Q1", 13, true)
	clock_label = _new_label(center_content, "12:00", 27, true)
	var clock_row = HBoxContainer.new()
	center_content.add_child(clock_row)
	shot_clock_label = _new_label(clock_row, "24", 15, true)
	possession_label = _new_label(clock_row, "Possession —", 12, true)
	header.add_child(center_card)
	away_team_card = _build_team_card(false)
	header.add_child(away_team_card)
	root.add_child(header)

	var body = HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	root.add_child(body)
	var court_column = VBoxContainer.new()
	court_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	court_column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	court_column.add_theme_constant_override("separation", 6)
	body.add_child(court_column)
	arena_stage = ArenaCourtStageScript.new()
	arena_stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	arena_stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	arena_stage.custom_minimum_size.y = 240.0
	court_column.add_child(arena_stage)
	court_surface = arena_stage.court_surface
	var roster_row = HBoxContainer.new()
	roster_row.add_theme_constant_override("separation", 6)
	court_column.add_child(roster_row)
	home_roster_panel = TeamRosterPanelScript.new()
	away_roster_panel = TeamRosterPanelScript.new()
	roster_row.add_child(home_roster_panel)
	roster_row.add_child(away_roster_panel)
	var sidebar = VBoxContainer.new()
	sidebar.custom_minimum_size.x = 300.0
	sidebar.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(sidebar)
	var coaching_scroll = ScrollContainer.new()
	coaching_scroll.custom_minimum_size.y = 220.0
	coaching_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	coaching_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sidebar.add_child(coaching_scroll)
	coaching_panel = CoachingPanelScript.new()
	coaching_scroll.add_child(coaching_panel)
	var feed_heading = Label.new()
	feed_heading.text = "GAME FEED"
	feed_heading.add_theme_font_size_override("font_size", 18)
	sidebar.add_child(feed_heading)
	event_feed = RichTextLabel.new()
	event_feed.bbcode_enabled = true
	event_feed.scroll_following = true
	event_feed.size_flags_vertical = Control.SIZE_EXPAND_FILL
	event_feed.custom_minimum_size.y = 80.0
	sidebar.add_child(event_feed)

	var controls = HBoxContainer.new()
	controls.custom_minimum_size.y = 36.0
	root.add_child(controls)
	play_button = Button.new()
	play_button.text = "Play"
	play_button.pressed.connect(_on_play_pressed)
	controls.add_child(play_button)
	skip_button = Button.new()
	skip_button.text = "Skip Presentation"
	skip_button.pressed.connect(func(): controller.skip_presentation())
	controls.add_child(skip_button)
	speed_option = OptionButton.new()
	for speed in [1.0, 2.0, 4.0]:
		speed_option.add_item("%dx" % int(speed))
		speed_option.set_item_metadata(speed_option.item_count - 1, speed)
	speed_option.select(0)
	speed_option.item_selected.connect(_on_speed_selected)
	controls.add_child(speed_option)
	status_label = _new_label(controls, "Waiting for game data.", 14, false)
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	broadcast_overlay = BroadcastPackageOverlayScript.new()
	add_child(broadcast_overlay)


func _build_team_card(is_home: bool) -> PanelContainer:
	var card = PanelContainer.new()
	card.custom_minimum_size = Vector2(220.0, 64.0)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	card.add_child(row)
	var logo = TextureRect.new()
	logo.custom_minimum_size = Vector2(44.0, 44.0)
	logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var info = VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 0)
	var code_label = _new_label(info, "HOME", 10, false)
	var name_label = _new_label(info, "Team", 14, false)
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var timeouts_label = _new_label(info, "TO 0", 10, false)
	var penalty_label = _new_label(info, "F 0", 10, false)
	var score = _new_label(row, "0", 31, true)
	score.custom_minimum_size.x = 54.0
	if is_home:
		row.add_child(logo)
		row.add_child(info)
		row.move_child(score, row.get_child_count() - 1)
		home_logo = logo
		home_code_label = code_label
		home_name_label = name_label
		home_timeouts_label = timeouts_label
		home_penalty_label = penalty_label
		home_score_label = score
	else:
		row.add_child(info)
		row.add_child(logo)
		away_logo = logo
		away_code_label = code_label
		away_name_label = name_label
		away_timeouts_label = timeouts_label
		away_penalty_label = penalty_label
		away_score_label = score
	var style = StyleBoxFlat.new()
	style.bg_color = Color("#101722")
	style.set_border_width_all(2)
	style.border_color = Color("#344054")
	style.set_corner_radius_all(5)
	card.add_theme_stylebox_override("panel", style)
	return card


func _new_label(parent: Control, text: String, font_size: int, centered: bool) -> Label:
	var label = Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if centered:
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	parent.add_child(label)
	return label


func _on_play_pressed() -> void:
	match controller.current_state:
		ControllerScript.State.READY, ControllerScript.State.COACHING_WINDOW:
			broadcast_overlay.clear()
			controller.play()
		ControllerScript.State.PAUSED:
			controller.resume_playback()
		ControllerScript.State.PERIOD_BREAK:
			controller.continue_period()
		_:
			controller.pause_playback()


func _on_speed_selected(index: int) -> void:
	controller.set_playback_speed(float(speed_option.get_item_metadata(index)))


func _on_state_changed(state: int, message: String) -> void:
	status_label.text = message
	status_label.modulate = Color.WHITE
	_update_controls()


func _on_snapshot_updated(snapshot: Dictionary) -> void:
	_refresh(snapshot)


func _on_coaching_feedback(message: String, accepted: bool) -> void:
	status_label.text = message
	status_label.modulate = Color("#82d8a0") if accepted else Color("#ff8e8e")
	if controller != null and controller.simulation != null:
		coaching_panel.update_values(
			controller.get_coaching_values(controller.controlled_team_code),
			bool(controller.current_view_snapshot().get("timeout_legal", false)),
			String(controller.current_view_snapshot().get("timeout_reason", ""))
		)


func _on_result_ready(result: RefCounted) -> void:
	var result_data: Dictionary = result.to_dictionary()
	var winner_code = String(result_data.get("winner", ""))
	var winner_name = String(controller.team_details.get(winner_code, {}).get("name", winner_code))
	status_label.text = "Game Final — %s wins %s." % [
		winner_name,
		_score_text(
			result_data.get("final_score", {}),
			controller.simulation.game.home.team_code,
			controller.simulation.game.away.team_code
		),
	]
	status_label.modulate = Color("#f0d7b4")
	_update_controls()


func _refresh(snapshot: Dictionary) -> void:
	if snapshot.is_empty():
		return
	var home: Dictionary = snapshot.get("home", {})
	var away: Dictionary = snapshot.get("away", {})
	var home_code = String(home.get("code", snapshot.get("home_code", "")))
	var away_code = String(away.get("code", snapshot.get("away_code", "")))
	_apply_team_identity(true, controller.team_details.get(home_code, {}))
	_apply_team_identity(false, controller.team_details.get(away_code, {}))
	home_timeouts_label.text = "TO %d" % int(home.get("timeouts_remaining", 0))
	away_timeouts_label.text = "TO %d" % int(away.get("timeouts_remaining", 0))
	_set_penalty_text(home_penalty_label, home)
	_set_penalty_text(away_penalty_label, away)
	home_score_label.text = str(int(home.get("score", 0)))
	away_score_label.text = str(int(away.get("score", 0)))
	period_label.text = String(snapshot.get("period_label", "Q1"))
	clock_label.text = _format_clock(float(snapshot.get("game_clock_seconds", 0.0)))
	var shot_clock = float(snapshot.get("shot_clock_seconds", 0.0))
	var shot_clock_running = bool(snapshot.get("shot_clock_running", false))
	if shot_clock_running and shot_clock <= 5.0:
		shot_clock_label.text = "%.1f" % maxf(0.0, shot_clock)
		shot_clock_label.add_theme_font_size_override("font_size", 20 if shot_clock <= 2.0 else 17)
		shot_clock_label.add_theme_color_override("font_color", Color("#ff8e8e"))
	elif shot_clock_running:
		shot_clock_label.text = "%.0f" % ceilf(maxf(0.0, shot_clock))
		shot_clock_label.add_theme_font_size_override("font_size", 15)
		shot_clock_label.add_theme_color_override("font_color", Color.WHITE)
	else:
		shot_clock_label.text = "—"
		shot_clock_label.add_theme_font_size_override("font_size", 15)
		shot_clock_label.add_theme_color_override("font_color", Color("#9aa7b5"))
	var possession = String(snapshot.get("possession_team_code", ""))
	var possession_name = String(controller.team_details.get(possession, {}).get("name", possession))
	possession_label.text = (
		"POS " + possession_name if not possession.is_empty() else "POS —"
	)
	possession_label.add_theme_color_override(
		"font_color",
		_color_from(controller.team_details.get(possession, {}).get("primary_color", "#cbd5e1"))
	)
	home_roster_panel.update_roster(
		home.get("active_player_ids", []),
		home.get("bench_player_ids", []),
		home.get("disqualified_player_ids", [])
	)
	away_roster_panel.update_roster(
		away.get("active_player_ids", []),
		away.get("bench_player_ids", []),
		away.get("disqualified_player_ids", [])
	)
	var coaching_indicators: Dictionary = snapshot.get("coaching_indicators", {})
	var featured_ids: Array = []
	var focus_ids: Array = []
	for team_code in coaching_indicators:
		var values: Dictionary = coaching_indicators[team_code]
		var featured_id = String(values.get("featured_player_id", ""))
		var focus_id = String(values.get("defensive_focus_player_id", ""))
		if not featured_id.is_empty():
			featured_ids.append(featured_id)
		if not focus_id.is_empty():
			focus_ids.append(focus_id)
	court_surface.set_coaching_highlights(featured_ids, focus_ids)
	if coaching_panel != null and controller.simulation != null:
		coaching_panel.update_values(
			snapshot.get("coaching", {}),
			bool(snapshot.get("timeout_legal", false)),
			String(snapshot.get("timeout_reason", ""))
		)
	var messages: Array = snapshot.get("events", [])
	var lines: Array[String] = []
	for message_value in messages.slice(maxi(0, messages.size() - 12)):
		var message: Dictionary = message_value
		var color = Color.from_string(
			String(message.get("team_color", "#cbd5e1")),
			Color("#cbd5e1")
		)
		lines.append(
			"[color=#%s]%s[/color]" % [
				color.to_html(false),
				_escape_bbcode(String(message.get("text", ""))),
			]
		)
	event_feed.text = "\n".join(lines)
	_update_controls()


func _apply_team_identity(is_home: bool, details: Dictionary) -> void:
	var code = String(details.get("team_code", details.get("code", "TEAM")))
	var name = String(details.get("name", code))
	var accent = _color_from(details.get("primary_color", details.get("color", "#777777")))
	var texture = details.get("logo_small")
	if not texture is Texture2D:
		texture = details.get("logo")
	var card = home_team_card if is_home else away_team_card
	var logo = home_logo if is_home else away_logo
	if is_home:
		home_code_label.text = "HOME  ·  " + code
		home_name_label.text = name
	else:
		away_code_label.text = "AWAY  ·  " + code
		away_name_label.text = name
	logo.texture = texture if texture is Texture2D else null
	logo.visible = texture is Texture2D
	var style = card.get_theme_stylebox("panel").duplicate() as StyleBoxFlat
	style.border_color = accent
	card.add_theme_stylebox_override("panel", style)


func _color_from(value) -> Color:
	if value is Color:
		return value
	return Color.from_string(String(value), Color("#344054"))


func _escape_bbcode(text: String) -> String:
	return text.replace("[", "[lb]").replace("]", "[rb]")


func _update_controls() -> void:
	if controller == null:
		return
	match controller.current_state:
		ControllerScript.State.READY, ControllerScript.State.COACHING_WINDOW:
			play_button.text = "Play"
			play_button.disabled = false
		ControllerScript.State.PAUSED:
			play_button.text = "Resume"
			play_button.disabled = false
		ControllerScript.State.PERIOD_BREAK:
			play_button.text = "Continue"
			play_button.disabled = false
		ControllerScript.State.GAME_FINAL:
			play_button.text = "Game Final"
			play_button.disabled = true
		ControllerScript.State.ERROR:
			play_button.text = "Error"
			play_button.disabled = true
		_:
			play_button.text = "Pause"
			play_button.disabled = false
	skip_button.disabled = not controller._step_active


func _format_clock(seconds: float) -> String:
	var safe_seconds = maxf(0.0, seconds)
	var whole = int(floor(safe_seconds))
	var minutes = int(whole / 60)
	var remainder = whole % 60
	if safe_seconds < 60.0:
		return "%d:%04.1f" % [minutes, safe_seconds - float(minutes * 60)]
	return "%d:%02d" % [minutes, remainder]


func _score_text(score: Dictionary, home_code: String, away_code: String) -> String:
	return "%d–%d" % [int(score.get(home_code, 0)), int(score.get(away_code, 0))]


func _set_penalty_text(label: Label, team_snapshot: Dictionary) -> void:
	var foul_count = int(team_snapshot.get("team_fouls_this_period", 0))
	var penalty = bool(team_snapshot.get("penalty_in_effect", false))
	label.text = "F %d%s" % [foul_count, "  ·  BONUS" if penalty else ""]
	label.add_theme_color_override(
		"font_color",
		Color("#f2c66d") if penalty else Color("#aebaca")
	)


func _pregame_team(team_code: String) -> Dictionary:
	var details: Dictionary = controller.team_details.get(team_code, {})
	var team_state = controller.simulation.game.team_state(team_code)
	var lineup: Array[Dictionary] = []
	if team_state != null:
		for player_id in team_state.active_player_ids:
			var metadata: Dictionary = controller.player_metadata.get(String(player_id), {})
			lineup.append({
				"name": String(metadata.get("display_name", player_id)),
				"jersey_number": String(metadata.get("jersey_number", "")),
				"slot": String(metadata.get("slot", "")),
			})
	return {
		"code": team_code,
		"name": String(details.get("name", team_code)),
		"arena": String(details.get("arena", "")),
		"color": _color_from(details.get("primary_color", "#b7c8dc")).to_html(false),
		"lineup": lineup,
	}
