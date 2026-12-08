class_name HelgaOrbitStart
extends Node
## Start in Orbit, on the main menu: the flight begins in a circular orbit
## instead of parked at stand 1. It's for flying the reaction jets, station
## keeping and the orbit's day and night without the climb: from the
## runway, the jets only arm about 65 km up.
##
## The menu sets `requested` before it loads main.tscn. This node, near the
## top of the scene, then puts Helga there before anything is drawn:
##   - 300 km up, over the airfield, heading east (the way a launch from
##     here would go) at the circular orbital speed for that height;
##   - wings level, nose along the velocity, gear up and doors shut, flaps
##     up, throttle at idle;
##   - the flight computer in ORBIT and the pitch law in flight law, as if
##     the climb had been flown;
##   - the sun 30 degrees from overhead, ahead in the orbit plane (beta 0):
##     about 34 minutes of day before the first sunset, then 37 of night.
## From there it is an ordinary flight. The jets arm at once (the HUD says
## so) and the stick flies them. With the stick let go, station keeping
## (on by default; K) holds the orbit at idle throttle and swings the nose
## to prograde. The way home is a burn tail-first: turn retrograde with the
## jets, throttle up until the periapsis is below 120 km (the MHD-Lorentz
## drive works in vacuum, about 4.8 m/s^2 on all four units), then turn
## back nose-first for the entry.
##
## Helga moves in _ready. This node sits ahead of the aircraft in main.tscn,
## so that runs before the aircraft's own nodes start, before the first
## physics step and before the first frame, and the airfield never shows.
## The exact 64-bit state goes to HelgaGravity.place() on the first physics
## frame: HelgaGravity is ready by then, and hasn't stepped yet (it is a
## child of the aircraft, later in the tree).

## Set by the main menu: true for Start in Orbit, false for Start Flight.
## Static, so it outlives the menu's scene. Each start from the menu sets
## it again.
static var requested := false

@export var aircraft_path: NodePath
@export var sun_path: NodePath
## Height of the centre of mass, m: a circular orbit at this height.
@export var altitude_m: float = 300000.0
## The ground track's compass heading at the start.
@export var heading_deg: float = 90.0
## The sun's place at the start, in the orbit's frame: degrees from
## overhead towards prograde, and out of the orbit plane (the beta angle).
@export var sun_phase_deg: float = 30.0
@export var sun_beta_deg: float = 0.0

var _aircraft: RigidBody3D

func _ready() -> void:
	set_physics_process(false)
	if not requested:
		return
	_aircraft = get_node_or_null(aircraft_path) as RigidBody3D
	if _aircraft == null:
		return
	var at := _aircraft.global_position
	_aircraft.global_transform = Transform3D(Basis.looking_at(direction(), Vector3.UP), Vector3(at.x, altitude_m, at.z))
	var gear := _aircraft.get_node_or_null("LandingGear") as HelgaLandingGear
	if gear != null:
		gear.stow_now()
	var pitch_law := _aircraft.get_node_or_null("PitchLaw") as HelgaPitchLaw
	if pitch_law != null:
		pitch_law.start_in_flight()
	# Before the HUD, the comms and the checklist are ready: none of them
	# has anything to say about a start in orbit.
	var computer := _aircraft.get_node_or_null("FlightComputer") as HelgaFlightComputer
	if computer != null:
		computer.transition_to(HelgaFlightComputer.ORBIT)
	set_physics_process(true)

func _physics_process(_delta: float) -> void:
	set_physics_process(false)
	var gravity := _aircraft.get_node_or_null("Gravity") as HelgaGravity
	if gravity == null:
		return
	var speed := sqrt(gravity.get_gravitational_parameter() / (gravity.get_earth_radius_m() + altitude_m))
	# In GDScript's 64-bit floats: a 32-bit Vector3 would leave the orbit
	# about a metre out of round.
	var a := deg_to_rad(heading_deg - HelgaNavigation.RUNWAY_HEADING_DEG)
	gravity.place(altitude_m, sin(a) * speed, 0.0, -cos(a) * speed)
	var sun := get_node_or_null(sun_path) as HelgaSun
	if sun != null:
		sun.set_sun_in_orbit_frame(sun_beta_deg, sun_phase_deg)

## The ground track's direction at the start, in flat-world axes: the
## inverse of HelgaNavigation.compass_deg.
func direction() -> Vector3:
	var a := deg_to_rad(heading_deg - HelgaNavigation.RUNWAY_HEADING_DEG)
	return Vector3(sin(a), 0.0, -cos(a))
