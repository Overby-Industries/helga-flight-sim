#ifndef HELGA_ATMOSPHERE_H
#define HELGA_ATMOSPHERE_H

// HelgaAtmosphere -- the sky, the planet seen from altitude, and the haze.
//
// The sky is a shader (godot/shaders/planet_sky.gdshader) that casts a ray
// from the camera for every pixel of sky. Rays that reach the planet -- a
// sphere of Earth's radius with its surface at y = 0 under the camera -- see
// its ground, sea and clouds through the air; rays that miss it see the sky's
// scattered light (Rayleigh and Mie single scattering), then the sun's disc
// and the stars. So the horizon dips and curves with altitude, the planet is
// a ball with a thin blue limb from orbit, and stars only ever show where the
// planet isn't. HelgaTerrain draws the ground near the aircraft with the
// same colours and haze (godot/shaders/terrain.gdshader), so there's no seam.
//
// This node keeps the rest of the scene consistent with that sky each frame:
//   - the environment's fog, which hazes everything else (the aircraft, the
//     airfield), takes its colour from the sky in each direction (aerial
//     perspective) and its density from the air between the camera's altitude
//     and the ground, so it fades out as the aircraft climbs;
//   - the global shader parameter planet_sun_direction, which the terrain
//     needs (only sky shaders can read the light's direction themselves).
// The floating origin sets the other global, planet_world_offset.
//
// Subclasses WorldEnvironment directly, so it drops straight into the scene
// wherever a WorldEnvironment normally goes, while still following the sim's
// sibling-node pattern to reach the aircraft (follow_target_path).

#include <godot_cpp/classes/world_environment.hpp>
#include <godot_cpp/classes/environment.hpp>
#include <godot_cpp/classes/shader.hpp>
#include <godot_cpp/classes/shader_material.hpp>
#include <godot_cpp/classes/sky.hpp>
#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/variant/node_path.hpp>

namespace godot {

class HelgaAtmosphere : public WorldEnvironment {
    GDCLASS(HelgaAtmosphere, WorldEnvironment)

private:
    NodePath follow_target_path;
    Node3D *follow_target = nullptr;
    NodePath sun_path;
    Node3D *sun = nullptr;

    Ref<Shader> sky_shader;
    Ref<Environment> environment_res;
    Ref<ShaderMaterial> sky_material;
    Ref<Sky> sky;

    double space_transition_start_m = 20000.0;
    double space_transition_end_m = 100000.0;
    double space_fraction = 0.0; // 0 = full day sky, 1 = full space

    // The air, as the sky shader has it (planet.gdshaderinc): sea-level
    // extinction per metre at 550 nm and scale height, for the air itself
    // (Rayleigh) and the haze (Mie). Sea-level visibility comes out at about
    // 125 km: a clear day.
    static constexpr double RAYLEIGH_EXTINCTION = 13.558e-6;
    static constexpr double RAYLEIGH_SCALE_HEIGHT_M = 8000.0;
    static constexpr double MIE_EXTINCTION = 1.78e-5;
    static constexpr double MIE_SCALE_HEIGHT_M = 1200.0;

    void update_globals();

protected:
    static void _bind_methods();

public:
    HelgaAtmosphere();
    ~HelgaAtmosphere() override;

    void _ready() override;
    void _process(double p_delta) override;

    // The fog density for things seen from `altitude_m`: the air's average
    // extinction on a straight path from there down to the ground, so the
    // airfield seen from 20 km up is hazed by the air in between, not by 20
    // km of sea-level air.
    static double fog_density_at(double altitude_m);

    NodePath get_follow_target_path() const { return follow_target_path; }
    void set_follow_target_path(const NodePath &p_path) { follow_target_path = p_path; }
    NodePath get_sun_path() const { return sun_path; }
    void set_sun_path(const NodePath &p_path) { sun_path = p_path; }
    Ref<Shader> get_sky_shader() const { return sky_shader; }
    void set_sky_shader(const Ref<Shader> &p_shader) { sky_shader = p_shader; }

    double get_space_transition_start_m() const { return space_transition_start_m; }
    void set_space_transition_start_m(double v) { space_transition_start_m = v; }
    double get_space_transition_end_m() const { return space_transition_end_m; }
    void set_space_transition_end_m(double v) { space_transition_end_m = v; }

    // 0 at/below space_transition_start_m, 1 at/above space_transition_end_m.
    double get_space_fraction() const { return space_fraction; }
};

}

#endif // HELGA_ATMOSPHERE_H
