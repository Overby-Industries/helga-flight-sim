class_name HelgaHotasInput
extends Node
## The pilot's Thrustmaster T.16000M FCS stick and TWCS Throttle.
##
## Both are found by USB ID, because Windows can number them in either
## order: on the first hand-flown test the TWCS came up as device 0 and the
## stick as device 1.
##
## The axis numbers are what Godot reports once src/hotas_mappings.cpp has
## replaced SDL's built-in mappings, which hide the stick's twist and the
## throttle lever. They were recorded from the hardware: stick right, stick
## back and twist right read positive, and both the throttle lever and the
## stick's base slider read -1 fully forward. The same mappings report the
## stick's hat as D-pad buttons.

const THRUSTMASTER_VENDOR_ID := 1103  ## 0x044F
const STICK_PRODUCT_ID := 45322       ## 0xB10A, T.16000M FCS
const THROTTLE_PRODUCT_ID := 46727    ## 0xB687, TWCS Throttle

const ROLL_AXIS := 0
const PITCH_AXIS := 1
const TWIST_AXIS := 2
## Used as the throttle only when no TWCS is connected.
const STICK_SLIDER_AXIS := 3
const THROTTLE_LEVER_AXIS := 2

const DEADZONE := 0.05
## Wider, because it is easy to twist the grip a little while pitching.
const TWIST_DEADZONE := 0.15
## Roll and twist are softened around the middle: full deflection still gives
## full control, but small movements give less.
const ROLL_EXPO := 0.5
const YAW_EXPO := 0.6
## Smaller lever changes than this are sensor noise.
const LEVER_NOISE := 0.004

var stick_device := -1
var throttle_device := -1

var _lever_heard := false
var _lever_raw := 0.0

func _ready() -> void:
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	_find_devices()

## True if either half of the HOTAS is connected.
func is_present() -> bool:
	return stick_device >= 0 or throttle_device >= 0

func has_stick() -> bool:
	return stick_device >= 0

## -1..1, positive is stick back (nose up).
func pitch() -> float:
	return _stick_axis(PITCH_AXIS, DEADZONE)

## -1..1, positive is stick right (roll right).
func roll() -> float:
	return _soften(_stick_axis(ROLL_AXIS, DEADZONE), ROLL_EXPO)

## -1..1, positive is a clockwise twist (nose right).
func yaw() -> float:
	return _soften(_stick_axis(TWIST_AXIS, TWIST_DEADZONE), YAW_EXPO)

## The stick's hat as a pitch trim switch: 1 while pulled back (trim nose up),
## -1 while pushed forward (trim nose down), otherwise 0.
func trim_switch() -> float:
	if stick_device < 0:
		return 0.0
	return float(_read_button(stick_device, JOY_BUTTON_DPAD_DOWN)) \
			- float(_read_button(stick_device, JOY_BUTTON_DPAD_UP))

## The stick's trigger, which works the wheel brakes. Our SDL mapping
## reports it as button A.
func brake_switch() -> bool:
	return stick_device >= 0 and _read_button(stick_device, JOY_BUTTON_A)

## The throttle position, 0 (idle) to 1 (full), if the lever has moved since
## the last call, otherwise -1. Reporting only movement lets the keyboard
## set the throttle while the lever is still. SDL reports 0 for an axis
## until it first moves, which would read as half throttle, so nothing is
## reported until the lever has been heard from.
func take_throttle_change() -> float:
	var device := throttle_device if throttle_device >= 0 else stick_device
	if device < 0:
		return -1.0
	var axis := THROTTLE_LEVER_AXIS if device == throttle_device else STICK_SLIDER_AXIS
	var raw := _read_axis(device, axis)
	if not _lever_heard:
		if raw == 0.0:
			return -1.0
		_lever_heard = true
	else:
		var reached_end := absf(raw) >= 0.999 and raw != _lever_raw
		if absf(raw - _lever_raw) < LEVER_NOISE and not reached_end:
			return -1.0
	_lever_raw = raw
	return clampf((1.0 - raw) * 0.5, 0.0, 1.0)

## For the log. The device names show whether our SDL mappings are in use:
## they then begin with "Helga".
func describe() -> String:
	return "stick %s, throttle %s" % [_device_label(stick_device), _device_label(throttle_device)]

func _device_label(device: int) -> String:
	if device < 0:
		return "not connected"
	return "on device %d (%s)" % [device, Input.get_joy_name(device)]

static func _soften(v: float, expo: float) -> float:
	return (1.0 - expo) * v + expo * v * v * v

func _stick_axis(axis: int, deadzone: float) -> float:
	if stick_device < 0:
		return 0.0
	var v := _read_axis(stick_device, axis)
	if absf(v) <= deadzone:
		return 0.0
	# Rescaled so the output starts from zero at the edge of the deadzone.
	return signf(v) * minf((absf(v) - deadzone) / (1.0 - deadzone), 1.0)

func _on_joy_connection_changed(_device: int, _connected: bool) -> void:
	_find_devices()

func _find_devices() -> void:
	var stick := _find_device(STICK_PRODUCT_ID)
	var throttle := _find_device(THROTTLE_PRODUCT_ID)
	if stick == stick_device and throttle == throttle_device:
		return
	stick_device = stick
	throttle_device = throttle
	_lever_heard = false
	print("HOTAS: %s" % describe())

## The three functions below are the only ones that touch the hardware, so a
## test can stand in a pretend HOTAS by overriding them.
func _find_device(product_id: int) -> int:
	for device in Input.get_connected_joypads():
		var info := Input.get_joy_info(device)
		if int(info.get("vendor_id", 0)) == THRUSTMASTER_VENDOR_ID \
				and int(info.get("product_id", 0)) == product_id:
			return device
	return -1

func _read_axis(device: int, axis: int) -> float:
	return Input.get_joy_axis(device, axis)

func _read_button(device: int, button: JoyButton) -> bool:
	return Input.is_joy_button_pressed(device, button)
