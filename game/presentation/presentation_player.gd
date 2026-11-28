class_name PresentationPlayer
extends Node

const PacingProfileScript = preload("res://game/presentation/presentation_pacing_profile.gd")

signal command_applied(command: Dictionary)

var court
var playback_speed: float = 1.0
var paused: bool = false
var current_tween: Tween
var completed_commands: int = 0
var completed_movement_phases: int = 0
var synthetic_movement_targets: int = 0
var handler_movement_targets: int = 0
var off_ball_movement_targets: int = 0
var defensive_movement_targets: int = 0
var screen_movement_targets: int = 0
var transition_movement_targets: int = 0
var pacing_category_counts: Dictionary = {}
var phase_counts: Dictionary = {}
var planned_animation_seconds: float = 0.0
var _active_tween_speed: float = 1.0
var _run_id: int = 0


func attach(target) -> void:
	court = target


func play_commands(commands: Array, immediate: bool = false) -> bool:
	var run_id = _run_id
	for command in commands:
		if run_id != _run_id:
			return false
		if immediate:
			court.apply_command(command, true)
		else:
			await _execute(command, run_id)
		if run_id != _run_id:
			return false
		command_applied.emit(command)
		_record_command(command, not immediate)
	return true


func pause() -> void:
	paused = true
	if is_instance_valid(current_tween) and current_tween.is_valid():
		current_tween.pause()


func resume() -> void:
	paused = false
	if is_instance_valid(current_tween) and current_tween.is_valid():
		current_tween.set_speed_scale(
			playback_speed / maxf(0.1, _active_tween_speed)
		)
		_active_tween_speed = playback_speed
		current_tween.play()


func set_speed(value: float) -> void:
	playback_speed = clampf(value, 0.1, 8.0)
	if is_instance_valid(current_tween) and current_tween.is_valid():
		if not paused:
			current_tween.set_speed_scale(
				playback_speed / maxf(0.1, _active_tween_speed)
			)
		_active_tween_speed = playback_speed


func cancel() -> void:
	_run_id += 1
	paused = false
	if is_instance_valid(current_tween) and current_tween.is_valid():
		current_tween.kill()
	current_tween = null


func _execute(command: Dictionary, run_id: int) -> void:
	if court == null:
		return
	while paused and run_id == _run_id:
		await get_tree().process_frame
	var kind = String(command.get("kind", ""))
	var pacing_category = String(command.get("pacing_category", "normal_relocation"))
	var duration = PacingProfileScript.duration(pacing_category, playback_speed)
	match kind:
		"SET_FORMATION":
			await _move_targets(command, duration, run_id)
		"PASS_BALL":
			var receiver = String(command.get("secondary_player_id", ""))
			var target = court.marker_position(receiver)
			await _move_ball(target + Vector2(0.018, 0.025), duration, run_id)
			if run_id == _run_id and not receiver.is_empty():
				court.set_ball_owner(receiver)
		"SHOOT_BALL", "SHOW_FREE_THROW", "SHOW_JUMP_BALL":
			court.set_ball_owner("")
			var point = _decode_point(command.get("position", {}))
			await _move_ball(point, duration, run_id)
			if run_id == _run_id:
				court.ball_presenter.set_state(
					"made" if bool(command.get("metadata", {}).get("made", false)) else "flight"
				)
		"REBOUND_BALL":
			var rebounder = String(command.get("player_id", ""))
			await _move_ball(court.marker_position(rebounder), duration, run_id)
			if run_id == _run_id:
				court.set_ball_owner(rebounder)
		"TURNOVER", "BLOCK", "LOOSE_BALL":
			court.set_ball_owner("")
			var loose = _decode_point(command.get("position", {}))
			if loose.x >= 0.0:
				await _move_ball(loose, duration, run_id)
				if run_id == _run_id:
					court.ball_presenter.set_state("loose")
		"SHOW_INBOUND":
			court.set_ball_owner("")
			await _move_ball(_decode_point(command.get("position", {})), duration, run_id)
			if run_id == _run_id:
				court.ball_presenter.set_state("inbound")
		"PRESENTATION_BEAT":
			await _wait_duration(duration, run_id)
		"SET_BALL_OWNER":
			court.set_ball_owner(String(command.get("player_id", "")))
		"SUBSTITUTE_PLAYER", "RECONCILE":
			court.apply_command(command, true)
		_:
			court.apply_command(command, true)


func _move_targets(command: Dictionary, duration: float, run_id: int) -> void:
	var destinations: Dictionary = {}
	var moving: Array[Dictionary] = []
	var targets: Array = command.get("metadata", {}).get("targets", [])
	for target in targets:
		var player_id = String(target.get("player_id", ""))
		var point = _decode_point(target.get("position", {}))
		var marker = court.marker_by_id.get(player_id)
		if player_id.is_empty() or point.x < 0.0 or not is_instance_valid(marker):
			continue
		destinations[player_id] = point
		var target_position = court.marker_screen_position(player_id, point)
		if marker.position.distance_to(target_position) >= 1.0:
			moving.append({
				"marker": marker,
				"position": target_position,
				"role": String(target.get("role", "")),
			})
			_record_movement_target(command, String(target.get("role", "")))
	if not moving.is_empty():
		completed_movement_phases += 1
	if not moving.is_empty():
		var tween = create_tween().set_parallel(true)
		tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		tween.set_speed_scale(0.0 if paused else 1.0)
		current_tween = tween
		_active_tween_speed = playback_speed
		for movement in moving:
			tween.tween_property(movement.marker, "position", movement.position, duration)
		await _wait_tween(tween, run_id)
		current_tween = null
	if run_id == _run_id:
		for player_id in destinations:
			court.set_player_position(player_id, destinations[player_id])


func _move_ball(point: Vector2, duration: float, run_id: int) -> void:
	if point.x < 0.0 or not is_instance_valid(court.ball_presenter):
		return
	var target_position = court.ball_screen_position(point)
	if court.ball_presenter.position.distance_to(target_position) < 1.0:
		court.ball_position = point
		return
	var tween = create_tween()
	tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tween.set_speed_scale(0.0 if paused else 1.0)
	tween.tween_property(court.ball_presenter, "position", target_position, duration)
	current_tween = tween
	_active_tween_speed = playback_speed
	await _wait_tween(tween, run_id)
	if run_id == _run_id:
		court.ball_position = point
	current_tween = null


func _wait_tween(tween: Tween, run_id: int) -> void:
	while run_id == _run_id and is_instance_valid(tween) and tween.is_valid() and tween.is_running():
		await get_tree().process_frame


func _wait_duration(duration: float, run_id: int) -> void:
	var progress = 0.0
	while run_id == _run_id and progress < 1.0:
		if not paused:
			progress += get_process_delta_time() / maxf(0.06, duration)
		await get_tree().process_frame


func _decode_point(value) -> Vector2:
	if value is Dictionary:
		return Vector2(float(value.get("x", -1.0)), float(value.get("y", -1.0)))
	return Vector2(-1.0, -1.0)


func diagnostics() -> Dictionary:
	return {
		"completed_commands": completed_commands,
		"completed_movement_phases": completed_movement_phases,
		"synthetic_movement_targets": synthetic_movement_targets,
		"handler_movement_targets": handler_movement_targets,
		"off_ball_movement_targets": off_ball_movement_targets,
		"defensive_movement_targets": defensive_movement_targets,
		"screen_movement_targets": screen_movement_targets,
		"transition_movement_targets": transition_movement_targets,
		"pacing_category_counts": pacing_category_counts.duplicate(true),
		"phase_counts": phase_counts.duplicate(true),
		"planned_animation_seconds": planned_animation_seconds,
	}


func _record_command(command: Dictionary, animated: bool) -> void:
	completed_commands += 1
	var category = String(command.get("pacing_category", ""))
	if not category.is_empty():
		pacing_category_counts[category] = int(pacing_category_counts.get(category, 0)) + 1
	var phase = String(command.get("metadata", {}).get("phase", ""))
	if not phase.is_empty():
		phase_counts[phase] = int(phase_counts.get(phase, 0)) + 1
	if animated and category in [
		"formation_settle",
		"normal_relocation",
		"screen_approach",
		"action_development",
		"cut",
		"drive",
		"pass_flight",
		"catch_settle",
		"shot_setup",
		"shot_flight",
		"rebound_contest",
		"rebound_secure",
		"transition_run",
		"transition_arrive",
		"inbound_setup",
		"free_throw_setup",
		"free_throw_result",
	]:
		planned_animation_seconds += PacingProfileScript.duration(category, playback_speed)


func _record_movement_target(command: Dictionary, role: String) -> void:
	if not bool(command.get("presentation_only", false)):
		return
	synthetic_movement_targets += 1
	if role.contains("handler") or role.contains("driver"):
		handler_movement_targets += 1
	if role.contains("spacer") or role.contains("screener") or role.contains("screen_") \
	or role.contains("off_ball") or role.contains("relocation"):
		off_ball_movement_targets += 1
	if role.contains("defender") or role.contains("matchup") or role.contains("help_") \
	or role.contains("zone_guard") or role.contains("tag") or role.contains("pressure"):
		defensive_movement_targets += 1
	if role.contains("screen"):
		screen_movement_targets += 1
	if role.contains("lane_runner") or role.contains("rim_runner") or role.contains("rebounder_outlet"):
		handler_movement_targets += 1
	if String(command.get("pacing_category", "")).begins_with("transition_"):
		transition_movement_targets += 1
