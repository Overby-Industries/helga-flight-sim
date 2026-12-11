class_name HelgaControlTower
extends Node3D
## Overby Field's control tower, north of the apron's west end: a base
## building with the radar room, the shaft, and a glazed cab with the
## controllers at their positions (comms_controller.gd's STATIONS), facing
## the runway. A rotating beacon, an obstruction light and a radar antenna
## sit on top. Two cameras come with it, for the camera rig: TowerCamera on
## the south catwalk, tracking Helga as a controller's binoculars would, and
## CabCamera behind the controllers.
##
## Built in code at load, like the airfield. Looks only: nothing here
## collides. Must be a child of a node the floating origin moves (Ground),
## with local -X towards the runway (airport.gd: +X is north).

@export var target_path: NodePath

const CAB_FLOOR_M := 30.0
const CAB_RADIUS := 7.0
const CAB_HEIGHT := 3.6
const SIDES := 8
const BEACON_RPM := 12.0
const RADAR_RPM := 8.0

## Seat positions in the cab (x towards the back, z along the runway), and
## the shirt each wears.
const POSITIONS := [
	{"station": "TOWER", "at": Vector2(-3.8, -1.5), "shirt": Color(0.18, 0.28, 0.5)},
	{"station": "GROUND", "at": Vector2(-3.8, 1.5), "shirt": Color(0.45, 0.2, 0.2)},
	{"station": "DEPARTURE", "at": Vector2(-2.0, -4.2), "shirt": Color(0.2, 0.4, 0.28)},
	{"station": "APPROACH", "at": Vector2(-2.0, 4.2), "shirt": Color(0.42, 0.34, 0.18)},
]

var _beacon: Node3D
var _radar: Node3D
var _obstruction: MeshInstance3D
var _clock := 0.0

func _ready() -> void:
	var concrete := HelgaMeshShapes.material(Color(0.72, 0.71, 0.68), 0.0, 0.9)
	var dark := HelgaMeshShapes.material(Color(0.2, 0.22, 0.25), 0.4, 0.6)
	var metal := HelgaMeshShapes.material(Color(0.55, 0.57, 0.6), 0.7, 0.4)
	# Base building and shaft.
	_add(HelgaMeshShapes.box(Vector3(16.0, 5.0, 24.0), Vector3(4.0, 2.5, 0.0), concrete))
	for z in range(-9, 10, 3):
		_add(HelgaMeshShapes.box(Vector3(0.1, 1.4, 1.8), Vector3(-4.05, 2.6, z), dark))
	_prism(4.2, 3.6, 0.0, CAB_FLOOR_M - 1.5, concrete)
	for y in range(8, 27, 4):
		_add(HelgaMeshShapes.box(Vector3(0.1, 1.6, 0.7), Vector3(-3.95, y, 0.0), dark))
	# Cab floor, catwalk and rail.
	_prism(5.0, CAB_RADIUS + 1.6, CAB_FLOOR_M - 1.5, CAB_FLOOR_M, concrete)
	for i in SIDES:
		var a := _corner(i, CAB_RADIUS + 1.5, CAB_FLOOR_M + 1.0)
		var b := _corner(i + 1, CAB_RADIUS + 1.5, CAB_FLOOR_M + 1.0)
		_add(HelgaMeshShapes.rod(a, b, 0.05, metal))
		_add(HelgaMeshShapes.rod(a - Vector3(0.0, 1.0, 0.0), a, 0.05, metal))
	_glazing(dark)
	# Roof.
	var roof_y := CAB_FLOOR_M + CAB_HEIGHT
	_prism(CAB_RADIUS + 1.8, CAB_RADIUS + 1.2, roof_y, roof_y + 0.8, dark)
	_roof_fittings(roof_y + 0.8, metal)
	for p in POSITIONS:
		_controller(p, dark)
	_cameras()

func _add(node: Node3D) -> void:
	add_child(node)

func _corner(i: int, radius: float, y: float) -> Vector3:
	var a := TAU * (i + 0.5) / SIDES
	return Vector3(cos(a) * radius, y, sin(a) * radius)

func _prism(bottom: float, top: float, from: float, to: float, material: Material) -> void:
	var mesh := CylinderMesh.new()
	mesh.bottom_radius = bottom
	mesh.top_radius = top
	mesh.height = to - from
	mesh.radial_segments = SIDES
	mesh.rings = 1
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = material
	node.position = Vector3(0.0, (from + to) * 0.5, 0.0)
	node.rotation.y = PI / SIDES
	add_child(node)

## Tinted panes leaning out at the top, as tower cabs have them against
## glare, with a mullion at each corner.
func _glazing(frame: Material) -> void:
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.45, 0.7, 0.75, 0.14)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.roughness = 0.05
	glass.metallic = 0.3
	glass.cull_mode = BaseMaterial3D.CULL_DISABLED
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in SIDES:
		var a := _corner(i, CAB_RADIUS - 0.4, CAB_FLOOR_M)
		var b := _corner(i + 1, CAB_RADIUS - 0.4, CAB_FLOOR_M)
		var c := _corner(i + 1, CAB_RADIUS + 0.6, CAB_FLOOR_M + CAB_HEIGHT)
		var d := _corner(i, CAB_RADIUS + 0.6, CAB_FLOOR_M + CAB_HEIGHT)
		for v in [a, b, c, a, c, d]:
			tool.add_vertex(v)
		add_child(HelgaMeshShapes.rod(a, d, 0.08, frame))
		add_child(HelgaMeshShapes.rod(d, c, 0.12, frame))
	tool.generate_normals()
	var panes := MeshInstance3D.new()
	panes.name = "CabGlass"
	panes.mesh = tool.commit()
	panes.material_override = glass
	panes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(panes)

func _roof_fittings(y: float, metal: Material) -> void:
	# Antennas.
	for at in [Vector2(3.0, 3.0), Vector2(3.5, -2.5), Vector2(-1.0, 4.5)]:
		add_child(HelgaMeshShapes.rod(Vector3(at.x, y, at.y), Vector3(at.x, y + 3.5, at.y), 0.05, metal))
	# Airport beacon: green and white, back to back.
	_beacon = Node3D.new()
	_beacon.position = Vector3(0.0, y + 1.6, 0.0)
	add_child(_beacon)
	add_child(HelgaMeshShapes.rod(Vector3(0.0, y, 0.0), Vector3(0.0, y + 1.4, 0.0), 0.15, metal))
	for lens in [[1.0, Color(0.2, 1.0, 0.4)], [-1.0, Color(1.0, 0.97, 0.9)]]:
		_beacon.add_child(HelgaMeshShapes.box(Vector3(0.3, 0.45, 0.45), Vector3(0.25 * lens[0], 0.0, 0.0), _glow(lens[1])))
		var light := SpotLight3D.new()
		light.light_color = lens[1]
		light.light_energy = 6.0
		light.spot_range = 120.0
		light.spot_angle = 12.0
		light.position = Vector3(0.45 * lens[0], 0.0, 0.0)
		light.rotation.y = -PI / 2.0 * lens[0]
		_beacon.add_child(light)
	_obstruction = HelgaMeshShapes.box(Vector3(0.3, 0.3, 0.3), Vector3(3.0, y + 3.65, 3.0), _glow(Color(1.0, 0.08, 0.05)))
	add_child(_obstruction)
	# Radar antenna on its own pedestal beside the beacon.
	add_child(HelgaMeshShapes.rod(Vector3(-3.5, y, -3.5), Vector3(-3.5, y + 2.0, -3.5), 0.2, metal))
	_radar = Node3D.new()
	_radar.position = Vector3(-3.5, y + 2.4, -3.5)
	add_child(_radar)
	_radar.add_child(HelgaMeshShapes.box(Vector3(0.25, 0.8, 3.6), Vector3.ZERO, metal))

static func _glow(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.emission_enabled = true
	material.emission = color
	material.emission_energy_multiplier = 2.0
	return material

## A controller seated at a console, facing the runway (-X), with a headset
## and the position's name and frequency above the screens.
func _controller(position_info: Dictionary, console: Material) -> void:
	var node := Node3D.new()
	node.name = "Controller%s" % String(position_info.station).capitalize()
	node.position = Vector3(position_info.at.x, CAB_FLOOR_M, position_info.at.y)
	add_child(node)
	var skin := HelgaMeshShapes.material(Color(0.62, 0.45, 0.33), 0.0, 0.8)
	var shirt := HelgaMeshShapes.material(position_info.shirt, 0.0, 0.9)
	var black := HelgaMeshShapes.material(Color(0.05, 0.05, 0.06), 0.2, 0.7)
	# Console and screens.
	node.add_child(HelgaMeshShapes.box(Vector3(0.8, 0.1, 1.9), Vector3(-0.85, 0.78, 0.0), console))
	node.add_child(HelgaMeshShapes.box(Vector3(0.5, 0.75, 1.8), Vector3(-0.95, 0.37, 0.0), console))
	for z in [-0.45, 0.45]:
		node.add_child(HelgaMeshShapes.box(Vector3(0.08, 0.45, 0.7), Vector3(-1.1, 1.15, z), black))
		node.add_child(HelgaMeshShapes.box(Vector3(0.02, 0.36, 0.6), Vector3(-1.05, 1.15, z), _glow(Color(0.05, 0.35, 0.18))))
	# Chair.
	node.add_child(HelgaMeshShapes.box(Vector3(0.5, 0.08, 0.5), Vector3(0.05, 0.5, 0.0), black))
	node.add_child(HelgaMeshShapes.box(Vector3(0.08, 0.6, 0.5), Vector3(0.32, 0.85, 0.0), black))
	node.add_child(HelgaMeshShapes.rod(Vector3(0.05, 0.0, 0.0), Vector3(0.05, 0.5, 0.0), 0.05, black))
	# Body, head, headset with boom mike, legs and arms.
	node.add_child(HelgaMeshShapes.box(Vector3(0.28, 0.62, 0.44), Vector3(0.1, 0.86, 0.0), shirt))
	var head := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.14
	sphere.height = 0.3
	head.mesh = sphere
	head.material_override = skin
	head.position = Vector3(0.06, 1.36, 0.0)
	node.add_child(head)
	for z in [-0.15, 0.15]:
		node.add_child(HelgaMeshShapes.box(Vector3(0.09, 0.11, 0.05), Vector3(0.06, 1.36, z), black))
	node.add_child(HelgaMeshShapes.rod(Vector3(0.06, 1.36, -0.16), Vector3(-0.1, 1.29, -0.04), 0.012, black))
	node.add_child(HelgaMeshShapes.rod(Vector3(0.06, 1.52, -0.14), Vector3(0.06, 1.52, 0.14), 0.015, black))
	for z in [-0.13, 0.13]:
		node.add_child(HelgaMeshShapes.rod(Vector3(0.05, 0.55, z), Vector3(-0.4, 0.55, z), 0.07, black))
		node.add_child(HelgaMeshShapes.rod(Vector3(-0.4, 0.55, z), Vector3(-0.42, 0.05, z), 0.06, black))
		node.add_child(HelgaMeshShapes.rod(Vector3(0.05, 1.05, z * 2.0), Vector3(-0.55, 0.85, z * 1.4), 0.05, shirt))
	var label := Label3D.new()
	label.text = "%s %s" % [position_info.station, HelgaCommsController.STATIONS[position_info.station].frequency]
	label.font_size = 48
	label.pixel_size = 0.004
	label.modulate = Color(1.0, 0.85, 0.3)
	label.position = Vector3(-1.04, 1.52, 0.0)
	label.rotation.y = PI / 2.0 # read from inside the cab
	node.add_child(label)

func _cameras() -> void:
	var watch := HelgaGroundTrackingCamera.new()
	watch.name = "TowerCamera"
	watch.target_path = NodePath("../" + String(target_path)) if not target_path.is_empty() else NodePath()
	watch.far = 90000.0
	watch.position = Vector3(-CAB_RADIUS - 1.8, CAB_FLOOR_M + 2.0, 0.0)
	add_child(watch)
	var cab := Camera3D.new()
	cab.name = "CabCamera"
	cab.fov = 75.0
	cab.far = 90000.0
	cab.near = 0.05
	cab.position = Vector3(2.8, CAB_FLOOR_M + 2.25, 0.0)
	cab.rotation = Vector3(deg_to_rad(-13.0), PI / 2.0, 0.0)
	add_child(cab)

func _process(delta: float) -> void:
	_clock += delta
	_beacon.rotation.y = fposmod(_clock * TAU * BEACON_RPM / 60.0, TAU)
	_radar.rotation.y = fposmod(_clock * TAU * RADAR_RPM / 60.0, TAU)
	_obstruction.visible = fposmod(_clock, 1.5) < 0.9
