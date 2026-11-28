extends RefCounted

const VERSION := "8E.5.2"
const SIDE_ZONES := [
	"left_corner_three", "right_corner_three", "left_wing_three", "right_wing_three",
]

var side_catches: Array[Dictionary] = []
var action_one: Array[Dictionary] = []
var _first_by_possession := {}
var _latest_catch_by_player := {}
var _shot_records := {}
var _first_action_shots := {}
var _active_possession := ""
var _active_side_index := -1
var _pending_parent_index := -1
var _parent_by_pass := {}
var _possession_side_indices: Array[int] = []


func reset() -> void:
	side_catches.clear()
	action_one.clear()
	_first_by_possession.clear()
	_latest_catch_by_player.clear()
	_shot_records.clear()
	_first_action_shots.clear()
	_active_possession = ""
	_active_side_index = -1
	_pending_parent_index = -1
	_parent_by_pass.clear()
	_possession_side_indices.clear()


func record_first_action(data: Dictionary) -> void:
	var possession = String(data.get("possession_id", ""))
	if possession.is_empty():
		return
	if _first_by_possession.has(possession):
		var existing: Dictionary = action_one[int(_first_by_possession[possession])]
		if existing.action_1_advantage == null and data.get("action_1_advantage") != null:
			existing["action_1_advantage"] = data.action_1_advantage.duplicate(true)
			existing["shot_clock_at_decision"] = data.get("shot_clock_at_decision")
			existing["decision_tick"] = data.get("decision_tick")
		return
	var record = data.duplicate(true)
	record["decision"] = null
	record["continued_to_action_2"] = false
	record["action_2_family"] = null
	record["possession_end_reason"] = null
	record["shot_during_action_1"] = false
	record["record_id"] = "A1_%s_%s" % [data.get("game_seed"), possession]
	_first_by_possession[possession] = action_one.size()
	action_one.append(record)
	for index in _possession_side_indices:
		side_catches[index]["action_1_record_id"] = record.record_id


func observe(event: Dictionary) -> String:
	var kind = String(event.get("kind", ""))
	var possession = String(event.get("possession_id", ""))
	var actor = String(event.get("actor_id", ""))
	var context: Dictionary = event.get("context", {})
	if kind == "POSSESSION_STARTED":
		_active_possession = possession
		_latest_catch_by_player.clear()
		_active_side_index = -1
		_pending_parent_index = -1
		_possession_side_indices.clear()
		return ""
	if possession.is_empty():
		return ""
	if kind == "PASS_CAUGHT":
		if context.get("pass_type") != "LIVE_PASS" or String(context.get("pass_id", "")).is_empty():
			return "side-catch input lacks live pass identity: " + JSON.stringify(event)
		var passer = String(context.get("source_id", ""))
		if _active_possession != possession or event.team_code != event.offensive_team:
			return "catch does not belong to the live offensive possession: " + JSON.stringify(event)
		if passer.is_empty() or actor.is_empty():
			return "catch is missing passer or receiver identity: " + JSON.stringify(event)
		if passer == actor:
			return "self-pass at tick %s possession %s player %s" % [event.tick, possession, actor]
		if String(context.get("catch_zone", "")) in SIDE_ZONES \
		and int(context.get("catch_shot_value", 0)) != 3:
			return "side-catch zone disagrees with shot geometry at tick %s" % event.tick
		_record_catch(event, context)
	elif kind == "DECISION":
		if _active_side_index >= 0 and not String(context.get("pass_id", "")).is_empty() \
		and String(context.pass_id) != String(side_catches[_active_side_index].pass_id):
			return "receiver decision pass ID mismatch: " + JSON.stringify(event)
		_record_decision(event, context)
	elif kind == "PASS_RELEASED":
		_record_resulting_pass(event, context)
		_pending_parent_index = _active_side_index \
			if _active_side_index >= 0 \
			and side_catches[_active_side_index].receiver_id == String(context.get("source_id", "")) else -1
		_parent_by_pass[_pass_key(event, context)] = _pending_parent_index
		_active_side_index = -1
	elif kind == "PASS_TERMINATED":
		var parent = int(_parent_by_pass.get(_pass_key(event, context), -1))
		if parent >= 0:
			side_catches[parent]["resulting_pass_outcome"] = context.get("status", "CANCELED")
		_parent_by_pass.erase(_pass_key(event, context))
		_pending_parent_index = -1
	elif kind == "SHOT_RELEASED":
		if _first_by_possession.has(possession) and int(event.action_number) == 1:
			_first_action_shots[String(context.get("shot_id", ""))] = int(_first_by_possession[possession])
		_record_shot(event, context)
		if _active_side_index >= 0:
			var side_record: Dictionary = side_catches[_active_side_index]
			var catch_source = String(side_record.get("immediate_creation_source", ""))
			if side_record.receiver_id == actor \
			and side_record.get("selected_decision") in ["SHOOT_DECISION_REQUESTED", "PULL_UP"] \
			and catch_source in ["DRIVE_KICK", "EXTRA_PASS", "POST_KICK_OUT", "PICK_AND_ROLL_POPPER"] \
			and context.get("proposal_creation_source") != catch_source:
				return "direct catch-shot source mismatch for " + String(context.get("shot_id", ""))
	elif kind in ["SHOT_MADE", "SHOT_MISSED"]:
		var shot_id = String(context.get("shot_id", ""))
		if _first_action_shots.has(shot_id):
			var outcome: Dictionary = context.get("outcome", {})
			if outcome.get("kind") in ["shot", "and_one"]:
				action_one[int(_first_action_shots[shot_id])]["shot_during_action_1"] = true
		if _shot_records.has(shot_id):
			var shot_record: Dictionary = side_catches[int(_shot_records[shot_id])]
			var authoritative_outcome: Dictionary = context.get("outcome", {})
			if String(authoritative_outcome.get("shot_id", "")) != shot_id \
			or String(authoritative_outcome.get("creation_source", "")) != String(shot_record.get("shot_creation_source", "")) \
			or String(authoritative_outcome.get("possession_id", "")) != possession:
				return "shot provenance mismatch for " + shot_id
			shot_record["shot_outcome"] = context.get("outcome", {}).duplicate(true)
			shot_record["made"] = kind == "SHOT_MADE"
	elif kind == "ACTION_SELECTED":
		if int(event.action_number) == 1:
			record_first_action({
				"game_seed": event.game_seed, "possession_id": possession,
				"offensive_team": event.offensive_team, "action_1_family": event.detail,
				"action_1_advantage": null, "shot_clock_at_decision": null, "decision_tick": null,
			})
		if _first_by_possession.has(possession) and int(event.action_number) == 2:
			var first: Dictionary = action_one[int(_first_by_possession[possession])]
			first["continued_to_action_2"] = true
			first["action_2_family"] = event.detail
		for index in _possession_side_indices:
			var record: Dictionary = side_catches[index]
			if record.get("catch_result") == "RESET_STARTED" and record.get("next_action_family") == null:
				record["next_action_family"] = event.detail
				record["next_action_number"] = event.action_number
	elif kind == "RESET":
		_mark_actor_result(actor, "RESET_STARTED", event)
	elif kind in ["TURNOVER", "STEAL", "PASS_TURNOVER", "FOUL"]:
		_mark_live_result(kind, event)
		if kind in ["STEAL", "PASS_TURNOVER"]:
			_parent_by_pass.erase(_pass_key(event, context))
			_pending_parent_index = -1
	elif kind in ["OFFENSIVE_REBOUND", "DEFENSIVE_REBOUND"]:
		_active_side_index = -1
	elif kind == "POSSESSION_ENDED":
		if _first_by_possession.has(possession):
			action_one[int(_first_by_possession[possession])]["possession_end_reason"] = event.detail
		for index in _possession_side_indices:
			var record: Dictionary = side_catches[index]
			if record.get("catch_result") == null:
				record["catch_result"] = "POSSESSION_ENDED_OTHER"
			record["possession_end_reason"] = event.detail
		_latest_catch_by_player.clear()
		_active_possession = ""
		_active_side_index = -1
		_pending_parent_index = -1
		_parent_by_pass.clear()
	return ""


func _record_catch(event: Dictionary, context: Dictionary) -> void:
	var actor = String(event.actor_id)
	var passer = String(context.get("source_id", ""))
	var pass_key = _pass_key(event, context)
	var parent = int(_parent_by_pass.get(pass_key, -1))
	_parent_by_pass.erase(pass_key)
	_pending_parent_index = -1
	_active_side_index = -1
	if parent >= 0:
		side_catches[parent]["resulting_pass_outcome"] = "CAUGHT"
		side_catches[parent]["resulting_receiver_zone"] = context.get("catch_zone")
	_latest_catch_by_player[actor] = -1
	if String(context.get("catch_zone", "")) not in SIDE_ZONES:
		return
	var index = side_catches.size()
	var selection: Dictionary = context.get("target_selection", {})
	var scores: Dictionary = selection.get("scores", {})
	var score = scores.get(actor)
	var target_detail: Dictionary = selection.get("details", {}).get(actor, {})
	var rank = null
	if score != null:
		rank = 1
		for candidate in scores:
			if float(scores[candidate]) > float(score):
				rank += 1
	var record = context.duplicate(true)
	var release_gap = float(context.get("release_defender_distance_feet", -1.0))
	var catch_gap = float(context.get("catch_defender_distance_feet", -1.0))
	var pass_start: Array = context.get("pass_start", [])
	var release_defender: Array = context.get("release_defender_position", [])
	var catch_defender: Array = context.get("catch_defender_position", [])
	var catch_position: Array = context.get("catch_position", [])
	record.merge({
		"schema_version": VERSION,
		"game_seed": event.game_seed,
		"record_id": "SC_%s_%04d" % [event.game_seed, index + 1],
		"possession_id": event.possession_id,
		"offensive_team": event.offensive_team,
		"passer_id": passer,
		"passer_team": event.offensive_team,
		"receiver_id": actor,
		"pass_target_id": actor,
		"pass_release_tick": context.get("release_tick"),
		"pass_start_x": pass_start[0] if pass_start.size() == 2 else null,
		"pass_start_y": pass_start[1] if pass_start.size() == 2 else null,
		"pass_distance": context.get("pass_distance_feet"),
		"pass_lane_quality": target_detail.get("lane_clearance_feet"),
		"pass_target_zone": context.get("receiver_zone_at_release"),
		"pass_target_score": score,
		"pass_target_rank": rank,
		"pass_candidate_count": scores.size() if not selection.is_empty() else null,
		"receiver_position_at_pass_release": context.get("receiver_release_position"),
		"receiver_position_at_catch": catch_position,
		"receiver_target_at_pass_release": context.get("receiver_target_at_release"),
		"receiver_action_at_pass_release": context.get("receiver_action_at_release"),
		"receiver_zone_at_pass_release": context.get("receiver_zone_at_release"),
		"receiver_zone_at_catch": context.get("catch_zone"),
		"receiver_x_at_catch": catch_position[0] if catch_position.size() == 2 else null,
		"receiver_y_at_catch": catch_position[1] if catch_position.size() == 2 else null,
		"shot_value_from_catch_position": context.get("catch_shot_value"),
		"nearest_defender_at_release_id": context.get("release_defender_id"),
		"nearest_defender_at_release_distance_ft": release_gap if release_gap >= 0.0 else null,
		"nearest_defender_at_release_x": release_defender[0] if release_defender.size() == 2 else null,
		"nearest_defender_at_release_y": release_defender[1] if release_defender.size() == 2 else null,
		"nearest_defender_at_catch_id": context.get("catch_defender_id"),
		"nearest_defender_at_catch_distance_ft": catch_gap if catch_gap >= 0.0 else null,
		"nearest_defender_at_catch_x": catch_defender[0] if catch_defender.size() == 2 else null,
		"nearest_defender_at_catch_y": catch_defender[1] if catch_defender.size() == 2 else null,
		"pass_purpose": event.detail,
		"immediate_creation_source": event.creation_source,
		"possession_action_number": event.action_number,
		"primary_action": event.primary_action,
		"parent_side_catch_record_id": side_catches[parent].record_id if parent >= 0 else null,
		"parent_pass_id": side_catches[parent].pass_id if parent >= 0 else null,
		"side_catch_chain_depth": int(side_catches[parent].side_catch_chain_depth) + 1 if parent >= 0 else 1,
		"decision_tick": null,
		"decision_latency_ticks": null,
		"decision_latency_seconds": null,
		"selected_decision": null,
		"decision_context": null,
		"nearest_defender_at_decision_id": null,
		"nearest_defender_at_decision_distance_ft": null,
		"contest_bucket_at_decision": null,
		"advantage_level": null,
		"advantage_score": null,
		"shot_desirability": null,
		"shoot_utility": null,
		"drive_utility": null,
		"pass_utility": null,
		"reset_utility": null,
		"decision_utilities": null,
		"winning_utility": null,
		"second_best_utility": null,
		"decision_margin": null,
		"shot_rejection_reason": "UNKNOWN",
		"catch_result": null,
		"shot_id": null,
		"shot_outcome": null,
		"made": null,
		"drive_result": null,
		"resulting_pass_purpose": null,
		"resulting_receiver_id": null,
		"next_action_family": null,
		"next_action_number": null,
		"action_1_record_id": action_one[int(_first_by_possession[String(event.possession_id)])].record_id \
			if _first_by_possession.has(String(event.possession_id)) else null,
		"defender_distance_change_during_pass": catch_gap - release_gap \
			if release_gap >= 0.0 and catch_gap >= 0.0 else null,
		"contest_bucket_at_release": _contest_bucket(release_gap),
		"contest_bucket_at_catch": _contest_bucket(catch_gap),
		"defense_recovered_during_flight": context.get("closeout") in ["closing_hard", "recovering"] \
			if context.get("closeout") not in ["unknown", "defender_changed"] else null,
	}, true)
	var release: Array = context.get("receiver_release_position", [])
	if release.size() == 2 and catch_position.size() == 2:
		record["receiver_distance_moved_during_pass"] = Vector2(
			(float(catch_position[0]) - float(release[0])) * 94.0,
			(float(catch_position[1]) - float(release[1])) * 50.0
		).length()
	else:
		record["receiver_distance_moved_during_pass"] = null
	record["three_point_fallback_value"] = context.get("three_point_rating") \
		if context.get("three_point_rating_source") == "FALLBACK" else null
	side_catches.append(record)
	_latest_catch_by_player[actor] = index
	_active_side_index = index
	_possession_side_indices.append(index)


func _record_decision(event: Dictionary, context: Dictionary) -> void:
	var possession = String(event.possession_id)
	if _first_by_possession.has(possession) and int(event.action_number) == 1:
		var first: Dictionary = action_one[int(_first_by_possession[possession])]
		if first.decision == null:
			first["decision"] = event.detail
	var index = _active_side_index
	if index < 0:
		return
	var record: Dictionary = side_catches[index]
	if String(record.receiver_id) != String(event.actor_id):
		return
	if String(context.get("pass_id", "")) != String(record.pass_id):
		return
	if record.decision_tick != null:
		return
	record["decision_tick"] = event.tick
	record["selected_decision"] = event.detail
	record["decision_context"] = context.duplicate(true)
	record["nearest_defender_at_decision_id"] = context.get("defender_id")
	record["nearest_defender_at_decision_distance_ft"] = context.get("defender_distance_feet")
	record["contest_bucket_at_decision"] = context.get("contest_bucket")
	var advantage: Dictionary = context.get("advantage", {})
	record["advantage_level"] = advantage.get("level")
	record["advantage_score"] = advantage.get("score")
	record["shot_desirability"] = context.get("shot_desirability")
	record["decision_latency_ticks"] = int(event.tick) - int(record.catch_tick)
	record["decision_latency_seconds"] = float(record.decision_latency_ticks) / 60.0
	record["defender_distance_change_to_decision"] = (
		float(context.defender_distance_feet) - float(record.release_defender_distance_feet)
		if float(context.get("defender_distance_feet", -1.0)) >= 0.0 \
		and float(record.release_defender_distance_feet) >= 0.0 else null
	)
	var scores: Dictionary = context.get("utilities", {})
	record["decision_utilities"] = scores.duplicate(true)
	record["shoot_utility"] = scores.get("SHOOT_DECISION_REQUESTED")
	record["drive_utility"] = scores.get("DRIVE")
	record["pass_utility"] = scores.get("KICK_OUT")
	record["reset_utility"] = scores.get("RESET")
	var selected = String(event.detail)
	if scores.has(selected):
		var selected_score = float(scores[selected])
		var second = null
		for key in scores:
			if String(key) != selected and (second == null or float(scores[key]) > float(second)):
				second = float(scores[key])
		record["winning_utility"] = selected_score
		record["second_best_utility"] = second
		record["decision_margin"] = selected_score - float(second) if second != null else null
		if selected in ["SHOOT_DECISION_REQUESTED", "PULL_UP"]:
			record["shot_rejection_reason"] = "SHOOT_SELECTED"
		elif scores.has("SHOOT_DECISION_REQUESTED") and selected_score > float(scores.SHOOT_DECISION_REQUESTED):
			if selected == "DRIVE":
				record["shot_rejection_reason"] = "DRIVE_HIGHER_UTILITY"
			elif selected in ["KICK_OUT", "PASS_ROLLER"]:
				record["shot_rejection_reason"] = "PASS_HIGHER_UTILITY"
			elif selected == "RESET":
				record["shot_rejection_reason"] = "RESET_HIGHER_UTILITY"
	if selected == "DRIVE":
		record["catch_result"] = "DRIVE_STARTED"
	elif selected == "RESET":
		record["catch_result"] = "RESET_STARTED"
		record["reset_tick"] = event.tick


func _record_resulting_pass(event: Dictionary, context: Dictionary) -> void:
	var index = _active_side_index
	if index < 0:
		return
	var record: Dictionary = side_catches[index]
	if String(record.receiver_id) != String(context.get("source_id", "")):
		return
	if record.catch_result == "DRIVE_STARTED":
		record["drive_result"] = "KICK_OUT" if event.detail in ["EXTRA_PASS", "DRIVE_AND_KICK", "DECISION_PASS"] else "PASS"
	else:
		record["catch_result"] = "EXTRA_PASS_RELEASED" if event.detail == "EXTRA_PASS" else "PASS_RELEASED"
	record["resulting_pass_purpose"] = event.detail
	record["resulting_pass_id"] = context.get("pass_id")
	record["resulting_receiver_id"] = context.get("receiver_id")
	record["resulting_receiver_zone"] = context.get("receiver_zone_at_release")
	record["is_extra_pass"] = event.detail == "EXTRA_PASS"
	record["resulting_pass_outcome"] = "IN_FLIGHT"
	record["selected_target_id"] = context.get("receiver_id")
	record["selected_target_zone"] = context.get("receiver_zone_at_release")
	var selection: Dictionary = context.get("target_selection", {})
	record["selected_target_score"] = selection.get("scores", {}).get(String(context.get("receiver_id", "")))


func _record_shot(event: Dictionary, context: Dictionary) -> void:
	var index = _active_side_index
	if index < 0:
		return
	var record: Dictionary = side_catches[index]
	if String(record.receiver_id) != String(event.actor_id):
		return
	if record.catch_result == "DRIVE_STARTED":
		record["drive_result"] = "RIM_SHOT" if context.get("shot_zone") == "rim" else "PULL_UP"
	else:
		record["catch_result"] = "SHOT_ATTEMPT"
	record["shot_id"] = context.get("shot_id")
	record["shot_creation_source"] = context.get("proposal_creation_source")
	record["shot_zone"] = context.get("shot_zone")
	record["shot_value"] = context.get("shot_value")
	record["shot_contest"] = context.get("shot_contest")
	_shot_records[String(context.get("shot_id", ""))] = index


func _mark_actor_result(actor: String, result: String, event: Dictionary) -> void:
	var index = _active_side_index
	if index >= 0 and String(side_catches[index].receiver_id) == actor:
		var record: Dictionary = side_catches[index]
		if record.catch_result == "DRIVE_STARTED":
			record["drive_result"] = "RESET" if result == "RESET_STARTED" else result
		else:
			record["catch_result"] = result
		if result == "RESET_STARTED":
			record["reset_tick"] = event.tick


func _mark_live_result(result: String, event: Dictionary) -> void:
	var index = _active_side_index if _active_side_index >= 0 else _pending_parent_index
	if index < 0:
		return
	var record: Dictionary = side_catches[index]
	if index == _pending_parent_index and result in ["STEAL", "PASS_TURNOVER"]:
		record["resulting_pass_outcome"] = "TURNOVER"
	if record.catch_result == null:
		record["catch_result"] = "TURNOVER" if result in ["STEAL", "PASS_TURNOVER"] else result
	elif record.catch_result == "DRIVE_STARTED" and record.drive_result == null:
		record["drive_result"] = "TURNOVER" if result in ["STEAL", "PASS_TURNOVER"] else result


func snapshot() -> Dictionary:
	var by_advantage := {}
	for level in ["NONE", "SMALL", "GOOD", "GREAT", "UNAVAILABLE"]:
		by_advantage[level] = {"count": 0, "continued_to_action_2": 0, "first_action_shots": 0}
	for first in action_one:
		var advantage: Dictionary = first.action_1_advantage if first.action_1_advantage != null else {}
		var level = String(advantage.get("level", "UNAVAILABLE"))
		if by_advantage.has(level):
			by_advantage[level].count += 1
			if first.continued_to_action_2:
				by_advantage[level].continued_to_action_2 += 1
			if first.shot_during_action_1:
				by_advantage[level].first_action_shots += 1
	for level in by_advantage:
		var bucket: Dictionary = by_advantage[level]
		bucket["continuation_rate"] = float(bucket.continued_to_action_2) / bucket.count \
			if bucket.count > 0 else null
		bucket["first_action_shot_rate"] = float(bucket.first_action_shots) / bucket.count \
			if bucket.count > 0 else null
	return {
		"schema_version": VERSION,
		"side_catches": side_catches.duplicate(true),
		"action_one": action_one.duplicate(true),
		"action_one_by_advantage": by_advantage,
		"side_catch_summary": _side_summary(),
	}


func _side_summary() -> Dictionary:
	var buckets := {"zone": {}, "decision": {}, "contest": {}, "rating_band": {},
		"source": {}, "player": {}, "fallback_rating": {}, "open_strong": {}, "open_weak": {}, "closeout": {}}
	var distances := {}
	var utilities := {}
	for record in side_catches:
		var zone = String(record.catch_zone)
		var context: Dictionary = record.get("decision_context", {}) if record.get("decision_context") != null else {}
		var decision = String(record.get("selected_decision", "UNAVAILABLE")) \
			if record.get("selected_decision") != null else "UNAVAILABLE"
		var contest = String(context.get("contest_bucket", "unknown"))
		var rating = float(record.three_point_rating)
		var band = "strong_72_plus" if rating >= 72.0 else ("weak_below_60" if rating < 60.0 else "middle_60_71")
		var source = String(record.immediate_creation_source)
		for pair in [["zone", zone], ["decision", decision], ["contest", contest], \
		["rating_band", band], ["source", source], ["player", String(record.receiver_id)]]:
			var group: Dictionary = buckets[pair[0]]
			var key = String(pair[1])
			if not group.has(key):
				group[key] = {"count": 0, "decisions": {}, "shot_attempts": 0, "ratings": {}, "distance_sum": 0.0, "distance_count": 0}
			_add_summary_record(group[key], record, decision)
		if contest == "open" and band == "strong_72_plus":
			_add_summary_record(buckets.open_strong, record, decision)
		if contest == "open" and band == "weak_below_60":
			_add_summary_record(buckets.open_weak, record, decision)
		if record.three_point_rating_source == "FALLBACK":
			_add_summary_record(buckets.fallback_rating, record, decision)
			if not buckets.fallback_rating.has("player_ids"):
				buckets.fallback_rating["player_ids"] = []
			if record.receiver_id not in buckets.fallback_rating.player_ids:
				buckets.fallback_rating.player_ids.append(record.receiver_id)
		if record.get("defense_recovered_during_flight") == true:
			_add_summary_record(buckets.closeout, record, decision)
		if not distances.has(zone):
			distances[zone] = {"release": [], "catch": [], "decision": [], "change_during_pass": [],
				"change_to_decision": [], "decision_latency_ticks": []}
		var values: Dictionary = distances[zone]
		for pair in [
			["release", record.get("release_defender_distance_feet")],
			["catch", record.get("catch_defender_distance_feet")],
			["decision", context.get("defender_distance_feet")],
			["change_during_pass", record.get("defender_distance_change_during_pass")],
			["change_to_decision", record.get("defender_distance_change_to_decision")],
			["decision_latency_ticks", record.get("decision_latency_ticks")],
		]:
			if pair[1] != null and (pair[0] not in ["release", "catch", "decision"] or float(pair[1]) >= 0.0):
				values[pair[0]].append(float(pair[1]))
		var utility_key = "%s|%s|%s" % [zone, contest, band]
		if not utilities.has(utility_key):
			utilities[utility_key] = {}
		var scores: Dictionary = context.get("utilities", {})
		for name in scores:
			if not utilities[utility_key].has(name):
				utilities[utility_key][name] = []
			utilities[utility_key][name].append(float(scores[name]))
	for zone in distances:
		for key in distances[zone]:
			distances[zone][key] = _distribution(distances[zone][key])
	for key in utilities:
		for name in utilities[key]:
			utilities[key][name] = _distribution(utilities[key][name])
	buckets["distance_distributions_by_zone"] = distances
	buckets["utility_distributions_by_zone_contest_rating"] = utilities
	buckets["rating_band_definition"] = "weak < 60; strong >= 72; remaining middle"
	return buckets


func _add_summary_record(bucket: Dictionary, record: Dictionary, decision: String) -> void:
	bucket["count"] = int(bucket.get("count", 0)) + 1
	if not bucket.has("decisions"):
		bucket["decisions"] = {}
	bucket.decisions[decision] = int(bucket.decisions.get(decision, 0)) + 1
	var outcome: Dictionary = record.get("shot_outcome", {}) if record.get("shot_outcome") != null else {}
	bucket["shot_attempts"] = int(bucket.get("shot_attempts", 0)) + (
		1 if outcome.get("kind") in ["shot", "and_one"] and int(record.get("shot_value", 0)) == 3 else 0
	)
	if not bucket.has("ratings"):
		bucket["ratings"] = {}
	var rating_key = "%s:%s" % [record.three_point_rating, record.three_point_rating_source]
	bucket.ratings[rating_key] = int(bucket.ratings.get(rating_key, 0)) + 1
	var gap = float(record.get("catch_defender_distance_feet", -1.0))
	if gap >= 0.0:
		bucket["distance_sum"] = float(bucket.get("distance_sum", 0.0)) + gap
		bucket["distance_count"] = int(bucket.get("distance_count", 0)) + 1
		bucket["mean_catch_defender_distance"] = bucket.distance_sum / bucket.distance_count


func _distribution(values: Array) -> Dictionary:
	if values.is_empty():
		return {"count": 0, "mean": null, "median": null, "p25": null, "p75": null, "max": null}
	values.sort()
	var total := 0.0
	for value in values:
		total += float(value)
	return {
		"count": values.size(), "mean": total / values.size(),
		"median": _quantile(values, 0.5), "p25": _quantile(values, 0.25),
		"p75": _quantile(values, 0.75), "max": values.back(),
	}


func _quantile(values: Array, fraction: float) -> float:
	var offset = fraction * float(values.size() - 1)
	var lower = int(floor(offset))
	var upper = int(ceil(offset))
	return lerpf(float(values[lower]), float(values[upper]), offset - lower)


func _contest_bucket(gap: float) -> String:
	if gap < 0.0:
		return "unknown"
	var contest = clampf((8.0 - gap) / 8.0, 0.0, 1.0)
	if contest >= 0.75:
		return "heavy_contest"
	if contest >= 0.5:
		return "contested"
	if contest >= 0.25:
		return "light_contest"
	return "open"


func _pass_key(event: Dictionary, context: Dictionary) -> String:
	return "%s|%s|%s" % [event.get("game_seed"), event.get("possession_id"), context.get("pass_id")]
