class_name HelgaWheelBay
extends Node3D
## One wheel-well bay. At load it cuts a rectangular opening out of the
## airframe model's belly, turns the removed skin into two clamshell
## doors (so closed doors sit exactly flush with the hull), and builds
## the bay interior behind them. The imported .glb is never modified on
## disk, so re-exporting the model from XFLR5 needs no manual rework as
## long as the belly stays about where it is.
##
## All coordinates are in the aircraft's own space, and this node must sit
## at an identity transform under a parent at the aircraft origin.

const DOOR_OPEN_DEG := 92.0
const ROOF_CELLS_X := 12
const ROOF_CELLS_Z := 24
const ROOF_MARGIN := 0.04

var _doors: Array[Node3D] = []
var _door_axes: Array[Vector3] = []
var _door_signs: Array[float] = []

var _x0: float
var _x1: float
var _z0: float
var _z1: float
var _skin_ceiling: float
var _ceiling_y: float
## Every airframe triangle over the footprint, as Arrays of {p} vertices.
var _skin: Array = []

## Removed belly triangles: Arrays of {p, n} vertex dictionaries.
var _removed: Array = []
var _removed_materials: Array = []

## footprint: Rect2 in (x, z). Skin inside it and below `skin_max_y` is
## removed (that threshold separates the belly from the upper skin).
## ceiling_y is the roof of the bay interior.
func build(airframe: Node3D, aircraft: Node3D, footprint: Rect2, skin_max_y: float, ceiling_y: float) -> void:
	_x0 = footprint.position.x
	_x1 = footprint.end.x
	_z0 = footprint.position.y
	_z1 = footprint.end.y
	_skin_ceiling = skin_max_y
	_ceiling_y = ceiling_y

	var meshes: Array[MeshInstance3D] = []
	_collect_meshes(airframe, meshes)
	var to_aircraft := aircraft.global_transform.affine_inverse()
	for mi in meshes:
		_cut_mesh(mi, to_aircraft * mi.global_transform)

	if _removed.is_empty():
		push_warning("HelgaWheelBay %s: no belly skin found inside %s" % [name, footprint])
	_build_interior()
	_build_doors()

## 0 = closed flush with the belly, 1 = fully open.
func set_door_fraction(f: float) -> void:
	for i in _doors.size():
		_doors[i].basis = Basis(_door_axes[i], deg_to_rad(DOOR_OPEN_DEG) * f * _door_signs[i])

func _collect_meshes(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D and node.is_visible_in_tree() and node.mesh != null:
		out.append(node)
	for child in node.get_children():
		_collect_meshes(child, out)

func _cut_mesh(mi: MeshInstance3D, xform: Transform3D) -> void:
	var source := mi.mesh
	var result := ArrayMesh.new()
	var changed := false
	for s in source.get_surface_count():
		var arrays := source.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var indices = arrays[Mesh.ARRAY_INDEX]
		if indices == null or indices.is_empty():
			indices = PackedInt32Array(range(verts.size()))
		var mat: Material = mi.get_active_material(s)

		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var kept := 0
		for t in range(0, indices.size(), 3):
			var poly: Array = []
			for k in 3:
				var i: int = indices[t + k]
				poly.append({"l": verts[i], "p": xform * verts[i], "n": normals[i]})
			if _over_footprint(poly):
				_skin.append(poly)
			if not _may_intersect(poly):
				_emit_local(st, poly)
				kept += 1
				continue
			# Peel off everything outside the footprint, one edge at a time.
			var inside := poly
			for plane in [[0, _x0, 1.0], [0, _x1, -1.0], [2, _z0, 1.0], [2, _z1, -1.0]]:
				var outside := _clip(inside, plane[0], plane[1], -plane[2])
				kept += _emit_local(st, outside)
				inside = _clip(inside, plane[0], plane[1], plane[2])
				if inside.size() < 3:
					break
			if inside.size() < 3:
				continue
			var mean_y := 0.0
			for v in inside:
				mean_y += v.p.y
			if mean_y / inside.size() < _skin_ceiling:
				changed = true
				var world_poly: Array = []
				for v in inside:
					world_poly.append({"p": v.p, "n": (xform.basis * v.n).normalized()})
				_removed.append(world_poly)
				_removed_materials.append(mat)
			else:
				kept += _emit_local(st, inside)
		if kept > 0:
			st.commit(result)
			result.surface_set_material(result.get_surface_count() - 1, mat)
	if changed:
		mi.mesh = result

func _over_footprint(poly: Array) -> bool:
	var lo: Vector3 = poly[0].p.min(poly[1].p).min(poly[2].p)
	var hi: Vector3 = poly[0].p.max(poly[1].p).max(poly[2].p)
	return hi.x >= _x0 and lo.x <= _x1 and hi.z >= _z0 and lo.z <= _z1

func _may_intersect(poly: Array) -> bool:
	return _over_footprint(poly) and minf(minf(poly[0].p.y, poly[1].p.y), poly[2].p.y) < _skin_ceiling

## Sutherland-Hodgman against one axis-aligned plane, keeping the side
## where (p[axis] - value) * sign >= 0.
func _clip(poly: Array, axis: int, value: float, sign_: float) -> Array:
	var out: Array = []
	for i in poly.size():
		var a: Dictionary = poly[i]
		var b: Dictionary = poly[(i + 1) % poly.size()]
		var da: float = (a.p[axis] - value) * sign_
		var db: float = (b.p[axis] - value) * sign_
		if da >= 0.0:
			out.append(a)
		if (da >= 0.0) != (db >= 0.0):
			var f := da / (da - db)
			var v := {"p": a.p.lerp(b.p, f), "n": a.n.lerp(b.n, f).normalized()}
			if a.has("l"):
				v["l"] = a.l.lerp(b.l, f)
			out.append(v)
	return out

func _emit_local(st: SurfaceTool, poly: Array) -> int:
	if poly.size() < 3:
		return 0
	for i in range(1, poly.size() - 1):
		for v in [poly[0], poly[i], poly[i + 1]]:
			st.set_normal(v.n)
			st.add_vertex(v.l)
	return 1

## Height of the removed belly skin at (x, z): the lowest hit of a
## vertical line through the removed triangles.
func belly_height(x: float, z: float) -> float:
	var y := _height(_removed, x, z, true)
	return y if y != INF else -1.0

## Lowest (or highest) point where a vertical line at (x, z) crosses any of
## `polys`; +INF (or -INF) if it misses them all.
func _height(polys: Array, x: float, z: float, lowest: bool) -> float:
	var best := INF if lowest else -INF
	for poly in polys:
		for i in range(1, poly.size() - 1):
			var a: Vector3 = poly[0].p
			var b: Vector3 = poly[i].p
			var c: Vector3 = poly[i + 1].p
			var det := (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
			if absf(det) < 1e-9:
				continue
			var u := ((b.z - c.z) * (x - c.x) + (c.x - b.x) * (z - c.z)) / det
			var v := ((c.z - a.z) * (x - c.x) + (a.x - c.x) * (z - c.z)) / det
			if u >= -0.001 and v >= -0.001 and u + v <= 1.002:
				var y := u * a.y + v * b.y + (1.0 - u - v) * c.y
				best = minf(best, y) if lowest else maxf(best, y)
	return best

## Roof of the bay at (x, z): ceiling_y, pulled down wherever needed to
## stay under the airframe's upper skin (the wing-root junction dips low).
func _roof(x: float, z: float) -> float:
	var top := _height(_skin, x, z, false)
	var y := _ceiling_y if top == -INF else minf(_ceiling_y, top - ROOF_MARGIN)
	return maxf(y, belly_height(x, z))

func _build_interior() -> void:
	var liner := HelgaMeshShapes.material(Color(0.42, 0.45, 0.36), 0.2, 0.75)
	var rib := HelgaMeshShapes.material(Color(0.3, 0.32, 0.27), 0.3, 0.7)
	var line := HelgaMeshShapes.material(Color(0.65, 0.66, 0.7), 0.85, 0.3)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Four walls, from the belly contour up to the roof.
	var corners := [Vector2(_x0, _z0), Vector2(_x1, _z0), Vector2(_x1, _z1), Vector2(_x0, _z1)]
	for e in 4:
		var a: Vector2 = corners[e]
		var b: Vector2 = corners[(e + 1) % 4]
		var inward := Vector3(-(b.y - a.y), 0.0, b.x - a.x).normalized()
		var steps := ROOF_CELLS_X if e % 2 == 0 else ROOF_CELLS_Z
		for k in steps:
			var p := a.lerp(b, float(k) / steps)
			var q := a.lerp(b, float(k + 1) / steps)
			var p_low := Vector3(p.x, belly_height(p.x, p.y), p.y)
			var q_low := Vector3(q.x, belly_height(q.x, q.y), q.y)
			var p_high := Vector3(p.x, _roof(p.x, p.y), p.y)
			var q_high := Vector3(q.x, _roof(q.x, q.y), q.y)
			for vert in [p_low, q_low, q_high, p_low, q_high, p_high]:
				st.set_normal(inward)
				st.add_vertex(vert)
	for i in ROOF_CELLS_X:
		for j in ROOF_CELLS_Z:
			var quad: Array[Vector3] = []
			for c in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]:
				var x := lerpf(_x0, _x1, float(i + c.x) / ROOF_CELLS_X)
				var z := lerpf(_z0, _z1, float(j + c.y) / ROOF_CELLS_Z)
				quad.append(Vector3(x, _roof(x, z), z))
			for k in [0, 1, 2, 0, 2, 3]:
				st.set_normal(Vector3.DOWN)
				st.add_vertex(quad[k])
	var shell := MeshInstance3D.new()
	shell.mesh = st.commit()
	shell.material_override = liner
	add_child(shell)

	# Roof frames and hydraulic lines, following the roof contour.
	for k in range(1, 5):
		var z := lerpf(_z0, _z1, k / 5.0)
		for i in ROOF_CELLS_X:
			var xa := lerpf(_x0 + 0.03, _x1 - 0.03, float(i) / ROOF_CELLS_X)
			var xb := lerpf(_x0 + 0.03, _x1 - 0.03, float(i + 1) / ROOF_CELLS_X)
			add_child(HelgaMeshShapes.rod(Vector3(xa, _roof(xa, z) - 0.04, z), Vector3(xb, _roof(xb, z) - 0.04, z), 0.03, rib))
	for fx in [0.12, 0.2, 0.84]:
		var x: float = lerpf(_x0, _x1, fx)
		for j in ROOF_CELLS_Z:
			var za := lerpf(_z0 + 0.05, _z1 - 0.05, float(j) / ROOF_CELLS_Z)
			var zb := lerpf(_z0 + 0.05, _z1 - 0.05, float(j + 1) / ROOF_CELLS_Z)
			add_child(HelgaMeshShapes.rod(Vector3(x, _roof(x, za) - 0.09, za), Vector3(x, _roof(x, zb) - 0.09, zb), 0.025, line))

## Splits the removed skin down the bay centreline into two doors, each
## hinged along its outer edge, with hinge arms on the inner face.
func _build_doors() -> void:
	var mid := (_x0 + _x1) * 0.5
	var arm := HelgaMeshShapes.material(Color(0.55, 0.57, 0.6), 0.8, 0.35)
	var z_a := _z0 + 0.08
	var z_b := _z1 - 0.08
	for side in 2:
		var hinge_x := _x0 if side == 0 else _x1
		var inboard := 1.0 if side == 0 else -1.0
		var origin := Vector3(hinge_x, belly_height(hinge_x, z_a), z_a)
		var far := Vector3(hinge_x, belly_height(hinge_x, z_b), z_b)

		var door := Node3D.new()
		door.name = "DoorLeft" if side == 0 else "DoorRight"
		door.position = origin
		# Closed: where the livery is laid out (HelgaLivery).
		door.set_meta(HelgaLivery.REST_META, Transform3D(Basis(), origin))
		add_child(door)
		_doors.append(door)
		_door_axes.append((far - origin).normalized())
		_door_signs.append(-inboard)

		var tools := {}
		for i in _removed.size():
			var half := _clip(_removed[i], 0, mid, -inboard)
			if half.size() < 3:
				continue
			var mat = _removed_materials[i]
			if not tools.has(mat):
				var st := SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				tools[mat] = st
			for k in range(1, half.size() - 1):
				for v in [half[0], half[k], half[k + 1]]:
					tools[mat].set_normal(v.n)
					tools[mat].add_vertex(v.p - origin)
		for mat in tools:
			var mi := MeshInstance3D.new()
			mi.mesh = tools[mat].commit()
			mi.material_override = mat
			mi.add_to_group(HelgaLivery.SKIN_GROUP)
			door.add_child(mi)

		for fz in [0.25, 0.75]:
			var z := lerpf(_z0, _z1, fz)
			var knee_x := hinge_x + inboard * (_x1 - _x0) * 0.22
			var base := Vector3(hinge_x + inboard * 0.03, belly_height(hinge_x + inboard * 0.03, z) + 0.05, z)
			var knee := Vector3(knee_x, belly_height(knee_x, z) + 0.12, z)
			var tip := Vector3(knee_x + inboard * 0.14, belly_height(knee_x + inboard * 0.14, z) + 0.04, z)
			door.add_child(HelgaMeshShapes.rod(base - origin, knee - origin, 0.035, arm))
			door.add_child(HelgaMeshShapes.rod(knee - origin, tip - origin, 0.035, arm))
