class_name HelgaMenuScreens
extends Control
## The main menu's two other screens, built in code: the mission board
## (Flight School and the five tiers of flight tests, with what is locked and
## the best scores) and the awards room (awards, flight records and the
## logbook).

signal fly(mission_id: String)
signal closed

const GREEN := Color(0.4, 1.0, 0.55)
const GOLD := Color(1.0, 0.85, 0.3)
const DIM := Color(1, 1, 1, 0.45)

var _content: VBoxContainer
var _briefing: Label
var _fly_button: Button
var _selected := ""

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.05, 0.07, 0.1, 1.0)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 40)
	add_child(margin)
	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 12)
	margin.add_child(_content)
	visible = false

func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()

func close() -> void:
	visible = false
	closed.emit()

func _clear(heading: String) -> void:
	for child in _content.get_children():
		_content.remove_child(child)
		child.queue_free()
	var top := HBoxContainer.new()
	_content.add_child(top)
	var title := HelgaUiKit.label(heading, 30)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	top.add_child(HelgaUiKit.button("Back", close))
	visible = true

func _scroll(parent: Control) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	parent.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 6)
	scroll.add_child(list)
	return list

func _wrapped(text: String, size: int, color := Color.WHITE) -> Label:
	var label := HelgaUiKit.label(text, size, color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label

# --- Missions ----------------------------------------------------------------

## `school` shows Flight School; otherwise the flight-test programme.
func show_missions(school: bool) -> void:
	_clear("FLIGHT SCHOOL" if school else "FLIGHT TEST PROGRAMME")
	_selected = ""
	var columns := HBoxContainer.new()
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns.add_theme_constant_override("separation", 24)
	_content.add_child(columns)
	var list := _scroll(columns)
	var side := VBoxContainer.new()
	side.custom_minimum_size = Vector2(440.0, 0.0)
	side.add_theme_constant_override("separation", 12)
	columns.add_child(side)
	_briefing = _wrapped("", 17)
	side.add_child(_briefing)
	_fly_button = HelgaUiKit.button("Fly", func() -> void: fly.emit(_selected))
	side.add_child(_fly_button)
	var first: Button = null
	var tiers := [0] if school else [1, 2, 3, 4, 5]
	for tier in tiers:
		var unlocked := HelgaMissionLibrary.is_tier_unlocked(tier)
		var missions := HelgaMissionLibrary.in_tier(tier)
		var head := "%s   %d / %d complete" % [HelgaMissionLibrary.TIER_NAMES[tier].to_upper(),
				HelgaMissionLibrary.completed_in_tier(tier), missions.size()]
		if not unlocked:
			head += "   LOCKED: complete %d of %s" % [HelgaMissionLibrary.in_tier(tier - 1).size() - HelgaMissionLibrary.MAY_SKIP,
					HelgaMissionLibrary.TIER_NAMES[tier - 1]]
		list.add_child(HelgaUiKit.label(head, 18, GOLD if unlocked else DIM))
		for mission in missions:
			var saved := HelgaProfile.mission(mission.id)
			var mark := ""
			if saved.completed:
				mark = "done" if tier == 0 else "%d  %s" % [int(saved.best_score), HelgaUiKit.stars(int(saved.stars))]
			var button := HelgaUiKit.button("%s      %s" % [mission.title, mark], _select.bind(mission.id))
			button.alignment = HORIZONTAL_ALIGNMENT_LEFT
			button.disabled = not unlocked
			button.focus_entered.connect(_select.bind(mission.id))
			list.add_child(button)
			# Start on the first one not yet flown.
			if unlocked and (first == null or (HelgaProfile.is_completed(_selected) and not saved.completed)):
				first = button
				_select(mission.id)
	if first != null:
		first.grab_focus.call_deferred()

func _select(id: String) -> void:
	_selected = id
	var mission := HelgaMissionLibrary.find(id)
	var saved := HelgaProfile.mission(id)
	var lines: Array[String] = [mission.title, "", mission.summary, "", mission.briefing]
	if mission.has("metrics"):
		lines.append("")
		lines.append("Scored on:")
		for metric in mission.metrics:
			lines.append("  %s (full marks %s %s)" % [metric.label, str(metric.best), metric.unit])
	if mission.start.kind == "air":
		lines.append("")
		lines.append("Starts airborne: set the throttle lever near %d%% before you move it." % roundi(mission.start.throttle * 100.0))
	elif mission.start.kind == "orbit":
		lines.append("")
		lines.append("Starts in orbit: have the throttle lever at idle. Any throttle is a burn.")
	if int(saved.attempts) > 0:
		lines.append("")
		lines.append("Flown %d time(s)%s" % [int(saved.attempts), ", best %d" % int(saved.best_score) if saved.completed and mission.tier > 0 else ""])
	_briefing.text = "\n".join(lines)

# --- Awards and records ------------------------------------------------------

func show_awards() -> void:
	_clear("AWARDS AND FLIGHT RECORDS")
	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content.add_child(tabs)
	var awards := _tab(tabs, "Awards")
	var have := 0
	for award in HelgaAwards.AWARDS:
		if HelgaProfile.has_award(award.id):
			have += 1
	awards.add_child(HelgaUiKit.label("%d of %d earned" % [have, HelgaAwards.AWARDS.size()], 18))
	var group := ""
	for award in HelgaAwards.AWARDS:
		if award.group != group:
			group = award.group
			awards.add_child(HelgaUiKit.label(group.to_upper(), 16, GOLD))
		var earned := HelgaProfile.has_award(award.id)
		var text := "%s  %s: %s" % ["★" if earned else "☆", award.name, award.text]
		if earned:
			text += "   (%s)" % HelgaProfile.data().awards[award.id]
		awards.add_child(_wrapped(text, 16, Color.WHITE if earned else DIM))

	var records := _tab(tabs, "Flight records")
	records.add_child(HelgaUiKit.label("Sorties %d    Safe landings %d    Time in the air %s" % [
			int(HelgaProfile.total("sorties")), int(HelgaProfile.total("landings")), _duration(HelgaProfile.total("flight_s"))], 18))
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 36)
	records.add_child(grid)
	for record in HelgaAwards.RECORDS:
		var saved := HelgaProfile.record(record.key)
		grid.add_child(HelgaUiKit.label(record.name, 16))
		grid.add_child(HelgaUiKit.label(record.format % float(saved.value) if not saved.is_empty() else "--", 16, GREEN))
		grid.add_child(HelgaUiKit.label("%s, %s" % [saved.where, saved.date] if not saved.is_empty() else "", 14, DIM))

	var logbook := _tab(tabs, "Logbook")
	var book: Array = HelgaProfile.data().logbook
	if book.is_empty():
		logbook.add_child(HelgaUiKit.label("No sorties logged yet.", 16, DIM))
	for entry in book:
		var line := "%s   %s" % [entry.date, entry.name]
		if entry.result != "":
			line += "  (%s)" % entry.result
		line += "   %s airborne" % _duration(entry.flight_s)
		if entry.max_altitude_m > 0.0:
			line += ", %.1f km, Mach %.2f" % [entry.max_altitude_m / 1000.0, entry.max_mach]
		if entry.landings > 0:
			line += ", touchdown %.2f m/s" % entry.touchdown_ms
		logbook.add_child(_wrapped(line, 15))

func _tab(tabs: TabContainer, tab_name: String) -> VBoxContainer:
	var page := VBoxContainer.new()
	page.name = tab_name
	tabs.add_child(page)
	return _scroll(page)

static func _duration(seconds: float) -> String:
	var s := int(seconds)
	if s >= 3600:
		return "%d h %02d min" % [s / 3600, (s % 3600) / 60]
	return "%d min %02d s" % [s / 60, s % 60]
