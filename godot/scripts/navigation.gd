class_name HelgaNavigation
extends RefCounted
## Where the runway is and how to find it, for the compass and the HSI.
##
## The aircraft starts on Runway 27, pointing along -Z, so -Z reads 270 on the
## compass: +X is north and +Z is east. The runway is centred on the world
## origin (see floating_origin.gd for world coordinates). Runway 27 is landed
## on westward: the threshold is at the east end, the glide path is 3 degrees
## down to an aiming point past it, and the localizer sits at the far end.

const RUNWAY_NAME := "27"
const RUNWAY_HEADING_DEG := 270.0
const RUNWAY_LENGTH_M := 3000.0
const AIM_POINT_M := 300.0 ## past the threshold
const GLIDE_PATH_DEG := 3.0
## The aircraft origin's height with the wheels on the runway.
const ORIGIN_HEIGHT_M := 3.2
## Full-scale deflection, either side of the needle's center.
const LOCALIZER_FULL_DEG := 2.5
const GLIDESLOPE_FULL_DEG := 0.7
## On the field itself there is no bearing to it worth showing.
const FIELD_BEARING_MIN_M := 100.0
## The glide path is only shown this close in, and roughly on the localizer.
const GLIDESLOPE_RANGE_M := 30000.0
const GLIDESLOPE_SECTOR_DEG := 8.0

## Compass bearing, 0 to 360, of a direction in the scene.
static func compass_deg(direction: Vector3) -> float:
	return fposmod(rad_to_deg(atan2(direction.x, -direction.z)) + RUNWAY_HEADING_DEG, 360.0)

## A bearing as pilots say it: 001 to 360, never 000.
static func bearing_text(degrees: float) -> String:
	var whole := posmod(roundi(degrees), 360)
	return "%03d" % (360 if whole == 0 else whole)

## Everything the instruments need at a world position:
##  field_bearing_deg, field_distance_m: to the middle of the field;
##  localizer_deg: positive right of the runway's centreline, as flown on 270;
##  to_field: true when flying 270 would take you toward the field;
##  glideslope_valid, glideslope_deg: positive above the 3 degree path.
static func solve(world_position: Vector3) -> Dictionary:
	var to_field := Vector3(-world_position.x, 0.0, -world_position.z)
	var half := RUNWAY_LENGTH_M / 2.0
	var from_localizer := absf(world_position.z + half)
	var localizer := rad_to_deg(atan2(world_position.x, maxf(from_localizer, 1.0)))
	var to_aim := world_position.z - (half - AIM_POINT_M)
	var height := world_position.y - ORIGIN_HEIGHT_M
	var glide_valid := to_aim > 0.0 and to_aim < GLIDESLOPE_RANGE_M and absf(localizer) < GLIDESLOPE_SECTOR_DEG
	return {
		"field_bearing_deg": compass_deg(to_field),
		"field_distance_m": to_field.length(),
		"localizer_deg": localizer,
		"to_field": world_position.z > 0.0,
		"glideslope_valid": glide_valid,
		"glideslope_deg": rad_to_deg(atan2(height, to_aim)) - GLIDE_PATH_DEG if glide_valid else 0.0,
	}
