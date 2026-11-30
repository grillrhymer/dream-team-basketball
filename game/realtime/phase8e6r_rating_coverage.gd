extends Node

const Factory = preload("res://game/presentation/sandbox_game_factory.gd")
const Agent = preload("res://game/realtime/real_time_player_agent.gd")
const REPORT_PATH := "user://phase8e6r_rating_coverage.json"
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
		"derived_count": report.derived_count, "path": REPORT_PATH,
	}))
	get_tree().quit(0)


func build_report(repository, rosters: Array) -> Dictionary:
	var report := {
		"players": [], "direct_count": 0, "derived_count": 0, "fallback_count": 0,
	}
	for roster in rosters:
		for entry in roster.entries:
			var overall = repository.get_rating(entry.stint_key)
			var attributes = repository.get_attributes(entry.stint_key)
			var agent = Agent.new()
			agent.configure(
				entry, roster.pfa_team_code,
				int(overall.overall) if overall != null else -1,
				attributes.values if attributes != null else {},
				Vector2(0.5, 0.5)
			)
			var player := {
				"team": roster.pfa_team_code, "player_id": entry.player_id,
				"player_name": entry.player_name, "season": entry.season,
				"nba_team_code": entry.nba_team_code, "stint_key": entry.stint_key,
				"slot": entry.assigned_slot, "rating": agent.get_attribute("shot-3pt", 50),
				"attribute_source": agent.attribute_source("shot-3pt"),
			}
			var status = String(player.attribute_source.get("status", "fallback"))
			match status:
				"direct":
					report.direct_count += 1
				"derived":
					report.derived_count += 1
				_:
					report.fallback_count += 1
			player["attribute_source"]["status"] = status
			report.players.append(player)
	return report
