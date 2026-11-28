class_name RefereePresenter
extends Control

var role: String = ""
var crew_index: int = 0
var stoppage_active: bool = false
var is_calling_official: bool = false


func _ready() -> void:
	custom_minimum_size = Vector2(16.0, 24.0)
	size = custom_minimum_size
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	queue_redraw()


func configure(new_role: String, index: int) -> void:
	role = new_role
	crew_index = index
	queue_redraw()


func set_procedure_state(is_stoppage: bool, is_calling: bool) -> void:
	if stoppage_active == is_stoppage and is_calling_official == is_calling:
		return
	stoppage_active = is_stoppage
	is_calling_official = is_calling
	queue_redraw()


func _draw() -> void:
	var body = Rect2(4.0, 4.0, 8.0, 15.0)
	var trim = Color("#f4f4f2") if crew_index % 2 == 0 else Color("#cbd5e1")
	var font = ThemeDB.fallback_font
	if font != null:
		draw_string(font, Vector2(4.0, 8.0), role.left(1), HORIZONTAL_ALIGNMENT_CENTER, 8.0, 7, Color("#f5d76e"))
	draw_circle(Vector2(8.0, 4.0), 3.2, Color("#d7b99b"))
	draw_rect(body, Color("#15191f"), true)
	draw_rect(Rect2(7.0, 4.0, 2.0, 15.0), trim, true)
	draw_line(Vector2(4.0, 19.0), Vector2(2.0, 23.0), Color("#111820"), 2.0)
	draw_line(Vector2(12.0, 19.0), Vector2(14.0, 23.0), Color("#111820"), 2.0)
	if is_calling_official:
		draw_circle(Vector2(14.0, 1.0), 3.0, Color("#f5d76e"))
	elif stoppage_active:
		draw_circle(Vector2(14.0, 1.0), 2.5, Color("#f2994a"))
