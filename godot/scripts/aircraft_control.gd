class_name HelgaAircraftControl
extends RigidBody3D
## Pilot input for the aerodynamics model (see src/aerodynamics.h /
## src/aero_surface.h) and the unified propulsion controller (see
## src/propulsion.h).
##
## Flies from a Thrustmaster T.16000M FCS stick and TWCS Throttle when they
## are connected (see hotas_input.gd), and from the keyboard otherwise:
## arrows for pitch and roll, A/D for rudder, W/S for throttle. With a
## HOTAS connected, W/S still set the throttle until the lever next moves,
## and the stick's hat trims pitch. On the ground the rudder also steers the
## nosewheel, and B or the stick's trigger holds the wheel brakes (see
## ground_handling.gd). Another joystick or gamepad flies pitch,
## roll and rudder with its first three axes. F12 prints every joypad's live
## axes and pressed buttons to the console.
##
## Real control mapping (rebindable settings, curves) is future work --
## throttle is a plain 0..1 lever handed to HelgaPropulsion, which is
## where the actual ABEP/MHD-Lorentz/IL-afterburner blending happens.
##
## Balance and takeoff geometry (main.tscn). The center of mass is where the
## airframe balances, measured from its geometry with no aerodynamics: 4.4 m
## aft of the model origin, 55% of the way back from the nose. The main
## wheels sit 4.6 m behind it. A small nose-up tail setting lets the stick
## stay centered in level flight near 200 m/s. How far full stick moves the
## elevator is set by HelgaPitchLaw (pitch_law.gd): a short travel for
## takeoff and the traffic pattern, and the full travel from an established
## cruise climb. The inertia is that of the same solid the balance point was
## measured from. Take off by easing back at about 110-130 m/s.
##
## Linear damping is switched off for this body (main.tscn: Replace mode,
## 0.0). Godot's default of 0.1 acts as a drag of 0.1 x mass x speed on
## top of the aero model's own drag -- about 300 kN at takeoff speed --
## which capped the runway roll near 76 m/s. All translational drag now
## comes from HelgaAeroSurface and the wheel friction. Angular damping is
## still the engine default.
##
## Input signs, measured in scripted flight: positive elevator raises the
## nose, positive aileron rolls right and positive rudder yaws right.

@onready var aerodynamics: HelgaAerodynamics = $Aerodynamics
@onready var propulsion: HelgaPropulsion = $Propulsion
@onready var flight_computer: HelgaFlightComputer = $FlightComputer
@onready var gravity: HelgaGravity = $Gravity
@onready var reentry_system: HelgaReentrySystem = $ReentrySystem
@onready var autopilot: HelgaAutopilot = $Autopilot
@onready var station_keeping: HelgaStationKeeping = get_node_or_null("StationKeeping")
@onready var reaction_control: HelgaReactionControl = get_node_or_null("ReactionControl")
@onready var terrain: Node = get_node_or_null("../Terrain")
@onready var weight_on_wheels: HelgaWeightOnWheels = get_node_or_null("WeightOnWheels")

## Ground spoilers work by themselves, from the weight-on-wheels sensor. They
## rise with weight on both main wheels, the throttle at idle and the aircraft
## rolling faster than SPOILER_ARM_SPEED_MS (a landing or a rejected takeoff).
## They stay up until the throttle is opened again, the aircraft slows to
## below SPOILER_STOW_SPEED_MS, or it stays airborne for SPOILER_AIRBORNE_S
## (so a bounce doesn't drop them).
const SPOILER_IDLE_THROTTLE := 0.05
const SPOILER_ARM_SPEED_MS := 25.0
const SPOILER_STOW_SPEED_MS := 5.0
const SPOILER_AIRBORNE_S := 2.0
const SPOILER_TRAVEL_PER_S := 2.0 ## fully up in half a second

var spoilers_deployed := false
var _airborne_s := 0.0

## Yaw stability. The airframe has no fin, so nothing holds the nose into the
## airflow; like a flying wing, the flight computer damps yaw and takes out
## sideslip with the drag rudders, on top of the pilot's rudder.
const YAW_DAMPING := 3.0      ## rudder per rad/s of yaw rate
const SIDESLIP_RUDDER := 0.05 ## rudder per degree of sideslip
const YAW_STABILITY_FROM_MS := 30.0

## Pitch trim, set with the stick's hat: pull the hat back for nose up. It is
## the elevator command a centered stick gives, so the nose can be left where
## the pilot wants it. Full stick still gives full elevator, and no more.
const TRIM_PER_S := 0.1 ## share of full elevator per second of hat
const TRIM_LIMIT := 0.6

var pitch_trim := 0.0

## What the pilot (or autopilot) is commanding, before trim, for the HUD.
var pilot_pitch := 0.0
var pilot_roll := 0.0
var pilot_yaw := 0.0
## Wheel brakes, 0..1, held with B or the stick's trigger
## (ground_handling.gd applies them).
var brake := 0.0

@export var preflight_checklist_path: NodePath
var preflight_checklist: HelgaPreflightChecklist

## Autopilot recovery mode: engages automatically on a missed reentry
## approach (STATE_SHALLOW_REENTRY_CONTINGENCY, see src/autopilot.h and
## src/flight_computer.h) and disengages automatically on leaving that
## state. O also toggles it manually at any time, the way a real
## autopilot disconnect works, in case the pilot wants to fly the
## recovery by hand or re-engage early.
func _ready() -> void:
	if hotas == null:
		hotas = HelgaHotasInput.new()
	add_child(hotas)
	preflight_checklist = get_node_or_null(preflight_checklist_path) as HelgaPreflightChecklist
	flight_computer.state_changed.connect(_on_flight_state_changed)

func _on_flight_state_changed(_previous_state: int, current_state: int) -> void:
	if current_state == HelgaFlightComputer.STATE_SHALLOW_REENTRY_CONTINGENCY:
		autopilot.engaged = true
	elif autopilot.engaged:
		autopilot.engaged = false

## Flap lever stages -- F cycles through these in order (up, takeoff/
## approach, landing), like the discrete flap settings on a real
## airliner rather than a continuously variable lever. Each is a share of
## the flaps' full travel (35 degrees of plain flap, 20 of flaperon droop,
## the slats all the way out). Landing flaps stop at half of it: with the
## whole travel the wing made its lift at a negative angle of attack on the
## approach, which held the tail close to its own stall, and a firm pull in
## the flare could stall the tail and drop the nose.
const FULL_FLAPS := 0.5
const FLAP_STAGES: Array[float] = [0.0, FULL_FLAPS * 0.5, FULL_FLAPS]
var flap_stage_index: int = 0

## Reads the HOTAS. A test may set a stand-in before the aircraft enters
## the tree.
var hotas: HelgaHotasInput

const OTHER_JOY_DEADZONE := 0.08

var throttle: float = 0.0
## The most thrust the propulsion controller will give, 0..1: below 1 only
## in a mission that fails part of it (mission_director.gd).
var throttle_limit := 1.0

func _key_axis(negative: Key, positive: Key) -> float:
	return float(Input.is_key_pressed(positive)) - float(Input.is_key_pressed(negative))

## An axis of the first joypad, for a joystick or gamepad that isn't the HOTAS.
func _other_joy_axis(axis: int) -> float:
	var devices := Input.get_connected_joypads()
	if devices.is_empty():
		return 0.0
	var v := Input.get_joy_axis(devices[0], axis)
	return v if absf(v) > OTHER_JOY_DEADZONE else 0.0

func _physics_process(delta: float) -> void:
	var pitch_input: float
	var roll_input: float
	if hotas.is_present():
		# The real arrow keys only: the TWCS mini-stick and the thumb hats also
		# drive Godot's ui_ actions, which would move the aircraft.
		pitch_input = _key_axis(KEY_DOWN, KEY_UP)
		roll_input = _key_axis(KEY_LEFT, KEY_RIGHT)
	else:
		pitch_input = Input.get_axis("ui_down", "ui_up")
		roll_input = Input.get_axis("ui_left", "ui_right")
	var yaw_input := _key_axis(KEY_A, KEY_D)

	if autopilot.is_engaged():
		var target := HelgaReentryFlightPlan.get_target_flight_path_angle_deg(global_position.y)
		autopilot.target_flight_path_angle_deg = target
		pitch_input = autopilot.compute_elevator(reentry_system.get_flight_path_angle_deg())

	var stick_pitch := 0.0
	var stick_roll := 0.0
	var stick_yaw := 0.0
	if hotas.has_stick():
		stick_pitch = hotas.pitch()
		stick_roll = hotas.roll()
		stick_yaw = hotas.yaw()
	elif not hotas.is_present():
		# Other devices keep the sense the game had before: pushing the Y axis
		# away raises the nose.
		stick_pitch = -_other_joy_axis(JOY_AXIS_LEFT_Y)
		stick_roll = _other_joy_axis(JOY_AXIS_LEFT_X)
		stick_yaw = _other_joy_axis(JOY_AXIS_RIGHT_X)
	# The stick overrides the keyboard whenever it is off center. Pitch is left
	# to the autopilot while it's engaged -- roll/yaw stay manual either way,
	# per src/autopilot.h's single-axis scope.
	if stick_pitch != 0.0 and not autopilot.is_engaged():
		pitch_input = stick_pitch
	if stick_roll != 0.0:
		roll_input = stick_roll
	if stick_yaw != 0.0:
		yaw_input = stick_yaw

	var lever := hotas.take_throttle_change()
	if lever >= 0.0:
		throttle = lever
	if Input.is_key_pressed(KEY_W):
		throttle = min(throttle + delta, 1.0)
	if Input.is_key_pressed(KEY_S):
		throttle = max(throttle - delta, 0.0)

	pitch_trim = clampf(pitch_trim + hotas.trim_switch() * TRIM_PER_S * delta, -TRIM_LIMIT, TRIM_LIMIT)

	pilot_pitch = pitch_input
	pilot_roll = roll_input
	pilot_yaw = yaw_input
	brake = 1.0 if Input.is_key_pressed(KEY_B) or hotas.brake_switch() else 0.0
	# The autopilot works out the whole elevator command itself.
	aerodynamics.elevator = pitch_input if autopilot.is_engaged() else _with_trim(pitch_input)
	aerodynamics.aileron = roll_input
	aerodynamics.rudder = _with_yaw_stability(yaw_input)
	aerodynamics.flaps = FLAP_STAGES[flap_stage_index]
	# The reaction jets take the same stick; they only fire where the air is
	# too thin for the surfaces (src/reaction_control.h).
	if reaction_control != null:
		reaction_control.set_commands(pitch_input, roll_input, yaw_input)

	# Held at zero until the preflight checklist is complete, which keeps
	# HelgaFlightComputer's own PREFLIGHT->TAXI guard condition (throttle
	# above taxi_throttle, see flight_computer.h) from ever firing early --
	# the C++ FSM doesn't need to know the checklist exists.
	var effective_throttle := minf(throttle, throttle_limit)
	if preflight_checklist != null and flight_computer.get_current_state() == HelgaFlightComputer.PREFLIGHT and not preflight_checklist.is_complete():
		effective_throttle = 0.0
	propulsion.throttle = effective_throttle

	var horizontal_speed := Vector2(linear_velocity.x, linear_velocity.z).length()
	_update_ground_spoilers(delta, effective_throttle, horizontal_speed)
	flight_computer.evaluate_auto_transition(global_position.y, aerodynamics.get_airspeed(), linear_velocity.y, effective_throttle, horizontal_speed,
			gravity.get_orbital_velocity_ms(), gravity.get_periapsis_altitude_m())

	# Safety net against clipping through the ground: a fast, rotating
	# rigid body can outrun Jolt's own contact resolution for a tick or
	# two right at the moment it leaves/re-touches the ground (seen
	# headless: a hard rotation off the runway at ~60 m/s could punch the
	# fuselage 40+ meters below grade, with Jolt's own penetration
	# recovery only clawing it back out over the following several
	# seconds -- technically self-correcting eventually, but "the runway
	# disappears and the world tunnels" for that whole stretch, and once
	# it's that deep, a soft one-axis nudge back toward the surface isn't
	# enough to break it out of whatever bad contact state it's in --
	# each tick's correction was getting outpaced by the next tick's fall).
	# This is a hard reset once things are unambiguously wrong (well past
	# any tolerance a real gear-contact bounce would need), not a subtle
	# correction: it zeroes all velocity and levels the aircraft out
	# rather than just nudging Y, specifically to break out of a
	# tumble-while-interpenetrating state rather than feed it another
	# tick of bad contact data. This doesn't replace fixing the
	# underlying contact behavior; it just guarantees the aircraft is
	# never left visibly and lastingly below the terrain it's standing on.
	if terrain != null:
		var ground_height: float = terrain.get_height_at(global_position.x, global_position.z)
		if global_position.y < ground_height - 2.0:
			var recovery_transform := global_transform
			recovery_transform.origin.y = ground_height + 4.6
			recovery_transform.basis = Basis.from_euler(Vector3(0.0, recovery_transform.basis.get_euler().y, 0.0))
			global_transform = recovery_transform
			linear_velocity = Vector3.ZERO
			angular_velocity = Vector3.ZERO

## The -1..1 pitch command laid out around the trim point: centered gives the
## trim, and the ends stay at -1 and 1.
func _with_trim(command: float) -> float:
	return lerpf(pitch_trim, signf(command), absf(command))

func _with_yaw_stability(rudder_command: float) -> float:
	if aerodynamics.get_airspeed() < YAW_STABILITY_FROM_MS:
		return rudder_command
	var nose_right_rate := -angular_velocity.dot(global_transform.basis.y)
	return clampf(rudder_command - YAW_DAMPING * nose_right_rate
			+ SIDESLIP_RUDDER * aerodynamics.get_sideslip_deg(), -1.0, 1.0)

func _update_ground_spoilers(delta: float, throttle_setting: float, ground_speed: float) -> void:
	var on_ground := weight_on_wheels != null and weight_on_wheels.on_ground()
	_airborne_s = 0.0 if on_ground else _airborne_s + delta
	var idle := throttle_setting <= SPOILER_IDLE_THROTTLE
	if spoilers_deployed:
		if not idle or _airborne_s > SPOILER_AIRBORNE_S or (on_ground and ground_speed < SPOILER_STOW_SPEED_MS):
			spoilers_deployed = false
	else:
		spoilers_deployed = on_ground and idle and ground_speed > SPOILER_ARM_SPEED_MS
	var target := 1.0 if spoilers_deployed else 0.0
	aerodynamics.spoilers = move_toward(aerodynamics.spoilers, target, SPOILER_TRAVEL_PER_S * delta)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		if event.physical_keycode == KEY_F12:
			_print_joypad_debug_info()
		elif event.physical_keycode == KEY_F:
			flap_stage_index = (flap_stage_index + 1) % FLAP_STAGES.size()
		elif event.physical_keycode == KEY_O:
			autopilot.engaged = not autopilot.engaged
		elif event.physical_keycode == KEY_J and reaction_control != null:
			# The reaction control system's master switch.
			reaction_control.enabled = not reaction_control.enabled
		elif event.physical_keycode == KEY_K and station_keeping != null:
			# Station keeping (src/station_keeping.h): holds the orbit with the
			# ABEP in ORBIT, with the throttle at idle.
			station_keeping.enabled = not station_keeping.enabled

func _print_joypad_debug_info() -> void:
	var devices := Input.get_connected_joypads()
	if devices.is_empty():
		print("No joypads connected.")
		return
	print("HOTAS: %s" % hotas.describe())
	for device in devices:
		var info := Input.get_joy_info(device)
		print("Joypad %d: %s [USB %04X:%04X]" % [device, Input.get_joy_name(device),
				int(info.get("vendor_id", 0)), int(info.get("product_id", 0))])
		for axis in range(JOY_AXIS_MAX):
			var v := Input.get_joy_axis(device, axis)
			if absf(v) > 0.02:
				print("  axis %d = %.2f" % [axis, v])
		for button in range(JOY_BUTTON_MAX):
			if Input.is_joy_button_pressed(device, button as JoyButton):
				print("  button %d pressed" % button)
