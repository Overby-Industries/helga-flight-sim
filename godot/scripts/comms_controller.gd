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
var log_lines: Array[String] = []
var pending_readback: String = ""
var pending_station: String = ""
## How far the departure has got.
var taxi_cleared := false
var takeoff_cleared := false
var landing_cleared := false

var _returning := false ## landed, and taxiing back in
var _request: Dictionary = {} ## the call the pilot can make with T right now
var _was_on_runway := false
var _sent_on_from := "" ## the connector Tower sent Helga on from: too little runway left there
var _clock := 0.0 ## seconds of flight
var _readback_asked_at := 0.0 ## _clock when the pending readback was asked for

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
	if flight_computer != null:
		flight_computer.state_changed.connect(_on_state_changed)

func _physics_process(delta: float) -> void:
	_clock += delta
	_request = {}
	if flight_computer == null or aircraft == null or _returning:
		return
	var state := flight_computer.get_current_state()
	var world := aircraft.global_position
	if floating_origin != null:
		world = floating_origin.to_world(world)
	var on_runway := HelgaAirport.on_runway(world)
	if not taxi_cleared:
		if state == HelgaFlightComputer.PREFLIGHT and (checklist == null or checklist.is_complete()):
			_request = TAXI_CALL
	elif not takeoff_cleared and state == HelgaFlightComputer.TAXI:
		var holding := HelgaAirport.holding_connector(world)
		if on_runway and not _was_on_runway:
			_issue(DEPARTURE_CALL) # rolled onto the runway without calling
		elif holding != "" and holding != _sent_on_from and aircraft.linear_velocity.length() < HOLDING_SPEED_MS:
			_request = _departure_call(holding)
	if not landing_cleared and _on_final(state, world):
		if world.z - HelgaAirport.RUNWAY_HALF_LENGTH < SHORT_FINAL_M:
			_issue(FINAL_CALL) # this close in without a call: Tower clears Helga anyway
		else:
			_request = FINAL_CALL
	_was_on_runway = on_runway
	# A call that is due takes the place of a readback that has lapsed (see
	# the top of this file).
	if not _request.is_empty() and pending_readback != "" and _clock - _readback_asked_at > READBACK_LAPSE_S:
		pending_readback = ""
		pending_station = ""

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
	match current_state:
		HelgaFlightComputer.TAXI:
			# Moving off without having called: Ground clears Helga anyway.
			if not taxi_cleared and not _returning:
				_issue(TAXI_CALL)
			return
		HelgaFlightComputer.TAKEOFF:
			if not takeoff_cleared:
				_issue(DEPARTURE_CALL)
			return
		HelgaFlightComputer.LANDING:
			# Flaring without a landing clearance (no final approach flown):
			# Tower clears it now rather than never.
			if not landing_cleared:
				_issue(FINAL_CALL)
			return
		HelgaFlightComputer.STATE_ABORT_TAKEOFF:
			takeoff_cleared = false # a new takeoff needs a new clearance
		HelgaFlightComputer.STATE_GO_AROUND:
			landing_cleared = false # the next approach needs a new clearance
		HelgaFlightComputer.STATE_POST_LANDING_CHECK:
			_returning = true
	var entry: Dictionary = _phrases.get(current_state, {})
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
	_append_log("%s: %s" % [entry["station"], entry["line"]])
	voice.say(entry["line"], HelgaRadioVoice.Speaker.CONTROLLER)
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
