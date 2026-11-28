extends "res://debug/phase8e4_clean_checkpoint.gd"

const SINGLE_REPORT := "res://phase8e5_authentic_8126001_repaired_audit.json"
const SINGLE_LOG := "res://phase8e5_authentic_8126001_repaired_audit.log"

var outcome_cursor := 0
var gameplay_cursor := 0
var pending_passes := {}
var pass_events := {}
var seen_pass_ids := {}
var measured_fga := {"CHF": 0, "KYW": 0}
var measured_rebounds := {"CHF": 0, "KYW": 0}
var measured_points := {"CHF": 0, "KYW": 0}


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
		print("SINGLE_AUDIT_PREFLIGHT=PASS seed=8126001 home=CHF away=KYW")
		get_tree().quit(0)
		return
	if FileAccess.file_exists(SINGLE_REPORT) or FileAccess.file_exists(SINGLE_LOG):
		push_error("Single-game audit outputs already exist; refusing to overwrite or rerun.")
		get_tree().quit(1)
		return
	log_file = FileAccess.open(SINGLE_LOG, FileAccess.WRITE)
	if log_file == null:
		push_error("Cannot open single-game audit log: " + error_string(FileAccess.get_open_error()))
		get_tree().quit(1)
		return
	started_usec = Time.get_ticks_usec()
	var controller = Controller.new()
	add_child(controller)
	controller.set_physics_process(false)
	var issues: Array[String] = controller.configure(
		inputs.home_roster, inputs.away_roster, repository,
		inputs.home_coaching, inputs.away_coaching, FIRST_SEED, Config.authentic()
	)
	if not issues.is_empty():
		_finish_failure("Configuration failed: " + "; ".join(issues), controller, {})
		return
	if not controller.world.side_catch_audit_enabled:
		_finish_failure("Side-catch audit is disabled.", controller, {})
		return
	_log("SINGLE_AUDIT START seed=8126001 home=CHF away=KYW rules=authentic")
	if not _write_result("RUNNING", "", controller, {}, {}):
		_finish_failure("Could not write initial audit artifact.", controller, {})
		return
	var started = controller.start_game()
	if not bool(started.get("accepted", false)):
		_finish_failure("Game start failed: " + String(started.get("error", "")), controller, {})
		return
	var tracker = _new_tracker(controller)
	_check_tick(tracker, controller)
	var game = controller.game_authority.game
	while controller.tick_index < MAX_TICKS_PER_GAME and not game.final and controller.error.is_empty():
		controller.advance_ticks(1)
		_check_tick(tracker, controller)
		if controller.tick_index % TICKS_PER_BATCH == 0:
			_sample_halfcourt(tracker, controller)
		if controller.tick_index % 36000 == 0:
			_log("PROGRESS tick=%d period=%d clock=%.3f score=%s" % [
				controller.tick_index, game.period_index + 1,
				game.game_clock_seconds, JSON.stringify(controller.game_authority.score_map()),
			])
	if not controller.error.is_empty():
		_finish_failure("Runtime failure: " + controller.error, controller, tracker)
		return
	if not game.final:
		_finish_failure("Game exceeded tick watchdog.", controller, tracker)
		return
	if not tracker.active_possession.is_empty():
		_finish_failure("FINAL has an unclosed telemetry possession.", controller, tracker)
		return
	if not pending_passes.is_empty():
		_finish_failure("Unmatched authoritative pass records at FINAL: " + JSON.stringify(pending_passes), controller, tracker)
		return
	for key in pass_events:
		if pass_events[key].status == "OPEN":
			_finish_failure("Pass remains open at FINAL: " + key, controller, tracker)
			return
	var audit: Dictionary = controller.game_authority.resolution_audit
	if int(audit.shot_proposals) != int(audit.shot_commits) \
	or int(audit.rebound_proposals) != int(audit.rebound_commits) \
	or int(audit.shot_foul_evaluations) < int(audit.shot_foul_commits):
		_finish_failure("Final proposal/commit reconciliation failed: " + JSON.stringify(audit), controller, tracker)
		return
	var elapsed = float(Time.get_ticks_usec() - started_usec) / 1000000.0
	var row = _build_game_row(controller, tracker, 0, elapsed)
	if not failure.is_empty():
		_finish_failure("Final reconciliation failed: " + failure, controller, tracker)
		return
	if not _write_result("PASS", "", controller, tracker, row):
		_finish_failure("Could not write or verify final audit artifact.", controller, tracker)
		return
	_log("SINGLE_AUDIT PASS seed=8126001 ticks=%d score=%s" % [
		controller.tick_index, JSON.stringify(controller.game_authority.score_map()),
	])
	log_file.close()
	controller.free()
	get_tree().quit(0)


func _check_tick(tracker: Dictionary, controller) -> void:
	var authority = controller.game_authority
	var outcomes: Array = authority.outcomes
	var changed = outcome_cursor < outcomes.size() or gameplay_cursor < authority.gameplay_events.size()
	while outcome_cursor < outcomes.size():
		var outcome: Dictionary = outcomes[outcome_cursor]
		outcome_cursor += 1
		var code = String(outcome.get("team_code", ""))
		match String(outcome.get("kind", "")):
			"pass":
				if String(outcome.get("passer_id", "")) == String(outcome.get("receiver_id", "")):
					controller._fail("Authoritative self-pass: " + JSON.stringify(outcome))
					return
				var key = _pass_key(int(outcome.get("game_seed", -1)), String(outcome.get("possession_id", "")), String(outcome.get("pass_id", "")))
				if int(outcome.get("game_seed", -1)) != int(controller.seed) \
				or String(outcome.get("pass_id", "")).is_empty() or pending_passes.has(key):
					controller._fail("Missing or duplicate authoritative pass identity: " + JSON.stringify(outcome))
					return
				pending_passes[key] = outcome.duplicate(true)
			"shot", "and_one":
				measured_fga[code] = int(measured_fga[code]) + 1
			"rebound":
				measured_rebounds[code] = int(measured_rebounds[code]) + 1
		if outcome.get("creation") == "putback" and outcome.get("creation_source") != "PUTBACK":
			controller._fail("Putback creation-source mismatch: " + JSON.stringify(outcome))
			return
	while gameplay_cursor < authority.gameplay_events.size():
		var event: Dictionary = authority.gameplay_events[gameplay_cursor]
		gameplay_cursor += 1
		var code = String(event.get("team_code", ""))
		if measured_points.has(code):
			if event.kind == "shot_made":
				measured_points[code] += int(event.get("metadata", {}).get("shot_value", 0))
			elif event.kind == "free_throw_made":
				measured_points[code] += 1
	if int(controller.world._event_sequence) > int(tracker.last_event_sequence):
		var previous = int(tracker.last_event_sequence)
		_poll_events(tracker, controller)
		if not controller.error.is_empty():
			return
		for event in controller.world.event_history:
			if int(event.sequence) <= previous:
				continue
			if event.kind == "SHOT_RELEASED" and event.detail == "putback" \
			and event.creation_source != "PUTBACK":
				controller._fail("Putback release creation-source mismatch: " + JSON.stringify(event))
				return
			var context: Dictionary = event.get("context", {})
			if event.kind in ["PASS_RELEASED", "INBOUND_PASS_RELEASED"]:
				var id = String(context.get("pass_id", ""))
				var key = _pass_key(int(event.game_seed), String(event.possession_id), id)
				if id.is_empty() or seen_pass_ids.has(id) or pass_events.has(key):
					controller._fail("Missing or reused release pass ID: " + JSON.stringify(event))
					return
				seen_pass_ids[id] = true
				pass_events[key] = {
					"status": "OPEN", "pass_type": context.get("pass_type"),
					"source_id": context.get("source_id"),
					"intended_receiver_id": context.get("intended_receiver_id"),
					"purpose": context.get("purpose"),
					"release_tick": event.tick,
				}
				continue
			if event.kind in ["PASS_TERMINATED", "STEAL", "PASS_TURNOVER"] \
			and not String(context.get("pass_id", "")).is_empty():
				var key = _pass_key(int(event.game_seed), String(event.possession_id), String(context.pass_id))
				if not pass_events.has(key) or pass_events[key].status != "OPEN":
					controller._fail("Pass termination has missing or closed identity: " + JSON.stringify(event))
					return
				pass_events[key].status = context.get("status", "TERMINATED")
				continue
			if event.kind not in ["PASS_CAUGHT", "INBOUND_PASS_CAUGHT"]:
				continue
			var error = _reconcile_catch(event)
			if not error.is_empty():
				controller._fail(error)
				return
	if changed:
		_check_live_reconciliation(controller)


func _pass_key(seed: int, possession: String, pass_id: String) -> String:
	return "%d|%s|%s" % [seed, possession, pass_id]


func _reconcile_catch(event: Dictionary) -> String:
	var context: Dictionary = event.get("context", {})
	var key = _pass_key(int(event.game_seed), String(event.possession_id), String(context.get("pass_id", "")))
	if not pass_events.has(key) or pass_events[key].status != "OPEN":
		return "Catch has missing or closed pass identity: " + JSON.stringify(event)
	var release: Dictionary = pass_events[key]
	var expected_type = "INBOUND" if event.kind == "INBOUND_PASS_CAUGHT" else "LIVE_PASS"
	if release.pass_type != expected_type or context.get("pass_type") != expected_type \
	or release.intended_receiver_id != event.actor_id or release.source_id != context.get("source_id"):
		return "Catch receiver or pass classification mismatch: " + JSON.stringify(event)
	if not pending_passes.has(key):
		return "Caught pass has no matching authoritative record: " + JSON.stringify(event)
	var pass_record: Dictionary = pending_passes[key]
	var purpose = String(context.get("purpose", event.detail))
	var source = "INBOUND" if expected_type == "INBOUND" else String(event.creation_source)
	if int(pass_record.game_seed) != int(event.game_seed) \
	or String(pass_record.possession_id) != String(event.possession_id) \
	or String(pass_record.pass_id) != String(context.pass_id) \
	or pass_record.team_code != event.team_code or pass_record.purpose != purpose \
	or pass_record.creation_source != source or pass_record.pass_type != expected_type \
	or pass_record.receiver_id != event.actor_id or pass_record.intended_receiver_id != event.actor_id \
	or pass_record.passer_id != release.source_id or release.purpose != purpose \
	or int(pass_record.release_tick) != int(release.release_tick) \
	or pass_record.primary_action != event.primary_action \
	or int(pass_record.action_number) != int(event.action_number):
		return "Pass attribution/source mismatch: " + JSON.stringify({
			"catch": event, "authoritative_pass": pass_record,
		})
	pass_events[key].status = "CAUGHT"
	pending_passes.erase(key)
	return ""


func _check_live_reconciliation(controller) -> void:
	var authority = controller.game_authority
	var game = authority.game
	var foul_total := 0
	var fta_total := 0
	for team in [game.home, game.away]:
		var code: String = team.team_code
		var totals = authority.box_score.team_totals(code)
		var period_sum := 0
		for points in authority.box_score.period_scores[code]:
			period_sum += int(points)
		if int(totals.points) != team.score or period_sum != team.score \
		or int(measured_points[code]) != team.score \
		or int(measured_fga[code]) != int(totals.fga) \
		or int(measured_rebounds[code]) != int(totals.rebounds) \
		or int(totals.rebounds) != int(totals.offensive_rebounds) + int(totals.defensive_rebounds):
			controller._fail("Live score/stat reconciliation failed: " + JSON.stringify({
				"team": code, "score": team.score, "totals": totals, "period_points": period_sum,
				"event_points": measured_points[code], "outcome_fga": measured_fga[code],
				"outcome_rebounds": measured_rebounds[code],
			}))
			return
		foul_total += int(totals.personal_fouls)
		fta_total += int(totals.fta)
	var audit: Dictionary = authority.resolution_audit
	if foul_total != int(audit.shot_foul_commits) + int(audit.non_shooting_foul_commits) \
	or fta_total != int(audit.free_throw_commits):
		controller._fail("Live foul/free-throw reconciliation failed: " + JSON.stringify(audit))


func _finish_failure(message: String, controller, tracker: Dictionary) -> void:
	if not _write_result("FAIL", message, controller, tracker, {}):
		push_error("Could not preserve failure artifact.")
	_log("SINGLE_AUDIT FAIL " + message)
	log_file.close()
	controller.free()
	get_tree().quit(1)


func _write_result(status: String, message: String, controller, tracker: Dictionary, row: Dictionary) -> bool:
	var result := {
		"status": status, "failure": message,
		"metadata": {
			"seed": FIRST_SEED, "home_team": "CHF", "away_team": "KYW",
			"rules": "RulesConfig.authentic()", "rosters": roster_snapshot,
			"one_game_only": true, "audit_schema": "8E.5.2",
		},
		"game": row,
	}
	if status == "FAIL" and controller != null and controller.game_authority != null \
	and controller.game_authority.game != null:
		result["partial"] = {
			"controller": controller.snapshot(), "world_error": controller.world.invariant_failure,
			"pending_shot": controller.world._pending_shot.duplicate(true),
			"pending_passes": pending_passes.duplicate(true),
			"world_events": tracker.get("world_events", []).duplicate(true),
			"recent_world_events": controller.world.event_history.duplicate(true),
			"possessions": tracker.get("possessions", []).duplicate(true),
			"active_possession": tracker.get("active_possession", {}).duplicate(true),
			"outcomes": controller.game_authority.outcomes.duplicate(true),
			"side_catch_audit": controller.world.side_catch_audit.snapshot(),
		}
	var file = FileAccess.open(SINGLE_REPORT, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(result) + "\n")
	file.flush()
	var err = file.get_error()
	file.close()
	if err != OK:
		return false
	file = FileAccess.open(SINGLE_REPORT, FileAccess.READ)
	if file == null:
		return false
	var decoded = JSON.parse_string(file.get_as_text())
	file.close()
	return decoded is Dictionary and decoded.get("status", "") == status
