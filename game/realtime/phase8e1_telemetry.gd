extends Node

const Controller = preload("res://game/realtime/real_time_game_controller.gd")
const Factory = preload("res://game/presentation/sandbox_game_factory.gd")
const Config = preload("res://game/models/rules_config.gd")

const SAMPLE_COUNT := 50
const FIRST_SEED := 8126001
const TICKS_PER_BATCH := 60
const MAX_TICKS_PER_GAME := 600000
const REPORT_PATH := "res://phase8e1_telemetry.json"
const LOG_PATH := "res://phase8e1_telemetry_run.log"
const TEAM_METRICS := [
	"possessions", "points_per_100_possessions", "fga", "fg_pct",
	"three_point_attempts", "three_point_pct", "fta", "ft_pct",
	"offensive_rebounds", "defensive_rebounds", "turnovers", "steals",
	"blocks", "fouls", "assists", "points_in_paint_rim_proxy",
	"transition_possessions", "average_possession_seconds",
	"median_possession_seconds", "average_time_to_halfcourt_seconds",
	"average_time_to_halfcourt_sample_count",
	"average_time_to_first_action_seconds",
	"average_time_to_first_action_sample_count",
	"average_transition_possession_seconds",
	"average_settled_possession_seconds",
	"first_action_terminal_pct",
	"secondary_action_pct",
	"third_plus_action_pct",
	"reset_count", "reversal_count", "extra_pass_count",
	"orb_reset_count",
]

var log_file: FileAccess
var started_usec := 0
var game_rows: Array[Dictionary] = []
var failure := ""
var sample_count := SAMPLE_COUNT


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--sample-count="):
			sample_count = int(argument.trim_prefix("--sample-count="))
	if sample_count < 1 or sample_count > 100:
		_fail("Telemetry sample count must be between 1 and 100.")
		return
	log_file = FileAccess.open(LOG_PATH, FileAccess.WRITE)
	if log_file == null:
		_fail("Cannot open telemetry run log: " + LOG_PATH)
		return
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_fail("BasketballDataRepository is unavailable.")
		return
	var inputs = Factory.build_inputs(repository)
	if inputs.has("error"):
		_fail(String(inputs.error))
		return

	started_usec = Time.get_ticks_usec()
	_log("PHASE8E1 START sample_count=%d first_seed=%d rules=authentic" % [
		sample_count, FIRST_SEED,
	])
	for game_index in range(sample_count):
		var row = _run_game(game_index, inputs, repository)
		if not failure.is_empty():
			_fail(failure)
			return
		game_rows.append(row)
		_log("GAME %d/%d seed=%d score=%s possessions=%s ticks=%d runtime_seconds=%.3f" % [
			game_index + 1,
			sample_count,
			int(row.seed),
			JSON.stringify(row.score),
			JSON.stringify(row.team_metrics),
			int(row.ticks),
			float(row.runtime_seconds),
		])

	var report := {
		"status": "PASS",
		"metadata": {
			"sample_count": sample_count,
			"first_seed": FIRST_SEED,
			"last_seed": FIRST_SEED + sample_count - 1,
			"rules": "RulesConfig.authentic()",
			"regulation_period_minutes": 12,
			"overtime_policy": "unlimited_until_winner",
			"home_away_assignment": "alternated each game",
			"balance_constants_changed_for_run": false,
			"duration_unit": "60 Hz simulation ticks / 60",
			"possession_definition": "A new possession begins on a team control change; retained offensive rebounds continue the possession. Period changes without a control-change event start a new possession.",
			"transition_definition": "Possessions entering TRANSITION after a live-ball control change; inbound and opening possessions are excluded.",
			"points_in_paint_definition": "Rim-shot points only (shot family 'rim'); conservative proxy because exact scoring-zone coordinates are not recorded.",
			"shot_zone_definition": "Detailed court geometry zone when recorded; legacy outcomes fall back to rim, midrange, or three.",
			"resolution_audit_definition": "Per-game authoritative proposal, evaluation, and commit counts for shots, shot/drive fouls, pass risks, rebounds, and free throws.",
			"contest_definition": "Contested: contest >= 0.50; open: contest <= 0.25; otherwise moderate. Thresholds use the resolver's contest value.",
			"player_usage_definition": "FGA + 0.44 * FTA + turnovers; usage share is the player's value divided by team total.",
		},
		"aggregate_distributions": _aggregate_distributions(),
		"per_game": game_rows,
		"runtime_seconds": float(Time.get_ticks_usec() - started_usec) / 1000000.0,
	}
	var report_file = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if report_file == null:
		_fail("Cannot open telemetry report: " + REPORT_PATH)
		return
	report_file.store_string(JSON.stringify(report, "\t") + "\n")
	report_file.close()
	_log("PHASE8E1_RESULT=PASS " + JSON.stringify({
		"sample_count": sample_count,
		"report": REPORT_PATH,
		"runtime_seconds": report.runtime_seconds,
		"aggregate_distributions": report.aggregate_distributions,
	}))
	log_file.close()
	get_tree().quit(0)


func _run_game(game_index: int, inputs: Dictionary, repository) -> Dictionary:
	var home_roster = inputs.home_roster
	var away_roster = inputs.away_roster
	var home_coaching = inputs.home_coaching
	var away_coaching = inputs.away_coaching
	if game_index % 2 == 1:
		home_roster = inputs.away_roster
		away_roster = inputs.home_roster
		home_coaching = inputs.away_coaching
		away_coaching = inputs.home_coaching

	var game_controller = Controller.new()
	add_child(game_controller)
	game_controller.set_physics_process(false)
	var seed = FIRST_SEED + game_index
	var issues: Array[String] = game_controller.configure(
		home_roster,
		away_roster,
		repository,
		home_coaching,
		away_coaching,
		seed,
		Config.authentic()
	)
	if not issues.is_empty():
		failure = "Game %d configuration failed: %s" % [game_index + 1, "; ".join(issues)]
		game_controller.free()
		return {}
	var start_usec = Time.get_ticks_usec()
	var start = game_controller.start_game()
	if not bool(start.get("accepted", false)):
		failure = "Game %d start failed: %s" % [game_index + 1, String(start.get("error", ""))]
		game_controller.free()
		return {}

	var tracker = _new_tracker(game_controller)
	_poll_events(tracker, game_controller)
	var game = game_controller.game_authority.game
	while game_controller.tick_index < MAX_TICKS_PER_GAME and not game.final:
		game_controller.advance_ticks(TICKS_PER_BATCH)
		_poll_events(tracker, game_controller)
		_sample_halfcourt(tracker, game_controller)
		if not game_controller.error.is_empty():
			failure = "Game %d runtime failed: %s" % [
				game_index + 1, game_controller.error,
			]
			game_controller.free()
			return {}
	if not game.final:
		failure = "Game %d exceeded the %d-tick watchdog." % [
			game_index + 1, MAX_TICKS_PER_GAME,
		]
		game_controller.free()
		return {}

	if not tracker.active_possession.is_empty():
		failure = "Game %d reached FINAL with an unclosed telemetry possession." % [game_index + 1]
		game_controller.free()
		return {}
	var game_runtime = float(Time.get_ticks_usec() - start_usec) / 1000000.0
	var audit: Dictionary = game_controller.game_authority.resolution_audit
	if int(audit.get("shot_proposals", 0)) != int(audit.get("shot_commits", 0)):
		failure = "Game %d has uncommitted shot proposals: %s" % [
			game_index + 1, JSON.stringify(audit),
		]
		game_controller.free()
		return {}
	if int(audit.get("rebound_proposals", 0)) != int(audit.get("rebound_commits", 0)):
		failure = "Game %d has uncommitted rebound proposals: %s" % [
			game_index + 1, JSON.stringify(audit),
		]
		game_controller.free()
		return {}
	var home_totals = game_controller.game_authority.box_score.team_totals(
		game.home.team_code
	)
	var away_totals = game_controller.game_authority.box_score.team_totals(
		game.away.team_code
	)
	var committed_fouls = int(audit.get("shot_foul_commits", 0)) \
		+ int(audit.get("non_shooting_foul_commits", 0))
	var personal_fouls = int(home_totals.personal_fouls) + int(away_totals.personal_fouls)
	var free_throw_attempts = int(home_totals.fta) + int(away_totals.fta)
	if committed_fouls != personal_fouls:
		failure = "Game %d foul commits do not reconcile with player/team foul stats: %s" % [
			game_index + 1, JSON.stringify(audit),
		]
		game_controller.free()
		return {}
	if int(audit.get("free_throw_commits", 0)) != free_throw_attempts:
		failure = "Game %d free-throw commits do not reconcile with FTA: %s" % [
			game_index + 1, JSON.stringify(audit),
		]
		game_controller.free()
		return {}
	if int(audit.get("shot_foul_evaluations", 0)) < int(audit.get("shot_foul_commits", 0)):
		failure = "Game %d committed more shot fouls than eligible shot-foul evaluations: %s" % [
			game_index + 1, JSON.stringify(audit),
		]
		game_controller.free()
		return {}
	var row = _build_game_row(game_controller, tracker, game_index, game_runtime)
	game_controller.free()
	return row


func _new_tracker(game_controller) -> Dictionary:
	var game = game_controller.game_authority.game
	var action_family_counts := {}
	for team_code in [game.home.team_code, game.away.team_code]:
		action_family_counts[String(team_code)] = {}
	return {
		"active_possession": {},
		"possessions": [],
		"last_event_sequence": 0,
		"last_event_tick": -1,
		"seen_possession_ids": {},
		"game_seed": game_controller.seed,
		"action_family_counts": action_family_counts,
	}


func _new_possession(team_code: String, tick: int, transition: bool) -> Dictionary:
	return {
		"team_code": team_code,
		"start_tick": tick,
		"transition": transition,
		"half_court_seconds": null,
		"first_action_seconds": null,
		"action_count": 0,
		"primary_action": "",
		"reset_count": 0,
		"reversal_count": 0,
		"extra_pass_count": 0,
		"orb_reset_count": 0,
	}


func _poll_events(tracker: Dictionary, game_controller) -> void:
	var history: Array = game_controller.world.event_history
	for event in history:
		var sequence = int(event.get("sequence", 0))
		if sequence <= int(tracker.last_event_sequence):
			continue
		if sequence != int(tracker.last_event_sequence) + 1:
			game_controller._fail("Telemetry event history lost an event before sequence %d." % sequence)
			return
		tracker.last_event_sequence = sequence
		if int(event.get("game_seed", -1)) != int(tracker.game_seed):
			game_controller._fail("Telemetry event has the wrong game seed.")
			return
		if int(event.get("tick", -1)) < 0 \
		or int(event.get("tick", -1)) < int(tracker.last_event_tick):
			game_controller._fail("Telemetry event tick decreased.")
			return
		tracker.last_event_tick = int(event.get("tick", -1))
		var kind = String(event.get("kind", ""))
		var event_id = String(event.get("possession_id", ""))
		var offense = String(event.get("offensive_team", ""))
		var active: Dictionary = tracker.active_possession
		if kind == "POSSESSION_STARTED":
			if not active.is_empty() or event_id.is_empty() or offense.is_empty() \
			or not tracker.action_family_counts.has(offense) \
			or tracker.seen_possession_ids.has(event_id) \
			or String(event.get("team_code", "")) != offense \
			or int(event.get("action_number", -1)) != 0 \
			or not String(event.get("primary_action", "")).is_empty() \
			or not String(event.get("creation_source", "")).is_empty():
				game_controller._fail("Telemetry received an invalid possession start.")
				return
			tracker.seen_possession_ids[event_id] = true
			active = _new_possession(offense, int(event.tick), bool(event.get("context", {}).get("transition", false)))
			active["possession_id"] = event_id
			tracker.active_possession = active
			continue
		if active.is_empty() or event_id != String(active.get("possession_id", "")) \
		or offense != String(active.get("team_code", "")):
			game_controller._fail("Telemetry event has unknown or mismatched possession: " + JSON.stringify(event))
			return
		if int(event.get("action_number", -1)) < int(active.action_count):
			game_controller._fail("Telemetry action number decreased within a possession.")
			return
		if kind != "ACTION_SELECTED" and int(event.get("action_number", -1)) != int(active.action_count):
			game_controller._fail("Telemetry action number changed without an action selection.")
			return
		if kind == "ACTION_SELECTED" and not String(event.get("creation_source", "")).is_empty():
			game_controller._fail("Telemetry action inherited a stale creation source.")
			return
		if kind == "PASS_CAUGHT":
			var catch_context: Dictionary = event.get("context", {})
			if String(catch_context.get("source_id", "")) == String(event.get("actor_id", "")):
				game_controller._fail("Telemetry received a self-pass catch: " + JSON.stringify(event))
				return
			var source_by_purpose = {
				"DRIVE_AND_KICK": "DRIVE_KICK", "EXTRA_PASS": "EXTRA_PASS",
				"POST_ENTRY": "POST", "OFF_BALL_SCREEN_PASS": "OFF_BALL_SCREEN",
				"ORB_RESET_PASS": "ORB_RESET", "RESET_REVERSAL": "RESET_REVERSAL",
			}
			var purpose = String(event.get("detail", ""))
			if source_by_purpose.has(purpose) \
			and String(event.get("creation_source", "")) != source_by_purpose[purpose]:
				game_controller._fail("Telemetry pass catch has a stale creation source.")
				return
		if kind in ["RESET", "BALL_REVERSAL", "ORB_RESET", "PASS_CAUGHT", "ACTION_SELECTED", "DECISION", "SHOT_RELEASED"] \
		and String(event.get("team_code", "")) != offense:
			game_controller._fail("Telemetry continuation event has the wrong offensive team.")
			return
		if not String(active.primary_action).is_empty() \
		and String(event.get("primary_action", "")) != String(active.primary_action):
			game_controller._fail("Telemetry primary action changed within a possession.")
			return
		if kind == "POSSESSION_ENDED":
			_close_active_possession(tracker, int(event.tick))
			continue
		elif kind == "RESET":
			active.reset_count = int(active.get("reset_count", 0)) + 1
		elif kind == "BALL_REVERSAL":
			active.reversal_count = int(active.get("reversal_count", 0)) + 1
		elif kind == "ORB_RESET":
			active.orb_reset_count = int(active.get("orb_reset_count", 0)) + 1
		elif kind == "PASS_CAUGHT":
			var purpose = String(event.get("detail", ""))
			if purpose == "EXTRA_PASS":
				active.extra_pass_count = int(active.get("extra_pass_count", 0)) + 1
		elif kind == "HALF_COURT_ENTRY":
			if active.half_court_seconds == null:
				active.half_court_seconds = maxf(
					0.0,
					float(int(event.get("tick", 0)) - int(active.start_tick)) / 60.0
				)
		elif kind == "ACTION_SELECTED":
			var team_code = offense
			var action_counts: Dictionary = tracker.action_family_counts.get(team_code, {})
			var action_family = String(event.get("detail", ""))
			action_counts[action_family] = int(action_counts.get(action_family, 0)) + 1
			tracker.action_family_counts[team_code] = action_counts
			if int(event.action_number) != int(active.action_count) + 1 \
			or String(event.team_code) != offense:
				game_controller._fail("Telemetry action selection has inconsistent team or action number.")
				return
			active.action_count = int(event.action_number)
			if String(active.primary_action).is_empty():
				active.primary_action = action_family
			if String(event.primary_action) != String(active.primary_action):
				game_controller._fail("Telemetry primary action changed within a possession.")
				return
			if active.first_action_seconds == null:
				active.first_action_seconds = maxf(
					0.0,
					float(int(event.get("tick", 0)) - int(active.start_tick)) / 60.0
				)


func _sample_halfcourt(tracker: Dictionary, game_controller) -> void:
	var active: Dictionary = tracker.active_possession
	if active.is_empty():
		return
	if active.half_court_seconds != null:
		return
	var team_code = String(active.get("team_code", ""))
	var world = game_controller.world
	var owner = world.agents_by_id.get(world.ball.owner_id)
	var offense = world.team_controllers.get(team_code)
	if owner == null or offense == null or owner.team_code != team_code:
		return
	if world._handler_reached_frontcourt(owner.position, offense.attacks_left):
		active.half_court_seconds = maxf(
			0.0,
			float(world.tick_index - int(active.start_tick)) / 60.0
		)


func _close_active_possession(tracker: Dictionary, end_tick: int) -> void:
	var active: Dictionary = tracker.active_possession
	var team_code = String(active.get("team_code", ""))
	if team_code.is_empty():
		return
	var record = active.duplicate(true)
	record["duration_seconds"] = maxf(
		0.0, float(end_tick - int(active.start_tick)) / 60.0
	)
	tracker.possessions.append(record)
	tracker.active_possession = {}


func _build_game_row(
	game_controller,
	tracker: Dictionary,
	game_index: int,
	runtime_seconds: float
) -> Dictionary:
	var authority = game_controller.game_authority
	var game = authority.game
	var codes := [String(game.home.team_code), String(game.away.team_code)]
	codes.sort()
	var team_metrics := {}
	var team_detail := {}
	var player_usage := {}
	for team_code in codes:
		var totals = authority.box_score.team_totals(team_code)
		var team_possessions: Array[Dictionary] = []
		for possession in tracker.possessions:
			if String(possession.team_code) == team_code:
				team_possessions.append(possession)
		var durations: Array = []
		var halfcourt_times: Array = []
		var first_action_times: Array = []
		var transition_count := 0
		var transition_durations: Array = []
		var settled_durations: Array = []
		var first_action_terminal_count := 0
		var secondary_action_count := 0
		var third_plus_action_count := 0
		var reset_count := 0
		var reversal_count := 0
		var extra_pass_count := 0
		var orb_reset_count := 0
		for possession in team_possessions:
			durations.append(float(possession.duration_seconds))
			if bool(possession.transition):
				transition_durations.append(float(possession.duration_seconds))
			else:
				settled_durations.append(float(possession.duration_seconds))
			var action_count = int(possession.get("action_count", 0))
			if action_count <= 1:
				first_action_terminal_count += 1
			elif action_count == 2:
				secondary_action_count += 1
			else:
				third_plus_action_count += 1
			reset_count += int(possession.get("reset_count", 0))
			reversal_count += int(possession.get("reversal_count", 0))
			extra_pass_count += int(possession.get("extra_pass_count", 0))
			orb_reset_count += int(possession.get("orb_reset_count", 0))
			if possession.half_court_seconds != null:
				halfcourt_times.append(float(possession.half_court_seconds))
			if possession.first_action_seconds != null:
				first_action_times.append(float(possession.first_action_seconds))
			if bool(possession.transition):
				transition_count += 1
		var counts = _team_outcome_counts(
			authority.outcomes, team_code, tracker.action_family_counts.get(team_code, {})
		)
		var possession_count = team_possessions.size()
		var usage = _player_usage(authority.box_score.players.get(team_code, {}), team_code)
		player_usage[team_code] = usage.players
		team_metrics[team_code] = {
			"possessions": possession_count,
			"points_per_100_possessions": (
				float(totals.points) * 100.0 / float(possession_count)
				if possession_count > 0 else 0.0
			),
			"fga": int(totals.fga),
			"fg_pct": _percentage(int(totals.fgm), int(totals.fga)),
			"three_point_attempts": int(totals.three_attempted),
			"three_point_pct": _percentage(
				int(totals.three_made), int(totals.three_attempted)
			),
			"fta": int(totals.fta),
			"ft_pct": _percentage(int(totals.ftm), int(totals.fta)),
			"offensive_rebounds": int(totals.offensive_rebounds),
			"defensive_rebounds": int(totals.defensive_rebounds),
			"turnovers": int(totals.turnovers),
			"steals": int(totals.steals),
			"blocks": int(totals.blocks),
			"fouls": int(totals.personal_fouls),
			"assists": int(totals.assists),
			"points_in_paint_rim_proxy": counts.points_in_paint_rim_proxy,
			"transition_possessions": transition_count,
			"average_possession_seconds": _mean(durations),
			"median_possession_seconds": _median(durations),
			"average_time_to_halfcourt_seconds": _mean(halfcourt_times),
			"average_time_to_halfcourt_sample_count": halfcourt_times.size(),
			"average_time_to_first_action_seconds": _mean(first_action_times),
			"average_time_to_first_action_sample_count": first_action_times.size(),
			"average_transition_possession_seconds": _mean(transition_durations),
			"average_settled_possession_seconds": _mean(settled_durations),
			"first_action_terminal_pct": (
				float(first_action_terminal_count) * 100.0 / float(possession_count)
				if possession_count > 0 else 0.0
			),
			"secondary_action_pct": (
				float(secondary_action_count) * 100.0 / float(possession_count)
				if possession_count > 0 else 0.0
			),
			"third_plus_action_pct": (
				float(third_plus_action_count) * 100.0 / float(possession_count)
				if possession_count > 0 else 0.0
			),
			"reset_count": reset_count,
			"reversal_count": reversal_count,
			"extra_pass_count": extra_pass_count,
			"orb_reset_count": orb_reset_count,
		}
		team_detail[team_code] = {
			"action_family_counts": counts.action_family_counts,
			"shot_zone_counts": counts.shot_zone_counts,
			"shot_contest_counts": counts.shot_contest_counts,
			"shot_creation_counts": counts.shot_creation_counts,
			"player_usage": usage.players,
			"usage_formula_team_total": usage.team_usage_total,
		}

	var score = authority.score_map()
	return {
		"game": game_index + 1,
		"seed": game_controller.seed,
		"home_team": String(game.home.team_code),
		"away_team": String(game.away.team_code),
		"score": score,
		"winner": game.winner_team_code,
		"overtimes": game.overtime_number,
		"ticks": game_controller.tick_index,
		"runtime_seconds": runtime_seconds,
		"event_count": authority.gameplay_events.size(),
		"outcome_count": authority.outcomes.size(),
		"resolution_audit": authority.resolution_audit.duplicate(true),
		"side_catch_audit": game_controller.world.side_catch_audit.snapshot() \
			if game_controller.world.side_catch_audit_enabled else null,
		"possession_summaries": tracker.possessions.duplicate(true),
		"team_metrics": team_metrics,
		"team_detail": team_detail,
		"player_usage": player_usage,
	}


func _team_outcome_counts(
	outcomes: Array,
	team_code: String,
	action_family_counts: Dictionary
) -> Dictionary:
	var result := {
		"points_in_paint_rim_proxy": 0,
		"action_family_counts": action_family_counts.duplicate(true),
		"shot_zone_counts": {
			"rim": 0, "midrange": 0, "corner_three": 0, "wing_three": 0,
			"left_corner_three": 0, "right_corner_three": 0,
			"left_wing_three": 0, "right_wing_three": 0,
			"top_three": 0, "three": 0, "unknown": 0,
		},
		"shot_contest_counts": {
			"open": 0, "light_contest": 0, "contested": 0,
			"heavy_contest": 0, "unknown": 0,
		},
		"shot_creation_counts": {},
	}
	for outcome in outcomes:
		var outcome_team = String(outcome.get("team_code", ""))
		var kind = String(outcome.get("kind", ""))
		if outcome_team != team_code:
			continue
		if kind in ["shot", "and_one", "shooting_foul"]:
			var shot_type = String(outcome.get("shot_type", ""))
			var shot_zone = String(outcome.get("shot_zone", ""))
			if shot_zone.is_empty():
				shot_zone = shot_type
			if not result.shot_zone_counts.has(shot_zone):
				shot_zone = "unknown"
			result.shot_zone_counts[shot_zone] += 1
			var creation = String(outcome.get("creation_source", outcome.get("creation", "unknown")))
			result.shot_creation_counts[creation] = (
				int(result.shot_creation_counts.get(creation, 0)) + 1
			)
			var attempt: Dictionary = outcome.get("attempt", {})
			var contest = float(attempt.get("contest", -1.0))
			var contest_bucket = "unknown"
			if contest >= 0.75:
				contest_bucket = "heavy_contest"
			elif contest >= 0.5:
				contest_bucket = "contested"
			elif contest >= 0.25:
				contest_bucket = "light_contest"
			elif contest >= 0.0:
				contest_bucket = "open"
			result.shot_contest_counts[contest_bucket] += 1
			if kind in ["shot", "and_one"] and bool(outcome.get("made", false)) \
			and shot_type == "rim":
				result.points_in_paint_rim_proxy += int(outcome.get("points", 0))
	return result


func _player_usage(lines: Dictionary, team_code: String) -> Dictionary:
	var player_values := {}
	var team_total := 0.0
	for player_id in lines:
		var line: Dictionary = lines[player_id]
		var usage = float(line.get("fga", 0)) \
			+ 0.44 * float(line.get("fta", 0)) \
			+ float(line.get("turnovers", 0))
		player_values[String(player_id)] = {
			"player_name": String(line.get("player_name", "")),
			"usage_events": usage,
		}
		team_total += usage
	for player_id in player_values:
		var player: Dictionary = player_values[player_id]
		player["usage_share_pct"] = (
			float(player.usage_events) * 100.0 / team_total if team_total > 0.0 else 0.0
		)
		player["team_code"] = team_code
	return {"players": player_values, "team_usage_total": team_total}


func _aggregate_distributions() -> Dictionary:
	var result := {}
	var team_codes: Array[String] = []
	for row in game_rows:
		for team_code in row.team_metrics:
			if team_code not in team_codes:
				team_codes.append(String(team_code))
	team_codes.sort()
	for team_code in team_codes:
		var metric_values := {}
		for metric in TEAM_METRICS:
			var values: Array = []
			for row in game_rows:
				values.append(float(row.team_metrics[team_code].get(metric, 0.0)))
			metric_values[metric] = _summary(values)
		var action_totals := {}
		var zone_totals := {
			"rim": 0, "midrange": 0, "corner_three": 0, "wing_three": 0,
			"left_corner_three": 0, "right_corner_three": 0,
			"left_wing_three": 0, "right_wing_three": 0,
			"top_three": 0, "three": 0, "unknown": 0,
		}
		var contest_totals := {
			"open": 0, "light_contest": 0, "contested": 0,
			"heavy_contest": 0, "unknown": 0,
		}
		var creation_totals := {}
		for row in game_rows:
			var detail: Dictionary = row.team_detail[team_code]
			_add_counts(action_totals, detail.action_family_counts)
			_add_counts(zone_totals, detail.shot_zone_counts)
			_add_counts(contest_totals, detail.shot_contest_counts)
			_add_counts(creation_totals, detail.shot_creation_counts)
		result[team_code] = {
			"metric_distributions": metric_values,
			"action_family_counts": action_totals,
			"action_family_share_pct": _count_shares(action_totals),
			"shot_zone_counts": zone_totals,
			"shot_zone_share_pct": _count_shares(zone_totals),
			"shot_contest_counts": contest_totals,
			"shot_contest_share_pct": _count_shares(contest_totals),
			"shot_creation_counts": creation_totals,
			"shot_creation_share_pct": _count_shares(creation_totals),
		}
	result["player_usage_distributions"] = _aggregate_player_usage(team_codes)
	return result


func _aggregate_player_usage(team_codes: Array[String]) -> Dictionary:
	var result := {}
	for team_code in team_codes:
		var players := {}
		for row in game_rows:
			for player_id in row.player_usage[team_code]:
				var player: Dictionary = row.player_usage[team_code][player_id]
				if not players.has(player_id):
					players[player_id] = {
						"team_code": team_code,
						"player_name": player.player_name,
						"usage_events": [],
						"usage_share_pct": [],
					}
				players[player_id].usage_events.append(float(player.usage_events))
				players[player_id].usage_share_pct.append(float(player.usage_share_pct))
		for player_id in players:
			players[player_id] = {
				"team_code": players[player_id].team_code,
				"player_name": players[player_id].player_name,
				"usage_events_per_game": _summary(players[player_id].usage_events),
				"usage_share_pct": _summary(players[player_id].usage_share_pct),
			}
		result[team_code] = players
	return result


func _add_counts(target: Dictionary, source: Dictionary) -> void:
	for key in source:
		target[key] = int(target.get(key, 0)) + int(source[key])


func _count_shares(counts: Dictionary) -> Dictionary:
	var total := 0
	for value in counts.values():
		total += int(value)
	var shares := {}
	for key in counts:
		shares[key] = float(counts[key]) * 100.0 / float(total) if total > 0 else 0.0
	return shares


func _percentage(made: int, attempted: int) -> float:
	return float(made) * 100.0 / float(attempted) if attempted > 0 else 0.0


func _mean(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var total := 0.0
	for value in values:
		total += float(value)
	return total / float(values.size())


func _median(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var sorted: Array = values.duplicate()
	sorted.sort()
	var middle = int(sorted.size() / 2)
	if sorted.size() % 2 == 1:
		return float(sorted[middle])
	return (float(sorted[middle - 1]) + float(sorted[middle])) / 2.0


func _summary(values: Array) -> Dictionary:
	if values.is_empty():
		return {"n": 0, "mean": 0.0, "median": 0.0, "min": 0.0, "max": 0.0,
			"p10": 0.0, "p25": 0.0, "p75": 0.0, "p90": 0.0}
	var sorted: Array = values.duplicate()
	sorted.sort()
	return {
		"n": sorted.size(),
		"mean": _mean(sorted),
		"median": _median(sorted),
		"min": float(sorted[0]),
		"max": float(sorted[sorted.size() - 1]),
		"p10": _quantile(sorted, 0.10),
		"p25": _quantile(sorted, 0.25),
		"p75": _quantile(sorted, 0.75),
		"p90": _quantile(sorted, 0.90),
	}


func _quantile(sorted: Array, quantile: float) -> float:
	if sorted.size() == 1:
		return float(sorted[0])
	var position = float(sorted.size() - 1) * quantile
	var lower = int(floor(position))
	var upper = int(ceil(position))
	var fraction = position - float(lower)
	return float(sorted[lower]) * (1.0 - fraction) + float(sorted[upper]) * fraction


func _log(message: String) -> void:
	print(message)
	if log_file != null:
		log_file.store_line(message)
		log_file.flush()


func _fail(message: String) -> void:
	_log("PHASE8E1_RESULT=FAIL " + message)
	if log_file != null:
		log_file.close()
	get_tree().quit(1)
