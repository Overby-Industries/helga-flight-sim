extends SceneTree
## Balances the airframe with no aerodynamics and prints the center of mass
## and inertia to set on HelgaAircraft in godot/scenes/main.tscn.
##
## Every part is treated as a solid of the same density, and the center of
## mass is where their moments cancel: the model (body, wing closed at its
## open roots, elevator), the four nacelles with their inlet spikes and
## pylons, and the webs between them. The nacelles' placement comes from
## engine_nacelles.gd. Coordinates are the aircraft's, in meters, with
## aft = +Z. Landing gear is left out.
##
## Run from the repository root, after the GDExtension is built:
##   godot_console --headless --path godot --script "<repo>/tools/airframe_balance.gd"
## Add "-- tip=<station>" to try the inlet spikes somewhere else: the front
## of each nacelle moves with the tips and the aft end stays put.

const MODEL_OFFSET := Vector3(0.0, -1.15, 18.288) # model_offset in main.tscn
const NOSE_Z := -18.29
const TAIL_Z := 22.86
const MASS_KG := 44000.0 # HelgaAircraft mass in main.tscn

var parts: Array = [] # [name, volume, centroid, second moments about it]
var wing_tris: Array = [] # the wing's triangles, for the pylons to stand on

func _initialize() -> void:
	var model: Node = load("res://assets/models/helga.glb").instantiate()
	for node in model.find_children("*", "MeshInstance3D", true, false):
		solid_from_mesh(node as MeshInstance3D, model)
		if node.name.begins_with("MainWing"):
			collect_triangles(node as MeshInstance3D, model)
	model.free()
	nacelles()
	var total := 0.0
	var moment := Vector3.ZERO
	for p in parts:
		total += p[1]
		moment += p[2] * p[1]
		print("%-28s %7.1f m3   center z %6.2f  y %5.2f  x %5.2f" % [p[0], p[1], p[2].z, p[2].y, p[2].x])
	var center := moment / total
	var length := TAIL_Z - NOSE_Z
	print("TOTAL %.1f m3" % total)
	print("center of mass: x %.3f  y %.3f  z %.3f" % [center.x, center.y, center.z])
	print("%.1f m behind the nose of %.1f m: %.1f%% of the length; %.2f m aft of mid-length (z %.2f)" % [
			center.z - NOSE_Z, length, 100.0 * (center.z - NOSE_Z) / length,
			center.z - (NOSE_Z + TAIL_Z) * 0.5, (NOSE_Z + TAIL_Z) * 0.5])
	# Inertia, with the same even density scaled to the aircraft's mass.
	var second := Vector3.ZERO # integrals of x^2, y^2, z^2 about the center
	for p in parts:
		var d: Vector3 = p[2] - center
		second += p[3] + d * d * p[1]
	var inertia := MASS_KG / total * Vector3(second.y + second.z, second.x + second.z, second.x + second.y)
	print("inertia in kg m2 (pitch x, yaw y, roll z): %.0f, %.0f, %.0f" % [inertia.x, inertia.y, inertia.z])
	quit()

func to_aircraft(node: Node3D, root: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != root:
		t = (n as Node3D).transform * t
		n = n.get_parent()
	if root is Node3D:
		t = (root as Node3D).transform * t
	return Transform3D(Basis.IDENTITY, MODEL_OFFSET) * t

func collect_triangles(mi: MeshInstance3D, root: Node) -> void:
	var t := to_aircraft(mi, root)
	for s in mi.mesh.get_surface_count():
		var arrays := mi.mesh.surface_get_arrays(s)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices = arrays[Mesh.ARRAY_INDEX]
		var order: PackedInt32Array = indices if indices != null and indices.size() > 0 else PackedInt32Array(range(vertices.size()))
		for i in range(0, order.size(), 3):
			wing_tris.append([t * vertices[order[i]], t * vertices[order[i + 1]], t * vertices[order[i + 2]]])

## Volume and centroid of one model part, after closing any openings with a
## fan across each boundary loop. Separate pieces are measured one by one, so
## a mirrored piece with reversed winding can't cancel its twin.
func solid_from_mesh(mi: MeshInstance3D, root: Node) -> void:
	var t := to_aircraft(mi, root)
	var points: Array[Vector3] = []
	var key_of := {}
	var tris: Array = []
	for s in mi.mesh.get_surface_count():
		var arrays := mi.mesh.surface_get_arrays(s)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices = arrays[Mesh.ARRAY_INDEX]
		var order: PackedInt32Array = indices if indices != null and indices.size() > 0 else PackedInt32Array(range(vertices.size()))
		for i in range(0, order.size(), 3):
			var tri: Array[int] = []
			for k in 3:
				var p: Vector3 = t * vertices[order[i + k]]
				var key := Vector3i(roundi(p.x * 500.0), roundi(p.y * 500.0), roundi(p.z * 500.0))
				if not key_of.has(key):
					key_of[key] = points.size()
					points.append(p)
				tri.append(key_of[key])
			if tri[0] != tri[1] and tri[1] != tri[2] and tri[2] != tri[0]:
				tris.append(tri)

	# Group the triangles into connected pieces.
	var parent: Array = range(points.size())
	var find := func(a: int) -> int:
		while parent[a] != a:
			parent[a] = parent[parent[a]]
			a = parent[a]
		return a
	for tri in tris:
		parent[find.call(tri[1])] = find.call(tri[0])
		parent[find.call(tri[2])] = find.call(tri[0])
	var pieces := {}
	for tri in tris:
		pieces.get_or_add(find.call(tri[0]), []).append(tri)

	var number := 0
	for piece in pieces.values():
		# Edges with no partner running the other way border an opening.
		var directed := {}
		for tri in piece:
			for e in 3:
				var edge := Vector2i(tri[e], tri[(e + 1) % 3])
				directed[edge] = directed.get(edge, 0) + 1
		var next := {}
		for edge in directed:
			if not directed.has(Vector2i(edge.y, edge.x)):
				next.get_or_add(edge.x, []).append(edge.y)
		var faces: Array = []
		var opened := 0
		while not next.is_empty():
			var start: int = next.keys()[0]
			var at := start
			var loop: Array[int] = []
			while next.has(at):
				var to: int = next[at].pop_back()
				if next[at].is_empty():
					next.erase(at)
				loop.append(at)
				at = to
				if at == start:
					break
			var middle := Vector3.ZERO
			for i in loop:
				middle += points[i] / loop.size()
			for i in loop.size():
				faces.append([points[loop[(i + 1) % loop.size()]], points[loop[i]], middle])
			opened += loop.size()
		for tri in piece:
			faces.append([points[tri[0]], points[tri[1]], points[tri[2]]])
		var origin: Vector3 = faces[0][0]
		var volume := 0.0
		var moment := Vector3.ZERO
		var squares := Vector3.ZERO
		for face in faces:
			var a: Vector3 = face[0] - origin
			var b: Vector3 = face[1] - origin
			var c: Vector3 = face[2] - origin
			var tetra: float = a.dot(b.cross(c)) / 6.0
			volume += tetra
			moment += (a + b + c) / 4.0 * tetra
			var sum := a + b + c
			squares += (a * a + b * b + c * c + sum * sum) * tetra / 20.0
		if absf(volume) < 0.05:
			continue
		number += 1
		var note := " (closed %d edges)" % opened if opened > 0 else ""
		var middle_ := moment / volume
		var about_center := (squares - middle_ * middle_ * volume) * signf(volume)
		parts.append(["%s %d%s" % [mi.name, number, note], absf(volume), origin + middle_, about_center])

## A solid of revolution given as (station z, radius) points: its volume,
## axial centroid, and the integrals of x^2 (also y^2) and of z^2 about that
## centroid.
func revolution(profile: PackedVector2Array) -> Array:
	var volume := 0.0
	var moment := 0.0
	var radial := 0.0
	var axial := 0.0
	for i in profile.size() - 1:
		var a := profile[i]
		var b := profile[i + 1]
		var h := b.x - a.x
		if h <= 0.0:
			continue
		for k in 200:
			var f := (k + 0.5) / 200.0
			var z := a.x + h * f
			var r := lerpf(a.y, b.y, f)
			var dz := h / 200.0
			var v := PI * r * r * dz
			volume += v
			moment += v * z
			radial += PI * r * r * r * r / 4.0 * dz
			axial += v * z * z
	var center := moment / volume
	return [volume, center, radial, axial - volume * center * center]

func box(name: String, size: Vector3, center: Vector3) -> void:
	var volume := size.x * size.y * size.z
	parts.append([name, volume, center, tilted(size * size * volume / 12.0)])

## Second moments taken along a nacelle's own axes, turned into the
## aircraft's: the nacelles are tilted nose-up about x.
func tilted(moments: Vector3) -> Vector3:
	var a := deg_to_rad(HelgaEngineNacelles.TILT_DEG)
	var c2 := cos(a) * cos(a)
	var s2 := sin(a) * sin(a)
	return Vector3(moments.x, c2 * moments.y + s2 * moments.z, s2 * moments.y + c2 * moments.z)

func nacelles() -> void:
	var lip: float = HelgaEngineNacelles.LIP_Z
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("tip="):
			lip = float(argument.substr(4)) + 2.55
	var shift: float = lip - HelgaEngineNacelles.LIP_Z
	var outline := PackedVector2Array([Vector2(lip, 0.9)])
	for point in HelgaEngineNacelles.cowl_profile():
		# The front taper moves with the lip; the aft end stays put.
		outline.append(Vector2(point.x + shift if point.x < 17.0 else point.x, point.y))
	outline.append_array(HelgaEngineNacelles.aft_profile().slice(1))
	var nacelle := revolution(outline)
	var tip := lip - 2.55
	var spike := revolution(PackedVector2Array([Vector2(tip, 0.0), Vector2(tip + 1.5, 0.34), Vector2(lip, 0.57)]))
	for x in HelgaEngineNacelles.UNIT_X:
		parts.append(["nacelle x %+.2f" % x, nacelle[0], HelgaEngineNacelles.axis_point(x, nacelle[1]), tilted(Vector3(nacelle[2], nacelle[2], nacelle[3]))])
		parts.append(["inlet spike x %+.2f" % x, spike[0], HelgaEngineNacelles.axis_point(x, spike[1]), tilted(Vector3(spike[2], spike[2], spike[3]))])
		pylon(x)
	var web: Vector2 = HelgaEngineNacelles.pair_web_span()
	web.x += shift
	var inner: float = HelgaEngineNacelles.UNIT_X[2]
	var outer: float = HelgaEngineNacelles.UNIT_X[3]
	for side in [-1.0, 1.0]:
		box("pair web %+d" % side, Vector3(outer - inner - 1.5, 0.5, web.y - web.x),
				HelgaEngineNacelles.axis_point(side * (inner + outer) * 0.5, (web.x + web.y) * 0.5))

## A pylon, from the wing's top skin to the nacelle's underside, summed as
## thin slices across its chord: each slice is the four-sided patch between
## two neighbouring rib lines in side view, as thick as the pylon there.
func pylon(x: float) -> void:
	var slices := 80
	var ribs: Array = [] # [foot (z, y), head (z, y)] per rib line
	for i in slices + 1:
		var u := float(i) / slices
		var z_wing: float = lerpf(HelgaEngineNacelles.PYLON_WING.x, HelgaEngineNacelles.PYLON_WING.y, u)
		var z_nacelle: float = lerpf(HelgaEngineNacelles.PYLON_NACELLE.x, HelgaEngineNacelles.PYLON_NACELLE.y, u)
		var wing = HelgaEngineNacelles.wing_top(wing_tris, x, z_wing)
		if wing == null:
			push_error("no wing under the pylon at x %.2f, z %.2f" % [x, z_wing])
			return
		ribs.append([Vector2(z_wing, wing), Vector2(z_nacelle, HelgaEngineNacelles.underside_y(z_nacelle))])
	var volume := 0.0
	var moment := Vector3.ZERO
	var height := 0.0
	for i in slices:
		var corners := PackedVector2Array([ribs[i][0], ribs[i + 1][0], ribs[i + 1][1], ribs[i][1]])
		var area := 0.0
		var middle := Vector2.ZERO
		for k in 4:
			var p := corners[k]
			var q := corners[(k + 1) % 4]
			area += p.cross(q) * 0.5
			middle += (p + q) * p.cross(q) / 6.0
		middle /= area
		var thick: float = 2.0 * HelgaEngineNacelles.pylon_half_thickness((i + 0.5) / slices)
		var v := absf(area) * thick
		volume += v
		moment += Vector3(x, middle.y, middle.x) * v
		height += (ribs[i][1].y - ribs[i][0].y) / slices
	var center := moment / volume
	var chord: float = HelgaEngineNacelles.PYLON_NACELLE.y - HelgaEngineNacelles.PYLON_NACELLE.x
	var thickness: float = HelgaEngineNacelles.PYLON_THICKNESS * 0.6
	parts.append(["pylon x %+.2f" % x, volume, center, Vector3(thickness * thickness, height * height, chord * chord) * volume / 12.0])
