class_name HelgaCommsController
extends Node
## Ground/Tower/Departure/Approach comms: a small curated phrase set that
## reacts to the flight computer's real state changes (see
## src/flight_computer.h's state_changed signal) and, on the ground, to
## where the aircraft is on the airfield (airport.gd), rather than a
## scripted mission timeline or a full ATC simulator, per docs/DESIGN.md's
## ATC & comms section.
##
## The departure runs the way it does at a towered field. Parked at stand 1
## with the preflight checklist done, the pilot calls Ground (T), and Ground
## clears Helga to Runway 27 via Alpha and Alpha 1, to hold short. Holding
## short, the pilot reports it to Tower, ready for departure (T), and with
## final clear (this sim has no other traffic, so it always is) Tower clears
## the takeoff at once. Holding short at another connector works too: Tower
## clears an intersection departure where enough of Runway 27 is left ahead
## (MIN_DEPARTURE_RUNWAY_M), and otherwise sends Helga on to Alpha 1. Each
## clearance is read back with T. If the pilot doesn't call, Ground issues
## the taxi clearance once the aircraft starts to move, and Tower the takeoff
## clearance once it rolls onto the runway or opens up to takeoff power, so
## the exchange can't get stuck.
##
## A readback is made at once, or not at all: one still owed READBACK_LAPSE_S
## after its clearance lapses as soon as a call falls due, and T makes the
## call. Before 2026-12-08, holding short with Ground's taxi clearance never
## read back (easy to skip when the aircraft simply starts to roll), T sent
## that readback instead. "... hold short Runway 27, Helga" sounds like the
## report, so the pilot waited, and Tower never answered. A fresh readback
## still comes first, as when Approach's instruction arrives with Helga
## already on final.
##
## Coming back, once Helga is lined up inbound on Runway 27's final within
## FINAL_RANGE_M of the threshold, the pilot reports final (T) and Tower
## clears the landing; without the call, Tower clears it anyway by
## SHORT_FINAL_M out. After landing, Ground sends Helga back to stand 1.
##
## ATIS (the radio menu) carries the information letter and the altimeter
## setting. A pilot who has listened says "with information Alpha" calling
## Ground; otherwise Ground gives the setting with the taxi clearance.
## Approach gives it again on the way home, and taking off with the
## altimeter (altimeter.gd) not set is a violation.
##
## Each position has its own frequency, controller and voice pitch
## (STATIONS); the people sit in the tower (control_tower.gd). Beyond the
## departure and arrival, ATC watches the flight: it warns of taxiing too
## fast, a gear-up or low final, and records violations (rolling onto the
## runway, taking off or landing without having called), which flight-test
## missions mark down. In orbit, Overby Control takes over, with sunset,
## sunrise and battery calls and the radio blackout of the entry. The radio
## menu (radio_menu.gd, Tab) offers airfield information, radio checks,
## position and vectors, emergencies and "say again".
##
## STATE_HOLDING_PATTERN and STATE_DIVERT are deliberately not wired to
## an automatic trigger here -- those represent ATC issuing a hold/
## diversion for its own reasons (traffic, weather), which this sim
## doesn't model. They stay available for a future scripted-mission layer
## to invoke directly via flight_computer.transition_to().
##
## Each call is also spoken aloud, the controller's when it arrives and the
## pilot's when T is pressed (see radio_voice.gd).

@export var flight_computer_path: NodePath
@export var aircraft_path: NodePath
@export var floating_origin_path: NodePath
@export var preflight_checklist_path: NodePath

const MAX_LOG_LINES := 6
const ATIS_LETTER := "Alpha"
## Who is on each frequency. The pitch tells their voices apart.
const STATIONS := {
	"ATIS": {"frequency": "127.85", "controller": "recorded", "pitch": 1.1},
	"GROUND": {"frequency": "121.9", "controller": "R. Okafor", "pitch": 0.92},
	"TOWER": {"frequency": "118.3", "controller": "M. Lindqvist", "pitch": 1.0},
	"DEPARTURE": {"frequency": "124.35", "controller": "J. Alvarez", "pitch": 1.08},
	"APPROACH": {"frequency": "119.2", "controller": "S. Haddad", "pitch": 0.96},
	"CONTROL": {"frequency": "259.7", "controller": "K. Tanaka", "pitch": 0.85},
}
## Taxi faster than this, off the runway, draws a call from Ground.
const TAXI_LIMIT_MS := 18.0
const GEAR_CHECK_M := 2500.0
const LOW_ALERT_DEG := 0.7 ## below the glide path
## Plasma blackout begins and ends at these shares of the heat limit.
const BLACKOUT_ON := 0.25
const BLACKOUT_OFF := 0.15
const READBACK_KEY := KEY_T
## The connector Ground sends departures to, and how slow counts as holding
## short.
const DEPARTURE_CONNECTOR := "A1"
const HOLDING_SPEED_MS := 6.0
## The least of Runway 27 Tower clears Helga to take off on from an
## intersection. She lifts off about 730 m down the runway (the taxi test),
## so this is about twice that. Runway 27 has 2,970 m left ahead of Alpha 1,
## 2,200 m ahead of Alpha 2, 1,250 m ahead of Alpha 3, 600 m ahead of
## Alpha 4 and next to none ahead of Alpha 5.
const MIN_DEPARTURE_RUNWAY_M := 1500.0
## How long a readback stays owed before a call that falls due takes its
## place (see the top of this file).
const READBACK_LAPSE_S := 20.0

## The pilot's calls on the ground, with the controller's answer and what
## the pilot reads back. "clears" says which clearance the answer gives.
const TAXI_CALL := {
	"station": "GROUND",
	"prompt": "READY TO TAXI",
	"call": "Ground, Helga, at stand 1, ready to taxi.",
	"line": "Helga, Ground, Runway 27, taxi via Alpha, Alpha 1, hold short of Runway 27.",
	"readback": "Runway 27, taxi via Alpha, Alpha 1, hold short Runway 27, Helga.",
	"clears": "taxi",
}
const DEPARTURE_CALL := {
	"station": "TOWER",
	"prompt": "READY FOR DEPARTURE",
	"call": "Tower, Helga, holding short Runway 27 at Alpha 1, ready for departure.",
	"line": "Helga, Tower, wind calm, Runway 27, cleared for takeoff.",
	"readback": "Cleared for takeoff, Runway 27, Helga.",
	"clears": "takeoff",
}
const FINAL_CALL := {
	"station": "TOWER",
	"prompt": "ON FINAL",
	"call": "Tower, Helga, final, Runway 27.",
	"line": "Helga, Tower, wind calm, Runway 27, cleared to land.",
	"readback": "Cleared to land, Runway 27, Helga.",
	"clears": "landing",
}
## Final approach: how far out from the threshold the pilot can report
## final, where Tower clears the landing without a call, and how far off
## the runway heading still counts as inbound.
const FINAL_RANGE_M := 15000.0
const SHORT_FINAL_M := 3000.0
const FINAL_HEADING_DEG := 30.0
## States in which Helga is on the ground, so not on final.
const GROUND_STATES: Array[int] = [HelgaFlightComputer.PREFLIGHT, HelgaFlightComputer.TAXI, HelgaFlightComputer.TAKEOFF,
		HelgaFlightComputer.STATE_ABORT_TAKEOFF, HelgaFlightComputer.STATE_POST_LANDING_CHECK]

var flight_computer: HelgaFlightComputer
var voice: HelgaRadioVoice
var aircraft: RigidBody3D
var floating_origin: HelgaFloatingOrigin
var checklist: HelgaPreflightChecklist
var altimeter: HelgaAltimeter
var log_lines: Array[String] = []
var pending_readback: String = ""
var pending_station: String = ""
## How far the departure has got.
var taxi_cleared := false
var takeoff_cleared := false
var landing_cleared := false
var emergency := false
var blackout := false
var has_atis := false
## Rules broken, in plain words; missions mark these down.
var violations: Array[String] = []
var readbacks_missed := 0
## The clearances the pilot asked for by radio ("taxi", "takeoff", "landing").
var pilot_calls: Array[String] = []

var _returning := false ## landed, and taxiing back in
var _request: Dictionary = {} ## the call the pilot can make with T right now
var _was_on_runway := false
var _sent_on_from := "" ## the connector Tower sent Helga on from: too little runway left there
var _clock := 0.0 ## seconds of flight
var _readback_asked_at := 0.0 ## _clock when the pending readback was asked for
var _last_call: Dictionary = {} ## the controller's last words, for "say again"
var _fast_s := 0.0
var _taxi_warned_at := -INF
var _low_warned_at := -INF
var _gear_warned := false
var _flew := false
var _was_sunlit := true
var _battery_warned := false
var _greeted := false

# HelgaFlightComputer state (int) -> {station, line, readback}. "readback"
# is "" where a plain instruction doesn't call for one (flavor-only lines).
# The pilot's own calls are TAXI_CALL, DEPARTURE_CALL and FINAL_CALL above.
var _phrases: Dictionary = {}

func _build_phrases() -> void:
	_phrases = {
		HelgaFlightComputer.CLIMB: {
			"station": "DEPARTURE",
			"line": "Helga, Departure, radar contact, climb via the ascent profile.",
			"readback": "Climb via the ascent profile, Helga.",
		},
		HelgaFlightComputer.ASCENT: {
			"station": "DEPARTURE",
			"line": "Helga, Departure, radar service terminated, cleared for the ascent profile, contact Approach for the return.",
			"readback": "",
		},
		HelgaFlightComputer.ORBIT: {
			"station": "CONTROL",
			"line": "Helga, Overby Control, orbit confirmed, you're go for orbital operations.",
			"readback": "Go for orbital operations, Helga.",
		},
		HelgaFlightComputer.REENTRY: {
			"station": "CONTROL",
			"line": "Helga, Overby Control, we show you committed to entry, expect radio blackout.",
			"readback": "",
		},
		HelgaFlightComputer.APPROACH: {
			"station": "APPROACH",
			"line": "Helga, Approach, radar contact, expect the ILS Runway 27, number one.",
			"readback": "Expect the ILS Runway 27, Helga.",
		},
		HelgaFlightComputer.STATE_POST_LANDING_CHECK: {
			"station": "GROUND",
			"line": "Helga, Ground, taxi to stand 1 via Alpha.",
			"readback": "Taxi to stand 1 via Alpha, Helga.",
		},
		HelgaFlightComputer.STATE_ABORT_TAKEOFF: {
			"station": "TOWER",
			"line": "Helga, Tower, roger the abort, say intentions when ready.",
			"readback": "",
		},
		HelgaFlightComputer.STATE_GO_AROUND: {
			"station": "TOWER",
			"line": "Helga, Tower, go around acknowledged, fly runway heading, climb and maintain one thousand.",
			"readback": "Going around, runway heading, one thousand, Helga.",
		},
		HelgaFlightComputer.STATE_SHALLOW_REENTRY_CONTINGENCY: {
			"station": "APPROACH",
			"line": "Helga, Approach, understand you're extending for another entry attempt.",
			"readback": "",
		},
		HelgaFlightComputer.STATE_THERMAL_OVERLOAD: {
			"station": "APPROACH",
			"line": "Helga, Approach, say your status.",
			"readback": "",
		},
		HelgaFlightComputer.FAULT: {
			"station": "TOWER",
			"line": "Helga, say again your status.",
			"readback": "",
		},
	}

func _ready() -> void:
	voice = HelgaRadioVoice.new()
	add_child(voice)
	_build_phrases()
	flight_computer = get_node_or_null(flight_computer_path) as HelgaFlightComputer
	aircraft = get_node_or_null(aircraft_path) as RigidBody3D
	floating_origin = get_node_or_null(floating_origin_path) as HelgaFloatingOrigin
	checklist = get_node_or_null(preflight_checklist_path) as HelgaPreflightChecklist
	altimeter = get_node_or_null("../Altimeter") as HelgaAltimeter
	if flight_computer != null:
		flight_computer.state_changed.connect(_on_state_changed)

func _physics_process(delta: float) -> void:
	_clock += delta
	_request = {}
	if flight_computer == null or aircraft == null:
		return
	var state := flight_computer.get_current_state()
	var world := aircraft.global_position
	if floating_origin != null:
		world = floating_origin.to_world(world)
	_watch_space(state)
	_watch_flight(state, world, delta)
	if _returning:
		return
	var on_runway := HelgaAirport.on_runway(world)
	if not taxi_cleared:
		if state == HelgaFlightComputer.PREFLIGHT and (checklist == null or checklist.is_complete()):
			_request = _taxi_call()
	elif not takeoff_cleared and state == HelgaFlightComputer.TAXI:
		var holding := HelgaAirport.holding_connector(world)
		if on_runway and not _was_on_runway:
			_violation("Entered the runway without a takeoff clearance")
			_issue(DEPARTURE_CALL) # rolled onto the runway without calling
		elif holding != "" and holding != _sent_on_from and aircraft.linear_velocity.length() < HOLDING_SPEED_MS:
			_request = _departure_call(holding)
	if not landing_cleared and _on_final(state, world):
		if world.z - HelgaAirport.RUNWAY_HALF_LENGTH < SHORT_FINAL_M:
			_violation("Did not report final")
			_issue(FINAL_CALL) # this close in without a call: Tower clears Helga anyway
		else:
			_request = FINAL_CALL
	_was_on_runway = on_runway
	# A call that is due takes the place of a readback that has lapsed (see
	# the top of this file).
	if not _request.is_empty() and pending_readback != "" and _clock - _readback_asked_at > READBACK_LAPSE_S:
		readbacks_missed += 1
		pending_readback = ""
		pending_station = ""

## Calling for taxi: with the ATIS letter if the pilot has it, and Ground
## adds the altimeter setting if not.
func _taxi_call() -> Dictionary:
	if altimeter == null:
		return TAXI_CALL
	var request := TAXI_CALL.duplicate()
	if has_atis:
		request["call"] = "Ground, Helga, at stand 1 with information %s, ready to taxi." % ATIS_LETTER
	else:
		var setting := HelgaAltimeter.text(altimeter.field_inhg)
		request["line"] = "Helga, Ground, information %s is current, altimeter %s, Runway 27, taxi via Alpha, Alpha 1, hold short of Runway 27." % [ATIS_LETTER, setting]
		request["readback"] = "Altimeter %s, Runway 27, taxi via Alpha, Alpha 1, hold short Runway 27, Helga." % setting
	return request

## The recorded airfield information, with the day's altimeter setting.
func atis_text() -> String:
	var setting := HelgaAltimeter.text(altimeter.field_inhg if altimeter != null else HelgaAltimeter.STANDARD_INHG)
	return "Overby Field information %s. Wind calm, visibility 10, sky clear, altimeter %s. Landing and departing Runway 27. Advise on initial contact you have %s." % [ATIS_LETTER, setting, ATIS_LETTER]

## Reporting holding short at `connector`, ready for departure, with Tower's
## answer. Final is always clear (no other traffic), so where enough of
## Runway 27 is left ahead, Tower clears the takeoff from there; elsewhere it
## sends Helga on to Alpha 1.
func _departure_call(connector: String) -> Dictionary:
	if connector == DEPARTURE_CONNECTOR:
		return DEPARTURE_CALL
	var at := "Alpha %s" % connector.substr(1)
	var request := DEPARTURE_CALL.duplicate()
	request["call"] = "Tower, Helga, holding short Runway 27 at %s, ready for departure." % at
	var runway_ahead: float = HelgaAirport.connector(connector).z + HelgaAirport.RUNWAY_HALF_LENGTH
	if runway_ahead >= MIN_DEPARTURE_RUNWAY_M:
		request["line"] = "Helga, Tower, wind calm, Runway 27 at %s, cleared for takeoff." % at
		request["readback"] = "Cleared for takeoff, Runway 27 at %s, Helga." % at
	else:
		request["line"] = "Helga, Tower, not enough runway left from %s, taxi via Alpha to Alpha 1, hold short Runway 27." % at
		request["readback"] = "Taxi via Alpha to Alpha 1, hold short Runway 27, Helga."
		request["clears"] = ""
		request["sends_on_from"] = connector
	return request

## Airborne, lined up inbound on Runway 27's final approach, and close
## enough to report final.
func _on_final(state: int, world: Vector3) -> bool:
	if state in GROUND_STATES or world.y - HelgaNavigation.ORIGIN_HEIGHT_M < flight_computer.get_flare_altitude_m():
		return false
	var out := world.z - HelgaAirport.RUNWAY_HALF_LENGTH
	var track := HelgaNavigation.compass_deg(aircraft.linear_velocity)
	return out > 0.0 and out < FINAL_RANGE_M and HelgaNavigation.solve(world).glideslope_valid \
			and absf(wrapf(track - HelgaNavigation.RUNWAY_HEADING_DEG, -180.0, 180.0)) < FINAL_HEADING_DEG

func _on_state_changed(_previous_state: int, current_state: int) -> void:
	# An entry that skips flips between ORBIT and REENTRY several times, and
	# neither is news once the entry law (entry_law.gd) has the aircraft.
	if current_state == HelgaFlightComputer.ORBIT or current_state == HelgaFlightComputer.REENTRY:
		var entry_law := aircraft.get_node_or_null("EntryLaw") as HelgaEntryLaw
		if entry_law != null and entry_law.engaged:
			return
	match current_state:
		HelgaFlightComputer.TAXI:
			# Moving off without having called: Ground clears Helga anyway.
			if not taxi_cleared and not _returning:
				_issue(_taxi_call())
			return
		HelgaFlightComputer.TAKEOFF:
			if altimeter != null and not altimeter.is_set():
				_violation("Took off with the altimeter not set")
			if not takeoff_cleared:
				_violation("Began the takeoff without a clearance")
				_issue(DEPARTURE_CALL)
			return
		HelgaFlightComputer.LANDING:
			# Flaring without a landing clearance (no final approach flown):
			# Tower clears it now rather than never.
			if not landing_cleared:
				_violation("Did not report final")
				_issue(FINAL_CALL)
			return
		HelgaFlightComputer.STATE_ABORT_TAKEOFF:
			takeoff_cleared = false # a new takeoff needs a new clearance
		HelgaFlightComputer.STATE_GO_AROUND:
			landing_cleared = false # the next approach needs a new clearance
		HelgaFlightComputer.STATE_POST_LANDING_CHECK:
			_returning = true
	var entry: Dictionary = _phrases.get(current_state, {})
	if current_state == HelgaFlightComputer.APPROACH and altimeter != null:
		var setting := HelgaAltimeter.text(altimeter.field_inhg)
		entry = {
			"station": "APPROACH",
			"line": "Helga, Approach, radar contact, altimeter %s, expect the ILS Runway 27, number one." % setting,
			"readback": "Altimeter %s, expect the ILS Runway 27, Helga." % setting,
		}
	if not entry.is_empty():
		_say(entry)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == READBACK_KEY:
		transmit()

## The pilot's transmission (T): a readback that is due, or else the call
## the situation allows.
func transmit() -> void:
	if pending_readback != "":
		_append_log("HELGA: %s" % pending_readback)
		voice.say(pending_readback, HelgaRadioVoice.Speaker.PILOT)
		pending_readback = ""
		pending_station = ""
	elif not _request.is_empty():
		var request := _request
		_request = {}
		_append_log("HELGA: %s" % request["call"])
		voice.say(request["call"], HelgaRadioVoice.Speaker.PILOT)
		if request.get("clears", "") != "":
			pilot_calls.append(request["clears"])
		_issue(request)

## The controller's answer to one of the pilot's calls.
func _issue(answer: Dictionary) -> void:
	match answer.get("clears", ""):
		"taxi":
			taxi_cleared = true
		"takeoff":
			takeoff_cleared = true
		"landing":
			landing_cleared = true
	_sent_on_from = answer.get("sends_on_from", _sent_on_from)
	_say(answer)

func _say(entry: Dictionary) -> void:
	if blackout:
		return # nothing gets through the plasma
	_last_call = entry
	_append_log("%s: %s" % [entry["station"], entry["line"]])
	var pitch: float = STATIONS.get(entry["station"], {}).get("pitch", 1.0)
	voice.say(entry["line"], HelgaRadioVoice.Speaker.CONTROLLER, pitch)
	if pending_readback != "" and _clock - _readback_asked_at > READBACK_LAPSE_S:
		readbacks_missed += 1
	var readback: String = entry.get("readback", "")
	pending_readback = readback
	pending_station = entry["station"] if readback != "" else ""
	_readback_asked_at = _clock

func _append_log(line: String) -> void:
	log_lines.append(line)
	while log_lines.size() > MAX_LOG_LINES:
		log_lines.pop_front()

func get_log_lines() -> Array[String]:
	return log_lines

func has_pending_readback() -> bool:
	return pending_readback != ""

func get_pending_station() -> String:
	return pending_station

## What T does now, for the HUD; empty when it does nothing.
func get_prompt_text() -> String:
	if pending_readback != "":
		return "[T] READBACK TO %s" % pending_station
	if not _request.is_empty():
		return "[T] CALL %s: %s" % [_request["station"], _request["prompt"]]
	return ""

# --- Starts and scripted calls ----------------------------------------------

## For a mission that starts past the apron: taxi was cleared, and the
## takeoff too. Lined up on the runway, Tower still says so.
func start_departed(on_the_runway: bool) -> void:
	taxi_cleared = true
	_was_on_runway = true
	if on_the_runway:
		_issue(DEPARTURE_CALL)
	else:
		takeoff_cleared = true
		_flew = true

## A call a mission scripts (an abort, a go-around). It asks for no readback.
func say_scripted(station: String, line: String) -> void:
	_say({"station": station, "line": line, "readback": ""})

## An instruction with no readback owed, which leaves any pending one alone.
func _advise(station: String, line: String) -> void:
	var owed := pending_readback
	var from := pending_station
	var asked := _readback_asked_at
	_say({"station": station, "line": line, "readback": ""})
	pending_readback = owed
	pending_station = from
	_readback_asked_at = asked

func _violation(what: String) -> void:
	if not what in violations:
		violations.append(what)

# --- Watching the flight -----------------------------------------------------

func _on_the_ground(state: int, world: Vector3) -> bool:
	return state in GROUND_STATES or world.y - HelgaNavigation.ORIGIN_HEIGHT_M < 1.0

func _watch_flight(state: int, world: Vector3, delta: float) -> void:
	var height := world.y - HelgaNavigation.ORIGIN_HEIGHT_M
	var speed := aircraft.linear_velocity.length()
	if height > 20.0:
		_flew = true
	var taxiing := state in [HelgaFlightComputer.TAXI, HelgaFlightComputer.STATE_POST_LANDING_CHECK] \
			and height < 1.0 and not HelgaAirport.on_runway(world)
	_fast_s = _fast_s + delta if taxiing and speed > TAXI_LIMIT_MS else 0.0
	if _fast_s > 2.0 and _clock - _taxi_warned_at > 30.0:
		_taxi_warned_at = _clock
		_violation("Taxied too fast")
		_advise("GROUND", "Helga, Ground, slow down, check your taxi speed.")
	var out := world.z - HelgaAirport.RUNWAY_HALF_LENGTH
	if _on_final(state, world) and out < GEAR_CHECK_M:
		var gear := aircraft.get_node_or_null("LandingGear") as HelgaLandingGear
		if gear != null and not gear.is_extended() and not _gear_warned:
			_gear_warned = true
			_advise("TOWER", "Helga, Tower, check gear down.")
	elif out > FINAL_RANGE_M or height > 300.0:
		_gear_warned = false
	if _on_final(state, world) and out > 800.0 and out < 8000.0 and _clock - _low_warned_at > 25.0:
		var nav := HelgaNavigation.solve(world)
		if nav.glideslope_valid and nav.glideslope_deg < -LOW_ALERT_DEG:
			_low_warned_at = _clock
			_advise("TOWER", "Helga, Tower, low altitude alert, check your altitude immediately.")
	# A circuit never leaves CLIMB or CRUISE, so the flight computer wouldn't
	# know it had landed: tell it, and the taxi-in and debrief follow.
	var airborne_states: Array[int] = [HelgaFlightComputer.CLIMB, HelgaFlightComputer.CRUISE, HelgaFlightComputer.STATE_GO_AROUND]
	if _flew and landing_cleared and state in airborne_states and height < 0.5 and speed < 20.0 and HelgaAirport.on_runway(world):
		flight_computer.transition_to(HelgaFlightComputer.STATE_POST_LANDING_CHECK)

func _watch_space(state: int) -> void:
	var sun := get_node_or_null("../Sun") as HelgaSun
	var reentry := aircraft.get_node_or_null("ReentrySystem") as HelgaReentrySystem
	var keeping := aircraft.get_node_or_null("StationKeeping") as HelgaStationKeeping
	if reentry != null:
		var heat := reentry.get_heat_flux_ratio()
		var high := aircraft.global_position.y > 20000.0
		if not blackout and high and heat > BLACKOUT_ON:
			_append_log("-- RADIO BLACKOUT: plasma around the airframe --")
			blackout = true
		elif blackout and (heat < BLACKOUT_OFF or not high):
			blackout = false
			_advise("CONTROL", "Helga, Overby Control, signal reacquired, how do you read?")
	if state != HelgaFlightComputer.ORBIT:
		return
	if not _greeted:
		_greeted = true
		if sun != null:
			_was_sunlit = sun.is_sunlit()
		# A flight that starts in orbit never saw the change to ORBIT.
		if _last_call.is_empty():
			_advise("CONTROL", "Helga, Overby Control, radar contact, in orbit, standing by.")
	if sun != null and sun.is_sunlit() != _was_sunlit:
		_was_sunlit = sun.is_sunlit()
		_advise("CONTROL", "Helga, Control, sunrise, array coming back on line." if _was_sunlit
				else "Helga, Control, you're entering the shadow, you're on battery.")
	if keeping != null:
		var low := keeping.get_battery_fraction() < keeping.get_soc_thrust_stop()
		if low and not _battery_warned:
			_advise("CONTROL", "Helga, Control, battery at the heat shield reserve, conserve power.")
		_battery_warned = low

# --- The radio menu ----------------------------------------------------------

## What Tab offers right now, as {id, label}.
func get_menu_options() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if get_prompt_text() != "":
		out.append({"id": "context", "label": get_prompt_text().trim_prefix("[T] ").capitalize()})
	out.append({"id": "check", "label": "Radio check"})
	out.append({"id": "atis", "label": "Airfield information (ATIS)"})
	out.append({"id": "position", "label": "Request position and directions"})
	out.append({"id": "emergency", "label": "Cancel emergency" if emergency else "Declare emergency (MAYDAY)"})
	if not _last_call.is_empty():
		out.append({"id": "repeat", "label": "Say again"})
	return out

## The controller for where Helga is now.
func current_station() -> String:
	var world := aircraft.global_position
	if floating_origin != null:
		world = floating_origin.to_world(world)
	var state := flight_computer.get_current_state()
	if world.y > 80000.0:
		return "CONTROL"
	if _on_the_ground(state, world):
		return "TOWER" if HelgaAirport.on_runway(world) else "GROUND"
	if world.y < 1000.0 and Vector2(world.x, world.z).length() < FINAL_RANGE_M:
		return "TOWER"
	return "APPROACH"

func choose(id: String) -> void:
	if aircraft == null or flight_computer == null:
		return
	if id == "context":
		transmit()
		return
	if blackout:
		_append_log("-- no signal --")
		return
	var station := current_station()
	var called := station.capitalize()
	match id:
		"check":
			_pilot("%s, Helga, radio check." % called)
			_advise(station, "Helga, %s, loud and clear." % called)
		"atis":
			has_atis = true
			_advise("ATIS", atis_text())
		"position":
			_pilot("%s, Helga, request position and directions." % called)
			_advise(station, position_report(station))
		"emergency":
			if emergency:
				emergency = false
				_pilot("%s, Helga, cancelling the emergency." % called)
				_advise(station, "Helga, %s, roger, emergency cancelled." % called)
			else:
				emergency = true
				landing_cleared = true
				_pilot("Mayday, mayday, mayday, %s, Helga, declaring an emergency." % called)
				_advise("TOWER" if station != "CONTROL" else "CONTROL",
						"Helga, roger your mayday, all traffic is held, Runway 27 is yours, cleared to land, rescue is standing by.")
		"repeat":
			_pilot("Say again for Helga?")
			_advise(_last_call["station"], _last_call["line"])

func _pilot(line: String) -> void:
	_append_log("HELGA: %s" % line)
	voice.say(line, HelgaRadioVoice.Speaker.PILOT)

## Where Helga is and which way to go, from the field's own geometry.
func position_report(station: String) -> String:
	var world := aircraft.global_position
	if floating_origin != null:
		world = floating_origin.to_world(world)
	var called := station.capitalize()
	if station == "CONTROL":
		var gravity := aircraft.get_node("Gravity") as HelgaGravity
		return "Helga, Control, we show you at %d kilometres, periapsis %d." % [
				roundi(world.y / 1000.0), roundi(gravity.get_periapsis_altitude_m() / 1000.0)]
	if _on_the_ground(flight_computer.get_current_state(), world):
		if HelgaAirport.on_runway(world):
			return "Helga, Tower, you're on Runway 27, vacate at the next connector and contact Ground."
		if world.x > HelgaAirport.ALPHA_X + HelgaAirport.TAXIWAY_HALF_WIDTH:
			return "Helga, Ground, you're on the apron, follow the lead-in line south to Alpha."
		var turn := "east to Alpha 1" if not _returning else "to the apron and stand 1"
		return "Helga, Ground, you're on the taxiways, continue %s." % turn
	var nav := HelgaNavigation.solve(world)
	var from_field := fposmod(nav.field_bearing_deg + 180.0, 360.0)
	return "Helga, %s, you're %d kilometres on the %s radial, field bears %s, altitude %d metres." % [
			called, roundi(nav.field_distance_m / 1000.0), HelgaNavigation.bearing_text(from_field),
			HelgaNavigation.bearing_text(nav.field_bearing_deg), roundi(world.y)]
