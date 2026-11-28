class_name SimulationPlayerSelector
extends RefCounted

var repository = null


func set_repository(repo) -> void:
	repository = repo


func profile_for_entry(entry) -> Dictionary:
	var stint = entry.stint
	if stint == null and repository != null:
		stint = repository.get_stint_by_key(entry.stint_key)
	var rating = repository.get_rating(entry.stint_key) if repository != null else null
	var attributes = repository.get_attributes(entry.stint_key) if repository != null else null
	var stats = {
		"points": stint.points_per_game if stint != null else 0.0,
		"rebounds": stint.rebounds_per_game if stint != null else 0.0,
		"assists": stint.assists_per_game if stint != null else 0.0,
		"steals": stint.steals_per_game if stint != null else 0.0,
		"blocks": stint.blocks_per_game if stint != null else 0.0,
		"minutes": stint.minutes_per_game if stint != null else 20.0,
		"games": stint.games if stint != null else 82,
	}
	var overall = rating.overall if rating != null and rating.available else mini(80, roundi(68.0 + float(stats.points) * 0.7))
	var values: Dictionary = attributes.values if attributes != null else {}
	var slot = _slot_for_entry(entry)
	var three = _attribute(values, "shot-3pt", _position_fallback(slot, overall, 78.0, 78.0, 74.0, 66.0, 58.0))
	var mid = _attribute(values, "mid-range-shot", 68.0 + (overall - 76.0) * 0.6)
	var close = _attribute(values, "close-shot", 70.0 + (overall - 76.0) * 0.6)
	var layup = _attribute(values, "layup", 72.0 + (overall - 76.0) * 0.6)
	var dunk = maxf(
		_attribute(values, "driving-dunk", 60.0),
		_attribute(values, "standing-dunk", 55.0)
	)
	var pass_accuracy = _attribute(values, "pass-accuracy", 70.0)
	var pass_vision = _attribute(values, "pass-vision", 70.0)
	return {
		"id": entry.player_id,
		"name": entry.player_name,
		"slot": slot,
		"overall": overall,
		"stats": stats,
		"attributes": values.duplicate(true),
		"three": three,
		"mid": mid,
		"close": close,
		"layup": layup,
		"dunk": dunk,
		"free_throw": _attribute(values, "free-throw", 74.0),
		"ball_handle": _attribute(values, "ball-handle", 70.0),
		"pass": (pass_accuracy + pass_vision) / 2.0,
		"perimeter_defense": _attribute(values, "perimeter-defense", 70.0),
		"interior_defense": _attribute(values, "interior-defense", 68.0),
		"steal": _attribute(values, "steal", 68.0),
		"block": _attribute(values, "block", 60.0),
		"offensive_rebound": _attribute(values, "offensive-rebound", 62.0),
		"defensive_rebound": _attribute(values, "defensive-rebound", 68.0),
		"draw_foul": _attribute(values, "draw-foul", 65.0),
	}


func profiles_for_roster(roster) -> Dictionary:
	var result: Dictionary = {}
	if roster == null:
		return result
	for entry in roster.entries:
		if entry != null and not entry.player_id.is_empty():
			result[entry.player_id] = profile_for_entry(entry)
	return result


func select_weighted(profiles: Array[Dictionary], weights: Array[float], random) -> Dictionary:
	if profiles.is_empty():
		return {}
	var selected = random.weighted_index(weights)
	return profiles[selected]


func select_by_slot(profiles: Array[Dictionary], slot: String) -> Dictionary:
	for profile in profiles:
		if String(profile.get("slot", "")) == slot:
			return profile
	return profiles[0] if not profiles.is_empty() else {}


func best_player(profiles: Array[Dictionary], key: String, excluded_id: String = "") -> Dictionary:
	var best: Dictionary = {}
	for profile in profiles:
		if String(profile.id) == excluded_id:
			continue
		if best.is_empty() or float(profile.get(key, 0.0)) > float(best.get(key, 0.0)):
			best = profile
	return best


func _slot_for_entry(entry) -> String:
	var slots = ["PG", "SG", "SF", "PF", "C"]
	if entry.assigned_slot in slots:
		return entry.assigned_slot
	if entry.eligible_slots.size() > 0:
		for slot in slots:
			if slot in entry.eligible_slots:
				return slot
	return "SF"


func _attribute(values: Dictionary, key: String, fallback: float) -> float:
	var value = values.get(key, null)
	if value == null:
		return fallback
	if value is int or value is float:
		return float(value)
	if value is String and value.is_valid_float():
		return float(value)
	return fallback


func _position_fallback(slot: String, overall: int, pg: float, sg: float, sf: float, pf: float, center: float) -> float:
	var base = pg
	match slot:
		"SG":
			base = sg
		"SF":
			base = sf
		"PF":
			base = pf
		"C":
			base = center
	return base + (overall - 76.0) * 0.5
