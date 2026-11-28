extends Control

const CourtScript = preload("res://game/presentation/court_surface.gd")
const RosterPanelScript = preload("res://game/presentation/live_team_roster_panel.gd")
const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const RulesConfigScript = preload("res://game/models/rules_config.gd")
const CONTROLLER_PATH = "res://game/realtime/real_time_game_controller.gd"

var controller
var repository
var inputs: Dictionary = {}
var metadata: Dictionary = {}
var court
var home_panel
var away_panel
var scoreboard: Label
var status: Label
var team_details: Label
var feed: RichTextLabel
var pause_button: Button
var speed_option: OptionButton
var timeout_button: Button
var resume_timeout_button: Button
var coaching_controls: Array[Control] = []
var home_code: String = ""
var away_code: String = ""
var paused: bool = false
var _game_ready: bool = false
var _last_lineup: String = ""
var _last_event_count: int = -1
var _refresh_elapsed: float = 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	_start_game()


func _build_ui() -> void:
	var margin = MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for edge in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		margin.add_theme_constant_override(edge, 10)
	add_child(margin)
	var root = VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)
	margin.add_child(root)
	var title = Label.new()
	title.text = "PHASE 8D — REAL-TIME LIVE GAME  ·  DEVELOPMENT"
	title.add_theme_font_size_override("font_size", 20)
	root.add_child(title)
	scoreboard = Label.new()
	scoreboard.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	scoreboard.add_theme_font_size_override("font_size", 22)
	scoreboard.text = "Preparing game…"
	root.add_child(scoreboard)
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(status)

	var body = HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(body)
	var main = VBoxContainer.new()
	main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(main)
	court = CourtScript.new()
	court.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	court.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main.add_child(court)
	court.custom_minimum_size = Vector2(560, 240)
	var roster_row = HBoxContainer.new()
	main.add_child(roster_row)
	home_panel = RosterPanelScript.new()
	away_panel = RosterPanelScript.new()
	roster_row.add_child(home_panel)
	roster_row.add_child(away_panel)

	var sidebar_scroll = ScrollContainer.new()
	sidebar_scroll.custom_minimum_size.x = 290
	sidebar_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sidebar_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(sidebar_scroll)
	var sidebar = VBoxContainer.new()
	sidebar.custom_minimum_size.x = 275
	sidebar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sidebar_scroll.add_child(sidebar)
	var heading = Label.new()
	heading.text = "HOME COACHING"
	heading.add_theme_font_size_override("font_size", 17)
	sidebar.add_child(heading)
	var note = Label.new()
	note.text = "Request a timeout to adjust coaching. Changes apply through the game controller."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sidebar.add_child(note)
	_add_coaching_option(sidebar, "Offense", "offensive_philosophy", ["balanced", "bombs", "paint"])
	_add_coaching_option(sidebar, "Defense", "defensive_emphasis", ["balanced", "prop", "perim"])
	_add_coaching_option(sidebar, "Pace", "pace", ["slow", "normal", "fast"])
	_add_coaching_option(sidebar, "Coverage", "coverage", ["drop", "switch", "hedge", "ice"])
	timeout_button = _button(sidebar, "Request home timeout", _request_timeout)
	resume_timeout_button = _button(sidebar, "End timeout", _resume_timeout)
	team_details = Label.new()
	team_details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sidebar.add_child(team_details)
	var feed_title = Label.new()
	feed_title.text = "GAME FEED"
	feed_title.add_theme_font_size_override("font_size", 17)
	sidebar.add_child(feed_title)
	feed = RichTextLabel.new()
	feed.custom_minimum_size.y = 150
	feed.scroll_following = true
	sidebar.add_child(feed)

	var controls = HBoxContainer.new()
	root.add_child(controls)
	pause_button = _button(controls, "Pause", _toggle_pause)
	var speed_label = Label.new()
	speed_label.text = "  Speed "
	controls.add_child(speed_label)
	speed_option = OptionButton.new()
	for value in ["1x", "2x", "4x"]:
		speed_option.add_item(value)
	speed_option.item_selected.connect(_speed_selected)
	controls.add_child(speed_option)
	_button(controls, "Restart", _restart)
	_button(controls, "Development Menu", _menu)


func _start_game() -> void:
	repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_fail("BasketballDataRepository is unavailable.")
		return
	inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_fail(String(inputs.error))
		return
	if not ResourceLoader.exists(CONTROLLER_PATH):
		_fail("RealTimeGameController is not available.")
		return
	controller = load(CONTROLLER_PATH).new()
	add_child(controller)
	var issues: Array[String] = controller.configure(
		inputs.home_roster, inputs.away_roster, repository,
		inputs.home_coaching, inputs.away_coaching, 80123, RulesConfigScript.authentic()
	)
	if not issues.is_empty():
		_fail("Could not configure game: " + "; ".join(issues))
		return
	var result: Dictionary = controller.start_game()
	if not bool(result.get("accepted", false)):
		_fail("Could not start game: " + String(result.get("error", "Unknown error")))
		return
	home_code = String(inputs.home_roster.pfa_team_code)
	away_code = String(inputs.away_roster.pfa_team_code)
	metadata = FactoryScript.build_player_metadata(repository, inputs)
	for id in metadata:
		metadata[id]["display_name"] = metadata[id].get("name", id)
	var colors = FactoryScript.build_team_colors(repository, inputs)
	home_panel.configure({"team_code": home_code, "primary_color": colors.get(home_code, "#2f7bff")}, metadata)
	away_panel.configure({"team_code": away_code, "primary_color": colors.get(away_code, "#e03232")}, metadata)
	court.initialize(home_code, away_code, colors, metadata, _court_snapshot())
	_game_ready = true
	_sync_coaching_options()
	status.text = "Opening tip · 1x is one game second per real second while the clock runs."
	_refresh()


func _process(delta: float) -> void:
	if not _game_ready or not is_instance_valid(controller):
		return
	var world = controller.world
	for agent in world.agents:
		court.set_player_position(agent.player_id, agent.position)
	court.set_ball_owner(world.ball_owner_id)
	court.set_ball_position(world.ball_position)
	_refresh_elapsed += delta
	if _refresh_elapsed >= 0.2:
		_refresh_elapsed = 0.0
		_refresh()


func _court_snapshot() -> Dictionary:
	var world = controller.world
	var active = {home_code: [], away_code: []}
	var positions: Dictionary = {}
	var slots: Dictionary = {}
	for agent in world.agents:
		active[agent.team_code].append(agent.player_id)
		positions[agent.player_id] = {"x": agent.position.x, "y": agent.position.y}
		slots[agent.player_id] = agent.slot
	return {
		"active_player_ids": active, "player_positions": positions, "player_slots": slots,
		"ball_owner_id": world.ball_owner_id,
		"ball_position": {"x": world.ball_position.x, "y": world.ball_position.y},
		"ball_state": world.ball_state,
	}


func _refresh() -> void:
	var authority = controller.game_authority
	var game = authority.game
	if game == null:
		return
	var lineup = str(game.home.active_player_ids) + str(game.away.active_player_ids)
	if lineup != _last_lineup:
		_last_lineup = lineup
		court.apply_snapshot(_court_snapshot())
	var period_text = "OT%d" % game.overtime_number if game.phase == "overtime" else "Q%d" % (game.period_index + 1)
	var clock = maxi(0, ceili(game.game_clock_seconds))
	scoreboard.text = "%s  %d  —  %d  %s      %s  %d:%02d     SHOT %.1f     POS %s" % [
		home_code, game.home.score, game.away.score, away_code, period_text,
		clock / 60, clock % 60, game.shot_clock_seconds,
		game.possession_team_code if not game.possession_team_code.is_empty() else "—",
	]
	court.score = authority.score_map()
	court.period = game.period_index + 1
	court.game_clock_seconds = game.game_clock_seconds
	court.shot_clock_seconds = game.shot_clock_seconds
	court.possession_team_code = game.possession_team_code
	court.flow = authority.current_flow_name()
	for pair in [[home_panel, game.home], [away_panel, game.away]]:
		var team = pair[1]
		pair[0].update_roster(team.active_player_ids, team.available_bench_ids, team.disqualified_ids.keys())
	team_details.text = _team_summary(game.home, game) + "\n" + _team_summary(game.away, game)
	var in_control = game.flow == game.Flow.LIVE_BALL and game.possession_team_code == home_code
	var legal = authority.rules.validate_timeout_request(game, home_code, in_control)
	var ball_controlled = controller.world.ball.state == "CONTROLLED" and controller.world.possession_team_code == home_code
	var timeout_legal = legal.accepted and (game.flow != game.Flow.LIVE_BALL or ball_controlled)
	timeout_button.disabled = not timeout_legal
	timeout_button.tooltip_text = "" if timeout_legal else ("Home must control the ball." if legal.accepted else legal.reason)
	var in_timeout = game.flow == game.Flow.TIMEOUT
	resume_timeout_button.disabled = not in_timeout
	for control in coaching_controls:
		control.disabled = not in_timeout
	pause_button.text = "Resume" if paused else "Pause"
	if game.final:
		status.text = "Final · Winner: " + game.winner_team_code
		pause_button.disabled = true
		speed_option.disabled = true
	elif not controller.error.is_empty():
		status.text = "Game stopped: " + controller.error
		pause_button.disabled = true
		speed_option.disabled = true
	var events: Array = authority.gameplay_events
	if events.size() != _last_event_count:
		_last_event_count = events.size()
		var lines: Array[String] = []
		for event in events.slice(maxi(0, events.size() - 30)):
			var player = String(event.get("player_id", ""))
			var player_name = String(metadata.get(player, {}).get("display_name", player))
			lines.append("%s %s  %s %s" % [
				_format_clock(float(event.get("game_clock_seconds", 0))),
				String(event.get("team_code", "")),
				String(event.get("kind", "")).replace("_", " ").capitalize(), player_name,
			])
		feed.text = "\n".join(lines)


func _team_summary(team, game) -> String:
	var used = team.timeouts_overtime_used if game.phase == "overtime" else team.timeouts_regulation_used
	var total = game.config.timeouts_overtime if game.phase == "overtime" else game.config.timeouts_regulation
	var foul_list: Array[String] = []
	for id in team.player_fouls:
		if int(team.player_fouls[id]) > 0:
			foul_list.append("%s %d" % [metadata.get(id, {}).get("display_name", id), team.player_fouls[id]])
	var bench: Array[String] = []
	for id in team.available_bench_ids:
		bench.append(String(metadata.get(id, {}).get("display_name", id)))
	var team_fouls: int = 0
	if game.phase == "overtime":
		if game.overtime_number > 0 and team.team_fouls_overtime.size() >= game.overtime_number:
			team_fouls = team.team_fouls_overtime[game.overtime_number - 1]
	elif game.period_index < team.team_fouls_regulation.size():
		team_fouls = team.team_fouls_regulation[game.period_index]
	return "%s · TO used %d/%d · Team fouls %d\nBench: %s\nFouls: %s" % [
		team.team_code, used, total, team_fouls, ", ".join(bench),
		", ".join(foul_list) if not foul_list.is_empty() else "none",
	]


func _format_clock(seconds: float) -> String:
	var value = maxi(0, ceili(seconds))
	return "%d:%02d" % [value / 60, value % 60]


func _add_coaching_option(parent: Control, title: String, field: String, values: Array) -> void:
	var row = HBoxContainer.new()
	parent.add_child(row)
	var label = Label.new()
	label.text = title
	label.custom_minimum_size.x = 78
	row.add_child(label)
	var option = OptionButton.new()
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for value in values:
		option.add_item(String(value).capitalize())
		option.set_item_metadata(option.item_count - 1, value)
	option.set_meta("field", field)
	option.item_selected.connect(_coaching_selected.bind(option))
	row.add_child(option)
	coaching_controls.append(option)


func _sync_coaching_options() -> void:
	var coaching = controller.game_authority.game.home.coaching
	for control in coaching_controls:
		var option: OptionButton = control
		var value = String(coaching.get(String(option.get_meta("field"))))
		for index in range(option.item_count):
			if String(option.get_item_metadata(index)) == value:
				option.select(index)
				break


func _coaching_selected(index: int, option: OptionButton) -> void:
	var coaching = controller.game_authority.game.home.coaching.copy_state()
	coaching.set(String(option.get_meta("field")), option.get_item_metadata(index))
	var result: Dictionary = controller.update_coaching(home_code, coaching)
	status.text = "Coaching updated." if result.get("accepted", false) else String(result.get("error", "Coaching change rejected."))
	_sync_coaching_options()


func _request_timeout() -> void:
	var game = controller.game_authority.game
	var in_control = game.flow == game.Flow.LIVE_BALL and game.possession_team_code == home_code
	var result: Dictionary = controller.request_timeout(home_code, in_control)
	status.text = "Timeout granted. Coaching changes are available." if result.get("accepted", false) else String(result.get("error", "Timeout rejected."))
	_refresh()


func _resume_timeout() -> void:
	var result: Dictionary = controller.resume_after_timeout()
	status.text = "Timeout ended." if result.get("accepted", false) else String(result.get("error", "Could not end timeout."))
	_refresh()


func _toggle_pause() -> void:
	paused = not paused
	controller.set_paused(paused)
	pause_button.text = "Resume" if paused else "Pause"


func _speed_selected(index: int) -> void:
	controller.set_speed([1.0, 2.0, 4.0][index])


func _button(parent: Control, text: String, callback: Callable) -> Button:
	var button = Button.new()
	button.text = text
	button.pressed.connect(callback)
	parent.add_child(button)
	return button


func _fail(message: String) -> void:
	status.text = message
	pause_button.disabled = true
	speed_option.disabled = true
	timeout_button.disabled = true
	resume_timeout_button.disabled = true
	for control in coaching_controls:
		control.disabled = true


func _restart() -> void:
	get_tree().reload_current_scene()


func _menu() -> void:
	get_tree().change_scene_to_file("res://game/presentation/development_entry.tscn")
