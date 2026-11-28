class_name RefereeCrewPresenter
extends Control

const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const RefereeScript = preload("res://game/presentation/referee_presenter.gd")

const ROLES := ["LEAD", "TRAIL", "CENTER"]

var presenters: Array = []
var home_team_code: String = ""
var away_team_code: String = ""
var possession_team_code: String = ""
var period: int = 1
var flow: String = "PRE_GAME"
var ball_position: Vector2 = Vector2(0.5, 0.5)
var event_kind: String = ""


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	z_index = 4
	for index in range(3):
		var presenter = RefereeScript.new()
		presenter.configure(ROLES[index], index)
		add_child(presenter)
		presenters.append(presenter)
	_layout_presenters()


func update_from_state(snapshot: Dictionary, accepted_event_kind: String = "") -> void:
	event_kind = accepted_event_kind
	home_team_code = String(snapshot.get("home_team_code", snapshot.get("home_code", home_team_code)))
	away_team_code = String(snapshot.get("away_team_code", snapshot.get("away_code", away_team_code)))
	possession_team_code = String(snapshot.get("possession_team_code", possession_team_code))
	period = int(snapshot.get("period", period))
	flow = String(snapshot.get("flow", flow))
	var point = snapshot.get("ball_position", {})
	if point is Dictionary:
		ball_position = Vector2(float(point.get("x", ball_position.x)), float(point.get("y", ball_position.y)))
	_update_roles()
	_layout_presenters()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_layout_presenters()


func persistent_count() -> int:
	return presenters.size()


func normalized_positions() -> Array[Vector2]:
	var result: Array[Vector2] = []
	var rect = CourtSpaceScript.court_rect(Rect2(Vector2.ZERO, size))
	for presenter in presenters:
		if not is_instance_valid(presenter):
			continue
		var center = presenter.position + presenter.size * 0.5
		result.append(Vector2(
			(center.x - rect.position.x) / rect.size.x,
			(center.y - rect.position.y) / rect.size.y
		))
	return result


func _update_roles() -> void:
	var offense_attacks_left = _attacks_left()
	var ball_side_top = ball_position.y < 0.5
	var live_positions: Array[Vector2] = [
		Vector2(0.10 if offense_attacks_left else 0.90, 0.08 if ball_side_top else 0.92),
		Vector2(0.69 if offense_attacks_left else 0.31, 0.08 if ball_side_top else 0.92),
		Vector2(0.48, 0.94 if ball_side_top else 0.06),
	]
	var procedure_positions: Array[Vector2] = live_positions.duplicate()
	match event_kind:
		"jump_ball", "period_start", "overtime_start":
			procedure_positions = [
				Vector2(0.46, 0.47),
				Vector2(0.54, 0.53),
				Vector2(0.5, 0.94 if ball_side_top else 0.06),
			]
		"foul", "player_disqualified", "shot_clock_violation":
			procedure_positions[0] = _sideline_position(ball_position, offense_attacks_left)
		"inbound", "restart":
			procedure_positions[0] = _sideline_position(ball_position, offense_attacks_left)
		"free_throw_made", "free_throw_missed":
			procedure_positions = [
				Vector2(0.10 if offense_attacks_left else 0.90, 0.72 if ball_side_top else 0.28),
				Vector2(0.30 if offense_attacks_left else 0.70, 0.06),
				Vector2(0.70 if offense_attacks_left else 0.30, 0.94),
			]
		"period_end", "game_final":
			procedure_positions = [
				Vector2(0.12, 0.06),
				Vector2(0.88, 0.94),
				Vector2(0.5, 0.94 if ball_side_top else 0.06),
			]

	var stoppage = event_kind in [
		"foul", "player_disqualified", "shot_clock_violation", "inbound",
		"restart", "free_throw_made", "free_throw_missed",
	]
	for index in range(presenters.size()):
		var presenter = presenters[index]
		presenter.set_procedure_state(stoppage, stoppage and index == 0)
		presenter.position = CourtSpaceScript.to_screen(
			procedure_positions[index],
			Rect2(Vector2.ZERO, size)
		) - presenter.size * 0.5


func _layout_presenters() -> void:
	if presenters.size() != 3 or size.x <= 0.0 or size.y <= 0.0:
		return
	_update_roles()


func _sideline_position(point: Vector2, attacks_left: bool) -> Vector2:
	var x = clampf(point.x, 0.12, 0.88)
	if attacks_left and x < 0.18:
		x = 0.22
	elif not attacks_left and x > 0.82:
		x = 0.78
	return Vector2(x, 0.08 if point.y < 0.5 else 0.92)


func _attacks_left() -> bool:
	var home_attacks_left = period <= 2
	if possession_team_code.is_empty():
		return home_attacks_left
	return home_attacks_left if possession_team_code == home_team_code else not home_attacks_left
