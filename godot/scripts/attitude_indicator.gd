class_name HelgaAttitudeIndicator
extends Control
## The HUD's attitude indicator: an artificial horizon with a pitch ladder
## and a bank scale, like an airliner's primary flight display. The aircraft
## symbol stays still while the sky, ground and ladder move behind it.

const PIXELS_PER_DEGREE := 4.0
## Ladder lines are drawn only this close to the center, clear of the bank scale.
const LADDER_REACH := 62.0
const BANK_MARKS: Array[int] = [-60, -45, -30, -20, -10, 10, 20, 30, 45, 60]
const SKY := Color(0.16, 0.45, 0.80)
const GROUND := Color(0.45, 0.29, 0.14)
const LINES := Color.WHITE
const SYMBOL := Color(1.0, 0.82, 0.1)

var pitch_deg := 0.0
var bank_deg := 0.0

## Positive pitch is nose up; positive bank is right wing down.
func set_attitude(attitude: Basis) -> void:
	var b := attitude.orthonormalized()
	var pitch := rad_to_deg(asin(clampf(-b.z.y, -1.0, 1.0)))
	var bank := bank_deg
	# Pointing straight up or down, bank has no meaning, so keep the last one.
	if Vector2(b.x.y, b.y.y).length() > 0.01:
		bank = rad_to_deg(atan2(-b.x.y, b.y.y))
	if absf(pitch - pitch_deg) > 0.05 or absf(bank - bank_deg) > 0.05:
		pitch_deg = pitch
		bank_deg = bank
		queue_redraw()

func _draw() -> void:
	var center := size / 2.0
	var radius := size.x / 2.0 - 14.0
	var font := get_theme_default_font()
	var reach := size.length() * 2.0

	# Sky, ground and ladder turn against the bank and slide with pitch.
	draw_set_transform(center, deg_to_rad(-bank_deg))
	var horizon := clampf(pitch_deg * PIXELS_PER_DEGREE, -reach / 2.0, reach / 2.0)
	draw_rect(Rect2(-reach, horizon - reach, reach * 2.0, reach), SKY)
	draw_rect(Rect2(-reach, horizon, reach * 2.0, reach), GROUND)
	draw_line(Vector2(-reach, horizon), Vector2(reach, horizon), LINES, 2.0)
	for mark in range(-90, 91, 5):
		var y := (pitch_deg - mark) * PIXELS_PER_DEGREE
		if mark == 0 or absf(y) > LADDER_REACH:
			continue
		var half := 34.0 if mark % 10 == 0 else 16.0
		draw_line(Vector2(-half, y), Vector2(half, y), LINES, 1.5)
		if mark % 10 == 0:
			var text := str(absi(mark))
			draw_string(font, Vector2(-half - 22.0, y + 5.0), text, HORIZONTAL_ALIGNMENT_RIGHT, 18.0, 13)
			draw_string(font, Vector2(half + 4.0, y + 5.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13)
	# The sky pointer turns with the horizon and reads bank on the fixed scale.
	draw_colored_polygon(PackedVector2Array([Vector2(0, -radius + 1.0),
			Vector2(-7, -radius + 13.0), Vector2(7, -radius + 13.0)]), SYMBOL)

	draw_set_transform(center)
	draw_arc(Vector2.ZERO, radius, deg_to_rad(-150.0), deg_to_rad(-30.0), 48, LINES, 1.5, true)
	for mark in BANK_MARKS:
		var direction := Vector2.from_angle(deg_to_rad(-90.0 + mark))
		var length := 10.0 if absi(mark) == 30 or absi(mark) == 60 else 6.0
		draw_line(direction * radius, direction * (radius + length), LINES, 1.5)
	draw_colored_polygon(PackedVector2Array([Vector2(0, -radius),
			Vector2(-6, -radius - 10.0), Vector2(6, -radius - 10.0)]), LINES)

	# The aircraft: two wings and a dot, outlined to stand out on both halves.
	for side in [-1.0, 1.0]:
		var wing := PackedVector2Array([Vector2(side * 62.0, 0), Vector2(side * 24.0, 0),
				Vector2(side * 24.0, 10.0)])
		draw_polyline(wing, Color.BLACK, 6.0)
		draw_polyline(wing, SYMBOL, 3.0)
	draw_rect(Rect2(-4, -4, 8, 8), Color.BLACK)
	draw_rect(Rect2(-2.5, -2.5, 5, 5), SYMBOL)

	# Numbers along the bottom edge.
	var bank_text := "%d°" % roundi(absf(bank_deg))
	if roundi(bank_deg) != 0:
		bank_text += " R" if bank_deg > 0.0 else " L"
	var readout := "PIT %+d°   BNK %s" % [roundi(pitch_deg), bank_text]
	var at := Vector2(-center.x, size.y / 2.0 - 9.0)
	draw_string_outline(font, at, readout, HORIZONTAL_ALIGNMENT_CENTER, size.x, 14, 4, Color.BLACK)
	draw_string(font, at, readout, HORIZONTAL_ALIGNMENT_CENTER, size.x, 14, LINES)

	draw_set_transform(Vector2.ZERO)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.9), false, 3.0)
