class_name HelgaMissionUi
extends CanvasLayer
## The mission panel in flight (the current objective, its hint and how long
## it has been held) and the result card afterwards. Built in code, for
## mission_director.gd.

const PANEL_WIDTH := 420.0
const GREEN := Color(0.4, 1.0, 0.55)
const AMBER := Color(1.0, 0.75, 0.3)

var director: HelgaMissionDirector

var _title: Label
var _step: Label
var _text: Label
var _hint: Label
var _progress: ProgressBar
var _panel: PanelContainer
var _result: Control

func _ready() -> void:
	layer = 5
	process_mode = Node.PROCESS_MODE_ALWAYS
	_panel = PanelContainer.new()
	_panel.anchor_left = 1.0
	_panel.anchor_right = 1.0
	_panel.offset_left = -PANEL_WIDTH - 16.0
	_panel.offset_right = -16.0
	_panel.offset_top = 312.0
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_theme_stylebox_override("panel", HelgaUiKit.panel_style(0.55))
	add_child(_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	_panel.add_child(box)
	_title = HelgaUiKit.label("", 17, AMBER)
	_step = HelgaUiKit.label("", 13, Color(1, 1, 1, 0.65))
	_text = HelgaUiKit.label("", 17)
	_hint = HelgaUiKit.label("", 14, Color(1, 1, 1, 0.8))
	for label in [_title, _step, _text, _hint]:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.custom_minimum_size = Vector2(PANEL_WIDTH - 24.0, 0.0)
		box.add_child(label)
	_progress = ProgressBar.new()
	_progress.show_percentage = false
	_progress.custom_minimum_size = Vector2(0.0, 8.0)
	_progress.max_value = 1.0
	box.add_child(_progress)

func _process(_delta: float) -> void:
	if director == null or _result != null:
		return
	var mission := director.mission
	_title.text = mission.title
	if director.over:
		_step.text = ""
		_text.text = "Test complete." if director.success else director.failure
		_text.modulate = GREEN if director.success else Color(1.0, 0.45, 0.35)
		_hint.text = ""
		_progress.visible = false
		return
	var objective := director.current()
	if objective.is_empty():
		return
	_step.text = "OBJECTIVE %d OF %d" % [director.step + 1, director.objectives().size()]
	_text.text = objective.text
	_hint.text = objective.hint
	if objective.get("ack", false):
		_hint.text += "\n\n[Enter] continue"
	var hold: float = objective.get("hold", 0.0)
	_progress.visible = hold > 0.0
	if hold > 0.0:
		_progress.value = director.hold_s / hold
	# Shrink back after a longer hint.
	_panel.size = Vector2(PANEL_WIDTH, 0.0)

func show_result() -> void:
	if _result != null:
		return
	_panel.visible = false
	get_tree().paused = true
	var card := HelgaUiKit.overlay(720.0)
	_result = card.root
	add_child(_result)
	var box: VBoxContainer = card.box
	var mission := director.mission
	var heading := "TEST COMPLETE" if director.success else "TEST FAILED"
	if director.success and mission.tier == 0:
		heading = "LESSON COMPLETE"
	box.add_child(HelgaUiKit.title(heading, 28, GREEN if director.success else Color(1.0, 0.45, 0.35)))
	box.add_child(HelgaUiKit.title(mission.title, 18))
	if not director.success:
		box.add_child(HelgaUiKit.title(director.failure, 17, AMBER))
	elif not director.metric_rows.is_empty():
		box.add_child(HelgaUiKit.title("%d / 100    %s" % [director.score, HelgaUiKit.stars(HelgaMissionLibrary.stars_for(director.score))], 26))
		var grid := GridContainer.new()
		grid.columns = 3
		grid.add_theme_constant_override("h_separation", 28)
		grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		box.add_child(grid)
		for row in director.metric_rows:
			grid.add_child(HelgaUiKit.label(row.label, 16))
			grid.add_child(HelgaUiKit.label("%.2f %s" % [row.value, row.unit], 16))
			grid.add_child(HelgaUiKit.label("%d" % row.score, 16, GREEN if row.score >= 75 else AMBER))
		for violation in director.violations():
			box.add_child(HelgaUiKit.title("-%d  ATC: %s" % [HelgaMissionDirector.VIOLATION_PENALTY, violation], 14, AMBER))
	if director.tracker != null:
		for id in director.tracker.unlocked_this_flight:
			box.add_child(HelgaUiKit.title("AWARD: %s" % HelgaAwards.award(id).name, 16, Color(1.0, 0.85, 0.3)))
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 12)
	box.add_child(buttons)
	var retry := HelgaUiKit.button("Fly again", director.restart)
	buttons.add_child(retry)
	var focus := retry
	if director.success:
		var next := HelgaMissionLibrary.next_after(mission.id)
		if next != "":
			focus = HelgaUiKit.button("Next: %s" % HelgaMissionLibrary.find(next).title, director.fly.bind(next))
			buttons.add_child(focus)
	buttons.add_child(HelgaUiKit.button("Main menu", director.to_menu))
	focus.grab_focus.call_deferred()
