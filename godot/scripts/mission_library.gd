class_name HelgaMissionLibrary
extends RefCounted
## Every Flight School lesson and flight-test mission, as data. The mission
## director (mission_director.gd) sets up the start, walks through the
## objectives and scores the result.
##
## A mission:
##   id, title, tier (0 is Flight School), summary, briefing
##   start: {"kind": "stand" | "runway" | "air" | "orbit" | "entry", ...}
##   objectives, in order: {text, hint, and one of
##       "ack": true           the pilot reads it and presses Enter, or
##       "done": func(f, r)    true when achieved; "hold": seconds it must
##                             stay true without a break}
##     "track": {name: [func(f) -> float, "rms" | "max" | "min"]} measured
##       while the objective is current, for the score; "steady": true
##       measures only the hold that passes
##     "enter": func(f, r, director) run when the objective comes up
##   metrics: {label, unit, value: func(f, r), best, worst}: full marks at
##     "best" or better, none at "worst" or worse
##   fails: {text, when: func(f, r)}
## f is the HelgaFlightMonitor; r is the run's scratch Dictionary, holding
## the tracked values by name.
##
## Flight-test missions also lose marks for each radio or ground-rules
## violation ATC logs (comms_controller.gd).

const TIER_NAMES: Array[String] = [
	"Flight School", "Acceptance", "Envelope", "High Speed", "Space", "Graduation",
]
## A tier opens once all but this many of the tier before are complete.
const MAY_SKIP := 1
## A touchdown harder than this breaks the gear.
const GEAR_LIMIT_MS := 4.5
## Final approach air start: 15 km out on the 3 degree path's intercept.
## Trim and throttle hold level flight there (measured), so the aircraft
## doesn't need catching as the mission starts.
const FINAL_15KM := {"kind": "air", "x": 0.0, "z": 16500.0, "altitude": 804.0, "speed": 150.0,
	"pitch": 3.2, "trim": 0.25, "throttle": 0.2, "gear": false, "state": "APPROACH"}
## Test-area air start: 5 km and 200 m/s, trimmed level.
const TEST_AREA := {"kind": "air", "x": 0.0, "z": 20000.0, "altitude": 5000.0, "speed": 200.0,
	"pitch": 3.1, "trim": 0.2, "throttle": 0.255, "gear": false, "state": "CRUISE", "flight_law": true}

static var _all: Array[Dictionary] = []

static func all() -> Array[Dictionary]:
	if _all.is_empty():
		_all.append_array(_school())
		_all.append_array(_acceptance())
		_all.append_array(_envelope())
		_all.append_array(_high_speed())
		_all.append_array(_space())
		_all.append_array(_graduation())
	return _all

static func find(id: String) -> Dictionary:
	for m in all():
		if m.id == id:
			return m
	return {}

static func in_tier(tier: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for m in all():
		if m.tier == tier:
			out.append(m)
	return out

static func completed_in_tier(tier: int) -> int:
	var done := 0
	for m in in_tier(tier):
		if HelgaProfile.is_completed(m.id):
			done += 1
	return done

## Flight School and Acceptance are always open.
static func is_tier_unlocked(tier: int) -> bool:
	if tier <= 1:
		return true
	return is_tier_unlocked(tier - 1) and completed_in_tier(tier - 1) >= in_tier(tier - 1).size() - MAY_SKIP

## The mission after this one, if it is open to fly.
static func next_after(id: String) -> String:
	var missions := all()
	for i in missions.size() - 1:
		if missions[i].id == id:
			var next := missions[i + 1]
			return next.id if is_tier_unlocked(next.tier) else ""
	return ""

static func metric_score(metric: Dictionary, value: float) -> float:
	return clampf((float(metric.worst) - value) / (float(metric.worst) - float(metric.best)), 0.0, 1.0) * 100.0

static func stars_for(score: int) -> int:
	return 3 if score >= 90 else (2 if score >= 75 else 1)

# --- Shared pieces ----------------------------------------------------------

static func _read(text: String, hint: String) -> Dictionary:
	return {"text": text, "hint": hint, "ack": true}

static func _do(text: String, hint: String, done: Callable, hold := 0.0) -> Dictionary:
	return {"text": text, "hint": hint, "done": done, "hold": hold}

static func _checklist() -> Dictionary:
	return _do("Complete the preflight checklist", "Press 1, 2, 3, 4 and 5.",
			func(f, _r): return f.checklist == null or f.checklist.is_complete() or f.state != HelgaFlightComputer.PREFLIGHT)

static func _atis() -> Dictionary:
	return _do("Listen to ATIS", "Tab, then Airfield information. Note the information letter and the altimeter setting.",
			func(f, _r): return f.comms.has_atis or f.comms.taxi_cleared)

static func _altimeter() -> Dictionary:
	return _do("Set the altimeter", "Turn the knob with [ and ] until the setting beside ALT matches the ATIS. Parked, ALT should then read about 4 m.",
			func(f, _r): return f.altimeter == null or f.altimeter.is_set())

static func _taxi_call() -> Dictionary:
	return _do("Call Ground for taxi", "Press T to call, and T again to read the clearance back.",
			func(f, _r): return f.comms.taxi_cleared and not f.comms.has_pending_readback())

static func _hold_short() -> Dictionary:
	var o := _do("Taxi to Alpha 1 and stop short of the runway",
			"Out along the yellow line to Alpha, turn left, east to the end. Steer with the twist or A/D; brake with the trigger or B. Stop before the yellow hold-short lines.",
			func(f, _r): return f.holding_short == "A1" and f.is_stopped())
	o.track = {
		"taxi_speed": [func(f): return f.ground_speed, "max"],
		"taxi_cross": [func(f): return f.taxi_cross_track_m, "rms"],
	}
	return o

static func _departure_call() -> Dictionary:
	return _do("Report holding short, ready for departure", "Press T. Then T again to read back the takeoff clearance.",
			func(f, _r): return f.comms.takeoff_cleared and not f.comms.has_pending_readback())

static func _touchdown(text: String, hint: String) -> Dictionary:
	var o := _do(text, hint, func(f, _r): return f.landings > 0)
	return o

static func _stop_on_runway() -> Dictionary:
	return _do("Brake to a stop on the runway", "Throttle idle, trigger or B for the wheel brakes.",
			func(f, _r): return f.landings > 0 and f.is_stopped() and f.on_runway)

static func _landing_metrics() -> Array:
	return [
		{"label": "Touchdown sink rate", "unit": "m/s", "value": func(f, _r): return f.last_touchdown.get("sink_ms", 9.0), "best": 0.8, "worst": 4.0},
		{"label": "Off the centreline", "unit": "m", "value": func(f, _r): return f.last_touchdown.get("offset_m", 99.0), "best": 2.0, "worst": 20.0},
		{"label": "From the aiming point", "unit": "m",
			"value": func(f, _r): return absf(f.last_touchdown.get("from_threshold_m", 9999.0) - HelgaNavigation.AIM_POINT_M), "best": 80.0, "worst": 600.0},
	]

static func _landing_fails() -> Array:
	return [
		{"text": "The touchdown broke the gear (over %.1f m/s)" % GEAR_LIMIT_MS,
			"when": func(f, _r): return f.landings > 0 and f.last_touchdown.get("sink_ms", 0.0) > GEAR_LIMIT_MS},
		{"text": "Touched down off the runway",
			"when": func(f, _r): return f.landings > 0 and not f.last_touchdown.get("on_runway", true)},
	]

static func _metric(label: String, unit: String, key: String, best: float, worst: float) -> Dictionary:
	return {"label": label, "unit": unit, "value": func(_f, r): return r.get(key, worst), "best": best, "worst": worst}

# --- Flight School ----------------------------------------------------------

static func _school() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	out.append({
		"id": "school_systems", "tier": 0, "title": "1. Cockpit and systems",
		"summary": "Preflight, the flight computers, cameras, skin temperatures, flaps and the radio.",
		"briefing": "Welcome aboard the Starlifter II prototype. You're parked at stand 1. This lesson walks through the systems you'll use on every sortie.",
		"start": {"kind": "stand"},
		"objectives": [
			_read("Meet the flight computers",
				"Helga flies by wire with three flight computers: FC-A is primary, FC-B and FC-C back it up. The phase of flight they agree on shows top left. It reads PREFLIGHT now."),
			_checklist(),
			_do("Change the camera", "Press C. It cycles chase, cockpit, ground tracking, orbit, tower and tower cab.",
				func(f, r): return f.camera_index() != r.get("camera", 0)),
			_do("Hide the skin temperature panel", "Lower left: 19 thermocouples on a planform. Press H.",
				func(f, _r): return f.heat_panel != null and not f.heat_panel.visible),
			_do("Bring the panel back", "Press H again. Amber rings mean 90% of a material's limit; flashing red is over it.",
				func(f, _r): return f.heat_panel != null and f.heat_panel.visible),
			_do("Set takeoff flaps", "Press F once. The slats come out with the flaps; FLP reads 50%.",
				func(f, _r): return f.flap_stage == 1),
			_do("Retract the flaps", "Press F twice more: landing flaps, then up.", func(f, _r): return f.flap_stage == 0),
			_atis(),
			_altimeter(),
			_taxi_call(),
			_read("The radio menu",
				"Tab opens the radio menu: airfield information, radio check, position and vectors, emergency. T stays the quick key for the call or readback that's due. Try Tab after this lesson."),
		],
	})
	out.append({
		"id": "school_ground", "tier": 0, "title": "2. Ground handling and ATC",
		"summary": "Nosewheel steering, brakes, taxiways and the Ground and Tower exchange.",
		"briefing": "Taxi from stand 1 to the Runway 27 holding point and get your takeoff clearance. Keep it under 15 m/s.",
		"start": {"kind": "stand"},
		"objectives": [
			_checklist(),
			_atis(),
			_altimeter(),
			_taxi_call(),
			_do("Start rolling", "A little throttle: 10% is plenty. Then back to idle.", func(f, _r): return f.ground_speed > 3.0),
			_do("Join taxiway Alpha", "Follow the yellow centreline off the apron.",
				func(f, _r): return f.world.x < HelgaAirport.ALPHA_X + 15.0),
			_hold_short(),
			_departure_call(),
		],
	})
	out.append({
		"id": "school_takeoff", "tier": 0, "title": "3. Takeoff and clean-up",
		"summary": "Rotation, gear, flaps, and levelling off.",
		"briefing": "You're lined up on Runway 27. Take off, clean up the aircraft and level at 1,000 m.",
		"start": {"kind": "runway"},
		"objectives": [
			_do("Set takeoff flaps", "Press F once.", func(f, _r): return f.flap_stage == 1),
			_do("Full throttle", "Lever all the way forward, or hold W. The afterburner lights near the stop.",
				func(f, _r): return f.throttle > 0.95),
			_do("Rotate and lift off", "Ease the stick back at 110-130 m/s. Hold the nose around 10 degrees.",
				func(f, _r): return f.airborne),
			_do("Gear up", "Press G with a positive climb.", func(f, _r): return f.gear_up),
			_do("Flaps up", "Press F twice. With takeoff flaps out Helga tops out near 225 m/s, and the nose wants to rise: trim it down.",
				func(f, _r): return f.flap_stage == 0),
			_do("Level off between 900 and 1,100 m for 10 seconds",
				"Throttle back to about 20%. Trim with the stick hat until the V/S stays near zero.",
				func(f, _r): return f.altitude > 900.0 and f.altitude < 1100.0 and absf(f.vertical_speed) < 8.0, 10.0),
		],
	})
	out.append({
		"id": "school_landing", "tier": 0, "title": "4. Approach and landing",
		"summary": "Slow down, configure, fly the ILS and flare.",
		"briefing": "You're 15 km out on final for Runway 27 at 800 m and 150 m/s, about to meet the glide path. The HSI's green needle is the centreline, the diamond on the right the glide path.",
		"start": FINAL_15KM,
		"objectives": [
			_do("Slow below 120 m/s", "Throttle to idle and hold the height. It takes a while: Helga is slippery.",
				func(f, _r): return f.airspeed < 120.0),
			_do("Gear down", "Press G.", func(f, _r): return f.gear_down),
			_do("Landing flaps, 85 to 105 m/s", "Press F twice. Hold about 92 m/s with throttle; steer the path with pitch.",
				func(f, _r): return f.flap_stage == 2 and f.airspeed > 85.0 and f.airspeed < 105.0),
			_do("Report final", "Press T, then read back the landing clearance.", func(f, _r): return f.comms.landing_cleared),
			_touchdown("Land", "Two white and two red on the PAPI is on the path. Start the flare early, about 15 m up."),
			_stop_on_runway(),
		],
		"fails": _landing_fails(),
	})
	out.append({
		"id": "school_rcs", "tier": 0, "title": "5. Reaction jets and the 6DOF ball",
		"summary": "Turning where there's no air, and reading attitude in any direction.",
		"briefing": "300 km up. The control surfaces have nothing to push on: hydrogen-peroxide jets turn you now, from the same stick. The ball right of the attitude indicator reads true in any attitude; its green marker is where you're going.",
		"start": {"kind": "orbit"},
		"objectives": [
			_do("Switch station keeping off", "Press K. Now the jets hold wherever you leave the nose.",
				func(f, _r): return not f.station_keeping_on),
			_do("Roll to at least 30 degrees of bank", "Left or right on the stick commands a roll rate.",
				func(f, _r): return absf(f.bank_deg) > 30.0),
			_do("Let go and settle", "Stick centred, the jets stop the rotation and hold.", func(f, _r): return f.body_rate_dps < 0.3, 3.0),
			_do("Turn tail-first: nose within 10 degrees of retrograde",
				"Yaw with the twist or A/D. Watch the velocity markers on the ball.",
				func(f, _r): return f.retrograde_error_deg < 10.0 and f.body_rate_dps < 1.0, 3.0),
			_do("Come back to prograde, within 5 degrees", "Small inputs: every pulse costs propellant, shown on the RCS line.",
				func(f, _r): return f.prograde_error_deg < 5.0 and f.body_rate_dps < 0.5, 5.0),
		],
	})
	out.append({
		"id": "school_power", "tier": 0, "title": "6. Station keeping and power",
		"summary": "The ABEP ion units, the solar array and the heat shield's ionic-liquid battery.",
		"briefing": "Even at 300 km there's a trace of air, and it slowly drags the orbit down. The ABEP units breathe it and push back.",
		"start": {"kind": "orbit"},
		"objectives": [
			_read("Where the power comes from",
				"The solar array charges the IL BATT line. That battery is the heat shield's own ionic liquid, so station keeping stops short of the last fifth: reentry needs it."),
			_do("Switch station keeping off", "Press K and watch the SK line.", func(f, _r): return not f.station_keeping_on),
			_do("Let it hold the orbit again", "Throttle at idle, then press K.",
				func(f, _r): return f.station_keeping_on and f.station_keeping_engaged),
			_do("Hands off: nose on prograde for 20 seconds", "It swings the nose round by itself. Leave the stick alone.",
				func(f, _r): return f.station_keeping_engaged and f.prograde_error_deg < 5.0, 20.0),
			_read("Day and night",
				"The SUN line counts down to sunset and sunrise. In the Earth's shadow the array gives nothing and the battery carries you until the sun comes up."),
		],
	})
	out.append({
		"id": "school_deorbit", "tier": 0, "title": "7. The way home",
		"summary": "Turn retrograde, burn, and set the periapsis.",
		"briefing": "To come down you burn off speed. Any throttle is a burn in orbit, so keep the lever at idle until you're pointed the right way.",
		"start": {"kind": "orbit"},
		"objectives": [
			_do("Switch station keeping off", "Press K.", func(f, _r): return not f.station_keeping_on),
			_do("Point retrograde within 5 degrees", "Yaw round with the twist or A/D.",
				func(f, _r): return f.retrograde_error_deg < 5.0 and f.body_rate_dps < 1.0, 3.0),
			_do("Burn until the periapsis is below 100 km", "Open the throttle and watch PE on the orbit panel.",
				func(f, _r): return f.periapsis_m < 100000.0),
			_do("Cut the throttle", "Lever to idle, or hold S.", func(f, _r): return f.throttle < 0.02),
			_read("The entry",
				"Below 120 km the flight computer calls REENTRY and shows the corridor: HEAT against the shield's limit, and PROFILE against the planned descent angle. Too shallow skips out; too steep overheats. From orbit Helga holds itself belly-first: pull or push for angle of attack, roll to bank."),
		],
	})
	return out

# --- Tier 1: Acceptance -----------------------------------------------------

static func _acceptance() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	out.append({
		"id": "t1_taxi", "tier": 1, "title": "Taxi acceptance",
		"summary": "Prove the nosewheel steering and brakes, by the book.",
		"briefing": "Test point 101. Get the ATIS and set the altimeter, then taxi from stand 1 to Alpha 1 on the centreline, no faster than 12 m/s, with every radio call made. Marks for tracking, speed and radio discipline.",
		"start": {"kind": "stand"},
		"objectives": [_checklist(), _atis(), _altimeter(), _taxi_call(), _hold_short(), _departure_call()],
		"metrics": [
			_metric("Fastest taxi speed", "m/s", "taxi_speed", 12.0, 22.0),
			_metric("Off the centreline (rms)", "m", "taxi_cross", 2.0, 9.0),
		],
		"fails": [{"text": "Rolled onto the runway", "when": func(f, _r): return f.on_runway}],
	})
	var roll := _do("Take off", "Takeoff flaps (F), full throttle, rotate at 110-130 m/s, and keep it on the centreline.",
			func(f, _r): return f.airborne)
	roll.track = {"roll_cross": [func(f): return absf(f.world.x) if not f.airborne and f.on_runway else NAN, "rms"]}
	var level := _do("Hold 1,000 m, heading 270, for 20 seconds", "Within 50 m and 5 degrees. Trim until the stick can rest.",
			func(f, _r): return absf(f.altitude - 1000.0) < 50.0 and absf(wrapf(f.heading_deg - 270.0, -180.0, 180.0)) < 5.0, 20.0)
	level.steady = true
	level.track = {
		"alt_err": [func(f): return absf(f.altitude - 1000.0), "rms"],
		"hdg_err": [func(f): return absf(wrapf(f.heading_deg - 270.0, -180.0, 180.0)), "rms"],
	}
	out.append({
		"id": "t1_first_flight", "tier": 1, "title": "First flight",
		"summary": "Take off, clean up and hold a test altitude.",
		"briefing": "Test point 102. From Runway 27: take off, gear and flaps up, then stabilise at 1,000 m on the runway heading.",
		"start": {"kind": "runway"},
		"objectives": [
			roll,
			_do("Gear and flaps up", "G, then F until FLP reads 0%.", func(f, _r): return f.gear_up and f.flap_stage == 0),
			level,
		],
		"metrics": [
			_metric("Off the centreline on the roll (rms)", "m", "roll_cross", 2.0, 15.0),
			_metric("Altitude error (rms)", "m", "alt_err", 10.0, 50.0),
			_metric("Heading error (rms)", "deg", "hdg_err", 1.0, 5.0),
		],
	})
	out.append({
		"id": "t1_landing", "tier": 1, "title": "Precision landing",
		"summary": "Fly the approach and put it on the aiming point.",
		"briefing": "Test point 103. 15 km out on final. Configure, report final and land on the aiming point, on the centreline, softly.",
		"start": FINAL_15KM,
		"objectives": [_touchdown("Land on Runway 27", "Gear down, landing flaps, about 92 m/s over the fence."), _stop_on_runway()],
		"metrics": _landing_metrics(),
		"fails": _landing_fails(),
	})
	return out

# --- Tier 2: Envelope -------------------------------------------------------

static func _test_point(speed: float) -> Dictionary:
	var o := _do("Hold 5,000 m and %d m/s for 30 seconds" % int(speed), "Within 50 m and 5 m/s, without a break.",
			func(f, _r): return absf(f.altitude - 5000.0) < 50.0 and absf(f.airspeed - speed) < 5.0, 30.0)
	o.steady = true
	o.track = {
		"alt_err_%d" % int(speed): [func(f): return absf(f.altitude - 5000.0), "rms"],
		"spd_err_%d" % int(speed): [func(f): return absf(f.airspeed - speed), "rms"],
	}
	return o

static func _envelope() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var accelerate := _do("Accelerate to 80 m/s", "Takeoff flaps and full throttle. Don't rotate.", func(f, _r): return f.ground_speed >= 80.0)
	var abort := _do("ABORT: stop on the runway", "Throttle idle, full brakes. The spoilers rise by themselves.",
			func(f, _r): return f.is_stopped() and f.on_runway)
	abort.enter = func(f, _r, director): director.radio("TOWER", "Helga, Tower, abort takeoff, vehicle on the runway.", f)
	abort.track = {
		"abort_peak": [func(f): return f.ground_speed, "max"],
		"abort_cross": [func(f): return absf(f.world.x), "max"],
		"abort_distance": [func(f): return (HelgaAirport.RUNWAY_HALF_LENGTH - 50.0) - f.world.z, "max"],
	}
	out.append({
		"id": "t2_abort", "tier": 2, "title": "Rejected takeoff",
		"summary": "Stop from high speed on the remaining runway.",
		"briefing": "Test point 201. Start the takeoff roll. Tower will call the abort at 80 m/s: stop on the runway.",
		"start": {"kind": "runway"},
		"objectives": [accelerate, abort],
		"metrics": [
			_metric("Peak speed after the call", "m/s", "abort_peak", 88.0, 105.0),
			_metric("Runway used", "m", "abort_distance", 1700.0, 2900.0),
			_metric("Furthest off the centreline", "m", "abort_cross", 4.0, 25.0),
		],
		"fails": [
			{"text": "Left the ground", "when": func(f, _r): return f.airborne},
			{"text": "Ran off the runway", "when": func(f, _r): return f.ground_speed > 3.0 and not f.on_runway},
		],
	})
	out.append({
		"id": "t2_test_points", "tier": 2, "title": "Stabilised test points",
		"summary": "Hold height and speed to tolerance, then do it slower.",
		"briefing": "Test points 202 and 203. In the test area at 5,000 m: stabilise at 200 m/s, then at 170 m/s. Flight-test data is only good if you hold still.",
		"start": TEST_AREA,
		"objectives": [_test_point(200.0), _test_point(170.0)],
		"metrics": [
			_metric("Altitude error at 200 m/s (rms)", "m", "alt_err_200", 8.0, 50.0),
			_metric("Speed error at 200 m/s (rms)", "m/s", "spd_err_200", 0.8, 5.0),
			_metric("Altitude error at 170 m/s (rms)", "m", "alt_err_170", 8.0, 50.0),
			_metric("Speed error at 170 m/s (rms)", "m/s", "spd_err_170", 0.8, 5.0),
		],
	})
	var turn := _do("Turn a full circle at 45 degrees of bank", "Roll to 45 (35 to 55 counts), pull gently to hold 5,000 m, add power. Roll out after 360 degrees.",
			func(_f, r): return absf(r.get("turned", 0.0)) >= 360.0)
	turn.track = {
		"turn_alt": [func(f): return absf(f.altitude - 5000.0) if absf(f.bank_deg) > 35.0 else NAN, "rms"],
		"turn_bank": [func(f): return absf(absf(f.bank_deg) - 45.0) if absf(f.bank_deg) > 35.0 else NAN, "rms"],
	}
	turn.tick = func(f, r, _delta):
		var step := wrapf(f.heading_deg - r.get("last_heading", f.heading_deg), -180.0, 180.0)
		r["last_heading"] = f.heading_deg
		if absf(f.bank_deg) > 35.0 and absf(f.bank_deg) < 55.0:
			r["turned"] = r.get("turned", 0.0) + step
	out.append({
		"id": "t2_steep_turn", "tier": 2, "title": "Steep turn",
		"summary": "A full 45-degree turn without gaining or losing height.",
		"briefing": "Test point 204. From 5,000 m and 200 m/s, fly 360 degrees at 45 degrees of bank, left or right.",
		"start": TEST_AREA,
		"objectives": [turn],
		"metrics": [
			_metric("Altitude error (rms)", "m", "turn_alt", 20.0, 150.0),
			_metric("Bank error (rms)", "deg", "turn_bank", 2.0, 10.0),
		],
		"fails": [{"text": "Lost more than 500 m", "when": func(f, _r): return f.altitude < 4500.0}],
	})
	var approach := _do("Fly the approach", "Gear down, landing flaps, on the glide path. Tower may have other ideas.",
			func(f, _r): return f.world.z - HelgaAirport.RUNWAY_HALF_LENGTH < 2500.0 and f.gear_down and f.airborne)
	var around := _do("GO AROUND: climb to 400 m, gear up", "Full throttle, pitch up, gear up, then flaps up in stages. Hold heading 270.",
			func(f, _r): return f.altitude > 400.0 and f.gear_up)
	around.enter = func(f, r, director):
		r["call_height"] = f.height
		director.radio("TOWER", "Helga, Tower, go around, I say again, go around, vehicle on the runway.", f)
	around.track = {
		"low": [func(f): return f.height, "min"],
		"around_hdg": [func(f): return absf(wrapf(f.heading_deg - 270.0, -180.0, 180.0)), "rms"],
	}
	out.append({
		"id": "t2_go_around", "tier": 2, "title": "Go-around",
		"summary": "A late wave-off on short final.",
		"briefing": "Test point 205. Fly a normal approach. If Tower sends you around, do it at once and lose as little height as you can.",
		"start": FINAL_15KM,
		"objectives": [approach, around],
		"metrics": [
			{"label": "Height lost after the call", "unit": "m", "value": func(_f, r): return maxf(r.get("call_height", 0.0) - r.get("low", 0.0), 0.0), "best": 15.0, "worst": 80.0},
			_metric("Heading error (rms)", "deg", "around_hdg", 2.0, 12.0),
		],
		"fails": [{"text": "Touched the ground", "when": func(f, _r): return f.landings > 0}],
	})
	return out

# --- Tier 3: High speed -----------------------------------------------------

static func _high_speed() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var dash := _do("Mach 1.5 between 8,000 and 12,000 m for 10 seconds", "Full throttle, climb around 8 to 10 degrees of pitch, then ease off the climb in the band.",
			func(f, _r): return f.mach >= 1.5 and f.altitude > 8000.0 and f.altitude < 12000.0, 10.0)
	out.append({
		"id": "t3_supersonic", "tier": 3, "title": "Supersonic dash",
		"summary": "Through the barrier and onto a test point.",
		"briefing": "Test point 301. From 5,000 m, reach Mach 1.5 and stabilise in the 8 to 12 km block. Marks for time and for flying it smoothly.",
		"start": TEST_AREA,
		"objectives": [dash],
		"metrics": [
			{"label": "Time to complete", "unit": "s", "value": func(f, _r): return f.time, "best": 120.0, "worst": 300.0},
			{"label": "Peak g", "unit": "g", "value": func(f, _r): return f.max_g, "best": 1.6, "worst": 3.0},
		],
	})
	var survey := _do("Hold above Mach 3 for 20 seconds, skin under 80% of limit", "Climb as you accelerate: thin air heats less. Watch the temperature panel (H).",
			func(f, _r): return f.mach >= 3.0 and f.skin_fraction < 0.8, 20.0)
	out.append({
		"id": "t3_thermal", "tier": 3, "title": "Thermal survey",
		"summary": "Mach 3 with an eye on the skin temperatures.",
		"briefing": "Test point 302. Take Helga past Mach 3 without running any sensor above 80% of its material limit.",
		"start": TEST_AREA,
		"objectives": [survey],
		"metrics": [
			{"label": "Hottest sensor, share of limit", "unit": "%", "value": func(f, _r): return f.peak_skin_fraction * 100.0, "best": 30.0, "worst": 70.0},
			{"label": "Time to complete", "unit": "s", "value": func(f, _r): return f.time, "best": 260.0, "worst": 500.0},
		],
		"fails": [{"text": "A skin sensor passed its material limit", "when": func(f, _r): return f.skin_fraction >= 1.0}],
	})
	var short_fails := _landing_fails()
	short_fails.append({"text": "Rolled past the 2,000 m mark",
			"when": func(f, _r): return f.landings > 0 and HelgaAirport.RUNWAY_HALF_LENGTH - f.world.z > 2000.0})
	var short_metrics := _landing_metrics()
	short_metrics.append({"label": "Stopped this far past the threshold", "unit": "m",
			"value": func(f, _r): return HelgaAirport.RUNWAY_HALF_LENGTH - f.world.z, "best": 1400.0, "worst": 2000.0})
	var offset_start := FINAL_15KM.duplicate()
	offset_start.x = 600.0
	out.append({
		"id": "t3_short_field", "tier": 3, "title": "Offset short-field landing",
		"summary": "Capture the centreline from the side, then stop short.",
		"briefing": "Test point 303. You start 600 m right of the centreline. Intercept it, land, and stop within 2,000 m of the threshold.",
		"start": offset_start,
		"objectives": [_touchdown("Intercept and land", "Turn left toward the green needle, early and gently."), _stop_on_runway()],
		"metrics": short_metrics,
		"fails": short_fails,
	})
	return out

# --- Tier 4: Space ----------------------------------------------------------

static func _point(text: String, retrograde: bool, key: String) -> Dictionary:
	var error := func(f): return f.retrograde_error_deg if retrograde else f.prograde_error_deg
	var o := _do(text, "Within 2 degrees, rates under 0.5 deg/s, for 10 seconds.",
			func(f, _r): return error.call(f) < 2.0 and f.body_rate_dps < 0.5, 10.0)
	o.steady = true
	o.track = {key: [func(f): return error.call(f), "rms"]}
	return o

static func _orbit_prep() -> Array:
	return [_do("Station keeping off", "Press K.", func(f, _r): return not f.station_keeping_on)]

static func _space() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var pointing := _orbit_prep()
	pointing.append(_point("Hold retrograde", true, "point_retro"))
	pointing.append(_point("Hold prograde", false, "point_pro"))
	out.append({
		"id": "t4_pointing", "tier": 4, "title": "Pointing accuracy",
		"summary": "Hold the nose where the sensors need it, on a propellant budget.",
		"briefing": "Test point 401. Point retrograde, then prograde, and hold each. Propellant is the mark of a good pilot.",
		"start": {"kind": "orbit"},
		"objectives": pointing,
		"metrics": [
			_metric("Retrograde error (rms)", "deg", "point_retro", 0.5, 2.0),
			_metric("Prograde error (rms)", "deg", "point_pro", 0.5, 2.0),
			{"label": "Jet propellant used", "unit": "kg", "value": func(f, r): return r.get("propellant_start", 0.0) - f.rcs_propellant_kg, "best": 12.0, "worst": 60.0},
		],
	})
	var raise := _orbit_prep()
	raise.append(_do("Point prograde within 3 degrees", "Stick and twist.", func(f, _r): return f.prograde_error_deg < 3.0 and f.body_rate_dps < 1.0, 2.0))
	var burn := _do("Raise the apoapsis to 320 km, then cut the throttle", "A short burn: about 5 m/s. Use a little throttle near the end. Within 2 km.",
			func(f, _r): return f.throttle < 0.01 and absf(f.apoapsis_m - 320000.0) < 2000.0, 3.0)
	burn.track = {"burn_point": [func(f): return f.prograde_error_deg if f.throttle > 0.01 else NAN, "rms"]}
	raise.append(burn)
	out.append({
		"id": "t4_raise", "tier": 4, "title": "Orbit raise",
		"summary": "A precise prograde burn.",
		"briefing": "Test point 402. Raise the far side of the orbit to 320 km.",
		"start": {"kind": "orbit"},
		"objectives": raise,
		"metrics": [
			{"label": "Apoapsis error", "unit": "km", "value": func(f, _r): return absf(f.apoapsis_m - 320000.0) / 1000.0, "best": 0.3, "worst": 2.0},
			_metric("Pointing error while burning (rms)", "deg", "burn_point", 0.8, 4.0),
		],
		"fails": [{"text": "Apoapsis went past 340 km", "when": func(f, _r): return f.apoapsis_m > 340000.0}],
	})
	var deorbit := _orbit_prep()
	deorbit.append(_do("Point retrograde within 3 degrees", "Yaw round.", func(f, _r): return f.retrograde_error_deg < 3.0 and f.body_rate_dps < 1.0, 2.0))
	var retro := _do("Set the periapsis to 60 km, then cut the throttle", "Within 5 km. Ease off as PE comes down.",
			func(f, _r): return f.throttle < 0.01 and absf(f.periapsis_m - 60000.0) < 5000.0, 3.0)
	retro.track = {"retro_point": [func(f): return f.retrograde_error_deg if f.throttle > 0.01 else NAN, "rms"]}
	deorbit.append(retro)
	out.append({
		"id": "t4_deorbit", "tier": 4, "title": "Deorbit burn",
		"summary": "Put the periapsis exactly where entry planning wants it.",
		"briefing": "Test point 403. Burn retrograde until the periapsis is 60 km.",
		"start": {"kind": "orbit"},
		"objectives": deorbit,
		"metrics": [
			{"label": "Periapsis error", "unit": "km", "value": func(f, _r): return absf(f.periapsis_m - 60000.0) / 1000.0, "best": 1.0, "worst": 5.0},
			_metric("Pointing error while burning (rms)", "deg", "retro_point", 0.8, 4.0),
		],
		"fails": [{"text": "Periapsis went below 30 km", "when": func(f, _r): return f.periapsis_m < 30000.0}],
	})
	return out

# --- Tier 5: Graduation -----------------------------------------------------

static func _graduation() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var corridor := _do("Fly the corridor down to 20 km and below 900 m/s", "Hold a descent of about 3 to 6 degrees (PROFILE on the entry panel). Roll to point the lift down if it tries to level off.",
			func(f, _r): return f.altitude < 20000.0 and f.airspeed < 900.0)
	corridor.track = {
		"entry_heat": [func(f): return f.heat_flux_ratio * 100.0, "max"],
		"entry_plan": [func(f): return absf(f.plan_deviation_deg), "rms"],
		"entry_g": [func(f): return f.g_load if f.time > 1.0 and f.altitude < 30000.0 else 1.0, "max"],
	}
	out.append({
		"id": "t5_entry", "tier": 5, "title": "Hypersonic entry",
		"summary": "The terminal entry corridor, from 55 km and 2.8 km/s.",
		"briefing": "Test point 501. You're at 55 km, 2,800 m/s, descending. Stay between skipping and burning and arrive subsonic-bound at 20 km.",
		"start": {"kind": "entry", "altitude": 55000.0, "speed": 2800.0, "gamma": -4.0},
		"objectives": [corridor],
		"metrics": [
			_metric("Peak heat flux, share of limit", "%", "entry_heat", 20.0, 60.0),
			_metric("Off the planned descent angle (rms)", "deg", "entry_plan", 1.0, 4.0),
			_metric("Peak g", "g", "entry_g", 3.0, 6.0),
		],
		"fails": [{"text": "Skipped back out", "when": func(f, _r): return f.altitude > 70000.0}],
	})
	var away := _do("Take off and clean up", "Flaps, full throttle, rotate, gear and flaps up.",
			func(f, _r): return f.airborne and f.gear_up and f.flap_stage == 0)
	var outbound := _do("Fly out to 12 km east of the field, around 800 m", "Climb out, turn back to heading 090 (the HSI's cyan needle points home) and pass the runway wide.",
			func(f, _r): return f.world.z > 13500.0)
	var home := _do("Turn final and report", "Turn onto 270, intercept the green needle, press T.", func(f, _r): return f.comms.landing_cleared)
	var park := _do("Taxi back to stand 1 and stop", "Leave the runway by a connector, then Alpha to the apron.",
			func(f, _r): return Vector2(f.world.x - HelgaAirport.STAND.x, f.world.z - HelgaAirport.STAND.z).length() < 25.0 and f.is_stopped())
	var sortie_fails := _landing_fails()
	out.append({
		"id": "t5_sortie", "tier": 5, "title": "The full sortie",
		"summary": "Stand to stand: every phase, every call.",
		"briefing": "Test point 502. Preflight, taxi, take off, fly a wide circuit, land and taxi back to stand 1.",
		"start": {"kind": "stand"},
		"objectives": [_checklist(), _atis(), _altimeter(), _taxi_call(), _hold_short(), _departure_call(), away, outbound, home,
			_touchdown("Land", "As you've done before."), park],
		"metrics": [
			_metric("Off the taxi centreline (rms)", "m", "taxi_cross", 2.0, 9.0),
		] + _landing_metrics(),
		"fails": sortie_fails,
	})
	var degraded := FINAL_15KM.duplicate()
	degraded.merge({"x": 3000.0, "z": 25000.0, "altitude": 1500.0, "throttle_limit": 0.3}, true)
	var emergency_metrics := _landing_metrics()
	out.append({
		"id": "t5_emergency", "tier": 5, "title": "Degraded propulsion",
		"summary": "Bring her home on 30% thrust.",
		"briefing": "Test point 503. Propulsion controller fault: you have 30% throttle at most, and you're offset 3 km at 1,500 m. Declare an emergency (Tab) and land.",
		"start": degraded,
		"objectives": [
			_do("Declare an emergency", "Tab, then choose Declare emergency.", func(f, _r): return f.comms.emergency),
			_touchdown("Intercept the final and land", "Energy is everything: don't get slow and low."),
			_stop_on_runway(),
		],
		"metrics": emergency_metrics,
		"fails": _landing_fails(),
	})
	return out
