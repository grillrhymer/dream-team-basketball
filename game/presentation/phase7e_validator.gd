extends Node

const AdapterScript = preload("res://game/presentation/visualization_adapter.gd")
const ChoreographyPlannerScript = preload("res://game/presentation/choreography_planner.gd")
const CourtSpaceScript = preload("res://game/presentation/court_space.gd")
const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const LiveGameScreenScript = preload("res://game/presentation/live_game_screen.gd")
const PacingProfileScript = preload("res://game/presentation/presentation_pacing_profile.gd")
const RulesConfigScript = preload("res://game/models/rules_config.gd")

var validation_succeeded: bool = false
var validation_report: Dictionary = {}
var _finished: bool = false
var _log_file: FileAccess


func run_validation() -> void:
	if not _open_log():
		_fail("Could not open the Phase 7E validation log.")
		return
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null or not repository.loaded:
		_fail("BasketballDataRepository is unavailable.")
		return

	var generated = FactoryScript.generate_game(repository, 80123)
	if generated.has("error"):
		_fail(String(generated.error))
		return
	var result = generated.result
	var inputs: Dictionary = generated.inputs
	if not _validate_baseline(result):
		_fail("The established seed 80123 baseline changed: " + str(result.to_dictionary()))
		return
	if not _validate_pacing_profile():
		return
	var presentation_metrics = _validate_presentation_plan(
		result,
		inputs,
		repository,
		generated.simulation
	)
	if presentation_metrics.has("error"):
		_fail(String(presentation_metrics.error))
		return

	var watch_report: Dictionary = await _run_full_watch(repository, inputs, result)
	if watch_report.has("error"):
		_fail(String(watch_report.error))
		return

	validation_report = {
		"seed": 80123,
		"baseline": {
			"chunks": result.event_chunks.size(),
			"events": result.gameplay_events.size(),
			"outcomes": result.outcomes.size(),
			"rng_draws": result.rng_draw_count,
			"score": result.final_score.duplicate(true),
			"winner": result.winner_team_code,
		},
		"presentation_plan": presentation_metrics,
		"one_x_full_watch": watch_report,
	}
	_finish(true, "Phase 7E pacing validation passed; gameplay baseline is unchanged.")


func _validate_pacing_profile() -> bool:
	var categories = [
		"screen_approach",
		"shot_flight",
		"transition_run",
		"broadcast_standard",
	]
	for category in categories:
		var one_x = PacingProfileScript.duration(category, 1.0)
		var two_x = PacingProfileScript.duration(category, 2.0)
		var four_x = PacingProfileScript.duration(category, 4.0)
		var minimum = float(PacingProfileScript.MINIMUM_SECONDS.get(category, 0.0))
		if not (one_x > two_x and two_x >= four_x and four_x >= minimum):
			_fail("Pacing profile failed speed ordering or minimum duration for %s." % category)
			return false
	if PacingProfileScript.speed_label(1.0) != "normal_watchable" \
	or PacingProfileScript.speed_label(2.0) != "brisk_broadcast" \
	or PacingProfileScript.speed_label(4.0) != "fast_watch":
		_fail("Playback speed labels do not match the 1×/2×/4× controls.")
		return false
	if PacingProfileScript.chunk_breath([{"kind": "shot_missed"}]) != "miss_rebound_beat" \
	or PacingProfileScript.chunk_breath([{"kind": "foul"}]) != "foul_stoppage" \
	or not PacingProfileScript.chunk_breath([{"kind": "period_end"}]).is_empty() \
	or not PacingProfileScript.chunk_breath([{"kind": "pass"}]).is_empty():
		_fail("Chunk breathing is not restricted to the intended event beats.")
		return false
	return true


func _validate_presentation_plan(
	result,
	inputs: Dictionary,
	repository,
	simulation
) -> Dictionary:
	var metadata = FactoryScript.build_player_metadata(repository, inputs)
	var coaching_by_team = FactoryScript.build_coaching_by_team(inputs)
	var initial_chunk: Dictionary = result.event_chunks[0]
	var source_result = JSON.stringify(result.to_dictionary())
	var source_chunks = JSON.stringify(result.event_chunks)
	var adapter = AdapterScript.new()
	adapter.configure(initial_chunk.state_before, metadata, coaching_by_team)
	var commands_by_chunk: Array = adapter.translate_stream(result.event_chunks)
	if not adapter.unsupported_events.is_empty():
		return {"error": "Presentation translation produced unsupported events: " + str(adapter.unsupported_events)}
	if commands_by_chunk.size() != result.event_chunks.size():
		return {"error": "Presentation translation did not produce one command chunk per event chunk."}

	var command_count = 0
	var presentation_only_targets = 0
	var category_counts: Dictionary = {}
	var phase_counts: Dictionary = {}
	var shot_events = 0
	for commands_value in commands_by_chunk:
		var commands: Array = commands_value
		if commands.is_empty() or String(commands.back().get("kind", "")) != "RECONCILE":
			return {"error": "A translated event chunk does not end with RECONCILE."}
		for command_value in commands:
			var command: Dictionary = command_value
			command_count += 1
			var category = String(command.get("pacing_category", ""))
			if category.is_empty() or float(command.get("duration_seconds", 0.0)) <= 0.0:
				return {"error": "Presentation command is missing a positive pacing duration."}
			category_counts[category] = int(category_counts.get(category, 0)) + 1
			var phase = String(command.get("metadata", {}).get("phase", ""))
			if not phase.is_empty():
				phase_counts[phase] = int(phase_counts.get(phase, 0)) + 1
			if String(command.get("kind", "")) == "SHOOT_BALL":
				shot_events += 1
			if String(command.get("kind", "")) == "SET_FORMATION" \
			and bool(command.get("presentation_only", false)):
				for target in command.get("metadata", {}).get("targets", []):
					if not _valid_point(target.get("position", {})):
						return {"error": "A presentation-only movement target is outside court bounds."}
					presentation_only_targets += 1

	if shot_events <= 0 or phase_counts.get("spacing", 0) < shot_events \
	or phase_counts.get("shot_setup", 0) < shot_events:
		return {"error": "Shot presentation is missing staged spacing or shot-setup phases."}
	if phase_counts.get("transition_run", 0) <= 0 \
	or phase_counts.get("transition_arrival", 0) <= 0:
		return {"error": "Transition presentation is missing its run or arrival phase."}
	if presentation_only_targets <= 0:
		return {"error": "No bounded presentation-only player movement targets were translated."}
	if JSON.stringify(result.to_dictionary()) != source_result \
	or JSON.stringify(result.event_chunks) != source_chunks:
		return {"error": "Presentation translation mutated the authoritative result or event chunks."}
	if simulation != null and int(simulation.random.draw_count) != int(result.rng_draw_count):
		return {"error": "Presentation translation changed the authoritative RNG draw count."}

	var first_state: Dictionary = initial_chunk.state_before
	var active: Dictionary = first_state.get("active_player_ids", {})
	var planner = ChoreographyPlannerScript.new()
	planner.configure(active, metadata, coaching_by_team)
	var shot_event: Dictionary = {}
	for event_value in result.gameplay_events:
		var event: Dictionary = event_value
		if String(event.get("kind", "")) in ["shot_made", "shot_missed"]:
			shot_event = event
			break
	if shot_event.is_empty():
		return {"error": "Seed 80123 contains no shot event for choreography determinism checks."}
	var team_code = String(shot_event.get("team_code", ""))
	var shot_position = CourtSpaceScript.shot_position(
		String(shot_event.get("metadata", {}).get("shot_family", "two")),
		int(shot_event.get("sequence", 0)),
		true
	)
	var shot_plan = planner.plan_shot(shot_event, team_code, true, shot_position)
	var repeated_shot_plan = planner.plan_shot(shot_event, team_code, true, shot_position)
	if JSON.stringify(shot_plan) != JSON.stringify(repeated_shot_plan) \
	or shot_plan.size() != 4 \
	or String(shot_plan[0].get("phase", "")) != "spacing" \
	or (
		String(shot_plan[1].get("phase", "")) != "screen_approach"
		and String(shot_plan[1].get("phase", "")) != "setup"
	) \
	or String(shot_plan[2].get("phase", "")) not in [
		"pnr", "post", "screen", "drive", "iso", "development"
	] \
	or String(shot_plan[3].get("phase", "")) != "shot_setup":
		return {"error": "Shot choreography is not a deterministic four-stage plan."}
	var transition = planner.plan_transition(team_code, true, "")
	if transition.size() != 2 \
	or String(transition[0].get("phase", "")) != "transition_run" \
	or String(transition[1].get("phase", "")) != "transition_arrival":
		return {"error": "Transition choreography is not the expected two-stage plan."}

	return {
		"commands": command_count,
		"shot_events": shot_events,
		"presentation_only_targets": presentation_only_targets,
		"pacing_categories": category_counts,
		"choreography_phases": phase_counts,
		"deterministic_shot_stages": shot_plan.size(),
		"deterministic_transition_stages": transition.size(),
	}


func _run_full_watch(repository, inputs: Dictionary, reference_result) -> Dictionary:
	var screen = LiveGameScreenScript.new()
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(screen)
	await get_tree().process_frame
	var initialized = screen.start_game(
		repository,
		inputs.home_roster,
		inputs.away_roster,
		inputs.home_coaching,
		inputs.away_coaching,
		80123,
		RulesConfigScript.short_game(8.0)
	)
	if not bool(initialized.get("accepted", false)):
		screen.free()
		return {"error": "Could not initialize the 1× full-game watch: " + String(initialized.get("error", ""))}
	screen.controller.set_playback_speed(1.0)
	var started_usec = Time.get_ticks_usec()
	var step_count = 0
	while screen.controller.current_state != screen.controller.State.GAME_FINAL:
		if screen.controller.current_state == screen.controller.State.ERROR:
			var error_message = String(screen.controller.last_error)
			screen.free()
			return {"error": "1× full-game watch entered ERROR: " + error_message}
		if screen.controller.current_state == screen.controller.State.PERIOD_BREAK:
			screen.controller.resume_at_period_break()
		var step_result: Dictionary = await screen.controller.advance_one_step(false)
		if not bool(step_result.get("accepted", false)):
			screen.free()
			return {"error": "1× full-game watch failed: " + String(step_result.get("error", ""))}
		step_count += 1
		if step_count > 300:
			screen.free()
			return {"error": "1× full-game watch exceeded the 300-step safety limit."}
	var elapsed_seconds = float(Time.get_ticks_usec() - started_usec) / 1000000.0
	var watched_result = screen.controller.simulation.current_result()
	if watched_result.to_dictionary() != reference_result.to_dictionary():
		screen.free()
		return {"error": "1× full-game presentation changed the seed 80123 authoritative result."}
	var diagnostics: Dictionary = screen.presentation_diagnostics()
	var motion: Dictionary = diagnostics.get("motion", {})
	var pacing: Dictionary = diagnostics.get("pacing", {})
	var phase_counts: Dictionary = motion.get("phase_counts", {})
	var breath_counts: Dictionary = pacing.get("breath_counts", {})
	if step_count != reference_result.event_chunks.size() \
	or int(motion.get("completed_movement_phases", 0)) <= 0 \
	or int(motion.get("synthetic_movement_targets", 0)) <= 0 \
	or int(motion.get("off_ball_movement_targets", 0)) <= 0 \
	or int(motion.get("transition_movement_targets", 0)) <= 0 \
	or phase_counts.get("transition_arrival", 0) <= 0 \
	or breath_counts.is_empty() \
	or float(motion.get("planned_animation_seconds", 0.0)) <= 0.0:
		screen.free()
		return {"error": "1× full-game watch did not produce the expected movement, transition, or pacing metrics."}
	var report = {
		"elapsed_wall_seconds": snappedf(elapsed_seconds, 0.01),
		"steps": step_count,
		"speed": screen.controller.playback_speed,
		"motion": motion,
		"pacing": pacing,
	}
	screen.free()
	return report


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


func _open_log() -> bool:
	var log_directory = ProjectSettings.globalize_path("user://logs")
	var directory_error = DirAccess.make_dir_recursive_absolute(log_directory)
	if directory_error != OK:
		push_error("Could not create Phase 7E log directory: " + error_string(directory_error))
		return false
	_log_file = FileAccess.open("user://logs/phase7e_validation.log", FileAccess.WRITE)
	if _log_file == null:
		push_error("Could not create Phase 7E validation log: " + error_string(FileAccess.get_open_error()))
		return false
	return true


func _fail(message: String) -> void:
	validation_report["failure"] = message
	_finish(false, message)


func _finish(success: bool, message: String) -> void:
	if _finished:
		return
	_finished = true
	validation_succeeded = success
	validation_report["result"] = "PASS" if success else "FAIL"
	validation_report["message"] = message
	var result_line = "PHASE7E_RESULT=%s | %s" % [
		"PASS" if success else "FAIL",
		message,
	]
	print(result_line)
	if _log_file != null:
		_log_file.store_line(result_line)
		_log_file.store_line(JSON.stringify(validation_report))
		_log_file.flush()
		_log_file.close()
	if not success:
		push_error(result_line)
