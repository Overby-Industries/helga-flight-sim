class_name HelgaHud
extends CanvasLayer
## In-flight instrument HUD: flight-computer phase, airspeed/altitude/
## vertical speed/AoA/heading/throttle, active camera, and record/replay
## status. Purely a readout -- no interactive elements -- so it never
## competes with aircraft_control.gd/camera_rig.gd/replay_controller.gd
## for keyboard input.

@export var aircraft_path: NodePath
@export var aerodynamics_path: NodePath
@export var flight_computer_path: NodePath
@export var camera_rig_path: NodePath
@export var replay_controller_path: NodePath
@export var landing_gear_path: NodePath
@export var pitch_law_path: NodePath
@export var propulsion_path: NodePath
@export var reentry_system_path: NodePath
@export var comms_controller_path: NodePath
@export var gravity_path: NodePath
@export var station_keeping_path: NodePath
@export var reaction_control_path: NodePath
@export var sun_path: NodePath
@export var autopilot_path: NodePath
@export var floating_origin_path: NodePath

var floating_origin: HelgaFloatingOrigin
var _heading := 0.0
var aircraft: HelgaAircraftControl
var aerodynamics: HelgaAerodynamics
var flight_computer: HelgaFlightComputer
var camera_rig: HelgaCameraRig
var replay_controller: HelgaReplayController
var landing_gear: HelgaLandingGear
var pitch_law: HelgaPitchLaw
var propulsion: HelgaPropulsion
var reentry_system: HelgaReentrySystem
var comms_controller: HelgaCommsController
var gravity: HelgaGravity
var station_keeping: HelgaStationKeeping
var reaction_control: HelgaReactionControl
var sun: HelgaSun
var lights: HelgaAircraftLights

## The cue to use J (_update_jets_cue): how long the jets have been armed,
## and since the air thickened enough for the surfaces again.
const JETS_CUE_S := 10.0
var _jets_armed_s := 0.0
var _surfaces_back_s := INF
var autopilot: HelgaAutopilot

## States where the reentry corridor instruments are relevant -- see
## src/reentry_system.h's class comment for what arms the mechanic itself.
const REENTRY_RELEVANT_STATES: Array[int] = [
	HelgaFlightComputer.REENTRY,
	HelgaFlightComputer.STATE_SHALLOW_REENTRY_CONTINGENCY,
	HelgaFlightComputer.STATE_THERMAL_OVERLOAD,
]

## States where "how close to real orbital velocity am I" is relevant --
## see src/gravity.h and flight_computer.cpp's ASCENT->ORBIT guard.
const ORBITAL_VELOCITY_RELEVANT_STATES: Array[int] = [
	HelgaFlightComputer.ASCENT,
	HelgaFlightComputer.ORBIT,
]

func _ready() -> void:
	aircraft = get_node_or_null(aircraft_path) as HelgaAircraftControl
	aerodynamics = get_node_or_null(aerodynamics_path) as HelgaAerodynamics
	flight_computer = get_node_or_null(flight_computer_path) as HelgaFlightComputer
	camera_rig = get_node_or_null(camera_rig_path) as HelgaCameraRig
	replay_controller = get_node_or_null(replay_controller_path) as HelgaReplayController
	landing_gear = get_node_or_null(landing_gear_path) as HelgaLandingGear
	pitch_law = get_node_or_null(pitch_law_path) as HelgaPitchLaw
	propulsion = get_node_or_null(propulsion_path) as HelgaPropulsion
	reentry_system = get_node_or_null(reentry_system_path) as HelgaReentrySystem
	gravity = get_node_or_null(gravity_path) as HelgaGravity
	station_keeping = get_node_or_null(station_keeping_path) as HelgaStationKeeping
	reaction_control = get_node_or_null(reaction_control_path) as HelgaReactionControl
	sun = get_node_or_null(sun_path) as HelgaSun
	if aircraft != null:
		lights = aircraft.get_node_or_null("Lights") as HelgaAircraftLights
	autopilot = get_node_or_null(autopilot_path) as HelgaAutopilot
	comms_controller = get_node_or_null(comms_controller_path) as HelgaCommsController
	floating_origin = get_node_or_null(floating_origin_path) as HelgaFloatingOrigin
	if aircraft != null:
		(%HeatPanel as HelgaHeatPanel).attach(aircraft)

func _process(_delta: float) -> void:
	if aircraft == null or aerodynamics == null:
		return

	if flight_computer != null:
		%FlightStateLabel.text = flight_computer.state_name(flight_computer.get_current_state())

	var airspeed := aerodynamics.get_airspeed()
	var altitude := aircraft.global_position.y
	var vertical_speed := aircraft.linear_velocity.y
	var aoa := aerodynamics.get_angle_of_attack_deg()

	%AirspeedLabel.text = "SPD  %5.1f m/s  M %.2f" % [airspeed, HelgaEngineNacelles.mach_number(airspeed, altitude)]
	var altimeter := get_node_or_null("../Altimeter") as HelgaAltimeter
	if altimeter == null:
		%AltitudeLabel.text = "ALT  %6.1f m" % altitude
	elif altimeter.is_inertial(altitude):
		%AltitudeLabel.text = "ALT  %6.1f m  INS" % altitude
	else:
		%AltitudeLabel.text = "ALT  %6.1f m  %s" % [altimeter.indicated_m(altitude), HelgaAltimeter.text(altimeter.setting_inhg)]
	%VSpeedLabel.text = "V/S  %+5.1f m/s" % vertical_speed
	%AoaLabel.text = "AOA  %+5.1f deg" % aoa
	%AttitudeIndicator.set_attitude(aircraft.global_transform.basis)
	# Beside it, the all-attitude ball (attitude_ball.gd): the body rates, the
	# velocity (64-bit in orbit, see src/gravity.h) and the jets' hold.
	var spin := aircraft.global_transform.basis.inverse() * aircraft.angular_velocity
	var rates := Vector3(rad_to_deg(spin.x), rad_to_deg(-spin.y), rad_to_deg(-spin.z))
	var holding := reaction_control != null and reaction_control.is_holding_attitude()
	var hold_errors := reaction_control.get_attitude_error_deg() if holding else Vector3.ZERO
	var velocity := gravity.get_true_velocity() if gravity != null else aircraft.linear_velocity
	%AttitudeBall.set_state(aircraft.global_transform.basis, velocity, rates, holding, hold_errors)
	_update_heading()
	%HeadingLabel.text = "HDG  %s" % HelgaNavigation.bearing_text(_heading)
	var world := aircraft.global_position
	if floating_origin != null:
		world = floating_origin.to_world(world)
	var nav := HelgaNavigation.solve(world)
	%CompassTape.set_values(_heading, nav.field_bearing_deg, nav.field_distance_m >= HelgaNavigation.FIELD_BEARING_MIN_M)
	%Hsi.set_values(_heading, nav)
	%ThrottleLabel.text = "THR  %3d%%" % int(aircraft.throttle * 100.0)
	# As a share of landing flaps, so full flaps read 100%.
	%FlapsLabel.text = "FLP  %3d%%%s" % [roundi(aerodynamics.flaps / HelgaAircraftControl.FULL_FLAPS * 100.0), "  SLATS" if aerodynamics.flaps > 0.0 else ""]
	if aircraft.weight_on_wheels != null:
		%WowLabel.text = "WOW  GROUND" if aircraft.weight_on_wheels.on_ground() else "WOW  AIR"
	var spoilers_up := aerodynamics.spoilers > 0.01
	%SpoilerLabel.text = "SPLR  UP" if spoilers_up else "SPLR  STOWED"
	%SpoilerLabel.modulate = Color(1.0, 0.65, 0.2) if spoilers_up else Color.WHITE
	var braking := aircraft.brake > 0.0
	%BrakeLabel.text = "BRK  ON" if braking else "BRK  OFF"
	%BrakeLabel.modulate = Color(1.0, 0.65, 0.2) if braking else Color.WHITE
	# What the stick is sending, so a drifting twist or a dropped USB link shows.
	if aircraft.hotas != null and aircraft.hotas.is_present() and not aircraft.hotas.has_stick():
		%StickLabel.text = "STICK NOT CONNECTED"
		%StickLabel.modulate = Color(1.0, 0.3, 0.2)
	else:
		%StickLabel.text = "STICK P%+4d R%+4d Y%+4d" % [roundi(aircraft.pilot_pitch * 100.0), roundi(aircraft.pilot_roll * 100.0), roundi(aircraft.pilot_yaw * 100.0)]
		%StickLabel.modulate = Color.WHITE
	var trim := roundi(aircraft.pitch_trim * 100.0)
	if trim == 0:
		%TrimLabel.text = "TRIM  0%"
	else:
		%TrimLabel.text = "TRIM  %d%% NOSE %s" % [absi(trim), "UP" if trim > 0 else "DOWN"]
	if pitch_law != null:
		var entry_law := pitch_law.get_node_or_null("../EntryLaw") as HelgaEntryLaw
		%PitchLawLabel.text = entry_law.get_status_text() if entry_law != null and entry_law.engaged else pitch_law.get_status_text()

	if landing_gear != null:
		if landing_gear.is_extended():
			%GearLabel.text = "GEAR DOWN"
		elif landing_gear.is_retracted():
			%GearLabel.text = "GEAR UP"
		else:
			%GearLabel.text = "GEAR %3d%%" % int(landing_gear.get_extension_fraction() * 100.0)

	if propulsion != null:
		%ThrustLabel.text = "THRUST %4d kN" % int(propulsion.get_total_thrust() / 1000.0)
		var lit := propulsion.is_afterburner_active()
		%AfterburnerLabel.text = "A/B  ON" if lit else "A/B  OFF"
		%AfterburnerLabel.modulate = Color(1.0, 0.65, 0.2) if lit else Color.WHITE

	if gravity != null and flight_computer != null:
		var orbit_relevant := flight_computer.get_current_state() in ORBITAL_VELOCITY_RELEVANT_STATES
		%OrbitalVelocityLabel.visible = orbit_relevant
		%OrbitPanel.visible = orbit_relevant
		if orbit_relevant:
			var horizontal_speed := Vector2(aircraft.linear_velocity.x, aircraft.linear_velocity.z).length()
			var target := gravity.get_orbital_velocity_ms()
			%OrbitalVelocityLabel.text = "ORB VEL %5.0f / %5.0f m/s" % [horizontal_speed, target]
			var reached := target > 0.0 and horizontal_speed >= 0.9 * target
			%OrbitalVelocityLabel.modulate = Color(0.4, 1.0, 0.55, 1) if reached else Color(1.0, 0.85, 0.3, 1)
			_update_orbit_panel()

	if lights != null:
		%LightsLabel.text = lights.status_text()
	_update_jets_cue(_delta)

	# The reaction jets (src/reaction_control.h), shown while they're armed:
	# their mode, the propellant left and which jets are firing.
	if reaction_control != null:
		var rcs_mode := reaction_control.get_mode_name()
		var rcs_shown := reaction_control.is_armed() or rcs_mode == "EMPTY"
		%RcsLabel.visible = rcs_shown
		if rcs_shown:
			%RcsLabel.text = "RCS  %-8s %4.0f kg  %s" % [rcs_mode, reaction_control.get_propellant_kg(), reaction_control.get_firing_text()]
			%RcsLabel.modulate = Color(1.0, 0.3, 0.2, 1) if rcs_mode == "EMPTY" else Color(0.4, 1.0, 0.55, 1)

	if camera_rig != null:
		var cam := camera_rig.get_active_camera()
		%CameraLabel.text = "CAM  %s" % (cam.name if cam != null else "--")

	if replay_controller != null:
		if replay_controller.recorder.is_recording():
			%StatusLabel.text = "● REC"
			%StatusLabel.modulate = Color(1.0, 0.3, 0.3)
		elif replay_controller.replaying:
			%StatusLabel.text = "▶ REPLAY"
			%StatusLabel.modulate = Color(0.4, 0.7, 1.0)
		else:
			%StatusLabel.text = ""

	if reentry_system != null and flight_computer != null:
		var relevant := flight_computer.get_current_state() in REENTRY_RELEVANT_STATES
		%ReentryPanel.visible = relevant
		if relevant:
			var corridor := reentry_system.get_corridor_deviation()
			%DynamicPressureLabel.text = "Q         %5.0f Pa" % reentry_system.get_dynamic_pressure_pa()
			%HeatFluxLabel.text = "HEAT   %6.0f kW/m2" % (reentry_system.get_heat_flux_w_m2() / 1000.0)
			%CorridorLabel.text = "CORRIDOR   %3.0f%%" % (corridor * 100.0)
			var corridor_color := Color(1.0, 0.3, 0.2, 1) if corridor > 0.0 else Color(1.0, 0.75, 0.3, 1)
			%DynamicPressureLabel.modulate = corridor_color
			%HeatFluxLabel.modulate = corridor_color
			%CorridorLabel.modulate = corridor_color

			# Fly-to indicator against the pre-approved reentry profile --
			# see reentry_flight_plan.gd. Positive = flying steeper than
			# planned, negative = shallower.
			var deviation := HelgaReentryFlightPlan.get_deviation_deg(altitude, reentry_system.get_flight_path_angle_deg())
			var deviation_word := "STEEP" if deviation > 0.0 else "SHALLOW"
			%ProfileLabel.text = "PROFILE   %+4.1f deg %s" % [deviation, deviation_word if absf(deviation) > 0.3 else ""]
			%ProfileLabel.modulate = Color(0.4, 1.0, 0.55, 1) if absf(deviation) <= 1.0 else Color(1.0, 0.85, 0.3, 1)
			# The profile is for the terminal entry: the entry law's glide from
			# orbit is far shallower on purpose (entry_law.gd).
			if aerodynamics != null and aerodynamics.entry_trim > 0.5:
				%ProfileLabel.text = "PROFILE   -- belly-first"
				%ProfileLabel.modulate = Color(0.4, 1.0, 0.55, 1)

			%AutopilotLabel.visible = autopilot != null and autopilot.is_engaged()

	if comms_controller != null:
		%CommsLogLabel.text = "\n".join(comms_controller.get_log_lines())
		%CommsPromptLabel.text = comms_controller.get_prompt_text()

	var warning_text := ""
	if flight_computer != null:
		var state := flight_computer.get_current_state()
		if state == HelgaFlightComputer.STATE_THERMAL_OVERLOAD:
			warning_text = "THERMAL OVERLOAD"
		elif state == HelgaFlightComputer.STATE_SHALLOW_REENTRY_CONTINGENCY:
			warning_text = "SHALLOW ENTRY - SKIP-OUT RISK"
		elif landing_gear != null:
			var approaching_to_land := state == HelgaFlightComputer.APPROACH or state == HelgaFlightComputer.LANDING
			if approaching_to_land and not landing_gear.is_extended():
				warning_text = "GEAR UP"
	%WarningLabel.text = warning_text

## The orbit (src/gravity.h) and station keeping (src/station_keeping.h):
## apoapsis, periapsis and period; the station-keeping mode and the altitude
## it holds; drag against the ABEP's thrust; and the battery.
func _update_orbit_panel() -> void:
	if gravity.is_orbit_bound():
		%ApsidesLabel.text = "AP  %7.1f km   PE  %7.1f km" % [gravity.get_apoapsis_altitude_m() / 1000.0, gravity.get_periapsis_altitude_m() / 1000.0]
		%PeriodLabel.text = "PERIOD  %5.1f min   E %.4f" % [gravity.get_orbital_period_s() / 60.0, gravity.get_eccentricity()]
	else:
		%ApsidesLabel.text = "ESCAPE   PE  %7.1f km" % (gravity.get_periapsis_altitude_m() / 1000.0)
		%PeriodLabel.text = "PERIOD   --   E %.4f" % gravity.get_eccentricity()
	# A periapsis down in the air means the orbit won't last.
	%ApsidesLabel.modulate = Color(1.0, 0.85, 0.3, 1) if gravity.get_periapsis_altitude_m() < PERIAPSIS_WARNING_M else Color.WHITE
	%DragLabel.text = "DRAG  %s" % force_text(aerodynamics.get_drag_force_n())
	if propulsion != null:
		var abep := propulsion.get_abep_thrust()
		var limit := ""
		if abep > 0.0 and propulsion.get_thin_air_fraction() > 0.0:
			limit = "INTAKE-LTD" if propulsion.is_abep_intake_limited() else "POWER-LTD"
		%AbepLabel.text = "ABEP  %s  %5.1f kW  %s" % [force_text(abep), propulsion.get_abep_power_w() / 1000.0, limit]
	if station_keeping != null:
		var mode := station_keeping.get_mode_name()
		if station_keeping.is_engaged():
			%StationKeepingLabel.text = "SK  %-7s  HOLD %6.1f km" % [mode, station_keeping.get_target_altitude_m() / 1000.0]
		else:
			%StationKeepingLabel.text = "SK  %s" % mode
		%StationKeepingLabel.modulate = SK_MODE_COLORS.get(mode, Color.WHITE)
		# The battery is the heat shield's ionic-liquid tank: below the reserve
		# (soc_thrust_stop) it reads amber, as that charge is the heat shield's.
		var charge := station_keeping.get_battery_fraction()
		%BatteryLabel.text = "IL BATT  %3d%%  %5.1f kWh  %+5.1f kW" % [roundi(charge * 100.0),
				station_keeping.get_battery_energy_wh() / 1000.0, station_keeping.get_net_power_w() / 1000.0]
		%BatteryLabel.add_theme_color_override("font_color",
				Color(1.0, 0.85, 0.3, 1) if charge < station_keeping.get_soc_thrust_stop() else Color(0.6, 0.85, 1.0, 1))
	# Day and night (src/sun.h): in sunlight or the Earth's shadow, the time
	# to the next sunset or sunrise, the beta angle and the shadowed share.
	if sun != null:
		var lit := sun.is_sunlit()
		var when := ""
		var seconds := sun.get_seconds_to_terminator()
		if seconds >= 0.0:
			when = "%s %d:%02d" % ["SUNSET" if lit else "SUNRISE", int(seconds) / 60, int(seconds) % 60]
		%SunLabel.text = "SUN  %s  %s  BETA %+d  SHADOW %d%%" % ["LIT" if lit else "ECLIPSE", when, roundi(sun.get_beta_deg()),
				roundi(sun.get_eclipse_fraction() * 100.0)]
		%SunLabel.modulate = Color(1.0, 0.92, 0.6, 1) if lit else Color(0.55, 0.65, 1.0, 1)

const PERIAPSIS_WARNING_M := 120000.0
const SK_MODE_COLORS := {
	"THRUST": Color(0.4, 1.0, 0.55, 1),
	"COAST": Color(0.4, 1.0, 0.55, 1),
	"CHARGE": Color(1.0, 0.85, 0.3, 1),
	"SAFE": Color(1.0, 0.45, 0.3, 1),
	"FAULT": Color(1.0, 0.3, 0.2, 1),
}

## A force in the unit that suits it: kN, N or mN.
static func force_text(newtons: float) -> String:
	var size := absf(newtons)
	if size >= 1000.0:
		return "%6.1f kN" % (newtons / 1000.0)
	if size >= 1.0:
		return "%6.2f N" % newtons
	return "%6.1f mN" % (newtons * 1000.0)

## When to use J. Where the air is too thin for the control surfaces (in
## ascent, orbit or reentry, below the reaction jets' arming pressure) the
## jets are what turns the aircraft: with them switched off, the cue asks
## for J; as they take over, it says the stick now flies them and J switches
## them off; and when the air is thick enough again, that the surfaces are
## back.
func _update_jets_cue(delta: float) -> void:
	var cue := ""
	var colour := Color(0.4, 1.0, 0.55, 1)
	if reaction_control != null:
		var needed := reaction_control.is_needed()
		var armed := reaction_control.is_armed()
		if armed:
			_jets_armed_s += delta
			_surfaces_back_s = INF
		elif _jets_armed_s > 0.0:
			_jets_armed_s = 0.0
			_surfaces_back_s = 0.0 if not needed else INF
		else:
			_surfaces_back_s += delta
		if needed and reaction_control.get_mode_name() == "EMPTY":
			cue = "REACTION JETS EMPTY: NO WAY TO TURN UNTIL THE AIR THICKENS"
			colour = Color(1.0, 0.3, 0.2, 1)
		elif needed and not reaction_control.enabled:
			cue = "AIR TOO THIN FOR THE CONTROL SURFACES: PRESS J FOR THE REACTION JETS"
			colour = Color(1.0, 0.75, 0.3, 1)
		elif armed and _jets_armed_s < JETS_CUE_S:
			cue = "REACTION JETS ON: THE STICK FLIES THEM   (J SWITCHES THEM OFF)"
		elif _surfaces_back_s < JETS_CUE_S:
			cue = "AIR THICK ENOUGH: CONTROL SURFACES BACK, REACTION JETS STANDING BY"
	%JetsCueLabel.text = cue
	%JetsCueLabel.modulate = colour

## Pointing nearly straight up or down, the heading has no meaning, so the
## last one is kept.
func _update_heading() -> void:
	var forward := -aircraft.global_transform.basis.z
	if Vector2(forward.x, forward.z).length() > 0.02:
		_heading = HelgaNavigation.compass_deg(forward)
