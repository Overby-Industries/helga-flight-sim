// The ground near the aircraft (HelgaTerrain's chunks), coloured and hazed
// exactly as the sky's planet colours and hazes the ground beyond it
// (planet.gdshaderinc), so there's no seam where the terrain ends.
//
// The haze is applied through FOG, which replaces the environment's fog
// here. Above handover_start the terrain blends into the planet as the sky
// draws it, and by handover_end it matches, so HelgaTerrain can hide it
// there (hide_above_altitude_m) without anything changing on screen.
shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/planet.gdshaderinc"

uniform float handover_start = 20000.0;
uniform float handover_end = 29000.0;

// Everything is worked out per vertex (every 200 m near the aircraft, 800 m
// beyond), as the terrain's colours always were: the ground's look changes
// over kilometres, and a pixel shader this size runs slowly on integrated
// graphics.
varying vec3 albedo;        // the ground's colour, relief and all
varying float water;        // 1 over the sea
varying vec3 sunlight;      // the sunlight here, against the sunlight at the camera
varying vec3 haze;          // light scattered toward the camera, between it and here
varying vec3 clearness;     // what's left of this spot's own light at the camera
varying vec3 planet;        // this spot as the sky's planet draws it (high up only)

void vertex() {
	vec3 world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 world = world_position.xz + planet_world_offset;
	vec4 climate = ground_climate(world, 6);
	// The sea lies flat. (In looks only: the collision terrain doesn't know
	// about the sea yet.) The terrain's nodes are only ever moved, never
	// turned or scaled, so a height change carries straight over to VERTEX.
	float sea = home_distance(world) < 2.0e5 ? 0.0 : 1.0 - smoothstep(-0.004, 0.004, climate.x);
	if (sea > 0.0) {
		float lowered = mix(world_position.y, 0.0, sea);
		VERTEX.y += lowered - world_position.y;
		world_position.y = lowered;
		NORMAL = normalize(mix(NORMAL, vec3(0.0, 1.0, 0.0), sea));
	}
	float wet;
	albedo = ground_colour(world, climate, world_position.y, wet);
	water = wet;

	vec3 camera = CAMERA_POSITION_WORLD;
	vec3 sun = planet_sun_direction;
	vec3 balance = sun_white_balance(sun, camera.y);
	sunlight = sun_transmittance(max(world_position.y, 0.0), max(sun.y, 0.02)) * balance;
	vec3 to_here = world_position - camera;
	float dist = length(to_here);
	vec3 dir = to_here / max(dist, 1e-3);
	vec3 through;
	haze = scatter(max(camera.y, 0.5), dir, 0.0, dist, sun, 12, dir.y < 0.0, through) * balance * SKY_GAIN;
	clearness = through;

	// High up, this spot as the sky's planet draws it: no relief, clouds.
	planet = vec3(0.0);
	if (camera.y > handover_start) {
		vec3 up = vec3(0.0, 1.0, 0.0);
		float sky_water;
		vec3 surface = ground_colour(world, climate, 0.0, sky_water) * ground_light(0.0, up, sun, balance);
		float cloud_fade = smoothstep(CLOUD_FADE_START, CLOUD_FADE_END, camera.y);
		if (cloud_fade > 0.0) {
			float cover = cloud_cover(world, 6) * cloud_fade;
			vec2 toward_sun = sun.xz / max(sun.y, 0.1) * CLOUD_ALTITUDE;
			surface *= 1.0 - 0.4 * cloud_cover(world + toward_sun, 4) * cloud_fade;
			surface = mix(surface, vec3(0.85) * ground_light(CLOUD_ALTITUDE, up, sun, balance), cover);
		}
		planet = surface * through + haze;
	}
}

void fragment() {
	// The scene's light does the lighting. It's the sunlight at the camera's
	// altitude; the sunlight down here, filtered by more air, goes in through
	// ALBEDO, as does the colour shift of the air between here and the camera.
	// FOG then dims the result by the average and adds the haze, so it comes
	// out as lit * clearness + haze.
	float clear = max(luminance(clearness), 1e-4);
	ALBEDO = albedo * sunlight * clearness / clear;
	ROUGHNESS = mix(0.95, 0.3, water);
	float lit_weight = clear;
	vec3 added = haze;
	// High up, hand over to the planet as the sky draws this spot.
	float handover = smoothstep(handover_start, handover_end, CAMERA_POSITION_WORLD.y);
	lit_weight *= 1.0 - handover;
	added = added * (1.0 - handover) + planet * handover;
	// FOG blends as lit * (1 - a) + rgb * a.
	float a = 1.0 - lit_weight;
	FOG = vec4(a > 1e-5 ? added / a : vec3(0.0), a);
}
