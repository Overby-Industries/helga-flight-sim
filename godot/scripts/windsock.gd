class_name HelgaWindsock
extends Node3D
## An orange and white windsock on a mast beside the runway. The sim has no
## wind (the tower calls it calm), so the sock hangs from its ring and only
## stirs a little. Looks only: no collision. Must be a child of a node the
## floating origin moves (Ground).

const MAST_M := 7.0
const SEGMENT_M := 0.9
## Radius at the mouth, then at the end of each segment.
const RADII: Array[float] = [0.55, 0.49, 0.43, 0.37, 0.31, 0.25]
## How far below level each segment hangs, in degrees.
const DROOP_DEG: Array[float] = [35.0, 52.0, 66.0, 76.0, 82.0]
const ORANGE := Color(1.0, 0.42, 0.05)
const WHITE := Color(0.95, 0.95, 0.92)
const STEEL := Color(0.75, 0.76, 0.78)

var _head: Node3D
var _joints: Array[Node3D] = []
var _time := 0.0

func _ready() -> void:
	_cylinder(self, Vector3(0.0, MAST_M / 2.0, 0.0), 0.09, 0.12, MAST_M, STEEL)
	_head = Node3D.new()
	_head.position.y = MAST_M
	add_child(_head)
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = RADII[0] - 0.03
	torus.outer_radius = RADII[0] + 0.03
	ring.mesh = torus
	ring.rotation.z = PI / 2.0
	ring.material_override = _material(STEEL)
	_head.add_child(ring)
	var parent := _head
	for i in DROOP_DEG.size():
		var joint := Node3D.new()
		joint.position.x = SEGMENT_M if i > 0 else 0.0
		parent.add_child(joint)
		_joints.append(joint)
		var color := ORANGE if i % 2 == 0 else WHITE
		# The cylinder's axis is turned to run along the sock (+X).
		var segment := _cylinder(joint, Vector3(SEGMENT_M / 2.0, 0.0, 0.0), RADII[i + 1], RADII[i], SEGMENT_M, color, false)
		segment.rotation.z = -PI / 2.0
		parent = joint
	_pose()

func _process(delta: float) -> void:
	_time += delta
	_pose()

func _pose() -> void:
	_head.rotation.y = 0.2 * sin(_time * 0.37)
	var previous := 0.0
	for i in _joints.size():
		var droop: float = DROOP_DEG[i] + 3.0 * sin(_time * 1.3 + i * 0.8)
		_joints[i].rotation.z = -deg_to_rad(droop - previous)
		previous = droop

func _cylinder(parent: Node3D, at: Vector3, top: float, bottom: float, length: float, color: Color, capped := true) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = top
	mesh.bottom_radius = bottom
	mesh.height = length
	mesh.radial_segments = 16
	mesh.rings = 1
	mesh.cap_top = capped
	mesh.cap_bottom = capped
	part.mesh = mesh
	part.position = at
	part.material_override = _material(color)
	parent.add_child(part)
	return part

func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.9
	material.cull_mode = BaseMaterial3D.CULL_DISABLED # the open sock shows inside
	return material
