class_name PresentationPacingProfile
extends RefCounted

const BASE_SECONDS := {
	"micro_adjustment": 0.18,
	"formation_settle": 0.38,
	"normal_relocation": 0.42,
	"screen_approach": 0.46,
	"action_development": 0.42,
	"cut": 0.38,
	"drive": 0.48,
	"pass_flight": 0.40,
	"catch_settle": 0.14,
	"shot_setup": 0.16,
	"shot_flight": 0.50,
	"rebound_contest": 0.36,
	"rebound_secure": 0.34,
	"transition_run": 0.54,
	"transition_arrive": 0.40,
	"inbound_setup": 0.34,
	"dead_ball_breath": 0.18,
	"made_basket_beat": 0.26,
	"miss_rebound_beat": 0.16,
	"foul_stoppage": 0.30,
	"free_throw_setup": 0.26,
	"free_throw_result": 0.38,
	"substitution_pause": 0.22,
	"timeout_pause": 0.36,
	"broadcast_micro": 0.42,
	"broadcast_standard": 1.05,
	"broadcast_stoppage": 1.12,
	"broadcast_structural": 1.55,
	"camera_transition": 0.32,
}

const MINIMUM_SECONDS := {
	"micro_adjustment": 0.07,
	"formation_settle": 0.12,
	"normal_relocation": 0.12,
	"screen_approach": 0.14,
	"action_development": 0.12,
	"cut": 0.12,
	"drive": 0.14,
	"pass_flight": 0.14,
	"catch_settle": 0.06,
	"shot_setup": 0.07,
	"shot_flight": 0.18,
	"rebound_contest": 0.12,
	"rebound_secure": 0.10,
	"transition_run": 0.16,
	"transition_arrive": 0.12,
	"inbound_setup": 0.12,
	"dead_ball_breath": 0.06,
	"made_basket_beat": 0.08,
	"miss_rebound_beat": 0.06,
	"foul_stoppage": 0.10,
	"free_throw_setup": 0.08,
	"free_throw_result": 0.12,
	"substitution_pause": 0.08,
	"timeout_pause": 0.12,
	"broadcast_micro": 0.12,
	"broadcast_standard": 0.20,
	"broadcast_stoppage": 0.22,
	"broadcast_structural": 0.30,
	"camera_transition": 0.08,
}


static func duration(category: String, speed: float = 1.0) -> float:
	var base = float(BASE_SECONDS.get(category, BASE_SECONDS.get("normal_relocation", 0.42)))
	var minimum = float(MINIMUM_SECONDS.get(category, MINIMUM_SECONDS.get("normal_relocation", 0.12)))
	return maxf(minimum, base / clampf(speed, 0.1, 8.0))


static func broadcast_category(duration_class: String) -> String:
	match duration_class:
		"standard": return "broadcast_standard"
		"stoppage": return "broadcast_stoppage"
		"structural": return "broadcast_structural"
		_: return "broadcast_micro"


static func chunk_breath(events: Array) -> String:
	var category = ""
	for event_value in events:
		var event: Dictionary = event_value
		match String(event.get("kind", "")):
			"timeout":
				return "timeout_pause"
			"period_end", "game_final", "overtime_start":
				continue
			"foul", "shot_clock_violation", "player_disqualified":
				category = "foul_stoppage"
			"substitution":
				if category.is_empty():
					category = "substitution_pause"
			"shot_made", "free_throw_made":
				if category.is_empty():
					category = "made_basket_beat"
			"shot_missed", "rebound":
				if category.is_empty():
					category = "miss_rebound_beat"
	return category


static func speed_label(speed: float) -> String:
	var clamped_speed = clampf(speed, 1.0, 4.0)
	if is_equal_approx(clamped_speed, 1.0):
		return "normal_watchable"
	if is_equal_approx(clamped_speed, 2.0):
		return "brisk_broadcast"
	if is_equal_approx(clamped_speed, 4.0):
		return "fast_watch"
	return "custom"
