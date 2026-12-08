class_name HelgaAttitudeBall
extends Control
## The six-degree-of-freedom attitude indicator: an all-attitude "8-ball"
## like the Shuttle's ADI and Apollo's FDAI, beside the airliner-style
## attitude indicator. That one is a horizon; this one is a whole sphere, so
## it reads true in any attitude: inverted, straight up or down, or pointing
## backwards along the orbit.
##
## The ball is the local-vertical / local-horizontal frame (LVLH): its
## equator is the horizon, its poles are straight up and down, and its 0
## meridian is prograde, the direction of travel along the ground. Yaw reads
## in tens of degrees round the equator (18 is retrograde), pitch on the
## parallels. The aircraft symbol stays put in the middle and the ball turns
## behind it, as an attitude indicator's horizon does.
##
## Rotation, three degrees of freedom: the ball, with roll, pitch and yaw
## rate needles on the top, right and bottom edges, and the reaction jets'
## hold (src/reaction_control.h) as error needles inside the rim when they're
## holding. Translation, the other three: the velocity marker (prograde, or
## the crossed retrograde marker when the nose is turned away), the orbit
## normal (triangle, along r x v) and anti-normal (hollow triangle), and the
## velocity along the nose (U), the right wing (V) and up (W) underneath.

const SKY := Color(0.78, 0.80, 0.84)
const GROUND := Color(0.20, 0.21, 0.24)
const GRID_SKY := Color(0.15, 0.17, 0.22)
const GRID_GROUND := Color(0.85, 0.87, 0.90)
const SYMBOL := Color(1.0, 0.82, 0.1)
const PROGRADE := Color(0.25, 0.95, 0.35)
const NORMAL := Color(0.85, 0.35, 1.0)
const ERROR := Color(1.0, 0.45, 0.2)
const FRAME := Color.WHITE

## Rate needles' full scale, deg/s: roll, pitch, yaw.
const RATE_SCALE := Vector3(10.0, 5.0, 5.0)
## Error needles' full scale, degrees.
const ERROR_SCALE := 10.0
const STEPS := 48

var _attitude := Basis()          # the aircraft's, world axes
var _reference := Basis()         # LVLH, world axes: x right of prograde, y up, z back
var _velocity := Vector3.ZERO     # world, m/s
var _rates := Vector3.ZERO        # deg/s: roll right, pitch up, yaw right
var _errors := Vector3.ZERO       # deg to the hold: roll right, pitch up, yaw right
var _holding := false

## The aircraft's attitude and velocity (world), its body rates (deg/s:
## pitch up, yaw right, roll right), and the reaction jets' errors to their
## hold (deg, the same order) if they are holding.
func set_state(attitude: Basis, velocity: Vector3, rates_pyr: Vector3, holding: bool, errors_pyr: Vector3) -> void:
	_attitude = attitude.orthonormalized()
	_velocity = velocity
	_rates = Vector3(rates_pyr.z, rates_pyr.x, rates_pyr.y)
	_holding = holding
	_errors = Vector3(errors_pyr.z, errors_pyr.x, errors_pyr.y)
	# LVLH: prograde is the velocity along the ground; with none, the nose's
	# heading stands in, and straight up or down the last reference stays.
	var along := Vector3(velocity.x, 0.0, velocity.z)
	if along.length() < 1.0:
		var nose := -_attitude.z
		along = Vector3(nose.x, 0.0, nose.z)
	if along.length() > 0.01:
		var back := -along.normalized()
		_reference = Basis(Vector3.UP.cross(back).normalized(), Vector3.UP, back)
	queue_redraw()

## A direction in the LVLH frame from yaw (from prograde, to the right) and
## pitch (up), degrees.
static func lvlh_direction(yaw_deg: float, pitch_deg: float) -> Vector3:
	var yaw := deg_to_rad(yaw_deg)
	var pitch := deg_to_rad(pitch_deg)
	return Vector3(cos(pitch) * sin(yaw), sin(pitch), -cos(pitch) * cos(yaw))

## The aircraft's roll, pitch and yaw against LVLH, degrees (yaw 0-360 from
## prograde).
func lvlh_angles() -> Vector3:
	var b := _reference.transposed() * _attitude
	var nose := -b.z
	var pitch := rad_to_deg(asin(clampf(nose.y, -1.0, 1.0)))
	var yaw := fposmod(rad_to_deg(atan2(nose.x, -nose.z)), 360.0)
	var roll := 0.0
	if Vector2(b.x.y, b.y.y).length() > 0.01:
		roll = rad_to_deg(atan2(-b.x.y, b.y.y))
	return Vector3(roll, pitch, yaw)

## World direction to body axes (x right, y up, z back).
func _to_body(world: Vector3) -> Vector3:
	return _attitude.transposed() * world

func _from_lvlh(direction: Vector3) -> Vector3:
	return _to_body(_reference * direction)

## Where a body-axis direction lands on the ball's face (seen from behind
## the nose), and whether it is on the near side.
static func _project(body: Vector3, radius: float) -> Vector2:
	return Vector2(body.x, -body.y) * radius

static func _visible(body: Vector3) -> bool:
	return body.z < 0.0

func _draw() -> void:
	var font := get_theme_default_font()
	var radius := minf(size.x - 60.0, size.y - 80.0) / 2.0
	var center := Vector2(size.x / 2.0, 22.0 + radius)
	draw_set_transform(center)

	# Ground everywhere, then the sky's part on top.
	draw_circle(Vector2.ZERO, radius, GROUND)
	var sky := _sky_polygon(radius)
	if sky.size() >= 3:
		draw_colored_polygon(sky, SKY)

	# The grid: parallels every 30 deg of pitch, meridians every 30 of yaw.
	for pitch in [-60, -30, 30, 60]:
		_draw_on_ball(radius, func(k: float) -> Vector3: return lvlh_direction(k * 360.0, pitch), 1.0, pitch > 0)
	for yaw in range(0, 360, 30):
		var width := 2.0 if yaw % 90 == 0 else 1.0
		_draw_on_ball(radius, func(k: float) -> Vector3: return lvlh_direction(yaw, k * 90.0), width, true)
		_draw_on_ball(radius, func(k: float) -> Vector3: return lvlh_direction(yaw, -90.0 + k * 90.0), width, false)
	_draw_on_ball(radius, func(k: float) -> Vector3: return lvlh_direction(k * 360.0, 0.0), 2.5, true)
	for yaw in range(0, 360, 30):
		var at := _from_lvlh(lvlh_direction(yaw, 5.0))
		if at.z < -0.3:
			_label(font, _project(at, radius), str(yaw / 10), 12, GRID_SKY)
	for pitch in [-60, -30, 30, 60]:
		var at := _from_lvlh(lvlh_direction(9.0, pitch))
		if at.z < -0.3:
			_label(font, _project(at, radius), "%+d" % pitch, 11, GRID_SKY if pitch > 0 else GRID_GROUND)

	# Translation on the ball: where the aircraft is going, and the orbit's
	# normal (r x v points left of prograde).
	if _velocity.length() > 1.0:
		var going := _to_body(_velocity.normalized())
		if _visible(going):
			_draw_velocity_marker(_project(going, radius), false)
		else:
			_draw_velocity_marker(_project(-going, radius), true)
		var normal := _to_body(-_reference.x)
		if _visible(normal):
			_draw_normal_marker(_project(normal, radius), false)
		else:
			_draw_normal_marker(_project(-normal, radius), true)

	draw_arc(Vector2.ZERO, radius, 0.0, TAU, 64, FRAME, 2.0, true)

	# The aircraft, fixed.
	for side in [-1.0, 1.0]:
		var wing := PackedVector2Array([Vector2(side * 36.0, 0), Vector2(side * 12.0, 0), Vector2(side * 12.0, 7.0)])
		draw_polyline(wing, Color.BLACK, 6.0)
		draw_polyline(wing, SYMBOL, 3.0)
	draw_rect(Rect2(-3.5, -3.5, 7, 7), Color.BLACK)
	draw_rect(Rect2(-2, -2, 4, 4), SYMBOL)

	# Rotation rates on the edges: roll on top, pitch on the right, yaw below.
	_draw_rate_scale(Vector2(0, -radius - 11.0), Vector2.RIGHT, radius * 0.8, _rates.x / RATE_SCALE.x)
	_draw_rate_scale(Vector2(radius + 11.0, 0), Vector2.UP, radius * 0.8, _rates.y / RATE_SCALE.y)
	_draw_rate_scale(Vector2(0, radius + 11.0), Vector2.RIGHT, radius * 0.8, _rates.z / RATE_SCALE.z)
	# The jets' hold errors, inside the rim.
	if _holding:
		_draw_error_needle(Vector2(0, -radius), Vector2.RIGHT, radius * 0.6, _errors.x / ERROR_SCALE)
		_draw_error_needle(Vector2(radius, 0), Vector2.UP, radius * 0.6, _errors.y / ERROR_SCALE)
		_draw_error_needle(Vector2(0, radius), Vector2.RIGHT, radius * 0.6, _errors.z / ERROR_SCALE)

	# Numbers: attitude against LVLH, and the velocity along the body axes.
	draw_set_transform(Vector2.ZERO)
	var angles := lvlh_angles()
	var body_velocity := _to_body(_velocity)
	_line(font, size.y - 22.0, "R %+4d  P %+3d  Y %03d" % [roundi(angles.x), roundi(angles.y), roundi(angles.z) % 360], 13)
	_line(font, size.y - 6.0, "U %+5.0f  V %+5.1f  W %+5.1f" % [-body_velocity.z, body_velocity.x, body_velocity.y], 13)
	draw_string_outline(font, Vector2(6, 15), "LVLH", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, 4, Color.BLACK)
	draw_string(font, Vector2(6, 15), "LVLH", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, FRAME)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.9), false, 3.0)

## The sky's part of the ball's face: the near half of the horizon circle,
## closed by the half of the rim on the sky side.
func _sky_polygon(radius: float) -> PackedVector2Array:
	var up := _to_body(_reference.y)
	var forward := Vector3(0, 0, -1)
	var points := PackedVector2Array()
	var facing := up.dot(forward)
	if absf(facing) > 0.9995:
		# Straight up the face is all sky; straight down, none.
		if facing > 0.0:
			for i in STEPS:
				points.append(Vector2.from_angle(TAU * i / STEPS) * radius)
		return points
	# a lies on both the horizon and the rim; b completes the horizon circle
	# and e the rim.
	var a := up.cross(forward).normalized()
	var b := up.cross(a).normalized()
	var e := forward.cross(a).normalized()
	var near := 1.0 if b.dot(forward) >= 0.0 else -1.0
	for i in STEPS + 1:
		var phi := near * PI * i / STEPS
		points.append(_project(a * cos(phi) + b * sin(phi), radius))
	var side := 1.0 if e.dot(up) >= 0.0 else -1.0
	for i in range(1, STEPS):
		var beta := PI - side * PI * i / STEPS
		points.append(_project(a * cos(beta) + e * sin(beta), radius))
	return points

## A line on the ball, from a function of 0..1 to LVLH directions, drawn
## where it is on the near side.
func _draw_on_ball(radius: float, along: Callable, width: float, in_sky: bool) -> void:
	var color := GRID_SKY if in_sky else GRID_GROUND
	var run := PackedVector2Array()
	var steps := STEPS * 2
	for i in steps + 1:
		var body := _from_lvlh(along.call(float(i) / steps))
		if _visible(body):
			run.append(_project(body, radius))
		else:
			if run.size() >= 2:
				draw_polyline(run, color, width, true)
			run.clear()
	if run.size() >= 2:
		draw_polyline(run, color, width, true)

func _draw_velocity_marker(at: Vector2, retrograde: bool) -> void:
	draw_arc(at, 7.0, 0.0, TAU, 20, Color.BLACK, 4.0, true)
	draw_arc(at, 7.0, 0.0, TAU, 20, PROGRADE, 2.0, true)
	if retrograde:
		for d in [Vector2(1, 1), Vector2(1, -1)]:
			draw_line(at - d * 5.0, at + d * 5.0, PROGRADE, 2.0, true)
	else:
		draw_circle(at, 1.5, PROGRADE)
		for d in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP]:
			draw_line(at + d * 7.0, at + d * 12.0, PROGRADE, 2.0, true)

func _draw_normal_marker(at: Vector2, anti: bool) -> void:
	var triangle := PackedVector2Array([at + Vector2(0, -7), at + Vector2(6, 5), at + Vector2(-6, 5), at + Vector2(0, -7)])
	draw_polyline(triangle, Color.BLACK, 4.0, true)
	draw_polyline(triangle, NORMAL, 2.0, true)
	if not anti:
		draw_circle(at + Vector2(0, 1), 2.0, NORMAL)

## A rate scale centred at `at` along `axis`, its pointer at `value` (-1..1,
## clamped), pointing in from outside the ball.
func _draw_rate_scale(at: Vector2, axis: Vector2, half: float, value: float) -> void:
	var across := Vector2(-axis.y, axis.x)
	var outward := at.normalized()
	draw_line(at - axis * half, at + axis * half, FRAME, 1.5)
	for k in [-1.0, -0.5, 0.0, 0.5, 1.0]:
		draw_line(at + axis * half * k - across * 3.0, at + axis * half * k + across * 3.0, FRAME, 1.5)
	var p := at + axis * half * clampf(value, -1.0, 1.0)
	draw_colored_polygon(PackedVector2Array([p, p + outward * 8.0 + axis * 5.0, p + outward * 8.0 - axis * 5.0]), SYMBOL)

func _draw_error_needle(at: Vector2, axis: Vector2, half: float, value: float) -> void:
	var p := at + axis * half * clampf(value, -1.0, 1.0)
	var inward := -at.normalized()
	draw_line(p, p + inward * 16.0, Color.BLACK, 4.0)
	draw_line(p, p + inward * 16.0, ERROR, 2.0)

func _label(font: Font, at: Vector2, text: String, font_size: int, color: Color) -> void:
	draw_string(font, at + Vector2(-20.0, font_size * 0.35), text, HORIZONTAL_ALIGNMENT_CENTER, 40.0, font_size, color)

func _line(font: Font, y: float, text: String, font_size: int) -> void:
	draw_string_outline(font, Vector2(0, y), text, HORIZONTAL_ALIGNMENT_CENTER, size.x, font_size, 4, Color.BLACK)
	draw_string(font, Vector2(0, y), text, HORIZONTAL_ALIGNMENT_CENTER, size.x, font_size, FRAME)
