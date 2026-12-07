class_name HelgaGroundHandling
extends Node
## What the tyres do on the ground. To the physics engine the wheels are
## plain spheres with a little friction, so nothing kept the aircraft from
## sliding sideways and nothing could steer or stop it. This adds, at each
## wheel touching the ground:
##  * sideways grip, so the aircraft rolls where its wheels point. Like a
##    real tyre's, it grows with the slip angle. With the main gear behind
##    the balance point the aircraft tracks straight; riding on the
##    nosewheel alone ("wheelbarrowing") it will swing round, as a real one
##    does;
##  * nosewheel steering from the rudder (stick twist, or A/D): up to
##    TILLER_DEG at walking pace, narrowing with speed so a full turn never
##    asks for more than MAX_TURN_ACCEL sideways. The tall gear stands on a
##    narrow track, so a hard turn at speed would roll the aircraft over its
##    outside main wheel;
##  * wheel brakes on the main gear (B, or the stick's trigger), with
##    anti-skid.
## Each wheel carries the share of the weight the balance point gives it,
## less what the wing is lifting.
##
## Must be a child of the aircraft's RigidBody3D.

## Wheel contact points below the aircraft origin, matching the wheel
## collision shapes in main.tscn.
const NOSE := Vector3(0.0, -4.2, -9.15)
const MAINS: Array[Vector3] = [Vector3(-2.745, -4.2, 9.0), Vector3(2.745, -4.2, 9.0)]
const SHAPE_NAMES: Array[StringName] = [&"NoseWheelCollision", &"LeftWheelCollision", &"RightWheelCollision"]
const WHEELBASE := 18.15 ## nosewheel to main gear

const TILLER_DEG := 55.0
## Sideways acceleration of a full-rudder turn, m/s². The balance point
## stands 4.5 m above the ground and about 2 m inside the line from the
## nosewheel to a main wheel, so the aircraft would tip over that line at
## about 4.4 m/s²; this keeps well clear of it.
const MAX_TURN_ACCEL := 2.5
## A tyre's sideways force grows with its slip angle, the angle between
## where it points and where it is going, up to SIDE_GRIP times its load.
const CORNERING_PER_DEG := 0.12
const SIDE_GRIP := 0.8
## Below this speed the slip angle is taken against it, so a wheel at rest
## still holds against a slow slide.
const SLIP_SPEED_MS := 3.0
const BRAKE_GRIP := 0.45 ## braking friction, with anti-skid
const BRAKE_TIME_S := 0.3
## Speed at which the wing carries the whole weight, for unloading the
## tyres as the aircraft speeds up.
const LIFT_SPEED_MS := 120.0

var _body: RigidBody3D
var _aircraft: HelgaAircraftControl
var _aerodynamics: HelgaAerodynamics
## Nosewheel angle, degrees, positive to the right; for the HUD and tests.
var steering_deg := 0.0

func _ready() -> void:
	_body = get_parent() as RigidBody3D
	_aircraft = _body as HelgaAircraftControl
	if _body != null:
		_aerodynamics = _body.get_node_or_null("Aerodynamics") as HelgaAerodynamics
		_body.contact_monitor = true
		_body.max_contacts_reported = maxi(_body.max_contacts_reported, 8)

## Most the nosewheel can turn at a ground speed: a wheel turned by angle a
## makes a turn of radius WHEELBASE / tan(a), so speed² · tan(a) / WHEELBASE
## sideways.
static func steering_limit_deg(speed: float) -> float:
	return minf(TILLER_DEG, rad_to_deg(atan(MAX_TURN_ACCEL * WHEELBASE / maxf(speed * speed, 0.01))))

func _physics_process(_delta: float) -> void:
	if _body == null or _body.freeze:
		return
	var state := PhysicsServer3D.body_get_direct_state(_body.get_rid())
	if state == null:
		return
	var touching: Array[bool] = [false, false, false]
	for i in state.get_contact_count():
		var shape := _body.shape_owner_get_owner(_body.shape_find_owner(state.get_contact_local_shape(i))) as Node
		if shape != null:
			var leg := SHAPE_NAMES.find(shape.name)
			if leg >= 0:
				touching[leg] = true
	var basis := _body.global_transform.basis
	var up := basis.y
	var forward := -basis.z
	var velocity := state.linear_velocity
	var speed := (velocity - up * velocity.dot(up)).length()
	var rudder := _aircraft.pilot_yaw if _aircraft != null else 0.0
	steering_deg = rudder * steering_limit_deg(speed)
	if not (touching[0] or touching[1] or touching[2]):
		return

	# Each wheel's share of the weight, from where the balance point sits
	# between the nose and main gear.
	var center := state.center_of_mass_local
	var nose_share := clampf((MAINS[0].z - center.z) / (MAINS[0].z - NOSE.z), 0.0, 1.0)
	var airspeed := _aerodynamics.get_airspeed() if _aerodynamics != null else speed
	var unloaded := clampf(1.0 - pow(airspeed / LIFT_SPEED_MS, 2.0), 0.05, 1.0)
	var weight := _body.mass * 9.81 * unloaded
	var brake := _aircraft.brake if _aircraft != null else 0.0
	var center_offset := basis * center
	var wheels := [NOSE, MAINS[0], MAINS[1]]
	for leg in 3:
		if not touching[leg]:
			continue
		var share := nose_share if leg == 0 else (1.0 - nose_share) * 0.5
		var heading := forward
		if leg == 0:
			# Turning the nosewheel right is a clockwise turn seen from above.
			heading = forward.rotated(up, -deg_to_rad(steering_deg))
		heading = (heading - up * heading.dot(up)).normalized()
		var side := heading.cross(up)
		var offset: Vector3 = basis * wheels[leg]
		var at_wheel := velocity + state.angular_velocity.cross(offset - center_offset)
		var mass := _body.mass * share
		var load := weight * share
		var rolling := at_wheel.dot(heading)
		var slip_deg := rad_to_deg(atan2(at_wheel.dot(side), maxf(absf(rolling), SLIP_SPEED_MS)))
		var force := side * clampf(-CORNERING_PER_DEG * slip_deg, -SIDE_GRIP, SIDE_GRIP) * load
		if leg > 0 and brake > 0.0:
			force += heading * clampf(-rolling * mass / BRAKE_TIME_S, -BRAKE_GRIP * load, BRAKE_GRIP * load) * brake
		_body.apply_force(force, offset)
