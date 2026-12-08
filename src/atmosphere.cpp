#include "atmosphere.h"

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/resource_loader.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/object.hpp>
#include <godot_cpp/variant/color.hpp>
#include <godot_cpp/variant/string_name.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include <cmath>

using namespace godot;

namespace {
const char *DEFAULT_SKY_SHADER = "res://shaders/planet_sky.gdshader";

double smoothstep01(double t) {
    t = t < 0.0 ? 0.0 : (t > 1.0 ? 1.0 : t);
    return t * t * (3.0 - 2.0 * t);
}

// Average of exp(-h / scale) over heights 0..altitude.
double mean_density(double altitude, double scale) {
    if (altitude < 1.0) {
        return 1.0;
    }
    return scale * (1.0 - std::exp(-altitude / scale)) / altitude;
}
}

HelgaAtmosphere::HelgaAtmosphere() {}

HelgaAtmosphere::~HelgaAtmosphere() {}

double HelgaAtmosphere::fog_density_at(double altitude_m) {
    double h = altitude_m > 0.0 ? altitude_m : 0.0;
    return RAYLEIGH_EXTINCTION * mean_density(h, RAYLEIGH_SCALE_HEIGHT_M) + MIE_EXTINCTION * mean_density(h, MIE_SCALE_HEIGHT_M);
}

void HelgaAtmosphere::_ready() {
    follow_target = Object::cast_to<Node3D>(get_node_or_null(follow_target_path));
    sun = Object::cast_to<Node3D>(get_node_or_null(sun_path));

    if (sky_shader.is_null()) {
        sky_shader = ResourceLoader::get_singleton()->load(DEFAULT_SKY_SHADER);
    }
    sky_material.instantiate();
    sky_material->set_shader(sky_shader);
    sky.instantiate();
    sky->set_material(sky_material);
    // The sky changes with the camera's position, so its reflection and
    // ambient cubemap is redrawn every frame (which needs the 256 size).
    sky->set_radiance_size(Sky::RADIANCE_SIZE_256);
    sky->set_process_mode(Sky::PROCESS_MODE_REALTIME);

    environment_res.instantiate();
    environment_res->set_background(Environment::BG_SKY);
    environment_res->set_sky(sky);
    environment_res->set_ambient_source(Environment::AMBIENT_SOURCE_SKY);
    environment_res->set_reflection_source(Environment::REFLECTION_SOURCE_SKY);
    // Haze on everything but the terrain (which hazes itself, exactly as the
    // sky does): coloured by the sky behind it, never drawn over the sky.
    environment_res->set_fog_enabled(true);
    environment_res->set_fog_aerial_perspective(1.0f);
    environment_res->set_fog_sky_affect(0.0f);
    environment_res->set_fog_density(static_cast<float>(fog_density_at(0.0)));
    set_environment(environment_res);

    update_globals();
}

void HelgaAtmosphere::update_globals() {
    if (sun == nullptr) {
        return;
    }
    // A DirectionalLight3D shines along its -Z, so the sun is along +Z.
    Vector3 toward_sun = sun->get_global_transform().basis.get_column(2).normalized();
    RenderingServer::get_singleton()->global_shader_parameter_set(StringName("planet_sun_direction"), toward_sun);
}

void HelgaAtmosphere::_process(double p_delta) {
    (void)p_delta;
    if (Engine::get_singleton()->is_editor_hint()) {
        return;
    }
    update_globals();
    if (follow_target == nullptr) {
        return;
    }

    double altitude = static_cast<double>(follow_target->get_global_transform().origin.y);
    double span = space_transition_end_m - space_transition_start_m;
    space_fraction = span > 0.0
            ? smoothstep01((altitude - space_transition_start_m) / span)
            : (altitude > space_transition_start_m ? 1.0 : 0.0);

    environment_res->set_fog_density(static_cast<float>(fog_density_at(altitude)));
}

void HelgaAtmosphere::_bind_methods() {
    ClassDB::bind_method(D_METHOD("get_follow_target_path"), &HelgaAtmosphere::get_follow_target_path);
    ClassDB::bind_method(D_METHOD("set_follow_target_path", "path"), &HelgaAtmosphere::set_follow_target_path);
    ClassDB::bind_method(D_METHOD("get_sun_path"), &HelgaAtmosphere::get_sun_path);
    ClassDB::bind_method(D_METHOD("set_sun_path", "path"), &HelgaAtmosphere::set_sun_path);
    ClassDB::bind_method(D_METHOD("get_sky_shader"), &HelgaAtmosphere::get_sky_shader);
    ClassDB::bind_method(D_METHOD("set_sky_shader", "shader"), &HelgaAtmosphere::set_sky_shader);
    ClassDB::bind_method(D_METHOD("get_space_transition_start_m"), &HelgaAtmosphere::get_space_transition_start_m);
    ClassDB::bind_method(D_METHOD("set_space_transition_start_m", "value"), &HelgaAtmosphere::set_space_transition_start_m);
    ClassDB::bind_method(D_METHOD("get_space_transition_end_m"), &HelgaAtmosphere::get_space_transition_end_m);
    ClassDB::bind_method(D_METHOD("set_space_transition_end_m", "value"), &HelgaAtmosphere::set_space_transition_end_m);
    ClassDB::bind_method(D_METHOD("get_space_fraction"), &HelgaAtmosphere::get_space_fraction);
    ClassDB::bind_static_method("HelgaAtmosphere", D_METHOD("fog_density_at", "altitude_m"), &HelgaAtmosphere::fog_density_at);

    ADD_PROPERTY(PropertyInfo(Variant::NODE_PATH, "follow_target_path"), "set_follow_target_path", "get_follow_target_path");
    ADD_PROPERTY(PropertyInfo(Variant::NODE_PATH, "sun_path"), "set_sun_path", "get_sun_path");
    ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "sky_shader", PROPERTY_HINT_RESOURCE_TYPE, "Shader"), "set_sky_shader", "get_sky_shader");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "space_transition_start_m"), "set_space_transition_start_m", "get_space_transition_start_m");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "space_transition_end_m"), "set_space_transition_end_m", "get_space_transition_end_m");
}
