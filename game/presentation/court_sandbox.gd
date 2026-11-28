extends Control

const AdapterScript = preload("res://game/presentation/visualization_adapter.gd")
const CourtSurfaceScript = preload("res://game/presentation/court_surface.gd")
const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const PresentationPlayerScript = preload("res://game/presentation/presentation_player.gd")
const StateScript = preload("res://game/presentation/presentation_state.gd")

var repository
var game_result
var simulation
var inputs: Dictionary = {}
var player_metadata: Dictionary = {}
var team_colors: Dictionary = {}
var commands_by_chunk: Array = []
var display_state
var adapter
var court
var presentation_player
var chunk_cursor: int = 0
var playback_active: bool = false
var playback_paused: bool = false
var playback_speed: float = 1.0
var _playback_token: int = 0
var _log_file: FileAccess

var _status_label: Label
var _score_label: Label
var _clock_label: Label
var _event_label: Label
var _possession_label: Label
var _chunk_label: Label
var _play_button: Button
var _pause_button: Button
var _next_button: Button
var _restart_button: Button
var _generate_button: Button
var _validate_button: Button
var _speed_picker: OptionButton


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	_log_file = FileAccess.open("user://phase6b_sandbox.log", FileAccess.WRITE)
	repository = get_node_or_null("/root/BasketballDataRepository")
	presentation_player = PresentationPlayerScript.new()
	add_child(presentation_player)
	presentation_player.attach(court)
	if repository == null or not repository.loaded:
		_set_status("BasketballDataRepository is unavailable.")
		return
	_generate_game()


func _exit_tree() -> void:
	if is_instance_valid(presentation_player):
		presentation_player.cancel()
	if _log_file != null:
		_log_file.flush()
		_log_file.close()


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
	title.text = "PHASE 6B — COURT CHOREOGRAPHY SANDBOX (presentation only)"
	title.add_theme_font_size_override("font_size", 22)
	layout.add_child(title)
	_status_label = Label.new()
	_status_label.text = "Preparing deterministic validation game…"
	layout.add_child(_status_label)

	var controls = HBoxContainer.new()
	controls.add_theme_constant_override("separation", 6)
	layout.add_child(controls)
	_generate_button = _add_button(controls, "Generate / Load seed 80123", _on_generate_pressed)
	_play_button = _add_button(controls, "Play", _on_play_pressed)
	_pause_button = _add_button(controls, "Pause", _on_pause_pressed)
	_next_button = _add_button(controls, "Next Chunk", _on_next_pressed)
	_restart_button = _add_button(controls, "Restart Stream", _on_restart_pressed)
	_validate_button = _add_button(controls, "Validate All (Instant)", _on_validate_pressed)
	_speed_picker = OptionButton.new()
	_speed_picker.add_item("1×", 1)
	_speed_picker.add_item("2×", 2)
	_speed_picker.add_item("4×", 4)
	_speed_picker.item_selected.connect(_on_speed_selected)
	controls.add_child(_speed_picker)

	var body = HSplitContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.split_offset = -270
	layout.add_child(body)
	court = CourtSurfaceScript.new()
	court.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	court.size_flags_vertical = Control.SIZE_EXPAND_FILL
	court.custom_minimum_size = Vector2(560.0, 330.0)
	body.add_child(court)
	var side_panel = PanelContainer.new()
	side_panel.custom_minimum_size = Vector2(250.0, 0.0)
	body.add_child(side_panel)
	var diagnostics = VBoxContainer.new()
	diagnostics.add_theme_constant_override("separation", 8)
	side_panel.add_child(diagnostics)
	_score_label = _add_info_label(diagnostics, "Score: —")
	_clock_label = _add_info_label(diagnostics, "Period / clock: —")
	_possession_label = _add_info_label(diagnostics, "Possession: —")
	_event_label = _add_info_label(diagnostics, "Event: —")
	_chunk_label = _add_info_label(diagnostics, "Chunk: —")
	var note = Label.new()
	note.text = "Markers and ball are placeholders. Group choreography reads existing events and coaching; playback never advances simulation or invents outcomes."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.size_flags_vertical = Control.SIZE_EXPAND_FILL
	diagnostics.add_child(note)


func _generate_game() -> void:
	_stop_playback()
	_set_status("Generating deterministic Phase 5 game…")
	_generate_button.disabled = true
	var generated = FactoryScript.generate_game(repository)
	_generate_button.disabled = false
	if generated.has("error"):
		_set_status(String(generated.error))
		_log("generation_error=" + String(generated.error))
		return
	simulation = generated.simulation
	game_result = generated.result
	inputs = generated.inputs
	player_metadata = FactoryScript.build_player_metadata(repository, inputs)
	team_colors = FactoryScript.build_team_colors(repository, inputs)
	var initial_chunk: Dictionary = game_result.event_chunks[0]
	var result_before = JSON.stringify(game_result.to_dictionary())
	var chunks_before = JSON.stringify(game_result.event_chunks)
	var rng_before = simulation.random.draw_count
	var coaching_by_team = FactoryScript.build_coaching_by_team(inputs)
	adapter = AdapterScript.new()
	adapter.configure(initial_chunk.state_before, player_metadata, coaching_by_team)
	commands_by_chunk = adapter.translate_stream(game_result.event_chunks)
	var first_serialized = JSON.stringify(commands_by_chunk)
	var repeated_adapter = AdapterScript.new()
	repeated_adapter.configure(initial_chunk.state_before, player_metadata, coaching_by_team)
	var repeated = repeated_adapter.translate_stream(game_result.event_chunks)
	var deterministic = first_serialized == JSON.stringify(repeated)
	var result_after = JSON.stringify(game_result.to_dictionary())
	var chunks_after = JSON.stringify(game_result.event_chunks)
	var rng_after = simulation.random.draw_count
	var non_interference = result_before == result_after and chunks_before == chunks_after \
		and rng_before == rng_after
	if not deterministic or not non_interference:
		_set_status("Presentation determinism or non-interference check failed.")
		_log("presentation_determinism=" + str(deterministic))
		_log("presentation_non_interference=" + str(non_interference))
		return
	_reset_presentation()
	chunk_cursor = 0
	var unsupported = adapter.unsupported_events.size()
	_set_status("Loaded seed %d: %d chunks, %d events; presentation deterministic." % [
		game_result.seed_value, game_result.event_chunks.size(), game_result.gameplay_events.size(),
	])
	_log("seed=" + str(game_result.seed_value))
	_log("event_count=" + str(game_result.gameplay_events.size()))
	_log("chunk_count=" + str(game_result.event_chunks.size()))
	_log("rng_draw_count=" + str(game_result.rng_draw_count))
	_log("presentation_determinism=" + str(deterministic))
	_log("presentation_non_interference=" + str(non_interference))
	_log("unsupported_translations=" + str(unsupported))
	_log("persistent_marker_nodes=" + str(court.player_markers.size()))
	_log("persistent_ball_presenters=" + str(1 if is_instance_valid(court.ball_presenter) else 0))
	_update_diagnostics()


func _reset_presentation() -> void:
	if game_result == null or game_result.event_chunks.is_empty():
		return
	var initial: Dictionary = game_result.event_chunks[0].state_before
	display_state = StateScript.new()
	display_state.configure(initial, player_metadata)
	court.initialize(
		display_state.home_team_code,
		display_state.away_team_code,
		team_colors,
		player_metadata,
		display_state.to_dictionary()
	)
	if is_instance_valid(presentation_player):
		presentation_player.attach(court)
	_update_diagnostics()


func _play_loop(token: int) -> void:
	while playback_active and token == _playback_token and chunk_cursor < commands_by_chunk.size():
		var commands: Array = commands_by_chunk[chunk_cursor]
		var complete = await presentation_player.play_commands(commands)
		if not complete or token != _playback_token:
			return
		var validation = _apply_commands_to_state(commands)
		if not validation.is_empty():
			_set_status("Presentation state invalid: " + "; ".join(validation))
			_log("presentation_state_error=" + "; ".join(validation))
			_stop_playback()
			return
		chunk_cursor += 1
		_update_diagnostics()
	playback_active = false
	playback_paused = false
	presentation_player.pause()
	if chunk_cursor >= commands_by_chunk.size():
		_set_status("Game Final reached — score and winner match the event stream.")
		_log("playback_reached_game_final=true")
	_update_controls()


func _consume_next_chunk_immediately() -> void:
	if chunk_cursor >= commands_by_chunk.size():
		return
	var commands: Array = commands_by_chunk[chunk_cursor]
	await presentation_player.play_commands(commands, true)
	var validation = _apply_commands_to_state(commands)
	if not validation.is_empty():
		_set_status("Presentation state invalid: " + "; ".join(validation))
		_log("presentation_state_error=" + "; ".join(validation))
		return
	chunk_cursor += 1
	_update_diagnostics()
	if chunk_cursor >= commands_by_chunk.size():
		_set_status("Game Final reached — score and winner match the event stream.")
		_log("playback_reached_game_final=true")


func _apply_commands_to_state(commands: Array) -> Array[String]:
	for command in commands:
		display_state.apply_command(command)
	return display_state.validate()


func _on_generate_pressed() -> void:
	_generate_game()


func _on_play_pressed() -> void:
	if game_result == null or chunk_cursor >= commands_by_chunk.size():
		return
	if playback_active and playback_paused:
		playback_paused = false
		presentation_player.resume()
		_set_status("Playing existing event stream at %.0fx." % playback_speed)
		_update_controls()
		return
	if playback_active:
		return
	playback_active = true
	playback_paused = false
	presentation_player.resume()
	_playback_token += 1
	_set_status("Playing existing event stream at %.0fx." % playback_speed)
	_update_controls()
	await _play_loop(_playback_token)


func _on_pause_pressed() -> void:
	if not playback_active:
		return
	playback_paused = not playback_paused
	if playback_paused:
		presentation_player.pause()
		_set_status("Paused at chunk boundary/current animation; simulation remains untouched.")
	else:
		presentation_player.resume()
		_set_status("Playing existing event stream at %.0fx." % playback_speed)
	_update_controls()


func _on_next_pressed() -> void:
	if game_result == null or chunk_cursor >= commands_by_chunk.size():
		return
	_playback_token += 1
	playback_active = false
	playback_paused = false
	presentation_player.cancel()
	_update_controls()
	await _consume_next_chunk_immediately()
	if chunk_cursor < commands_by_chunk.size():
		_set_status("Consumed one chunk. %d / %d complete." % [
			chunk_cursor, commands_by_chunk.size(),
		])
	_update_controls()


func _on_restart_pressed() -> void:
	_stop_playback()
	chunk_cursor = 0
	_reset_presentation()
	_set_status("Reset to the beginning of the same event stream; no reroll.")
	_update_controls()


func _on_validate_pressed() -> void:
	if game_result == null:
		return
	_stop_playback()
	chunk_cursor = 0
	_reset_presentation()
	_validate_button.disabled = true
	var valid = true
	for index in range(commands_by_chunk.size()):
		var commands: Array = commands_by_chunk[index]
		var played = await presentation_player.play_commands(commands, true)
		if not played:
			valid = false
			break
		var issues = _apply_commands_to_state(commands)
		if not issues.is_empty():
			_set_status("Full playback stopped at chunk %d: %s" % [index, "; ".join(issues)])
			_log("full_playback_issue_chunk_%d=%s" % [index, "; ".join(issues)])
			valid = false
			break
		chunk_cursor += 1
		if index % 20 == 0:
			_update_diagnostics()
			await get_tree().process_frame
	var final_score_matches = display_state.score == game_result.final_score
	var reached_final = (
		chunk_cursor == game_result.event_chunks.size()
		and display_state.final
		and display_state.winner_team_code == game_result.winner_team_code
		and final_score_matches
	)
	valid = (
		valid
		and reached_final
		and court.player_markers.size() == 10
		and court.marker_by_id.size() == 10
		and is_instance_valid(court.ball_presenter)
		and adapter.unsupported_events.is_empty()
	)
	_validate_button.disabled = false
	_set_status("Full sandbox playback %s: %d / %d chunks; winner %s, score %s." % [
		"PASS" if valid else "FAIL",
		chunk_cursor,
		game_result.event_chunks.size(),
		display_state.winner_team_code,
		str(display_state.score),
	])
	_log("sandbox_complete_playback=" + str(valid))
	_log("sandbox_chunks_consumed=" + str(chunk_cursor))
	_log("sandbox_final_score=" + str(display_state.score))
	_log("sandbox_final_winner=" + display_state.winner_team_code)
	_log("sandbox_persistent_markers=" + str(court.player_markers.size()))
	_log("sandbox_persistent_ball_presenters=" + str(1 if is_instance_valid(court.ball_presenter) else 0))
	_update_diagnostics()


func _on_speed_selected(index: int) -> void:
	var id = _speed_picker.get_item_id(index)
	playback_speed = float(id)
	if is_instance_valid(presentation_player):
		presentation_player.set_speed(playback_speed)
	_set_status("Playback speed: %.0fx (presentation timing only)." % playback_speed)


func _stop_playback() -> void:
	_playback_token += 1
	playback_active = false
	playback_paused = false
	if is_instance_valid(presentation_player):
		presentation_player.cancel()
	_update_controls()


func _update_controls() -> void:
	if not is_instance_valid(_play_button):
		return
	_play_button.text = "Resume" if playback_active and playback_paused else "Play"
	_pause_button.disabled = not playback_active
	_pause_button.text = "Resume" if playback_paused else "Pause"
	_next_button.disabled = game_result == null or chunk_cursor >= commands_by_chunk.size()
	_restart_button.disabled = game_result == null
	_validate_button.disabled = game_result == null or playback_active


func _update_diagnostics() -> void:
	if game_result == null or display_state == null:
		return
	var home = display_state.home_team_code
	var away = display_state.away_team_code
	_score_label.text = "Score: %s %d — %d %s" % [
		home, int(display_state.score.get(home, 0)),
		int(display_state.score.get(away, 0)), away,
	]
	_clock_label.text = "Period %d | %s | %.1f s" % [
		display_state.period, display_state.flow, display_state.game_clock_seconds,
	]
	_possession_label.text = "Possession: %s | ball: %s%s" % [
		display_state.possession_team_code,
		display_state.ball_owner_id if not display_state.ball_owner_id.is_empty() else display_state.ball_state,
		" (visual choice)" if display_state.ball_owner_is_synthetic else "",
	]
	var current_kind = "—"
	var current_chunk = -1
	if chunk_cursor > 0 and chunk_cursor <= game_result.event_chunks.size():
		current_chunk = chunk_cursor - 1
		var events: Array = game_result.event_chunks[current_chunk].get("events", [])
		if not events.is_empty():
			current_kind = String(events.back().get("kind", ""))
	_event_label.text = "Current event: " + current_kind
	_chunk_label.text = "Chunk %d / %d | mapped players: %d" % [
		current_chunk + 1, game_result.event_chunks.size(), court.marker_by_id.size(),
	]
	_update_controls()


func _add_button(parent: HBoxContainer, text_value: String, callback: Callable) -> Button:
	var button = Button.new()
	button.text = text_value
	button.pressed.connect(callback)
	parent.add_child(button)
	return button


func _add_info_label(parent: VBoxContainer, text_value: String) -> Label:
	var label = Label.new()
	label.text = text_value
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label


func _set_status(message: String) -> void:
	if is_instance_valid(_status_label):
		_status_label.text = message
	if _log_file != null:
		_log_file.store_line(message)
		_log_file.flush()


func _log(message: String) -> void:
	if _log_file != null:
		_log_file.store_line(message)
		_log_file.flush()
