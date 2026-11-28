extends Node

const AdapterScript = preload("res://game/presentation/visualization_adapter.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const PlannerScript = preload("res://game/presentation/choreography_planner.gd")

const CREATION_FAMILIES := ["pnr", "post", "screen", "drive", "iso"]
const SCHEMES := ["man", "zone23", "switch"]
const COVERAGES := ["drop", "switch", "hedge", "ice"]
const OFFENSE_STYLES := ["balanced", "bombs", "paint"]

var log_file: FileAccess


func _ready() -> void:
	log_file = FileAccess.open("user://phase6b_validation.log", FileAccess.WRITE)
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_finish(false, "BasketballDataRepository is unavailable.")
		return
	var generated = FactoryScript.generate_game(repository)
	if generated.has("error"):
		_finish(false, String(generated.error))
		return

	var result = generated.result
	var simulation = generated.simulation
	var inputs: Dictionary = generated.inputs
	var metadata = FactoryScript.build_player_metadata(repository, inputs)
	var coaching_by_team = FactoryScript.build_coaching_by_team(inputs)
	var initial_chunk: Dictionary = result.event_chunks[0]
	var source_result = JSON.stringify(result.to_dictionary())
	var source_chunks = JSON.stringify(result.event_chunks)
	var rng_draws = simulation.random.draw_count

	var adapter = AdapterScript.new()
	adapter.configure(initial_chunk.state_before, metadata, coaching_by_team)
	var commands_by_chunk = adapter.translate_stream(result.event_chunks)
	var translated = _validate_stream(result.event_chunks, commands_by_chunk, adapter.unsupported_events)
	var controlled = _validate_controlled_scenarios(
		initial_chunk.state_before, metadata, result.event_chunks
	)
	var unchanged = source_result == JSON.stringify(result.to_dictionary()) \
		and source_chunks == JSON.stringify(result.event_chunks) \
		and rng_draws == simulation.random.draw_count
	var baseline = _validate_baseline(result)

	_log("phase6b_stream_translation=" + str(translated))
	_log("phase6b_controlled_scenarios=" + str(controlled))
	_log("phase6b_simulation_non_interference=" + str(unchanged))
	_log("phase6b_phase5_baseline=" + str(baseline))
	_log("phase6b_event_count=" + str(result.gameplay_events.size()))
	_log("phase6b_chunk_count=" + str(result.event_chunks.size()))
	_log("phase6b_rng_draws=" + str(simulation.random.draw_count))
	_finish(translated and controlled and unchanged and baseline, "Phase 6B validation complete.")


func _validate_stream(chunks: Array, commands_by_chunk: Array, unsupported: Array) -> bool:
	if not unsupported.is_empty() or chunks.size() != commands_by_chunk.size():
		return false
	for index in range(chunks.size()):
		var commands: Array = commands_by_chunk[index]
		if commands.is_empty() or String(commands.back().get("kind", "")) != "RECONCILE":
			return false
		var translated: Dictionary = {}
		for command in commands:
			if int(command.get("chunk_sequence", -1)) != index:
				return false
			if String(command.get("kind", "")) == "SET_FORMATION" \
			and bool(command.get("presentation_only", false)):
				var targets: Array = command.get("metadata", {}).get("targets", [])
				for target in targets:
					if not _valid_point(target.get("position", {})):
						return false
			if String(command.get("kind", "")) != "RECONCILE":
				translated[String(command.get("event_id", ""))] = true
		for event in chunks[index].get("events", []):
			if not translated.has(String(event.get("event_id", ""))):
				return false
	return true


func _validate_controlled_scenarios(
	snapshot: Dictionary,
	metadata: Dictionary,
	chunks: Array
) -> bool:
	var active: Dictionary = snapshot.get("active_player_ids", {})
	var teams: Array = snapshot.get("team_codes", [])
	if teams.size() != 2:
		return false
	var offense_team = String(teams[0])
	var defense_team = String(teams[1])
	var offense_ids: Array = active.get(offense_team, [])
	var defense_ids: Array = active.get(defense_team, [])
	if offense_ids.size() != 5 or defense_ids.size() != 5:
		return false

	var sample_event: Dictionary = {}
	for chunk in chunks:
		for event in chunk.get("events", []):
			if String(event.get("kind", "")) in ["shot_made", "shot_missed"]:
				sample_event = event.duplicate(true)
				break
		if not sample_event.is_empty():
			break
	if sample_event.is_empty():
		return false
	var shooter_id = String(offense_ids[0])
	var assister_id = String(offense_ids[1])
	var shot_point = CourtSpaceScript.shot_position("three", 19, true)
	var total = 0
	for family_index in range(CREATION_FAMILIES.size()):
		for scheme_index in range(SCHEMES.size()):
			for coverage_index in range(COVERAGES.size()):
				var offense_coach = {
					"offensive_philosophy": OFFENSE_STYLES[
						posmod(family_index + scheme_index, OFFENSE_STYLES.size())
					],
					"featured_player_id": shooter_id,
				}
				var defense_coach = {
					"defensive_scheme": SCHEMES[scheme_index],
					"coverage": COVERAGES[coverage_index],
					"defensive_emphasis": "prop" if coverage_index % 2 == 0 else "perim",
					"defensive_focus_player_id": shooter_id,
					"exotic_adjustment": "DROP_DEEP" if coverage_index == 2 else "",
				}
				var scenario_event = sample_event.duplicate(true)
				scenario_event["team_code"] = offense_team
				scenario_event["player_id"] = shooter_id
				scenario_event["secondary_player_id"] = assister_id
				scenario_event["sequence"] = total
				var event_metadata: Dictionary = scenario_event.get("metadata", {}).duplicate(true)
				event_metadata["creation_family"] = CREATION_FAMILIES[family_index]
				event_metadata["shot_family"] = "three" if total % 2 == 0 else "rim"
				scenario_event["metadata"] = event_metadata

				var coaches = {offense_team: offense_coach, defense_team: defense_coach}
				var planner = PlannerScript.new()
				planner.configure(active, metadata, coaches)
				var first = planner.plan_shot(scenario_event, offense_team, true, shot_point)
				var repeated = planner.plan_shot(scenario_event, offense_team, true, shot_point)
				if JSON.stringify(first) != JSON.stringify(repeated) \
				or not _validate_phases(first, active, offense_team, defense_team, shooter_id, shot_point):
					return false
				var transition = planner.plan_transition(defense_team, false, String(defense_ids[0]))
				if transition.size() != 2 \
				or String(transition[0].get("phase", "")) != "transition_run" \
				or String(transition[1].get("phase", "")) != "transition_arrival" \
				or not _validate_phases(transition, active, defense_team, offense_team, ""):
					return false
				total += 1
	return total == CREATION_FAMILIES.size() * SCHEMES.size() * COVERAGES.size()


func _validate_phases(
	phases: Array[Dictionary],
	active: Dictionary,
	offense_team: String,
	defense_team: String,
	shooter_id: String,
	expected_shot_position: Vector2 = Vector2(-1.0, -1.0)
) -> bool:
	if phases.is_empty():
		return false
	var expected: Dictionary = {}
	for player_id in active.get(offense_team, []):
		expected[String(player_id)] = true
	for player_id in active.get(defense_team, []):
		expected[String(player_id)] = true
	for phase_index in range(phases.size()):
		var phase: Dictionary = phases[phase_index]
		var seen: Dictionary = {}
		var targets: Array = phase.get("targets", [])
		if targets.size() != expected.size():
			return false
		for target in targets:
			var player_id = String(target.get("player_id", ""))
			if not expected.has(player_id) or seen.has(player_id) \
			or not _valid_point(target.get("position", {})):
				return false
			seen[player_id] = true
			if phase_index == phases.size() - 1 \
			and player_id == shooter_id and expected_shot_position.x >= 0.0:
				var point: Dictionary = target.position
				if Vector2(float(point.x), float(point.y)).distance_to(expected_shot_position) > 0.0001:
					return false
		if seen.size() != expected.size():
			return false
	return true


func _valid_point(point) -> bool:
	return point is Dictionary \
		and float(point.get("x", -1.0)) >= 0.0 \
		and float(point.get("x", 2.0)) <= 1.0 \
		and float(point.get("y", -1.0)) >= 0.0 \
		and float(point.get("y", 2.0)) <= 1.0


func _validate_baseline(result) -> bool:
	return result.seed_value == 80123 \
		and result.final_score == {"CHF": 53, "KYW": 58} \
		and result.winner_team_code == "KYW" \
		and result.gameplay_events.size() == 234 \
		and result.event_chunks.size() == 121 \
		and result.outcomes.size() == 124 \
		and result.rng_draw_count == 1189


func _finish(passed: bool, message: String) -> void:
	if passed:
		_log("PHASE 6B VALIDATION RESULT: PASS")
	else:
		_log("PHASE 6B VALIDATION RESULT: FAIL")
		push_error("PHASE 6B VALIDATION RESULT: FAIL")
	_log(message)
	if log_file != null:
		log_file.flush()
		log_file.close()
	get_tree().quit(0 if passed else 1)


func _log(message: String) -> void:
	print(message)
	if log_file != null:
		log_file.store_line(message)
		log_file.flush()
