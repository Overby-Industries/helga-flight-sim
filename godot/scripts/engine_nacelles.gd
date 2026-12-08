class_name HelgaEngineNacelles
extends Node3D
## Visuals for Helga's four propulsion units, two per side: nacelle,
## movable inlet spike, intake louvers, nozzle with centre plug, exhaust
## plume, and the pylon that carries each one. Layout follows the pilot's
## sketches (top view: four nozzles in two pairs; engine diagram: spike,
## louvers, MHD core, ABEP thrusters, IL afterburner).
##
## The units ride above the wing on short pylons, like the HondaJet's
## over-the-wing engine mount. The gap between each nacelle's underside and
## the wing's top skin stays between 0.40 and 0.80 m (under 3 ft) from the
## inlet back to the trailing edge. The wing's top slopes down about 0.75 m
## toward the trailing edge, so the nacelles are tilted TILT_DEG nose-up to
## follow it, in line with the air flowing over it; level nacelles would
## stand 1.2 m clear of the trailing edge. The nozzles stay at the tail;
## LIP_Z sets how far forward the nacelles reach, with the inlet spike tips
## at the middle of the wing (station 9.5, halfway between its root leading
## edge and the trailing edge). Moving the nacelles moves the center of
## mass: rerun tools/airframe_balance.gd (see docs/DESIGN.md).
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
## The airframe model, whose wing the pylons stand on.
@export var airframe_path: NodePath

## Spanwise station of each unit. Must match HelgaPropulsion's
## engine_station_x (src/propulsion.h).
const UNIT_X: Array[float] = [-6.55, -4.35, 4.35, 6.55]
## Each unit's axis passes AXIS_Y above the aircraft origin at station
## PIVOT_Z, and is tilted TILT_DEG nose-up about that point.
const AXIS_Y := 1.19
const PIVOT_Z := 16.0
const TILT_DEG := 3.5

## Where a pylon meets the wing and where it meets the nacelle, as (front,
## back) stations. It is shorter at the wing, with both edges swept, and
## ends on the wing ahead of the plain flaps' hinge (station 18.35).
const PYLON_WING := Vector2(14.8, 18.1)
const PYLON_NACELLE := Vector2(14.0, 18.9)
const PYLON_THICKNESS := 0.32
const PYLON_STATIONS := 24
## How far a pylon reaches into the wing and into the nacelle, so no seam
## can show.
const PYLON_EMBED := 0.06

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

	for x in UNIT_X:
		_build_unit(x)
	_build_webs()
	_build_pylons()
	# The cowls, webs and pylons wear the livery (HelgaLivery); the inlets,
	# coils and nozzles stay bare metal.
	for mesh in find_children("*", "MeshInstance3D", true, false):
		if (mesh as MeshInstance3D).material_override == _skin:
			mesh.add_to_group(HelgaLivery.SKIN_GROUP)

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

## From a unit's own frame, where stations run along its axis (+Z, as in
## the profiles above), to the aircraft's.
static func unit_transform(x: float) -> Transform3D:
	var tilt := Basis(Vector3.RIGHT, deg_to_rad(TILT_DEG))
	return Transform3D(tilt, Vector3(x, AXIS_Y, PIVOT_Z) - tilt * Vector3(0.0, 0.0, PIVOT_Z))

## The point at a station on a unit's axis, in the aircraft's space.
static func axis_point(x: float, station: float) -> Vector3:
	return unit_transform(x) * Vector3(0.0, 0.0, station)

## Outer radius of a nacelle at a station along its axis, lip to nozzle;
## zero ahead of the lip and behind the nozzle.
static func radius_at(station: float) -> float:
	if station < LIP_Z or station > EXIT_Z:
		return 0.0
	var profile := PackedVector2Array([Vector2(LIP_Z, 0.9)])
	profile.append_array(cowl_profile())
	profile.append_array(aft_profile().slice(1))
	for i in profile.size() - 1:
		if station <= profile[i + 1].x:
			return lerpf(profile[i].y, profile[i + 1].y, (station - profile[i].x) / (profile[i + 1].x - profile[i].x))
	return profile[profile.size() - 1].y

## Height of a nacelle's underside at aircraft station z, `dx` to the side
## of its axis; the axis height there where the nacelle has ended.
static func underside_y(z: float, dx: float = 0.0) -> float:
	var a := deg_to_rad(TILT_DEG)
	var axis_y := AXIS_Y - (z - PIVOT_Z) * tan(a)
	var station := PIVOT_Z + (z - PIVOT_Z) / cos(a)
	var half := 0.0
	for i in 2: # the underside point sits slightly aft of the axis point
		var r := radius_at(station + half * tan(a))
		half = sqrt(maxf(r * r - dx * dx, 0.0))
	return axis_y - half / cos(a)

## Half the thickness of a pylon at fraction u of the way along its chord:
## a symmetric aerofoil section, closed at the trailing edge.
static func pylon_half_thickness(u: float) -> float:
	var f := 0.2969 * sqrt(u) - 0.126 * u - 0.3516 * u * u + 0.2843 * u * u * u - 0.1036 * u * u * u * u
	return PYLON_THICKNESS * 0.5 * maxf(f, 0.0) / 0.1

## Mach number of the aircraft at its current altitude.
func get_mach() -> float:
	if _aerodynamics == null:
		return 0.0
	return mach_number(_aerodynamics.get_airspeed(), global_position.y)

## Airspeed over the International Standard Atmosphere speed of sound:
## 340 m/s at sea level, 295 from 11 to 20 km, then warming again to 330
## at 47 km (held constant above).
static func mach_number(airspeed: float, altitude: float) -> float:
	return airspeed / HelgaStandardAtmosphere.speed_of_sound(altitude)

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
	unit.transform = unit_transform(x)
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

	_build_louvers(unit, x)
	_build_plume(unit)

## Rows of intake louvers just aft of the lip, each hinged at its front
## edge so it can open outward. Placed around the top, plus the outboard
## face of the outer units, where they are not buried against a
## neighbouring nacelle. None underneath, where the gap to the wing is.
func _build_louvers(unit: Node3D, x: float) -> void:
	var angles: Array[float] = [62.0, 90.0, 118.0]
	if absf(x) > 5.0:
		angles.append_array([0.0, 30.0] if x > 0.0 else [180.0, 150.0])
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

## The web joining the two units of each pair, tilted with them.
func _build_webs() -> void:
	var web := pair_web_span()
	for side in [-1.0, 1.0]:
		var inner := 0.0
		var outer := 0.0
		for x in UNIT_X:
			if x * side > 0.0:
				if inner == 0.0 or absf(x) < inner:
					inner = absf(x)
				outer = maxf(outer, absf(x))
		var frame := Node3D.new()
		frame.transform = unit_transform(side * (inner + outer) * 0.5)
		add_child(frame)
		frame.add_child(HelgaMeshShapes.box(Vector3(outer - inner - 1.5, 0.5, web.y - web.x), Vector3(0.0, 0.0, (web.x + web.y) * 0.5), _skin))

## A pylon under each unit, from the wing's top skin up into the nacelle.
## Its foot follows the wing as the airframe model has it.
func _build_pylons() -> void:
	var tris := _wing_triangles()
	if tris.is_empty():
		push_warning("HelgaEngineNacelles: no wing found to stand the pylons on")
		return
	for x in UNIT_X:
		# Only the wing triangles under this pylon.
		var under := tris.filter(func(tri: Array) -> bool:
			var low := Vector2(minf(minf(tri[0].x, tri[1].x), tri[2].x), minf(minf(tri[0].z, tri[1].z), tri[2].z))
			var high := Vector2(maxf(maxf(tri[0].x, tri[1].x), tri[2].x), maxf(maxf(tri[0].z, tri[1].z), tri[2].z))
			return high.x > x - PYLON_THICKNESS and low.x < x + PYLON_THICKNESS \
					and high.y > PYLON_WING.x - 0.1 and low.y < PYLON_WING.y + 0.1)
		var walls: Array = []
		for side in [-1.0, 1.0]:
			var foot: Array[Vector3] = []
			var head: Array[Vector3] = []
			for i in PYLON_STATIONS + 1:
				var u := 0.5 - 0.5 * cos(PI * i / PYLON_STATIONS) # closer together at the edges
				var dx: float = side * pylon_half_thickness(u)
				var z_wing := lerpf(PYLON_WING.x, PYLON_WING.y, u)
				var z_nacelle := lerpf(PYLON_NACELLE.x, PYLON_NACELLE.y, u)
				var wing = wing_top(under, x + dx, z_wing)
				if wing == null:
					push_warning("HelgaEngineNacelles: no wing under the pylon at x %.2f, z %.2f" % [x + dx, z_wing])
					return
				foot.append(Vector3(x + dx, wing - PYLON_EMBED, z_wing))
				head.append(Vector3(x + dx, underside_y(z_nacelle, dx) + PYLON_EMBED, z_nacelle))
			walls.append([foot, head])
		var tool := SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		for wall in walls:
			var foot: Array[Vector3] = wall[0]
			var head: Array[Vector3] = wall[1]
			for i in PYLON_STATIONS:
				for v in [foot[i], foot[i + 1], head[i + 1], foot[i], head[i + 1], head[i]]:
					tool.add_vertex(v)
		tool.generate_normals()
		var pylon := MeshInstance3D.new()
		pylon.name = "Pylon%d" % (UNIT_X.find(x) + 1)
		pylon.mesh = tool.commit()
		pylon.material_override = _skin
		add_child(pylon)

## The wing's triangles in the aircraft's space.
func _wing_triangles() -> Array:
	var tris: Array = []
	var airframe := get_node_or_null(airframe_path)
	var aircraft := get_parent() as Node3D
	if airframe == null or aircraft == null:
		return tris
	var to_aircraft := aircraft.global_transform.affine_inverse()
	for node in airframe.find_children("MainWing*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var xform := to_aircraft * mi.global_transform
		for s in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var indices = arrays[Mesh.ARRAY_INDEX]
			if indices == null or indices.is_empty():
				indices = PackedInt32Array(range(verts.size()))
			for t in range(0, indices.size(), 3):
				tris.append([xform * verts[indices[t]], xform * verts[indices[t + 1]], xform * verts[indices[t + 2]]])
	return tris

## The highest skin among `tris` at (x, z), or null where there is none.
static func wing_top(tris: Array, x: float, z: float) -> Variant:
	var top = null
	for tri in tris:
		var a: Vector3 = tri[0]
		var b: Vector3 = tri[1]
		var c: Vector3 = tri[2]
		var det := (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
		if absf(det) < 1e-9:
			continue
		var u := ((b.z - c.z) * (x - c.x) + (c.x - b.x) * (z - c.z)) / det
		var v := ((c.z - a.z) * (x - c.x) + (a.x - c.x) * (z - c.z)) / det
		if u < -0.0005 or v < -0.0005 or u + v > 1.0005:
			continue
		var y := u * a.y + v * b.y + (1.0 - u - v) * c.y
		top = y if top == null else maxf(top, y)
	return top
