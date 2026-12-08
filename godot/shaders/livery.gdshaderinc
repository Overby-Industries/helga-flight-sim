// Helga's livery, after the Space Shuttle orbiter's thermal protection:
//   - white on top, where reentry heats the skin least: quilted blankets,
//     with white tiles along the forward fuselage's sides;
//   - black tiles underneath, where it heats most, with the black wrapping up
//     to the chine;
//   - dark grey carbon-carbon on the nose cap and the wing's leading edges,
//     the hottest places of all.
// The hull's shader (windscreens.gd) adds black tiles framing the cockpit
// windows; every other skin panel uses livery.gdshader.
//
// Positions and normals are in aircraft space (x right, y up, -z forward,
// metres), worked out from each panel's resting place, so a deflected
// control surface or an open gear door carries its pattern with it.

#ifndef HELGA_LIVERY_INC
#define HELGA_LIVERY_INC

// The nose cap's tip, as the NOSE heat sensor has it.
const vec3 LIVERY_NOSE_TIP = vec3(0.0, -0.85, -18.29);
const float LIVERY_NOSE_CAP_RADIUS = 0.78;
// Black where the skin faces at least this far down.
const float LIVERY_CHINE = 0.12;
// And on the fuselage's sides below the chine line, which runs along at the
// wing root's leading edge and sweeps up over the chin toward the nose cap.
const float LIVERY_CHINE_Y_AFT = -0.80;
const float LIVERY_CHINE_Y_NOSE = -0.40;
// The carbon-carbon band along the wing's leading edge, measured aft, and
// the black tiles behind it, which wrap over onto the wing's top.
const float LIVERY_EDGE_BAND = 0.45;
const float LIVERY_EDGE_TILES = 1.6;

// Linear albedos.
const vec3 LIVERY_BLANKET = vec3(0.78, 0.78, 0.74);
const vec3 LIVERY_WHITE_TILE = vec3(0.84, 0.84, 0.82);
const vec3 LIVERY_BLACK_TILE = vec3(0.020, 0.020, 0.022);
const vec3 LIVERY_CARBON = vec3(0.075, 0.075, 0.08);

float livery_hash(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// The wing's leading edge: its station z at span |x| (aircraft space), along
// the strake inboard of the crank at 7.62 m and the outer panel beyond it.
float livery_leading_edge_z(float span) {
	return span < 7.62 ? -1.22 + 2.36 * (span - 3.1) : 9.45 + (span - 7.62);
}

// Tile coordinates on whichever plane a surface mostly faces: the belly and
// the top in plan, the sides in profile, the rest from the front.
vec2 livery_tile_plane(vec3 p, vec3 n) {
	vec3 a = abs(n);
	if (a.y >= a.x && a.y >= a.z) {
		return p.xz;
	}
	if (a.x >= a.z) {
		return p.zy;
	}
	return p.xy;
}

// A grid of tiles `size` metres square with `gap` metre joints: x is the
// tile's own random shade, y how much of this pixel is joint. Joints fade out
// where a tile is only a few pixels across, so the grid never shimmers.
vec2 livery_tiles(vec2 uv, float size, float gap) {
	vec2 g = uv / size;
	vec2 cell = floor(g);
	vec2 f = g - cell;
	vec2 fw = max(fwidth(g), vec2(1e-5));
	vec2 edge = min(f, 1.0 - f);
	float half_joint = 0.5 * gap / size;
	vec2 joint = 1.0 - smoothstep(vec2(half_joint) - fw, vec2(half_joint) + fw, edge);
	float visible = 1.0 - smoothstep(0.12, 0.3, max(fw.x, fw.y));
	return vec2(livery_hash(cell), max(joint.x, joint.y) * visible);
}

// The livery at a point on the skin. `framed` forces black tiles (the
// window frames).
void livery(vec3 p, vec3 n, float framed, out vec3 albedo, out float roughness) {
	n = normalize(n);
	vec2 uv = livery_tile_plane(p, n);

	float down = -n.y;
	float soft = max(fwidth(down), 0.01);
	float black = max(smoothstep(LIVERY_CHINE - soft, LIVERY_CHINE + soft, down), framed);
	float span = abs(p.x);
	float aft_of_edge = p.z - livery_leading_edge_z(span);
	float on_wing = step(3.2, span) * (1.0 - step(0.4, p.y));
	black = max(black, on_wing * step(-0.3, aft_of_edge) * (1.0 - smoothstep(LIVERY_EDGE_TILES - 0.02, LIVERY_EDGE_TILES, aft_of_edge)));
	float chine_y = mix(LIVERY_CHINE_Y_AFT, LIVERY_CHINE_Y_NOSE, smoothstep(-8.0, -17.0, p.z));
	float y_soft = max(fwidth(p.y), 0.004);
	black = max(black, (1.0 - step(3.9, span)) * (1.0 - smoothstep(chine_y - y_soft, chine_y + y_soft, p.y)));

	// Black tiles, 15 cm: each a slightly different black, a few replaced
	// ones lighter, the joints' filler a little greyer.
	vec2 bt = livery_tiles(uv, 0.152, 0.005);
	vec3 black_tiles = LIVERY_BLACK_TILE * (0.7 + 0.6 * bt.x);
	black_tiles = mix(black_tiles, LIVERY_BLACK_TILE * 2.6, step(0.985, bt.x));
	black_tiles = mix(black_tiles, vec3(0.045), bt.y * 0.8);

	// White tiles, 20 cm, on the fuselage's sides; blankets, quilted in
	// 90 cm panels, everywhere else on top.
	vec2 wt = livery_tiles(uv, 0.203, 0.005);
	vec3 white_tiles = LIVERY_WHITE_TILE * (0.96 + 0.06 * wt.x);
	white_tiles = mix(white_tiles, LIVERY_WHITE_TILE * 0.6, wt.y);
	vec2 bk = livery_tiles(uv, 0.9, 0.008);
	vec3 blankets = LIVERY_BLANKET * (0.95 + 0.08 * bk.x);
	blankets = mix(blankets, LIVERY_BLANKET * 0.72, bk.y * 0.7);
	float sides = smoothstep(0.55, 0.65, abs(n.x)) * (1.0 - step(3.9, abs(p.x)));
	vec3 white = mix(blankets, white_tiles, sides);

	// Carbon-carbon: the nose cap, and a band along the wing's leading edges.
	float cap = 1.0 - smoothstep(LIVERY_NOSE_CAP_RADIUS - 0.03, LIVERY_NOSE_CAP_RADIUS, distance(p, LIVERY_NOSE_TIP));
	float band = on_wing * step(-0.3, aft_of_edge) * (1.0 - smoothstep(LIVERY_EDGE_BAND - 0.02, LIVERY_EDGE_BAND, aft_of_edge));
	float carbon = max(cap, band);

	albedo = mix(white, black_tiles, black);
	roughness = mix(mix(0.85, 0.7, sides), 0.6, black);
	albedo = mix(albedo, LIVERY_CARBON * (0.9 + 0.2 * bt.x), carbon);
	roughness = mix(roughness, 0.55, carbon);
}

#endif
