class_name HelgaHeatPanel
extends Control
## The thermal survey, lower left on the HUD, below the instrument column:
## Helga's planform with its control surfaces, nacelles and skin
## temperature sensors (heat_sensors.gd), each sensor coloured by its
## temperature and labelled in degrees Celsius, under the test conditions.
## H shows or hides it.
##
## The airframe and nacelle outlines are traced at load from the aircraft's
## own meshes, projected straight down onto a grid, so the drawing follows
## the model if the airframe is changed. The control surfaces come from
## control_surfaces.gd's outlines and show their deflection. Underside
## sensors are drawn as diamonds.

const TOGGLE_KEY := KEY_H
const CELL_M := 0.12 ## grid for tracing the outlines
const SCALE_TOP_C := 3000.0 ## the colour scale's white end
const MARGIN := 16.0
const HEADER_LINES := 5
## Space left between the instrument column and the panel's header.
const COLUMN_GAP := 8.0

## The HUD's instrument column, above the panel (hud.tscn). The panel keeps
## below it.
@export var column_path: NodePath

## Colour scale, by share of SCALE_TOP_C.
const HEAT_COLORS := [
	[0.0, Color(0.30, 0.55, 1.00)],
	[0.15, Color(0.50, 0.35, 0.95)],
	[0.35, Color(0.85, 0.25, 0.55)],
	[0.55, Color(1.00, 0.40, 0.15)],
	[0.75, Color(1.00, 0.75, 0.20)],
	[1.0, Color(1.00, 1.00, 0.90)],
]

## Which side of its dot each centreline sensor's value goes on.
const LABEL_LEFT := ["SPINE", "TAIL"]

var sensors: HelgaHeatSensors
var surfaces: HelgaControlSurfaces
var windscreens: HelgaWindscreens
var _airframe: Array[PackedVector2Array] = []
var _nacelles: Array[PackedVector2Array] = []
## Each outline's triangles, worked out once: the shapes only move and scale.
var _airframe_triangles: Array[PackedInt32Array] = []
var _nacelle_triangles: Array[PackedInt32Array] = []
## Traced once per session: the airframe doesn't change between flights.
static var _traced: Dictionary = {}
## Index lists 0..n-1 for drawing triangle lists, by length.
var _corner_order: Dictionary = {}
var _bounds := Rect2()
var _ready_to_draw := false
## Planform (aircraft x, z) to panel pixels.
var _scale := 1.0
var _origin := Vector2.ZERO

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == TOGGLE_KEY:
		visible = not visible

## Hooks up to the aircraft once the HUD knows it.
func attach(aircraft: Node3D) -> void:
	sensors = aircraft.get_node_or_null("HeatSensors") as HelgaHeatSensors
	surfaces = aircraft.get_node_or_null("ControlSurfaces") as HelgaControlSurfaces
	windscreens = aircraft.get_node_or_null("Windscreens") as HelgaWindscreens
	if _traced.is_empty():
		var skip: Array[String] = ["LandingGear", "ChaseCamera", "CockpitCamera", "Glass", "Frame", "EngineNacelles"]
		var frame: Array[Node] = []
		for part in ["Visual", "ControlSurfaces"]:
			var n := aircraft.get_node_or_null(part)
			if n != null:
				frame.append(n)
		_traced["airframe"] = trace_planform(aircraft, frame, skip, CELL_M)
		var nacelles: Array[PackedVector2Array] = []
		var engines := aircraft.get_node_or_null("EngineNacelles")
		if engines != null:
			var just: Array[Node] = [engines]
			var none: Array[String] = []
			nacelles = trace_planform(aircraft, just, none, CELL_M)
		_traced["nacelles"] = nacelles
	_airframe = _traced["airframe"]
	_nacelles = _traced["nacelles"]
	_airframe_triangles.clear()
	for poly in _airframe:
		_airframe_triangles.append(Geometry2D.triangulate_polygon(poly))
	_nacelle_triangles.clear()
	for poly in _nacelles:
		_nacelle_triangles.append(Geometry2D.triangulate_polygon(poly))
	var first := true
	for poly in _airframe:
		for p in poly:
			_bounds = Rect2(p, Vector2.ZERO) if first else _bounds.expand(p)
			first = false
	_ready_to_draw = sensors != null and not _airframe.is_empty()

func _process(_delta: float) -> void:
	var page := (get_parent() as Control).size if get_parent() is Control else get_viewport_rect().size
	# The lower half of the page, but never up into the instrument column.
	var height := clampf(minf(page.y * 0.53, page.y - MARGIN - _column_bottom() - COLUMN_GAP), 300.0, 700.0)
	var width := height * 0.74
	size = Vector2(width, height)
	position = Vector2(MARGIN, page.y - height - MARGIN)
	if visible:
		queue_redraw()

## Where the instrument column ends with every one of its lines showing.
## Some only show in flight (the orbital velocity, the jets), so counting
## them all keeps the panel one size as they come and go.
func _column_bottom() -> float:
	var column := get_node_or_null(column_path) as BoxContainer
	if column == null:
		return 0.0
	var bottom := column.position.y
	var lines := 0
	for child in column.get_children():
		var line := child as Control
		if line != null:
			bottom += line.get_combined_minimum_size().y
			lines += 1
	return bottom + column.get_theme_constant("separation") * maxi(lines - 1, 0)

# --- Drawing ---------------------------------------------------------------

func _draw() -> void:
	if not _ready_to_draw:
		return
	var font := get_theme_default_font()
	var font_size := maxi(11, roundi(size.y * 0.026))
	var small := maxi(10, font_size - 2)
	var line := font_size + 4.0
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.04, 0.08, 0.55))
	_draw_header(font, font_size, line)

	# The planform fills the space between the header and the colour scale,
	# nose up, leaving room beside it for the values.
	var top := 10.0 + line * HEADER_LINES + 6.0
	var bottom := size.y - line * 2.0 - 8.0
	var room := Rect2(Vector2(44.0, top), Vector2(size.x - 88.0, bottom - top))
	_scale = minf(room.size.x / _bounds.size.x, room.size.y / _bounds.size.y)
	var drawn := _bounds.size * _scale
	_origin = room.position + (room.size - drawn) * 0.5 - _bounds.position * _scale

	for i in _airframe.size():
		var pts := _to_panel(_airframe[i])
		_fill(pts, _airframe_triangles[i], Color(0.30, 0.38, 0.50, 0.55))
		_outline(pts, Color(0.80, 0.92, 1.0, 0.9), 1.5)
	if windscreens != null:
		_draw_windows()
	if surfaces != null:
		_draw_surfaces()
	for i in _nacelles.size():
		var pts := _to_panel(_nacelles[i])
		_fill(pts, _nacelle_triangles[i], Color(0.16, 0.20, 0.27, 0.9))
		_outline(pts, Color(0.70, 0.80, 0.90, 0.9), 1.0)
	if surfaces != null:
		_draw_deflections(font, small)
	_draw_sensors(font, small)
	_draw_scale(font, small, bottom + 6.0)

func _draw_header(font: Font, font_size: int, line: float) -> void:
	var x := 10.0
	var y := 10.0 + font_size
	draw_string(font, Vector2(x, y), "SKIN TEMPERATURES  °C", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(0.75, 0.9, 1.0))
	y += line
	draw_string(font, Vector2(x, y), "M %.2f   q %.1f kPa   T0 %d" % [sensors.mach, sensors.dynamic_pressure_pa / 1000.0,
			roundi(sensors.total_temperature_k - 273.15)], HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color.WHITE)
	y += line
	var hot := sensors.hottest()
	draw_string(font, Vector2(x, y), "HOTTEST  %s  %d" % [hot.id, roundi(hot.temperature_c())],
			HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, _warning_color(hot.fraction()))
	y += line
	var tight := sensors.nearest_limit()
	draw_string(font, Vector2(x, y), "MARGIN   %s  %d%% of %d" % [tight.id, roundi(tight.fraction() * 100.0), roundi(tight.limit_c)],
			HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, _warning_color(tight.fraction()))
	y += line
	var peak := sensors.nearest_limit_peak()
	draw_string(font, Vector2(x, y), "PEAK     %s  %d  (%d%%)" % [peak.id, roundi(peak.peak_c()), roundi(peak.peak_fraction() * 100.0)],
			HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, _warning_color(peak.peak_fraction()))

func _draw_surfaces() -> void:
	for surface in surfaces.surfaces:
		var pts := _to_panel(surface.outline)
		var sensor := _sensor_on(surface.name)
		var fill := Color(0.45, 0.55, 0.70, 0.35)
		if sensor != null:
			fill = heat_color(sensor.temperature_c())
			fill.a = 0.55
		var angle: float = surface.angle[surface.angle.size() - 1] if surface.angle.size() > 0 else 0.0
		var edge := Color(0.95, 0.98, 1.0, 0.95)
		match surface.kind:
			HelgaControlSurfaces.Kind.SPOILER:
				if angle > 1.0:
					fill = Color(1.0, 0.75, 0.2, 0.7)
			HelgaControlSurfaces.Kind.SLAT:
				if angle > 0.01:
					fill = Color(0.55, 0.85, 1.0, 0.25 + 0.4 * angle)
		draw_colored_polygon(pts, fill)
		_outline(pts, edge, 1.2)

## The cockpit windows, seen from above, tinted by their sensors. Their
## outlines fold over the nose's shoulder seen from above, so the fill is
## the glass's own triangles, drawn in planform metres.
func _draw_windows() -> void:
	for window in windscreens.windows:
		var fill := Color(0.10, 0.22, 0.40, 0.85)
		var sensor := sensors.find("WINDOW L" if window["side"] < 0 else "WINDOW R")
		if sensor != null:
			fill = fill.lerp(heat_color(sensor.temperature_c()), clampf(sensor.temperature_c() / 300.0, 0.0, 0.7))
		var triangles: PackedVector2Array = window.get("top_triangles", PackedVector2Array())
		if triangles.size() >= 3:
			if not _corner_order.has(triangles.size()):
				_corner_order[triangles.size()] = PackedInt32Array(range(triangles.size()))
			draw_set_transform(_origin, 0.0, Vector2(_scale, _scale))
			RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), _corner_order[triangles.size()], triangles, PackedColorArray([fill]))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		var pts := PackedVector2Array()
		for p in window["outline_3d"]:
			pts.append(_origin + Vector2(p.x, p.z) * _scale)
		_outline(pts, Color(0.80, 0.92, 1.0, 0.95), 1.2)

## Each moving surface's deflection, trailing edge down positive, drawn over
## the nacelles (which hide most of the plain flaps from above).
func _draw_deflections(font: Font, small: int) -> void:
	for surface in surfaces.surfaces:
		if surface.kind in [HelgaControlSurfaces.Kind.FLAPERON, HelgaControlSurfaces.Kind.PLAIN_FLAP, HelgaControlSurfaces.Kind.TAIL]:
			var pts := _to_panel(surface.outline)
			var degrees: float = surface.angle[0]
			if surface.angle.size() > 1:
				degrees = (surface.angle[0] + surface.angle[1]) * 0.5
			if absf(degrees) >= 1.0 and pts.size() >= 4:
				# Along the trailing edge (the outline's third and fourth
				# corners), clear of the sensor by the hinge.
				var trailing := (pts[2] + pts[3]) * 0.5
				var text := "%+d°" % roundi(degrees)
				var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, small).x
				var where := trailing + Vector2(-w * 0.5, -3.0)
				draw_string_outline(font, where, text, HORIZONTAL_ALIGNMENT_LEFT, -1, small, 3, Color(0, 0, 0, 0.85))
				draw_string(font, where, text, HORIZONTAL_ALIGNMENT_LEFT, -1, small, Color.WHITE)

func _draw_sensors(font: Font, small: int) -> void:
	var r := maxf(3.5, size.y * 0.0095)
	var blink := (Time.get_ticks_msec() / 400) % 2 == 0
	for s in sensors.sensors:
		var at := _origin + Vector2(s.position.x, s.position.z) * _scale
		var color := heat_color(s.temperature_c())
		var f := s.fraction()
		if f >= 0.9:
			var ring := Color(1.0, 0.15, 0.1) if f >= 1.0 else Color(1.0, 0.7, 0.1)
			if f < 1.0 or blink:
				draw_arc(at, r * 2.1, 0.0, TAU, 20, ring, 2.0)
		if s.underside:
			var d := PackedVector2Array([at + Vector2(0, -r * 1.3), at + Vector2(r * 1.3, 0), at + Vector2(0, r * 1.3), at + Vector2(-r * 1.3, 0)])
			draw_colored_polygon(d, color)
			_outline(d, Color(0, 0, 0, 0.9), 1.0)
		else:
			draw_circle(at, r, color)
			draw_arc(at, r, 0.0, TAU, 16, Color(0, 0, 0, 0.9), 1.0)
		var text := "%d" % roundi(s.temperature_c())
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, small).x
		var left := s.position.x < -0.5 or s.id in LABEL_LEFT
		var where := at + Vector2(-r * 1.6 - w if left else r * 1.6, small * 0.35)
		draw_string_outline(font, where, text, HORIZONTAL_ALIGNMENT_LEFT, -1, small, 3, Color(0, 0, 0, 0.85))
		draw_string(font, where, text, HORIZONTAL_ALIGNMENT_LEFT, -1, small, _warning_color(f))

func _draw_scale(font: Font, small: int, y: float) -> void:
	var bar := Rect2(Vector2(10.0, y), Vector2(size.x - 20.0, 7.0))
	var steps := 48
	for i in steps:
		var t := float(i) / steps
		draw_rect(Rect2(bar.position + Vector2(bar.size.x * t, 0.0), Vector2(bar.size.x / steps + 0.5, bar.size.y)), heat_color(t * SCALE_TOP_C))
	for c in [0, 500, 1000, 1500, 2000, 2500, 3000]:
		var text := str(c)
		var x: float = bar.position.x + bar.size.x * c / SCALE_TOP_C
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, small).x
		draw_string(font, Vector2(clampf(x - w * 0.5, bar.position.x, bar.end.x - w), bar.end.y + small + 2.0), text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, small, Color(0.85, 0.9, 1.0))
	var note := "◆ underside   H hides"
	var nw := font.get_string_size(note, HORIZONTAL_ALIGNMENT_LEFT, -1, small).x
	draw_string(font, Vector2(size.x - 10.0 - nw, bar.position.y - 4.0), note, HORIZONTAL_ALIGNMENT_LEFT, -1, small, Color(0.75, 0.85, 0.95, 0.9))

## Fills an outline from its triangles, worked out beforehand.
func _fill(pts: PackedVector2Array, triangles: PackedInt32Array, color: Color) -> void:
	# An outline that couldn't be triangulated ahead is left unfilled
	# rather than tried again (and failing) every frame.
	if not triangles.is_empty():
		RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), triangles, pts, PackedColorArray([color]))

func _outline(pts: PackedVector2Array, color: Color, width: float) -> void:
	if pts.size() < 2:
		return
	var closed := pts.duplicate()
	closed.append(pts[0])
	draw_polyline(closed, color, width, true)

func _to_panel(poly: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in poly:
		out.append(_origin + p * _scale)
	return out

func _sensor_on(surface_name: String) -> HelgaHeatSensors.Sensor:
	for s in sensors.sensors:
		if s.surface == surface_name:
			return s
	return null

static func heat_color(celsius: float) -> Color:
	var t := clampf(celsius / SCALE_TOP_C, 0.0, 1.0)
	for i in range(1, HEAT_COLORS.size()):
		if t <= HEAT_COLORS[i][0]:
			var a: Array = HEAT_COLORS[i - 1]
			var b: Array = HEAT_COLORS[i]
			return (a[1] as Color).lerp(b[1], (t - a[0]) / (b[0] - a[0]))
	return HEAT_COLORS[-1][1]

static func _warning_color(fraction: float) -> Color:
	if fraction >= 1.0:
		return Color(1.0, 0.3, 0.25)
	if fraction >= 0.8:
		return Color(1.0, 0.75, 0.25)
	return Color.WHITE

# --- Tracing the planform ---------------------------------------------------

## The planform of the meshes under these nodes, in the aircraft's (x, z),
## looking down: every triangle projected onto a grid of this cell size,
## and the filled cells traced into outline polygons.
static func trace_planform(aircraft: Node3D, roots: Array[Node], skip: Array[String], cell: float) -> Array[PackedVector2Array]:
	var to_aircraft := aircraft.global_transform.affine_inverse()
	var tris := PackedVector2Array()
	for root in roots:
		_collect_triangles(root, to_aircraft, skip, tris)
	var out: Array[PackedVector2Array] = []
	if tris.size() < 3:
		return out
	var lo := tris[0]
	var hi := tris[0]
	for p in tris:
		lo = lo.min(p)
		hi = hi.max(p)
	lo -= Vector2(cell, cell) * 2.0
	hi += Vector2(cell, cell) * 2.0
	var grid := Vector2i(ceili((hi.x - lo.x) / cell), ceili((hi.y - lo.y) / cell))
	var bits := BitMap.new()
	bits.create(grid)
	for i in range(0, tris.size() - 2, 3):
		_fill_triangle(bits, grid, (tris[i] - lo) / cell, (tris[i + 1] - lo) / cell, (tris[i + 2] - lo) / cell)
	for poly in bits.opaque_to_polygons(Rect2i(Vector2i.ZERO, grid), 0.8):
		if poly.size() < 3:
			continue
		var p := PackedVector2Array()
		for q in poly:
			p.append(lo + q * cell)
		out.append(_smoothed(p))
	return out

## One pass of corner cutting (Chaikin), to soften the grid's stair steps.
static func _smoothed(poly: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		out.append(a.lerp(b, 0.25))
		out.append(a.lerp(b, 0.75))
	return out

static func _collect_triangles(node: Node, to_aircraft: Transform3D, skip: Array[String], out: PackedVector2Array) -> void:
	if String(node.name) in skip:
		return
	if node is MeshInstance3D and node.mesh != null and (node as MeshInstance3D).is_visible_in_tree():
		var xform: Transform3D = to_aircraft * (node as MeshInstance3D).global_transform
		var mesh: Mesh = node.mesh
		for s in mesh.get_surface_count():
			if mesh is ArrayMesh and (mesh as ArrayMesh).surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var arrays := mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var flat := PackedVector2Array()
			flat.resize(verts.size())
			for i in verts.size():
				var v := xform * verts[i]
				flat[i] = Vector2(v.x, v.z)
			var indices = arrays[Mesh.ARRAY_INDEX]
			if indices is PackedInt32Array and (indices as PackedInt32Array).size() > 0:
				for i in indices:
					out.append(flat[i])
			else:
				out.append_array(flat)
	for child in node.get_children():
		_collect_triangles(child, to_aircraft, skip, out)

static func _fill_triangle(bits: BitMap, grid: Vector2i, a: Vector2, b: Vector2, c: Vector2) -> void:
	var lo := a.min(b).min(c)
	var hi := a.max(b).max(c)
	var x0 := clampi(floori(lo.x), 0, grid.x - 1)
	var x1 := clampi(floori(hi.x), 0, grid.x - 1)
	var y0 := clampi(floori(lo.y), 0, grid.y - 1)
	var y1 := clampi(floori(hi.y), 0, grid.y - 1)
	# A sliver narrower than a cell still marks the cells its corners are in.
	for p in [a, b, c]:
		bits.set_bit(clampi(floori(p.x), 0, grid.x - 1), clampi(floori(p.y), 0, grid.y - 1), true)
	var area := (b - a).cross(c - a)
	if absf(area) < 1e-9:
		return
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var p := Vector2(x + 0.5, y + 0.5)
			var w0 := (b - a).cross(p - a)
			var w1 := (c - b).cross(p - b)
			var w2 := (a - c).cross(p - c)
			if (w0 >= 0.0 and w1 >= 0.0 and w2 >= 0.0) or (w0 <= 0.0 and w1 <= 0.0 and w2 <= 0.0):
				bits.set_bit(x, y, true)
