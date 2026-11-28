class_name GameState
extends RefCounted

enum Flow {
	PRE_GAME,
	PERIOD_START,
	JUMP_BALL,
	LIVE_BALL,
	DEAD_BALL,
	THROW_IN_PENDING,
	FREE_THROW_PENDING,
	TIMEOUT,
	PERIOD_END,
	HALFTIME,
	OVERTIME_START,
	GAME_FINAL
}

var home: TeamGameState = null
var away: TeamGameState = null
var config: RulesConfig = null
var phase: String = "pregame"
var period_index: int = 0
var overtime_number: int = 0
var game_clock_seconds: float = 0.0
var shot_clock_seconds: float = 24.0
var game_clock_running: bool = false
var shot_clock_running: bool = false
var flow: Flow = Flow.PRE_GAME
var possession_team_code: String = ""
var opening_tip_winner_team_code: String = ""
var quarter_starter_team_code: String = ""
var stoppage_reason: String = ""
var restart_reason: String = ""
var restart_spot_name: String = ""
var restart_team_code: String = ""
var jump_ball_pending: bool = false
var first_possession_team_code: String = ""
var alternating_possession_team_code: String = ""
var pending_free_throws: int = 0
var free_throw_shooter_id: String = ""
var free_throw_team_code: String = ""
var free_throw_attempt_index: int = 0
var free_throw_last_attempt_made: bool = false
var final: bool = false
var winner_team_code: String = ""
var overtime_cap_resolved: bool = false
var terminal_score_adjustments: Array[Dictionary] = []


func team_state(team_code: String) -> TeamGameState:
	if home != null and home.team_code == team_code:
		return home
	if away != null and away.team_code == team_code:
		return away
	return null


func opponent_team_code(team_code: String) -> String:
	if home != null and home.team_code == team_code:
		return away.team_code
	if away != null and away.team_code == team_code:
		return home.team_code
	return ""


func snapshot() -> String:
	var teams = [_team_snapshot(home), _team_snapshot(away)]
	return JSON.stringify({
		"phase": phase,
		"period": period_index,
		"ot": overtime_number,
		"clock": game_clock_seconds,
		"shot": shot_clock_seconds,
		"game_running": game_clock_running,
		"shot_running": shot_clock_running,
		"flow": flow,
		"possession": possession_team_code,
		"opening_tip_winner": opening_tip_winner_team_code,
		"first_possession": first_possession_team_code,
		"quarter_starter": quarter_starter_team_code,
		"alternating_possession": alternating_possession_team_code,
		"jump_ball_pending": jump_ball_pending,
		"restart": restart_reason,
		"restart_team": restart_team_code,
		"restart_spot": restart_spot_name,
		"stoppage": stoppage_reason,
		"pending_ft": pending_free_throws,
		"ft_shooter": free_throw_shooter_id,
		"ft_team": free_throw_team_code,
		"ft_attempt_index": free_throw_attempt_index,
		"ft_last_made": free_throw_last_attempt_made,
		"final": final,
		"winner": winner_team_code,
		"overtime_cap_resolved": overtime_cap_resolved,
		"terminal_score_adjustments": terminal_score_adjustments.duplicate(true),
		"config": {
			"reg_minutes": config.reg_period_minutes,
			"ot_minutes": config.ot_minutes,
			"overtime_cap": config.overtime_cap,
			"overtime_resolution_policy": config.overtime_resolution_policy,
			"shot_clock": config.shot_clock_seconds,
			"offensive_rebound_shot_clock": config.offensive_rebound_shot_clock_seconds,
			"disqualify_at": config.disqualify_at,
		},
		"teams": teams,
	})


func _team_snapshot(team: TeamGameState) -> Dictionary:
	return {
		"team": team.team_code,
		"pfa_team": team.pfa_team_code,
		"score": team.score,
		"active": team.active_player_ids.duplicate(),
		"bench": team.available_bench_ids.duplicate(),
		"player_fouls": team.player_fouls.duplicate(true),
		"disqualified": team.disqualified_ids.duplicate(true),
		"team_fouls_regulation": team.team_fouls_regulation.duplicate(),
		"team_fouls_overtime": team.team_fouls_overtime.duplicate(),
		"timeouts_regulation": team.timeouts_regulation_used,
		"timeouts_fourth": team.timeouts_fourth_used,
		"timeouts_late_fourth": team.timeouts_late_fourth_used,
		"timeouts_overtime": team.timeouts_overtime_used,
		"coaching": _coaching_snapshot(team.coaching),
	}


func _coaching_snapshot(coaching) -> Dictionary:
	if coaching == null:
		return {}
	return {
		"offense": coaching.offensive_philosophy,
		"defense": coaching.defensive_emphasis,
		"scheme": coaching.defensive_scheme,
		"coverage": coaching.coverage,
		"pace": coaching.pace,
		"featured": coaching.featured_player_id,
		"focus": coaching.defensive_focus_player_id,
		"crash_glass": coaching.crash_glass,
		"value_ball": coaching.value_ball,
		"hype": coaching.hype_left,
		"exotic": coaching.exotic_adjustment,
		"timeout_requested": coaching.timeout_requested,
	}
