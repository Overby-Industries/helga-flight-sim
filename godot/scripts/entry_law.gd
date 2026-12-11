class_name HelgaEntryLaw
extends Node
## Fly-by-wire entry law: Helga comes home from orbit belly-first.
##
## The pitch law stops near 10 degrees angle of attack, where the aircraft
## glides far too well: it carried orbital speed down to 55 km and burned
## up. On a return from orbit this law holds the nose about 40 degrees above
## the flight path instead, so the underside takes the flow and Helga slows
## high up, where the air is too thin to overheat it. It sets
## HelgaAerodynamics.entry_trim (aerodynamics.h), does the turning itself and
## stands the reaction jets down while it does. The turning is not drawn
## from the jets' propellant: it stands for the body flap, elevons and jets
## together.
##
## Engages in a reentry below engage_altitude_m while still faster than
## engage_speed_ms, so only a return from orbit gets it. Stays through a
## skip back to orbit. As the speed comes down it lowers the nose, and hands
## back to the ordinary laws at release_speed_ms.
##
## Stick: pitch sets the angle of attack around the nominal one (pull for
## more drag), roll banks about the flight path and the bank stays where it
## is left (bank to bring the descent steeper, wings level to float longer).
##
## Must sit above Aerodynamics in the aircraft's children.

@export var engage_altitude_m: float = 120000.0
@export var engage_speed_ms: float = 3500.0
@export var release_speed_ms: float = 1200.0
@export var entry_aoa_deg: float = 40.0
@export var aoa_stick_range_deg: float = 12.0
## The nose comes down between these speeds, to final_aoa_deg.
@export var lower_from_ms: float = 2500.0
@export var lower_to_ms: float = 1300.0
@export var final_aoa_deg: float = 10.0
@export var bank_rate_dps: float = 10.0
@export var max_bank_deg: float = 90.0
@export var max_turn_rate_dps: float = 8.0
@export var max_turn_accel_dps2: float = 6.0

const BLEND_PER_S := 0.2

var engaged := false
var fraction := 0.0
var bank_deg := 0.0
var aoa_command_deg := 40.0

@onready var _body := get_parent() as RigidBody3D
@onready var _aerodynamics: HelgaAerodynamics = _body.get_node("Aerodynamics")
@onready var _flight_computer: HelgaFlightComputer = _body.get_node("FlightComputer")
@onready var _reaction_control: HelgaReactionControl = _body.get_node_or_null("ReactionControl")

func _physics_process(delta: float) -> void:
	var speed := _body.linear_velocity.length()
	var altitude := _body.global_position.y
	var state := _flight_computer.get_current_state()
	var reentering := (state == HelgaFlightComputer.REENTRY
			or state == HelgaFlightComputer.STATE_SHALLOW_REENTRY_CONTINGENCY
			or state == HelgaFlightComputer.STATE_THERMAL_OVERLOAD)
	if not engaged:
		if reentering and altitude < engage_altitude_m and speed > engage_speed_ms:
			engaged = true
			bank_deg = 0.0
	elif (not (reentering or state == HelgaFlightComputer.ORBIT)
			or speed < release_speed_ms or altitude > engage_altitude_m + 10000.0):
		engaged = false

	fraction = move_toward(fraction, 1.0 if engaged else 0.0, BLEND_PER_S * delta)
	_aerodynamics.entry_trim = fraction
	if _reaction_control != null:
		_reaction_control.inhibited = engaged
	if engaged and speed > 1.0:
		_steer(speed, delta)

func _steer(speed: float, delta: float) -> void:
	var stick_pitch := clampf(_body.pilot_pitch + _body.pitch_trim, -1.0, 1.0)
	bank_deg = clampf(bank_deg + _body.pilot_roll * bank_rate_dps * delta, -max_bank_deg, max_bank_deg)
	var high := clampf((speed - lower_to_ms) / (lower_from_ms - lower_to_ms), 0.0, 1.0)
	aoa_command_deg = lerpf(final_aoa_deg, entry_aoa_deg + stick_pitch * aoa_stick_range_deg, high)

	var travel := _body.linear_velocity / speed
	var up := Vector3.UP - travel * travel.y
	if up.length() < 0.05:
		return
	up = up.normalized()
	var right := travel.cross(up).rotated(travel, deg_to_rad(bank_deg * high))
	up = up.rotated(travel, deg_to_rad(bank_deg * high))
	var alpha := deg_to_rad(aoa_command_deg)
	var target := Basis(right, up.rotated(right, alpha), -travel.rotated(right, alpha)).orthonormalized()

	var current := _body.global_transform.basis.orthonormalized()
	var turn := (target * current.transposed()).get_rotation_quaternion()
	if turn.w < 0.0:
		turn = -turn
	var error := Vector3.ZERO
	if turn.get_angle() > 0.0001:
		error = turn.get_axis() * turn.get_angle()
	var wanted_rate := (error * 0.8).limit_length(deg_to_rad(max_turn_rate_dps))
	var acceleration := ((wanted_rate - _body.angular_velocity) * 2.0).limit_length(deg_to_rad(max_turn_accel_dps2))
	var state := PhysicsServer3D.body_get_direct_state(_body.get_rid())
	if state != null:
		_body.apply_torque(state.inverse_inertia_tensor.inverse() * acceleration * fraction)

## Short text for the HUD.
func get_status_text() -> String:
	return "ENTRY  AOA %.0f  BANK %+.0f" % [aoa_command_deg, bank_deg]
