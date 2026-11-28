class_name ArenaReactionLayer
extends Control

const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const MAX_EFFECTS := 4
const EFFECT_DURATION := 0.48
const CROWD_DURATION := 0.9

var arena_stage: Control
var court_surface: Control
var paused: bool = false
var playback_speed: float = 1.0
var crowd_level: String = "ambient"
var crowd_bias: String = "neutral"
var crowd_response_counts: Dictionary = {
	"ambient": 0,
	"mild": 0,
	"strong": 0,
	"major": 0,
	"subdued": 0,
}
var effect_counts: Dictionary = {}
var _crowd_color: Color = Color("#b7c8dc")
var _crowd_remaining: float = 0.0
var _effects: Array[Dictionary] = []


func configure(stage: Control, surface: Control) -> void:
	arena_stage = stage
	court_surface = surface
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 14


func set_crowd_response(level: String, bias: String, color_value: String) -> void:
	if not crowd_response_counts.has(level):
		level = "ambient"
	crowd_level = level
	crowd_bias = bias
	crowd_response_counts[level] = int(crowd_response_counts.get(level, 0)) + 1
	_crowd_color = Color.from_string(color_value, Color("#b7c8dc"))
	_crowd_remaining = CROWD_DURATION if level != "ambient" else minf(_crowd_remaining, 0.25)
	queue_redraw()


func trigger_effect(kind: String, position: Vector2) -> void:
	if kind.is_empty():
		return
	effect_counts[kind] = int(effect_counts.get(kind, 0)) + 1
	_effects.append({
		"kind": kind,
		"position": Vector2(clampf(position.x, 0.0, 1.0), clampf(position.y, 0.0, 1.0)),
		"elapsed": 0.0,
	})
	while _effects.size() > MAX_EFFECTS:
		_effects.pop_front()
	queue_redraw()


func set_playback_speed(value: float) -> void:
	playback_speed = clampf(value, 0.1, 8.0)


func pause_effects() -> void:
	paused = true


func resume_effects() -> void:
	paused = false


func clear_transients() -> void:
	_effects.clear()
	_crowd_remaining = 0.0
	crowd_level = "ambient"
	crowd_bias = "neutral"
	queue_redraw()


func diagnostics() -> Dictionary:
	return {
		"crowd_level": crowd_level,
		"crowd_bias": crowd_bias,
		"crowd_responses": crowd_response_counts.duplicate(true),
		"effects": effect_counts.duplicate(true),
		"active_effects": _effects.size(),
		"paused": paused,
		"playback_speed": playback_speed,
	}


func _process(delta: float) -> void:
	if paused:
		return
	var scaled_delta = delta * playback_speed
	_crowd_remaining = maxf(0.0, _crowd_remaining - scaled_delta)
	for effect in _effects:
		effect["elapsed"] = float(effect.get("elapsed", 0.0)) + scaled_delta
	var remaining: Array[Dictionary] = []
	for effect in _effects:
		if float(effect.get("elapsed", 0.0)) < EFFECT_DURATION:
			remaining.append(effect)
	_effects = remaining
	queue_redraw()


func _draw() -> void:
	var crowd_alpha = _crowd_alpha()
	if crowd_alpha > 0.0:
		var color = Color(_crowd_color.r, _crowd_color.g, _crowd_color.b, crowd_alpha)
		draw_rect(Rect2(0.0, 0.0, size.x, 5.0), color, true)
		draw_rect(Rect2(0.0, size.y - 5.0, size.x, 5.0), color, true)
	for effect in _effects:
		_draw_effect(effect)


func _draw_effect(effect: Dictionary) -> void:
	if not is_instance_valid(court_surface):
		return
	var normalized: Vector2 = effect.get("position", Vector2(0.5, 0.5))
	var court_point = CourtSpaceScript.to_screen(
		normalized,
		Rect2(Vector2.ZERO, court_surface.size)
	)
	var stage_point = court_surface.position + court_point * court_surface.scale
	var progress = clampf(float(effect.get("elapsed", 0.0)) / EFFECT_DURATION, 0.0, 1.0)
	var alpha = 1.0 - progress
	var color = _effect_color(String(effect.get("kind", "")), alpha)
	draw_arc(stage_point, 12.0 + progress * 18.0, 0.0, TAU, 28, color, 2.0, true)
	if String(effect.get("kind", "")) in ["block", "made_three", "lead_change"]:
		draw_arc(
			stage_point,
			18.0 + progress * 25.0,
			0.0,
			TAU,
			32,
			Color(color.r, color.g, color.b, alpha * 0.55),
			1.0,
			true
		)


func _crowd_alpha() -> float:
	if _crowd_remaining <= 0.0:
		return 0.0
	var strength = 0.04
	match crowd_level:
		"mild": strength = 0.035
		"strong": strength = 0.065
		"major": strength = 0.09
		"subdued": strength = 0.025
	return strength * clampf(_crowd_remaining / CROWD_DURATION, 0.0, 1.0)


func _effect_color(kind: String, alpha: float) -> Color:
	var base = Color("#f5ead8")
	match kind:
		"made_three", "lead_change": base = Color("#ffd166")
		"block": base = Color("#79d6ff")
		"steal": base = Color("#74e0bd")
		"foul", "stoppage": base = Color("#f2c66d")
		"period_end", "overtime": base = Color("#c7b5ff")
		"game_final": base = Color("#ffe4a3")
	return Color(base.r, base.g, base.b, alpha)
