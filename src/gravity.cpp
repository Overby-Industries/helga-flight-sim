#include "gravity.h"
#include "aerodynamics.h"
#include "propulsion.h"
#include "reaction_control.h"

#include "abep/constants.hpp"
#include "abep/orbit.hpp"

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/classes/physics_direct_body_state3d.hpp>
#include <godot_cpp/classes/physics_server3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/object.hpp>
#include <godot_cpp/variant/transform3d.hpp>

#include <algorithm>
#include <cmath>
#include <limits>

using namespace godot;

namespace {
// Keeps r positive whatever a script does with the aircraft.
constexpr double MIN_ALTITUDE_M = -1000.0;
constexpr double PI = 3.14159265358979323846;

// The spacing of 32-bit floats around x: the most Jolt can resolve there.
double float_ulp(double x) {
    const float f = static_cast<float>(std::fabs(x));
    if (!(f >= std::numeric_limits<float>::min())) {
        return static_cast<double>(std::numeric_limits<float>::denorm_min());
    }
    return static_cast<double>(std::nextafter(f, std::numeric_limits<float>::infinity()) - f);
}

// How far a value Jolt produced may differ from the same arithmetic done in
// 64 bits, with nothing else acting: its last rounding, the rounding of the
// centre of mass to the body origin and back, and the force sums' own.
double rounding_tolerance(double got, double expected, double change) {
    return 4.0 * float_ulp(std::max(std::fabs(got), std::fabs(expected))) + 1e-6 * std::fabs(change) + 1e-7;
}
}

HelgaGravity::HelgaGravity() {}

HelgaGravity::~HelgaGravity() {}

double HelgaGravity::mu() const {
    return abep::constants::kEarthGM;
}

double HelgaGravity::get_surface_gravity_ms2() const {
    return mu() / (earth_radius_m * earth_radius_m);
}

Vector3 HelgaGravity::get_true_velocity() const {
    return Vector3(static_cast<real_t>(motion.vx), static_cast<real_t>(motion.vy), static_cast<real_t>(motion.vz));
}

double HelgaGravity::get_true_horizontal_speed_ms() const {
    return std::sqrt(motion.vx * motion.vx + motion.vz * motion.vz);
}

void HelgaGravity::_ready() {
    body = Object::cast_to<RigidBody3D>(get_parent());
    if (body == nullptr) {
        return;
    }
    for (int i = 0; i < body->get_child_count(); i++) {
        Node *child = body->get_child(i);
        if (aerodynamics == nullptr) {
            aerodynamics = Object::cast_to<HelgaAerodynamics>(child);
        }
        if (propulsion == nullptr) {
            propulsion = Object::cast_to<HelgaPropulsion>(child);
        }
        if (reaction_control == nullptr) {
            reaction_control = Object::cast_to<HelgaReactionControl>(child);
        }
    }
}

void HelgaGravity::acceleration(double gm, double radius, const Motion &m, const double other[3], double out[3]) {
    const double r = radius + std::max(m.altitude_m, MIN_ALTITUDE_M);
    const double climb_rate = m.vy / r;
    out[0] = -climb_rate * m.vx + other[0];
    out[1] = -gm / (r * r) + (m.vx * m.vx + m.vz * m.vz) / r + other[1];
    out[2] = -climb_rate * m.vz + other[2];
}

namespace {
double angular_rate(double radius, const HelgaGravity::Motion &m) {
    return std::sqrt(m.vx * m.vx + m.vz * m.vz) / (radius + std::max(m.altitude_m, MIN_ALTITUDE_M));
}
}

HelgaGravity::Motion HelgaGravity::rk4(double gm, double radius, const Motion &s, const double other[3], double dt) {
    const auto rate = [&](const Motion &m, double d[5]) {
        double a[3];
        acceleration(gm, radius, m, other, a);
        d[0] = m.vy;
        d[1] = a[0];
        d[2] = a[1];
        d[3] = a[2];
        d[4] = angular_rate(radius, m);
    };
    const auto ahead = [](const Motion &m, const double d[5], double h) {
        Motion out;
        out.altitude_m = m.altitude_m + h * d[0];
        out.vx = m.vx + h * d[1];
        out.vy = m.vy + h * d[2];
        out.vz = m.vz + h * d[3];
        out.angle_rad = m.angle_rad + h * d[4];
        return out;
    };
    double k1[5];
    double k2[5];
    double k3[5];
    double k4[5];
    rate(s, k1);
    rate(ahead(s, k1, 0.5 * dt), k2);
    rate(ahead(s, k2, 0.5 * dt), k3);
    rate(ahead(s, k3, dt), k4);
    double sum[5];
    for (int i = 0; i < 5; i++) {
        sum[i] = (k1[i] + 2.0 * k2[i] + 2.0 * k3[i] + k4[i]) / 6.0;
    }
    return ahead(s, sum, dt);
}

Vector3 HelgaGravity::reported_force(uint64_t frame) const {
    Vector3 force;
    if (aerodynamics != nullptr) {
        force += aerodynamics->get_applied_force(frame);
    }
    if (propulsion != nullptr) {
        force += propulsion->get_applied_force(frame);
    }
    if (reaction_control != nullptr) {
        force += reaction_control->get_applied_force(frame);
    }
    return force;
}

void HelgaGravity::_physics_process(double p_delta) {
    if (body == nullptr) {
        return;
    }
    const double dt = p_delta;
    const uint64_t frame = Engine::get_singleton()->get_physics_frames();
    const double mass = body->get_mass();
    const double gm = mu();
    const double radius = earth_radius_m;

    // The body as the last step left it. Jolt moves the centre of mass, so
    // that is the altitude carried here, not the body origin's.
    Vector3 com_offset;
    PhysicsDirectBodyState3D *state = PhysicsServer3D::get_singleton()->body_get_direct_state(body->get_rid());
    if (state != nullptr) {
        com_offset = state->get_center_of_mass();
    }
    const Vector3 origin = body->get_global_transform().origin;
    const double com_altitude = static_cast<double>(origin.y) + static_cast<double>(com_offset.y);
    const Vector3 velocity = body->get_linear_velocity();
    const bool held = body->is_freeze_enabled() || body->is_sleeping();
    const bool consecutive = stepped && step_frame + 1 == frame && !placed;
    // The angle round the Earth through the step just ended, from the state
    // it began with; the 64-bit integration below replaces it with its own.
    double angle = motion.angle_rad;
    if (consecutive) {
        angle += angular_rate(radius, motion) * dt;
    }
    Motion measured;
    measured.altitude_m = com_altitude;
    measured.vx = velocity.x;
    measured.vy = velocity.y;
    measured.vz = velocity.z;
    measured.angle_rad = angle;

    // 1. Carry the 64-bit state through the step that just ended, if that
    // step was made of the forces this node knows about and nothing else.
    // (Unless place() has just set it: then it is already the state now.)
    // A frame with no step since this node's last one (the game paused: the
    // physics stood still) leaves the body exactly as this node set it, and
    // the 64-bit state stands.
    const bool untouched = !consecutive && velocity == velocity_set
        && std::fabs(com_altitude - altitude_set) <= float_ulp(com_altitude);
    if (placed) {
        placed = false;
    } else if (precise && untouched) {
        // Nothing moved: keep the 64-bit state as it is.
    } else if (precise) {
        bool own_step = !held && dt > 0.0 && consecutive;
        double other[3] = { 0.0, 0.0, 0.0 };
        if (own_step) {
            const Vector3 other_force = reported_force(step_frame);
            other[0] = other_force.x / mass;
            other[1] = other_force.y / mass;
            other[2] = other_force.z / mass;
            const double set[3] = { velocity_set.x, velocity_set.y, velocity_set.z };
            const double applied[3] = { force_applied.x / mass, force_applied.y / mass, force_applied.z / mass };
            const double got[3] = { velocity.x, velocity.y, velocity.z };
            for (int i = 0; i < 3; i++) {
                const double change = dt * (applied[i] + other[i]);
                const double expected = set[i] + change;
                if (std::fabs(got[i] - expected) > rounding_tolerance(got[i], expected, change)) {
                    own_step = false;
                }
            }
            const double climb = static_cast<double>(velocity.y) * dt;
            const double expected_altitude = altitude_set + climb;
            if (std::fabs(com_altitude - expected_altitude) > rounding_tolerance(com_altitude, expected_altitude, climb)) {
                own_step = false;
            }
        }
        if (own_step) {
            truth = rk4(gm, radius, truth, other, dt);
        } else {
            truth = measured;
            resync_count++;
        }
    }

    // 2. Precise or not, for the coming step.
    const double altitude_now = precise ? truth.altitude_m : com_altitude;
    const bool want = precise_enabled && !held && altitude_now >= precise_above_m;
    if (want && !precise) {
        truth = measured;
    }
    precise = want;
    motion = precise ? truth : measured;

    // 3. Gravity and the curved-world terms for the coming step. Precise: the
    // step's average, from the same RK4 (other forces left out: they're added
    // next frame, once they're known); otherwise the value now.
    double a[3];
    const double none[3] = { 0.0, 0.0, 0.0 };
    if (precise && dt > 0.0) {
        const Motion next = rk4(gm, radius, truth, none, dt);
        a[0] = (next.vx - truth.vx) / dt;
        a[1] = (next.vy - truth.vy) / dt;
        a[2] = (next.vz - truth.vz) / dt;
    } else {
        acceleration(gm, radius, measured, none, a);
    }
    force_applied = Vector3(static_cast<real_t>(a[0] * mass), static_cast<real_t>(a[1] * mass), static_cast<real_t>(a[2] * mass));
    body->apply_central_force(force_applied);

    step_frame = frame;
    stepped = true;

    // 4. Hand the 64-bit state to the body: velocity always, and altitude once
    // they differ by more than a float step there.
    if (precise) {
        const Vector3 carried(static_cast<real_t>(truth.vx), static_cast<real_t>(truth.vy), static_cast<real_t>(truth.vz));
        if (carried != velocity) {
            body->set_linear_velocity(carried);
        }
        velocity_set = carried;
        const double error = truth.altitude_m - com_altitude;
        if (std::fabs(error) > float_ulp(com_altitude)) {
            Vector3 moved = origin;
            moved.y = static_cast<real_t>(static_cast<double>(origin.y) + error);
            body->set_global_position(moved);
            altitude_set = static_cast<double>(moved.y) + static_cast<double>(com_offset.y);
        } else {
            altitude_set = com_altitude;
        }
    }

    // 5. Readings.
    const double r = radius + std::max(motion.altitude_m, MIN_ALTITUDE_M);
    local_gravity_ms2 = gm / (r * r);
    orbital_velocity_ms = std::sqrt(gm / r);
    update_elements();
}

void HelgaGravity::place(double altitude_m, double vx, double vy, double vz) {
    if (body == nullptr) {
        return;
    }
    Vector3 com_offset;
    PhysicsDirectBodyState3D *state = PhysicsServer3D::get_singleton()->body_get_direct_state(body->get_rid());
    if (state != nullptr) {
        com_offset = state->get_center_of_mass();
    }
    Vector3 origin = body->get_global_transform().origin;
    origin.y = static_cast<real_t>(altitude_m - static_cast<double>(com_offset.y));
    body->set_global_position(origin);
    const Vector3 velocity(static_cast<real_t>(vx), static_cast<real_t>(vy), static_cast<real_t>(vz));
    body->set_linear_velocity(velocity);

    const double angle = motion.angle_rad;
    truth.altitude_m = altitude_m;
    truth.vx = vx;
    truth.vy = vy;
    truth.vz = vz;
    truth.angle_rad = angle;
    const bool held = body->is_freeze_enabled() || body->is_sleeping();
    precise = precise_enabled && !held && altitude_m >= precise_above_m;
    if (!precise) {
        truth.altitude_m = static_cast<double>(origin.y) + static_cast<double>(com_offset.y);
        truth.vx = velocity.x;
        truth.vy = velocity.y;
        truth.vz = velocity.z;
    }
    motion = truth;
    placed = true;
    update_elements();
}

void HelgaGravity::update_elements() {
    const double gm = mu();
    const double radius = earth_radius_m;
    abep::State s;
    s.r = abep::Vec3{ 0.0, radius + std::max(motion.altitude_m, MIN_ALTITUDE_M), 0.0 };
    s.v = abep::Vec3{ motion.vx, motion.vy, motion.vz };
    const double energy = abep::specific_energy(s);
    const abep::Vec3 h = abep::cross(s.r, s.v);
    const double h2 = abep::dot(h, h);
    eccentricity = std::sqrt(std::max(0.0, 1.0 + 2.0 * energy * h2 / (gm * gm)));
    orbit_bound = energy < 0.0;
    if (orbit_bound) {
        semi_major_axis_m = abep::semi_major_axis(s);
        apoapsis_altitude_m = semi_major_axis_m * (1.0 + eccentricity) - radius;
        periapsis_altitude_m = semi_major_axis_m * (1.0 - eccentricity) - radius;
        orbital_period_s = abep::orbital_period_two_body(semi_major_axis_m);
    } else {
        semi_major_axis_m = energy > 0.0 ? -gm / (2.0 * energy) : -std::numeric_limits<double>::infinity();
        apoapsis_altitude_m = 0.0;
        periapsis_altitude_m = h2 / gm / (1.0 + eccentricity) - radius;
        orbital_period_s = 0.0;
    }
}

PackedFloat64Array HelgaGravity::propagate_reference(double altitude_m, double horizontal_speed_ms, double vertical_speed_ms,
                                                     double seconds, double step_s, double radius_m) {
    abep::State s;
    s.r = abep::Vec3{ radius_m + altitude_m, 0.0, 0.0 };
    s.v = abep::Vec3{ vertical_speed_ms, horizontal_speed_ms, 0.0 };
    const auto two_body = [](double, const abep::State &st) { return abep::gravity_acceleration(st.r, false); };

    // In pieces of a minute, to follow the angle round more than one orbit.
    double angle = 0.0;
    double heading = std::atan2(s.r.y, s.r.x);
    double t = 0.0;
    while (t < seconds) {
        const double t1 = std::min(seconds, t + 60.0);
        s = abep::propagate(s, t, t1, std::max(step_s, 1e-3), two_body);
        const double now = std::atan2(s.r.y, s.r.x);
        double turned = now - heading;
        while (turned > PI) {
            turned -= 2.0 * PI;
        }
        while (turned <= -PI) {
            turned += 2.0 * PI;
        }
        angle += turned;
        heading = now;
        t = t1;
    }

    const double r = abep::norm(s.r);
    const abep::Vec3 h = abep::cross(s.r, s.v);
    PackedFloat64Array out;
    out.push_back(r - radius_m);
    out.push_back(abep::dot(s.v, s.r) / r);
    out.push_back(h.z / r);
    out.push_back(angle);
    return out;
}

void HelgaGravity::_bind_methods() {
    ClassDB::bind_method(D_METHOD("get_local_gravity_ms2"), &HelgaGravity::get_local_gravity_ms2);
    ClassDB::bind_method(D_METHOD("get_orbital_velocity_ms"), &HelgaGravity::get_orbital_velocity_ms);

    ClassDB::bind_method(D_METHOD("get_earth_radius_m"), &HelgaGravity::get_earth_radius_m);
    ClassDB::bind_method(D_METHOD("set_earth_radius_m", "value"), &HelgaGravity::set_earth_radius_m);
    ClassDB::bind_method(D_METHOD("get_surface_gravity_ms2"), &HelgaGravity::get_surface_gravity_ms2);
    ClassDB::bind_method(D_METHOD("get_gravitational_parameter"), &HelgaGravity::get_gravitational_parameter);

    ClassDB::bind_method(D_METHOD("get_precise_enabled"), &HelgaGravity::get_precise_enabled);
    ClassDB::bind_method(D_METHOD("set_precise_enabled", "value"), &HelgaGravity::set_precise_enabled);
    ClassDB::bind_method(D_METHOD("get_precise_above_m"), &HelgaGravity::get_precise_above_m);
    ClassDB::bind_method(D_METHOD("set_precise_above_m", "value"), &HelgaGravity::set_precise_above_m);
    ClassDB::bind_method(D_METHOD("is_precise"), &HelgaGravity::is_precise);
    ClassDB::bind_method(D_METHOD("get_resync_count"), &HelgaGravity::get_resync_count);

    ClassDB::bind_method(D_METHOD("get_true_altitude_m"), &HelgaGravity::get_true_altitude_m);
    ClassDB::bind_method(D_METHOD("get_true_velocity"), &HelgaGravity::get_true_velocity);
    ClassDB::bind_method(D_METHOD("get_true_vertical_speed_ms"), &HelgaGravity::get_true_vertical_speed_ms);
    ClassDB::bind_method(D_METHOD("get_true_horizontal_speed_ms"), &HelgaGravity::get_true_horizontal_speed_ms);
    ClassDB::bind_method(D_METHOD("get_downrange_angle_rad"), &HelgaGravity::get_downrange_angle_rad);
    ClassDB::bind_method(D_METHOD("set_downrange_angle_rad", "value"), &HelgaGravity::set_downrange_angle_rad);

    ClassDB::bind_method(D_METHOD("get_semi_major_axis_m"), &HelgaGravity::get_semi_major_axis_m);
    ClassDB::bind_method(D_METHOD("get_eccentricity"), &HelgaGravity::get_eccentricity);
    ClassDB::bind_method(D_METHOD("get_apoapsis_altitude_m"), &HelgaGravity::get_apoapsis_altitude_m);
    ClassDB::bind_method(D_METHOD("get_periapsis_altitude_m"), &HelgaGravity::get_periapsis_altitude_m);
    ClassDB::bind_method(D_METHOD("get_orbital_period_s"), &HelgaGravity::get_orbital_period_s);
    ClassDB::bind_method(D_METHOD("is_orbit_bound"), &HelgaGravity::is_orbit_bound);

    ClassDB::bind_method(D_METHOD("place", "altitude_m", "vx", "vy", "vz"), &HelgaGravity::place);
    ClassDB::bind_static_method("HelgaGravity",
            D_METHOD("propagate_reference", "altitude_m", "horizontal_speed_ms", "vertical_speed_ms", "seconds", "step_s", "radius_m"),
            &HelgaGravity::propagate_reference);

    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "earth_radius_m"), "set_earth_radius_m", "get_earth_radius_m");
    ADD_PROPERTY(PropertyInfo(Variant::BOOL, "precise_enabled"), "set_precise_enabled", "get_precise_enabled");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "precise_above_m"), "set_precise_above_m", "get_precise_above_m");
}
