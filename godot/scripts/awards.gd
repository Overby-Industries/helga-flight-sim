class_name HelgaAwards
extends RefCounted
## The awards (achievements) and the flight records: what each is called and
## how it is shown. award_tracker.gd decides when they are earned.

const AWARDS: Array[Dictionary] = [
	{"id": "rolling", "group": "First steps", "name": "Wheels Turning", "text": "Taxi Helga under its own power."},
	{"id": "first_flight", "group": "First steps", "name": "First Flight", "text": "Lift off the runway."},
	{"id": "first_landing", "group": "First steps", "name": "Down and Safe", "text": "Land on the runway and stop."},
	{"id": "flight_school", "group": "First steps", "name": "Rated on Type", "text": "Complete every Flight School lesson."},

	{"id": "greaser", "group": "Airmanship", "name": "Greaser", "text": "Touch down on the runway at under 0.8 m/s."},
	{"id": "centreline", "group": "Airmanship", "name": "On the Paint", "text": "Touch down within 2 m of the centreline."},
	{"id": "by_the_book", "group": "Airmanship", "name": "By the Book", "text": "Taxi, take off, land: every call made, every readback given, no tower warnings."},
	{"id": "mayday", "group": "Airmanship", "name": "Equipment Standing By", "text": "Declare an emergency, then land safely."},
	{"id": "ten_landings", "group": "Airmanship", "name": "Line Pilot", "text": "Make ten safe landings."},

	{"id": "supersonic", "group": "Envelope", "name": "Through the Barrier", "text": "Pass Mach 1."},
	{"id": "mach3", "group": "Envelope", "name": "Blackbird Country", "text": "Pass Mach 3."},
	{"id": "mach5", "group": "Envelope", "name": "Hypersonic", "text": "Pass Mach 5."},
	{"id": "high_30", "group": "Envelope", "name": "Dark Sky", "text": "Climb above 30 km from the ground."},
	{"id": "karman", "group": "Envelope", "name": "Astronaut Wings", "text": "Climb above 100 km from the ground."},

	{"id": "rcs", "group": "Space", "name": "On the Jets", "text": "Fly the reaction control jets."},
	{"id": "station", "group": "Space", "name": "Holding Station", "text": "Let the ABEP units hold the orbit."},
	{"id": "sunrise", "group": "Space", "name": "Orbital Sunrise", "text": "Come out of the Earth's shadow into sunlight."},
	{"id": "entry", "group": "Space", "name": "Through the Fire", "text": "Complete a hypersonic entry mission."},

	{"id": "tier1", "group": "Programme", "name": "Airframe Accepted", "text": "Complete every Acceptance mission."},
	{"id": "tier2", "group": "Programme", "name": "Envelope Expanded", "text": "Complete every Envelope mission."},
	{"id": "tier3", "group": "Programme", "name": "Fast and Hot", "text": "Complete every High Speed mission."},
	{"id": "tier4", "group": "Programme", "name": "Orbit Qualified", "text": "Complete every Space mission."},
	{"id": "tier5", "group": "Programme", "name": "Chief Test Pilot", "text": "Complete every Graduation mission."},
	{"id": "gold", "group": "Programme", "name": "Precision", "text": "Score 90 or better on a mission."},
	{"id": "all_gold", "group": "Programme", "name": "Flawless Programme", "text": "Score 90 or better on every mission."},
]

## key: stored name; format: how the value reads; lower: smaller is better.
const RECORDS: Array[Dictionary] = [
	{"key": "max_mach", "name": "Fastest", "format": "Mach %.2f", "lower": false},
	{"key": "max_altitude_m", "name": "Highest", "format": "%.0f m", "lower": false},
	{"key": "max_g", "name": "Most g", "format": "%.2f g", "lower": false},
	{"key": "touchdown_sink_ms", "name": "Softest touchdown", "format": "%.2f m/s", "lower": true},
	{"key": "touchdown_offset_m", "name": "Closest to the centreline", "format": "%.1f m", "lower": true},
	{"key": "longest_flight_s", "name": "Longest flight", "format": "%.0f s", "lower": false},
	{"key": "peak_skin_percent", "name": "Hottest skin survived", "format": "%.0f%% of limit", "lower": false},
]

static func award(id: String) -> Dictionary:
	for a in AWARDS:
		if a.id == id:
			return a
	return {}
