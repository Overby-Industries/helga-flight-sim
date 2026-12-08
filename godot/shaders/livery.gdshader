// The livery (livery.gdshaderinc) on a skin panel: the wing, the tail, the
// control surfaces, the gear doors, the nacelles and their pylons.
// HelgaLivery (godot/scripts/livery.gd) gives each panel a copy with
// to_aircraft set from where the panel sits at rest.
shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/livery.gdshaderinc"

// Panel space to aircraft space, with the panel at rest.
uniform mat4 to_aircraft;

varying vec3 craft_position;
varying vec3 craft_normal;

void vertex() {
	craft_position = (to_aircraft * vec4(VERTEX, 1.0)).xyz;
	craft_normal = (to_aircraft * vec4(NORMAL, 0.0)).xyz;
}

void fragment() {
	vec3 albedo;
	float roughness;
	livery(craft_position, craft_normal, 0.0, albedo, roughness);
	ALBEDO = albedo;
	ROUGHNESS = roughness;
	METALLIC = 0.0;
}
