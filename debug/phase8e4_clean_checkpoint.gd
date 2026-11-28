extends "res://game/realtime/phase8e1_telemetry.gd"

const CLEAN_REPORT := "res://phase8e4_clean_five_game_checkpoint.json"
const CLEAN_LOG := "res://phase8e4_clean_five_game_checkpoint_run.log"
const CLEAN_COUNT := 5

var roster_snapshot: Dictionary = {}


func _run() -> void:
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		push_error("BasketballDataRepository unavailable.")
		get_tree().quit(1)
		return
	var inputs = Factory.build_inputs(repository)
	if inputs.has("error"):
		push_error(String(inputs.error))
		get_tree().quit(1)
		return
	var preflight = _check_development_rosters(inputs)
	if not preflight.is_empty():
		push_error(preflight)
		get_tree().quit(1)
		return
	if "--preflight-only" in OS.get_cmdline_user_args():
		print("PHASE8E4_CLEAN PREFLIGHT PASS " + JSON.stringify(roster_snapshot))
		get_tree().quit(0)
		return
	if FileAccess.file_exists(CLEAN_REPORT) or FileAccess.file_exists(CLEAN_LOG):
		push_error("Clean checkpoint outputs already exist; refusing to overwrite them.")
		get_tree().quit(1)
		return
	log_file = FileAccess.open(CLEAN_LOG, FileAccess.WRITE)
	if log_file == null:
		push_error("Cannot open clean checkpoint log: " + error_string(FileAccess.get_open_error()))
		get_tree().quit(1)
		return
	started_usec = Time.get_ticks_usec()
	sample_count = CLEAN_COUNT
	_log("PHASE8E4_CLEAN START seeds=8126001-8126005 rules=authentic")
	for index in range(CLEAN_COUNT):
		_log("GAME START index=%d seed=%d" % [index + 1, FIRST_SEED + index])
		var row = _run_game(index, inputs, repository)
		if not failure.is_empty():
			_clean_fail(failure)
			return
		game_rows.append(row)
		if not _write_clean_report("IN_PROGRESS", ""):
			_clean_fail("Could not write or verify intermediate checkpoint report.")
			return
		_log("GAME PASS seed=%d home=%s away=%s score=%s ticks=%d runtime=%.3f" % [
			row.seed, row.home_team, row.away_team, JSON.stringify(row.score),
			row.ticks, row.runtime_seconds
		])
	if not _write_clean_report("PASS", ""):
		_clean_fail("Could not write or verify final checkpoint report.")
		return
	_log("PHASE8E4_CLEAN PASS games=5 runtime=%.3f" % [
		float(Time.get_ticks_usec() - started_usec) / 1000000.0
	])
	log_file.close()
	get_tree().quit(0)


func _check_development_rosters(inputs: Dictionary) -> String:
	if inputs.home_roster.pfa_team_code != "CHF" or inputs.away_roster.pfa_team_code != "KYW":
		return "Deterministic development rosters are not CHF and KYW."
	var prior_file = FileAccess.open("res://phase8e42_five_game_checkpoint.json", FileAccess.READ)
	if prior_file == null:
		return "Cannot read prior checkpoint for roster identity verification."
	var prior = JSON.parse_string(prior_file.get_as_text())
	prior_file.close()
	if not prior is Dictionary or prior.get("per_game", []).size() != 5:
		return "Prior checkpoint is malformed."
	for roster in [inputs.home_roster, inputs.away_roster]:
		var code: String = roster.pfa_team_code
		var ids = roster.player_ids()
		ids.sort()
		var prior_ids: Array = prior.per_game[0].player_usage[code].keys()
		prior_ids.sort()
		if ids != prior_ids:
			return "Current %s roster player IDs do not match the previous checkpoint." % code
		roster_snapshot[code] = []
		for entry in roster.entries:
			roster_snapshot[code].append({
				"player_id": entry.player_id, "stint_key": entry.stint_key,
				"slot": entry.assigned_slot, "starter": entry.is_starter,
			})
	return ""


func _clean_fail(message: String) -> void:
	if not game_rows.is_empty():
		if not _write_clean_report("FAIL", message):
			push_error("Could not preserve partial checkpoint report.")
	_log("PHASE8E4_CLEAN FAIL " + message)
	log_file.close()
	get_tree().quit(1)


func _write_clean_report(status: String, message: String) -> bool:
	var report = {
		"status": status,
		"failure": message,
		"metadata": {
			"sample_count_requested": CLEAN_COUNT,
			"seeds": [8126001, 8126002, 8126003, 8126004, 8126005],
			"rules": "RulesConfig.authentic()",
			"home_away_assignment": "CHF home for games 1, 3 and 5; KYW home for 2 and 4",
			"possession_definition": "Control changes or period splits; offensive rebounds retain possession.",
			"transition_definition": "Live-ball control change; excludes inbounds and opening possession.",
			"action_definition": "ACTION_SELECTED starts a scoring action; passes and continuation catches do not. Zero-action possessions are included in the <=1 category.",
			"timing_definition": "60 Hz ticks; first-action time is from possession start, not from halfcourt.",
			"contest_definition": "Resolver contest <0.25 OPEN, <0.50 LIGHT, <0.75 CONTESTED, otherwise HEAVY.",
			"shot_definition": "Official FGA excludes missed shooting-foul proposals; raw outcomes retain all proposals.",
			"rosters": roster_snapshot,
		},
		"per_game": game_rows,
		"runtime_seconds": float(Time.get_ticks_usec() - started_usec) / 1000000.0,
	}
	var file = FileAccess.open(CLEAN_REPORT, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(report) + "\n")
	file.flush()
	var err = file.get_error()
	file.close()
	if err != OK:
		return false
	file = FileAccess.open(CLEAN_REPORT, FileAccess.READ)
	if file == null:
		return false
	var decoded = JSON.parse_string(file.get_as_text())
	file.close()
	return decoded is Dictionary and decoded.get("status", "") == status \
		and decoded.get("per_game", []).size() == game_rows.size()


func _new_possession(team_code: String, tick: int, transition: bool) -> Dictionary:
	var possession = super._new_possession(team_code, tick, transition)
	possession["primary_action"] = ""
	return possession


func _poll_events(tracker: Dictionary, game_controller) -> void:
	var history: Array = game_controller.world.event_history
	var last_sequence = int(tracker.last_event_sequence)
	if not tracker.has("world_events"):
		tracker["world_events"] = []
	for event in history:
		if int(event.get("sequence", 0)) > last_sequence:
			tracker.world_events.append(event.duplicate(true))
	super._poll_events(tracker, game_controller)
	var issues: Array[String] = game_controller.world.validate_invariants()
	if not issues.is_empty():
		game_controller._fail("Checkpoint invariant: " + "; ".join(issues))


func _build_game_row(game_controller, tracker: Dictionary, game_index: int, runtime_seconds: float) -> Dictionary:
	var row = super._build_game_row(game_controller, tracker, game_index, runtime_seconds)
	var authority = game_controller.game_authority
	var game = authority.game
	row["random_draw_count"] = authority.random_draw_count()
	row["team_totals"] = {}
	row["players"] = authority.box_score.players.duplicate(true)
	row["period_scores"] = authority.box_score.period_scores.duplicate(true)
	row["possessions_detail"] = tracker.possessions.duplicate(true)
	row["world_events"] = tracker.world_events.duplicate(true)
	row["outcomes"] = authority.outcomes.duplicate(true)
	row["gameplay_events"] = authority.gameplay_events.duplicate(true)
	var event_points = {game.home.team_code: 0, game.away.team_code: 0}
	for event in authority.gameplay_events:
		var code = String(event.get("team_code", ""))
		if not event_points.has(code):
			continue
		if event.kind == "shot_made":
			event_points[code] += int(event.get("metadata", {}).get("shot_value", 0))
		elif event.kind == "free_throw_made":
			event_points[code] += 1
	var shot_ids := {}
	var rebound_ids := {}
	var outcome_fga = {game.home.team_code: 0, game.away.team_code: 0}
	var outcome_rebounds = {game.home.team_code: 0, game.away.team_code: 0}
	for outcome in authority.outcomes:
		var kind = String(outcome.get("kind", ""))
		var code = String(outcome.get("team_code", ""))
		if kind in ["shot", "and_one", "shooting_foul"]:
			var shot_id = String(outcome.get("shot_id", ""))
			if shot_id.is_empty() or shot_ids.has(shot_id):
				failure = "Missing or duplicate committed shot ID: " + shot_id
				return row
			shot_ids[shot_id] = true
			if kind != "shooting_foul":
				outcome_fga[code] += 1
		elif kind == "rebound":
			var rebound_id = String(outcome.get("attempt", {}).get("rebound_outcome_id", ""))
			if rebound_id.is_empty() or rebound_ids.has(rebound_id):
				failure = "Missing or duplicate committed rebound ID: " + rebound_id
				return row
			rebound_ids[rebound_id] = true
			outcome_rebounds[code] += 1
	for team in [game.home, game.away]:
		var code: String = team.team_code
		var totals = authority.box_score.team_totals(code)
		row.team_totals[code] = totals.duplicate(true)
		var period_sum := 0
		for points in authority.box_score.period_scores[code]:
			period_sum += int(points)
		if int(totals.points) != team.score or period_sum != team.score \
		or int(event_points[code]) != team.score or int(outcome_fga[code]) != int(totals.fga) \
		or int(outcome_rebounds[code]) != int(totals.rebounds) \
		or int(totals.rebounds) != int(totals.offensive_rebounds) + int(totals.defensive_rebounds):
			failure = "Score, field-goal or rebound reconciliation failed for %s: totals=%s event_points=%s period_points=%d outcome_fga=%d outcome_rebounds=%d" % [
				code, JSON.stringify(totals), JSON.stringify(event_points), period_sum,
				int(outcome_fga[code]), int(outcome_rebounds[code])
			]
			return row
	if shot_ids.size() != int(authority.resolution_audit.shot_commits) \
	or rebound_ids.size() != int(authority.resolution_audit.rebound_commits) \
	or int(authority.resolution_audit.duplicate_shot_rejections) != 0:
		failure = "Shot/rebound commit identity audit failed."
	return row
