class_name HelgaHeatSensors
extends Node
## Skin temperature sensors (thermocouples) where aerodynamic heating bites
## first: the nose cap, the wing leading edges, the engine inlet lips, the
## underside that takes the heat on reentry, and the control surfaces.
## Each sensor is a patch of skin heated by the air and cooled by its own
## radiation,
##
##     C dT/dt = q_air - n eps sigma (T^4 - T_air^4)
##
## with C the skin's heat capacity per square metre, eps its emissivity and
## n the faces it radiates from. The air heats it as q_air = h (T_aw - T),
## where T_aw is the temperature the air would bring an insulated skin to
## (the recovery temperature) and h depends on where the sensor is:
##  * a stagnation point (the nose, a sphere): Sutton-Graves at speed,
##    merged with the low-speed stagnation-point correlation;
##  * a leading edge (a swept cylinder; the inlet lips are unswept): the
##    same for a cylinder, falling off with the effective sweep, which the
##    angle of attack reduces;
##  * a panel: a flat plate a running length behind its leading edge,
##    laminar at low Reynolds number and turbulent above, with Eckert's
##    reference temperature, at the pressure the panel sees for how it
##    meets the flow (linear theory or Newtonian windward, an expansion
##    leeward). A control surface's panel turns with it, and being thin
##    it is heated and radiates on both faces.
## No conduction between sensors, no sun and no cooling system: the belly's
## active heat shield appears only as its material limit. A flight-test
## readout, not a structural analysis (docs/DESIGN.md).
##
## Must be a child of the aircraft's RigidBody3D, after Windscreens and
## ControlSurfaces (the window sensors go where the windows were built).

enum Kind { STAGNATION, LEADING_EDGE, PANEL }

const STEFAN_BOLTZMANN := 5.670374e-8
const CP_AIR := 1005.0
const PRANDTL := 0.71
const SUTTON_GRAVES := 1.7415e-4 ## kg^0.5/m, for air
const COLD_WALL_K := 300.0

## Skin over each sensor: the hottest it may run (C), its emissivity, and
## its heat capacity per square metre (J/(m2 K)).
const MATERIALS := {
	"UHTC": {"name": "ultra-high-temperature ceramic", "limit_c": 2000.0, "emissivity": 0.8, "capacity": 12000.0},
	"C/C": {"name": "coated carbon-carbon", "limit_c": 1650.0, "emissivity": 0.85, "capacity": 10800.0},
	"Shield": {"name": "heat shield", "limit_c": 1260.0, "emissivity": 0.9, "capacity": 10000.0},
	"Nickel": {"name": "nickel superalloy", "limit_c": 980.0, "emissivity": 0.85, "capacity": 7400.0},
	# The outer pane, 15 mm thick. Fused silica softens far hotter; the
	# limit is for the pane's seals and frame and for thermal stress.
	"Glass": {"name": "fused-silica window", "limit_c": 800.0, "emissivity": 0.9, "capacity": 24400.0},
}
## The nose tip's station: panels on the forward fuselage run from here.
const NOSE_Z := -18.29

class Sensor:
	var id: String
	var kind: Kind
	var position: Vector3 ## aircraft coordinates (aft = +Z)
	var underside := false
	var radius_m := 0.0 ## nose or leading-edge radius
	var sweep_deg := 0.0
	var normal := Vector3.DOWN ## a panel's outward normal, stowed
	var run_m := 0.0 ## a panel's distance behind its leading edge
	var surface := "" ## the control surface a panel is on
	var faces := 1
	var material: String
	var limit_c: float
	var emissivity: float
	var capacity: float
	var temperature_k := 288.15
	var peak_k := 288.15
	var heat_flux := 0.0 ## W/m2 the air is putting in now
	func temperature_c() -> float:
		return temperature_k - 273.15
	func peak_c() -> float:
		return peak_k - 273.15
	## Share of the material's limit, in degrees Celsius.
	func fraction() -> float:
		return temperature_c() / limit_c
	func peak_fraction() -> float:
		return peak_c() / limit_c

var sensors: Array[Sensor] = []
var mach := 0.0
var dynamic_pressure_pa := 0.0
var air_temperature_k := 288.15
var total_temperature_k := 288.15

var _body: RigidBody3D
var _aerodynamics: HelgaAerodynamics
var _surfaces: HelgaControlSurfaces

func _ready() -> void:
	_body = get_parent() as RigidBody3D
	if _body != null:
		_aerodynamics = _body.get_node_or_null("Aerodynamics") as HelgaAerodynamics
		_surfaces = _body.get_node_or_null("ControlSurfaces") as HelgaControlSurfaces
	_define()
	var ambient := HelgaStandardAtmosphere.temperature_k(_body.global_position.y if _body != null else 0.0)
	for s in sensors:
		s.temperature_k = ambient
		s.peak_k = ambient

## Positions are on the model as built (see docs/DESIGN.md): the nose tip at
## station -18.3, the strake's leading edge swept 67 degrees from the wing
## root to the kink at x 7.62, the outer leading edge 45 degrees, the flat
## belly at y -1.15.
func _define() -> void:
	_add(Kind.STAGNATION, "NOSE", Vector3(0.0, -0.9, -18.25), "UHTC", {"radius": 0.3})
	for side in [-1, 1]:
		var tag := " L" if side < 0 else " R"
		var surface_side := "Left" if side < 0 else "Right"
		_add(Kind.LEADING_EDGE, "STRAKE" + tag, Vector3(5.3 * side, -0.7, 3.97), "C/C", {"radius": 0.06, "sweep": 67.0})
		_add(Kind.LEADING_EDGE, "WING LE" + tag, Vector3(12.0 * side, -0.6, 13.83), "C/C", {"radius": 0.04, "sweep": 45.0})
		# The lip of the outer engine's inlet.
		_add(Kind.LEADING_EDGE, "INLET" + tag, Vector3(6.55 * side, 1.25, 12.05), "UHTC", {"radius": 0.03, "sweep": 0.0})
		_add(Kind.PANEL, "WING LOWER" + tag, Vector3(9.0 * side, -0.75, 16.0), "Shield", {"run": 5.2, "underside": true})
		# Control-surface sensors sit just behind the hinge line.
		_add(Kind.PANEL, "FLAPERON" + tag, Vector3(12.6 * side, -0.6, 18.75), "Nickel",
				{"run": 4.3, "surface": "FlaperonOuter" + surface_side, "faces": 2})
		_add(Kind.PANEL, "FLAP" + tag, Vector3(5.3 * side, -0.75, 18.9), "Nickel",
				{"run": 14.9, "surface": "PlainFlap" + surface_side, "faces": 2})
	_add(Kind.PANEL, "BELLY FWD", Vector3(0.0, -1.15, -10.0), "Shield", {"run": 8.3, "underside": true})
	_add(Kind.PANEL, "BELLY AFT", Vector3(0.0, -1.15, 8.0), "Shield", {"run": 26.3, "underside": true})
	_add(Kind.PANEL, "SPINE", Vector3(0.0, 2.6, -2.0), "Nickel", {"run": 16.3, "normal": Vector3.UP})
	# The center tail sits in the boundary layer grown along the fuselage.
	_add(Kind.PANEL, "TAIL", Vector3(0.0, -0.7, 19.3), "Nickel", {"run": 37.6, "surface": "CenterTail", "faces": 2})
	# One in the middle of each cockpit window, facing the way the glass faces.
	var windscreens: HelgaWindscreens = _body.get_node_or_null("Windscreens") if _body != null else null
	if windscreens != null:
		for window in windscreens.windows:
			var middle: Vector3 = window["center"]
			_add(Kind.PANEL, "WINDOW L" if window["side"] < 0 else "WINDOW R", middle, "Glass",
					{"run": middle.z - NOSE_Z, "normal": window["normal"]})

func _add(kind: Kind, id: String, at: Vector3, material: String, options: Dictionary) -> void:
	var s := Sensor.new()
	s.id = id
	s.kind = kind
	s.position = at
	s.material = material
	var m: Dictionary = MATERIALS[material]
	s.limit_c = m["limit_c"]
	s.emissivity = m["emissivity"]
	s.capacity = m["capacity"]
	s.radius_m = options.get("radius", 0.0)
	s.sweep_deg = options.get("sweep", 0.0)
	s.run_m = options.get("run", 0.0)
	s.normal = options.get("normal", Vector3.DOWN)
	s.surface = options.get("surface", "")
	s.faces = options.get("faces", 1)
	s.underside = options.get("underside", false)
	sensors.append(s)

func find(id: String) -> Sensor:
	for s in sensors:
		if s.id == id:
			return s
	return null

## The hottest sensor now.
func hottest() -> Sensor:
	var best: Sensor = null
	for s in sensors:
		if best == null or s.temperature_k > best.temperature_k:
			best = s
	return best

## The sensor with the least margin to its material's limit now, and the
## one that has come nearest its limit this flight.
func nearest_limit() -> Sensor:
	var best: Sensor = null
	for s in sensors:
		if best == null or s.fraction() > best.fraction():
			best = s
	return best

func nearest_limit_peak() -> Sensor:
	var best: Sensor = null
	for s in sensors:
		if best == null or s.peak_fraction() > best.peak_fraction():
			best = s
	return best

func reset_peaks() -> void:
	for s in sensors:
		s.peak_k = s.temperature_k

func _physics_process(delta: float) -> void:
	if _body == null:
		return
	var altitude := _body.global_position.y
	var density: float = _aerodynamics.get_air_density() if _aerodynamics != null else 1.225
	step(_body.global_transform.basis.inverse() * _body.linear_velocity, altitude, density, delta)

## Advances every sensor by delta seconds for the aircraft flying at this
## velocity (in its own coordinates) through air of this density at this
## altitude.
func step(velocity: Vector3, altitude: float, density: float, delta: float) -> void:
	air_temperature_k = HelgaStandardAtmosphere.temperature_k(altitude)
	var speed := velocity.length()
	mach = speed / HelgaStandardAtmosphere.speed_of_sound(altitude)
	dynamic_pressure_pa = 0.5 * density * speed * speed
	total_temperature_k = air_temperature_k + speed * speed / (2.0 * CP_AIR)
	# The air as the aircraft sees it, and the angle of attack.
	var flow := -velocity / speed if speed > 0.5 else Vector3.BACK
	var alpha := atan2(-velocity.y, -velocity.z) if speed > 0.5 else 0.0
	var air := {"density": density, "speed": speed, "t": air_temperature_k, "mach": mach}
	for s in sensors:
		var q := 0.0
		match s.kind:
			Kind.STAGNATION:
				q = stagnation_h(air, s.radius_m, true) * (total_temperature_k - s.temperature_k)
			Kind.LEADING_EDGE:
				var sweep := asin(clampf(sin(deg_to_rad(s.sweep_deg)) * cos(alpha), -1.0, 1.0))
				var t_aw := air_temperature_k * (1.0 + 0.2 * mach * mach * (0.85 + 0.15 * cos(sweep) * cos(sweep)))
				q = stagnation_h(air, s.radius_m, false) * pow(cos(sweep), 1.2) * (t_aw - s.temperature_k)
			Kind.PANEL:
				var lower := s.normal
				var upper := -s.normal
				if s.surface != "" and _surfaces != null:
					var surface := _surfaces.find_surface(s.surface)
					if surface != null:
						# Positive is trailing edge down; a clamshell's upper leaf
						# is the first.
						lower = Basis(Vector3.RIGHT, deg_to_rad(surface.angle[surface.angle.size() - 1])) * s.normal
						upper = Basis(Vector3.RIGHT, deg_to_rad(surface.angle[0])) * -s.normal
				q = panel_flux(air, flow, lower, s.run_m, s.temperature_k)
				if s.faces > 1:
					q += panel_flux(air, flow, upper, s.run_m, s.temperature_k)
		s.heat_flux = q
		var surroundings := air_temperature_k
		var radiated := s.faces * s.emissivity * STEFAN_BOLTZMANN * (pow(s.temperature_k, 4.0) - pow(surroundings, 4.0))
		s.temperature_k += (q - radiated) / s.capacity * delta
		s.peak_k = maxf(s.peak_k, s.temperature_k)

## Dynamic viscosity of air, Sutherland's law.
static func viscosity(t: float) -> float:
	return 1.458e-6 * pow(t, 1.5) / (t + 110.4)

## Heat transfer coefficient (W/(m2 K)) at the stagnation point of a sphere,
## or along the stagnation line of an unswept cylinder, of this radius: the
## low-speed correlation (Nu = 1.32 or 1.14 Re^0.5 Pr^0.4) merged with
## Sutton-Graves, whose cold-wall flux is turned into a coefficient on the
## cold-wall temperature difference.
static func stagnation_h(air: Dictionary, radius: float, sphere: bool) -> float:
	var density: float = air["density"]
	var speed: float = air["speed"]
	var t: float = air["t"]
	if speed < 0.1 or density <= 0.0:
		return 0.0
	var mu := viscosity(t)
	var conductivity := mu * CP_AIR / PRANDTL
	var diameter := 2.0 * radius
	var reynolds := density * speed * diameter / mu
	var h_low := (1.32 if sphere else 1.14) * sqrt(reynolds) * pow(PRANDTL, 0.4) * conductivity / diameter
	var cold_flux := SUTTON_GRAVES * sqrt(density / radius) * pow(speed, 3.0) * (1.0 if sphere else 0.7071)
	var t_total := t + speed * speed / (2.0 * CP_AIR)
	var h_fast := cold_flux / maxf(t_total - COLD_WALL_K, 100.0)
	return sqrt(h_low * h_low + h_fast * h_fast)

## Heat flux (W/m2) into one face of a panel with this outward normal, a run
## behind its leading edge, at this wall temperature.
static func panel_flux(air: Dictionary, flow: Vector3, normal: Vector3, run: float, t_wall: float) -> float:
	var density: float = air["density"]
	var speed: float = air["speed"]
	var t: float = air["t"]
	var mach_: float = air["mach"]
	if speed < 0.5 or density <= 0.0:
		return 0.0
	# How steeply the face meets the air: positive windward.
	var theta := asin(clampf(-normal.dot(flow), -1.0, 1.0))
	var m2 := mach_ * mach_
	var linear := 2.0 * theta / sqrt(maxf(m2 - 1.0, 1.0))
	var pressure_coefficient: float
	if theta >= 0.0:
		pressure_coefficient = maxf(2.0 * sin(theta) * sin(theta), linear)
	else:
		pressure_coefficient = maxf(linear, -0.9 / (0.7 * maxf(m2, 0.01)))
	var p_ratio := maxf(1.0 + 0.7 * m2 * pressure_coefficient, 0.05)
	# The air at the edge of the boundary layer: compressed or expanded
	# isentropically from the free stream, its total temperature kept.
	var t_edge := t * pow(p_ratio, 0.4 / 1.4)
	var u_edge := sqrt(maxf(speed * speed - 2.0 * CP_AIR * (t_edge - t), 1.0))
	var rho_edge := density * pow(p_ratio, 1.0 / 1.4)
	var m_edge2 := u_edge * u_edge / (HelgaStandardAtmosphere.GAMMA * HelgaStandardAtmosphere.GAS_CONSTANT * t_edge)
	# Eckert's reference temperature for the boundary layer's properties.
	var t_ref := t_edge * (1.0 + 0.032 * m_edge2 + 0.58 * (t_wall / t_edge - 1.0))
	var rho_ref := rho_edge * t_edge / t_ref
	var reynolds := rho_ref * u_edge * run / viscosity(t_ref)
	if reynolds < 1.0:
		return 0.0
	# Laminar below a Reynolds number of about 3e5, turbulent above 3e6.
	var turbulent := clampf((log(reynolds) / log(10.0) - 5.5) / 1.0, 0.0, 1.0)
	var stanton := lerpf(0.332 / sqrt(reynolds), 0.0296 * pow(reynolds, -0.2), turbulent) * pow(PRANDTL, -2.0 / 3.0)
	var recovery := lerpf(0.85, 0.89, turbulent)
	var t_recovery := t_edge * (1.0 + recovery * 0.2 * m_edge2)
	return stanton * rho_ref * u_edge * CP_AIR * (t_recovery - t_wall)
