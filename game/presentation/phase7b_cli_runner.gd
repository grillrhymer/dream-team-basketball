extends SceneTree


func _initialize() -> void:
	call_deferred("_run_validator")


func _run_validator() -> void:
	var validator_scene = load("res://game/presentation/phase7b_validator.tscn")
	var validator = validator_scene.instantiate()
	validator.auto_run = false
	root.add_child(validator)
	await process_frame
	await validator._run_validation()
	quit(0 if validator.validation_succeeded else 1)
