class_name HelgaMainMenu
extends Control

func _ready() -> void:
	%StartButton.pressed.connect(_on_start_pressed)
	%OrbitButton.pressed.connect(_on_orbit_pressed)
	%QuitButton.pressed.connect(_on_quit_pressed)
	# The flight model is a library beside the .exe. Running the .exe from
	# inside the downloaded zip unpacks only the .exe, and flying without the
	# library crashes.
	if not ClassDB.class_exists(&"HelgaAerodynamics"):
		_report_missing_flight_model()
		return
	%StartButton.grab_focus()
	if OS.get_cmdline_user_args().has("--smoke-test"):
		_run_smoke_test()

func _report_missing_flight_model() -> void:
	push_error("The flight model library did not load. Extract the whole zip before running the game.")
	%MissingFilesLabel.show()
	%StartButton.hide()
	%OrbitButton.hide()
	%QuitButton.grab_focus()
	if OS.get_cmdline_user_args().has("--smoke-test"):
		get_tree().quit(1)

## For deploy_to_itch.ps1: exported builds can't be given a scene on the
## command line, so this goes straight into the flight and logs that it is
## running. Players never pass the flag.
func _run_smoke_test() -> void:
	var tree := get_tree()
	tree.create_timer(3.0).timeout.connect(func() -> void:
		var scene := tree.current_scene
		print("Smoke test: running %s" % (scene.scene_file_path if scene != null else "nothing")))
	_on_start_pressed.call_deferred()

func _on_start_pressed() -> void:
	HelgaOrbitStart.requested = false
	get_tree().change_scene_to_file("res://scenes/main.tscn")

## Straight into a 300 km orbit (orbit_start.gd), for the reaction jets,
## station keeping and the orbit's day and night without the climb.
func _on_orbit_pressed() -> void:
	HelgaOrbitStart.requested = true
	get_tree().change_scene_to_file("res://scenes/main.tscn")

func _on_quit_pressed() -> void:
	get_tree().quit()
