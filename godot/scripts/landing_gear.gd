class_name HelgaLandingGear
extends Node3D
## Retractable landing gear: twin-wheel nose gear and two four-wheel main
## bogies (per the pilot's sketches), each in its own wheel-well bay with
## clamshell doors (see wheel_bay.gd). G toggles.
##
## One cycle runs doors first, then legs: extending opens the doors and
## then swings the legs down; retracting reverses that. Legs fold forward
## about a trunnion inside the bay while each bogie counter-rotates to
## stay level. The doors stay open while the gear is down.
##
## Deliberately just state plus a visual animation -- there's no
## collision-shape swap for a gear-up landing yet (a genuine DCS-style
## "bellied it in" consequence is future work). The safety-relevant part
## built now is the HUD warning if the flight computer reaches LANDING
## with the gear not fully down (see hud.gd).

## One Node3D per leg, positioned at that leg's retraction trunnion. The
## first is the nose gear, the rest are main bogies. The wheels' lowest
## point must match main.tscn's wheel collision spheres.
@export var leg_paths: Array[NodePath] = []
## The airframe model, which the wheel-well openings are cut out of.
@export var airframe_path: NodePath
@export var extend_seconds: float = 4.0

## Height of the wheel bottoms in aircraft space: the bottom of main.tscn's
## wheel collision spheres. The gear is tall enough that the tail clears the
## ground up to about 13 degrees of pitch clean, 10.7 with full flaps: room
## to flare, and to hold a wing down into a crosswind.
const GROUND_Y := -4.2
const DOOR_PHASE := 0.25 ## share of the cycle spent moving the doors

## Per-leg layout. bay is Rect2(x offset from leg, z offset from leg,
## width, length).
const NOSE_SPEC := {
	"wheel_radius": 0.4, "wheel_width": 0.26, "wheel_spacing": 0.36, "axle_offsets": [0.0],
	"strut_radius": 0.11, "trunnion_half": 0.5, "bay": Rect2(-0.7, -4.05, 1.4, 4.6), "skin_max_y": -0.8, "ceiling_y": 0.2,
}
const MAIN_SPEC := {
	"wheel_radius": 0.45, "wheel_width": 0.3, "wheel_spacing": 0.42, "axle_offsets": [-0.55, 0.55],
	"strut_radius": 0.15, "trunnion_half": 0.26, "bay": Rect2(-0.685, -4.46, 1.37, 5.5), "skin_max_y": -0.74, "ceiling_y": -0.45,
}

var _legs: Array[Node3D] = []
var _swings: Array[Node3D] = []
var _bogies: Array[Node3D] = []
var _bays: Array[HelgaWheelBay] = []
var _extended: bool = true
var _fraction: float = 1.0 ## 0 = fully retracted, 1 = fully extended

func _ready() -> void:
	var aircraft := get_parent() as Node3D
	var airframe := get_node_or_null(airframe_path) as Node3D
	for path in leg_paths:
		var leg := get_node_or_null(path) as Node3D
		if leg == null:
			continue
		var spec: Dictionary = NOSE_SPEC if _legs.is_empty() else MAIN_SPEC
		_legs.append(leg)
		_build_leg(leg, spec)
		if airframe != null:
			var bay := HelgaWheelBay.new()
			bay.name = "%sBay" % leg.name
			add_child(bay)
			var r: Rect2 = spec.bay
			r.position += Vector2(leg.position.x, leg.position.z)
			bay.build(airframe, aircraft, r, spec.skin_max_y, spec.ceiling_y)
			_bays.append(bay)
	_apply_pose()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_G:
		_extended = not _extended

func _process(delta: float) -> void:
	var target := 1.0 if _extended else 0.0
	if _fraction == target:
		return
	_fraction = move_toward(_fraction, target, delta / maxf(extend_seconds, 0.01))
	_apply_pose()

func _apply_pose() -> void:
	var doors := clampf(_fraction / DOOR_PHASE, 0.0, 1.0)
	var down := smoothstep(0.0, 1.0, clampf((_fraction - DOOR_PHASE) / (1.0 - DOOR_PHASE), 0.0, 1.0))
	var fold := (1.0 - down) * PI * 0.5
	for bay in _bays:
		bay.set_door_fraction(doors)
	for i in _swings.size():
		_swings[i].rotation.x = fold
		_bogies[i].rotation.x = -fold
		# Stowed gear is hidden once the doors have closed over it.
		_swings[i].visible = _fraction > 0.001

func _build_leg(leg: Node3D, spec: Dictionary) -> void:
	var strut_mat := HelgaMeshShapes.material(Color(0.7, 0.72, 0.76), 0.85, 0.3)
	var dark_mat := HelgaMeshShapes.material(Color(0.22, 0.23, 0.26), 0.7, 0.4)
	var tire_mat := HelgaMeshShapes.material(Color(0.05, 0.05, 0.055), 0.0, 0.95)

	var swing := Node3D.new()
	swing.name = "Swing"
	leg.add_child(swing)
	_swings.append(swing)

	var radius: float = spec.wheel_radius
	var strut_radius: float = spec.strut_radius
	var axle_y: float = GROUND_Y + radius - leg.position.y

	# Trunnion across the top, then an outer cylinder and the bright
	# oleo piston below it.
	var trunnion := Vector3(spec.trunnion_half, 0, 0)
	swing.add_child(HelgaMeshShapes.rod(-trunnion, trunnion, strut_radius * 0.8, dark_mat))
	swing.add_child(HelgaMeshShapes.rod(Vector3(0, 0, 0), Vector3(0, axle_y * 0.65, 0), strut_radius, dark_mat))
	swing.add_child(HelgaMeshShapes.rod(Vector3(0, axle_y * 0.6, 0), Vector3(0, axle_y, 0), strut_radius * 0.65, strut_mat))
	# Torque links.
	var knee := Vector3(0, axle_y * 0.78, strut_radius + 0.22)
	swing.add_child(HelgaMeshShapes.rod(Vector3(0, axle_y * 0.6, strut_radius * 0.8), knee, 0.035, strut_mat))
	swing.add_child(HelgaMeshShapes.rod(knee, Vector3(0, axle_y * 0.94, strut_radius * 0.6), 0.035, strut_mat))

	var bogie := Node3D.new()
	bogie.name = "Bogie"
	bogie.position = Vector3(0, axle_y, 0)
	swing.add_child(bogie)
	_bogies.append(bogie)

	var offsets: Array = spec.axle_offsets
	if offsets.size() > 1:
		bogie.add_child(HelgaMeshShapes.rod(Vector3(0, 0, offsets[0]), Vector3(0, 0, offsets[-1]), strut_radius * 0.75, dark_mat))
	var spacing: float = spec.wheel_spacing
	var width: float = spec.wheel_width
	for z in offsets:
		bogie.add_child(HelgaMeshShapes.rod(Vector3(-spacing, 0, z), Vector3(spacing, 0, z), strut_radius * 0.55, strut_mat))
		for side in [-1.0, 1.0]:
			_build_wheel(bogie, Vector3(side * spacing, 0, z), side, radius, width, tire_mat, strut_mat, dark_mat)

func _build_wheel(parent: Node3D, center: Vector3, side: float, radius: float, width: float, tire_mat: Material, hub_mat: Material, dark_mat: Material) -> void:
	# Lathe profiles run along local Z; turn that onto the axle (X).
	var half := width * 0.5
	var tire := HelgaMeshShapes.lathe(PackedVector2Array([
		Vector2(-half * 0.7, radius * 0.55), Vector2(-half, radius * 0.72), Vector2(-half * 0.85, radius * 0.93),
		Vector2(-half * 0.55, radius), Vector2(half * 0.55, radius), Vector2(half * 0.85, radius * 0.93),
		Vector2(half, radius * 0.72), Vector2(half * 0.7, radius * 0.55),
	]), tire_mat)
	tire.position = center
	tire.rotation.y = PI * 0.5
	parent.add_child(tire)

	var face := center + Vector3(side * half * 0.55, 0, 0)
	parent.add_child(HelgaMeshShapes.rod(center - Vector3(half * 0.6, 0, 0), center + Vector3(half * 0.6, 0, 0), radius * 0.57, hub_mat))
	parent.add_child(HelgaMeshShapes.rod(face, face + Vector3(side * 0.06, 0, 0), radius * 0.18, dark_mat))
	for k in 6:
		var angle := TAU * k / 6.0
		var bolt := face + Vector3(0, sin(angle), cos(angle)) * radius * 0.36
		parent.add_child(HelgaMeshShapes.rod(bolt, bolt + Vector3(side * 0.05, 0, 0), radius * 0.07, dark_mat))

func is_extended() -> bool:
	return _fraction >= 0.999

func is_retracted() -> bool:
	return _fraction <= 0.001

func get_extension_fraction() -> float:
	return _fraction

## Up and locked at once, doors shut: for a start already flying
## (orbit_start.gd). Before _ready the legs aren't built yet, and _ready
## poses them from this.
func stow_now() -> void:
	_extended = false
	_fraction = 0.0
	if is_node_ready():
		_apply_pose()
