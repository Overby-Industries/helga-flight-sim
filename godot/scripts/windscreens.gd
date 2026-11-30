class_name HelgaWindscreens
extends Node3D
## Cockpit windscreens: the wrap-around crescent from the pilot's front
## and side sketches, split by slim posts into a pane for each pilot and
## a quarter window on each side. The openings are real, so the cockpit
## camera looks out through them.
##
## The outline is drawn as the sketches' FRONT view: a band between a
## sill curve and a head curve across x = -half_width .. +half_width.
## The nose only gets wider and taller going aft, so each (x, y) in that
## view is exactly one point on the hull. At load this node:
##  * swaps the hull's material for one that cuts the band out and paints
##    the inside of the shell as a dark cockpit liner,
##  * builds tinted glass that follows the hull surface (dark from
##    outside, nearly clear from inside), and the frame and posts.
## Like the wheel wells, it works on whatever .glb is loaded, so the
## model file never needs editing. It must come after LandingGear in the
## scene, which rebuilds the hull mesh when it cuts the wheel wells.
##
## Coordinates are in the aircraft's own space (forward = -Z, up = +Y).
## This node must sit at an identity transform under the aircraft.

@export var airframe_path: NodePath

@export_group("Outline (front view, metres)")
@export var half_width: float = 1.2
@export var sill_center_y: float = 1.58
@export var sill_corner_y: float = 1.82
@export var head_center_y: float = 2.2
@export var head_corner_y: float = 2.26
## Frame posts between panes. Empty gives a one-piece windscreen.
@export var post_x: PackedFloat32Array = PackedFloat32Array([-0.9, 0.0, 0.9])

## The front-view outline is only applied forward of this station, so it
## can never cut anything farther aft.
const AFT_LIMIT_Z := -8.0
const FRAME_RADIUS := 0.032
const POST_RADIUS := 0.02
## Passes that round off the frame where it crosses the nose's flat facets.
## Each moves it only millimetres, so it still covers the cut edge.
const FRAME_SMOOTHING := 6
const GLASS_COLUMNS := 64
const GLASS_ROWS := 8

const HULL_SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform vec4 skin_color : source_color;
uniform float skin_metallic;
uniform float skin_roughness;
uniform vec4 liner_color : source_color;
uniform mat4 to_aircraft;
uniform float half_width;
uniform vec2 sill;
uniform vec2 head;
uniform float aft_limit_z;
varying vec3 craft_pos;
void vertex() {
	craft_pos = (to_aircraft * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	float u = craft_pos.x / half_width;
	if (abs(u) < 1.0 && craft_pos.z < aft_limit_z) {
		float curve = u * u;
		if (craft_pos.y > mix(sill.x, sill.y, curve) && craft_pos.y < mix(head.x, head.y, curve)) {
			discard;
		}
	}
	if (FRONT_FACING) {
		ALBEDO = skin_color.rgb;
		METALLIC = skin_metallic;
		ROUGHNESS = skin_roughness;
	} else {
		ALBEDO = liner_color.rgb;
		METALLIC = 0.0;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
	}
}
"""

const GLASS_SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform vec4 outside_tint : source_color;
uniform vec4 inside_tint : source_color;
void fragment() {
	if (FRONT_FACING) {
		ALBEDO = outside_tint.rgb;
		ALPHA = outside_tint.a;
		METALLIC = 0.6;
		ROUGHNESS = 0.08;
	} else {
		ALBEDO = inside_tint.rgb;
		ALPHA = inside_tint.a;
		METALLIC = 0.0;
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
	}
}
"""

## Forward hull triangles in aircraft space: [[p0, p1, p2], [n0, n1, n2]].
var _skin: Array = []

func _ready() -> void:
	var airframe := get_node_or_null(airframe_path)
	var hull: MeshInstance3D = null
	if airframe != null:
		hull = airframe.find_child("Body", true, false) as MeshInstance3D
	if hull == null or hull.mesh == null:
		push_warning("HelgaWindscreens: no 'Body' mesh in the airframe, so no windscreens")
		return
	var aircraft := get_parent() as Node3D
	var to_aircraft := aircraft.global_transform.affine_inverse() * hull.global_transform
	_collect_forward_skin(hull.mesh, to_aircraft)
	_cut_hull(hull, to_aircraft)
	_build_glass()
	_build_frame()

func sill_y(x: float) -> float:
	return lerpf(sill_center_y, sill_corner_y, pow(x / half_width, 2.0))

func head_y(x: float) -> float:
	return lerpf(head_center_y, head_corner_y, pow(x / half_width, 2.0))

func _cut_hull(hull: MeshInstance3D, to_aircraft: Transform3D) -> void:
	var original := hull.get_active_material(0) as BaseMaterial3D
	var shader := Shader.new()
	shader.code = HULL_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("skin_color", original.albedo_color if original != null else Color(0.65, 0.67, 0.8))
	mat.set_shader_parameter("skin_metallic", original.metallic if original != null else 0.25)
	mat.set_shader_parameter("skin_roughness", original.roughness if original != null else 0.55)
	mat.set_shader_parameter("liner_color", Color(0.09, 0.095, 0.11))
	mat.set_shader_parameter("to_aircraft", Projection(to_aircraft))
	mat.set_shader_parameter("half_width", half_width)
	mat.set_shader_parameter("sill", Vector2(sill_center_y, sill_corner_y))
	mat.set_shader_parameter("head", Vector2(head_center_y, head_corner_y))
	mat.set_shader_parameter("aft_limit_z", AFT_LIMIT_Z)
	hull.material_override = mat

func _collect_forward_skin(mesh: Mesh, xform: Transform3D) -> void:
	var low := minf(sill_center_y, sill_corner_y)
	var high := maxf(head_center_y, head_corner_y)
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var indices = arrays[Mesh.ARRAY_INDEX]
		if indices == null or indices.is_empty():
			indices = PackedInt32Array(range(verts.size()))
		for t in range(0, indices.size(), 3):
			var p: Array[Vector3] = []
			var n: Array[Vector3] = []
			for k in 3:
				p.append(xform * verts[indices[t + k]])
				n.append((xform.basis * normals[indices[t + k]]).normalized())
			var lo := p[0].min(p[1]).min(p[2])
			var hi := p[0].max(p[1]).max(p[2])
			if lo.z < AFT_LIMIT_Z and hi.x >= -half_width and lo.x <= half_width and hi.y >= low and lo.y <= high:
				_skin.append([p, n])

## Hull point seen at (x, y) from straight ahead, as [position, normal];
## empty if the nose isn't there.
func _surface(x: float, y: float) -> Array:
	var best: Array = []
	var best_z := INF
	for tri in _skin:
		var a: Vector3 = tri[0][0]
		var b: Vector3 = tri[0][1]
		var c: Vector3 = tri[0][2]
		var det := (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
		if absf(det) < 1e-9:
			continue
		var u := ((b.y - c.y) * (x - c.x) + (c.x - b.x) * (y - c.y)) / det
		var v := ((c.y - a.y) * (x - c.x) + (a.x - c.x) * (y - c.y)) / det
		var w := 1.0 - u - v
		if u < -0.001 or v < -0.001 or w < -0.001:
			continue
		var z := u * a.z + v * b.z + w * c.z
		if z < best_z:
			best_z = z
			var normal: Vector3 = tri[1][0] * u + tri[1][1] * v + tri[1][2] * w
			best = [Vector3(x, y, z), normal.normalized()]
	return best

func _build_glass() -> void:
	var grid: Array = []
	for i in GLASS_COLUMNS + 1:
		var x := lerpf(-half_width, half_width, float(i) / GLASS_COLUMNS)
		var column: Array = []
		for j in GLASS_ROWS + 1:
			column.append(_surface(x, lerpf(sill_y(x), head_y(x), float(j) / GLASS_ROWS)))
		grid.append(column)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var missed := 0
	for i in GLASS_COLUMNS:
		for j in GLASS_ROWS:
			var quad := [grid[i][j], grid[i + 1][j], grid[i + 1][j + 1], grid[i][j + 1]]
			if quad.any(func(v): return v.is_empty()):
				missed += 1
				continue
			for tri in [[0, 1, 2], [0, 2, 3]]:
				var a: Array = quad[tri[0]]
				var b: Array = quad[tri[1]]
				var c: Array = quad[tri[2]]
				# Godot's front faces wind clockwise: keep them outward.
				if (b[0] - a[0]).cross(c[0] - a[0]).dot(a[1]) > 0.0:
					var swap := b
					b = c
					c = swap
				for v in [a, b, c]:
					st.set_normal(v[1])
					st.add_vertex(v[0])
	if missed > 0:
		push_warning("HelgaWindscreens: %d glass cells fall outside the nose; check the outline" % missed)

	var shader := Shader.new()
	shader.code = GLASS_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("outside_tint", Color(0.07, 0.13, 0.2, 0.9))
	mat.set_shader_parameter("inside_tint", Color(0.55, 0.75, 0.85, 0.05))
	var glass := MeshInstance3D.new()
	glass.name = "Glass"
	glass.mesh = st.commit()
	glass.material_override = mat
	glass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(glass)

## Outer frame and posts, all in one mesh.
func _build_frame() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var outline: Array = []
	for i in GLASS_COLUMNS + 1:
		var x := lerpf(-half_width, half_width, float(i) / GLASS_COLUMNS)
		outline.append(_surface(x, sill_y(x)))
	for j in range(1, GLASS_ROWS):
		outline.append(_surface(half_width, lerpf(sill_y(half_width), head_y(half_width), float(j) / GLASS_ROWS)))
	for i in GLASS_COLUMNS + 1:
		var x := lerpf(half_width, -half_width, float(i) / GLASS_COLUMNS)
		outline.append(_surface(x, head_y(x)))
	for j in range(1, GLASS_ROWS):
		outline.append(_surface(-half_width, lerpf(head_y(-half_width), sill_y(-half_width), float(j) / GLASS_ROWS)))
	outline.append(outline[0])
	_add_tube(st, outline, FRAME_RADIUS)

	for x in post_x:
		var post: Array = []
		for j in GLASS_ROWS + 1:
			post.append(_surface(x, lerpf(sill_y(x), head_y(x), float(j) / GLASS_ROWS)))
		_add_tube(st, post, POST_RADIUS)

	var frame := MeshInstance3D.new()
	frame.name = "Frame"
	frame.mesh = st.commit()
	frame.material_override = HelgaMeshShapes.material(Color(0.13, 0.14, 0.16), 0.6, 0.5)
	add_child(frame)

func _smoothed(path: Array) -> Array:
	var current := path
	for pass_index in FRAME_SMOOTHING:
		var result := current.duplicate()
		for i in range(1, current.size() - 1):
			var position: Vector3 = (current[i - 1][0] + current[i][0] * 2.0 + current[i + 1][0]) * 0.25
			result[i] = [position, current[i][1]]
		current = result
	return current

## Sweeps a round section along `path`, a list of [position, normal].
func _add_tube(st: SurfaceTool, path: Array, radius: float, sides: int = 8) -> void:
	var points := _smoothed(path.filter(func(v): return not v.is_empty()))
	var rings: Array = []
	for i in points.size():
		var ahead: Vector3 = points[mini(i + 1, points.size() - 1)][0]
		var behind: Vector3 = points[maxi(i - 1, 0)][0]
		var along := (ahead - behind).normalized()
		var out: Vector3 = points[i][1]
		out = (out - along * out.dot(along)).normalized()
		var across := along.cross(out)
		var ring: Array = []
		for k in sides:
			var angle := TAU * k / sides
			var normal := out * cos(angle) + across * sin(angle)
			ring.append([points[i][0] + normal * radius, normal])
		rings.append(ring)
	for i in rings.size() - 1:
		for k in sides:
			var next := (k + 1) % sides
			for v in [rings[i][k], rings[i + 1][k], rings[i + 1][next], rings[i][k], rings[i + 1][next], rings[i][next]]:
				st.set_normal(v[1])
				st.add_vertex(v[0])
