class_name HelgaCompassTape
extends Control
## The HUD's compass: a strip of headings sliding past a fixed mark, 45
## degrees each side, with a diamond showing where the field is (held at the
## edge when it is out of view).

const SPAN_DEG := 45.0 ## shown each side of the heading
const CARDINALS := {0: "N", 90: "E", 180: "S", 270: "W"}
const LINES := Color.WHITE
const MARK := Color(1.0, 0.82, 0.1)
const FIELD := Color(0.35, 0.9, 1.0)

var heading_deg := 0.0
var field_bearing_deg := 0.0
var field_shown := false

func set_values(heading: float, field_bearing: float, show_field: bool) -> void:
	if absf(heading - heading_deg) > 0.05 or absf(field_bearing - field_bearing_deg) > 0.05 or show_field != field_shown:
		heading_deg = heading
		field_bearing_deg = field_bearing
		field_shown = show_field
		queue_redraw()

## Horizontal position on the strip of a compass bearing.
func x_of(bearing: float) -> float:
	return size.x / 2.0 + wrapf(bearing - heading_deg, -180.0, 180.0) * size.x / (2.0 * SPAN_DEG)

func _draw() -> void:
	var font := get_theme_default_font()
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.45))
	var first := int(floorf((heading_deg - SPAN_DEG) / 5.0)) * 5
	for step in range(first, first + int(2.0 * SPAN_DEG) + 10, 5):
		var x := x_of(step)
		if x < 0.0 or x > size.x:
			continue
		var mark := posmod(step, 360)
		draw_line(Vector2(x, 0.0), Vector2(x, 10.0 if mark % 15 == 0 else 6.0), LINES, 1.5)
		if mark % 15 == 0:
			var text: String = CARDINALS.get(mark, "%03d" % mark)
			draw_string(font, Vector2(x - 20.0, size.y - 6.0), text, HORIZONTAL_ALIGNMENT_CENTER, 40.0, 13, LINES)
	if field_shown:
		var field_x := clampf(x_of(field_bearing_deg), 6.0, size.x - 6.0)
		draw_colored_polygon(PackedVector2Array([Vector2(field_x, 1.0), Vector2(field_x + 5.0, 7.0),
				Vector2(field_x, 13.0), Vector2(field_x - 5.0, 7.0)]), FIELD)
	var middle := size.x / 2.0
	draw_colored_polygon(PackedVector2Array([Vector2(middle - 7.0, -8.0),
			Vector2(middle + 7.0, -8.0), Vector2(middle, 4.0)]), MARK)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.9), false, 2.0)
