class_name HelgaAirport
extends Node3D
## The airfield around Runway 27/09, whose own surface runway.gd paints: the
## apron where Helga starts, parked at stand 1; the parallel taxiway Alpha
## and its five connectors to the runway, with their markings and holding
## position signs; and the lights. Runway 27, the instrument runway, has an
## ALSF-2 approach lighting system with sequenced flashers, a PAPI and
## touchdown zone lights. The runway has edge, threshold, end and centreline
## lights; the taxiways have blue edge lights and runway guard lights at
## each holding position. Looks only: the wheels roll on the terrain.
##
## World coordinates, with the runway centred on the origin (navigation.gd:
## -Z is 270 and +X is north). Must be a child of a node the floating origin
## moves (Ground).

@export var terrain_path: NodePath

const RUNWAY_HALF_WIDTH := 30.0 # runway.gd WIDTH_M / 2
const RUNWAY_HALF_LENGTH := 1500.0
## Taxiway Alpha runs parallel to the runway, north of it.
const ALPHA_X := 150.0
const TAXIWAY_HALF_WIDTH := 11.5
const SHOULDER := 7.5
## Holding positions: this far from the runway centreline.
const HOLD_X := 76.0
## Connectors between the runway and Alpha. z: the runway station where the
## centreline leaves the runway edge. turn_deg: 0 for a square connector; A3
## is a high-speed exit for aircraft landing on 27, leaving the runway 30
## degrees off its heading. fillets: how far the pavement widens into each
## turn, as [runway left, runway right, Alpha left, Alpha right], left and
## right as seen going from the runway to Alpha. sign: the holding position
## sign's inscription.
const CONNECTORS := [
	{"name": "A1", "z": 1470.0, "turn_deg": 0.0, "sign": "27", "fillets": [12.0, 12.0, 25.0, 0.0]},
	{"name": "A2", "z": 700.0, "turn_deg": 0.0, "sign": "27-9", "fillets": [18.0, 18.0, 18.0, 18.0]},
	{"name": "A3", "z": -250.0, "turn_deg": 60.0, "sign": "27-9", "fillets": [6.0, 14.0, 10.0, 4.0]},
	{"name": "A4", "z": -900.0, "turn_deg": 0.0, "sign": "27-9", "fillets": [18.0, 18.0, 18.0, 18.0]},
	{"name": "A5", "z": -1470.0, "turn_deg": 0.0, "sign": "9", "fillets": [12.0, 12.0, 0.0, 25.0]},
]
## The apron, north of Alpha, as world x and z ranges, and Helga's stand.
const APRON_X := Vector2(161.5, 369.0)
const APRON_Z := Vector2(950.0, 1250.0)
const STAND := Vector3(290.0, 0.0, 1100.0)
## Runway 27's PAPI, on the left abeam the glide path's aiming point: each
## unit's setting, from the one nearest the runway outwards.
const PAPI_ANGLES: Array[float] = [3.5, 3.1667, 2.8333, 2.5]
const PAPI_FIRST_X := -45.0
const PAPI_SPACING := 9.0

const PIXEL_M := 0.25
const ASPHALT := Color(0.21, 0.21, 0.22)
const SHOULDER_COLOR := Color(0.36, 0.35, 0.32)
const PAINT_YELLOW := Color(0.93, 0.72, 0.1)
const CONCRETE := Color(0.58, 0.57, 0.53)
const JOINT := Color(0.42, 0.41, 0.38)

## Lamp kinds, as the lamp shader knows them.
enum Lamp { STEADY, AIMED, FLASHER, PAPI, GUARD }
const AIM_EAST := 0.0 # seen from the east: by aircraft heading west
const AIM_WEST := PI
const WHITE_LAMP := Color(1.0, 0.95, 0.85)
const YELLOW_LAMP := Color(1.0, 0.75, 0.15)
const RED_LAMP := Color(1.0, 0.08, 0.05)
const GREEN_LAMP := Color(0.2, 1.0, 0.45)
const BLUE_LAMP := Color(0.25, 0.4, 1.0)

const LAMP_SHADER := """
shader_type spatial;
render_mode unshaded, depth_draw_never, cull_disabled, skip_vertex_transform, fog_disabled, shadows_disabled;

// One lamp per instance. INSTANCE_CUSTOM is (kind, aim, setting, size):
// kind 0 shines all round, 1 is aimed, 2 a sequenced flasher (aimed), 3 a
// PAPI unit (aimed: red below its setting angle, white above), 4 a runway
// guard light (aimed, flashing). aim is the bearing it faces, in radians from
// +Z towards +X. size is its glow in metres up close.
uniform float min_pixels = 3.0; // never smaller than this on screen

varying vec3 lamp_color;
varying float lamp_alpha;

void vertex() {
	vec3 center = MODEL_MATRIX[3].xyz;
	vec3 to_camera = CAMERA_POSITION_WORLD - center;
	float dist = length(to_camera);
	int kind = int(INSTANCE_CUSTOM.x + 0.5);
	vec2 aim = vec2(sin(INSTANCE_CUSTOM.y), cos(INSTANCE_CUSTOM.y));
	vec2 across = to_camera.xz / max(length(to_camera.xz), 0.001);
	float facing = kind == 0 ? 1.0 : smoothstep(-0.05, 0.35, dot(across, aim));
	vec3 color = COLOR.rgb;
	float on = 1.0;
	if (kind == 2) {
		float t = fract(TIME * 2.0) - INSTANCE_CUSTOM.z;
		on = (t >= 0.0 && t < 0.09) ? 1.6 : 0.0;
	} else if (kind == 3) {
		float along = max(dot(to_camera.xz, aim), 1.0);
		float elevation = degrees(atan(to_camera.y, along));
		color = mix(vec3(1.0, 0.06, 0.04), vec3(1.0, 0.97, 0.92),
				smoothstep(INSTANCE_CUSTOM.z - 0.04, INSTANCE_CUSTOM.z + 0.04, elevation));
	} else if (kind == 4) {
		on = fract(TIME * 0.85 + INSTANCE_CUSTOM.z) < 0.5 ? 1.0 : 0.08;
	}
	lamp_color = color;
	lamp_alpha = facing * on * (1.0 - smoothstep(7000.0, 13000.0, dist));
	// A square facing the camera, standing on the lamp so that the ground
	// behind cannot clip it, and pulled a little towards the camera. Far off
	// (or zoomed out) it keeps a few pixels' size, however the camera zooms.
	vec3 view_center = (VIEW_MATRIX * vec4(center, 1.0)).xyz;
	float pixel_m = 2.0 / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
	if (PROJECTION_MATRIX[3][3] < 0.5) {
		pixel_m *= max(-view_center.z, 0.01); // perspective: grows with depth
	}
	// The PAPI and the flashers stay a little bigger: they are read from afar.
	float pixels = kind == 3 ? min_pixels * 1.6 : (kind == 2 ? min_pixels * 1.4 : min_pixels);
	float size = max(INSTANCE_CUSTOM.w, pixel_m * pixels);
	VERTEX = view_center + vec3(VERTEX.x * size, (VERTEX.y + 0.5) * size, 0.0);
	VERTEX -= normalize(view_center) * min(size, dist * 0.5) * 0.5;
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	float r = length(UV - vec2(0.5)) * 2.0;
	float core = 1.0 - smoothstep(0.0, 1.0, r);
	ALBEDO = lamp_color * (1.0 + 2.0 * core * core);
	ALPHA = clamp(core * 1.6, 0.0, 1.0) * clamp(lamp_alpha, 0.0, 1.0);
}
"""

var _terrain: Node
var _lamps: Array = [] # [position, color, kind, aim, setting, size]
var _fixtures: Array[Transform3D] = [] # boxes: poles, bars and housings

func _ready() -> void:
	_terrain = get_node_or_null(terrain_path)
	_build_alpha()
	for c in CONNECTORS:
		_build_connector(c)
	_build_apron()
	_runway_lights()
	_approach_lights()
	_papi()
	_taxiway_lights()
	for c in CONNECTORS:
		_holding_position(c)
	_build_lamps()
	_build_fixtures()

# --- Layout, shared with the comms and tests ------------------------------

## Where Helga starts: parked at stand 1, facing south towards Alpha.
static func stand_transform() -> Transform3D:
	return Transform3D(Basis(Vector3.UP, PI / 2.0), STAND + Vector3(0.0, HelgaNavigation.ORIGIN_HEIGHT_M, 0.0))

## Lined up on Runway 27 just inside its threshold.
static func lineup_transform() -> Transform3D:
	return Transform3D(Basis.IDENTITY, Vector3(0.0, HelgaNavigation.ORIGIN_HEIGHT_M, RUNWAY_HALF_LENGTH - 50.0))

static func connector(connector_name: String) -> Dictionary:
	for c in CONNECTORS:
		if c.name == connector_name:
			return c
	return {}

## Unit direction of a connector, from the runway towards Alpha.
static func direction(c: Dictionary) -> Vector3:
	var a := deg_to_rad(c.turn_deg)
	return Vector3(cos(a), 0.0, -sin(a))

## Unit vector to the right of a connector's direction.
static func right_of(c: Dictionary) -> Vector3:
	var d := direction(c)
	return Vector3(-d.z, 0.0, d.x)

## Distance along a connector's centreline, from the runway edge, to where
## it crosses x.
static func along_to_x(c: Dictionary, x: float) -> float:
	return (x - RUNWAY_HALF_WIDTH) / direction(c).x

## A point `along` the connector's centreline from the runway edge.
static func connector_point(c: Dictionary, along: float) -> Vector3:
	return Vector3(RUNWAY_HALF_WIDTH, 0.0, c.z) + direction(c) * along

## The pavement's half-widths at `along`, left and right of the centreline.
static func half_widths(c: Dictionary, along: float) -> Vector2:
	var f: Array = c.fillets
	var into_alpha := along_to_x(c, ALPHA_X - TAXIWAY_HALF_WIDTH)
	var w := Vector2(TAXIWAY_HALF_WIDTH, TAXIWAY_HALF_WIDTH)
	for side in 2:
		var at_runway: float = f[side]
		var at_alpha: float = f[side + 2]
		var r := clampf(1.0 - along / maxf(at_runway * 2.5, 0.01), 0.0, 1.0)
		var a := clampf(1.0 - (into_alpha - along) / maxf(at_alpha * 2.5, 0.01), 0.0, 1.0)
		w[side] += at_runway * r * r + at_alpha * a * a
	return w

## Whether a world position lies on a connector between its holding position
## and Alpha: where an aircraft waits for its clearance onto the runway.
static func at_holding_position(world: Vector3, connector_name: String) -> bool:
	var c := connector(connector_name)
	if c.is_empty():
		return false
	var offset := Vector3(world.x - RUNWAY_HALF_WIDTH, 0.0, world.z - c.z)
	var along := offset.dot(direction(c))
	var lateral := offset.dot(right_of(c))
	return along > along_to_x(c, HOLD_X) and along < along_to_x(c, ALPHA_X) - 2.0 \
			and absf(lateral) < TAXIWAY_HALF_WIDTH + 6.0

## The connector whose holding position a world position lies at, or "" if
## none.
static func holding_connector(world: Vector3) -> String:
	for c in CONNECTORS:
		if at_holding_position(world, c.name):
			return c.name
	return ""

## Whether a world position is on the runway.
static func on_runway(world: Vector3) -> bool:
	return absf(world.x) < RUNWAY_HALF_WIDTH + 4.0 and absf(world.z) < RUNWAY_HALF_LENGTH + 4.0

## Where each PAPI unit's lamp is, nearest the runway first.
static func papi_position(unit: int) -> Vector3:
	return Vector3(PAPI_FIRST_X - PAPI_SPACING * unit, 0.9, RUNWAY_HALF_LENGTH - HelgaNavigation.AIM_POINT_M)

## How many PAPI units show red to an eye at a world position: 2 is on the
## glide path, 4 too low, 0 too high. The lamp shader works the same way.
static func papi_reds(eye: Vector3) -> int:
	var reds := 0
	for unit in PAPI_ANGLES.size():
		var lamp := papi_position(unit)
		var elevation := rad_to_deg(atan2(eye.y - lamp.y, maxf(eye.z - lamp.z, 1.0)))
		if elevation < PAPI_ANGLES[unit]:
			reds += 1
	return reds

# --- Pavement -------------------------------------------------------------

## An image covering a strip of ground, painted in strip coordinates:
## lateral (metres right of the centreline) and along (metres from its
## start).
class StripCanvas:
	var image: Image
	var half: float
	var start: float
	var across_m: float
	var along_m: float

	func _init(half_width: float, from: float, to: float, across: float, along: float) -> void:
		half = half_width
		start = from
		across_m = across
		along_m = along
		image = Image.create(ceili(2.0 * half / across), ceili((to - from) / along), false, Image.FORMAT_RGBA8)
		# Clear but shoulder-coloured, so mipmaps don't darken the edges.
		image.fill(Color(SHOULDER_COLOR, 0.0))

	func rect(l0: float, l1: float, a0: float, a1: float, color: Color) -> void:
		var c0 := roundi((minf(l0, l1) + half) / across_m)
		var c1 := maxi(roundi((maxf(l0, l1) + half) / across_m), c0 + 1)
		var r0 := roundi((minf(a0, a1) - start) / along_m)
		var r1 := maxi(roundi((maxf(a0, a1) - start) / along_m), r0 + 1)
		image.fill_rect(Rect2i(c0, r0, c1 - c0, r1 - r0), color)

## A flat strip of ground from `from` to `to` (world, y ignored), `half` wide
## each side, carrying the canvas's image.
func _strip(from: Vector3, to: Vector3, half: float, y: float, canvas: StripCanvas) -> void:
	var d := (to - from).normalized()
	var right := Vector3(-d.z, 0.0, d.x) * half
	var lift := Vector3(0.0, y, 0.0)
	var corners := [[from - right, 0.0, 0.0], [from + right, 1.0, 0.0], [to + right, 1.0, 1.0], [to - right, 0.0, 1.0]]
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in [0, 2, 1, 0, 3, 2]: # clockwise seen from above: the face Godot treats as the front
		var c: Array = corners[i]
		tool.set_normal(Vector3.UP)
		tool.set_uv(Vector2(c[1], c[2]))
		tool.add_vertex(c[0] + lift)
	_add_textured(tool.commit(), canvas.image)

func _add_textured(mesh: Mesh, image: Image) -> void:
	image.generate_mipmaps()
	var material := StandardMaterial3D.new()
	material.albedo_texture = ImageTexture.create_from_image(image)
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	material.texture_repeat = false
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	material.alpha_scissor_threshold = 0.5
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.roughness = 0.92
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)

## Double yellow edge line just inside a pavement edge at lateral `edge`
## (its sign says which side).
static func _edge_line(canvas: StripCanvas, edge: float, a0: float, a1: float) -> void:
	var s := signf(edge)
	canvas.rect(edge - s * 0.25, edge, a0, a1, PAINT_YELLOW)
	canvas.rect(edge - s * 0.75, edge - s * 0.5, a0, a1, PAINT_YELLOW)

## The stretches of Alpha's south edge where connectors open into it, as
## z ranges, and where each connector's centreline crosses Alpha's.
func _alpha_openings() -> Array:
	var openings: Array = []
	var edge_x := ALPHA_X - TAXIWAY_HALF_WIDTH
	for c in CONNECTORS:
		var low := INF
		var high := -INF
		var along := 0.0
		var end := along_to_x(c, ALPHA_X)
		while along <= end:
			var w := half_widths(c, along)
			for p in [connector_point(c, along) - right_of(c) * w.x, connector_point(c, along) + right_of(c) * w.y]:
				if p.x >= edge_x - 0.5:
					low = minf(low, p.z)
					high = maxf(high, p.z)
			along += 0.25
		openings.append(Vector2(low - 1.0, high + 1.0))
	return openings

static func _outside(z: float, ranges: Array) -> bool:
	for r in ranges:
		if z > r.x and z < r.y:
			return false
	return true

## The parts of from..to that none of `ranges` cover.
static func _between(ranges: Array, from: float, to: float) -> Array[Vector2]:
	var sorted := ranges.duplicate()
	sorted.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	var out: Array[Vector2] = []
	var at := from
	for r in sorted:
		if r.x > at:
			out.append(Vector2(at, minf(r.x, to)))
		at = maxf(at, r.y)
	if at < to:
		out.append(Vector2(at, to))
	return out

func _build_alpha() -> void:
	var tw := TAXIWAY_HALF_WIDTH
	var end := 1470.0 + tw + SHOULDER
	# Lateral runs towards the runway (south, -X), along runs east (+Z).
	var canvas := StripCanvas.new(tw + SHOULDER, -end, end, PIXEL_M, 0.5)
	canvas.rect(-tw, tw, -1470.0 - tw, 1470.0 + tw, ASPHALT)
	for run in _between(_alpha_openings(), -1470.0 - tw, 1470.0 + tw):
		canvas.rect(tw, tw + SHOULDER, run.x, run.y, SHOULDER_COLOR)
		_edge_line(canvas, tw, run.x, run.y)
	for run in _between([APRON_Z], -1470.0 - tw, 1470.0 + tw):
		canvas.rect(-tw - SHOULDER, -tw, run.x, run.y, SHOULDER_COLOR)
		_edge_line(canvas, -tw, run.x, run.y)
	# The two ends, past the corners into A1 and A5.
	for s in [-1.0, 1.0]:
		canvas.rect(-tw - SHOULDER, tw + SHOULDER, s * (1470.0 + tw), s * end, SHOULDER_COLOR)
		canvas.rect(-tw, tw, s * (1470.0 + tw - 0.25), s * (1470.0 + tw), PAINT_YELLOW)
		canvas.rect(-tw, tw, s * (1470.0 + tw - 0.75), s * (1470.0 + tw - 0.5), PAINT_YELLOW)
	canvas.rect(-0.15, 0.15, -1470.0, 1470.0, PAINT_YELLOW)
	# Each connector's centreline, from Alpha's edge in to its centreline.
	for c in CONNECTORS:
		var along := along_to_x(c, ALPHA_X - tw - 1.0)
		var stop := along_to_x(c, ALPHA_X)
		while along < stop:
			var p := connector_point(c, along)
			var lateral := ALPHA_X - p.x
			canvas.rect(lateral - 0.25, lateral + 0.25, p.z - 0.25, p.z + 0.25, PAINT_YELLOW)
			along += 0.2
	_strip(Vector3(ALPHA_X, 0.0, -end), Vector3(ALPHA_X, 0.0, end), tw + SHOULDER, 0.04, canvas)

func _build_connector(c: Dictionary) -> void:
	var f: Array = c.fillets
	var reach := TAXIWAY_HALF_WIDTH + maxf(maxf(f[0], f[1]), maxf(f[2], f[3])) + SHOULDER
	var from := -6.0
	var to := along_to_x(c, ALPHA_X)
	var canvas := StripCanvas.new(reach, from, to, PIXEL_M, PIXEL_M)
	var hold := along_to_x(c, HOLD_X)
	var into_alpha := along_to_x(c, ALPHA_X - TAXIWAY_HALF_WIDTH)
	var along := from
	while along < to:
		var a1 := along + PIXEL_M
		var w := half_widths(c, along)
		canvas.rect(-w.x - SHOULDER, w.y + SHOULDER, along, a1, SHOULDER_COLOR)
		canvas.rect(-w.x, w.y, along, a1, ASPHALT)
		if along > 0.0 and along < into_alpha:
			_edge_line(canvas, -w.x, along, a1)
			_edge_line(canvas, w.y, along, a1)
		along = a1
	canvas.rect(-0.15, 0.15, 0.0, to, PAINT_YELLOW)
	# Holding position marking: two solid lines on the side the aircraft
	# waits on, two dashed ones on the runway side.
	var w := half_widths(c, hold)
	for line in 4:
		var a0 := hold + 1.0 - 0.5 * line
		if line < 2:
			canvas.rect(-w.x, w.y, a0, a0 + 0.25, PAINT_YELLOW)
		else:
			var l := -w.x
			while l < w.y:
				canvas.rect(l, minf(l + 0.9, w.y), a0, a0 + 0.25, PAINT_YELLOW)
				l += 1.8
	# Enhanced centreline: dashes either side for 45 m before the holding
	# position.
	var dash := hold + 1.5
	while dash < hold + 46.5:
		for s in [-1.0, 1.0]:
			canvas.rect(s * 0.45, s * 0.75, dash, dash + 3.0, PAINT_YELLOW)
		dash += 3.9
	_strip(connector_point(c, from), connector_point(c, to), reach, 0.035, canvas)

func _build_apron() -> void:
	var size := Vector2(APRON_X.y - APRON_X.x, APRON_Z.y - APRON_Z.x)
	var px := 0.5
	# Columns run east (+Z), rows north (+X).
	var image := Image.create(ceili(size.y / px), ceili(size.x / px), false, Image.FORMAT_RGBA8)
	image.fill(CONCRETE)
	var paint := func(x0: float, x1: float, z0: float, z1: float, color: Color) -> void:
		var c0 := roundi((minf(z0, z1) - APRON_Z.x) / px)
		var c1 := maxi(roundi((maxf(z0, z1) - APRON_Z.x) / px), c0 + 1)
		var r0 := roundi((minf(x0, x1) - APRON_X.x) / px)
		var r1 := maxi(roundi((maxf(x0, x1) - APRON_X.x) / px), r0 + 1)
		image.fill_rect(Rect2i(c0, r0, c1 - c0, r1 - r0), color)
	var random := RandomNumberGenerator.new()
	random.seed = 1
	var x := APRON_X.x
	while x < APRON_X.y:
		var z := APRON_Z.x
		while z < APRON_Z.y:
			var shade := random.randf_range(-0.03, 0.03)
			paint.call(x, x + 7.5, z, z + 7.5, Color(CONCRETE.r + shade, CONCRETE.g + shade, CONCRETE.b + shade))
			paint.call(x, x + 0.5, z, z + 7.5, JOINT)
			paint.call(x, x + 7.5, z, z + 0.5, JOINT)
			z += 7.5
		x += 7.5
	# Apron edge line on the three sides away from Alpha.
	paint.call(APRON_X.y - 1.0, APRON_X.y - 0.5, APRON_Z.x, APRON_Z.y, PAINT_YELLOW)
	for z in [APRON_Z.x + 0.5, APRON_Z.y - 1.0]:
		paint.call(APRON_X.x, APRON_X.y, z, z + 0.5, PAINT_YELLOW)
	# Stand 1: the line Helga taxis out along to Alpha, and the stop bar
	# under its nose wheel.
	var nose_x := STAND.x - 9.15
	paint.call(APRON_X.x, nose_x, STAND.z - 0.25, STAND.z + 0.25, PAINT_YELLOW)
	paint.call(nose_x - 0.25, nose_x + 0.25, STAND.z - 4.0, STAND.z + 4.0, PAINT_YELLOW)
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var corners := [[APRON_X.x, APRON_Z.x], [APRON_X.x, APRON_Z.y], [APRON_X.y, APRON_Z.y], [APRON_X.y, APRON_Z.x]]
	for i in [0, 2, 1, 0, 3, 2]: # clockwise seen from above: the face Godot treats as the front
		var c: Array = corners[i]
		tool.set_normal(Vector3.UP)
		tool.set_uv(Vector2((c[1] - APRON_Z.x) / size.y, (c[0] - APRON_X.x) / size.x))
		tool.add_vertex(Vector3(c[0], 0.03, c[1]))
	_add_textured(tool.commit(), image)

# --- Signs ----------------------------------------------------------------

## The runway holding position sign, and the taxiway location sign beside
## it, on both sides of each connector, facing aircraft coming from Alpha.
func _holding_position(c: Dictionary) -> void:
	var along := along_to_x(c, HOLD_X) + 2.0
	var w := half_widths(c, along)
	var facing := direction(c)
	for side in [-1.0, 1.0]:
		var lateral: float = (w.y if side > 0.0 else w.x) + 6.0
		var base: Vector3 = connector_point(c, along) + right_of(c) * side * lateral
		_sign(base, facing, c.sign, Color(0.78, 0.06, 0.05), Color.WHITE)
		_sign(base + right_of(c) * side * (0.75 * c.sign.length() + 2.2), facing, c.name, Color(0.05, 0.05, 0.05), PAINT_YELLOW)

func _sign(base: Vector3, facing: Vector3, text: String, panel: Color, ink: Color) -> void:
	var node := Node3D.new()
	add_child(node)
	# The face, local +Z, looks back along `facing` towards the reader.
	node.transform = Transform3D(Basis.looking_at(-facing, Vector3.UP), base + Vector3(0.0, 0.03, 0.0))
	var width := 0.75 * text.length() + 1.0
	node.add_child(HelgaMeshShapes.box(Vector3(width, 1.0, 0.25), Vector3(0.0, 1.15, 0.0), HelgaMeshShapes.material(panel, 0.0, 0.8)))
	for s in [-1.0, 1.0]:
		node.add_child(HelgaMeshShapes.box(Vector3(0.12, 0.65, 0.12), Vector3(s * (width * 0.5 - 0.3), 0.33, 0.0), HelgaMeshShapes.material(Color(0.3, 0.3, 0.32))))
	var label := Label3D.new()
	label.text = text
	label.font_size = 128
	label.pixel_size = 0.0055
	label.modulate = ink
	label.outline_size = 0
	label.double_sided = false
	label.position = Vector3(0.0, 1.15, 0.14)
	node.add_child(label)

# --- Lights ---------------------------------------------------------------

func _lamp(at: Vector3, color: Color, kind: int, aim := 0.0, setting := 0.0, size := 0.35) -> void:
	_lamps.append([at, color, kind, aim, setting, size])

func _box(center: Vector3, size: Vector3) -> void:
	_fixtures.append(Transform3D(Basis.from_scale(size), center))

func _ground(x: float, z: float) -> float:
	if _terrain != null and _terrain.has_method("get_height_at"):
		return float(_terrain.call("get_height_at", x, z))
	return 0.0

func _runway_lights() -> void:
	var half := RUNWAY_HALF_LENGTH
	# Edge lights: white, yellow over the last 600 m as an aircraft rolling
	# towards that end sees them.
	var z := -half
	while z <= half + 0.1:
		for side in [-1.0, 1.0]:
			var p := Vector3(side * (RUNWAY_HALF_WIDTH + 1.5), 0.4, z)
			_lamp(p, YELLOW_LAMP if z < -half + 600.0 else WHITE_LAMP, Lamp.AIMED, AIM_EAST)
			_lamp(p, YELLOW_LAMP if z > half - 600.0 else WHITE_LAMP, Lamp.AIMED, AIM_WEST)
			_box(p - Vector3(0.0, 0.2, 0.0), Vector3(0.12, 0.4, 0.12))
		z += 60.0
	# Threshold (green, seen on the approach) and runway end (red, seen
	# from the runway) at both ends.
	for i in 21:
		var x := -RUNWAY_HALF_WIDTH + 3.0 * i
		_lamp(Vector3(x, 0.15, half + 1.0), GREEN_LAMP, Lamp.AIMED, AIM_EAST, 0.0, 0.45)
		_lamp(Vector3(x, 0.15, half + 1.0), RED_LAMP, Lamp.AIMED, AIM_WEST, 0.0, 0.45)
		_lamp(Vector3(x, 0.15, -half - 1.0), GREEN_LAMP, Lamp.AIMED, AIM_WEST, 0.0, 0.45)
		_lamp(Vector3(x, 0.15, -half - 1.0), RED_LAMP, Lamp.AIMED, AIM_EAST, 0.0, 0.45)
	# Centreline: white, then alternating red and white over the last 900 m,
	# red over the last 300 m, for each direction.
	var k := 0
	z = -half + 15.0
	while z < half:
		_lamp(Vector3(0.6, 0.08, z), _centreline_color(z + half, k), Lamp.AIMED, AIM_EAST, 0.0, 0.25)
		_lamp(Vector3(0.6, 0.08, z), _centreline_color(half - z, k), Lamp.AIMED, AIM_WEST, 0.0, 0.25)
		z += 15.0
		k += 1
	# Touchdown zone lights for 27: rows of three either side, every 30 m
	# for the first 900 m.
	for s in range(30, 901, 30):
		for side in [-1.0, 1.0]:
			for j in 3:
				_lamp(Vector3(side * (11.4 + 1.5 * j), 0.08, half - s), WHITE_LAMP, Lamp.AIMED, AIM_EAST, 0.0, 0.25)

static func _centreline_color(remaining: float, k: int) -> Color:
	if remaining < 300.0:
		return RED_LAMP
	if remaining < 900.0:
		return RED_LAMP if k % 2 == 0 else WHITE_LAMP
	return WHITE_LAMP

## ALSF-2 for Runway 27: a five-lamp bar every 30 m out to 720 m on the
## extended centreline, red side rows over the first 270 m, crossbars at
## 150 m and 300 m, and sequenced flashers from 330 m out, which run
## towards the threshold twice a second. Lamps sit on poles.
func _approach_lights() -> void:
	var t := RUNWAY_HALF_LENGTH
	for k in range(1, 25):
		var z := t + 30.0 * k
		var y := maxf(_ground(0.0, z), 0.0) + 0.7
		var bars: Array[Vector2] = [Vector2(-2.3, 2.3)] # lateral extents of the bars at this station
		for j in 5:
			_lamp(Vector3(-2.1 + 1.05 * j, y, z), WHITE_LAMP, Lamp.AIMED, AIM_EAST, 0.0, 0.5)
		if k <= 9:
			for side in [-1.0, 1.0]:
				for j in 3:
					_lamp(Vector3(side * (11.4 + 1.5 * j), y, z), RED_LAMP, Lamp.AIMED, AIM_EAST, 0.0, 0.5)
				bars.append(Vector2(side * 11.0, side * 15.0))
		if k == 5 or k == 10:
			var count := 4 if k == 5 else 8
			for side in [-1.0, 1.0]:
				for j in count:
					_lamp(Vector3(side * (4.0 + 1.5 * j), y, z), WHITE_LAMP, Lamp.AIMED, AIM_EAST, 0.0, 0.5)
				bars.append(Vector2(side * 3.6, side * (4.4 + 1.5 * (count - 1))))
		if k >= 11:
			_lamp(Vector3(0.0, y + 0.45, z - 0.3), WHITE_LAMP, Lamp.FLASHER, AIM_EAST, (24 - k) * 0.035, 1.0)
		for bar in bars:
			var middle := (bar.x + bar.y) * 0.5
			var ground := _ground(middle, z)
			_box(Vector3(middle, y - 0.08, z), Vector3(absf(bar.y - bar.x), 0.1, 0.1))
			_box(Vector3(middle, (ground + y) * 0.5, z), Vector3(0.12, y - ground, 0.12))

func _papi() -> void:
	for unit in PAPI_ANGLES.size():
		var lamp := papi_position(unit)
		_lamp(lamp, WHITE_LAMP, Lamp.PAPI, AIM_EAST, PAPI_ANGLES[unit], 0.8)
		_box(lamp + Vector3(0.0, -0.05, 0.25), Vector3(1.6, 0.6, 0.9))
		for s in [-1.0, 1.0]:
			_box(Vector3(lamp.x + s * 0.6, 0.3, lamp.z + 0.25), Vector3(0.1, 0.6, 0.1))

func _taxiway_lights() -> void:
	var tw := TAXIWAY_HALF_WIDTH
	var openings := _alpha_openings()
	var z := -1470.0 - tw
	while z <= 1470.0 + tw:
		if _outside(z, openings):
			_taxi_lamp(Vector3(ALPHA_X - tw - 1.0, 0.0, z))
		if _outside(z, [APRON_Z]):
			_taxi_lamp(Vector3(ALPHA_X + tw + 1.0, 0.0, z))
		z += 30.0
	for c in CONNECTORS:
		var along := 4.0
		var into_alpha := along_to_x(c, ALPHA_X - tw) - 4.0
		while along < into_alpha:
			var w := half_widths(c, along)
			_taxi_lamp(connector_point(c, along) - right_of(c) * (w.x + 1.0))
			_taxi_lamp(connector_point(c, along) + right_of(c) * (w.y + 1.0))
			along += 15.0
		# Runway guard lights: a pair each side, flashing alternately.
		var hold := along_to_x(c, HOLD_X) + 2.0
		var hw := half_widths(c, hold)
		for side in [-1.0, 1.0]:
			var lateral: float = (hw.y if side > 0.0 else hw.x) + 3.0
			var base: Vector3 = connector_point(c, hold) + right_of(c) * side * lateral
			var aim := atan2(direction(c).x, direction(c).z)
			for j in 2:
				_lamp(base + right_of(c) * side * 0.6 * j + Vector3(0.0, 0.9, 0.0), YELLOW_LAMP, Lamp.GUARD, aim, 0.5 * j, 0.45)
			_box(base + right_of(c) * side * 0.3 + Vector3(0.0, 0.45, 0.0), Vector3(0.1, 0.9, 0.1))
	# Round the apron, apart from its side on Alpha.
	var x := APRON_X.x + 15.0
	while x <= APRON_X.y:
		for edge in [APRON_Z.x - 1.0, APRON_Z.y + 1.0]:
			_taxi_lamp(Vector3(x, 0.0, edge))
		x += 30.0
	z = APRON_Z.x
	while z <= APRON_Z.y:
		_taxi_lamp(Vector3(APRON_X.y + 1.0, 0.0, z))
		z += 30.0

func _taxi_lamp(at: Vector3) -> void:
	_lamp(Vector3(at.x, 0.35, at.z), BLUE_LAMP, Lamp.STEADY, 0.0, 0.0, 0.3)
	_box(Vector3(at.x, 0.17, at.z), Vector3(0.1, 0.34, 0.1))

func _build_lamps() -> void:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.use_custom_data = true
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	multimesh.mesh = quad
	multimesh.instance_count = _lamps.size()
	for i in _lamps.size():
		var lamp: Array = _lamps[i]
		multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, lamp[0]))
		multimesh.set_instance_color(i, lamp[1])
		multimesh.set_instance_custom_data(i, Color(lamp[2], lamp[3], lamp[4], lamp[5]))
	var shader := Shader.new()
	shader.code = LAMP_SHADER
	var material := ShaderMaterial.new()
	material.shader = shader
	var instance := MultiMeshInstance3D.new()
	instance.name = "Lamps"
	instance.multimesh = multimesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.extra_cull_margin = 200.0
	add_child(instance)

func _build_fixtures() -> void:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	multimesh.mesh = box
	multimesh.instance_count = _fixtures.size()
	for i in _fixtures.size():
		multimesh.set_instance_transform(i, _fixtures[i])
	var instance := MultiMeshInstance3D.new()
	instance.name = "LightFixtures"
	instance.multimesh = multimesh
	instance.material_override = HelgaMeshShapes.material(Color(0.42, 0.43, 0.45), 0.6, 0.5)
	add_child(instance)
