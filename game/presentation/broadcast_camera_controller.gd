class_name BroadcastCameraController
extends Node

const PacingProfileScript = preload("res://game/presentation/presentation_pacing_profile.gd")
const DEFAULT_TRANSITION_SECONDS := 0.22
const MAX_HISTORY := 512

var arena_stage: Control
var court_surface: Control
var camera_enabled: bool = true
var reduced_motion: bool = false
var playback_speed: float = 1.0
var current_state: String = "LIVE_PLAY"
var state_history: Array[String] = []
var paused: bool = false
var is_transitioning: bool:
	get:
		return is_instance_valid(_tween) and _tween.is_valid() and _tween.is_running()
var _base_position: Vector2 = Vector2.ZERO
var _base_size: Vector2 = Vector2.ZERO
var _last_ball_position: Vector2 = Vector2(0.5, 0.5)
var _last_tracked_ball_position: Vector2 = Vector2(0.5, 0.5)
var _tween: Tween
var _active_tween_speed: float = 1.0
var _transition_id: int = 0


func configure(stage: Control, surface: Control) -> void:
	arena_stage = stage
	court_surface = surface
	if arena_stage != null and arena_stage.has_signal("court_layout_changed"):
		if not arena_stage.court_layout_changed.is_connected(_on_court_layout_changed):
			arena_stage.court_layout_changed.connect(_on_court_layout_changed)
	_capture_base_layout()


func transition_to(
	state: String,
	ball_position: Vector2,
	track_ball: bool = false,
	immediate: bool = false
) -> bool:
	if state.is_empty() or not is_instance_valid(court_surface):
		return true
	_last_ball_position = _clamped_point(ball_position)
	var should_track_ball = track_ball \
		and _last_tracked_ball_position.distance_to(_last_ball_position) >= 0.12
	if should_track_ball:
		_last_tracked_ball_position = _last_ball_position
	if current_state != state:
		current_state = state
		state_history.append(state)
		while state_history.size() > MAX_HISTORY:
			state_history.pop_front()
	var target: Dictionary = _target_transform(state, _last_ball_position, should_track_ball)
	if court_surface.scale.is_equal_approx(target.scale) \
	and court_surface.position.distance_to(target.position) < 1.0:
		return true
	_cancel_tween()
	if immediate or paused or not camera_enabled or reduced_motion \
	or _base_size.x <= 0.0 or _base_size.y <= 0.0:
		_apply_transform(target)
		return true
	var generation = _transition_id
	_tween = create_tween().set_parallel(true)
	_tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_tween.set_speed_scale(1.0)
	_active_tween_speed = playback_speed
	var duration = PacingProfileScript.duration("camera_transition", playback_speed)
	_tween.tween_property(court_surface, "scale", target.scale, duration)
	_tween.tween_property(court_surface, "position", target.position, duration)
	while generation == _transition_id \
	and is_instance_valid(_tween) \
	and _tween.is_valid() \
	and _tween.is_running():
		await get_tree().process_frame
	return generation == _transition_id


func set_preferences(enabled: bool, use_reduced_motion: bool) -> void:
	camera_enabled = enabled
	reduced_motion = use_reduced_motion
	cancel_and_reconcile(current_state, _last_ball_position)


func set_playback_speed(value: float) -> void:
	playback_speed = clampf(value, 0.1, 8.0)
	if is_instance_valid(_tween) and _tween.is_valid():
		if not paused:
			_tween.set_speed_scale(playback_speed / maxf(0.1, _active_tween_speed))
		_active_tween_speed = playback_speed


func pause_camera() -> void:
	paused = true
	if is_instance_valid(_tween) and _tween.is_valid():
		_tween.pause()


func resume_camera() -> void:
	paused = false
	if is_instance_valid(_tween) and _tween.is_valid():
		_tween.set_speed_scale(playback_speed / maxf(0.1, _active_tween_speed))
		_active_tween_speed = playback_speed
		_tween.play()


func cancel_and_reconcile(state: String, ball_position: Vector2) -> void:
	_last_ball_position = _clamped_point(ball_position)
	if not state.is_empty() and current_state != state:
		current_state = state
		state_history.append(state)
		while state_history.size() > MAX_HISTORY:
			state_history.pop_front()
	_cancel_tween()
	_apply_transform(_target_transform(current_state, _last_ball_position, false))


func diagnostics() -> Dictionary:
	return {
		"enabled": camera_enabled,
		"reduced_motion": reduced_motion,
		"state": current_state,
		"state_history": state_history.duplicate(),
		"transitioning": is_transitioning,
		"paused": paused,
		"playback_speed": playback_speed,
		"surface_position": court_surface.position if is_instance_valid(court_surface) else Vector2.ZERO,
		"surface_scale": court_surface.scale if is_instance_valid(court_surface) else Vector2.ONE,
	}


func _on_court_layout_changed() -> void:
	_capture_base_layout()
	_apply_transform(_target_transform(current_state, _last_ball_position, false))


func _capture_base_layout() -> void:
	if not is_instance_valid(court_surface):
		return
	_base_position = court_surface.position
	_base_size = court_surface.size


func _target_transform(state: String, ball_position: Vector2, track_ball: bool) -> Dictionary:
	var zoom = 1.0
	if camera_enabled and not reduced_motion:
		match state:
			"TRANSITION", "PERIOD_BREAK": zoom = 0.98
			"FREE_THROW", "JUMP_BALL", "INBOUND", "GAME_FINAL": zoom = 1.02
	var pan = Vector2.ZERO
	if camera_enabled and not reduced_motion and track_ball \
	and state in ["LIVE_PLAY", "INBOUND"]:
		pan.x = -clampf(ball_position.x - 0.5, -0.5, 0.5) * _base_size.x * 0.04
		pan.y = -clampf(ball_position.y - 0.5, -0.5, 0.5) * _base_size.y * 0.025
	var center = _base_position + _base_size * 0.5 + pan
	var scale_value = Vector2.ONE * zoom
	return {
		"scale": scale_value,
		"position": center - _base_size * scale_value * 0.5,
	}


func _apply_transform(target: Dictionary) -> void:
	if not is_instance_valid(court_surface):
		return
	court_surface.scale = target.get("scale", Vector2.ONE)
	court_surface.position = target.get("position", _base_position)


func _cancel_tween() -> void:
	_transition_id += 1
	if is_instance_valid(_tween) and _tween.is_valid():
		_tween.kill()
	_tween = null
	_active_tween_speed = playback_speed


func _clamped_point(value: Vector2) -> Vector2:
	return Vector2(clampf(value.x, 0.0, 1.0), clampf(value.y, 0.0, 1.0))
