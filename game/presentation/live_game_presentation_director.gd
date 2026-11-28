class_name LiveGamePresentationDirector
extends Node

var audio_system: LiveGameAudioSystem
var camera_controller: BroadcastCameraController
var reaction_layer: ArenaReactionLayer
var cue_counts: Dictionary = {}
var last_cue_ids: Array[String] = []


func configure(
	audio: LiveGameAudioSystem,
	camera: BroadcastCameraController,
	reactions: ArenaReactionLayer
) -> void:
	audio_system = audio
	camera_controller = camera
	reaction_layer = reactions


func begin_game() -> void:
	if is_instance_valid(audio_system):
		audio_system.start_ambience()
	if is_instance_valid(camera_controller):
		camera_controller.cancel_and_reconcile("JUMP_BALL", Vector2(0.5, 0.5))
	if is_instance_valid(reaction_layer):
		reaction_layer.clear_transients()


func prepare_cues(
	cues: Array[Dictionary],
	ball_position: Vector2,
	immediate: bool = false
) -> bool:
	var camera_state = ""
	var track_ball = false
	for cue in cues:
		if not String(cue.get("camera_state", "")).is_empty():
			camera_state = String(cue.get("camera_state", ""))
			track_ball = bool(cue.get("track_ball", false))
	if is_instance_valid(camera_controller) and not camera_state.is_empty():
		return await camera_controller.transition_to(
			camera_state,
			ball_position,
			track_ball,
			immediate
		)
	return true


func present_cues(
	cues: Array[Dictionary],
	ball_position: Vector2,
	immediate: bool = false
) -> bool:
	last_cue_ids.clear()
	for cue in cues:
		var cue_id = String(cue.get("cue_id", ""))
		if not cue_id.is_empty():
			last_cue_ids.append(cue_id)
		var kind = String(cue.get("source_kind", ""))
		cue_counts[kind] = int(cue_counts.get(kind, 0)) + 1
		if is_instance_valid(audio_system):
			audio_system.play_cues(cue.get("audio_cues", []))
		var crowd_level = String(cue.get("crowd_level", "ambient"))
		if crowd_level != "ambient":
			if is_instance_valid(reaction_layer):
				reaction_layer.set_crowd_response(
					crowd_level,
					String(cue.get("crowd_bias", "neutral")),
					String(cue.get("team_color", "#b7c8dc"))
				)
			if is_instance_valid(audio_system):
				audio_system.play_cue("crowd_" + crowd_level)
		if is_instance_valid(reaction_layer):
			reaction_layer.trigger_effect(
				String(cue.get("effect", "")),
				ball_position
			)
	return true


func pause() -> void:
	if is_instance_valid(audio_system):
		audio_system.pause_audio()
	if is_instance_valid(camera_controller):
		camera_controller.pause_camera()
	if is_instance_valid(reaction_layer):
		reaction_layer.pause_effects()


func resume() -> void:
	if is_instance_valid(audio_system):
		audio_system.resume_audio()
	if is_instance_valid(camera_controller):
		camera_controller.resume_camera()
	if is_instance_valid(reaction_layer):
		reaction_layer.resume_effects()


func cancel_and_reconcile(snapshot: Dictionary, ball_position: Vector2) -> void:
	if is_instance_valid(audio_system):
		audio_system.resume_audio()
		audio_system.stop_cues()
	if is_instance_valid(reaction_layer):
		reaction_layer.resume_effects()
		reaction_layer.clear_transients()
	if is_instance_valid(camera_controller):
		camera_controller.resume_camera()
		camera_controller.cancel_and_reconcile(
			_camera_state_for_snapshot(snapshot),
			ball_position
		)


func reconcile(state: String, ball_position: Vector2) -> void:
	if is_instance_valid(reaction_layer):
		reaction_layer.clear_transients()
	if is_instance_valid(camera_controller):
		camera_controller.cancel_and_reconcile(state, ball_position)


func set_playback_speed(value: float) -> void:
	if is_instance_valid(audio_system):
		audio_system.set_playback_speed(value)
	if is_instance_valid(camera_controller):
		camera_controller.set_playback_speed(value)
	if is_instance_valid(reaction_layer):
		reaction_layer.set_playback_speed(value)


func diagnostics() -> Dictionary:
	return {
		"cue_counts": cue_counts.duplicate(true),
		"last_cue_ids": last_cue_ids.duplicate(),
		"audio": audio_system.diagnostics() if is_instance_valid(audio_system) else {},
		"camera": camera_controller.diagnostics() if is_instance_valid(camera_controller) else {},
		"arena": reaction_layer.diagnostics() if is_instance_valid(reaction_layer) else {},
	}


func _camera_state_for_snapshot(snapshot: Dictionary) -> String:
	if bool(snapshot.get("final", false)) or String(snapshot.get("flow", "")) == "GAME_FINAL":
		return "GAME_FINAL"
	match String(snapshot.get("flow", "")):
		"FREE_THROW_PENDING": return "FREE_THROW"
		"THROW_IN_PENDING": return "INBOUND"
		"PERIOD_END", "HALFTIME": return "PERIOD_BREAK"
		"LIVE_BALL": return "LIVE_PLAY"
		"JUMP_BALL", "OVERTIME_START": return "JUMP_BALL"
	return "STOPPAGE"
