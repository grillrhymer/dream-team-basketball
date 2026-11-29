extends Node

const Factory = preload("res://game/presentation/sandbox_game_factory.gd")
const REPORT_PATH := "user://phase8e6r_rating_coverage.json"
const RATING_KEYS := [
	"shot-3pt", "mid-range-shot", "close-shot", "layup", "speed-with-ball",
	"ball-handle", "pass-accuracy", "hands", "post-control", "offensive-rebound",
	"defensive-rebound", "draw-foul", "block", "speed", "strength",
	"standing-dunk", "post-hook",
]


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		push_error("Rating coverage: BasketballDataRepository unavailable.")
		get_tree().quit(1)
		return
	var inputs: Dictionary = Factory.build_inputs(repository)
	if inputs.has("error"):
		push_error("Rating coverage: " + String(inputs.error))
		get_tree().quit(1)
		return
	if inputs.home_roster.pfa_team_code != "CHF" or inputs.away_roster.pfa_team_code != "KYW":
		push_error("Rating coverage: expected CHF home and KYW away rosters.")
		get_tree().quit(1)
		return
	var report = build_report(repository, [inputs.home_roster, inputs.away_roster])
	var file = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if file == null:
		push_error("Rating coverage: cannot write report: " + error_string(FileAccess.get_open_error()))
		get_tree().quit(1)
		return
	file.store_string(JSON.stringify(report, "\t") + "\n")
	file.flush()
	var write_error = file.get_error()
	file.close()
	if write_error != OK:
		push_error("Rating coverage: cannot finish report: " + error_string(write_error))
		get_tree().quit(1)
		return
	print("PHASE8E6R_RATING_COVERAGE=" + JSON.stringify({
		"status": "PASS", "players": report.players.size(),
		"direct_count": report.direct_count, "fallback_count": report.fallback_count,
		"fallback_by_rating": report.fallback_by_rating, "path": REPORT_PATH,
	}))
	get_tree().quit(0)


func build_report(repository, rosters: Array) -> Dictionary:
	var report := {
		"rating_keys": RATING_KEYS.duplicate(), "players": [],
		"direct_count": 0, "fallback_count": 0, "fallback_by_rating": {},
	}
	for key in RATING_KEYS:
		report.fallback_by_rating[key] = 0
	for roster in rosters:
		for entry in roster.entries:
			var attributes = repository.get_attributes(entry.stint_key)
			var values: Dictionary = attributes.values
			var player := {
				"team": roster.pfa_team_code, "player_id": entry.player_id,
				"player_name": entry.player_name, "season": entry.season,
				"nba_team_code": entry.nba_team_code, "stint_key": entry.stint_key,
				"slot": entry.assigned_slot, "ratings": {}, "fallback_count": 0,
			}
			for key in RATING_KEYS:
				var direct = values.has(key)
				player.ratings[key] = {
					"value": int(values[key]) if direct else 50,
					"source": "DIRECT" if direct else "FALLBACK",
					"fallback_reason": "" if direct else "attribute missing from stint",
				}
				if direct:
					report.direct_count += 1
				else:
					report.fallback_count += 1
					report.fallback_by_rating[key] += 1
					player.fallback_count += 1
			report.players.append(player)
	return report
