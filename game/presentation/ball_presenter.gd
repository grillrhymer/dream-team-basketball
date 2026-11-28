class_name CourtBallPresenter
extends Control

var owner_id: String = ""
var visual_state: String = "not_started"


func _ready() -> void:
	custom_minimum_size = Vector2(20.0, 20.0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	queue_redraw()


func set_state(new_state: String, new_owner_id: String = "") -> void:
	visual_state = new_state
	owner_id = new_owner_id
	queue_redraw()


func _draw() -> void:
	var center = size * 0.5
	draw_circle(center, 8.0, Color(0.96, 0.48, 0.12))
	draw_arc(center, 8.0, 0.0, TAU, 24, Color(0.18, 0.12, 0.08), 1.2, true)
	draw_line(center + Vector2(-7.0, 0.0), center + Vector2(7.0, 0.0), Color(0.18, 0.12, 0.08), 1.0)
	draw_arc(center + Vector2(0.0, 0.0), 5.0, -PI * 0.5, PI * 0.5, 12, Color(0.18, 0.12, 0.08), 1.0)

