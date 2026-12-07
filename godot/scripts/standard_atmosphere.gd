class_name HelgaStandardAtmosphere
extends RefCounted
## Air temperature and speed of sound by altitude, from the International
## Standard Atmosphere: 288 K (15 C) at sea level, 216.65 K from 11 to
## 20 km, then warming again to 270.65 K at 47 km (held constant above).
## The flight model's own air density is an exponential atmosphere
## (aerodynamics.cpp); this gives the temperature for Mach number and
## aerodynamic heating.

const GAMMA := 1.4
const GAS_CONSTANT := 287.05 ## J/(kg K), dry air

## Static air temperature, kelvin, at an altitude in metres.
static func temperature_k(altitude: float) -> float:
	var h := maxf(altitude, 0.0)
	if h < 11000.0:
		return 288.15 - 0.0065 * h
	if h < 20000.0:
		return 216.65
	if h < 32000.0:
		return 216.65 + 0.001 * (h - 20000.0)
	if h < 47000.0:
		return 228.65 + 0.0028 * (h - 32000.0)
	return 270.65

static func speed_of_sound(altitude: float) -> float:
	return sqrt(GAMMA * GAS_CONSTANT * temperature_k(altitude))
