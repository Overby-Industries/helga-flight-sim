class_name HelgaWindscreens
extends Node3D
## Cockpit windows: two teardrops, one each side of the nose's centre line,
## after the pilot's sketch. Each narrows to a squared-off bottom low and
## near the centre line and swells to a round end high and outboard, so
## from the side it reads as a swept teardrop, forward and low to aft and
## high, and from the front the pair look like eyes. The openings are real,
## so the cockpit camera looks out through them.
##
## The right window's outline is drawn as the sketch's FRONT view (x, y) and
## mirrored for the left. The nose only gets wider and taller going aft, so
## each (x, y) in that view is exactly one point on the hull. At load this
## node:
##  * swaps the hull's material for one that cuts the windows out, paints
##    the hull in the livery (godot/shaders/livery.gdshaderinc) with black
##    tiles framing each window, and paints the inside of the shell as a
##    dark cockpit liner,
##  * builds tinted glass that follows the hull surface (dark from outside,
##    nearly clear from inside), and a frame around each window.
## Like the wheel wells, it works on whatever .glb is loaded, so the model
## file never needs editing. It must come after LandingGear in the scene,
## which rebuilds the hull mesh when it cuts the wheel wells.
##
## Coordinates are in the aircraft's own space (forward = -Z, up = +Y).
## This node must sit at an identity transform under the aircraft.

@export var airframe_path: NodePath

@export_group("Right window, front view (metres)")
## The squared-off bottom: its height, and where it starts and ends across.
@export var bottom_y := 1.2
@export var bottom_inner_x := 0.36
@export var bottom_outer_x := 0.74
## Radius of the bottom's two corners.
@export var corner_radius := 0.09
## The round end, high and outboard: its centre and radius.
@export var round_center := Vector2(1.02, 1.88)
@export var round_radius := 0.40
## How far each long side bows outward, as a share of its length (0 is
## straight).
@export var side_bow := 0.04

## The outline is only applied forward of this station, so it can never cut
## anything farther aft.
const AFT_LIMIT_Z := -8.0
const FRAME_RADIUS := 0.032
## Passes that round off the frame where it crosses the nose's flat facets.
## Each moves it only millimetres, so it still covers the cut edge.
const FRAME_SMOOTHING := 6
const OUTLINE_POINTS := 56 ## the most the hull shader takes
## The band of black tiles framing each window (the livery's, see
## godot/shaders/livery.gdshaderinc), measured from the front.
const FRAME_TILES_M := 0.16
const GLASS_SPACING := 0.05 ## metres between the glass mesh's points

const HULL_SHADER := """
shader_type spatial;
render_mode cull_disabled;
#include "res://shaders/livery.gdshaderinc"
uniform vec4 liner_color : source_color;
uniform mat4 to_aircraft;
uniform vec2 window_outline[56];
uniform int window_points;
uniform vec4 window_box; // the right window's outline: min x, min y, max x, max y
uniform float aft_limit_z;
uniform float frame_width; // the black tiles framing each window, metres
varying vec3 craft_pos;
varying vec3 craft_normal;
void vertex() {
	craft_pos = (to_aircraft * vec4(VERTEX, 1.0)).xyz;
	craft_normal = (to_aircraft * vec4(NORMAL, 0.0)).xyz;
}
bool in_window(vec2 p) {
	if (p.x < window_box.x || p.y < window_box.y || p.x > window_box.z || p.y > window_box.w) {
		return false;
	}
	bool inside = false;
	int j = window_points - 1;
	for (int i = 0; i < window_points; i++) {
		vec2 a = window_outline[i];
		vec2 b = window_outline[j];
		if ((a.y > p.y) != (b.y > p.y) && p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x) {
			inside = !inside;
		}
		j = i;
	}
	return inside;
}
// How far p is from the window's outline, seen from the front.
float outline_distance(vec2 p) {
	float d = 1e9;
	int j = window_points - 1;
	for (int i = 0; i < window_points; i++) {
		vec2 a = window_outline[j];
		vec2 ab = window_outline[i] - a;
		vec2 ap = p - a;
		d = min(d, length(ap - ab * clamp(dot(ap, ab) / dot(ab, ab), 0.0, 1.0)));
		j = i;
	}
	return d;
}
void fragment() {
	// The left window is the right one mirrored.
	vec2 front = vec2(abs(craft_pos.x), craft_pos.y);
	bool forward = craft_pos.z < aft_limit_z;
	if (forward && in_window(front)) {
		discard;
	}
	if (FRONT_FACING) {
		// Black tiles frame each window, as on the Shuttle.
		float framed = 0.0;
		vec4 near = window_box + vec4(-frame_width, -frame_width, frame_width, frame_width);
		if (forward && front.x > near.x && front.y > near.y && front.x < near.z && front.y < near.w) {
			float d = outline_distance(front);
			float soft = max(fwidth(d), 1e-4);
			framed = 1.0 - smoothstep(frame_width - soft, frame_width + soft, d);
		}
		vec3 albedo;
		float roughness;
		livery(craft_pos, craft_normal, framed, albedo, roughness);
		ALBEDO = albedo;
		ROUGHNESS = roughness;
		METALLIC = 0.0;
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

## Each window, built at load: side (-1 left, +1 right), its front-view
## outline, the outline on the hull, the glass's triangles seen from above
## (x, z), and the hull point and outward normal at its middle. For the
## heat sensors and the HUD's planform.
var windows: Array[Dictionary] = []

## Forward hull triangles in aircraft space: [[p0, p1, p2], [n0, n1, n2]].
var _skin: Array = []
var _outline := PackedVector2Array()

func _ready() -> void:
	_outline = outline()
	var airframe := get_node_or_null(airframe_path)
	var hull: MeshInstance3D = null
	if airframe != null:
		hull = airframe.find_child("Body", true, false) as MeshInstance3D
	if hull == null or hull.mesh == null:
		push_warning("HelgaWindscreens: no 'Body' mesh in the airframe, so no windows")
		return
	var aircraft := get_parent() as Node3D
	var to_aircraft := aircraft.global_transform.affine_inverse() * hull.global_transform
	_collect_forward_skin(hull.mesh, to_aircraft)
	_cut_hull(hull, to_aircraft)
	var glass := SurfaceTool.new()
	glass.begin(Mesh.PRIMITIVE_TRIANGLES)
	var frame := SurfaceTool.new()
	frame.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side in [-1, 1]:
		var shape := PackedVector2Array()
		for p in _outline:
			shape.append(Vector2(p.x * side, p.y))
		var from_above := _add_glass(glass, shape)
		var path: Array = []
		var on_hull := PackedVector3Array()
		for p in shape:
			var hit := _surface(p.x, p.y)
			path.append(hit)
			if not hit.is_empty():
				on_hull.append(hit[0])
		path.append(path[0])
		_add_tube(frame, path, FRAME_RADIUS)
		var middle := _surface(_centroid(shape).x, _centroid(shape).y)
		windows.append({"side": side, "outline": shape, "outline_3d": on_hull, "top_triangles": from_above,
				"center": middle[0] if not middle.is_empty() else Vector3.ZERO,
				"normal": middle[1] if not middle.is_empty() else Vector3.UP})
	_add_glass_node(glass)
	_add_frame_node(frame)

## The right window's front-view outline, counterclockwise: the squared
## bottom, the outer side up to the round end, around it, and the inner side
## back down. Each long side is tangent to the round end, and bows out a
## little; the bottom's corners are rounded.
func outline() -> PackedVector2Array:
	var inner := Vector2(bottom_inner_x, bottom_y)
	var outer := Vector2(bottom_outer_x, bottom_y)
	var leave := _tangent(outer, 1.0) # where the outer side meets the round end
	var join := _tangent(inner, -1.0) # and the inner side
	var corner_points := 5
	var side_points := 6
	var bottom_points := 4
	var arc_points := OUTLINE_POINTS - 2 * (corner_points + side_points) - bottom_points
	var out := PackedVector2Array()
	# The bottom, inner corner to outer corner.
	out.append_array(_corner(join, inner, outer, corner_points))
	for i in range(1, bottom_points + 1):
		out.append(inner.lerp(outer, float(i) / (bottom_points + 1)))
	out.append_array(_corner(inner, outer, leave, corner_points))
	# The outer side up to the round end.
	out.append_array(_bowed(outer, leave, side_points))
	# Around the round end, counterclockwise, from one tangent to the other.
	var from := (leave - round_center).angle()
	var to := (join - round_center).angle()
	while to <= from:
		to += TAU
	for i in arc_points:
		var angle := lerpf(from, to, float(i) / (arc_points - 1))
		out.append(round_center + Vector2.from_angle(angle) * round_radius)
	# The inner side back down to the bottom.
	out.append_array(_bowed(join, inner, side_points))
	return out

## Where a line from `from` touches the round end: on the side that leaves
## the circle on the line's left (sign 1) or right (sign -1), going up.
func _tangent(from: Vector2, sign_: float) -> Vector2:
	var to_center := round_center - from
	var spread := asin(clampf(round_radius / to_center.length(), -1.0, 1.0))
	var direction := to_center.normalized().rotated(-sign_ * spread)
	var reach := sqrt(maxf(to_center.length_squared() - round_radius * round_radius, 0.0))
	return from + direction * reach

## Points strictly between a and b along a side bowed gently outward (away
## from the round end's centre).
func _bowed(a: Vector2, b: Vector2, count: int) -> PackedVector2Array:
	var bow := (b - a).orthogonal().normalized() * (b - a).length() * side_bow
	if bow.dot((a + b) * 0.5 - round_center) < 0.0:
		bow = -bow
	var control := (a + b) * 0.5 + bow
	var out := PackedVector2Array()
	for i in range(1, count + 1):
		var t := float(i) / (count + 1)
		out.append(a.lerp(control, t).lerp(control.lerp(b, t), t))
	return out

## A rounded corner at `at`, between the edges from `before` and to `after`.
func _corner(before: Vector2, at: Vector2, after: Vector2, count: int) -> PackedVector2Array:
	var start := at + (before - at).normalized() * corner_radius
	var finish := at + (after - at).normalized() * corner_radius
	var out := PackedVector2Array()
	for i in count:
		var t := float(i) / (count - 1)
		out.append(start.lerp(at, t).lerp(at.lerp(finish, t), t))
	return out

func _cut_hull(hull: MeshInstance3D, to_aircraft: Transform3D) -> void:
	var shader := Shader.new()
	shader.code = HULL_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("liner_color", Color(0.09, 0.095, 0.11))
	mat.set_shader_parameter("frame_width", FRAME_TILES_M)
	mat.set_shader_parameter("to_aircraft", Projection(to_aircraft))
	mat.set_shader_parameter("window_outline", _outline)
	mat.set_shader_parameter("window_points", _outline.size())
	var box := _bounds(_outline)
	mat.set_shader_parameter("window_box", Vector4(box.position.x, box.position.y, box.end.x, box.end.y))
	mat.set_shader_parameter("aft_limit_z", AFT_LIMIT_Z)
	hull.material_override = mat

func _bounds(poly: PackedVector2Array) -> Rect2:
	var box := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		box = box.expand(p)
	return box

func _centroid(poly: PackedVector2Array) -> Vector2:
	var area := 0.0
	var c := Vector2.ZERO
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var cross := a.cross(b)
		area += cross
		c += (a + b) * cross
	return c / (3.0 * area)

func _collect_forward_skin(mesh: Mesh, xform: Transform3D) -> void:
	var box := _bounds(_outline).grow(0.1)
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
			# Either window: the mirrored box covers both sides.
			if lo.z < AFT_LIMIT_Z and hi.x >= -box.end.x and lo.x <= box.end.x and hi.y >= box.position.y and lo.y <= box.end.y:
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

## Glass over one window: points spread through its front-view outline,
## triangulated, and each laid on the hull so the glass follows its curve.
## Returns the triangles seen from above, as (x, z) corners.
func _add_glass(st: SurfaceTool, shape: PackedVector2Array) -> PackedVector2Array:
	var from_above := PackedVector2Array()
	var points := shape.duplicate()
	var box := _bounds(shape)
	var y := box.position.y + GLASS_SPACING * 0.5
	while y < box.end.y:
		var x := box.position.x + GLASS_SPACING * 0.5
		while x < box.end.x:
			var p := Vector2(x, y)
			# Inside, and not crowding the edge.
			if Geometry2D.is_point_in_polygon(p, shape) and _edge_distance(p, shape) > GLASS_SPACING * 0.4:
				points.append(p)
			x += GLASS_SPACING
		y += GLASS_SPACING
	var on_hull: Array = []
	for p in points:
		on_hull.append(_surface(p.x, p.y))
	var missed := 0
	var triangles := Geometry2D.triangulate_delaunay(points)
	for t in range(0, triangles.size(), 3):
		var ids := [triangles[t], triangles[t + 1], triangles[t + 2]]
		var middle: Vector2 = (points[ids[0]] + points[ids[1]] + points[ids[2]]) / 3.0
		if not Geometry2D.is_point_in_polygon(middle, shape):
			continue
		var a: Array = on_hull[ids[0]]
		var b: Array = on_hull[ids[1]]
		var c: Array = on_hull[ids[2]]
		if a.is_empty() or b.is_empty() or c.is_empty():
			missed += 1
			continue
		# Godot's front faces wind clockwise: keep them outward.
		if (b[0] - a[0]).cross(c[0] - a[0]).dot(a[1]) > 0.0:
			var swap := b
			b = c
			c = swap
		for v in [a, b, c]:
			st.set_normal(v[1])
			st.add_vertex(v[0])
			from_above.append(Vector2(v[0].x, v[0].z))
	if missed > 0:
		push_warning("HelgaWindscreens: %d glass triangles fall outside the nose; check the outline" % missed)
	return from_above

func _edge_distance(p: Vector2, shape: PackedVector2Array) -> float:
	var best := INF
	for i in shape.size():
		var closest := Geometry2D.get_closest_point_to_segment(p, shape[i], shape[(i + 1) % shape.size()])
		best = minf(best, p.distance_to(closest))
	return best

func _add_glass_node(st: SurfaceTool) -> void:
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

func _add_frame_node(st: SurfaceTool) -> void:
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
