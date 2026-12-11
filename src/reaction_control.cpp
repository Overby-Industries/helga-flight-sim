#include "reaction_control.h"
#include "aerodynamics.h"
#include "flight_computer.h"
#include "station_keeping.h"

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/classes/project_settings.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/object.hpp>
#include <godot_cpp/variant/quaternion.hpp>
#include <godot_cpp/variant/transform3d.hpp>

#include <algorithm>
#include <cmath>

using namespace godot;

namespace {
constexpr double DEG = 0.017453292519943295;
constexpr double STANDARD_GRAVITY = 9.80665; // specific impulse's g0
// Rates under this count as nulled, and the attitude is captured, rad/s.
constexpr double NULLED_RATE = 0.2 * DEG;

double clamp_abs(double v, double limit) {
    return std::min(std::max(v, -limit), limit);
}
}

HelgaReactionControl::HelgaReactionControl() {}

HelgaReactionControl::~HelgaReactionControl() {}

void HelgaReactionControl::_ready() {
    body = Object::cast_to<RigidBody3D>(get_parent());
    if (body == nullptr) {
        return;
    }
    for (int i = 0; i < body->get_child_count(); i++) {
        Node *child = body->get_child(i);
        if (aerodynamics == nullptr) {
            aerodynamics = Object::cast_to<HelgaAerodynamics>(child);
        }
        if (flight_computer == nullptr) {
            flight_computer = Object::cast_to<HelgaFlightComputer>(child);
        }
        if (station_keeping == nullptr) {
            station_keeping = Object::cast_to<HelgaStationKeeping>(child);
        }
    }
    ProjectSettings *settings = ProjectSettings::get_singleton();
    if (settings != nullptr && settings->has_setting("physics/3d/default_angular_damp")) {
        default_angular_damp = static_cast<double>(settings->get_setting("physics/3d/default_angular_damp"));
    }
    propellant_kg = std::min(propellant_kg, propellant_capacity_kg);
}

void HelgaReactionControl::set_commands(double pitch, double roll, double yaw) {
    pitch_command = clamp_abs(pitch, 1.0);
    roll_command = clamp_abs(roll, 1.0);
    yaw_command = clamp_abs(yaw, 1.0);
}

bool HelgaReactionControl::in_rcs_phase() const {
    if (flight_computer == nullptr) {
        return false;
    }
    switch (flight_computer->get_current_state()) {
        case ASCENT:
        case ORBIT:
        case REENTRY:
        case STATE_SHALLOW_REENTRY_CONTINGENCY:
        case STATE_THERMAL_OVERLOAD:
            return true;
        default:
            return false;
    }
}

void HelgaReactionControl::apply_damping(bool rcs_phase) {
    if (rcs_phase) {
        // Fades out with the dynamic pressure; at and above the arming
        // pressure it is the engine default, exactly as before.
        double fade = arm_dynamic_pressure_pa > 0.0 ? std::min(1.0, dynamic_pressure_pa / arm_dynamic_pressure_pa) : 1.0;
        body->set_angular_damp_mode(RigidBody3D::DAMP_MODE_REPLACE);
        body->set_angular_damp(static_cast<real_t>(default_angular_damp * fade));
        damping_replaced = true;
    } else if (damping_replaced) {
        // Back to the scene's own setting: the engine default, combined.
        body->set_angular_damp_mode(RigidBody3D::DAMP_MODE_COMBINE);
        body->set_angular_damp(0.0f);
        damping_replaced = false;
    }
}

Basis HelgaReactionControl::prograde_attitude(const Basis &current) const {
    Vector3 velocity = body->get_linear_velocity();
    if (velocity.length() < 1.0f) {
        return current;
    }
    Vector3 forward = velocity.normalized();
    Vector3 back = -forward;
    // Wings level: the right wing in the horizontal plane. Straight up or
    // down there is no level, so the current right wing is kept.
    Vector3 right = Vector3(0.0, 1.0, 0.0).cross(back);
    if (right.length() < 0.05f) {
        right = current.get_column(0);
        right -= back * right.dot(back);
    }
    right = right.normalized();
    Vector3 up = back.cross(right).normalized();
    return Basis(right, up, back);
}

void HelgaReactionControl::attitude_error(const Basis &current, const Basis &target, double out[3]) const {
    // The rotation that takes the current attitude to the target, in world
    // axes, as a rotation vector; then in body axes.
    Quaternion turn = (target * current.transposed()).get_rotation_quaternion();
    if (turn.w < 0.0f) {
        turn = -turn;
    }
    Vector3 v(turn.x, turn.y, turn.z);
    double s = static_cast<double>(v.length());
    Vector3 rotation;
    if (s > 1e-9) {
        double angle = 2.0 * std::atan2(s, static_cast<double>(turn.w));
        rotation = v * static_cast<real_t>(angle / s);
    }
    Vector3 in_body = current.xform_inv(rotation);
    out[PITCH] = in_body.x;
    out[YAW] = -in_body.y;
    out[ROLL] = -in_body.z;
}

void HelgaReactionControl::_physics_process(double p_delta) {
    if (body == nullptr) {
        return;
    }
    const double dt = p_delta;
    applied_frame = Engine::get_singleton()->get_physics_frames();
    applied_force = Vector3();

    dynamic_pressure_pa = 0.0;
    if (aerodynamics != nullptr) {
        double airspeed = aerodynamics->get_airspeed();
        dynamic_pressure_pa = 0.5 * aerodynamics->get_air_density() * airspeed * airspeed;
    }
    const bool phase = in_rcs_phase();
    // Physics, not the RCS switch: in vacuum nothing damps a rotation.
    apply_damping(phase);
    armed = enabled && !inhibited && phase && dynamic_pressure_pa < arm_dynamic_pressure_pa && propellant_kg > 0.0;
    if (!armed || !(dt > 0.0)) {
        firing[PITCH] = firing[YAW] = firing[ROLL] = 0;
        hold_error[0] = hold_error[1] = hold_error[2] = 0.0;
        holding = false;
        nulling = false;
        prograde = false;
        return;
    }

    const Basis basis = body->get_global_transform().basis.orthonormalized();
    const Vector3 spin = basis.xform_inv(body->get_angular_velocity());
    const double rate[3] = { spin.x, -spin.y, -spin.z }; // pitch up, yaw right, roll right
    const double stick[3] = { pitch_command, yaw_command, roll_command };
    const double max_rate[3] = { max_pitch_rate_dps * DEG, max_yaw_rate_dps * DEG, max_roll_rate_dps * DEG };
    const bool centred = std::fabs(stick[0]) < stick_center && std::fabs(stick[1]) < stick_center && std::fabs(stick[2]) < stick_center;
    const bool keeping_station = station_keeping != nullptr && station_keeping->is_engaged();

    double command[3] = { 0.0, 0.0, 0.0 };
    bool hold_law = false;
    if (!centred) {
        // Rate command: the stick sets the rate in each axis.
        holding = false;
        nulling = false;
        prograde = false;
        for (int i = 0; i < 3; i++) {
            command[i] = stick[i] * max_rate[i];
        }
    } else if (keeping_station) {
        // Station keeping's hold: nose along the velocity, wings level.
        prograde = true;
        holding = false;
        nulling = false;
        hold_attitude = prograde_attitude(basis);
        hold_law = true;
    } else {
        // Let go: null the rates, then hold the attitude they stopped at.
        prograde = false;
        if (!holding && !nulling) {
            nulling = true;
        }
        if (nulling && std::fabs(rate[0]) < NULLED_RATE && std::fabs(rate[1]) < NULLED_RATE && std::fabs(rate[2]) < NULLED_RATE) {
            nulling = false;
            holding = true;
            hold_attitude = basis;
        }
        hold_law = holding;
    }
    hold_error[0] = hold_error[1] = hold_error[2] = 0.0;
    if (hold_law) {
        double error[3];
        attitude_error(basis, hold_attitude, error);
        for (int i = 0; i < 3; i++) {
            hold_error[i] = error[i];
            command[i] = std::fabs(error[i]) < attitude_deadband_deg * DEG
                ? 0.0
                : clamp_abs(attitude_gain * error[i], hold_rate_max_dps * DEG);
        }
    }

    // On/off jets with a rate deadband: a jet starts once the rate is off by
    // more than the deadband and stops when it reaches the command.
    const double deadband = rate_deadband_dps * DEG;
    for (int i = 0; i < 3; i++) {
        double error = command[i] - rate[i];
        if ((firing[i] > 0 && error <= 0.0) || (firing[i] < 0 && error >= 0.0)) {
            firing[i] = 0;
        }
        if (firing[i] == 0) {
            firing[i] = error > deadband ? 1 : (error < -deadband ? -1 : 0);
        }
    }

    // Propellant for this tick; what's left if the tank runs dry.
    double thrust = (std::abs(firing[PITCH]) + std::abs(firing[YAW])) * nose_jet_thrust_n + std::abs(firing[ROLL]) * 2.0 * roll_jet_thrust_n;
    double needed = specific_impulse_s > 0.0 ? thrust * dt / (specific_impulse_s * STANDARD_GRAVITY) : 0.0;
    double share = 1.0;
    if (needed > propellant_kg) {
        share = needed > 0.0 ? propellant_kg / needed : 0.0;
        needed = propellant_kg;
    }
    propellant_kg -= needed;
    propellant_used_kg += needed;

    struct Jet {
        Vector3 position; // body axes, from the body origin
        Vector3 force;    // body axes
    };
    Jet jets[4];
    int count = 0;
    const double nose = nose_jet_thrust_n * share;
    const double tip = roll_jet_thrust_n * share;
    if (firing[PITCH] != 0) {
        jets[count++] = { nose_jet_position, Vector3(0.0, static_cast<real_t>(firing[PITCH] * nose), 0.0) };
    }
    if (firing[YAW] != 0) {
        jets[count++] = { nose_jet_position, Vector3(static_cast<real_t>(firing[YAW] * nose), 0.0, 0.0) };
    }
    if (firing[ROLL] != 0) {
        // Roll right: the left tip pushes up and the right tip down.
        const real_t up = static_cast<real_t>(firing[ROLL] * tip);
        jets[count++] = { Vector3(static_cast<real_t>(-roll_jet_span_m), nose_jet_position.y, static_cast<real_t>(roll_jet_z_m)), Vector3(0.0, up, 0.0) };
        jets[count++] = { Vector3(static_cast<real_t>(roll_jet_span_m), nose_jet_position.y, static_cast<real_t>(roll_jet_z_m)), Vector3(0.0, -up, 0.0) };
    }
    for (int i = 0; i < count; i++) {
        Vector3 force = basis.xform(jets[i].force);
        body->apply_force(force, basis.xform(jets[i].position));
        applied_force += force;
    }
}

Vector3 HelgaReactionControl::get_attitude_error_deg() const {
    return Vector3(static_cast<real_t>(hold_error[PITCH] / DEG), static_cast<real_t>(hold_error[YAW] / DEG),
            static_cast<real_t>(hold_error[ROLL] / DEG));
}

Vector3 HelgaReactionControl::get_body_rates_dps() const {
    if (body == nullptr) {
        return Vector3();
    }
    Vector3 spin = body->get_global_transform().basis.orthonormalized().xform_inv(body->get_angular_velocity());
    return Vector3(static_cast<real_t>(spin.x / DEG), static_cast<real_t>(-spin.y / DEG), static_cast<real_t>(-spin.z / DEG));
}

bool HelgaReactionControl::is_needed() const {
    return !inhibited && in_rcs_phase() && dynamic_pressure_pa < arm_dynamic_pressure_pa;
}

String HelgaReactionControl::get_mode_name() const {
    if (!enabled) {
        return "OFF";
    }
    if (propellant_kg <= 0.0) {
        return "EMPTY";
    }
    if (!armed) {
        return "STANDBY";
    }
    if (prograde) {
        return "PROGRADE";
    }
    if (holding) {
        return "HOLD";
    }
    if (nulling) {
        return "NULL";
    }
    return "RATE";
}

String HelgaReactionControl::get_firing_text() const {
    const char *names[3] = { "P", "Y", "R" };
    String text;
    for (int i = 0; i < 3; i++) {
        if (firing[i] != 0) {
            if (!text.is_empty()) {
                text += " ";
            }
            text += String(names[i]) + (firing[i] > 0 ? "+" : "-");
        }
    }
    return text;
}

void HelgaReactionControl::_bind_methods() {
    ClassDB::bind_method(D_METHOD("set_commands", "pitch", "roll", "yaw"), &HelgaReactionControl::set_commands);
    ClassDB::bind_method(D_METHOD("get_enabled"), &HelgaReactionControl::get_enabled);
    ClassDB::bind_method(D_METHOD("set_enabled", "value"), &HelgaReactionControl::set_enabled);
    ClassDB::bind_method(D_METHOD("get_inhibited"), &HelgaReactionControl::get_inhibited);
    ClassDB::bind_method(D_METHOD("set_inhibited", "value"), &HelgaReactionControl::set_inhibited);
    ClassDB::bind_method(D_METHOD("is_armed"), &HelgaReactionControl::is_armed);
    ClassDB::bind_method(D_METHOD("is_needed"), &HelgaReactionControl::is_needed);
    ClassDB::bind_method(D_METHOD("get_mode_name"), &HelgaReactionControl::get_mode_name);
    ClassDB::bind_method(D_METHOD("get_firing_text"), &HelgaReactionControl::get_firing_text);
    ClassDB::bind_method(D_METHOD("get_firing", "axis"), &HelgaReactionControl::get_firing);
    ClassDB::bind_method(D_METHOD("get_dynamic_pressure_pa"), &HelgaReactionControl::get_dynamic_pressure_pa);
    ClassDB::bind_method(D_METHOD("is_holding_attitude"), &HelgaReactionControl::is_holding_attitude);
    ClassDB::bind_method(D_METHOD("get_attitude_error_deg"), &HelgaReactionControl::get_attitude_error_deg);
    ClassDB::bind_method(D_METHOD("get_body_rates_dps"), &HelgaReactionControl::get_body_rates_dps);
    ClassDB::bind_method(D_METHOD("get_propellant_used_kg"), &HelgaReactionControl::get_propellant_used_kg);

    ClassDB::bind_method(D_METHOD("get_nose_jet_position"), &HelgaReactionControl::get_nose_jet_position);
    ClassDB::bind_method(D_METHOD("set_nose_jet_position", "value"), &HelgaReactionControl::set_nose_jet_position);
    ClassDB::bind_method(D_METHOD("get_nose_jet_thrust_n"), &HelgaReactionControl::get_nose_jet_thrust_n);
    ClassDB::bind_method(D_METHOD("set_nose_jet_thrust_n", "value"), &HelgaReactionControl::set_nose_jet_thrust_n);
    ClassDB::bind_method(D_METHOD("get_roll_jet_span_m"), &HelgaReactionControl::get_roll_jet_span_m);
    ClassDB::bind_method(D_METHOD("set_roll_jet_span_m", "value"), &HelgaReactionControl::set_roll_jet_span_m);
    ClassDB::bind_method(D_METHOD("get_roll_jet_z_m"), &HelgaReactionControl::get_roll_jet_z_m);
    ClassDB::bind_method(D_METHOD("set_roll_jet_z_m", "value"), &HelgaReactionControl::set_roll_jet_z_m);
    ClassDB::bind_method(D_METHOD("get_roll_jet_thrust_n"), &HelgaReactionControl::get_roll_jet_thrust_n);
    ClassDB::bind_method(D_METHOD("set_roll_jet_thrust_n", "value"), &HelgaReactionControl::set_roll_jet_thrust_n);
    ClassDB::bind_method(D_METHOD("get_specific_impulse_s"), &HelgaReactionControl::get_specific_impulse_s);
    ClassDB::bind_method(D_METHOD("set_specific_impulse_s", "value"), &HelgaReactionControl::set_specific_impulse_s);
    ClassDB::bind_method(D_METHOD("get_propellant_capacity_kg"), &HelgaReactionControl::get_propellant_capacity_kg);
    ClassDB::bind_method(D_METHOD("set_propellant_capacity_kg", "value"), &HelgaReactionControl::set_propellant_capacity_kg);
    ClassDB::bind_method(D_METHOD("get_propellant_kg"), &HelgaReactionControl::get_propellant_kg);
    ClassDB::bind_method(D_METHOD("set_propellant_kg", "value"), &HelgaReactionControl::set_propellant_kg);

    ClassDB::bind_method(D_METHOD("get_arm_dynamic_pressure_pa"), &HelgaReactionControl::get_arm_dynamic_pressure_pa);
    ClassDB::bind_method(D_METHOD("set_arm_dynamic_pressure_pa", "value"), &HelgaReactionControl::set_arm_dynamic_pressure_pa);
    ClassDB::bind_method(D_METHOD("get_max_pitch_rate_dps"), &HelgaReactionControl::get_max_pitch_rate_dps);
    ClassDB::bind_method(D_METHOD("set_max_pitch_rate_dps", "value"), &HelgaReactionControl::set_max_pitch_rate_dps);
    ClassDB::bind_method(D_METHOD("get_max_yaw_rate_dps"), &HelgaReactionControl::get_max_yaw_rate_dps);
    ClassDB::bind_method(D_METHOD("set_max_yaw_rate_dps", "value"), &HelgaReactionControl::set_max_yaw_rate_dps);
    ClassDB::bind_method(D_METHOD("get_max_roll_rate_dps"), &HelgaReactionControl::get_max_roll_rate_dps);
    ClassDB::bind_method(D_METHOD("set_max_roll_rate_dps", "value"), &HelgaReactionControl::set_max_roll_rate_dps);
    ClassDB::bind_method(D_METHOD("get_rate_deadband_dps"), &HelgaReactionControl::get_rate_deadband_dps);
    ClassDB::bind_method(D_METHOD("set_rate_deadband_dps", "value"), &HelgaReactionControl::set_rate_deadband_dps);
    ClassDB::bind_method(D_METHOD("get_attitude_deadband_deg"), &HelgaReactionControl::get_attitude_deadband_deg);
    ClassDB::bind_method(D_METHOD("set_attitude_deadband_deg", "value"), &HelgaReactionControl::set_attitude_deadband_deg);
    ClassDB::bind_method(D_METHOD("get_attitude_gain"), &HelgaReactionControl::get_attitude_gain);
    ClassDB::bind_method(D_METHOD("set_attitude_gain", "value"), &HelgaReactionControl::set_attitude_gain);
    ClassDB::bind_method(D_METHOD("get_hold_rate_max_dps"), &HelgaReactionControl::get_hold_rate_max_dps);
    ClassDB::bind_method(D_METHOD("set_hold_rate_max_dps", "value"), &HelgaReactionControl::set_hold_rate_max_dps);

    ADD_PROPERTY(PropertyInfo(Variant::BOOL, "enabled"), "set_enabled", "get_enabled");
    ADD_PROPERTY(PropertyInfo(Variant::BOOL, "inhibited", PROPERTY_HINT_NONE, "", PROPERTY_USAGE_NONE), "set_inhibited", "get_inhibited");
    ADD_GROUP("Jets", "");
    ADD_PROPERTY(PropertyInfo(Variant::VECTOR3, "nose_jet_position"), "set_nose_jet_position", "get_nose_jet_position");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "nose_jet_thrust_n"), "set_nose_jet_thrust_n", "get_nose_jet_thrust_n");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "roll_jet_span_m"), "set_roll_jet_span_m", "get_roll_jet_span_m");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "roll_jet_z_m"), "set_roll_jet_z_m", "get_roll_jet_z_m");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "roll_jet_thrust_n"), "set_roll_jet_thrust_n", "get_roll_jet_thrust_n");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "specific_impulse_s"), "set_specific_impulse_s", "get_specific_impulse_s");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "propellant_capacity_kg"), "set_propellant_capacity_kg", "get_propellant_capacity_kg");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "propellant_kg"), "set_propellant_kg", "get_propellant_kg");
    ADD_GROUP("Control", "");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "arm_dynamic_pressure_pa"), "set_arm_dynamic_pressure_pa", "get_arm_dynamic_pressure_pa");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "max_pitch_rate_dps"), "set_max_pitch_rate_dps", "get_max_pitch_rate_dps");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "max_yaw_rate_dps"), "set_max_yaw_rate_dps", "get_max_yaw_rate_dps");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "max_roll_rate_dps"), "set_max_roll_rate_dps", "get_max_roll_rate_dps");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "rate_deadband_dps"), "set_rate_deadband_dps", "get_rate_deadband_dps");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "attitude_deadband_deg"), "set_attitude_deadband_deg", "get_attitude_deadband_deg");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "attitude_gain"), "set_attitude_gain", "get_attitude_gain");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "hold_rate_max_dps"), "set_hold_rate_max_dps", "get_hold_rate_max_dps");
}
