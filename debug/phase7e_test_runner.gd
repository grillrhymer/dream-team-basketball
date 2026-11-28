extends SceneTree

const ValidatorScript = preload("res://game/presentation/phase7e_validator.gd")


func _initialize() -> void:
	call_deferred("_run_validator")


func _run_validator() -> void:
	var validator = ValidatorScript.new()
	root.add_child(validator)
	await process_frame
	await validator.run_validation()
	var passed = validator.validation_succeeded
	validator.free()
	await process_frame
	quit(0 if passed else 1)
