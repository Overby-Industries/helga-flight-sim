class_name HelgaFloatingOrigin
extends Node
## Keeps the aircraft near the scene origin horizontally, so a Mach 7
## flight stays smooth hundreds of kilometres downrange.
##
## Godot stores positions in 32-bit floats: 100 km out they are only good
## to 8 mm and 1,000 km out to 6 cm, which visibly shakes the cockpit and
## distorts the airframe. Once the aircraft is more than threshold_m from
## the origin on x or z, everything pinned to the world moves back
## together. Velocities and forces are unaffected.
##
## True world position = scene position + (offset_x, offset_z), kept in
## 64-bit floats. Anything that stores positions across frames (the flight
## recorder) must convert with to_world() / to_scene(). Altitude (y) is
## never shifted, so every system that reads y as altitude is unchanged.

@export var aircraft_path: NodePath
@export var terrain_path: NodePath
## Nodes fixed to a spot on the ground, which must move with the world.
@export var world_node_paths: Array[NodePath] = []
@export var threshold_m: float = 4000.0

## Shifts are whole terrain tiles, which 32-bit floats hold exactly.
const SNAP_M := 800.0
## The planet's ground and clouds repeat every circumference
## (godot/shaders/planet.gdshaderinc), so the offset the shaders get wraps
## there and stays small enough for 32-bit floats.
const PLANET_CIRCUMFERENCE_M := 40030173.6

var offset_x: float = 0.0
var offset_z: float = 0.0

var _aircraft: Node3D
var _terrain: Node
var _world_nodes: Array[Node3D] = []

func _ready() -> void:
	_aircraft = get_node_or_null(aircraft_path) as Node3D
	_terrain = get_node_or_null(terrain_path)
	for path in world_node_paths:
		var node := get_node_or_null(path) as Node3D
		if node != null:
			_world_nodes.append(node)
	_publish()

func _physics_process(_delta: float) -> void:
	if _aircraft == null:
		return
	var pos := _aircraft.global_position
	if absf(pos.x) > threshold_m or absf(pos.z) > threshold_m:
		shift(Vector3(-snappedf(pos.x, SNAP_M), 0.0, -snappedf(pos.z, SNAP_M)))

## Moves the whole world by `by` (horizontal only).
func shift(by: Vector3) -> void:
	_aircraft.global_position += by
	for node in _world_nodes:
		node.global_position += by
	if _terrain != null and _terrain.has_method("shift_origin"):
		_terrain.call("shift_origin", by)
	offset_x -= by.x
	offset_z -= by.z
	_publish()

## Tells the planet's shaders (the sky and the terrain) where the scene is
## on the planet's map.
func _publish() -> void:
	RenderingServer.global_shader_parameter_set("planet_world_offset",
			Vector2(fposmod(offset_x, PLANET_CIRCUMFERENCE_M), fposmod(offset_z, PLANET_CIRCUMFERENCE_M)))

func to_world(scene_position: Vector3) -> Vector3:
	return Vector3(scene_position.x + offset_x, scene_position.y, scene_position.z + offset_z)

func to_scene(world_position: Vector3) -> Vector3:
	return Vector3(world_position.x - offset_x, world_position.y, world_position.z - offset_z)
