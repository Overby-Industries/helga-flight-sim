class_name HelgaFlightMonitor
extends Node
## One reading of the whole aircraft each physics tick, for the missions and
## the awards: where it is, how it is flying, which systems are on, and the
## moments that matter (lift off, touchdown, a hull strike). It only reads;
## nothing here touches the flight.
##
## While a recording is being replayed (replay_controller.gd) it freezes, so
## a replay can't complete a mission or earn an award.

signal liftoff
signal touchdown(info: Dictionary)
signal crashed(reason: String)

@export var aircraft_path: NodePath

const GRAVITY_MS2 := 9.81
const G_WINDOW_S := 0.2 ## as telemetry_recorder.gd
## This long clear of the ground counts as flying, so a bounce on the
## rollout isn't a second takeoff and landing.
const AIRBORNE_S := 2.0
const WHEEL_SHAPES: Array[StringName] = [&"NoseWheelCollision", &"LeftWheelCollision", &"RightWheelCollision"]
## Slower than this counts as stopped.
const STOPPED_MS := 1.0

var aircraft: HelgaAircraftControl
var aerodynamics: HelgaAerodynamics
var flight_computer: HelgaFlightComputer
var propulsion: HelgaPropulsion
var gravity: HelgaGravity
var rcs: HelgaReactionControl
var station_keeping: HelgaStationKeeping
var reentry_system: HelgaReentrySystem
var heat_sensors: HelgaHeatSensors
var gear: HelgaLandingGear
var floating_origin: HelgaFloatingOrigin
var sun: HelgaSun
var camera_rig: HelgaCameraRig
var replay: HelgaReplayController
var comms: HelgaCommsController
var checklist: HelgaPreflightChecklist
var heat_panel: Control
var altimeter: HelgaAltimeter

# --- The reading ------------------------------------------------------------
var time := 0.0 ## seconds of flight
var world := Vector3.ZERO ## true position (x north, z east of the runway)
var altitude := 0.0 ## the aircraft origin, m
var height := 0.0 ## wheels above the runway's level, m
var airspeed := 0.0
var ground_speed := 0.0
var mach := 0.0
var vertical_speed := 0.0
var pitch_deg := 0.0
var bank_deg := 0.0 ## positive right wing down
var heading_deg := 270.0
var track_deg := 270.0
var aoa_deg := 0.0
var g_load := 1.0
var state := 0
var throttle := 0.0
var brake := 0.0
var flap_stage := 0
var gear_down := true
var gear_up := false
var on_ground := true ## any wheel touching, debounced by AIRBORNE_S for events
var airborne := false
var hull_contact := false
var on_runway := false
var holding_short := "" ## connector whose holding position this is
var taxi_cross_track_m := 0.0 ## off the nearest taxiway centreline
var localizer_deg := 0.0
var glideslope_deg := 0.0
var glideslope_valid := false
var field_distance_m := 0.0
# Space
var orbit_bound := false
var apoapsis_m := 0.0
var periapsis_m := 0.0
var prograde_error_deg := 0.0 ## nose off the velocity
var retrograde_error_deg := 180.0
var body_rate_dps := 0.0
var rcs_armed := false
var rcs_propellant_kg := 0.0
var station_keeping_on := false
var station_keeping_engaged := false
var battery_fraction := 1.0
var sunlit := true
var heat_flux_ratio := 0.0
var corridor_deviation := 0.0
var plan_deviation_deg := 0.0 ## off the reentry profile
var skin_fraction := 0.0 ## the sensor nearest its material limit
# Peaks this flight
var max_altitude_m := 0.0
var max_mach := 0.0
var max_g := 1.0
var peak_skin_fraction := 0.0
var airborne_s := 0.0 ## total
var landings := 0
var had_liftoff := false
var crashed_reason := ""
var last_touchdown: Dictionary = {}

var _velocities: Array = []
var _clear_s := 0.0
var _last_air_velocity := Vector3.ZERO
var _started := false

func _ready() -> void:
	aircraft = get_node_or_null(aircraft_path) as HelgaAircraftControl
	if aircraft == null:
		return
	var scene := aircraft.get_parent()
	aerodynamics = aircraft.get_node_or_null("Aerodynamics")
	flight_computer = aircraft.get_node_or_null("FlightComputer")
	propulsion = aircraft.get_node_or_null("Propulsion")
	gravity = aircraft.get_node_or_null("Gravity")
	rcs = aircraft.get_node_or_null("ReactionControl")
	station_keeping = aircraft.get_node_or_null("StationKeeping")
	reentry_system = aircraft.get_node_or_null("ReentrySystem")
	heat_sensors = aircraft.get_node_or_null("HeatSensors")
	gear = aircraft.get_node_or_null("LandingGear")
	floating_origin = scene.get_node_or_null("FloatingOrigin")
	sun = scene.get_node_or_null("Sun")
	camera_rig = scene.get_node_or_null("CameraRig")
	replay = scene.get_node_or_null("ReplayController")
	comms = scene.get_node_or_null("CommsController")
	checklist = scene.get_node_or_null("PreflightChecklist")
	heat_panel = scene.get_node_or_null("HUD/Root/HeatPanel")
	altimeter = scene.get_node_or_null("Altimeter")

func is_replaying() -> bool:
	return replay != null and replay.replaying

func is_stopped() -> bool:
	return airspeed < STOPPED_MS and absf(vertical_speed) < 0.5

func camera_index() -> int:
	return camera_rig.current_index if camera_rig != null else 0

func _physics_process(delta: float) -> void:
	if aircraft == null or aerodynamics == null or is_replaying():
		return
	time += delta
	var basis := aircraft.global_transform.basis
	var forward := -basis.z
	var velocity := aircraft.linear_velocity
	if gravity != null:
		velocity = gravity.get_true_velocity()
	world = aircraft.global_position
	if floating_origin != null:
		world = floating_origin.to_world(world)
	altitude = aircraft.global_position.y
	height = altitude - HelgaNavigation.ORIGIN_HEIGHT_M
	airspeed = aerodynamics.get_airspeed()
	vertical_speed = velocity.y
	ground_speed = Vector2(velocity.x, velocity.z).length()
	mach = HelgaEngineNacelles.mach_number(airspeed, altitude)
	pitch_deg = rad_to_deg(asin(clampf(forward.y, -1.0, 1.0)))
	bank_deg = rad_to_deg(atan2(-basis.x.y, basis.y.y))
	if Vector2(forward.x, forward.z).length() > 0.02:
		heading_deg = HelgaNavigation.compass_deg(forward)
	if ground_speed > 1.0:
		track_deg = HelgaNavigation.compass_deg(velocity)
	aoa_deg = aerodynamics.get_angle_of_attack_deg()
	state = flight_computer.get_current_state() if flight_computer != null else 0
	throttle = aircraft.throttle
	brake = aircraft.brake
	flap_stage = aircraft.flap_stage_index
	if gear != null:
		gear_down = gear.is_extended()
		gear_up = gear.is_retracted()
	on_runway = HelgaAirport.on_runway(world)
	holding_short = HelgaAirport.holding_connector(world)
	taxi_cross_track_m = taxi_cross_track(world)
	var nav := HelgaNavigation.solve(world)
	localizer_deg = nav.localizer_deg
	glideslope_deg = nav.glideslope_deg
	glideslope_valid = nav.glideslope_valid
	field_distance_m = nav.field_distance_m
	_read_space(velocity, forward)
	_read_g(delta)
	_read_contacts(delta, velocity)
	if not _started:
		_started = true
		airborne = height > 3.0 and not on_ground
		_clear_s = AIRBORNE_S if airborne else 0.0
	max_altitude_m = maxf(max_altitude_m, altitude)
	max_mach = maxf(max_mach, mach)
	peak_skin_fraction = maxf(peak_skin_fraction, skin_fraction)
	if airborne:
		airborne_s += delta

func _read_space(velocity: Vector3, forward: Vector3) -> void:
	if gravity != null:
		orbit_bound = gravity.is_orbit_bound()
		apoapsis_m = gravity.get_apoapsis_altitude_m()
		periapsis_m = gravity.get_periapsis_altitude_m()
	if velocity.length() > 1.0:
		prograde_error_deg = rad_to_deg(forward.angle_to(velocity))
		retrograde_error_deg = 180.0 - prograde_error_deg
	body_rate_dps = rad_to_deg(aircraft.angular_velocity.length())
	if rcs != null:
		rcs_armed = rcs.is_armed()
		rcs_propellant_kg = rcs.get_propellant_kg()
	if station_keeping != null:
		station_keeping_on = station_keeping.enabled
		station_keeping_engaged = station_keeping.is_engaged()
		battery_fraction = station_keeping.get_battery_fraction()
	if sun != null:
		sunlit = sun.is_sunlit()
	if reentry_system != null:
		heat_flux_ratio = reentry_system.get_heat_flux_ratio()
		corridor_deviation = reentry_system.get_corridor_deviation()
		plan_deviation_deg = HelgaReentryFlightPlan.get_deviation_deg(altitude, reentry_system.get_flight_path_angle_deg())
	if heat_sensors != null:
		var worst := heat_sensors.nearest_limit()
		skin_fraction = worst.fraction() if worst != null else 0.0

func _read_g(delta: float) -> void:
	_velocities.append([time, aircraft.linear_velocity])
	while time - _velocities[0][0] > G_WINDOW_S + 0.0001:
		_velocities.pop_front()
	var span: float = time - _velocities[0][0]
	if span >= G_WINDOW_S - 0.0001 and delta > 0.0:
		var accel: Vector3 = (aircraft.linear_velocity - _velocities[0][1]) / span
		g_load = (accel + Vector3(0.0, GRAVITY_MS2, 0.0)).length() / GRAVITY_MS2
		# Above the air the world's own curve carries the weight (gravity.h),
		# so the flat-world sum means nothing there.
		if time > 1.0 and altitude < 30000.0:
			max_g = maxf(max_g, g_load)

func _read_contacts(delta: float, velocity: Vector3) -> void:
	var wheels := false
	var hull := false
	var body_state := PhysicsServer3D.body_get_direct_state(aircraft.get_rid())
	if body_state != null:
		for i in body_state.get_contact_count():
			var shape := aircraft.shape_owner_get_owner(aircraft.shape_find_owner(body_state.get_contact_local_shape(i))) as Node
			if shape == null:
				continue
			if shape.name in WHEEL_SHAPES and not gear_up:
				wheels = true
			else:
				hull = true
	hull_contact = hull
	on_ground = wheels or hull
	if hull and crashed_reason == "":
		crashed_reason = "the airframe struck the ground" if gear_down else "landed with the gear up"
		crashed.emit(crashed_reason)
	if on_ground:
		if airborne:
			airborne = false
			var sink := -_last_air_velocity.y
			last_touchdown = {
				"sink_ms": maxf(sink, 0.0),
				"offset_m": absf(world.x),
				"from_threshold_m": HelgaAirport.RUNWAY_HALF_LENGTH - world.z,
				"speed_ms": airspeed,
				"bank_deg": absf(bank_deg),
				"on_runway": on_runway,
				"time": time,
			}
			if wheels:
				landings += 1
				touchdown.emit(last_touchdown)
		_clear_s = 0.0
	else:
		_last_air_velocity = velocity
		_clear_s += delta
		if not airborne and _clear_s >= AIRBORNE_S and height > 1.0:
			airborne = true
			had_liftoff = true
			liftoff.emit()

# --- Taxi centrelines --------------------------------------------------------

## The centrelines Helga taxis on, as world x/z segments: the stand lead-in,
## Alpha, each connector and the runway.
static func taxi_segments() -> Array:
	var segments: Array = [
		[Vector2(HelgaAirport.STAND.x, HelgaAirport.STAND.z), Vector2(HelgaAirport.ALPHA_X, HelgaAirport.STAND.z)],
		[Vector2(HelgaAirport.ALPHA_X, -1470.0), Vector2(HelgaAirport.ALPHA_X, 1470.0)],
		[Vector2(0.0, -1500.0), Vector2(0.0, 1500.0)],
	]
	for c in HelgaAirport.CONNECTORS:
		var from := HelgaAirport.connector_point(c, 0.0)
		var to := HelgaAirport.connector_point(c, HelgaAirport.along_to_x(c, HelgaAirport.ALPHA_X))
		segments.append([Vector2(from.x, from.z), Vector2(to.x, to.z)])
	return segments

static var _segments: Array = []

static func taxi_cross_track(at: Vector3) -> float:
	if _segments.is_empty():
		_segments = taxi_segments()
	var p := Vector2(at.x, at.z)
	var best := INF
	for s in _segments:
		best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, s[0], s[1])))
	return best
