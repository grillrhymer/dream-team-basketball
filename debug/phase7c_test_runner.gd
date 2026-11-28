extends Node

const VALIDATOR_SCENE := preload("res://game/presentation/phase7c_validator.tscn")
const LOG_PATH := "user://logs/phase7c_validation.log"
const TIMEOUT_SECONDS := 600.0

var _finished: bool = false


func _ready() -> void:
	var validator = VALIDATOR_SCENE.instantiate()
	validator.validation_finished.connect(_on_validation_finished, CONNECT_ONE_SHOT)
	add_child(validator)
	var timeout = get_tree().create_timer(TIMEOUT_SECONDS)
	timeout.timeout.connect(_on_timeout.bind(validator), CONNECT_ONE_SHOT)


func _on_validation_finished(success: bool, message: String, report: Dictionary) -> void:
	if _finished:
		return
	var result_line = "PHASE7C_RESULT=PASS" if success else "PHASE7C_RESULT=FAIL | " + message
	if success:
		result_line += " | courts=%d | packages=%d | steps=%d | chunks=%d | events=%d | outcomes=%d | rng=%d | score=%s-%s | winner=%s" % [
			report.get("court_audit", []).size(),
			int(report.get("controlled_package_cases", 0)),
			int(report.get("watched_game", {}).get("watched_steps", 0)),
			int(report.get("watched_game", {}).get("chunks", 0)),
			int(report.get("watched_game", {}).get("events", 0)),
			int(report.get("watched_game", {}).get("outcomes", 0)),
			int(report.get("watched_game", {}).get("rng_draws", 0)),
			_score_for_team(report, "home_team"),
			_score_for_team(report, "away_team"),
			String(report.get("watched_game", {}).get("winner", "")),
		]
	_finish(result_line, 0 if success else 1)


func _on_timeout(validator: Node) -> void:
	if _finished:
		return
	var message = "Assertion failed: Phase 7C validator timed out after %d seconds." % int(TIMEOUT_SECONDS)
	if is_instance_valid(validator) and validator.has_method("_fail"):
		validator.call("_fail", message)
	_finish("PHASE7C_RESULT=FAIL | " + message, 1)


func _score_for_team(report: Dictionary, team_key: String) -> int:
	var game: Dictionary = report.get("watched_game", {})
	var team_code = String(game.get(team_key, ""))
	var score: Dictionary = game.get("score", {})
	return int(score.get(team_code, -1))


func _finish(result_line: String, exit_code: int) -> void:
	if _finished:
		return
	_finished = true
	print(result_line)
	var absolute_log_path = ProjectSettings.globalize_path(LOG_PATH)
	var directory_error = DirAccess.make_dir_recursive_absolute(absolute_log_path.get_base_dir())
	if directory_error != OK:
		printerr("Could not create Phase 7C log directory: " + error_string(directory_error))
		get_tree().quit(1)
		return
	var log_file = FileAccess.open(LOG_PATH, FileAccess.WRITE)
	if log_file == null:
		printerr("Could not write Phase 7C log: " + error_string(FileAccess.get_open_error()))
		get_tree().quit(1)
		return
	log_file.store_line(result_line)
	log_file.flush()
	log_file.close()
	get_tree().quit(exit_code)
