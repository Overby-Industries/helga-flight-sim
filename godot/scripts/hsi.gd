class_name HelgaHsi
extends Control
## The HUD's horizontal situation indicator. A heading-up compass card with,
## for Runway 27 (see navigation.gd):
##  * the course arrow, whose middle section slides sideways as the localizer
##    needle (two dots a side; the outer dot is full scale) with a TO/FROM
##    triangle;
##  * the glideslope diamond on the right edge, on approach;
##  * a cyan needle pointing to the field, with its distance and bearing.

const CARD_RADIUS := 90.0
const DOT_SPACING := 20.0
const CARD := Color(0.07, 0.08, 0.1, 0.85)
const LINES := Color.WHITE
const COURSE := Color(0.4, 1.0, 0.55)
const FIELD := Color(0.35, 0.9, 1.0)
const SYMBOL := Color(1.0, 0.82, 0.1)
const CARD_LABELS: Array[String] = ["N", "3", "6", "E", "12", "15", "S", "21", "24", "W", "30", "33"]

var heading_deg := 0.0
var solution := HelgaNavigation.solve(Vector3.ZERO)

func set_values(heading: float, nav: Dictionary) -> void:
	heading_deg = heading
	solution = nav
	queue_redraw()

## Sideways offset of the localizer needle in the course arrow's own frame:
## left of center when the aircraft is right of the centreline.
func needle_offset() -> float:
	var share := float(solution.localizer_deg) / HelgaNavigation.LOCALIZER_FULL_DEG
	return -clampf(share, -1.0, 1.0) * 2.0 * DOT_SPACING

## Downward offset of the glideslope diamond: below center when too high.
func glide_offset() -> float:
	var share := float(solution.glideslope_deg) / HelgaNavigation.GLIDESLOPE_FULL_DEG
	return clampf(share, -1.0, 1.0) * 2.0 * DOT_SPACING

func _draw() -> void:
	var center := size / 2.0
	var font := get_theme_default_font()
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.45))

	# The card turns so that the heading is at the top.
	draw_circle(center, CARD_RADIUS, CARD)
	draw_set_transform(center, deg_to_rad(-heading_deg))
	for mark in range(0, 360, 5):
		var direction := Vector2.from_angle(deg_to_rad(mark - 90.0))
		var length := 8.0 if mark % 10 == 0 else 4.0
		draw_line(direction * CARD_RADIUS, direction * (CARD_RADIUS - length), LINES, 1.2)
	for i in CARD_LABELS.size():
		draw_set_transform(center, deg_to_rad(i * 30.0 - heading_deg))
		draw_string(font, Vector2(-14.0, -CARD_RADIUS + 22.0), CARD_LABELS[i], HORIZONTAL_ALIGNMENT_CENTER, 28.0, 14, LINES)

	# The bearing needle toward the field.
	var away := float(solution.field_distance_m) >= HelgaNavigation.FIELD_BEARING_MIN_M
	if away:
		draw_set_transform(center, deg_to_rad(solution.field_bearing_deg - heading_deg))
		draw_line(Vector2(0, -CARD_RADIUS + 1.0), Vector2(0, -52.0), FIELD, 2.0)
		draw_colored_polygon(PackedVector2Array([Vector2(0, -CARD_RADIUS), Vector2(-5, -CARD_RADIUS + 11.0),
				Vector2(5, -CARD_RADIUS + 11.0)]), FIELD)
		draw_line(Vector2(0, 52.0), Vector2(0, CARD_RADIUS - 1.0), FIELD, 2.0)

	# Course arrow, localizer needle, dots and TO/FROM.
	draw_set_transform(center, deg_to_rad(HelgaNavigation.RUNWAY_HEADING_DEG - heading_deg))
	for dot in [-2, -1, 1, 2]:
		draw_arc(Vector2(dot * DOT_SPACING, 0.0), 2.5, 0.0, TAU, 12, LINES, 1.2)
	draw_line(Vector2(0, -62.0), Vector2(0, -40.0), COURSE, 3.0)
	draw_colored_polygon(PackedVector2Array([Vector2(0, -68.0), Vector2(-7, -56.0), Vector2(7, -56.0)]), COURSE)
	draw_line(Vector2(0, 40.0), Vector2(0, 62.0), COURSE, 3.0)
	var x := needle_offset()
	draw_line(Vector2(x, -37.0), Vector2(x, 37.0), COURSE, 3.0)
	var tip := -26.0 if solution.to_field else 26.0
	var base := tip + (9.0 if solution.to_field else -9.0)
	draw_colored_polygon(PackedVector2Array([Vector2(13, tip), Vector2(8, base), Vector2(18, base)]), LINES)

	# The aircraft, and the lubber line with the heading above the card.
	draw_set_transform(center)
	draw_line(Vector2(0, -9), Vector2(0, 11), SYMBOL, 3.0)
	draw_line(Vector2(-11, 0), Vector2(11, 0), SYMBOL, 3.0)
	draw_line(Vector2(-5, 9), Vector2(5, 9), SYMBOL, 2.0)
	draw_colored_polygon(PackedVector2Array([Vector2(-6, -CARD_RADIUS - 6.0), Vector2(6, -CARD_RADIUS - 6.0),
			Vector2(0, -CARD_RADIUS + 4.0)]), SYMBOL)
	draw_set_transform(Vector2.ZERO)
	draw_rect(Rect2(center.x - 22.0, 0.0, 44.0, 15.0), Color.BLACK)
	draw_string(font, Vector2(center.x - 22.0, 12.0), HelgaNavigation.bearing_text(heading_deg), HORIZONTAL_ALIGNMENT_CENTER, 44.0, 13, LINES)

	# Corners: the course, and the distance and bearing to the field.
	_label(font, Vector2(4.0, 13.0), "RWY %s" % HelgaNavigation.RUNWAY_NAME, COURSE)
	_label(font, Vector2(4.0, 27.0), "CRS %s" % HelgaNavigation.bearing_text(HelgaNavigation.RUNWAY_HEADING_DEG), COURSE)
	var km := float(solution.field_distance_m) / 1000.0
	_label(font, Vector2(4.0, size.y - 6.0), ("%.1f km" if km < 100.0 else "%.0f km") % km, FIELD)
	var bearing := "BRG %s" % (HelgaNavigation.bearing_text(solution.field_bearing_deg) if away else "---")
	_label(font, Vector2(size.x - 4.0 - font.get_string_size(bearing, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x, size.y - 6.0), bearing, FIELD)

	if solution.glideslope_valid:
		var at := size.x - 9.0
		for dot in [-2, -1, 1, 2]:
			draw_arc(Vector2(at, center.y + dot * DOT_SPACING), 2.5, 0.0, TAU, 12, LINES, 1.2)
		draw_line(Vector2(at - 6.0, center.y), Vector2(at + 6.0, center.y), LINES, 1.5)
		var y := center.y + glide_offset()
		draw_colored_polygon(PackedVector2Array([Vector2(at, y - 7.0), Vector2(at + 6.0, y),
				Vector2(at, y + 7.0), Vector2(at - 6.0, y)]), COURSE)
		_label(font, Vector2(size.x - 20.0, center.y - 50.0), "GS", COURSE)

	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.9), false, 3.0)

func _label(font: Font, at: Vector2, text: String, color: Color) -> void:
	draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 4, Color.BLACK)
	draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, color)
