class_name HelgaRadioMenu
extends CanvasLayer
## The radio menu: Tab opens it, a number key sends that transmission, Tab
## or Esc closes it. What it offers comes from comms_controller.gd. It takes
## its keys before the preflight checklist (1-5) and the pause menu (Esc)
## can.

@export var comms_path: NodePath

const OPEN_KEY := KEY_TAB

var comms: HelgaCommsController
var _panel: PanelContainer
var _label: Label
var _options: Array[Dictionary] = []

func _ready() -> void:
	layer = 6
	comms = get_node_or_null(comms_path) as HelgaCommsController
	_panel = PanelContainer.new()
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.offset_left = -220.0
	_panel.offset_right = 220.0
	_panel.offset_top = 222.0
	_panel.add_theme_stylebox_override("panel", HelgaUiKit.panel_style(0.9))
	_panel.visible = false
	add_child(_panel)
	_label = HelgaUiKit.label("", 17)
	_panel.add_child(_label)

func is_open() -> bool:
	return _panel.visible

func open() -> void:
	if comms == null:
		return
	_options = comms.get_menu_options()
	var station := comms.current_station()
	var info: Dictionary = HelgaCommsController.STATIONS[station]
	var lines: Array[String] = ["RADIO   %s %s   %s" % [station, info.frequency, info.controller], ""]
	for i in _options.size():
		lines.append("%d   %s" % [i + 1, _options[i].label])
	lines.append("")
	lines.append("Tab  close")
	_label.text = "\n".join(lines)
	_panel.visible = true

func close() -> void:
	_panel.visible = false

func _input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var key: int = event.physical_keycode
	if key == OPEN_KEY:
		if is_open():
			close()
		else:
			open()
	elif is_open() and key == KEY_ESCAPE:
		close()
	elif is_open() and key >= KEY_1 and key <= KEY_9:
		var index := key - KEY_1
		if index < _options.size():
			close()
			comms.choose(_options[index].id)
	else:
		return
	get_viewport().set_input_as_handled()
