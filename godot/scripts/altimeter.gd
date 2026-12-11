class_name HelgaAltimeter
extends Node
## A barometric altimeter. It measures pressure, so it only reads true when
## its setting (the knob, [ and ]) matches the field's pressure, which ATIS
## and the controllers give (comms_controller.gd). Set too high it reads
## high: 1 inch of mercury is about 1,000 ft.
##
## The field's pressure differs from flight to flight. Parked, the knob sits
## wherever it was left (29.92 here) until the pilot sets it. A mission that
## starts on the runway or in the air starts with it already set.
##
## It is the instrument only: the sim's air (thrust, lift, heating) doesn't
## change with the day's pressure. Above INERTIAL_ABOVE_M there is too
## little pressure to measure and the readout is the inertial altitude.

const STANDARD_INHG := 29.92
const METRES_PER_INHG := 304.8
const KNOB_STEP := 0.01
const KNOB_MIN := 28.0
const KNOB_MAX := 31.0
const INERTIAL_ABOVE_M := 25000.0
## The range of field pressures a flight can have.
const FIELD_MIN := 29.70
const FIELD_MAX := 30.30

var field_inhg := STANDARD_INHG
var setting_inhg := STANDARD_INHG

func _init() -> void:
	field_inhg = snappedf(randf_range(FIELD_MIN, FIELD_MAX), KNOB_STEP)

func is_inertial(true_altitude_m: float) -> bool:
	return true_altitude_m >= INERTIAL_ABOVE_M

func indicated_m(true_altitude_m: float) -> float:
	if is_inertial(true_altitude_m):
		return true_altitude_m
	return true_altitude_m + (setting_inhg - field_inhg) * METRES_PER_INHG

func is_set() -> bool:
	return absf(setting_inhg - field_inhg) < KNOB_STEP * 0.5

func set_to_field() -> void:
	setting_inhg = field_inhg

func turn(steps: int) -> void:
	setting_inhg = clampf(snappedf(setting_inhg + steps * KNOB_STEP, KNOB_STEP), KNOB_MIN, KNOB_MAX)

## The setting as read on the radio: "30.12".
static func text(inhg: float) -> String:
	return "%.2f" % inhg

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed):
		return
	# Holding the key keeps turning the knob.
	if event.physical_keycode == KEY_BRACKETLEFT:
		turn(-1)
	elif event.physical_keycode == KEY_BRACKETRIGHT:
		turn(1)
