#include "aerodynamics.h"
#include "aero_surface.h"
#include "air_density.h"

#include <godot_cpp/classes/engine.hpp>

#include <godot_cpp/classes/physics_direct_body_state3d.hpp>
#include <godot_cpp/classes/physics_server3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/object.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/transform3d.hpp>

#include <algorithm>
#include <cmath>

using namespace godot;

namespace {
constexpr double RAD_TO_DEG = 57.29577951308232;
}

HelgaAerodynamics::HelgaAerodynamics() {}

HelgaAerodynamics::~HelgaAerodynamics() {}

void HelgaAerodynamics::_ready() {
    body = Object::cast_to<RigidBody3D>(get_parent());

    surfaces.clear();
    for (int i = 0; i < get_child_count(); i++) {
        HelgaAeroSurface *surface = Object::cast_to<HelgaAeroSurface>(get_child(i));
        if (surface != nullptr) {
            surfaces.push_back(surface);
        }
    }
}

Vector3 HelgaAerodynamics::surface_force(HelgaAeroSurface *surface, const Basis &surface_basis, const Vector3 &offset,
                                         const Vector3 &velocity, const Vector3 &angular_velocity) const {
    // Velocity of the air at this specific point on the airframe --
    // the body's velocity at the center of mass plus the velocity
    // contributed by the body's own rotation. This is what lets
    // roll/yaw/pitch rate change each surface's effective angle of
    // attack on its own, without a hand-tuned damping coefficient.
    Vector3 point_velocity = velocity + angular_velocity.cross(offset);
    Vector3 local_wind = surface_basis.xform_inv(point_velocity);

    double control_input = elevator * surface->get_elevator_gain()
        + aileron * surface->get_aileron_gain()
        + rudder * surface->get_rudder_gain();
    Vector3 local_force = surface->compute_force(local_wind, air_density, control_input, flaps, rudder, spoilers);
    // Continuum lift and drag fade out as the flow turns free-molecular.
    return surface_basis.xform(local_force) * static_cast<real_t>(continuum_scale);
}

double HelgaAerodynamics::projected_area(const Vector3 &flow_dir_body) const {
    return frontal_area_m2 * std::fabs(flow_dir_body.z) + planform_area_m2 * std::fabs(flow_dir_body.y)
        + side_area_m2 * std::fabs(flow_dir_body.x);
}

double HelgaAerodynamics::get_density_at(double altitude_m) const {
    return helga::air::density(altitude_m, air_density_sea_level, atmosphere_scale_height);
}

Vector3 HelgaAerodynamics::apply_substepped(double p_delta, int substeps) {
    PhysicsDirectBodyState3D *state = PhysicsServer3D::get_singleton()->body_get_direct_state(body->get_rid());
    if (state == nullptr) {
        return Vector3();
    }
    Vector3 origin = body->get_global_transform().origin;
    Vector3 velocity = body->get_linear_velocity();
    Vector3 angular_velocity = body->get_angular_velocity();
    Vector3 center_of_mass = state->get_center_of_mass(); // from the origin, world axes
    Basis inverse_inertia = state->get_inverse_inertia_tensor();
    double inverse_mass = state->get_inverse_mass();
    double dt = p_delta / substeps;

    Basis turned; // predicted rotation since the start of this tick
    Vector3 force_sum;
    Vector3 torque_sum;
    for (int step = 0; step < substeps; step++) {
        Vector3 force;
        Vector3 torque;
        Vector3 com_now = turned.xform(center_of_mass);
        for (HelgaAeroSurface *surface : surfaces) {
            Transform3D surface_xform = surface->get_global_transform();
            Vector3 offset = turned.xform(surface_xform.origin - origin);
            Vector3 f = surface_force(surface, turned * surface_xform.basis, offset, velocity, angular_velocity);
            force += f;
            torque += (offset - com_now).cross(f);
        }
        force_sum += force;
        torque_sum += torque;

        velocity += force * static_cast<real_t>(inverse_mass * dt);
        angular_velocity += inverse_inertia.xform(torque) * static_cast<real_t>(dt);
        double rate = angular_velocity.length();
        if (rate > 1e-6) {
            turned = Basis(angular_velocity / static_cast<real_t>(rate), static_cast<real_t>(rate * dt)) * turned;
        }
    }

    real_t share = static_cast<real_t>(1.0 / substeps);
    body->apply_central_force(force_sum * share);
    body->apply_torque(torque_sum * static_cast<real_t>((1.0 - entry_trim) / substeps));
    return force_sum * share;
}

void HelgaAerodynamics::_physics_process(double p_delta) {
    if (body == nullptr || surfaces.empty()) {
        return;
    }

    Vector3 com_velocity = body->get_linear_velocity();
    Vector3 angular_velocity = body->get_angular_velocity();
    Vector3 com_position = body->get_global_transform().origin;

    air_density = helga::air::density(static_cast<double>(com_position.y), air_density_sea_level, atmosphere_scale_height);
    double knudsen = helga::air::mean_free_path_m(air_density) / std::max(rarefied_reference_length_m, 1e-3);
    free_molecular_fraction = helga::air::free_molecular_fraction(knudsen);
    continuum_scale = 1.0 - free_molecular_fraction;

    double stiffness = air_density * static_cast<double>(com_velocity.length());
    int substeps = std::min(std::max(static_cast<int>(std::ceil(stiffness / substep_density_speed)), 1), max_substeps);

    Vector3 total_force;
    if (substeps == 1) {
        for (HelgaAeroSurface *surface : surfaces) {
            Transform3D surface_xform = surface->get_global_transform();
            Vector3 offset = surface_xform.origin - com_position;
            Vector3 force = surface_force(surface, surface_xform.basis, offset, com_velocity, angular_velocity);
            if (entry_trim > 0.0) {
                // The trimmed share acts through the centre of mass.
                body->apply_central_force(force * static_cast<real_t>(entry_trim));
                body->apply_force(force * static_cast<real_t>(1.0 - entry_trim), offset);
            } else {
                body->apply_force(force, offset);
            }
            total_force += force;
        }
    } else {
        total_force = apply_substepped(p_delta, substeps);
    }

    Basis body_basis = body->get_global_transform().basis;
    double speed = static_cast<double>(com_velocity.length());

    // Free-molecular drag, along the flow at the centre of mass.
    if (free_molecular_fraction > 0.0 && speed > 0.01) {
        Vector3 travel = com_velocity / static_cast<real_t>(speed);
        double area = projected_area(body_basis.xform_inv(travel));
        double drag = free_molecular_fraction * 0.5 * air_density * speed * speed * free_molecular_drag_coefficient * area;
        Vector3 force = -travel * static_cast<real_t>(drag);
        body->apply_central_force(force);
        total_force += force;
    }

    // The lifting body, in an entry only (see the class comment).
    if (entry_trim > 0.0 && speed > 0.01) {
        double normal = static_cast<double>(body_basis.xform_inv(com_velocity / static_cast<real_t>(speed)).y);
        double lift = entry_trim * continuum_scale * 0.5 * air_density * speed * speed * entry_body_area_m2 * 2.0 * normal * std::fabs(normal);
        Vector3 force = body_basis.get_column(1) * static_cast<real_t>(-lift);
        body->apply_central_force(force);
        total_force += force;
    }

    applied_force = total_force;
    applied_frame = Engine::get_singleton()->get_physics_frames();
    drag_force_n = speed > 0.01 ? -static_cast<double>(total_force.dot(com_velocity)) / speed : 0.0;

    // Whole-aircraft readings for HUD/debug/future FSM guard conditions --
    // separate from each surface's own local angle of attack above.
    Vector3 body_local_vel = body_basis.xform_inv(com_velocity);
    airspeed = body_local_vel.length();
    if (airspeed > 0.01) {
        angle_of_attack_deg = std::atan2(-body_local_vel.y, -body_local_vel.z) * RAD_TO_DEG;
        double sin_beta = std::min(std::max(body_local_vel.x / airspeed, -1.0), 1.0);
        sideslip_deg = std::asin(sin_beta) * RAD_TO_DEG;
    } else {
        angle_of_attack_deg = 0.0;
        sideslip_deg = 0.0;
    }
}

void HelgaAerodynamics::_bind_methods() {
    ClassDB::bind_method(D_METHOD("get_elevator"), &HelgaAerodynamics::get_elevator);
    ClassDB::bind_method(D_METHOD("set_elevator", "value"), &HelgaAerodynamics::set_elevator);
    ClassDB::bind_method(D_METHOD("get_aileron"), &HelgaAerodynamics::get_aileron);
    ClassDB::bind_method(D_METHOD("set_aileron", "value"), &HelgaAerodynamics::set_aileron);
    ClassDB::bind_method(D_METHOD("get_rudder"), &HelgaAerodynamics::get_rudder);
    ClassDB::bind_method(D_METHOD("set_rudder", "value"), &HelgaAerodynamics::set_rudder);
    ClassDB::bind_method(D_METHOD("get_flaps"), &HelgaAerodynamics::get_flaps);
    ClassDB::bind_method(D_METHOD("set_flaps", "value"), &HelgaAerodynamics::set_flaps);
    ClassDB::bind_method(D_METHOD("get_spoilers"), &HelgaAerodynamics::get_spoilers);
    ClassDB::bind_method(D_METHOD("set_spoilers", "value"), &HelgaAerodynamics::set_spoilers);

    ClassDB::bind_method(D_METHOD("get_air_density_sea_level"), &HelgaAerodynamics::get_air_density_sea_level);
    ClassDB::bind_method(D_METHOD("set_air_density_sea_level", "value"), &HelgaAerodynamics::set_air_density_sea_level);
    ClassDB::bind_method(D_METHOD("get_atmosphere_scale_height"), &HelgaAerodynamics::get_atmosphere_scale_height);
    ClassDB::bind_method(D_METHOD("set_atmosphere_scale_height", "value"), &HelgaAerodynamics::set_atmosphere_scale_height);

    ClassDB::bind_method(D_METHOD("get_entry_trim"), &HelgaAerodynamics::get_entry_trim);
    ClassDB::bind_method(D_METHOD("set_entry_trim", "value"), &HelgaAerodynamics::set_entry_trim);
    ClassDB::bind_method(D_METHOD("get_entry_body_area_m2"), &HelgaAerodynamics::get_entry_body_area_m2);
    ClassDB::bind_method(D_METHOD("set_entry_body_area_m2", "value"), &HelgaAerodynamics::set_entry_body_area_m2);
    ClassDB::bind_method(D_METHOD("get_airspeed"), &HelgaAerodynamics::get_airspeed);
    ClassDB::bind_method(D_METHOD("get_angle_of_attack_deg"), &HelgaAerodynamics::get_angle_of_attack_deg);
    ClassDB::bind_method(D_METHOD("get_sideslip_deg"), &HelgaAerodynamics::get_sideslip_deg);
    ClassDB::bind_method(D_METHOD("get_air_density"), &HelgaAerodynamics::get_air_density);
    ClassDB::bind_method(D_METHOD("get_density_at", "altitude_m"), &HelgaAerodynamics::get_density_at);
    ClassDB::bind_method(D_METHOD("get_free_molecular_fraction"), &HelgaAerodynamics::get_free_molecular_fraction);
    ClassDB::bind_method(D_METHOD("get_drag_force_n"), &HelgaAerodynamics::get_drag_force_n);

    ClassDB::bind_method(D_METHOD("get_free_molecular_drag_coefficient"), &HelgaAerodynamics::get_free_molecular_drag_coefficient);
    ClassDB::bind_method(D_METHOD("set_free_molecular_drag_coefficient", "value"), &HelgaAerodynamics::set_free_molecular_drag_coefficient);
    ClassDB::bind_method(D_METHOD("get_frontal_area_m2"), &HelgaAerodynamics::get_frontal_area_m2);
    ClassDB::bind_method(D_METHOD("set_frontal_area_m2", "value"), &HelgaAerodynamics::set_frontal_area_m2);
    ClassDB::bind_method(D_METHOD("get_planform_area_m2"), &HelgaAerodynamics::get_planform_area_m2);
    ClassDB::bind_method(D_METHOD("set_planform_area_m2", "value"), &HelgaAerodynamics::set_planform_area_m2);
    ClassDB::bind_method(D_METHOD("get_side_area_m2"), &HelgaAerodynamics::get_side_area_m2);
    ClassDB::bind_method(D_METHOD("set_side_area_m2", "value"), &HelgaAerodynamics::set_side_area_m2);
    ClassDB::bind_method(D_METHOD("get_rarefied_reference_length_m"), &HelgaAerodynamics::get_rarefied_reference_length_m);
    ClassDB::bind_method(D_METHOD("set_rarefied_reference_length_m", "value"), &HelgaAerodynamics::set_rarefied_reference_length_m);

    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "elevator", PROPERTY_HINT_RANGE, "-1,1,0.01"), "set_elevator", "get_elevator");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "aileron", PROPERTY_HINT_RANGE, "-1,1,0.01"), "set_aileron", "get_aileron");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "rudder", PROPERTY_HINT_RANGE, "-1,1,0.01"), "set_rudder", "get_rudder");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "flaps", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_flaps", "get_flaps");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "spoilers", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_spoilers", "get_spoilers");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "entry_trim", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_entry_trim", "get_entry_trim");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "entry_body_area_m2"), "set_entry_body_area_m2", "get_entry_body_area_m2");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "air_density_sea_level"), "set_air_density_sea_level", "get_air_density_sea_level");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "atmosphere_scale_height"), "set_atmosphere_scale_height", "get_atmosphere_scale_height");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "free_molecular_drag_coefficient"), "set_free_molecular_drag_coefficient", "get_free_molecular_drag_coefficient");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "frontal_area_m2"), "set_frontal_area_m2", "get_frontal_area_m2");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "planform_area_m2"), "set_planform_area_m2", "get_planform_area_m2");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "side_area_m2"), "set_side_area_m2", "get_side_area_m2");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "rarefied_reference_length_m"), "set_rarefied_reference_length_m", "get_rarefied_reference_length_m");
}
