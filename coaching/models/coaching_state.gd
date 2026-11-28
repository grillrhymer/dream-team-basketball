class_name CoachingState
extends RefCounted

const OFFENSE_VALUES = ["balanced", "bombs", "paint"]
const DEFENSE_VALUES = ["balanced", "prop", "perim"]
const PACE_VALUES = ["slow", "normal", "fast"]
const EXOTIC_VALUES = ["", "BLITZ", "DROP_DEEP", "TOP_LOCK", "SWITCH_ALL", "ZONE_131", "BOX_AND_1"]
const COVERAGE_VALUES = ["drop", "switch", "hedge", "ice"]
const SCHEME_VALUES = ["man", "zone23", "switch"]

var team_code: String = ""
var pfa_team_code: String = ""
var head_coach_style: String = ""
var head_coach_menu: Dictionary = {}
var assistant_coach_tag: String = ""
var offensive_philosophy: String = "balanced"
var defensive_scheme: String = "man"
var defensive_emphasis: String = "balanced"
var coverage: String = "drop"
var pace: String = "normal"
var featured_player_id: String = ""
var defensive_focus_player_id: String = ""
var crash_glass: bool = false
var value_ball: bool = false
var hype_left: int = 0
var exotic_adjustment: String = ""
var timeout_requested: bool = false
var preferred_starter_ids: Array[String] = []
var preferred_bench_ids: Array[String] = []


func set_persistent_identity(
	p_team_code: String,
	p_pfa_team_code: String,
	p_style: String,
	p_menu: Dictionary,
	p_assistant_tag: String,
	p_offense: String,
	p_pace: String,
	p_coverage: String,
	p_scheme: String
) -> void:
	team_code = p_team_code
	pfa_team_code = p_pfa_team_code
	head_coach_style = p_style
	head_coach_menu = p_menu
	assistant_coach_tag = p_assistant_tag
	offensive_philosophy = p_offense if p_offense in OFFENSE_VALUES else "balanced"
	pace = p_pace if p_pace in PACE_VALUES else "normal"
	coverage = p_coverage if p_coverage in COVERAGE_VALUES else "drop"
	defensive_scheme = p_scheme if p_scheme in SCHEME_VALUES else "man"


func set_offense(value: String) -> bool:
	if value not in OFFENSE_VALUES:
		return false
	offensive_philosophy = value
	return true


func set_defense(value: String) -> bool:
	if value not in ["balanced", "prop", "perim"]:
		return false
	defensive_emphasis = value
	return true


func set_pace(value: String) -> bool:
	if value not in PACE_VALUES:
		return false
	pace = value
	return true


func set_featured_player(player_id: String) -> void:
	featured_player_id = player_id


func set_defensive_focus(player_id: String) -> void:
	defensive_focus_player_id = player_id


func set_crash_glass(value: bool) -> void:
	crash_glass = value


func set_value_ball(value: bool) -> void:
	value_ball = value


func set_exotic_adjustment(value: String) -> bool:
	if value not in EXOTIC_VALUES:
		return false
	exotic_adjustment = value
	return true


func clear_exotic_adjustment() -> void:
	exotic_adjustment = ""


func request_timeout() -> void:
	timeout_requested = true


func clear_timeout_request() -> void:
	timeout_requested = false


func apply_hype(amount: int = 6) -> void:
	hype_left = maxi(0, amount)


func copy_state() -> CoachingState:
	var copy = get_script().new()
	copy.team_code = team_code
	copy.pfa_team_code = pfa_team_code
	copy.head_coach_style = head_coach_style
	copy.head_coach_menu = head_coach_menu.duplicate(true)
	copy.assistant_coach_tag = assistant_coach_tag
	copy.offensive_philosophy = offensive_philosophy
	copy.defensive_scheme = defensive_scheme
	copy.defensive_emphasis = defensive_emphasis
	copy.coverage = coverage
	copy.pace = pace
	copy.featured_player_id = featured_player_id
	copy.defensive_focus_player_id = defensive_focus_player_id
	copy.crash_glass = crash_glass
	copy.value_ball = value_ball
	copy.hype_left = hype_left
	copy.exotic_adjustment = exotic_adjustment
	copy.timeout_requested = timeout_requested
	copy.preferred_starter_ids = preferred_starter_ids.duplicate()
	copy.preferred_bench_ids = preferred_bench_ids.duplicate()
	return copy
