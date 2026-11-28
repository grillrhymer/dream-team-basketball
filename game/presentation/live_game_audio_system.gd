class_name LiveGameAudioSystem
extends Node

const CUE_CATEGORIES := {
	"crowd_ambient": "arena",
	"crowd_mild": "arena",
	"crowd_strong": "arena",
	"crowd_major": "arena",
	"crowd_subdued": "arena",
	"shot_release": "court",
	"basket_made": "court",
	"shot_missed": "court",
	"free_throw_made": "court",
	"free_throw_missed": "court",
	"presentation_pass": "court",
	"presentation_catch": "court",
	"dribble": "court",
	"rebound": "court",
	"block": "court",
	"steal": "court",
	"whistle": "officiating",
	"shot_clock_buzzer": "officiating",
	"period_horn": "officiating",
	"game_final_horn": "officiating",
	"timeout_signal": "officiating",
}

@export var cue_streams: Dictionary = {}

var master_volume: float = 1.0
var arena_volume: float = 0.35
var court_volume: float = 0.8
var officiating_volume: float = 0.8
var audio_enabled: bool = true
var paused: bool = false
var gameplay_playback_speed: float = 1.0
var cue_counts: Dictionary = {}
var missing_audio_assets: Array[String] = []
var invalid_audio_assets: Array[String] = []
var _players: Dictionary = {}
var _ambience_started: bool = false


func _ready() -> void:
	for cue_name in CUE_CATEGORIES:
		var player = AudioStreamPlayer.new()
		player.name = String(cue_name).to_pascal_case() + "Player"
		player.bus = "Master"
		player.stream = cue_streams.get(cue_name)
		add_child(player)
		_players[String(cue_name)] = player
	_update_player_volumes()


func configure_streams(streams: Dictionary) -> void:
	cue_streams = streams.duplicate()
	for cue_name in _players:
		var player: AudioStreamPlayer = _players[cue_name]
		player.stream = cue_streams.get(cue_name)


func set_mix_levels(master: float, arena: float, court: float, officiating: float = 0.8) -> void:
	master_volume = clampf(master, 0.0, 1.0)
	arena_volume = clampf(arena, 0.0, 1.0)
	court_volume = clampf(court, 0.0, 1.0)
	officiating_volume = clampf(officiating, 0.0, 1.0)
	_update_player_volumes()


func set_muted(value: bool) -> void:
	var was_enabled = audio_enabled
	audio_enabled = not value
	_update_player_volumes()
	if value:
		stop_cues(true)
	elif not was_enabled:
		_ambience_started = false
		start_ambience()


func start_ambience() -> void:
	if _ambience_started:
		return
	_ambience_started = true
	play_cue("crowd_ambient")


func play_cues(cue_names: Array) -> void:
	for cue_name in cue_names:
		play_cue(String(cue_name))


func play_cue(cue_name: String) -> void:
	if not CUE_CATEGORIES.has(cue_name):
		return
	cue_counts[cue_name] = int(cue_counts.get(cue_name, 0)) + 1
	var stream_value = cue_streams.get(cue_name)
	if stream_value == null:
		_add_unique(missing_audio_assets, cue_name)
		return
	if not stream_value is AudioStream:
		_add_unique(invalid_audio_assets, cue_name)
		return
	if not audio_enabled or paused:
		return
	var player: AudioStreamPlayer = _players.get(cue_name)
	if not is_instance_valid(player):
		return
	player.stream = stream_value
	player.volume_db = _volume_db_for(cue_name)
	player.play()


func pause_audio() -> void:
	paused = true
	for player_value in _players.values():
		var player: AudioStreamPlayer = player_value
		if is_instance_valid(player):
			player.stream_paused = true


func resume_audio() -> void:
	paused = false
	for player_value in _players.values():
		var player: AudioStreamPlayer = player_value
		if is_instance_valid(player):
			player.stream_paused = false


func stop_cues(include_ambience: bool = false) -> void:
	for cue_name in _players:
		if cue_name == "crowd_ambient" and not include_ambience:
			continue
		var player: AudioStreamPlayer = _players[cue_name]
		if is_instance_valid(player):
			player.stop()
	if include_ambience:
		_ambience_started = false


func set_playback_speed(value: float) -> void:
	gameplay_playback_speed = clampf(value, 0.1, 8.0)


func diagnostics() -> Dictionary:
	return {
		"enabled": audio_enabled,
		"muted": not audio_enabled,
		"gameplay_playback_speed": gameplay_playback_speed,
		"mix": {
			"master": master_volume,
			"arena": arena_volume,
			"court": court_volume,
			"officiating": officiating_volume,
		},
		"cue_counts": cue_counts.duplicate(true),
		"missing_audio_assets": missing_audio_assets.duplicate(),
		"invalid_audio_assets": invalid_audio_assets.duplicate(),
		"ambience_requested": _ambience_started,
	}


func _update_player_volumes() -> void:
	for cue_name in _players:
		var player: AudioStreamPlayer = _players[cue_name]
		if is_instance_valid(player):
			player.volume_db = _volume_db_for(String(cue_name))


func _volume_db_for(cue_name: String) -> float:
	var category = String(CUE_CATEGORIES.get(cue_name, "court"))
	var category_volume = court_volume
	match category:
		"arena": category_volume = arena_volume
		"officiating": category_volume = officiating_volume
	var gain = master_volume * category_volume if audio_enabled else 0.0
	return linear_to_db(gain) if gain > 0.0001 else -80.0


func _add_unique(values: Array[String], value: String) -> void:
	if value not in values:
		values.append(value)
		values.sort()
