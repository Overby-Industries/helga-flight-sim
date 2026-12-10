class_name HelgaMainMenu
extends Control

var _screens: HelgaMenuScreens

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
	_screens = HelgaMenuScreens.new()
	add_child(_screens)
	_screens.fly.connect(_on_fly_mission)
	_screens.closed.connect(%SchoolButton.grab_focus)
	%SchoolButton.pressed.connect(_screens.show_missions.bind(true))
	%MissionsButton.pressed.connect(_screens.show_missions.bind(false))
	%AwardsButton.pressed.connect(_screens.show_awards)
	# A first-time pilot starts on Flight School.
	if HelgaProfile.total("sorties") > 0:
		%StartButton.grab_focus()
	else:
		%SchoolButton.grab_focus()
	if OS.get_cmdline_user_args().has("--smoke-test"):
		_run_smoke_test()

func _report_missing_flight_model() -> void:
	push_error("The flight model library did not load. Extract the whole zip before running the game.")
	%MissingFilesLabel.show()
	%SchoolButton.hide()
	%MissionsButton.hide()
	%AwardsButton.hide()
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
	HelgaMissionDirector.selected_id = ""
	HelgaOrbitStart.requested = false
	get_tree().change_scene_to_file("res://scenes/main.tscn")

## Straight into a 300 km orbit (orbit_start.gd), for the reaction jets,
## station keeping and the orbit's day and night without the climb.
func _on_orbit_pressed() -> void:
	HelgaMissionDirector.selected_id = ""
	HelgaOrbitStart.requested = true
	get_tree().change_scene_to_file("res://scenes/main.tscn")

func _on_fly_mission(id: String) -> void:
	HelgaMissionDirector.selected_id = id
	HelgaOrbitStart.requested = false # an orbit mission sets it itself
	get_tree().change_scene_to_file("res://scenes/main.tscn")

func _on_quit_pressed() -> void:
	get_tree().quit()
