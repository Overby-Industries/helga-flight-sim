class_name HelgaPitchLaw
extends Node
## Fly-by-wire pitch law: how far the stick moves the elevator.
##
## Takeoff and pattern law: a shorter elevator travel, for a measured
## rotation on takeoff and in the flare. Full stick reaches about 8 degrees
## angle of attack.
##
## Flight law: adds the full travel, read from the aero surfaces' own
## settings in main.tscn, for a higher angle of attack (high-angle flight
## and reentry): about 10.5 degrees at full stick. The extra travel comes in
## progressively toward full stick (cubically), so small stick movements
## feel the same in every law and switching doesn't move the nose around
## trim. Full stick in flight law is exactly the full travel.
##
## Both travels are set for the balance point and tail trim in main.tscn
## (see docs/DESIGN.md); moving either means retuning them.
##
## Modes, much like an airliner's flight-control laws:
##  * TAKEOFF: from the runway through the initial climb.
##  * FLIGHT: once the pilot has established a cruise climb -- gear and
##    flaps up, at least min_height_m up, at least min_speed_ms, climbing at
##    min_climb_ms or more with pitch and bank within limits, held for
##    establish_s. Stays through level cruise, ascent and reentry. A
##    start in orbit (orbit_start.gd) begins in it.
##  * PATTERN: once the pilot enters the traffic pattern -- below
##    pattern_ceiling_m and either near the field, no faster than
##    pattern_max_speed_ms and not climbing, or configured to land (gear
##    not up, or flaps out), held for pattern_confirm_s. A go-around that
##    becomes a cruise climb returns to FLIGHT.
##  * Back to TAKEOFF once the nose and main wheels have been on the ground
##    for ground_delay_s.
##
## Must sit above Aerodynamics in the aircraft's children, so each tick's
## travel is set before the air forces are worked out.

enum Mode { TAKEOFF, FLIGHT, PATTERN }

@export var aerodynamics_path: NodePath
@export var landing_gear_path: NodePath
@export var terrain_path: NodePath
@export var floating_origin_path: NodePath
@export var wing_paths: Array[NodePath] = []
@export var tail_path: NodePath

@export_group("Takeoff and pattern travel")
@export var takeoff_tail_travel: float = 0.275 ## radians at full stick
@export var takeoff_wing_gain: float = -0.06 ## wing surfaces' elevator_gain
## How sharply flight law's extra travel comes in toward full stick.
@export var extra_travel_curve: float = 3.0

@export_group("Established cruise climb")
@export var min_height_m: float = 300.0 ## about 1,000 ft above the ground
@export var min_speed_ms: float = 170.0
@export var min_climb_ms: float = 5.0 ## about 1,000 ft/min
@export var max_pitch_deg: float = 20.0
@export var max_bank_deg: float = 20.0
@export var establish_s: float = 5.0

@export_group("Traffic pattern")
@export var pattern_ceiling_m: float = 600.0 ## about 2,000 ft above the ground
@export var pattern_radius_m: float = 15000.0 ## from the field, sized for a fast jet
@export var pattern_max_speed_ms: float = 190.0
@export var field_position: Vector2 = Vector2.ZERO ## true world x, z of the runway
@export var pattern_confirm_s: float = 3.0

@export_group("Switching")
@export var ground_delay_s: float = 1.0
@export var engage_per_second: float = 0.2
@export var release_per_second: float = 0.25

## Height of the aircraft origin above its wheels' lowest point.
const WHEEL_DROP_M := 4.2

var mode: Mode = Mode.TAKEOFF
## How much of flight law is blended in: 0 = none, 1 = all.
var flight_fraction: float = 0.0

var _body: RigidBody3D
var _aerodynamics: Node
var _landing_gear: Node
var _terrain: Node
var _floating_origin: Node
var _wings: Array[Node] = []
var _tail: Node
var _flight_wing_gains: Array[float] = []
var _flight_tail_travel: float = 0.0
var _climb_time: float = 0.0
var _pattern_time: float = 0.0
var _ground_time: float = 0.0

func _ready() -> void:
	_body = get_parent() as RigidBody3D
	_aerodynamics = get_node_or_null(aerodynamics_path)
	_landing_gear = get_node_or_null(landing_gear_path)
	_terrain = get_node_or_null(terrain_path)
	_floating_origin = get_node_or_null(floating_origin_path)
	_tail = get_node_or_null(tail_path)
	for path in wing_paths:
		var wing := get_node_or_null(path)
		if wing != null:
			_wings.append(wing)
			_flight_wing_gains.append(wing.elevator_gain)
	if _tail != null:
		_flight_tail_travel = _tail.control_effectiveness
	if _body != null:
		# Needed to read which wheels are touching.
		_body.contact_monitor = true
		_body.max_contacts_reported = maxi(_body.max_contacts_reported, 8)
	_apply()

func _physics_process(delta: float) -> void:
	if _body == null or _aerodynamics == null:
		return
	var state := PhysicsServer3D.body_get_direct_state(_body.get_rid())
	if state == null:
		return

	var touching := false
	var nose_down := false
	var main_down := false
	for i in state.get_contact_count():
		touching = true
		var shape := _body.shape_owner_get_owner(_body.shape_find_owner(state.get_contact_local_shape(i))) as Node
		if shape != null:
			nose_down = nose_down or shape.name == &"NoseWheelCollision"
			main_down = main_down or shape.name == &"LeftWheelCollision" or shape.name == &"RightWheelCollision"

	# The timers drain rather than reset, so a skipping wheel on rollout or
	# a momentary wobble doesn't start a count over.
	_ground_time = _count(_ground_time, nose_down and main_down, delta, ground_delay_s)
	_climb_time = _count(_climb_time, not touching and is_in_cruise_climb(), delta, establish_s)
	_pattern_time = _count(_pattern_time, not touching and is_in_traffic_pattern(), delta, pattern_confirm_s)

	if _ground_time >= ground_delay_s:
		_set_mode(Mode.TAKEOFF)
	elif _climb_time >= establish_s:
		_set_mode(Mode.FLIGHT)
	elif mode == Mode.FLIGHT and _pattern_time >= pattern_confirm_s:
		_set_mode(Mode.PATTERN)

	var wanted := 1.0 if mode == Mode.FLIGHT else 0.0
	var rate := engage_per_second if wanted > flight_fraction else release_per_second
	flight_fraction = move_toward(flight_fraction, wanted, rate * delta)
	_apply()

func _count(timer: float, condition: bool, delta: float, limit: float) -> float:
	return minf(timer + delta, limit) if condition else maxf(timer - delta * 2.0, 0.0)

func _set_mode(next: Mode) -> void:
	if next == mode:
		return
	mode = next
	_climb_time = 0.0
	_pattern_time = 0.0

## Straight into flight law, as if the cruise climb had been flown: for a
## start already flying (orbit_start.gd).
func start_in_flight() -> void:
	_set_mode(Mode.FLIGHT)
	flight_fraction = 1.0
	if is_node_ready():
		_apply()

## Whether the aircraft is, right now, flying a cruise climb.
func is_in_cruise_climb() -> bool:
	if not _is_gear_up() or _aerodynamics.flaps > 0.01:
		return false
	var attitude := _body.global_transform.basis
	var pitch := rad_to_deg(asin(clampf(-attitude.z.y, -1.0, 1.0)))
	var bank := rad_to_deg(asin(clampf(attitude.x.y, -1.0, 1.0)))
	return (_body.linear_velocity.y >= min_climb_ms
		and _aerodynamics.get_airspeed() >= min_speed_ms
		and pitch <= max_pitch_deg
		and absf(bank) <= max_bank_deg
		and _height_above_ground() >= min_height_m)

## Whether the aircraft is, right now, in the traffic pattern.
func is_in_traffic_pattern() -> bool:
	if _height_above_ground() > pattern_ceiling_m:
		return false
	if not _is_gear_up() or _aerodynamics.flaps > 0.01:
		return true
	return (distance_to_field() <= pattern_radius_m
		and _aerodynamics.get_airspeed() <= pattern_max_speed_ms
		and _body.linear_velocity.y < min_climb_ms)

## Horizontal distance to the runway, using true world coordinates.
func distance_to_field() -> float:
	var position := _body.global_position
	if _floating_origin != null:
		position = _floating_origin.to_world(position)
	return Vector2(position.x, position.z).distance_to(field_position)

func _is_gear_up() -> bool:
	return _landing_gear == null or _landing_gear.is_retracted()

func _height_above_ground() -> float:
	var ground := 0.0
	if _terrain != null and _terrain.has_method("get_height_at"):
		ground = float(_terrain.call("get_height_at", _body.global_position.x, _body.global_position.z))
	return _body.global_position.y - WHEEL_DROP_M - ground

func _apply() -> void:
	var stick := clampf(absf(_aerodynamics.elevator), 0.0, 1.0) if _aerodynamics != null else 0.0
	var extra := flight_fraction * pow(stick, extra_travel_curve)
	if _tail != null:
		_tail.control_effectiveness = lerpf(takeoff_tail_travel, _flight_tail_travel, extra)
	for i in _wings.size():
		_wings[i].elevator_gain = lerpf(takeoff_wing_gain, _flight_wing_gains[i], extra)

## Short text for the HUD.
func get_status_text() -> String:
	match mode:
		Mode.FLIGHT:
			if flight_fraction < 0.999:
				return "PITCH  FLIGHT %d%%" % int(flight_fraction * 100.0)
			return "PITCH  FLIGHT"
		Mode.PATTERN:
			return "PITCH  PATTERN"
		_:
			return "PITCH  TAKEOFF"
