class_name RulesConfig
extends RefCounted

enum OvertimeResolutionPolicy {
	UNLIMITED_UNTIL_WINNER,
	REFERENCE_THREE_OT_FORCED_HOME_WIN,
}

var reg_period_minutes: float = 12.0
var ot_minutes: float = 5.0
var overtime_cap: int = 3
var overtime_resolution_policy: OvertimeResolutionPolicy = OvertimeResolutionPolicy.UNLIMITED_UNTIL_WINNER
var regulation_periods: int = 4
var shot_clock_seconds: float = 24.0
var offensive_rebound_shot_clock_seconds: float = 14.0
var disqualify_at: int = 6
var team_foul_penalty_regulation: int = 4
var team_foul_penalty_overtime: int = 3
var timeouts_regulation: int = 7
var timeouts_fourth: int = 4
var timeouts_late_fourth: int = 2
var timeouts_overtime: int = 2


func validate_config() -> Array[String]:
	var issues: Array[String] = []
	if reg_period_minutes <= 0:
		issues.append("Regulation period duration must be positive.")
	if ot_minutes <= 0:
		issues.append("Overtime period duration must be positive.")
	if regulation_periods != 4:
		issues.append("The reference prototype uses four regulation periods.")
	if overtime_resolution_policy not in OvertimeResolutionPolicy.values():
		issues.append("Overtime resolution policy is unsupported.")
	if overtime_resolution_policy == OvertimeResolutionPolicy.REFERENCE_THREE_OT_FORCED_HOME_WIN \
	and overtime_cap != 3:
		issues.append("Reference overtime compatibility requires exactly three overtime periods.")
	if overtime_cap < 1:
		issues.append("Overtime cap must be positive.")
	if shot_clock_seconds <= 0 or shot_clock_seconds > 24:
		issues.append("Shot clock must be between 0 and 24 seconds.")
	if offensive_rebound_shot_clock_seconds > shot_clock_seconds:
		issues.append("Offensive-rebound shot clock cannot exceed the normal shot clock.")
	if disqualify_at != 6:
		issues.append("The reference prototype disqualifies a player on the sixth foul.")
	return issues


static func short_game(minutes: float = 8.0) -> RulesConfig:
	var config = load("res://game/models/rules_config.gd").new()
	config.reg_period_minutes = minutes
	config.ot_minutes = 2.0
	config.overtime_cap = 3
	config.overtime_resolution_policy = OvertimeResolutionPolicy.UNLIMITED_UNTIL_WINNER
	return config


static func authentic() -> RulesConfig:
	var config = load("res://game/models/rules_config.gd").new()
	config.reg_period_minutes = 12.0
	config.ot_minutes = 5.0
	config.overtime_cap = 3
	config.overtime_resolution_policy = OvertimeResolutionPolicy.UNLIMITED_UNTIL_WINNER
	return config
