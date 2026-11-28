extends "res://debug/phase8e4_clean_checkpoint.gd"

const CHECKPOINT_REPORT := "res://phase8e5_clean_five_game_checkpoint.json"
const CHECKPOINT_LOG := "res://phase8e5_clean_five_game_checkpoint_run.log"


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
		print("PHASE8E5_CHECKPOINT PREFLIGHT PASS " + JSON.stringify(roster_snapshot))
		get_tree().quit(0)
		return
	if FileAccess.file_exists(CHECKPOINT_REPORT) or FileAccess.file_exists(CHECKPOINT_LOG):
		push_error("Checkpoint outputs already exist; refusing to overwrite them.")
		get_tree().quit(1)
		return
	log_file = FileAccess.open(CHECKPOINT_LOG, FileAccess.WRITE)
	if log_file == null:
		push_error("Cannot open checkpoint log: " + error_string(FileAccess.get_open_error()))
		get_tree().quit(1)
		return
	started_usec = Time.get_ticks_usec()
	sample_count = CLEAN_COUNT
	_log("PHASE8E5_CHECKPOINT START seeds=8126001-8126005 rules=authentic")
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
	_log("PHASE8E5_CHECKPOINT PASS games=5 runtime=%.3f" % [
		float(Time.get_ticks_usec() - started_usec) / 1000000.0
	])
	log_file.close()
	get_tree().quit(0)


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
	var file = FileAccess.open(CHECKPOINT_REPORT, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(report) + "\n")
	file.flush()
	var err = file.get_error()
	file.close()
	if err != OK:
		return false
	file = FileAccess.open(CHECKPOINT_REPORT, FileAccess.READ)
	if file == null:
		return false
	var decoded = JSON.parse_string(file.get_as_text())
	file.close()
	return decoded is Dictionary and decoded.get("status", "") == status \
		and decoded.get("per_game", []).size() == game_rows.size()
