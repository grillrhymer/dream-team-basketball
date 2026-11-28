extends Control

const FactoryScript = preload("res://game/presentation/sandbox_game_factory.gd")
const RulesConfigScript = preload("res://game/models/rules_config.gd")
const LiveGameScene = preload("res://game/presentation/live_game_screen.tscn")


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	call_deferred("_start_test_game")


func _start_test_game() -> void:
	var repository = get_node_or_null("/root/BasketballDataRepository")
	if repository == null:
		_show_error("BasketballDataRepository is unavailable.")
		return
	var inputs = FactoryScript.build_inputs(repository)
	if inputs.has("error"):
		_show_error(String(inputs.error))
		return
	var screen = LiveGameScene.instantiate()
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(screen)
	var initialized = screen.start_game(
		repository,
		inputs.home_roster,
		inputs.away_roster,
		inputs.home_coaching,
		inputs.away_coaching,
		80123,
		RulesConfigScript.short_game(8.0),
		{"cpu_team_codes": [inputs.away_roster.pfa_team_code]}
	)
	if not bool(initialized.get("accepted", false)):
		_show_error(String(initialized.get("error", "Game initialization failed.")))


func _show_error(message: String) -> void:
	push_error("Could not start Live Game test: " + message)
	var error_label = Label.new()
	error_label.text = message
	error_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	add_child(error_label)
