extends Node

const STYLES = ["PNR", "HORNS", "MOTION", "POST", "SHOOTERS", "BALANCED"]
const COVERAGES = ["drop", "switch", "hedge", "ice"]
const SCHEMES = ["man", "zone23", "switch"]
const AC_TAGS = ["STUNT", "TAG", "XOUT", "SHRINK"]
const EXOTIC_ADJUSTMENTS = ["BLITZ", "DROP_DEEP", "TOP_LOCK", "SWITCH_ALL", "ZONE_131", "BOX_AND_1"]

var repo = null


func set_repository(repo_node) -> void:
	repo = repo_node


func _ensure_repository() -> bool:
	if repo == null:
		repo = get_node_or_null("/root/BasketballDataRepository")
	return repo != null


func hash_team_code(team_code: String, salt: String = "") -> int:
	var s = team_code + "|" + salt
	var h = 0
	for c in s:
		h = ((h * 31) + c.unicode_at(0)) & 0xffffffff
	return h


func initialize_team_coaching(team_code: String, pfa_team_code: String = "") -> CoachingState:
	var state = CoachingStateScript.new()
	var identity_code = pfa_team_code if not pfa_team_code.is_empty() else team_code
	var style = STYLES[hash_team_code(identity_code) % STYLES.size()]
	var coverage = COVERAGES[hash_team_code(identity_code) % COVERAGES.size()]
	var scheme = SCHEMES[hash_team_code(identity_code, "D") % SCHEMES.size()]
	var ac_tag = AC_TAGS[hash_team_code(identity_code, "AC") % AC_TAGS.size()]
	var offense = "balanced"
	var pace = "normal"
	if style == "POST":
		offense = "paint"
		pace = "slow"
	elif style == "SHOOTERS":
		offense = "bombs"
	elif style == "MOTION":
		pace = "fast"
	var menu: Dictionary = {}
	match style:
		"PNR":
			menu = {"style": "PNR", "primaries": ["H_PNR", "SIDE_PNR", "SPAIN"], "counters": ["SLIP", "POP"]}
		"HORNS":
			menu = {"style": "HORNS", "primaries": ["HORNS", "HIGH_LOW", "FLOPPY"], "counters": ["BACKDOOR", "POP"]}
		"MOTION":
			menu = {"style": "MOTION", "primaries": ["SWING", "HANDOFF", "DELAY"], "counters": ["BACKDOOR", "CUT45"]}
		"POST":
			menu = {"style": "POST", "primaries": ["POST_ENTRY", "WEDGE", "SEAL"], "counters": ["INSIDE_OUT", "CUT45"]}
		"SHOOTERS":
			menu = {"style": "SHOOTERS", "primaries": ["FLOPPY", "PINDOWN", "HAMMER"], "counters": ["DRIFT", "CORNER_RELOC"]}
		_:
			menu = {"style": "BALANCED", "primaries": ["H_PNR", "SWING", "POST_ENTRY"], "counters": ["KICK", "EXTRA"]}
	state.set_persistent_identity(
		team_code,
		pfa_team_code,
		style,
		menu,
		ac_tag,
		offense,
		pace,
		coverage,
		scheme
	)
	return state


const CoachingStateScript = preload("res://coaching/models/coaching_state.gd")
const CoachingValidationScript = preload("res://coaching/models/coaching_validation.gd")


func roster_entry_ids(roster) -> Array[String]:
	var ids: Array[String] = []
	if roster == null:
		return ids
	for entry in roster.entries:
		if not entry.player_id in ids:
			ids.append(entry.player_id)
	return ids


func active_roster_entry_ids(roster) -> Array[String]:
	var ids: Array[String] = []
	if roster == null:
		return ids
	for entry in roster.entries:
		if entry.is_starter and not entry.player_id in ids:
			ids.append(entry.player_id)
		elif not entry.is_starter and entry.assigned_slot.begins_with("B"):
			continue
	return ids


func validate_featured_player(state: CoachingState, roster) -> bool:
	if state.featured_player_id.is_empty():
		return true
	return state.featured_player_id in roster_entry_ids(roster)


func validate_defensive_focus(state: CoachingState, opponent_roster) -> bool:
	if state.defensive_focus_player_id.is_empty():
		return true
	return state.defensive_focus_player_id in roster_entry_ids(opponent_roster)


func set_featured_player(state: CoachingState, roster, player_id: String) -> CoachingValidation:
	var result = CoachingValidationScript.new()
	if not player_id.is_empty() and not player_id in roster_entry_ids(roster):
		result.add_issue("Featured player is not a member of this roster: " + player_id)
		return result
	state.set_featured_player(player_id)
	return result


func set_defensive_focus(state: CoachingState, opponent_roster, player_id: String) -> CoachingValidation:
	var result = CoachingValidationScript.new()
	if not player_id.is_empty() and not player_id in roster_entry_ids(opponent_roster):
		result.add_issue("Defensive focus player is not a member of the opponent roster: " + player_id)
		return result
	state.set_defensive_focus(player_id)
	return result


func set_offense(state: CoachingState, value: String) -> CoachingValidation:
	var result = CoachingValidationScript.new()
	if not state.set_offense(value):
		result.add_issue("Invalid offensive philosophy: " + value)
	return result


func set_defense(state: CoachingState, value: String) -> CoachingValidation:
	var result = CoachingValidationScript.new()
	if not state.set_defense(value):
		result.add_issue("Invalid defensive value: " + value)
	return result


func set_pace(state: CoachingState, value: String) -> CoachingValidation:
	var result = CoachingValidationScript.new()
	if not state.set_pace(value):
		result.add_issue("Invalid pace: " + value)
	return result


func set_crash_glass(state: CoachingState, value: bool) -> void:
	state.set_crash_glass(value)


func set_value_ball(state: CoachingState, value: bool) -> void:
	state.set_value_ball(value)


func request_timeout(state: CoachingState) -> void:
	state.request_timeout()


func clear_timeout_request(state: CoachingState) -> void:
	state.clear_timeout_request()


func set_preferred_rotation(state: CoachingState, roster) -> void:
	state.preferred_starter_ids.clear()
	state.preferred_bench_ids.clear()
	if roster == null:
		return
	for entry in roster.entries:
		if entry.is_starter:
			state.preferred_starter_ids.append(entry.player_id)
		else:
			state.preferred_bench_ids.append(entry.player_id)


func apply_cpu_coaching(context: CoachingContext) -> CoachingValidation:
	var result = CoachingValidationScript.new()
	var state = context.own_state
	if state == null:
		result.add_issue("CPU coaching context has no own CoachingState.")
		return result

	if context.previous_evaluation_count > 0:
		var delta = context.opponent_fga - context.previous_evaluation_count
		if delta < 8:
			return result

	var three_rate = context.three_point_rate()
	var interior_rate = context.interior_attempt_rate()
	if context.opponent_fga >= 6 and three_rate > 0.38:
		state.set_defense("perim")
	elif context.opponent_fga >= 6 and interior_rate > 0.45:
		state.set_defense("prop")
	else:
		state.set_defense("balanced")

	var top_usage = _top_usage(context.opponent_usage)
	if top_usage.player_id != "" and top_usage.fga >= 5:
		var usage_total = _usage_total(context.opponent_usage)
		if usage_total > 0 and float(top_usage.fga) / float(usage_total) > 0.30:
			state.set_defensive_focus(top_usage.player_id)
		else:
			state.set_defensive_focus("")
	else:
		state.set_defensive_focus("")

	if context.opponent_fga >= 6:
		state.set_exotic_adjustment(_pick_exotic(context))
	else:
		state.clear_exotic_adjustment()

	var base_offense = state.head_coach_menu.get("offPhil", state.offensive_philosophy)
	if context.own_fga - context.previous_evaluation_count >= 8 or context.previous_evaluation_count == 0:
		if context.own_fga >= 6:
			var own_three = context.own_three_point_rate()
			var own_interior = context.own_interior_attempt_rate()
			if own_three > 0.38:
				state.set_offense("bombs")
			elif own_interior > 0.45:
				state.set_offense("paint")
			else:
				state.set_offense(base_offense)
			var own_top = _top_usage(context.own_usage)
			var own_total = _usage_total(context.own_usage)
			if own_top.player_id != "" and own_top.fga >= 5 and own_total > 0 and float(own_top.fga) / float(own_total) > 0.30:
				state.set_featured_player(own_top.player_id)
			else:
				state.set_featured_player("")
		else:
			state.set_offense(base_offense)
			state.set_featured_player("")
	return result


func _top_usage(usage: Dictionary) -> Dictionary:
	var top_id = ""
	var top_fga = -1
	for player_id in usage.keys():
		var fga = int(usage[player_id])
		if fga > top_fga:
			top_id = String(player_id)
			top_fga = fga
	return {"player_id": top_id, "fga": maxi(0, top_fga)}


func _usage_total(usage: Dictionary) -> int:
	var total = 0
	for player_id in usage.keys():
		total += int(usage[player_id])
	return total


func _pick_exotic(context: CoachingContext) -> String:
	var ev = context.evaluation_event_count
	if context.own_state.defensive_focus_player_id != "" and (ev % 12) < 4:
		return "BOX_AND_1"
	if context.three_point_rate() > 0.38:
		return "TOP_LOCK"
	if context.interior_attempt_rate() > 0.45:
		return "DROP_DEEP"
	var margin = context.score_margin()
	var clutch = context.game_clock <= 100.0 and abs(margin) <= 8
	if clutch:
		return "BLITZ" if margin < 0 else "DROP_DEEP"
	return EXOTIC_ADJUSTMENTS[floori(ev / 10.0) % EXOTIC_ADJUSTMENTS.size()]
