// The sky over Helga, and the whole planet below it.
//
// Every pixel of sky casts a ray from the camera. Rays that reach the ground
// see the planet's surface (sea, land, clouds, the sun's glint off the water)
// through the air in between; rays that miss it see the scattered blue of the
// sky, thinning to black with altitude, then the sun's disc and the stars.
// So the horizon dips and curves as Helga climbs, the planet becomes a ball
// with a thin blue limb from orbit, and stars only ever show above that limb.
//
// The terrain (terrain.gdshader) covers the ground near the aircraft; this
// draws everything past it, with the same colours and haze (planet.gdshaderinc).
shader_type sky;
render_mode use_half_res_pass;

#include "res://shaders/planet.gdshaderinc"

// The sun's disc, as a multiple of its true size (0.53 degrees across).
uniform float sun_disc_scale = 1.5;
uniform float star_gain = 1.0;

// A direction in the stars' frame. The sky turns overhead as the aircraft
// travels around the planet: one full turn per circumference flown, as in
// orbit.
vec3 inertial_direction(vec3 dir, vec2 world) {
	vec2 w = world - PLANET_CIRCUMFERENCE * round(world / PLANET_CIRCUMFERENCE);
	float d = length(w);
	if (d < 1.0) {
		return dir;
	}
	vec3 axis = vec3(w.y, 0.0, -w.x) / d; // up x the way travelled
	float angle = d / PLANET_R;
	return dir * cos(angle) + cross(axis, dir) * sin(angle) + axis * dot(axis, dir) * (1.0 - cos(angle));
}

float value_noise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash33(i).x;
	float b = hash33(i + vec3(1.0, 0.0, 0.0)).x;
	float c = hash33(i + vec3(0.0, 1.0, 0.0)).x;
	float d = hash33(i + vec3(1.0, 1.0, 0.0)).x;
	float e = hash33(i + vec3(0.0, 0.0, 1.0)).x;
	float g = hash33(i + vec3(1.0, 0.0, 1.0)).x;
	float h = hash33(i + vec3(0.0, 1.0, 1.0)).x;
	float k = hash33(i + vec3(1.0, 1.0, 1.0)).x;
	return mix(mix(mix(a, b, f.x), mix(c, d, f.x), f.y), mix(mix(e, g, f.x), mix(h, k, f.x), f.y), f.z);
}

// One layer of stars: at most one per cell of a cube wrapped around the
// sky, `cells` to a face edge. Each is a point about a pixel across (px is a
// pixel's width in radians), so stars stay sharp at any zoom.
vec3 star_layer(vec3 d, float cells, float chance, float px, float seed, float gain) {
	vec3 a = abs(d);
	vec2 uv;
	float face;
	if (a.x >= a.y && a.x >= a.z) {
		face = d.x > 0.0 ? 0.0 : 1.0;
		uv = d.yz / a.x;
	} else if (a.y >= a.z) {
		face = d.y > 0.0 ? 2.0 : 3.0;
		uv = d.xz / a.y;
	} else {
		face = d.z > 0.0 ? 4.0 : 5.0;
		uv = d.xy / a.z;
	}
	vec2 cell = floor((uv * 0.5 + 0.5) * cells);
	vec3 h = hash33(vec3(cell, face * 17.0 + seed));
	// Cells near a cube corner cover less sky: fewer stars there, so they're
	// spread evenly.
	vec2 middle = (cell + 0.5) / cells * 2.0 - 1.0;
	if (h.x > chance * pow(1.0 + dot(middle, middle), -1.5)) {
		return vec3(0.0);
	}
	// Kept away from the cell's edges, so a star never straddles two cells.
	vec2 at = (cell + 0.25 + 0.5 * h.yz) / cells * 2.0 - 1.0;
	vec3 s;
	if (face < 1.5) {
		s = vec3(face < 0.5 ? 1.0 : -1.0, at.x, at.y);
	} else if (face < 3.5) {
		s = vec3(at.x, face < 2.5 ? 1.0 : -1.0, at.y);
	} else {
		s = vec3(at.x, at.y, face < 4.5 ? 1.0 : -1.0);
	}
	s = normalize(s);
	vec3 h2 = hash33(vec3(cell.yx + 0.5, face + seed * 3.1));
	// Mostly faint, a few bright: roughly how star counts grow with magnitude.
	float brightness = gain * (0.10 + 0.55 * pow(h2.x, 3.0) + 3.5 * pow(h2.x, 16.0));
	float radius = px * (0.7 + 0.35 * min(brightness, 2.0));
	float dist = length(d - s);
	vec3 tint = mix(vec3(0.78, 0.86, 1.0), vec3(1.0, 0.84, 0.66), h2.y);
	tint = mix(vec3(1.0), tint, 0.55 + 0.45 * h2.z);
	return tint * brightness * exp(-dist * dist / (radius * radius));
}

vec3 starfield(vec3 d, float px) {
	vec3 pole = normalize(vec3(0.30, 0.62, -0.72));
	float band = exp(-pow(dot(d, pole) / 0.22, 2.0));
	vec3 stars = star_layer(d, 64.0, 0.55, px, 0.0, 1.0);
	stars += star_layer(d, 150.0, 0.15 + 0.5 * band, px, 7.0, 0.4);
	// The Milky Way: a faint, patchy glow along the galactic plane, split by
	// dark dust lanes.
	if (band < 0.01) {
		return stars;
	}
	float n = 0.6 * value_noise3(d * 7.0) + 0.4 * value_noise3(d * 19.0);
	float lanes = smoothstep(0.5, 0.8, value_noise3(d * 11.0 + 3.0));
	vec3 glow = vec3(0.80, 0.82, 0.95) * band * (0.2 + 0.8 * n) * (1.0 - 0.6 * lanes * band) * 0.014;
	return stars + glow;
}

// The sky and the planet in one direction: everything but the sun's disc and
// the stars. `cheap` is for the reflection and ambient cubemap: fewer
// samples and octaves, no clouds or glint.
vec3 sky_and_planet(vec3 dir, vec3 sun, float alt, vec2 camera_world, vec3 balance, bool cheap) {
	int steps = cheap ? 8 : 20;
	int octaves = cheap ? 3 : 7;
	float t_ground = ground_hit(alt, dir);
	vec2 span = atmosphere_span(alt, dir, t_ground);
	vec3 transmittance = vec3(1.0);
	vec3 inscatter = vec3(0.0);
	if (span.y > span.x) {
		inscatter = scatter(alt, dir, span.x, span.y, sun, steps, t_ground > 0.0, transmittance) * balance * SKY_GAIN;
	}
	if (t_ground <= 0.0) {
		return inscatter;
	}
	// The ground. Where the ray lands, relative to the planet's centre, and
	// where that is on the map: as far from the camera's spot as the arc
	// between them, in the same direction.
	vec3 p = vec3(t_ground * dir.x, PLANET_R + alt + t_ground * dir.y, t_ground * dir.z);
	vec3 up = normalize(p);
	float lateral = length(up.xz);
	vec2 world = camera_world;
	if (lateral > 1e-7) {
		world += up.xz / lateral * PLANET_R * atan(lateral, up.y);
	}
	float water;
	vec3 albedo = ground_albedo(world, 0.0, octaves, water);
	vec3 surface = albedo * ground_light(0.0, up, sun, balance);
	if (cheap) {
		return surface * transmittance + inscatter;
	}
	// The sun's glint off the sea.
	if (water > 0.0) {
		vec3 view = -dir;
		vec3 half_way = normalize(sun + view);
		float nl = dot(up, sun);
		if (nl > 0.0) {
			float nh = max(dot(up, half_way), 0.0);
			float nv = max(dot(up, view), 1e-3);
			float alpha2 = 0.012; // roughness 0.33: a sea ruffled by wind
			float denom = nh * nh * (alpha2 - 1.0) + 1.0;
			float distribution = alpha2 / (PI * denom * denom);
			float fresnel = 0.02 + 0.98 * pow(1.0 - max(dot(half_way, view), 0.0), 5.0);
			float visibility = 0.5 / (nl * sqrt(nv * nv * (1.0 - alpha2) + alpha2) + nv * sqrt(nl * nl * (1.0 - alpha2) + alpha2));
			surface += water * PI * distribution * fresnel * visibility * nl * sun_transmittance(0.0, nl) * balance;
		}
	}
	// Clouds, and their shadows on the ground below.
	float cloud_fade = smoothstep(CLOUD_FADE_START, CLOUD_FADE_END, alt);
	if (cloud_fade > 0.0) {
		float cover = cloud_cover(world, octaves - 1) * cloud_fade;
		vec2 toward_sun = sun.xz / max(sun.y, 0.1) * CLOUD_ALTITUDE;
		float shadow = cloud_cover(world + toward_sun, 4) * cloud_fade;
		surface *= 1.0 - 0.4 * shadow;
		vec3 cloud = vec3(0.85) * ground_light(CLOUD_ALTITUDE, up, sun, balance);
		surface = mix(surface, cloud, cover);
	}
	return surface * transmittance + inscatter;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	vec3 sun = LIGHT0_ENABLED ? LIGHT0_DIRECTION : planet_sun_direction;
	vec3 sunlight = LIGHT0_ENABLED ? LIGHT0_COLOR * LIGHT0_ENERGY : vec3(1.0);
	float alt = max(POSITION.y, 0.5);
	vec2 camera_world = POSITION.xz + planet_world_offset;
	vec3 balance = sun_white_balance(sun, alt) * sunlight;
	if (AT_CUBEMAP_PASS) {
		// The reflection and ambient cubemap: no sun's disc (the light itself
		// does the sun) and no stars.
		COLOR = sky_and_planet(dir, sun, alt, camera_world, balance, true);
	} else if (AT_HALF_RES_PASS) {
		// The costly part, at a quarter of the pixels: the haze and the
		// planet's ground change smoothly enough not to need every one.
		COLOR = sky_and_planet(dir, sun, alt, camera_world, balance, false);
	} else {
		// Full resolution: the sky and planet from the half-resolution pass,
		// with the sun's disc and the stars sharp on top, wherever the
		// planet doesn't hide them.
		vec3 color = HALF_RES_COLOR.rgb;
		if (ground_hit(alt, dir) < 0.0) {
			// The air between the camera and space, this way.
			vec3 to_space = sun_transmittance(alt, dir.y);
			float px = max(length(fwidth(dir)), 2e-5);
			float sun_radius = 0.004654 * sun_disc_scale;
			float from_sun = length(dir - sun);
			if (from_sun < sun_radius + 2.0 * px) {
				float r = clamp(from_sun / sun_radius, 0.0, 1.0);
				float limb = 1.0 - 0.6 * (1.0 - sqrt(1.0 - r * r));
				float edge = 1.0 - smoothstep(sun_radius - px, sun_radius + px, from_sun);
				color += 40.0 * limb * edge * to_space * balance;
			}
			// Stars, washed out wherever the sky is bright.
			float visible = 1.0 - smoothstep(0.0005, 0.006, luminance(color));
			if (visible > 0.0) {
				color += starfield(inertial_direction(dir, camera_world), px) * to_space * visible * star_gain;
			}
		}
		COLOR = color;
	}
}
