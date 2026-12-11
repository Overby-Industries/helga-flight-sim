class_name HelgaProfile
extends RefCounted
## The test pilot's saved career: mission results, awards, flight records
## and the logbook, in user://profile.json. Everything is static, so the
## menu and the flight share one copy.
##
## Test runs pass `-- --profile=<file>` so they never write into the
## player's own profile. (A script outside the project that sets a static
## var does not reliably keep it, hence the command line.)

const VERSION := 1
const LOGBOOK_LIMIT := 100
const DEFAULT_PATH := "user://profile.json"
const PATH_ARGUMENT := "--profile="

static var path := ""
static var _data: Dictionary = {}
static var _loaded := false

static func _blank() -> Dictionary:
	return {
		"version": VERSION,
		"missions": {}, # id -> {completed, best_score, stars, attempts}
		"awards": {}, # id -> date unlocked
		"records": {}, # key -> {value, date, where}
		"totals": {"sorties": 0, "landings": 0, "flight_s": 0.0},
		"logbook": [], # newest first
	}

static func data() -> Dictionary:
	if not _loaded:
		load_profile()
	return _data

static func _default_path() -> String:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with(PATH_ARGUMENT):
			return argument.trim_prefix(PATH_ARGUMENT)
	return DEFAULT_PATH

static func load_profile() -> void:
	if path == "":
		path = _default_path()
	_loaded = true
	_data = _blank()
	if not FileAccess.file_exists(path):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		# Keep the unreadable file rather than overwrite a career with a blank.
		DirAccess.copy_absolute(path, path + ".bad")
		push_warning("Profile %s was unreadable; saved a copy as %s.bad and started a new one." % [path, path])
		return
	for key in _data:
		var value: Variant = parsed.get(key)
		if typeof(value) == typeof(_data[key]):
			_data[key] = value
	for key in _blank().totals:
		if not _data.totals.has(key):
			_data.totals[key] = _blank().totals[key]

static func save() -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_warning("Could not save the profile to %s." % path)
		return
	file.store_string(JSON.stringify(data(), "\t"))

## Forgets what is in memory, so the next use reads the file again.
static func reload() -> void:
	_loaded = false

static func today() -> String:
	return Time.get_date_string_from_system()

# --- Missions --------------------------------------------------------------

static func mission(id: String) -> Dictionary:
	return data().missions.get(id, {"completed": false, "best_score": 0, "stars": 0, "attempts": 0})

static func is_completed(id: String) -> bool:
	return bool(mission(id).get("completed", false))

static func record_attempt(id: String) -> void:
	var entry := mission(id).duplicate()
	entry.attempts = int(entry.attempts) + 1
	data().missions[id] = entry
	save()

## Returns true when this beats the best score so far.
static func record_result(id: String, score: int, stars: int) -> bool:
	var entry := mission(id).duplicate()
	var better := not bool(entry.completed) or score > int(entry.best_score)
	entry.completed = true
	if better:
		entry.best_score = score
		entry.stars = stars
	data().missions[id] = entry
	save()
	return better

# --- Awards ----------------------------------------------------------------

static func has_award(id: String) -> bool:
	return data().awards.has(id)

## Returns true the first time.
static func unlock(id: String) -> bool:
	if has_award(id):
		return false
	data().awards[id] = today()
	save()
	return true

# --- Records ---------------------------------------------------------------

static func record(key: String) -> Dictionary:
	return data().records.get(key, {})

## Keeps `value` if it beats the standing record. Returns true if it did.
## Not saved to disk until save(), since records move every tick of a climb.
static func set_record(key: String, value: float, where: String, lower_is_better := false) -> bool:
	var standing := record(key)
	if not standing.is_empty():
		var old := float(standing.value)
		if value >= old if lower_is_better else value <= old:
			return false
	data().records[key] = {"value": value, "date": today(), "where": where}
	return true

static func add_total(key: String, amount: float) -> void:
	data().totals[key] = float(data().totals.get(key, 0.0)) + amount

static func total(key: String) -> float:
	return float(data().totals.get(key, 0.0))

static func log_sortie(entry: Dictionary) -> void:
	var book: Array = data().logbook
	book.push_front(entry)
	while book.size() > LOGBOOK_LIMIT:
		book.pop_back()
	save()
