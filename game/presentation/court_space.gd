class_name CourtSpace
extends RefCounted

const COURT_ASPECT := 94.0 / 50.0
const LEFT_RIM := Vector2(0.032, 0.467)
const RIGHT_RIM := Vector2(0.977, 0.484)
const ZONES := {
	"BACK_LEFT": Vector2(0.62, 0.75),
	"BACK_CENTER": Vector2(0.7, 0.5),
	"BACK_RIGHT": Vector2(0.62, 0.25),
	"LEFT_CORNER": Vector2(0.045, 0.98),
	"LEFT_WING": Vector2(0.16, 0.90),
	"LEFT_SLOT": Vector2(0.26, 0.62),
	"TOP": Vector2(0.3, 0.5),
	"RIGHT_SLOT": Vector2(0.26, 0.38),
	"RIGHT_WING": Vector2(0.16, 0.05),
	"RIGHT_CORNER": Vector2(0.045, 0.02),
	"LEFT_BASELINE": Vector2(0.1, 0.8),
	"LEFT_MID": Vector2(0.17, 0.63),
	"LEFT_ELBOW": Vector2(0.185, 0.565),
	"RIGHT_ELBOW": Vector2(0.185, 0.435),
	"RIGHT_MID": Vector2(0.17, 0.37),
	"RIGHT_BASELINE": Vector2(0.1, 0.2),
	"LEFT_LOW_POST": Vector2(0.075, 0.615),
	"RIGHT_LOW_POST": Vector2(0.075, 0.385),
	"HIGH_POST": Vector2(0.135, 0.5),
	"FT_LINE": Vector2(0.17, 0.475),
	"PAINT": Vector2(0.07, 0.5),
	"LEFT_DUNKER": Vector2(0.05, 0.67),
	"RIGHT_DUNKER": Vector2(0.05, 0.33),
	"RIM": LEFT_RIM,
	"CENTER": Vector2(0.5, 0.5),
	"CENTER_JUMP_A": Vector2(0.47, 0.5),
	"CENTER_JUMP_B": Vector2(0.53, 0.5),
	"LANE_OPP_NEAR_L": Vector2(0.095, 0.56),
	"LANE_OPP_NEAR_R": Vector2(0.095, 0.44),
	"LANE_MATE_NEXT_L": Vector2(0.115, 0.6),
	"LANE_MATE_NEXT_R": Vector2(0.115, 0.4),
	"LANE_THIRD_L": Vector2(0.135, 0.63),
	"LANE_THIRD_R": Vector2(0.135, 0.37),
	"SIDELINE_FT_EXT_UP": Vector2(0.5, 0.97),
	"SIDELINE_FT_EXT_DOWN": Vector2(0.5, 0.03),
	"BASELINE_OUT_LEFT": Vector2(0.035, 0.78),
	"BASELINE_OUT_RIGHT": Vector2(0.035, 0.22),
	"MIDCOURT_UP": Vector2(0.5, 0.97),
	"MIDCOURT_DOWN": Vector2(0.5, 0.03),
	"HASH28_FRONT_UP": Vector2(0.62, 0.86),
	"HASH28_FRONT_DOWN": Vector2(0.62, 0.14),
}
const INBOUND_SPOTS := {
	"INBOUND": Vector2(0.972, 0.5),
	"INBOUND_MEET": Vector2(0.87, 0.5),
	"INBOUND_OUTLET": Vector2(0.84, 0.68),
}
const SLOT_ZONES := {
	"PG": "TOP",
	"SG": "RIGHT_WING",
	"SF": "LEFT_WING",
	"PF": "RIGHT_ELBOW",
	"C": "LEFT_LOW_POST",
}


static func zone(name: String, attacks_left: bool = true) -> Vector2:
	var position: Vector2 = ZONES.get(name, Vector2(0.5, 0.5))
	return orient(position, attacks_left)


static func inbound_zone(name: String, attacks_left: bool = true) -> Vector2:
	var position: Vector2 = INBOUND_SPOTS.get(name, Vector2(0.5, 0.5))
	return orient(position, attacks_left)


static func orient(position: Vector2, attacks_left: bool) -> Vector2:
	return position if attacks_left else Vector2(1.0 - position.x, position.y)


static func rim(attacks_left: bool) -> Vector2:
	return LEFT_RIM if attacks_left else RIGHT_RIM


static func distance_feet(first: Vector2, second: Vector2) -> float:
	var delta = first - second
	return Vector2(delta.x * 94.0, delta.y * 50.0).length()


static func distance_to_segment_feet(point: Vector2, start: Vector2, finish: Vector2) -> float:
	var point_feet = Vector2(point.x * 94.0, point.y * 50.0)
	var start_feet = Vector2(start.x * 94.0, start.y * 50.0)
	var finish_feet = Vector2(finish.x * 94.0, finish.y * 50.0)
	var lane = finish_feet - start_feet
	var length_squared = lane.length_squared()
	if length_squared <= 0.0001:
		return point_feet.distance_to(start_feet)
	var along = clampf((point_feet - start_feet).dot(lane) / length_squared, 0.0, 1.0)
	return point_feet.distance_to(start_feet + lane * along)


static func shot_value(position: Vector2, attacks_left: bool) -> int:
	var zone_name = shot_zone(position, attacks_left)
	return 3 if zone_name.ends_with("_three") else 2


static func shot_zone(position: Vector2, attacks_left: bool) -> String:
	if (attacks_left and position.x > 0.5) or (not attacks_left and position.x < 0.5):
		return "backcourt"
	var target_rim = rim(attacks_left)
	var distance = distance_feet(position, target_rim)
	var lateral_distance = absf(position.y - target_rim.y) * 50.0
	var longitudinal_distance = absf(position.x - target_rim.x) * 94.0
	if distance <= 8.0:
		return "rim"
	if longitudinal_distance <= 14.0 and lateral_distance >= 21.999 and distance >= 21.999:
		var side = "left" if position.y > target_rim.y else "right"
		return side + "_corner_three"
	if distance >= 23.749:
		if lateral_distance <= 8.0:
			return "top_three"
		var side = "left" if position.y > target_rim.y else "right"
		return side + "_wing_three"
	return "midrange"


static func slot_position(slot: String, attacks_left: bool = true) -> Vector2:
	return zone(String(SLOT_ZONES.get(slot, "TOP")), attacks_left)


static func shot_position(shot_family: String, sequence: int, attacks_left: bool) -> Vector2:
	match shot_family:
		"rim", "dunk", "putback":
			return zone("PAINT", attacks_left)
		"three":
			var perimeter = ["LEFT_CORNER", "LEFT_WING", "TOP", "RIGHT_WING", "RIGHT_CORNER"]
			return zone(perimeter[posmod(sequence, perimeter.size())], attacks_left)
		"midrange":
			return zone("LEFT_MID" if posmod(sequence, 2) == 0 else "RIGHT_MID", attacks_left)
		_:
			return zone("TOP", attacks_left)


static func defender_position(matchup: Vector2, attack_rim: Vector2, lateral: float = 0.0) -> Vector2:
	var aspect_correction = COURT_ASPECT
	var delta = Vector2(matchup.x - attack_rim.x, (matchup.y - attack_rim.y) * aspect_correction)
	var distance = delta.length()
	if distance <= 0.0001:
		delta = Vector2(1.0, 0.0)
	else:
		delta /= distance
	var gap = clampf(distance * 0.55, 0.02, 0.095)
	var perpendicular = Vector2(-delta.y, delta.x) * lateral
	var position = Vector2(
		matchup.x + delta.x * gap + perpendicular.x,
		matchup.y + (delta.y * gap + perpendicular.y) / aspect_correction
	)
	return Vector2(clampf(position.x, 0.015, 0.985), clampf(position.y, 0.015, 0.985))


static func court_rect(area: Rect2) -> Rect2:
	if area.size.x <= 0.0 or area.size.y <= 0.0:
		return Rect2(area.position, Vector2.ZERO)
	var size = area.size
	if size.x / size.y > COURT_ASPECT:
		size.x = size.y * COURT_ASPECT
	else:
		size.y = size.x / COURT_ASPECT
	return Rect2(area.position + (area.size - size) * 0.5, size)


static func to_screen(position: Vector2, court_area: Rect2) -> Vector2:
	var rect = court_rect(court_area)
	return rect.position + Vector2(position.x * rect.size.x, position.y * rect.size.y)
