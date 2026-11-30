class_name HelgaMainMenu
extends Control

func _ready() -> void:
	%StartButton.pressed.connect(_on_start_pressed)
	%QuitButton.pressed.connect(_on_quit_pressed)
	%StartButton.grab_focus()
	if OS.get_cmdline_user_args().has("--smoke-test"):
		_run_smoke_test()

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
	get_tree().change_scene_to_file("res://scenes/main.tscn")

func _on_quit_pressed() -> void:
	get_tree().quit()
