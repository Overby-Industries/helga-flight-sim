class_name HelgaRunway
extends MeshInstance3D
## Concrete Runway 27/09, laid on the flat ground where navigation.gd puts
## it: centred on the world origin, along -Z (270). One strip with its slabs
## and markings painted into the texture, so they can't flicker against the
## surface. Looks only: the wheels still roll on the terrain collision at
## y = 0. Must be a child of a node the floating origin moves (Ground).

const WIDTH_M := 60.0
const SURFACE_Y_M := 0.05 ## just above the ground, clear of depth fighting
const PIXEL_ACROSS_M := 0.25
const PIXEL_ALONG_M := 0.5
const SLAB_M := 7.5 ## concrete slabs, across and along
const CONCRETE := Color(0.60, 0.59, 0.55)
const JOINT := Color(0.38, 0.37, 0.35)
const PAINT := Color(0.96, 0.96, 0.93)
## White paint is edged in black on concrete, so that it stands out.
const EDGE := Color(0.07, 0.07, 0.07)
const EDGE_M := 0.5
const OPPOSITE_NAME := "09"

## Number strokes in a 6 x 18 m box, as [u0, u1, v0, v1]: u runs to the
## right of a pilot landing at that end, v away from the end.
const DIGIT_WIDTH_M := 6.0
const SEGMENTS := {
	"top": [0.0, 6.0, 15.5, 18.0],
	"middle": [0.0, 6.0, 7.75, 10.25],
	"bottom": [0.0, 6.0, 0.0, 2.5],
	"upper_left": [0.0, 1.6, 7.75, 18.0],
	"upper_right": [4.4, 6.0, 7.75, 18.0],
	"lower_left": [0.0, 1.6, 0.0, 10.25],
	"lower_right": [4.4, 6.0, 0.0, 10.25],
}
const DIGITS := {
	"0": ["top", "bottom", "upper_left", "upper_right", "lower_left", "lower_right"],
	"2": ["top", "upper_right", "middle", "lower_left", "bottom"],
	"7": ["top"], # and a slanted leg, added separately
	"9": ["top", "middle", "bottom", "upper_left", "upper_right", "lower_right"],
}

var _image: Image
var _marks: Array[Rect2] = [] ## painted markings, as (x, z) rectangles

func _ready() -> void:
	_image = Image.create(int(WIDTH_M / PIXEL_ACROSS_M),
			int(HelgaNavigation.RUNWAY_LENGTH_M / PIXEL_ALONG_M), false, Image.FORMAT_RGB8)
	_pour_concrete()
	_lay_out_markings()
	# All the black edges first, so no edge cuts into a neighbouring marking.
	for mark in _marks:
		_fill(mark.grow(EDGE_M), EDGE)
	for mark in _marks:
		_fill(mark, PAINT)
	_image.generate_mipmaps()
	mesh = _strip()
	var material := StandardMaterial3D.new()
	material.albedo_texture = ImageTexture.create_from_image(_image)
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	material.texture_repeat = false
	material.roughness = 0.95
	material_override = material
	_image = null
	_marks.clear()

## Slabs of slightly different shades, their joints, and the rubber left in
## the touchdown zones.
func _pour_concrete() -> void:
	var half := HelgaNavigation.RUNWAY_LENGTH_M / 2.0
	var edge := WIDTH_M / 2.0
	var random := RandomNumberGenerator.new()
	random.seed = 27 # the same runway every time
	_image.fill(CONCRETE)
	var across := int(WIDTH_M / SLAB_M)
	var along := int(HelgaNavigation.RUNWAY_LENGTH_M / SLAB_M)
	for i in across:
		for k in along:
			var shade := random.randf_range(-0.035, 0.035)
			_fill(Rect2(-edge + i * SLAB_M, -half + k * SLAB_M, SLAB_M, SLAB_M),
					Color(CONCRETE.r + shade, CONCRETE.g + shade, CONCRETE.b + shade))
	for i in range(1, across):
		_fill(Rect2(-edge + i * SLAB_M, -half, PIXEL_ACROSS_M, HelgaNavigation.RUNWAY_LENGTH_M), JOINT)
	for k in range(1, along):
		_fill(Rect2(-edge, -half + k * SLAB_M, WIDTH_M, PIXEL_ALONG_M), JOINT)
	for end in [-1.0, 1.0]:
		for streak in 260:
			# Main wheel tracks, densest around the aiming point.
			var x := random.randfn(0.0, 3.5)
			var s := clampf(random.randfn(420.0, 140.0), 150.0, 800.0)
			var length := random.randf_range(6.0, 30.0)
			var dark := random.randf_range(0.55, 0.8)
			_fill(Rect2(x, end * (half - s) - length / 2.0, random.randf_range(0.25, 0.6), length),
					Color(CONCRETE.r * dark, CONCRETE.g * dark, CONCRETE.b * dark))

func _lay_out_markings() -> void:
	var half := HelgaNavigation.RUNWAY_LENGTH_M / 2.0
	var edge := WIDTH_M / 2.0
	for side in [-1.0, 1.0]:
		_mark(side * (edge - 1.5), side * (edge - 0.6), -half + EDGE_M, half - EDGE_M)
	var z := -half + 78.0
	while z < half - 78.0:
		_mark(-0.45, 0.45, z, minf(z + 30.0, half - 78.0))
		z += 50.0
	_lay_out_end(1.0, HelgaNavigation.RUNWAY_NAME)
	_lay_out_end(-1.0, OPPOSITE_NAME)

## The markings of one end: end is 1 for the east end (27), -1 for the west.
func _lay_out_end(end: float, number: String) -> void:
	for side in [-1.0, 1.0]:
		# Threshold stripes, eight a side.
		for i in 8:
			var inner := 1.8 + i * 3.5
			_end_mark(end, side * inner, side * (inner + 1.75), 6.0, 36.0)
		# Aiming point, where the glide path comes down.
		_end_mark(end, side * 9.0, side * 18.0, HelgaNavigation.AIM_POINT_M, HelgaNavigation.AIM_POINT_M + 45.0)
		# Touchdown zone bars: distance past the threshold, and bars a side.
		for zone: Vector2 in [Vector2(150, 3), Vector2(450, 2), Vector2(600, 2), Vector2(750, 1), Vector2(900, 1)]:
			for i in int(zone.y):
				var inner := 11.0 + i * 3.3
				_end_mark(end, side * inner, side * (inner + 1.8), zone.x, zone.x + 22.5)
	for i in number.length():
		var left := -DIGIT_WIDTH_M - 1.5 + i * (DIGIT_WIDTH_M + 3.0)
		_lay_out_digit(end, number[i], left, 48.0)

func _lay_out_digit(end: float, digit: String, left: float, from_threshold: float) -> void:
	for segment: String in DIGITS[digit]:
		var box: Array = SEGMENTS[segment]
		_end_mark(end, left + box[0], left + box[1], from_threshold + box[2], from_threshold + box[3])
	if digit == "7":
		for k in 31:
			var v := k * 0.5
			var u := 1.2 + 3.2 * v / 15.5
			_end_mark(end, left + u, left + u + 1.6, from_threshold + v, from_threshold + v + 0.5)

## A marking placed from one end: right_0..right_1 across, to the right of a
## pilot landing there, and s0..s1 along, past that end's threshold.
func _end_mark(end: float, right_0: float, right_1: float, s0: float, s1: float) -> void:
	var half := HelgaNavigation.RUNWAY_LENGTH_M / 2.0
	_mark(end * right_0, end * right_1, end * (half - s0), end * (half - s1))

## A marking in runway coordinates (x across, z along), either way round.
func _mark(x0: float, x1: float, z0: float, z1: float) -> void:
	_marks.append(Rect2(x0, z0, x1 - x0, z1 - z0).abs())

## Paints an (x, z) rectangle into the texture.
func _fill(area: Rect2, color: Color) -> void:
	var left := (area.position.x + WIDTH_M / 2.0) / PIXEL_ACROSS_M
	var top := (area.position.y + HelgaNavigation.RUNWAY_LENGTH_M / 2.0) / PIXEL_ALONG_M
	_image.fill_rect(Rect2i(roundi(left), roundi(top),
			maxi(roundi(area.size.x / PIXEL_ACROSS_M), 1),
			maxi(roundi(area.size.y / PIXEL_ALONG_M), 1)), color)

func _strip() -> ArrayMesh:
	var half := HelgaNavigation.RUNWAY_LENGTH_M / 2.0
	var edge := WIDTH_M / 2.0
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	# [x, z, u, v], wound to face up.
	var corners := [[-edge, -half, 0.0, 0.0], [edge, -half, 1.0, 0.0], [edge, half, 1.0, 1.0], [-edge, half, 0.0, 1.0]]
	for i in [0, 1, 2, 0, 2, 3]:
		var c: Array = corners[i]
		tool.set_normal(Vector3.UP)
		tool.set_uv(Vector2(c[2], c[3]))
		tool.add_vertex(Vector3(c[0], SURFACE_Y_M, c[1]))
	return tool.commit()
