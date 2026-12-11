class_name HelgaMissionDirector
extends Node
## Runs the lesson or mission picked on the main menu (mission_library.gd):
## puts Helga at its start, walks the pilot through the objectives, measures
## the flying, and shows the result. With no mission selected it does
## nothing, and the flight is free.
##
## Sits near the top of main.tscn, ahead of the aircraft and of OrbitStart,
## so the start is set before any of them is ready (as orbit_start.gd does).

signal finished(success: bool, score: int)

## The mission to fly, set by the menu; "" for free flight. Static, so it
## outlives the menu's scene.
static var selected_id := ""

@export var aircraft_path: NodePath
@export var monitor_path: NodePath
@export var award_tracker_path: NodePath

## Marks lost per ATC violation on a flight-test mission.
const VIOLATION_PENALTY := 10
## How long after the last objective before the result comes up.
const RESULT_DELAY_S := 2.0
const CONTINUE_KEY := KEY_ENTER

var mission: Dictionary = {}
var step := 0
var hold_s := 0.0
var run: Dictionary = {} ## scratch values the mission measures into
var over := false
var success := false
var score := 0
var failure := ""
var metric_rows: Array[Dictionary] = [] ## {label, value, unit, score}

var monitor: HelgaFlightMonitor
var tracker: HelgaAwardTracker
var ui: HelgaMissionUi
var _aircraft: HelgaAircraftControl
var _accumulators: Dictionary = {}
var _entered := -1
var _started := false
var _ack := false
var _delay := 0.0

func _ready() -> void:
	mission = HelgaMissionLibrary.find(selected_id) if selected_id != "" else {}
	if mission.is_empty():
		set_physics_process(false)
		return
	_aircraft = get_node_or_null(aircraft_path) as HelgaAircraftControl
	monitor = get_node_or_null(monitor_path) as HelgaFlightMonitor
	tracker = get_node_or_null(award_tracker_path) as HelgaAwardTracker
	var start: Dictionary = mission.start
	HelgaOrbitStart.requested = start.kind == "orbit"
	_set_up(start)
	ui = HelgaMissionUi.new()
	ui.director = self
	add_child(ui)
	HelgaProfile.record_attempt(mission.id)

# --- Starts -----------------------------------------------------------------

## Everything that can be set before the aircraft is ready.
func _set_up(start: Dictionary) -> void:
	var gear := _aircraft.get_node("LandingGear") as HelgaLandingGear
	var computer := _aircraft.get_node("FlightComputer") as HelgaFlightComputer
	match start.kind:
		"runway":
			_aircraft.transform = HelgaAirport.lineup_transform()
			computer.transition_to(HelgaFlightComputer.TAXI)
		"air":
			var basis := Basis(Vector3.RIGHT, deg_to_rad(start.pitch))
			_aircraft.transform = Transform3D(basis, Vector3(start.x, start.altitude, start.z))
			_aircraft.linear_velocity = Vector3(0.0, 0.0, -start.speed)
			_aircraft.pitch_trim = start.trim
			_aircraft.throttle = start.throttle
			_aircraft.throttle_limit = start.get("throttle_limit", 1.0)
			if not start.gear:
				gear.stow_now()
			if start.get("flight_law", false):
				(_aircraft.get_node("PitchLaw") as HelgaPitchLaw).start_in_flight()
			computer.transition_to(HelgaFlightComputer.APPROACH if start.state == "APPROACH" else HelgaFlightComputer.CRUISE)
		"entry":
			var basis := Basis(Vector3.RIGHT, deg_to_rad(start.gamma + 5.0))
			_aircraft.transform = Transform3D(basis, Vector3(0.0, start.altitude, 0.0))
			gear.stow_now()
			(_aircraft.get_node("PitchLaw") as HelgaPitchLaw).start_in_flight()
			computer.transition_to(HelgaFlightComputer.REENTRY)

## What needs the whole scene ready, on the first physics frame.
func _begin() -> void:
	_started = true
	var start: Dictionary = mission.start
	if start.kind == "entry":
		var a := deg_to_rad(start.gamma)
		(_aircraft.get_node("Gravity") as HelgaGravity).place(start.altitude, 0.0, sin(a) * start.speed, -cos(a) * start.speed)
	if start.kind in ["runway", "air"]:
		var altimeter := get_node_or_null("../Altimeter") as HelgaAltimeter
		if altimeter != null:
			altimeter.set_to_field()
		if monitor.checklist != null:
			monitor.checklist.checked.fill(true)
		monitor.comms.start_departed(start.kind == "runway")
	run["camera"] = monitor.camera_index()
	run["propellant_start"] = _aircraft.get_node("ReactionControl").get_propellant_kg()
	monitor.crashed.connect(func(reason: String) -> void: _fail("Crashed: " + reason))

# --- Running -----------------------------------------------------------------

func objectives() -> Array:
	return mission.get("objectives", [])

func current() -> Dictionary:
	var list := objectives()
	return list[step] if step < list.size() else {}

## For a scripted call from a mission (an abort, a go-around).
func radio(station: String, line: String, f: HelgaFlightMonitor) -> void:
	f.comms.say_scripted(station, line)

## Enter on a read-me objective.
func acknowledge() -> void:
	if not over and current().get("ack", false):
		_ack = true

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == CONTINUE_KEY:
		acknowledge()

func _physics_process(delta: float) -> void:
	if not _started:
		_begin()
		return
	if monitor == null or monitor.is_replaying():
		return
	if over:
		if _delay > 0.0:
			_delay -= delta
			if _delay <= 0.0:
				ui.show_result()
		return
	for fail in mission.get("fails", []):
		if fail.when.call(monitor, run):
			_fail(fail.text)
			return
	if mission.start.kind == "entry" and monitor.state == HelgaFlightComputer.FAULT:
		_fail("The vehicle was lost in the entry")
		return
	var objective := current()
	if objective.is_empty():
		_complete()
		return
	if _entered != step:
		_entered = step
		if objective.has("enter"):
			objective.enter.call(monitor, run, self)
	if objective.has("tick"):
		objective.tick.call(monitor, run, delta)
	# A "steady" test point is measured over the hold that passes, not the
	# capture before it or a hold that broke.
	var steady: bool = objective.get("steady", false)
	if not steady:
		_measure(objective)
	if objective.get("ack", false):
		if _ack:
			_advance()
	elif objective.done.call(monitor, run):
		hold_s += delta
		if steady:
			_measure(objective)
		if hold_s >= objective.get("hold", 0.0):
			_advance()
	else:
		hold_s = 0.0
		if steady:
			for key in objective.get("track", {}):
				_accumulators.erase(key)
				run.erase(key)

func _advance() -> void:
	step += 1
	hold_s = 0.0
	_ack = false
	if step >= objectives().size():
		_complete()

func _measure(objective: Dictionary) -> void:
	var track: Dictionary = objective.get("track", {})
	for key in track:
		var value: float = track[key][0].call(monitor)
		if is_nan(value):
			continue # outside the window this value is measured in
		var kind: String = track[key][1]
		match kind:
			"max":
				run[key] = maxf(run.get(key, value), value)
			"min":
				run[key] = minf(run.get(key, value), value)
			"rms":
				var acc: Array = _accumulators.get(key, [0.0, 0])
				acc[0] += value * value
				acc[1] += 1
				_accumulators[key] = acc
				run[key] = sqrt(acc[0] / acc[1])

# --- The result --------------------------------------------------------------

func violations() -> Array:
	if monitor == null or monitor.comms == null or mission.get("tier", 0) == 0:
		return []
	return monitor.comms.violations

func _complete() -> void:
	if over:
		return
	over = true
	success = true
	metric_rows.clear()
	var sum := 0.0
	for metric in mission.get("metrics", []):
		var value: float = metric.value.call(monitor, run)
		var marks := HelgaMissionLibrary.metric_score(metric, value)
		sum += marks
		metric_rows.append({"label": metric.label, "value": value, "unit": metric.unit, "score": roundi(marks)})
	var marks := sum / metric_rows.size() if not metric_rows.is_empty() else 100.0
	score = clampi(roundi(marks) - VIOLATION_PENALTY * violations().size(), 0, 100)
	HelgaProfile.record_result(mission.id, score, HelgaMissionLibrary.stars_for(score))
	if tracker != null:
		tracker.on_mission_complete(mission, score)
	_delay = RESULT_DELAY_S
	finished.emit(true, score)

func _fail(reason: String) -> void:
	if over:
		return
	over = true
	success = false
	failure = reason
	_delay = RESULT_DELAY_S
	finished.emit(false, 0)

func restart() -> void:
	get_tree().paused = false
	get_tree().reload_current_scene()

func fly(id: String) -> void:
	selected_id = id
	HelgaOrbitStart.requested = false
	get_tree().paused = false
	get_tree().reload_current_scene()

func to_menu() -> void:
	get_tree().paused = false
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")
