class_name HelgaOrbitCamera
extends Camera3D
## Free-look camera for inspecting the aircraft from any angle, e.g.
## while parked in the editor/dev-testing before the world environment
## exists. Right-mouse-drag orbits, scroll wheel zooms. Deliberately
## uses no keyboard input at all, so it never competes with
## aircraft_control.gd's WASD/arrow throttle+control bindings even when
## both are active in the same scene.
##
## The camera never clips into the aircraft or the ground. Every visible
## mesh on the target gets a query-only triangle collider; each frame a
## small sphere is swept inward along the view line, and the camera stops
## at the first surface it meets if the requested zoom would take it any
## closer.

## Physics layer reserved for the camera-only colliders. Nothing else
## collides with it.
const OBSTACLE_LAYER := 1 << 19
## Meshes in this group (exhaust plumes) don't block the camera.
const IGNORE_GROUP := "no_camera_collision"
## Longer than the distance from the target origin to any part of the
## aircraft. Sweeps start this far out.
const SWEEP_RANGE := 60.0

@export var target_path: NodePath
@export var distance: float = 40.0
@export var min_distance: float = 5.0
@export var max_distance: float = 300.0
@export var orbit_speed: float = 0.005
@export var zoom_step: float = 3.0
## Optional HelgaTerrain node. When set, the camera also stays above the
## terrain's height at its own position, not just above the flat y = 0 ground.
@export var terrain_path: NodePath
## Minimum height in metres the camera keeps above the ground. Low enough
## to get under the belly and look into the wheel wells while parked.
@export var ground_clearance: float = 0.5
## Closest the camera's centre may come to the aircraft's skin, metres.
@export var airframe_clearance: float = 0.6
## How fast the camera eases back in after being pushed out, per second.
@export var return_speed: float = 6.0

var target: Node3D
var terrain: Node
var yaw: float = 0.0
var pitch: float = -0.2
var _dragging: bool = false
var _probe := SphereShape3D.new()
var _colliders: Dictionary = {} ## MeshInstance3D -> CollisionShape3D
var _boom_length: float = 0.0

func _ready() -> void:
	target = get_node_or_null(target_path) as Node3D
	terrain = get_node_or_null(terrain_path)
	_probe.radius = airframe_clearance
	if target != null:
		# Deferred so parts built in other nodes' _ready() are included.
		_add_colliders.call_deferred(target)

func _add_colliders(node: Node) -> void:
	for child in node.get_children():
		_add_colliders(child)
	var mi := node as MeshInstance3D
	if mi == null or mi.mesh == null or mi.is_in_group(IGNORE_GROUP):
		return
	var shape := mi.mesh.create_trimesh_shape()
	if shape == null:
		return
	shape.backface_collision = true
	var area := Area3D.new()
	area.collision_layer = OBSTACLE_LAYER
	area.collision_mask = 0
	area.monitoring = false
	var collider := CollisionShape3D.new()
	collider.shape = shape
	area.add_child(collider)
	mi.add_child(area)
	_colliders[mi] = collider

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			_dragging = event.pressed
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			distance = maxf(min_distance, distance - zoom_step)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			distance = minf(max_distance, distance + zoom_step)
	elif event is InputEventMouseMotion and _dragging:
		yaw -= event.relative.x * orbit_speed
		pitch = clampf(pitch - event.relative.y * orbit_speed, -1.4, 1.4)

func _process(delta: float) -> void:
	if target == null:
		return
	# Hidden parts (stowed gear, the unused placeholder hull) don't block.
	for mi in _colliders:
		_colliders[mi].disabled = not mi.is_visible_in_tree()

	var pivot := target.global_position
	var direction := Vector3(
		cos(pitch) * sin(yaw),
		sin(pitch),
		cos(pitch) * cos(yaw)
	)
	# Push out immediately when something is in the way; ease back after.
	var needed := maxf(distance, _outermost_hit(pivot, direction))
	if needed >= _boom_length:
		_boom_length = needed
	else:
		_boom_length = lerpf(_boom_length, needed, 1.0 - exp(-return_speed * delta))

	var pos := pivot + direction * _boom_length
	var floor_y := _ground_height(pos.x, pos.z) + ground_clearance
	if pos.y < floor_y:
		pos.y = floor_y
		if not _is_clear(pos):
			# Raising it put it inside the aircraft: slide outward at
			# this height instead, which can't dip back into the ground.
			var axis := Vector3(pivot.x, floor_y, pivot.z)
			var outward := pos - axis
			if outward.length() < 0.01:
				outward = Vector3(sin(yaw), 0.0, cos(yaw))
			var reach := maxf(outward.length(), _outermost_hit(axis, outward.normalized()))
			pos = axis + outward.normalized() * reach
	global_position = pos
	look_at(pivot, Vector3.UP)

## Distance from `from` along `direction` at which a sphere coming in from
## far outside first touches the aircraft; 0 if it never does. The line is
## unobstructed from that distance outward.
func _outermost_hit(from: Vector3, direction: Vector3) -> float:
	var query := _make_query(from + direction * SWEEP_RANGE)
	query.motion = -direction * SWEEP_RANGE
	var result := get_world_3d().direct_space_state.cast_motion(query)
	if result.is_empty() or result[0] >= 1.0:
		return 0.0
	return SWEEP_RANGE * (1.0 - result[0])

## True when a point is neither touching the aircraft nor enclosed by it
## (enclosed means there is airframe both above and below).
func _is_clear(point: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	if not space.intersect_shape(_make_query(point), 1).is_empty():
		return false
	for up_or_down in [Vector3.UP, Vector3.DOWN]:
		var ray := PhysicsRayQueryParameters3D.create(point, point + up_or_down * SWEEP_RANGE, OBSTACLE_LAYER)
		ray.collide_with_areas = true
		ray.collide_with_bodies = false
		ray.hit_back_faces = true
		if space.intersect_ray(ray).is_empty():
			return true
	return false

func _make_query(at: Vector3) -> PhysicsShapeQueryParameters3D:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _probe
	query.transform = Transform3D(Basis.IDENTITY, at)
	query.collision_mask = OBSTACLE_LAYER
	query.collide_with_areas = true
	query.collide_with_bodies = false
	return query

## Ground level under (x, z): the flat ground plane at y = 0, or the terrain
## surface when it is higher.
func _ground_height(x: float, z: float) -> float:
	var h := 0.0
	if terrain != null and terrain.has_method("get_height_at"):
		h = maxf(h, float(terrain.call("get_height_at", x, z)))
	return h
