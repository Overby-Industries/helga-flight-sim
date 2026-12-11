class_name HelgaAwardTracker
extends Node
## Watches the flight and hands out the awards (awards.gd), keeps the flight
## records and writes the logbook, all through HelgaProfile. It reads only
## the flight monitor, which stands still during a replay.
##
## Height and speed records count only when Helga got there herself: a start
## in orbit or in the entry corridor earns none of them.

signal unlocked(id: String)

@export var monitor_path: NodePath

## A landing counts once Helga has slowed to this after touching down.
const SAFE_SPEED_MS := 8.0
const GREASER_MS := 0.8
const CENTRELINE_M := 2.0

var monitor: HelgaFlightMonitor
var unlocked_this_flight: Array[String] = []

var _toasts: Array[String] = []
var _toast_time := 0.0
var _toast: PanelContainer
var _toast_label: Label
var _pending_touchdown: Dictionary = {}
var _station_s := 0.0
var _dark_s := 0.0
var _safe_landings := 0
var _liftoff_time := -1.0
var _mission_result := ""
var _logged := false

func _ready() -> void:
	monitor = get_node_or_null(monitor_path) as HelgaFlightMonitor
	_build_toast()
	if monitor != null:
		monitor.touchdown.connect(_on_touchdown)
		monitor.liftoff.connect(_on_liftoff)

## Whether this flight's height and speed were earned from the ground or a
## start inside the atmosphere's flying envelope.
func envelope_counts() -> bool:
	if HelgaOrbitStart.requested:
		return false
	var mission := HelgaMissionLibrary.find(HelgaMissionDirector.selected_id)
	return mission.is_empty() or mission.start.kind != "entry"

func _from_the_ground() -> bool:
	var mission := HelgaMissionLibrary.find(HelgaMissionDirector.selected_id)
	return not HelgaOrbitStart.requested and (mission.is_empty() or mission.start.kind in ["stand", "runway"])

func award(id: String) -> void:
	if not HelgaProfile.unlock(id):
		return
	unlocked_this_flight.append(id)
	_toasts.append("%s\n%s" % [HelgaAwards.award(id).name, HelgaAwards.award(id).text])
	unlocked.emit(id)

func _where() -> String:
	var mission := HelgaMissionLibrary.find(HelgaMissionDirector.selected_id)
	if not mission.is_empty():
		return mission.title
	return "Orbit flight" if HelgaOrbitStart.requested else "Free flight"

func _on_liftoff() -> void:
	award("first_flight")
	if _liftoff_time < 0.0:
		_liftoff_time = monitor.time

func _on_touchdown(info: Dictionary) -> void:
	if info.on_runway and info.sink_ms <= HelgaMissionLibrary.GEAR_LIMIT_MS:
		_pending_touchdown = info

func _physics_process(delta: float) -> void:
	if monitor == null or monitor.aircraft == null or monitor.is_replaying() or monitor.time <= 0.0:
		return
	if monitor.crashed_reason != "":
		_pending_touchdown = {}
		return
	if monitor.on_ground and monitor.ground_speed > 3.0 and monitor.state == HelgaFlightComputer.TAXI:
		award("rolling")
	if envelope_counts():
		_envelope()
	if monitor.rcs_armed and absf(monitor.aircraft.pilot_pitch) + absf(monitor.aircraft.pilot_roll) + absf(monitor.aircraft.pilot_yaw) > 0.3:
		award("rcs")
	_station_s = _station_s + delta if monitor.station_keeping_engaged else 0.0
	if _station_s > 30.0:
		award("station")
	if monitor.state == HelgaFlightComputer.ORBIT:
		if not monitor.sunlit:
			_dark_s += delta
		else:
			if _dark_s > 60.0:
				award("sunrise")
			_dark_s = 0.0
	if not _pending_touchdown.is_empty() and monitor.on_ground and monitor.ground_speed < SAFE_SPEED_MS:
		_safe_landing(_pending_touchdown)
		_pending_touchdown = {}

func _envelope() -> void:
	var where := _where()
	if monitor.airborne:
		HelgaProfile.set_record("max_mach", monitor.max_mach, where)
		HelgaProfile.set_record("max_altitude_m", monitor.max_altitude_m, where)
		HelgaProfile.set_record("max_g", monitor.max_g, where)
		if monitor.mach >= 1.0:
			award("supersonic")
		if monitor.mach >= 3.0:
			award("mach3")
		if monitor.mach >= 5.0:
			award("mach5")
		if _from_the_ground():
			if monitor.altitude >= 30000.0:
				award("high_30")
			if monitor.altitude >= 100000.0:
				award("karman")

func _safe_landing(info: Dictionary) -> void:
	_safe_landings += 1
	var where := _where()
	HelgaProfile.add_total("landings", 1)
	HelgaProfile.set_record("touchdown_sink_ms", info.sink_ms, where, true)
	HelgaProfile.set_record("touchdown_offset_m", info.offset_m, where, true)
	if envelope_counts():
		HelgaProfile.set_record("peak_skin_percent", monitor.peak_skin_fraction * 100.0, where)
	award("first_landing")
	if info.sink_ms < GREASER_MS:
		award("greaser")
	if info.offset_m < CENTRELINE_M:
		award("centreline")
	if HelgaProfile.total("landings") >= 10:
		award("ten_landings")
	var comms := monitor.comms
	if comms != null:
		if comms.emergency:
			award("mayday")
		if _from_the_ground() and comms.violations.is_empty() and comms.readbacks_missed == 0 \
				and "taxi" in comms.pilot_calls and "takeoff" in comms.pilot_calls and "landing" in comms.pilot_calls:
			award("by_the_book")
	HelgaProfile.save()

## From the mission director, once a mission has been passed and recorded.
func on_mission_complete(mission: Dictionary, score: int) -> void:
	_mission_result = "passed" if mission.tier == 0 else "passed, %d" % score
	if mission.id == "t5_entry":
		award("entry")
	if mission.tier > 0 and score >= 90:
		award("gold")
	var tier: int = mission.tier
	if HelgaMissionLibrary.completed_in_tier(tier) == HelgaMissionLibrary.in_tier(tier).size():
		award("flight_school" if tier == 0 else "tier%d" % tier)
	var all_gold := true
	for m in HelgaMissionLibrary.all():
		if m.tier > 0 and int(HelgaProfile.mission(m.id).best_score) < 90:
			all_gold = false
	if all_gold:
		award("all_gold")

## One logbook line for the sortie, written as the flight is left.
func _log_sortie() -> void:
	if _logged or monitor == null or monitor.time < 1.0:
		return
	_logged = true
	var mission := HelgaMissionLibrary.find(HelgaMissionDirector.selected_id)
	if mission.is_empty() and not monitor.had_liftoff and monitor.airborne_s < 1.0 and not HelgaOrbitStart.requested:
		return # sat on the apron
	var result := _mission_result
	if monitor.crashed_reason != "":
		result = "crashed"
	elif result == "" and not mission.is_empty():
		result = "not completed"
	HelgaProfile.add_total("sorties", 1)
	HelgaProfile.add_total("flight_s", monitor.airborne_s)
	HelgaProfile.set_record("longest_flight_s", monitor.airborne_s, _where())
	var counts := envelope_counts()
	HelgaProfile.log_sortie({
		"date": HelgaProfile.today(),
		"name": _where(),
		"result": result,
		"flight_s": monitor.airborne_s,
		"max_altitude_m": monitor.max_altitude_m if counts else 0.0,
		"max_mach": monitor.max_mach if counts else 0.0,
		"landings": _safe_landings,
		"touchdown_ms": monitor.last_touchdown.get("sink_ms", -1.0),
	})

func _exit_tree() -> void:
	_log_sortie()

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_log_sortie()

# --- Toast ------------------------------------------------------------------

func _build_toast() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 8
	layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(layer)
	_toast = PanelContainer.new()
	_toast.anchor_left = 0.5
	_toast.anchor_right = 0.5
	_toast.offset_left = -230.0
	_toast.offset_right = 230.0
	_toast.offset_top = 94.0
	_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast.add_theme_stylebox_override("panel", HelgaUiKit.panel_style(0.85))
	_toast.visible = false
	layer.add_child(_toast)
	_toast_label = HelgaUiKit.title("", 15, Color(1.0, 0.85, 0.3))
	_toast.add_child(_toast_label)

func _process(delta: float) -> void:
	if _toast_time > 0.0:
		_toast_time -= delta
		if _toast_time <= 0.0:
			_toast.visible = false
	elif not _toasts.is_empty():
		_toast_label.text = "★ AWARD ★\n" + _toasts.pop_front()
		_toast.visible = true
		_toast_time = 5.0
