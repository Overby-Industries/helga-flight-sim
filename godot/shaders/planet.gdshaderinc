// The planet Helga flies over: its atmosphere, its ground and its clouds.
//
// Shared by the sky (planet_sky.gdshader), which draws the whole planet
// beyond the terrain, and the terrain (terrain.gdshader), so the two agree
// exactly where the terrain ends and the sky's planet takes over.
//
// Geometry: a sphere of Earth's radius, its surface at y = 0 directly below
// the camera. Altitude is world y, as everywhere else in the sim.
//
// Map: the sim's world is a flat plane (see src/gravity.h). The ground's
// colours and clouds are laid out on that plane, in true world metres (scene
// position + the floating origin's offset), and the planet in the sky wraps
// the plane around the sphere, centred under the camera. Every pattern repeats
// after one planet circumference in x and in z, so flying all the way around
// the planet brings you back over the same ground.
//
// Atmosphere: single scattering from Rayleigh (air) and Mie (haze) layers with
// exponential density, Earth's scattering coefficients, and the sunlight's
// path through the air from the Chapman function (Schueler's approximation),
// so sunsets redden and the limb glows blue from orbit. Radiance is in the
// engine's light units: sunlight at sea level is white with energy 1, so a
// white surface facing it renders at 1.0, as it does under the scene's
// DirectionalLight3D.

#ifndef HELGA_PLANET_INC
#define HELGA_PLANET_INC

// The floating origin's offset (true world xz = scene xz + this), wrapped to
// one planet circumference. Set by floating_origin.gd.
global uniform vec2 planet_world_offset;
// Unit vector toward the sun, world space. Set by HelgaAtmosphere.
global uniform vec3 planet_sun_direction;

const float PLANET_R = 6371000.0;
const float PLANET_CIRCUMFERENCE = 40030173.6;
const float ATMOSPHERE_TOP = 100000.0;

// Scattering coefficients at sea level, per metre, for red, green, blue.
const vec3 RAYLEIGH = vec3(5.802e-6, 13.558e-6, 33.1e-6);
const float RAYLEIGH_H = 8000.0;
const float MIE = 1.6e-5;          // scattering
const float MIE_EXTINCTION = 1.78e-5;
const float MIE_H = 1200.0;
const float MIE_G = 0.78;

// Brightens the scattered light (the sky's blue, the haze, the limb) against
// the sunlit ground, standing in for light scattered more than once, which
// single scattering leaves out: about half as much again.
const float SKY_GAIN = 1.5;

const float CLOUD_ALTITUDE = 4000.0;
// The camera altitudes over which clouds appear on the far ground. The weather
// near the airfield is clear, so they only show from high up.
const float CLOUD_FADE_START = 12000.0;
const float CLOUD_FADE_END = 30000.0;

// The airfield's latitude, for the climate bands. World +x is north.
const float HOME_LATITUDE = 0.61; // 35 degrees

// ---------------------------------------------------------------- utilities

float luminance(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

vec3 srgb_to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c));
}

// Dave Hoskins' hashes ("Hash without Sine"): fast, and the same on every GPU.
vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

vec3 hash33(vec3 p3) {
	p3 = fract(p3 * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yxz + 33.33);
	return fract((p3.xxy + p3.yxx) * p3.zyx);
}

// Gradient noise on a lattice that repeats every `cells` cells, roughly in
// [-0.7, 0.7]. p is in cells.
float tiled_noise(vec2 p, float cells) {
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	vec2 i0 = mod(i, cells);
	vec2 i1 = mod(i + 1.0, cells);
	vec2 g00 = hash22(i0) * 2.0 - 1.0;
	vec2 g10 = hash22(vec2(i1.x, i0.y)) * 2.0 - 1.0;
	vec2 g01 = hash22(vec2(i0.x, i1.y)) * 2.0 - 1.0;
	vec2 g11 = hash22(i1) * 2.0 - 1.0;
	float a = dot(g00, f);
	float b = dot(g10, f - vec2(1.0, 0.0));
	float c = dot(g01, f - vec2(0.0, 1.0));
	float d = dot(g11, f - vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Fractal noise over the whole planet. q is a position in planet
// circumferences (it repeats every 1.0); base is the coarsest octave's cells
// per circumference.
float planet_fbm(vec2 q, float base, int octaves) {
	float sum = 0.0;
	float amplitude = 0.5;
	float cells = base;
	for (int i = 0; i < octaves; i++) {
		sum += amplitude * tiled_noise(q * cells, cells);
		cells *= 2.0;
		amplitude *= 0.5;
	}
	return sum;
}

// Ridged noise for mountain ranges: 1 on a ridge line, falling away.
float planet_ridges(vec2 q, float base, int octaves) {
	float sum = 0.0;
	float amplitude = 0.5;
	float cells = base;
	for (int i = 0; i < octaves; i++) {
		float n = 1.0 - abs(tiled_noise(q * cells, cells) * 1.6);
		sum += amplitude * n * n;
		cells *= 2.0;
		amplitude *= 0.5;
	}
	return sum;
}

// --------------------------------------------------------------- the ground

// Where a world position is on the planet's repeating map, in circumferences.
vec2 planet_map(vec2 world) {
	return world / PLANET_CIRCUMFERENCE;
}

// Distance from the airfield (true world origin), the short way round.
float home_distance(vec2 world) {
	vec2 d = world - PLANET_CIRCUMFERENCE * round(world / PLANET_CIRCUMFERENCE);
	return length(d);
}

// Latitude in radians: the airfield is at 35 N and world +x is north, so
// flying north 55 degrees reaches the pole, and carrying on comes back down
// the other side.
float planet_latitude(vec2 world) {
	return asin(sin(HOME_LATITUDE + world.x / PLANET_R));
}

// Above zero on land, below in the sea. The airfield sits well inland on a
// continent a few thousand kilometres across: land for certain within 200 km.
float land_height(vec2 world, int octaves) {
	vec2 q = planet_map(world);
	float n = planet_fbm(q + vec2(0.37, 0.61), 5.0, octaves);
	n += 0.07 * planet_fbm(q + vec2(0.11, 0.83), 40.0, max(octaves - 3, 1));
	float home = 1.0 - smoothstep(2.0e5, 1.6e6, home_distance(world));
	return n + 0.45 * home - 0.05;
}

// The ground's climate at a world position: the slowly changing part of its
// look, over tens to thousands of kilometres. x: land height (the sea is
// below 0), y: cold (1 on the ice caps), z: moisture (about 0.5 on average),
// w: mountain ridges (1 on a crest). The terrain works this out per vertex,
// the sky per pixel.
vec4 ground_climate(vec2 world, int octaves) {
	vec2 q = planet_map(world);
	float land = land_height(world, octaves);
	float cold = smoothstep(0.95, 1.30, abs(planet_latitude(world)) + 0.08 * planet_fbm(q, 24.0, 3));
	float moisture = planet_fbm(q + vec2(0.71, 0.29), 12.0, max(octaves - 1, 1)) + 0.5;
	float ridge = planet_ridges(q + vec2(0.23, 0.47), 24.0, max(octaves - 2, 1));
	return vec4(land, cold, moisture, ridge);
}

// The ground's colour (linear albedo) from its climate, with the fine detail
// (fields, woods) laid on: sea with a lighter shelf, ice caps, deserts in the
// subtropical belts, grassland, farmland and forest, mountain ranges.
// `relief` is the terrain's height above sea level, for its hills and
// valleys (0 for the planet seen from afar). `water` comes back 1 over the
// sea, 0 on land.
vec3 ground_colour(vec2 world, vec4 climate, float relief, out float water) {
	float land = climate.x;
	float cold = climate.y;
	float moisture = climate.z;
	float ridge = climate.w;
	vec2 q = planet_map(world);

	// The sea: deep, lightening over the shelf near the coast.
	vec3 deep = vec3(0.0035, 0.010, 0.030);
	vec3 shelf = vec3(0.012, 0.050, 0.065);
	vec3 sea = mix(deep, shelf, smoothstep(-0.10, 0.0, land));
	sea = mix(sea, vec3(0.55, 0.60, 0.68), cold); // sea ice

	// Biomes from latitude and moisture.
	float lat_deg = abs(planet_latitude(world)) * 57.2958;
	float subtropic = exp(-pow((lat_deg - 24.0) / 9.0, 2.0)); // the desert belts
	float dry = smoothstep(0.35, 0.75, subtropic * 0.9 + (0.5 - moisture) * 1.2 + 0.25);

	vec3 forest = vec3(0.045, 0.075, 0.035);
	vec3 grass = vec3(0.11, 0.17, 0.065);
	vec3 farmland = vec3(0.21, 0.19, 0.10);
	vec3 steppe = vec3(0.20, 0.17, 0.10);
	vec3 desert = vec3(0.40, 0.29, 0.16);
	vec3 tundra = vec3(0.12, 0.115, 0.095);
	vec3 rock = vec3(0.16, 0.14, 0.12);
	vec3 snow = vec3(0.72, 0.75, 0.80);

	// Where it's green: a patchwork of grass, fields and woods at a few
	// kilometres, under broader swathes of forest where it's wetter.
	float woods = smoothstep(0.62, 0.92, moisture + 0.3 * planet_fbm(q + 0.3, 2048.0, 3));
	float fields = smoothstep(0.0, 0.18, planet_fbm(q + 0.7, 8192.0, 3));
	vec3 green = mix(grass, farmland, fields * 0.7);
	green *= 1.0 + 0.25 * planet_fbm(q, 32768.0, 2);
	green = mix(green, forest, woods);
	vec3 ground = mix(green, steppe, smoothstep(0.0, 0.5, dry));
	ground = mix(ground, desert, smoothstep(0.45, 1.0, dry));
	ground = mix(ground, tundra, smoothstep(0.55, 0.9, cold * 1.4));

	// Mountain ranges inland, snow-capped along their crests and where it's
	// cold. The ridge field averages about 0.45 and reaches 1 on a crest.
	float mountains = smoothstep(0.74, 0.86, ridge) * smoothstep(0.02, 0.12, land);
	ground = mix(ground, rock, mountains * 0.75);
	ground = mix(ground, snow, mountains * smoothstep(0.88, 0.96, ridge + cold * 0.3) * 0.8);

	// Ice caps.
	ground = mix(ground, snow, smoothstep(0.65, 1.0, cold));

	// The terrain's own relief: darker valleys, bare hilltops, snowy peaks.
	ground *= mix(0.75, 1.0, smoothstep(-40.0, -10.0, relief));
	ground = mix(ground, vec3(0.16, 0.13, 0.085), smoothstep(70.0, 110.0, relief) * 0.6);
	ground = mix(ground, snow, smoothstep(170.0, 200.0, relief));

	water = home_distance(world) < 2.0e5 ? 0.0 : 1.0 - smoothstep(-0.004, 0.004, land);
	return mix(ground, sea, water);
}

// The ground's colour at a world position, climate and all.
vec3 ground_albedo(vec2 world, float relief, int octaves, out float water) {
	return ground_colour(world, ground_climate(world, octaves), relief, water);
}

// Cloud cover from 0 to 1. Swirled by warping the field with itself, banded
// by latitude (fewer over the subtropics, more at mid-latitudes).
float cloud_cover(vec2 world, int octaves) {
	vec2 q = planet_map(world);
	vec2 warp = vec2(planet_fbm(q + vec2(0.13, 0.57), 20.0, 3), planet_fbm(q + vec2(0.81, 0.19), 20.0, 3));
	float n = planet_fbm(q + 0.025 * warp, 36.0, octaves);
	float lat_deg = abs(planet_latitude(world)) * 57.2958;
	float band = 0.08 * cos(lat_deg / 90.0 * 6.2832) - 0.06 * exp(-pow((lat_deg - 24.0) / 10.0, 2.0));
	return smoothstep(0.04, 0.32, n + band);
}

// --------------------------------------------------------------- atmosphere

// Optical depth to space along a ray from radius x (in scale heights) with
// zenith cosine mu, in units of (sea-level density x scale height). X is the
// planet's radius in scale heights. Schueler's approximation to the Chapman
// function; enormous for rays that hit the planet.
float chapman_up(float x, float mu) {
	float c = sqrt(1.5707963 * x);
	return c / ((c - 1.0) * mu + 1.0);
}

float chapman(float X, float h, float mu) {
	float x = X + h;
	if (mu >= 0.0) {
		return chapman_up(x, mu) * exp(-h);
	}
	float x0 = sqrt(max(1.0 - mu * mu, 0.0)) * x;
	return 2.0 * sqrt(1.5707963 * x0) * exp(min(X - x0, 80.0)) - chapman_up(x, -mu) * exp(-h);
}

// Transmittance of sunlight reaching a point at `altitude` where the sun is
// at zenith cosine mu_s.
vec3 sun_transmittance(float altitude, float mu_s) {
	float tau_r = RAYLEIGH_H * chapman(PLANET_R / RAYLEIGH_H, altitude / RAYLEIGH_H, mu_s);
	float tau_m = MIE_H * chapman(PLANET_R / MIE_H, altitude / MIE_H, mu_s);
	return exp(-(RAYLEIGH * tau_r + MIE_EXTINCTION * tau_m));
}

// White balance, as a camera or an eye at `altitude` adapts: the sunlight
// that reaches that altitude comes out white, matching the scene's own
// DirectionalLight3D (white, energy 1), which lights the aircraft there. On
// the runway the sun is a little yellow and the sky a little blue next to it;
// from orbit, where the sunlight is unfiltered, the haze comes out pale blue
// and the ground slightly warm, as in photographs taken from orbit.
vec3 sun_white_balance(vec3 sun, float altitude) {
	return 1.0 / max(sun_transmittance(max(altitude, 0.0), max(sun.y, 0.02)), vec3(0.05));
}

// Where a ray from altitude `alt` with zenith cosine mu meets a sphere of
// radius R + sphere_alt: (near, far), or (-1, -1) for a miss. Written to stay
// accurate in single precision with the planet's huge radius.
vec2 sphere_hits(float alt, float mu, float sphere_alt) {
	float r0 = PLANET_R + alt;
	float b = r0 * mu;
	float c = (alt - sphere_alt) * (r0 + PLANET_R + sphere_alt);
	float disc = b * b - c;
	if (disc < 0.0) {
		return vec2(-1.0);
	}
	float s = sqrt(disc);
	float q = b > 0.0 ? -b - s : -b + s;
	float t1 = q;
	float t2 = c / q;
	return vec2(min(t1, t2), max(t1, t2));
}

// Distance to the ground along a ray, or -1 if it misses the planet.
float ground_hit(float alt, vec3 dir) {
	if (dir.y >= 0.0) {
		return -1.0;
	}
	vec2 hits = sphere_hits(alt, dir.y, 0.0);
	return hits.x > 0.0 ? hits.x : -1.0;
}

float rayleigh_phase(float c) {
	return 3.0 / (16.0 * PI) * (1.0 + c * c);
}

float mie_phase(float c) {
	float g2 = MIE_G * MIE_G;
	return 3.0 / (8.0 * PI) * (1.0 - g2) * (1.0 + c * c) / ((2.0 + g2) * pow(1.0 + g2 - 2.0 * MIE_G * c, 1.5));
}

// Light scattered toward the camera along a ray, per unit of sunlight, from
// distance t0 to t1; the ray's transmittance over that stretch comes back in
// `transmittance`. `steps` samples, bunched toward the far end when the ray
// ends on the ground (where the air is densest).
vec3 scatter(float alt, vec3 dir, float t0, float t1, vec3 sun, int steps, bool to_ground, out vec3 transmittance) {
	transmittance = vec3(1.0);
	if (t1 <= t0) {
		return vec3(0.0);
	}
	float r0 = PLANET_R + alt;
	float c_ground = alt * (2.0 * PLANET_R + alt); // r0^2 - R^2
	float b = r0 * dir.y;
	float cos_sun = dot(dir, sun);
	float phase_r = rayleigh_phase(cos_sun);
	float phase_m = mie_phase(cos_sun);
	vec3 sum = vec3(0.0);
	vec3 depth = vec3(0.0);
	float previous = t0;
	for (int i = 1; i <= steps; i++) {
		float u = float(i) / float(steps);
		if (to_ground) {
			u = 1.0 - (1.0 - u) * (1.0 - u);
		}
		float t = mix(t0, t1, u);
		float dt = t - previous;
		float tm = 0.5 * (t + previous);
		previous = t;
		// Altitude and local up at the segment's middle.
		float above = c_ground + tm * (2.0 * b + tm); // r^2 - R^2
		float r = sqrt(PLANET_R * PLANET_R + above);
		float h = max(above / (r + PLANET_R), 0.0);
		vec3 up = vec3(tm * dir.x, r0 + tm * dir.y, tm * dir.z) / r;
		float density_r = exp(-h / RAYLEIGH_H);
		float density_m = exp(-h / MIE_H);
		vec3 extinction = RAYLEIGH * density_r + MIE_EXTINCTION * density_m;
		vec3 segment = exp(-(depth + extinction * dt * 0.5));
		depth += extinction * dt;
		vec3 sunlight = sun_transmittance(h, dot(up, sun));
		sum += segment * sunlight * (RAYLEIGH * density_r * phase_r + MIE * density_m * phase_m) * dt;
	}
	transmittance = exp(-depth);
	// x pi: the engine's lights are scaled so a white surface facing a light
	// of energy 1 shows 1.0, where physically it would be 1/pi.
	return sum * PI;
}

// The atmosphere's stretch of a ray from the camera: (start, end), end <= 0
// if the ray never enters the air.
vec2 atmosphere_span(float alt, vec3 dir, float t_ground) {
	vec2 top = sphere_hits(alt, dir.y, ATMOSPHERE_TOP);
	if (top.y <= 0.0) {
		return vec2(0.0, -1.0);
	}
	float start = max(top.x, 0.0);
	float end = t_ground > 0.0 ? t_ground : top.y;
	return vec2(start, end);
}

// Sunlight falling on a horizontal patch of ground (or cloud top) at
// `altitude` whose up vector is `up`, plus a little skylight, per unit of
// the sun's energy. White-balanced like everything else.
vec3 ground_light(float altitude, vec3 up, vec3 sun, vec3 balance) {
	float mu_s = dot(up, sun);
	vec3 direct = sun_transmittance(altitude, mu_s) * max(mu_s, 0.0);
	// Skylight: a hemisphere of blue sky, dimming through twilight.
	vec3 sky = vec3(0.10, 0.16, 0.26) * smoothstep(-0.12, 0.25, mu_s);
	return (direct + sky) * balance;
}

#endif
