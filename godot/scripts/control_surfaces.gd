class_name HelgaControlSurfaces
extends Node3D
## The moving surfaces of the wing and the center tail, after the pilot's
## control-surface sketch. At load each one is cut out of the airframe model
## and hung on its hinge, so it sits flush when stowed; the imported .glb is
## never changed on disk. They follow what the flight model is doing:
##  * clamshell flaperons, the trailing edge outboard of the nacelles: roll,
##    the wing's share of pitch and some flap droop; for yaw, the pair on
##    that side splits open as a drag rudder;
##  * plain flaps, the trailing edge under the nacelles: the flap lever;
##  * leading-edge slats along the outer wing: the flap lever;
##  * spoilers, panels on top of the wing just ahead of the flaperons: the
##    ground spoilers (see aircraft_control.gd);
##  * the center tail: the pitch elevator.
##
## Coordinates are the aircraft's own (aft = +Z). This node must sit at an
## identity transform under the aircraft, after the nodes that cut wheel
## wells and windscreens into the model.

@export var airframe_path: NodePath
@export var aerodynamics_path: NodePath

enum Kind { FLAPERON, PLAIN_FLAP, SLAT, SPOILER, TAIL }

const FLAPERON_DROOP_DEG := 20.0 ## at full flap
const FLAPERON_ROLL_DEG := 25.0  ## at full roll
const FLAPERON_PITCH_DEG := 10.0 ## at full pitch, the wing's share
const CLAMSHELL_OPEN_DEG := 35.0 ## each half, at full rudder
const PLAIN_FLAP_DEG := 35.0     ## at full flap
const SLAT_DROOP_DEG := 18.0     ## at full flap, with...
const SLAT_TRAVEL := Vector3(0.0, -0.18, -0.35) ## ...this move down and forward
const SPOILER_DEG := 55.0

## Actuator speeds in degrees per second (slats: share of travel per second).
const RATES := {Kind.FLAPERON: 90.0, Kind.PLAIN_FLAP: 12.0, Kind.SLAT: 0.35, Kind.SPOILER: 120.0, Kind.TAIL: 90.0}

## One moving surface. A flaperon is two leaves, upper and lower, that move
## together and split apart to open the clamshell; the others have one.
class Surface:
	var name: String
	var kind: Kind
	var side: int ## -1 left, +1 right, 0 center
	var outline: PackedVector2Array ## footprint in (x, z)
	var hinge: PackedVector2Array ## two points in (x, z)
	var pivot: Vector3
	var axis: Vector3
	var turn: float = 1.0 ## sign that makes a positive angle go the right way
	var leaves: Array[Node3D] = []
	var angle: PackedFloat32Array ## degrees per leaf (slats: 0..1 travel)

var surfaces: Array[Surface] = []

var _aerodynamics: Node
var _wing_left: Node
var _wing_right: Node
var _tail: Node

## Right wing: z of the flaperon hinge line at spanwise x.
static func flaperon_hinge_z(x: float) -> float:
	return 18.10 - (x - 7.7) * 0.0379

## Right wing: z of the leading edge outboard of its kink (x 7.62).
static func leading_edge_z(x: float) -> float:
	return 9.45 + (x - 7.62)

func _ready() -> void:
	_aerodynamics = get_node_or_null(aerodynamics_path)
	if _aerodynamics != null:
		_wing_left = _aerodynamics.get_node_or_null("WingLeft")
		_wing_right = _aerodynamics.get_node_or_null("WingRight")
		_tail = _aerodynamics.get_node_or_null("BirdTailElevator")
	var airframe := get_node_or_null(airframe_path) as Node3D
	var aircraft := get_parent() as Node3D
	if airframe == null or aircraft == null:
		return
	_define_surfaces()
	var meshes: Array[MeshInstance3D] = []
	_collect_meshes(airframe, meshes)
	var to_aircraft := aircraft.global_transform.affine_inverse()
	for mi in meshes:
		var wanted: Array[Surface] = []
		for surface in surfaces:
			var on_tail := surface.kind == Kind.TAIL
			if (on_tail and mi.name.begins_with("Elevator")) or (not on_tail and mi.name.begins_with("MainWing")):
				wanted.append(surface)
		if not wanted.is_empty():
			_cut(mi, to_aircraft * mi.global_transform, wanted)
	_apply_all()

func _define_surfaces() -> void:
	for side in [-1, 1]:
		var tag := "Left" if side < 0 else "Right"
		var h := flaperon_hinge_z
		var le := leading_edge_z
		# Neighboring surfaces meet edge to edge, so no sliver of wing is
		# left standing between them when they move. The plain flap starts
		# just inside the wing root (x 3.05).
		_add("PlainFlap" + tag, Kind.PLAIN_FLAP, side,
				[Vector2(3.0, 18.35), Vector2(7.65, 18.35), Vector2(7.65, 21.0), Vector2(3.0, 21.0)],
				[Vector2(3.0, 18.35), Vector2(7.65, 18.35)])
		for panel in [["FlaperonInner", 7.65, 11.0], ["FlaperonOuter", 11.0, 14.3]]:
			var a: float = panel[1]
			var b: float = panel[2]
			_add(panel[0] + tag, Kind.FLAPERON, side,
					[Vector2(a, h.call(a)), Vector2(b, h.call(b)), Vector2(b, 21.0), Vector2(a, 21.0)],
					[Vector2(a, h.call(a)), Vector2(b, h.call(b))])
		# Spoiler: [name, x from, x to, chord at each end], ending 0.15 m
		# ahead of the flaperon hinge.
		for panel in [["SpoilerInner", 8.0, 10.85, 0.8, 0.7], ["SpoilerOuter", 11.15, 13.4, 0.6, 0.5]]:
			var a: float = panel[1]
			var b: float = panel[2]
			var front_a := Vector2(a, h.call(a) - 0.15 - panel[3])
			var front_b := Vector2(b, h.call(b) - 0.15 - panel[4])
			_add(panel[0] + tag, Kind.SPOILER, side,
					[front_a, front_b, Vector2(b, h.call(b) - 0.15), Vector2(a, h.call(a) - 0.15)],
					[front_a, front_b])
		_add("Slat" + tag, Kind.SLAT, side,
				[Vector2(7.9, le.call(7.9) - 0.4), Vector2(14.5, le.call(14.5) - 0.4),
					Vector2(14.5, le.call(14.5) + 0.45), Vector2(7.9, le.call(7.9) + 0.7)],
				[Vector2(7.9, le.call(7.9) + 0.7), Vector2(14.5, le.call(14.5) + 0.45)])
	_add("CenterTail", Kind.TAIL, 0,
			[Vector2(-3.2, 18.6), Vector2(3.2, 18.6), Vector2(3.2, 23.2), Vector2(-3.2, 23.2)],
			[Vector2(-3.0, 18.6), Vector2(3.0, 18.6)])

## Right-side outlines are given; the left side is their mirror image.
func _add(surface_name: String, kind: Kind, side: int, outline: Array, hinge: Array) -> void:
	var surface := Surface.new()
	surface.name = surface_name
	surface.kind = kind
	surface.side = side
	var mirror := -1.0 if side < 0 else 1.0
	for p in outline:
		surface.outline.append(Vector2(p.x * mirror, p.y))
	for p in hinge:
		surface.hinge.append(Vector2(p.x * mirror, p.y))
	surface.angle = PackedFloat32Array([0.0, 0.0] if kind == Kind.FLAPERON else [0.0])
	surfaces.append(surface)

func _collect_meshes(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D and node.mesh != null and node.is_visible_in_tree():
		out.append(node)
	for child in node.get_children():
		_collect_meshes(child, out)

## Cuts the wanted surfaces out of one mesh and builds their moving parts.
func _cut(mi: MeshInstance3D, xform: Transform3D, wanted: Array[Surface]) -> void:
	var source := mi.mesh
	var skin: Array = [] # every triangle, in aircraft space, before cutting
	var kept := ArrayMesh.new()
	var pieces := {} # Surface -> Array of [polygon, material]
	for surface in wanted:
		pieces[surface] = []
	for s in source.get_surface_count():
		var arrays := source.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var indices = arrays[Mesh.ARRAY_INDEX]
		if indices == null or indices.is_empty():
			indices = PackedInt32Array(range(verts.size()))
		var material: Material = mi.get_active_material(s)
		var tool := SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		var kept_count := 0
		for t in range(0, indices.size(), 3):
			var poly: Array = []
			for k in 3:
				var i: int = indices[t + k]
				poly.append({"l": verts[i], "p": xform * verts[i], "n": normals[i]})
			skin.append([poly[0].p, poly[1].p, poly[2].p])
			var remaining: Array = [poly]
			for surface in wanted:
				var next: Array = []
				for q in remaining:
					if not _overlaps(q, surface.outline):
						next.append(q)
						continue
					var inside: Array = q
					var orientation := _orientation(surface.outline)
					for e in surface.outline.size():
						var a := surface.outline[e]
						var b := surface.outline[(e + 1) % surface.outline.size()]
						var outside := _clip(inside, a, b, -orientation)
						if outside.size() >= 3:
							next.append(outside)
						inside = _clip(inside, a, b, orientation)
						if inside.size() < 3:
							break
					if inside.size() < 3:
						continue
					var world: Array = []
					var up := 0.0
					for v in inside:
						var n: Vector3 = (xform.basis * v.n).normalized()
						up += n.y
						world.append({"p": v.p, "n": n})
					# Spoilers take only the top skin.
					if surface.kind == Kind.SPOILER and up <= 0.0:
						next.append(inside)
					else:
						pieces[surface].append([world, material])
				remaining = next
			for q in remaining:
				for i in range(1, q.size() - 1):
					for v in [q[0], q[i], q[i + 1]]:
						tool.set_normal(v.n)
						tool.add_vertex(v.l)
					kept_count += 1
		if kept_count > 0:
			tool.commit(kept)
			kept.surface_set_material(kept.get_surface_count() - 1, material)
	mi.mesh = kept
	for surface in wanted:
		if pieces[surface].is_empty():
			push_warning("HelgaControlSurfaces: nothing to cut for %s" % surface.name)
			continue
		_build_surface(surface, pieces[surface], skin)

func _orientation(outline: PackedVector2Array) -> float:
	var area := 0.0
	for i in outline.size():
		area += outline[i].cross(outline[(i + 1) % outline.size()])
	return signf(area)

func _overlaps(poly: Array, outline: PackedVector2Array) -> bool:
	var lo := Vector2(INF, INF)
	var hi := -lo
	for p in outline:
		lo = lo.min(p)
		hi = hi.max(p)
	var plo := Vector2(INF, INF)
	var phi := -plo
	for v in poly:
		var q := Vector2(v.p.x, v.p.z)
		plo = plo.min(q)
		phi = phi.max(q)
	return phi.x > lo.x and plo.x < hi.x and phi.y > lo.y and plo.y < hi.y

## Sutherland-Hodgman against the line a-b in (x, z), keeping the side where
## sign_ * cross(b - a, p - a) >= 0.
func _clip(poly: Array, a: Vector2, b: Vector2, sign_: float) -> Array:
	var out: Array = []
	var direction := b - a
	for i in poly.size():
		var p: Dictionary = poly[i]
		var q: Dictionary = poly[(i + 1) % poly.size()]
		var dp: float = direction.cross(Vector2(p.p.x, p.p.z) - a) * sign_
		var dq: float = direction.cross(Vector2(q.p.x, q.p.z) - a) * sign_
		if dp >= 0.0:
			out.append(p)
		if (dp >= 0.0) != (dq >= 0.0):
			var f := dp / (dp - dq)
			var v := {"p": p.p.lerp(q.p, f), "n": p.n.lerp(q.n, f).normalized()}
			if p.has("l"):
				v["l"] = p.l.lerp(q.l, f)
			out.append(v)
	return out

## Lowest (x) and highest (y) skin at (x, z); x > y if there is none.
func _skin_span(skin: Array, x: float, z: float) -> Vector2:
	var span := Vector2(INF, -INF)
	for tri in skin:
		var a: Vector3 = tri[0]
		var b: Vector3 = tri[1]
		var c: Vector3 = tri[2]
		var det := (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
		if absf(det) < 1e-9:
			continue
		var u := ((b.z - c.z) * (x - c.x) + (c.x - b.x) * (z - c.z)) / det
		var v := ((c.z - a.z) * (x - c.x) + (a.x - c.x) * (z - c.z)) / det
		if u >= -0.001 and v >= -0.001 and u + v <= 1.001:
			var y := u * a.y + v * b.y + (1.0 - u - v) * c.y
			span = Vector2(minf(span.x, y), maxf(span.y, y))
	return span

func _build_surface(surface: Surface, pieces: Array, skin: Array) -> void:
	var center := Vector2.ZERO
	for p in surface.outline:
		center += p / surface.outline.size()
	# Hinge line: mid-thickness (spoilers hinge on the top skin), sampled just
	# inside the surface.
	var ends: Array[Vector3] = []
	for p in surface.hinge:
		var inside := p.move_toward(center, 0.06)
		var span := _skin_span(skin, inside.x, inside.y)
		var y := 0.0
		if span.x <= span.y:
			y = span.y if surface.kind == Kind.SPOILER else (span.x + span.y) * 0.5
		ends.append(Vector3(p.x, y, p.y))
	surface.pivot = (ends[0] + ends[1]) * 0.5
	surface.axis = (ends[1] - ends[0]).normalized()
	if surface.axis.x < 0.0:
		surface.axis = -surface.axis
	# Find which way round is "positive": trailing edge down for flaps,
	# flaperons and the tail, rear edge up for spoilers, nose down for slats.
	var probe := Vector3(0.0, 0.0, -1.0 if surface.kind == Kind.SLAT else 1.0)
	var rises := (Basis(surface.axis, 0.1) * probe).y > 0.0
	var wants_up := surface.kind == Kind.SPOILER
	surface.turn = 1.0 if rises == wants_up else -1.0

	var leaf_count := 2 if surface.kind == Kind.FLAPERON else 1
	var tools: Array[Dictionary] = []
	for i in leaf_count:
		var leaf := Node3D.new()
		leaf.name = surface.name if leaf_count == 1 else surface.name + ("Upper" if i == 0 else "Lower")
		# Stowed: where the livery is laid out (HelgaLivery).
		leaf.set_meta(HelgaLivery.REST_META, Transform3D(Basis(), surface.pivot))
		add_child(leaf)
		surface.leaves.append(leaf)
		tools.append({})
	var floor_tool := SurfaceTool.new()
	floor_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for piece in pieces:
		var poly: Array = piece[0]
		var material: Material = piece[1]
		var up := 0.0
		for v in poly:
			up += v.n.y
		var leaf := 0 if leaf_count == 1 or up >= 0.0 else 1
		if not tools[leaf].has(material):
			var tool := SurfaceTool.new()
			tool.begin(Mesh.PRIMITIVE_TRIANGLES)
			tools[leaf][material] = tool
		for i in range(1, poly.size() - 1):
			for v in [poly[0], poly[i], poly[i + 1]]:
				tools[leaf][material].set_normal(v.n)
				tools[leaf][material].add_vertex(v.p - surface.pivot)
			if surface.kind == Kind.SPOILER:
				for v in [poly[0], poly[i], poly[i + 1]]:
					floor_tool.set_normal(Vector3.UP)
					floor_tool.add_vertex(v.p + Vector3(0.0, -0.04, 0.0))
	for i in leaf_count:
		for material in tools[i]:
			var part := MeshInstance3D.new()
			part.mesh = tools[i][material].commit()
			part.material_override = _two_sided(material)
			part.add_to_group(HelgaLivery.SKIN_GROUP)
			surface.leaves[i].add_child(part)

	var inner := HelgaMeshShapes.material(Color(0.24, 0.26, 0.32), 0.4, 0.6)
	inner.cull_mode = BaseMaterial3D.CULL_DISABLED
	if surface.kind == Kind.SPOILER:
		# The shallow bay under a raised spoiler.
		var bay := MeshInstance3D.new()
		bay.mesh = floor_tool.commit()
		bay.material_override = inner
		add_child(bay)
		return
	_build_walls(surface, skin, inner)

## Closes the cut faces, on the wing and on the moving part, so a deflected
## surface doesn't open a view into the hollow wing. On a clamshell each half
## carries its own half of the wall.
func _build_walls(surface: Surface, skin: Array, material: Material) -> void:
	var center := Vector2.ZERO
	for p in surface.outline:
		center += p / surface.outline.size()
	var fixed := SurfaceTool.new()
	fixed.begin(Mesh.PRIMITIVE_TRIANGLES)
	var moving: Array[SurfaceTool] = []
	for i in surface.leaves.size():
		var tool := SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		moving.append(tool)
	var quads := 0
	var fixed_quads := 0
	for e in surface.outline.size():
		var a := surface.outline[e]
		var b := surface.outline[(e + 1) % surface.outline.size()]
		var outward := (b - a).orthogonal().normalized()
		if outward.dot((a + b) * 0.5 - center) < 0.0:
			outward = -outward
		var steps := maxi(ceili(a.distance_to(b) / 0.25), 1)
		var last := []
		var last_beside := false
		for k in steps + 1:
			var on_edge := a.lerp(b, float(k) / steps)
			var p := on_edge.move_toward(center, 0.01)
			var span := _skin_span(skin, p.x, p.y)
			var now := [] if span.x > span.y else [Vector3(p.x, span.x, p.y), Vector3(p.x, span.y, p.y)]
			var beside := _wing_left_at(on_edge + outward * 0.03, surface)
			if not now.is_empty() and not last.is_empty():
				quads += 1
				# The wing keeps a wall only where some wing is left beside
				# the cut, not where the next surface takes over.
				if beside and last_beside:
					fixed_quads += 1
					_quad(fixed, last[0], last[1], now[1], now[0], Vector3.ZERO)
				if surface.leaves.size() == 1:
					_quad(moving[0], last[0], last[1], now[1], now[0], surface.pivot)
				else:
					var mid_last: Vector3 = (last[0] + last[1]) * 0.5
					var mid_now: Vector3 = (now[0] + now[1]) * 0.5
					_quad(moving[0], mid_last, last[1], now[1], mid_now, surface.pivot)
					_quad(moving[1], last[0], mid_last, mid_now, now[0], surface.pivot)
			last = now
			last_beside = beside
	if quads == 0:
		return
	if fixed_quads > 0:
		var wall := MeshInstance3D.new()
		wall.mesh = fixed.commit()
		wall.material_override = material
		add_child(wall)
	for i in surface.leaves.size():
		var part := MeshInstance3D.new()
		part.mesh = moving[i].commit()
		part.material_override = material
		surface.leaves[i].add_child(part)

## Whether the wing keeps its skin at a point next to a surface's cut.
func _wing_left_at(point: Vector2, surface: Surface) -> bool:
	for other in surfaces:
		if other != surface and other.kind != Kind.SPOILER and other.kind != Kind.TAIL \
				and Geometry2D.is_point_in_polygon(point, other.outline):
			return false
	return true

func _quad(tool: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, origin: Vector3) -> void:
	var normal := (b - a).cross(d - a).normalized()
	for v in [a, b, c, a, c, d]:
		tool.set_normal(normal)
		tool.add_vertex(v - origin)

func _two_sided(material: Material) -> Material:
	var copy := material.duplicate() as BaseMaterial3D
	if copy == null:
		return material
	copy.cull_mode = BaseMaterial3D.CULL_DISABLED
	return copy

## Where each surface should be: per leaf, in degrees (slats: 0..1).
## Positive is trailing edge down (spoilers: raised; slats: extended).
func targets(surface: Surface) -> PackedFloat32Array:
	if _aerodynamics == null:
		return surface.angle
	match surface.kind:
		Kind.FLAPERON:
			var wing := _wing_left if surface.side < 0 else _wing_right
			# Drawn travel; the flight model's gains set how strong it is.
			var down: float = _aerodynamics.aileron * signf(wing.aileron_gain) * FLAPERON_ROLL_DEG \
					+ _aerodynamics.elevator * signf(wing.elevator_gain) * FLAPERON_PITCH_DEG \
					+ _aerodynamics.flaps * FLAPERON_DROOP_DEG
			# The clamshell opens only on the side the rudder drags.
			var split: float = maxf(0.0, _aerodynamics.rudder * wing.yaw_drag_gain) * CLAMSHELL_OPEN_DEG
			return PackedFloat32Array([down - split, down + split])
		Kind.PLAIN_FLAP:
			return PackedFloat32Array([_aerodynamics.flaps * PLAIN_FLAP_DEG])
		Kind.SLAT:
			return PackedFloat32Array([_aerodynamics.flaps])
		Kind.SPOILER:
			return PackedFloat32Array([_aerodynamics.spoilers * SPOILER_DEG])
		_:
			return PackedFloat32Array([rad_to_deg(_aerodynamics.elevator * _tail.elevator_gain * _tail.control_effectiveness)])

func _process(delta: float) -> void:
	for surface in surfaces:
		var wanted := targets(surface)
		var step: float = RATES[surface.kind] * delta
		for i in surface.angle.size():
			surface.angle[i] = move_toward(surface.angle[i], wanted[i], step)
		_apply(surface)

## Moves every surface straight to where the controls put it (for tests and
## screenshots).
func snap() -> void:
	for surface in surfaces:
		surface.angle = targets(surface)
	_apply_all()

func find_surface(surface_name: String) -> Surface:
	for surface in surfaces:
		if surface.name == surface_name:
			return surface
	return null

func _apply_all() -> void:
	for surface in surfaces:
		_apply(surface)

func _apply(surface: Surface) -> void:
	for i in surface.leaves.size():
		var degrees := surface.angle[i]
		var offset := Vector3.ZERO
		if surface.kind == Kind.SLAT:
			offset = SLAT_TRAVEL * degrees
			degrees *= SLAT_DROOP_DEG
		surface.leaves[i].transform = Transform3D(Basis(surface.axis, deg_to_rad(degrees) * surface.turn), surface.pivot + offset)
