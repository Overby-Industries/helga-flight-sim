#include "sun.h"
#include "gravity.h"

#include "abep/eclipse.hpp"

#include <godot_cpp/classes/light3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/object.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/transform3d.hpp>

#include <algorithm>
#include <cmath>

using namespace godot;

namespace {
constexpr double DEG = 0.017453292519943295;
constexpr double PI = 3.14159265358979323846;

// Turns v about a unit axis by an angle (Rodrigues).
void rotate(double v[3], const double axis[3], double angle) {
    const double c = std::cos(angle);
    const double s = std::sin(angle);
    const double along = axis[0] * v[0] + axis[1] * v[1] + axis[2] * v[2];
    const double cross[3] = { axis[1] * v[2] - axis[2] * v[1], axis[2] * v[0] - axis[0] * v[2], axis[0] * v[1] - axis[1] * v[0] };
    for (int i = 0; i < 3; i++) {
        v[i] = v[i] * c + cross[i] * s + axis[i] * along * (1.0 - c);
    }
}

void normalize(double v[3]) {
    const double n = std::sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
    if (n > 0.0) {
        v[0] /= n;
        v[1] /= n;
        v[2] /= n;
    }
}

bool in_shadow(double radius, double altitude, const double sun[3]) {
    const abep::Vec3 position{ 0.0, radius + altitude, 0.0 };
    const abep::Vec3 toward{ sun[0], sun[1], sun[2] };
    return abep::in_earth_shadow(position, toward, radius);
}
}

HelgaSun::HelgaSun() {}

HelgaSun::~HelgaSun() {}

double HelgaSun::radius() const {
    return gravity != nullptr ? gravity->get_earth_radius_m() : 6371000.0;
}

double HelgaSun::altitude() const {
    if (gravity != nullptr) {
        return gravity->get_true_altitude_m();
    }
    return aircraft != nullptr ? static_cast<double>(aircraft->get_global_transform().origin.y) : 0.0;
}

void HelgaSun::_ready() {
    light = Object::cast_to<DirectionalLight3D>(get_node_or_null(light_path));
    aircraft = Object::cast_to<RigidBody3D>(get_node_or_null(aircraft_path));
    if (aircraft != nullptr) {
        for (int i = 0; i < aircraft->get_child_count(); i++) {
            gravity = Object::cast_to<HelgaGravity>(aircraft->get_child(i));
            if (gravity != nullptr) {
                break;
            }
        }
    }
    if (light != nullptr) {
        // A DirectionalLight3D shines along its -Z, so the sun is along +Z.
        const Vector3 z = light->get_global_transform().basis.get_column(2).normalized();
        toward_sun[0] = z.x;
        toward_sun[1] = z.y;
        toward_sun[2] = z.z;
        normalize(toward_sun);
        light_energy = light->get_param(Light3D::PARAM_ENERGY);
    }
    update_shadow();
}

void HelgaSun::_physics_process(double p_delta) {
    if (gravity == nullptr) {
        return;
    }
    const double dt = p_delta;
    if (follow_orbit && dt > 0.0) {
        // The flat frame turns at w = (up x v_h) / r as the aircraft goes
        // round the Earth; the sun, fixed among the stars, turns at -w in it.
        const Vector3 v = gravity->get_true_velocity();
        const double r = radius() + std::max(altitude(), -1000.0);
        const double w[3] = { static_cast<double>(v.z) / r, 0.0, -static_cast<double>(v.x) / r };
        const double rate = std::sqrt(w[0] * w[0] + w[2] * w[2]);
        if (rate > 0.0) {
            const double axis[3] = { w[0] / rate, 0.0, w[2] / rate };
            rotate(toward_sun, axis, -rate * dt);
            normalize(toward_sun);
            place_light();
        }
    }
    update_shadow();
    terminator_timer -= dt;
    if (terminator_timer <= 0.0) {
        update_terminator();
        terminator_timer = 1.0;
    }
}

void HelgaSun::place_light() {
    if (light == nullptr) {
        return;
    }
    const Vector3 z(static_cast<real_t>(toward_sun[0]), static_cast<real_t>(toward_sun[1]), static_cast<real_t>(toward_sun[2]));
    const Vector3 hint = std::fabs(z.y) < 0.99f ? Vector3(0.0, 1.0, 0.0) : Vector3(1.0, 0.0, 0.0);
    const Vector3 x = hint.cross(z).normalized();
    const Vector3 y = z.cross(x).normalized();
    Transform3D xform = light->get_global_transform();
    xform.basis = Basis(x, y, z);
    light->set_global_transform(xform);
}

void HelgaSun::update_shadow() {
    const double r = radius();
    const double h = altitude();
    sunlit = !in_shadow(r, h, toward_sun);
    shadow_depth_m = 0.0;
    if (!sunlit) {
        // Inside the cylinder: how far from its wall.
        const double distance = r + h;
        const double along = distance * toward_sun[1];
        const double across = std::sqrt(std::max(0.0, distance * distance - along * along));
        shadow_depth_m = r - across;
    }
    if (light != nullptr) {
        const double dark = penumbra_m > 0.0 ? std::min(1.0, shadow_depth_m / penumbra_m) : (sunlit ? 0.0 : 1.0);
        light->set_param(Light3D::PARAM_ENERGY, static_cast<float>(light_energy * (1.0 - dark)));
    }

    // Beta and the shadowed share of a circular orbit, from the orbit plane
    // the velocity makes with the vertical.
    beta_deg = 0.0;
    eclipse_fraction = 0.0;
    if (gravity == nullptr) {
        return;
    }
    const Vector3 v = gravity->get_true_velocity();
    const double along_ground = std::sqrt(static_cast<double>(v.x) * v.x + static_cast<double>(v.z) * v.z);
    if (along_ground < 1.0) {
        return;
    }
    // The orbit normal, along r x v: up x (the horizontal velocity).
    const double normal[3] = { static_cast<double>(v.z) / along_ground, 0.0, -static_cast<double>(v.x) / along_ground };
    const double sine = normal[0] * toward_sun[0] + normal[2] * toward_sun[2];
    const double beta = std::asin(std::max(-1.0, std::min(1.0, sine)));
    beta_deg = beta / DEG;
    if (h > 1.0) {
        eclipse_fraction = abep::circular_orbit_eclipse_fraction(r + h, beta, r);
    }
}

void HelgaSun::update_terminator() {
    seconds_to_terminator = -1.0;
    if (gravity == nullptr) {
        return;
    }
    const Vector3 v = gravity->get_true_velocity();
    const double along_ground = std::sqrt(static_cast<double>(v.x) * v.x + static_cast<double>(v.z) * v.z);
    if (along_ground < 1.0) {
        return;
    }
    const double r = radius();
    const double h = altitude();
    const double axis[3] = { static_cast<double>(v.z) / along_ground, 0.0, -static_cast<double>(v.x) / along_ground };
    const auto lit_after = [&](double angle) {
        double s[3] = { toward_sun[0], toward_sun[1], toward_sun[2] };
        rotate(s, axis, -angle);
        return !in_shadow(r, h, s);
    };
    // Step round the orbit a quarter of a degree at a time, then bisect.
    const double step = 0.25 * DEG;
    double before = 0.0;
    for (double angle = step; angle <= 2.0 * PI + step; angle += step) {
        if (lit_after(angle) != sunlit) {
            double lo = before;
            double hi = angle;
            for (int i = 0; i < 20; i++) {
                const double mid = 0.5 * (lo + hi);
                if (lit_after(mid) != sunlit) {
                    hi = mid;
                } else {
                    lo = mid;
                }
            }
            seconds_to_terminator = hi * (r + h) / along_ground;
            return;
        }
        before = angle;
    }
}

Vector3 HelgaSun::get_sun_direction() const {
    return Vector3(static_cast<real_t>(toward_sun[0]), static_cast<real_t>(toward_sun[1]), static_cast<real_t>(toward_sun[2]));
}

void HelgaSun::set_sun_direction(const Vector3 &direction) {
    toward_sun[0] = direction.x;
    toward_sun[1] = direction.y;
    toward_sun[2] = direction.z;
    normalize(toward_sun);
    place_light();
    update_shadow();
    update_terminator();
    terminator_timer = 1.0;
}

void HelgaSun::set_sun_in_orbit_frame(double beta, double phase_deg) {
    if (gravity == nullptr) {
        return;
    }
    const Vector3 v = gravity->get_true_velocity();
    const double along_ground = std::sqrt(static_cast<double>(v.x) * v.x + static_cast<double>(v.z) * v.z);
    double forward[3] = { 0.0, 0.0, -1.0 };
    if (along_ground >= 1.0) {
        forward[0] = v.x / along_ground;
        forward[2] = v.z / along_ground;
    }
    // up x forward: the orbit normal, along r x v.
    const double normal[3] = { forward[2], 0.0, -forward[0] };
    const double b = beta * DEG;
    const double p = phase_deg * DEG;
    const Vector3 direction(
            static_cast<real_t>(std::cos(b) * std::sin(p) * forward[0] + std::sin(b) * normal[0]),
            static_cast<real_t>(std::cos(b) * std::cos(p)),
            static_cast<real_t>(std::cos(b) * std::sin(p) * forward[2] + std::sin(b) * normal[2]));
    set_sun_direction(direction);
}

double HelgaSun::get_sun_elevation_deg() const {
    return std::asin(std::max(-1.0, std::min(1.0, toward_sun[1]))) / DEG;
}

void HelgaSun::_bind_methods() {
    ClassDB::bind_method(D_METHOD("get_light_path"), &HelgaSun::get_light_path);
    ClassDB::bind_method(D_METHOD("set_light_path", "path"), &HelgaSun::set_light_path);
    ClassDB::bind_method(D_METHOD("get_aircraft_path"), &HelgaSun::get_aircraft_path);
    ClassDB::bind_method(D_METHOD("set_aircraft_path", "path"), &HelgaSun::set_aircraft_path);
    ClassDB::bind_method(D_METHOD("get_follow_orbit"), &HelgaSun::get_follow_orbit);
    ClassDB::bind_method(D_METHOD("set_follow_orbit", "value"), &HelgaSun::set_follow_orbit);
    ClassDB::bind_method(D_METHOD("get_penumbra_m"), &HelgaSun::get_penumbra_m);
    ClassDB::bind_method(D_METHOD("set_penumbra_m", "value"), &HelgaSun::set_penumbra_m);
    ClassDB::bind_method(D_METHOD("get_sun_direction"), &HelgaSun::get_sun_direction);
    ClassDB::bind_method(D_METHOD("set_sun_direction", "direction"), &HelgaSun::set_sun_direction);
    ClassDB::bind_method(D_METHOD("set_sun_in_orbit_frame", "beta_deg", "phase_deg"), &HelgaSun::set_sun_in_orbit_frame);
    ClassDB::bind_method(D_METHOD("is_sunlit"), &HelgaSun::is_sunlit);
    ClassDB::bind_method(D_METHOD("get_shadow_depth_m"), &HelgaSun::get_shadow_depth_m);
    ClassDB::bind_method(D_METHOD("get_sun_elevation_deg"), &HelgaSun::get_sun_elevation_deg);
    ClassDB::bind_method(D_METHOD("get_beta_deg"), &HelgaSun::get_beta_deg);
    ClassDB::bind_method(D_METHOD("get_eclipse_fraction"), &HelgaSun::get_eclipse_fraction);
    ClassDB::bind_method(D_METHOD("get_seconds_to_terminator"), &HelgaSun::get_seconds_to_terminator);

    ADD_PROPERTY(PropertyInfo(Variant::NODE_PATH, "light_path"), "set_light_path", "get_light_path");
    ADD_PROPERTY(PropertyInfo(Variant::NODE_PATH, "aircraft_path"), "set_aircraft_path", "get_aircraft_path");
    ADD_PROPERTY(PropertyInfo(Variant::BOOL, "follow_orbit"), "set_follow_orbit", "get_follow_orbit");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "penumbra_m"), "set_penumbra_m", "get_penumbra_m");
}
