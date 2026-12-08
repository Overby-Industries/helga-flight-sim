class_name HelgaAircraftLights
extends Node3D
## Helga's external lights: navigation lights, anti-collision strobes and
## beacons, and floodlights for flying on the night side of an orbit.
##
## On the night side nothing lights the aircraft (src/sun.h: the light goes
## out in the Earth's shadow), so from the chase camera it disappears, as the
## Shuttle did without its floodlights. These bring it back:
##   - navigation lights, steady: red on the left wingtip, green on the right,
##     white on the tail, as on any aircraft;
##   - anti-collision strobes, white double flashes at the wingtips and the
##     tail while airborne, and red beacons flashing on the spine and the belly;
##   - floodlights, mounted on the airframe: one on each fuselage shoulder
##     shining out over its wing, and one on the tail shining forward along the
##     spine and the nacelles. In AUTO they come on in the Earth's shadow; L
##     cycles AUTO, ON and OFF.
## Positions are the airframe's own (measured from the meshes, gear up): the
## wingtips' corners at x = +/-15.24 m, z = 17.1 to 18.4 m, the tail at
## z = 22.9 m, the spine 3.0 m up just behind the cockpit, the belly 1.15 m
## down. Each lamp is a small unshaded bulb, so it shows as a point from far
## off, with a light of its own that washes the skin around it.

const TOGGLE_KEY := KEY_L

enum FloodMode { AUTO, ON, OFF }

@export var sun_path: NodePath
var flood_mode: int = FloodMode.AUTO

const RED := Color(1.0, 0.12, 0.08)
const GREEN := Color(0.1, 1.0, 0.35)
const WHITE := Color(1.0, 0.97, 0.9)
const FLOOD := Color(1.0, 0.93, 0.82) ## warm white, about 4000 K

## Strobes: two 60 ms flashes 140 ms apart, every 1.2 s. Beacons: 130 ms red
## every 1.0 s.
const STROBE_PERIOD_S := 1.2
const STROBE_FLASH_S := 0.06
const STROBE_GAP_S := 0.14
const BEACON_PERIOD_S := 1.0
const BEACON_FLASH_S := 0.13

var _sun: HelgaSun
var _aircraft: HelgaAircraftControl
var _strobes: Array = []  # [OmniLight3D, MeshInstance3D]
var _beacons: Array = []
var _floods: Array[SpotLight3D] = []
var _time := 0.0

func _ready() -> void:
	_sun = get_node_or_null(sun_path) as HelgaSun
	_aircraft = get_parent() as HelgaAircraftControl
	# Navigation lights, steady.
	_lamp(Vector3(-15.3, -0.58, 17.2), RED, 4.0, 1.5)
	_lamp(Vector3(15.3, -0.58, 17.2), GREEN, 4.0, 1.5)
	_lamp(Vector3(0.0, -0.55, 23.0), WHITE, 4.0, 1.5)
	# Anti-collision strobes and beacons, flashing.
	for at in [Vector3(-15.3, -0.58, 18.3), Vector3(15.3, -0.58, 18.3), Vector3(0.0, -0.4, 23.05)]:
		_strobes.append(_lamp(at, WHITE, 8.0, 6.0))
	for at in [Vector3(0.0, 3.05, -1.0), Vector3(0.0, -1.22, 2.0)]:
		_beacons.append(_lamp(at, RED, 6.0, 4.0))
	# Floodlights: out over each wing from the shoulders, and forward along
	# the spine from the tail.
	_flood(Vector3(-2.2, 2.6, -2.0), Vector3(-15.0, -0.6, 17.0), 34.0, 38.0)
	_flood(Vector3(2.2, 2.6, -2.0), Vector3(15.0, -0.6, 17.0), 34.0, 38.0)
	_flood(Vector3(0.0, 0.7, 22.6), Vector3(0.0, 2.6, -6.0), 45.0, 26.0)

## A bulb you can see from far off, and the light it sheds. Returns
## [light, bulb] so it can be flashed.
func _lamp(at: Vector3, colour: Color, light_range: float, energy: float) -> Array:
	var bulb := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.13
	sphere.height = 0.26
	sphere.radial_segments = 12
	sphere.rings = 6
	bulb.mesh = sphere
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = colour
	bulb.material_override = material
	bulb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bulb.position = at
	add_child(bulb)
	var light := OmniLight3D.new()
	light.light_color = colour
	light.omni_range = light_range
	light.light_energy = energy
	light.shadow_enabled = false
	light.position = at
	add_child(light)
	return [light, bulb]

func _flood(at: Vector3, aim_at: Vector3, light_range: float, angle_deg: float) -> void:
	var light := SpotLight3D.new()
	light.light_color = FLOOD
	light.light_energy = 6.0
	light.spot_range = light_range
	light.spot_angle = angle_deg
	light.spot_attenuation = 0.6
	light.shadow_enabled = false
	light.position = at
	add_child(light)
	# A spot shines along its -Z.
	light.basis = Basis.looking_at(aim_at - at, Vector3.UP)
	_floods.append(light)

## Whether the floodlights are lit now.
func floods_on() -> bool:
	match flood_mode:
		FloodMode.ON:
			return true
		FloodMode.OFF:
			return false
	return _sun != null and not _sun.is_sunlit()

func status_text() -> String:
	var mode: String = FloodMode.keys()[flood_mode]
	return "LIGHTS  NAV  FLOOD %s%s" % [mode, " (ON)" if flood_mode == FloodMode.AUTO and floods_on() else ""]

func _process(delta: float) -> void:
	_time += delta
	var airborne := _aircraft == null or _aircraft.weight_on_wheels == null or not _aircraft.weight_on_wheels.on_ground()
	var phase := fmod(_time, STROBE_PERIOD_S)
	var strobe := airborne and (phase < STROBE_FLASH_S or (phase > STROBE_FLASH_S + STROBE_GAP_S and phase < 2.0 * STROBE_FLASH_S + STROBE_GAP_S))
	for lamp in _strobes:
		lamp[0].visible = strobe
		lamp[1].visible = strobe
	var beacon := fmod(_time, BEACON_PERIOD_S) < BEACON_FLASH_S
	for lamp in _beacons:
		lamp[0].visible = beacon
		lamp[1].visible = beacon
	var floods := floods_on()
	for light in _floods:
		light.visible = floods

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == TOGGLE_KEY:
		flood_mode = (flood_mode + 1) % FloodMode.size()
