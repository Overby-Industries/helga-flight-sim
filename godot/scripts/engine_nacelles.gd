class_name HelgaEngineNacelles
extends Node3D
## Visuals for Helga's four propulsion units, two per side: nacelle,
## movable inlet spike, intake louvers, boundary-layer splitter plate,
## nozzle with centre plug, and exhaust plume. Layout follows the pilot's
## sketches (top view: four nozzles in two pairs; engine diagram: spike,
## louvers, splitter plate, MHD core, ABEP thrusters, IL afterburner).
## The nozzles stay at the tail; LIP_Z sets how far forward the nacelles
## reach, with the inlet spike tips at the middle of the wing (station 9.5,
## halfway between its root leading edge and the trailing edge). Changing
## the length moves the center of mass: see docs/DESIGN.md.
##
## Thrust itself is computed in src/propulsion.cpp; this node only reads
## it. Coordinates are in the aircraft's own space (forward = -Z).
##
## Inlet spikes move automatically with Mach number: fully forward in
## low-speed flight, retracting aft as Mach rises, to keep the inlet
## shock where the cowl wants it. Press I to cycle AUTO / FORWARD / AFT
## for inspection.

@export var propulsion_path: NodePath
@export var aerodynamics_path: NodePath

## Spanwise station of each unit. Must match HelgaPropulsion's
## engine_station_x (src/propulsion.h).
@export var unit_x: PackedFloat32Array = PackedFloat32Array([-6.55, -4.35, 4.35, 6.55])
@export var axis_height: float = 0.35

@export_group("Inlet spike")
@export var spike_tip_forward_z: float = 9.5
@export var spike_travel: float = 0.9 ## metres the spike retracts aft
@export var spike_start_mach: float = 1.6 ## begins retracting
@export var spike_end_mach: float = 5.0 ## fully aft
@export var spike_rate: float = 0.35 ## fraction of full travel per second

const LIP_Z := 12.05
const EXIT_Z := 20.4
const LOUVER_OPEN_DEG := 28.0

enum SpikeMode { AUTO, FORWARD, AFT }

var spike_mode: int = SpikeMode.AUTO
var spike_position: float = 0.0 ## 0 = fully forward, 1 = fully aft

var _propulsion: Node
var _aerodynamics: Node
var _spikes: Array[Node3D] = []
var _louvers: Array[Node3D] = []
var _louver_open: float = 1.0
var _plumes: Array[MeshInstance3D] = []
var _plume_materials: Array[ShaderMaterial] = []
var _nozzle_glow: StandardMaterial3D

var _skin: StandardMaterial3D
var _lip: StandardMaterial3D
var _dark: StandardMaterial3D
var _metal: StandardMaterial3D
var _hot: StandardMaterial3D
var _coil: StandardMaterial3D

func _ready() -> void:
	_propulsion = get_node_or_null(propulsion_path)
	_aerodynamics = get_node_or_null(aerodynamics_path)

	_skin = HelgaMeshShapes.material(Color(0.5, 0.52, 0.68))
	_lip = HelgaMeshShapes.material(Color(0.72, 0.74, 0.78), 0.8, 0.3)
	_dark = HelgaMeshShapes.material(Color(0.04, 0.04, 0.05), 0.1, 0.9)
	_metal = HelgaMeshShapes.material(Color(0.3, 0.31, 0.34), 0.8, 0.35)
	_hot = HelgaMeshShapes.material(Color(0.2, 0.17, 0.16), 0.85, 0.4)
	_coil = HelgaMeshShapes.material(Color(0.45, 0.32, 0.18), 0.8, 0.35)
	_nozzle_glow = HelgaMeshShapes.glow_material(Color(0.3, 0.75, 1.0), 0.0)

	for x in unit_x:
		_build_unit(x)
	_build_structure()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_I:
		spike_mode = (spike_mode + 1) % SpikeMode.size()
		print("Inlet spikes: %s" % SpikeMode.keys()[spike_mode])

func _process(delta: float) -> void:
	var mach := get_mach()
	var wanted := 0.0
	match spike_mode:
		SpikeMode.AUTO:
			wanted = clampf(inverse_lerp(spike_start_mach, spike_end_mach, mach), 0.0, 1.0)
		SpikeMode.AFT:
			wanted = 1.0
	spike_position = move_toward(spike_position, wanted, spike_rate * delta)
	for spike in _spikes:
		spike.position.z = spike_travel * spike_position

	# Louvers hang open for extra intake air at taxi/takeoff speeds and
	# close flush as ram pressure builds.
	var louver_wanted := 1.0 - clampf(inverse_lerp(0.35, 0.55, mach), 0.0, 1.0)
	_louver_open = move_toward(_louver_open, louver_wanted, delta)
	for louver in _louvers:
		louver.rotation.x = -deg_to_rad(LOUVER_OPEN_DEG) * _louver_open

	_update_exhaust()

## Outer radius of a nacelle along its length, as (station z, radius), from
## the end of the lip back to the nozzle.
static func cowl_profile() -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(LIP_Z + 0.25, 0.95), Vector2(LIP_Z + 0.6, 1.01), Vector2(LIP_Z + 1.1, 1.055),
		Vector2(LIP_Z + 1.7, 1.075), Vector2(17.5, 1.075), Vector2(18.0, 1.03),
	])

static func aft_profile() -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(18.0, 1.03), Vector2(19.1, 1.05), Vector2(19.2, 1.0), Vector2(EXIT_Z, 0.93),
	])

## Front and back (z) of the web between the two units of a pair.
static func pair_web_span() -> Vector2:
	return Vector2(LIP_Z + 1.6, 17.75)

## Mach number of the aircraft at its current altitude.
func get_mach() -> float:
	if _aerodynamics == null:
		return 0.0
	return mach_number(_aerodynamics.get_airspeed(), global_position.y)

## Airspeed over the International Standard Atmosphere speed of sound:
## 340 m/s at sea level, 295 from 11 to 20 km, then warming again to 330
## at 47 km (held constant above).
static func mach_number(airspeed: float, altitude: float) -> float:
	var h := maxf(altitude, 0.0)
	var temperature := 270.65
	if h < 11000.0:
		temperature = 288.15 - 0.0065 * h
	elif h < 20000.0:
		temperature = 216.65
	elif h < 32000.0:
		temperature = 216.65 + 0.001 * (h - 20000.0)
	elif h < 47000.0:
		temperature = 228.65 + 0.0028 * (h - 32000.0)
	return airspeed / sqrt(1.4 * 287.05 * temperature)

func _update_exhaust() -> void:
	if _propulsion == null:
		return
	var rated: float = _propulsion.abep_max_thrust_newtons + _propulsion.mhd_max_thrust_newtons
	var core := clampf((_propulsion.get_abep_thrust() + _propulsion.get_mhd_thrust()) / maxf(rated, 1.0), 0.0, 1.0)
	var burner := clampf(_propulsion.get_afterburner_thrust() / maxf(_propulsion.il_afterburner_max_thrust_newtons, 1.0), 0.0, 1.0)
	_nozzle_glow.emission_energy_multiplier = 2.5 * core + 3.0 * burner
	_nozzle_glow.albedo_color = Color(0.04, 0.05, 0.07).lerp(Color(0.5, 0.85, 1.0), core)

	var length := 3.0 * core + 9.0 * burner
	var flicker := 1.0 + 0.03 * sin(Time.get_ticks_msec() * 0.05)
	for i in _plumes.size():
		_plumes[i].visible = length > 0.2
		_plumes[i].scale = Vector3(1.0, 1.0, maxf(length * flicker, 0.01))
		_plume_materials[i].set_shader_parameter("intensity", 0.25 * core + 0.75 * burner)
		_plume_materials[i].set_shader_parameter("diamonds", burner)
		_plume_materials[i].set_shader_parameter("diamond_count", maxf(length * 0.8, 1.0))

func _build_unit(x: float) -> void:
	var unit := Node3D.new()
	unit.name = "Unit%d" % (_plumes.size() + 1)
	unit.position = Vector3(x, axis_height, 0.0)
	add_child(unit)

	# Outer cowl and polished lip.
	unit.add_child(HelgaMeshShapes.lathe(cowl_profile(), _skin))
	unit.add_child(HelgaMeshShapes.lathe(PackedVector2Array([
		Vector2(LIP_Z + 0.3, 0.86), Vector2(LIP_Z, 0.90), Vector2(LIP_Z + 0.25, 0.95),
	]), _lip))
	# Intake duct, closed off by the compressor-face disc.
	unit.add_child(HelgaMeshShapes.lathe(PackedVector2Array([
		Vector2(LIP_Z + 0.3, 0.86), Vector2(LIP_Z + 1.75, 0.9), Vector2(LIP_Z + 3.75, 0.86),
		Vector2(LIP_Z + 3.75, 0.0),
	]), _dark))

	# Aft end: ABEP ion-thruster band, afterburner ring, nozzle petals.
	var aft := aft_profile()
	aft.append_array([Vector2(EXIT_Z, 0.86), Vector2(19.0, 0.82)])
	unit.add_child(HelgaMeshShapes.lathe(aft, _hot))
	for band_z in [16.1, 16.6, 17.1]:
		unit.add_child(HelgaMeshShapes.lathe(PackedVector2Array([
			Vector2(band_z, 1.076), Vector2(band_z + 0.05, 1.095),
			Vector2(band_z + 0.35, 1.095), Vector2(band_z + 0.4, 1.076),
		]), _metal))
	# MHD core coil band, just aft of the intake louvers.
	unit.add_child(HelgaMeshShapes.lathe(PackedVector2Array([
		Vector2(15.0, 1.076), Vector2(15.08, 1.1), Vector2(15.82, 1.1), Vector2(15.9, 1.076),
	]), _coil))

	# Glowing throat and the centre plug (Lorentz channel body).
	unit.add_child(HelgaMeshShapes.lathe(PackedVector2Array([
		Vector2(19.0, 0.82), Vector2(19.0, 0.0),
	]), _nozzle_glow))
	unit.add_child(HelgaMeshShapes.lathe(PackedVector2Array([
		Vector2(19.0, 0.38), Vector2(19.7, 0.42), Vector2(20.2, 0.26), Vector2(20.75, 0.02),
	]), _metal))

	# Movable inlet spike: double cone on a support shaft. Everything
	# under `spike` slides together.
	var spike := Node3D.new()
	spike.name = "InletSpike"
	unit.add_child(spike)
	var tip := spike_tip_forward_z
	spike.add_child(HelgaMeshShapes.lathe(PackedVector2Array([
		Vector2(tip, 0.0), Vector2(tip + 1.5, 0.34), Vector2(tip + 2.6, 0.58),
		Vector2(tip + 3.0, 0.58), Vector2(tip + 4.6, 0.2),
	]), _lip))
	spike.add_child(HelgaMeshShapes.lathe(PackedVector2Array([
		Vector2(tip + 4.6, 0.2), Vector2(tip + 6.4, 0.18),
	]), _metal))
	_spikes.append(spike)

	_build_louvers(unit)
	_build_plume(unit)

## Rows of intake louvers just aft of the lip, each hinged at its front
## edge so it can open outward. Placed around the top, plus the outboard
## face of the outer units, where they are not buried against a
## neighbouring nacelle. None underneath: the units sit partly sunk into
## the wing, and louvers there would poke through its underside.
func _build_louvers(unit: Node3D) -> void:
	var angles: Array[float] = [62.0, 90.0, 118.0]
	if absf(unit.position.x) > 5.0:
		angles.append_array([0.0, 30.0] if unit.position.x > 0.0 else [180.0, 150.0])
	for angle_deg in angles:
		for row_z in [LIP_Z + 1.45, LIP_Z + 2.2]:
			var angle := deg_to_rad(angle_deg)
			var radial := Vector3(cos(angle), sin(angle), 0.0)
			var radius := 1.065
			# Local +Y points radially outward, local +Z aft.
			var mount := Node3D.new()
			mount.transform = Transform3D(Basis(radial.cross(Vector3.BACK), radial, Vector3.BACK), radial * radius + Vector3(0, 0, row_z))
			unit.add_child(mount)
			mount.add_child(HelgaMeshShapes.box(Vector3(0.38, 0.01, 0.62), Vector3(0, 0.0, 0.31), _dark))
			var hinge := Node3D.new()
			hinge.position = Vector3(0, 0.025, 0.0)
			mount.add_child(hinge)
			hinge.add_child(HelgaMeshShapes.box(Vector3(0.36, 0.025, 0.6), Vector3(0, 0, 0.3), _metal))
			_louvers.append(hinge)

func _build_plume(unit: Node3D) -> void:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never;
uniform float intensity = 0.0;
uniform float diamonds = 0.0;
uniform float diamond_count = 6.0;
varying float along;
void vertex() {
	along = clamp(VERTEX.z, 0.0, 1.0);
}
void fragment() {
	float fade = pow(1.0 - along, 1.2);
	float band = pow(abs(sin(along * diamond_count * PI)), 10.0) * diamonds;
	vec3 blue = vec3(0.12, 0.55, 1.0);
	ALBEDO = mix(blue, vec3(0.85, 0.97, 1.0), band);
	ALPHA = clamp(fade * intensity * (0.45 + band), 0.0, 1.0);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	# Unit length along +Z; _update_exhaust() scales it.
	var plume := HelgaMeshShapes.lathe(PackedVector2Array([
		Vector2(0.0, 0.8), Vector2(0.25, 0.7), Vector2(0.65, 0.5), Vector2(1.0, 0.2),
	]), mat, 24)
	plume.position = Vector3(0, 0, EXIT_Z)
	plume.visible = false
	plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	plume.add_to_group("no_camera_collision")
	unit.add_child(plume)
	_plumes.append(plume)
	_plume_materials.append(mat)

## Mounting structure on each side: boundary-layer splitter plate standing
## off the fuselage ahead of the inner intake, and the web between the two
## nacelles.
func _build_structure() -> void:
	for side in [-1.0, 1.0]:
		var inner := 0.0
		var outer := 0.0
		for x in unit_x:
			if x * side > 0.0:
				if inner == 0.0 or absf(x) < inner:
					inner = absf(x)
				outer = maxf(outer, absf(x))
		# Splitter plate: reaches ahead of the cowl lip, with a diverter
		# gap between it and the fuselage.
		add_child(HelgaMeshShapes.box(Vector3(0.07, 1.7, 2.4), Vector3(side * (inner - 1.06), axis_height, LIP_Z + 0.5), _metal))
		# Web between the two units of the pair. The units ride partly sunk
		# into the wing, which carries them back to the body.
		var web := pair_web_span()
		add_child(HelgaMeshShapes.box(Vector3(outer - inner - 1.5, 0.5, web.y - web.x), Vector3(side * (inner + outer) * 0.5, axis_height, (web.x + web.y) * 0.5), _skin))
