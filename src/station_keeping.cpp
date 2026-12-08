#include "station_keeping.h"
#include "aerodynamics.h"
#include "flight_computer.h"
#include "gravity.h"
#include "propulsion.h"
#include "sun.h"

#include "abep/units.hpp"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/object.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

#include <algorithm>
#include <cmath>

using namespace godot;

namespace {
// The library's validate() throws, and this build has no exceptions (a throw
// would end the game), so its checks are made here first.
bool config_ok(const abep::ControllerConfig &c) {
    return 0.0 <= c.soc_safe_enter && c.soc_safe_enter < c.soc_safe_exit && c.soc_safe_exit <= 1.0
        && c.soc_safe_enter < c.soc_thrust_stop && c.soc_thrust_stop < c.soc_thrust_start && c.soc_thrust_start <= 1.0
        && std::isfinite(c.min_density_start_kg_m3) && std::isfinite(c.min_density_stop_kg_m3)
        && 0.0 <= c.min_density_stop_kg_m3 && c.min_density_stop_kg_m3 <= c.min_density_start_kg_m3
        && 0.0 < c.temperature_resume_k && c.temperature_resume_k <= c.temperature_limit_k
        && c.temperature_limit_k <= c.temperature_fault_k
        && std::isfinite(c.fault_hold_s) && c.fault_hold_s >= 0.0;
}

bool battery_ok(double capacity_wh, double fraction) {
    return std::isfinite(capacity_wh) && capacity_wh > 0.0 && fraction >= 0.0 && fraction <= 1.0;
}
}

HelgaStationKeeping::HelgaStationKeeping() {}

HelgaStationKeeping::~HelgaStationKeeping() {}

abep::ControllerConfig HelgaStationKeeping::config() const {
    abep::ControllerConfig c;
    c.soc_safe_enter = soc_safe_enter;
    c.soc_safe_exit = soc_safe_exit;
    c.soc_thrust_stop = soc_thrust_stop;
    c.soc_thrust_start = soc_thrust_start;
    c.thrust_in_eclipse = thrust_in_eclipse;
    c.fault_hold_s = fault_hold_s;
    return c;
}

void HelgaStationKeeping::restart_computer() {
    const abep::ControllerConfig c = config();
    config_valid = config_ok(c);
    if (config_valid) {
        computer = std::make_unique<abep::FlightComputer>(c, abep::Mode::Safe);
    } else {
        computer.reset();
        UtilityFunctions::push_error("HelgaStationKeeping: the state-of-charge thresholds need 0 <= safe_enter < safe_exit <= 1 and safe_enter < thrust_stop < thrust_start <= 1; station keeping is off.");
    }
}

void HelgaStationKeeping::_ready() {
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
        if (gravity == nullptr) {
            gravity = Object::cast_to<HelgaGravity>(child);
        }
        if (propulsion == nullptr) {
            propulsion = Object::cast_to<HelgaPropulsion>(child);
        }
    }
    sun = Object::cast_to<HelgaSun>(get_node_or_null(sun_path));
    if (battery_ok(battery_capacity_wh, battery_initial_fraction)) {
        battery = std::make_unique<abep::Battery>(battery_capacity_wh, battery_capacity_wh * battery_initial_fraction);
    }
    restart_computer();
}

void HelgaStationKeeping::_physics_process(double p_delta) {
    if (body == nullptr || propulsion == nullptr || gravity == nullptr) {
        return;
    }
    const double dt = p_delta;
    if (!(std::isfinite(dt) && dt > 0.0)) {
        return;
    }

    // 1. The step that just ended: the array, the load, and what the ABEP
    // drew (HelgaPropulsion runs after this node, so that is last frame's).
    last_abep_power_w = propulsion->get_abep_power_w();
    last_net_power_w = array_power_w - load_w - last_abep_power_w;
    brownout = false;
    if (battery && std::isfinite(last_net_power_w)) {
        const double wanted_wh = last_net_power_w * dt / 3600.0;
        const double actual_wh = battery->apply(last_net_power_w, dt);
        // The library's mission run's rule: any shortfall is a brownout.
        brownout = wanted_wh - actual_wh < -1e-9 * battery->capacity_wh();
    }

    // 2. Engaged? In ORBIT, switched on, and the throttle at idle.
    in_orbit = flight_computer != nullptr && flight_computer->get_current_state() == ORBIT;
    manual = propulsion->get_throttle() > manual_throttle;
    // The target is the orbit as it is now: followed while not engaged, and
    // taken once more on the frame station keeping takes over (the orbit may
    // have jumped since the last frame, a script having placed the aircraft).
    const bool engage = enabled && in_orbit && !manual && battery != nullptr;
    if (engage && !engaged) {
        restart_computer();
    }
    const bool taking_over = engage && !engaged;
    engaged = engage && computer != nullptr;
    if ((!engaged || taking_over) && gravity->is_orbit_bound()) {
        target_semi_major_axis_m = gravity->get_semi_major_axis_m();
    }

    // Sunlight: HelgaSun's shadow; without one, always lit.
    const bool lit = sun == nullptr || sun->is_sunlit();

    // 3. Decide the mode.
    abep::Mode mode = abep::Mode::Safe;
    if (engaged) {
        abep::Flags flags;
        flags.battery_fraction = std::min(1.0, std::max(0.0, battery->energy_wh() / battery->capacity_wh()));
        flags.sunlit = lit;
        const double density = aerodynamics != nullptr ? aerodynamics->get_air_density() : 0.0;
        flags.density_kg_m3 = std::isfinite(density) ? std::max(0.0, density) : 0.0;
        flags.temperature_k = 0.0; // no thermal model: the thresholds are infinite
        flags.thruster_available = true;
        flags.fault = brownout;
        mode = computer->update(flags, dt);
    }

    // 4. Power: the array, the load for the mode, and what the ABEP may have.
    const bool array_ok = std::isfinite(solar_array_area_m2) && solar_array_area_m2 >= 0.0
        && solar_array_efficiency >= 0.0 && solar_array_efficiency <= 1.0;
    array_power_w = array_ok && lit ? abep::solar_array_power(solar_array_area_m2, solar_array_efficiency) : 0.0;
    const bool shed = engaged && (mode == abep::Mode::Safe || mode == abep::Mode::Fault);
    load_w = shed ? safe_load_w : bus_load_w;
    const double stored_w = battery ? battery->energy_wh() * 3600.0 / dt : 0.0;
    propulsion->set_abep_power_available_w(std::max(0.0, array_power_w - load_w + stored_w));

    // 5. The hold (see the class comment).
    command_thrust_n = 0.0;
    offered_power_w = 0.0;
    if (engaged && mode == abep::Mode::Thrust && gravity->is_orbit_bound()) {
        const double a = gravity->get_semi_major_axis_m();
        const double speed = static_cast<double>(gravity->get_true_velocity().length());
        if (a > 0.0 && speed > 1.0) {
            const double drag = aerodynamics != nullptr ? aerodynamics->get_drag_force_n() : 0.0;
            const double correction = body->get_mass() * gravity->get_gravitational_parameter() * (target_semi_major_axis_m - a)
                / (2.0 * a * a * speed * std::max(hold_time_constant_s, 1.0));
            command_thrust_n = std::max(0.0, drag + correction);
        }
        const double tau = abep::units::mn_per_kw_to_n_per_w(propulsion->get_abep_thrust_density_mn_per_kw());
        if (std::isfinite(tau) && tau > 0.0) {
            offered_power_w = command_thrust_n / tau;
        }
    }
    propulsion->set_abep_power_command_w(offered_power_w);
}

String HelgaStationKeeping::get_mode_name() const {
    if (!enabled) {
        return "OFF";
    }
    if (!in_orbit) {
        return "STANDBY";
    }
    if (manual) {
        return "MANUAL";
    }
    if (!engaged || !computer) {
        return "STANDBY";
    }
    return abep::mode_name(computer->mode());
}

int HelgaStationKeeping::get_mode() const {
    return engaged && computer ? static_cast<int>(computer->mode()) : -1;
}

double HelgaStationKeeping::get_target_altitude_m() const {
    return target_semi_major_axis_m - (gravity != nullptr ? gravity->get_earth_radius_m() : 6371000.0);
}

void HelgaStationKeeping::set_target_altitude_m(double v) {
    target_semi_major_axis_m = v + (gravity != nullptr ? gravity->get_earth_radius_m() : 6371000.0);
}

double HelgaStationKeeping::get_battery_energy_wh() const {
    return battery ? battery->energy_wh() : 0.0;
}

double HelgaStationKeeping::get_battery_fraction() const {
    return battery ? battery->energy_wh() / battery->capacity_wh() : 0.0;
}

void HelgaStationKeeping::set_battery_capacity_wh(double v) {
    const double fraction = battery ? get_battery_fraction() : battery_initial_fraction;
    battery_capacity_wh = v;
    if (battery_ok(v, fraction)) {
        battery = std::make_unique<abep::Battery>(v, v * fraction);
    }
}

void HelgaStationKeeping::set_battery_initial_fraction(double v) {
    battery_initial_fraction = v;
}

void HelgaStationKeeping::set_battery_fraction(double fraction) {
    if (battery_ok(battery_capacity_wh, fraction)) {
        battery = std::make_unique<abep::Battery>(battery_capacity_wh, battery_capacity_wh * fraction);
    }
}

void HelgaStationKeeping::set_soc_safe_enter(double v) {
    soc_safe_enter = v;
    engaged = false; // the machine restarts with the new policy
}

void HelgaStationKeeping::set_soc_safe_exit(double v) {
    soc_safe_exit = v;
    engaged = false;
}

void HelgaStationKeeping::set_soc_thrust_stop(double v) {
    soc_thrust_stop = v;
    engaged = false;
}

void HelgaStationKeeping::set_soc_thrust_start(double v) {
    soc_thrust_start = v;
    engaged = false;
}

void HelgaStationKeeping::set_thrust_in_eclipse(bool v) {
    thrust_in_eclipse = v;
    engaged = false;
}

void HelgaStationKeeping::set_fault_hold_s(double v) {
    fault_hold_s = v;
    engaged = false;
}

void HelgaStationKeeping::_bind_methods() {
    ClassDB::bind_method(D_METHOD("get_sun_path"), &HelgaStationKeeping::get_sun_path);
    ClassDB::bind_method(D_METHOD("set_sun_path", "path"), &HelgaStationKeeping::set_sun_path);
    ClassDB::bind_method(D_METHOD("get_enabled"), &HelgaStationKeeping::get_enabled);
    ClassDB::bind_method(D_METHOD("set_enabled", "value"), &HelgaStationKeeping::set_enabled);
    ClassDB::bind_method(D_METHOD("is_engaged"), &HelgaStationKeeping::is_engaged);
    ClassDB::bind_method(D_METHOD("get_mode_name"), &HelgaStationKeeping::get_mode_name);
    ClassDB::bind_method(D_METHOD("get_mode"), &HelgaStationKeeping::get_mode);
    ClassDB::bind_method(D_METHOD("get_target_altitude_m"), &HelgaStationKeeping::get_target_altitude_m);
    ClassDB::bind_method(D_METHOD("set_target_altitude_m", "value"), &HelgaStationKeeping::set_target_altitude_m);
    ClassDB::bind_method(D_METHOD("get_command_thrust_n"), &HelgaStationKeeping::get_command_thrust_n);
    ClassDB::bind_method(D_METHOD("get_offered_power_w"), &HelgaStationKeeping::get_offered_power_w);
    ClassDB::bind_method(D_METHOD("get_battery_energy_wh"), &HelgaStationKeeping::get_battery_energy_wh);
    ClassDB::bind_method(D_METHOD("get_battery_fraction"), &HelgaStationKeeping::get_battery_fraction);
    ClassDB::bind_method(D_METHOD("set_battery_fraction", "fraction"), &HelgaStationKeeping::set_battery_fraction);
    ClassDB::bind_method(D_METHOD("get_array_power_w"), &HelgaStationKeeping::get_array_power_w);
    ClassDB::bind_method(D_METHOD("get_load_w"), &HelgaStationKeeping::get_load_w);
    ClassDB::bind_method(D_METHOD("get_net_power_w"), &HelgaStationKeeping::get_net_power_w);

    ClassDB::bind_method(D_METHOD("get_hold_time_constant_s"), &HelgaStationKeeping::get_hold_time_constant_s);
    ClassDB::bind_method(D_METHOD("set_hold_time_constant_s", "value"), &HelgaStationKeeping::set_hold_time_constant_s);
    ClassDB::bind_method(D_METHOD("get_manual_throttle"), &HelgaStationKeeping::get_manual_throttle);
    ClassDB::bind_method(D_METHOD("set_manual_throttle", "value"), &HelgaStationKeeping::set_manual_throttle);
    ClassDB::bind_method(D_METHOD("get_solar_array_area_m2"), &HelgaStationKeeping::get_solar_array_area_m2);
    ClassDB::bind_method(D_METHOD("set_solar_array_area_m2", "value"), &HelgaStationKeeping::set_solar_array_area_m2);
    ClassDB::bind_method(D_METHOD("get_solar_array_efficiency"), &HelgaStationKeeping::get_solar_array_efficiency);
    ClassDB::bind_method(D_METHOD("set_solar_array_efficiency", "value"), &HelgaStationKeeping::set_solar_array_efficiency);
    ClassDB::bind_method(D_METHOD("get_bus_load_w"), &HelgaStationKeeping::get_bus_load_w);
    ClassDB::bind_method(D_METHOD("set_bus_load_w", "value"), &HelgaStationKeeping::set_bus_load_w);
    ClassDB::bind_method(D_METHOD("get_safe_load_w"), &HelgaStationKeeping::get_safe_load_w);
    ClassDB::bind_method(D_METHOD("set_safe_load_w", "value"), &HelgaStationKeeping::set_safe_load_w);
    ClassDB::bind_method(D_METHOD("get_battery_capacity_wh"), &HelgaStationKeeping::get_battery_capacity_wh);
    ClassDB::bind_method(D_METHOD("set_battery_capacity_wh", "value"), &HelgaStationKeeping::set_battery_capacity_wh);
    ClassDB::bind_method(D_METHOD("get_battery_initial_fraction"), &HelgaStationKeeping::get_battery_initial_fraction);
    ClassDB::bind_method(D_METHOD("set_battery_initial_fraction", "value"), &HelgaStationKeeping::set_battery_initial_fraction);
    ClassDB::bind_method(D_METHOD("get_soc_safe_enter"), &HelgaStationKeeping::get_soc_safe_enter);
    ClassDB::bind_method(D_METHOD("set_soc_safe_enter", "value"), &HelgaStationKeeping::set_soc_safe_enter);
    ClassDB::bind_method(D_METHOD("get_soc_safe_exit"), &HelgaStationKeeping::get_soc_safe_exit);
    ClassDB::bind_method(D_METHOD("set_soc_safe_exit", "value"), &HelgaStationKeeping::set_soc_safe_exit);
    ClassDB::bind_method(D_METHOD("get_soc_thrust_stop"), &HelgaStationKeeping::get_soc_thrust_stop);
    ClassDB::bind_method(D_METHOD("set_soc_thrust_stop", "value"), &HelgaStationKeeping::set_soc_thrust_stop);
    ClassDB::bind_method(D_METHOD("get_soc_thrust_start"), &HelgaStationKeeping::get_soc_thrust_start);
    ClassDB::bind_method(D_METHOD("set_soc_thrust_start", "value"), &HelgaStationKeeping::set_soc_thrust_start);
    ClassDB::bind_method(D_METHOD("get_thrust_in_eclipse"), &HelgaStationKeeping::get_thrust_in_eclipse);
    ClassDB::bind_method(D_METHOD("set_thrust_in_eclipse", "value"), &HelgaStationKeeping::set_thrust_in_eclipse);
    ClassDB::bind_method(D_METHOD("get_fault_hold_s"), &HelgaStationKeeping::get_fault_hold_s);
    ClassDB::bind_method(D_METHOD("set_fault_hold_s", "value"), &HelgaStationKeeping::set_fault_hold_s);

    ADD_PROPERTY(PropertyInfo(Variant::BOOL, "enabled"), "set_enabled", "get_enabled");
    ADD_PROPERTY(PropertyInfo(Variant::NODE_PATH, "sun_path"), "set_sun_path", "get_sun_path");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "hold_time_constant_s"), "set_hold_time_constant_s", "get_hold_time_constant_s");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "manual_throttle", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_manual_throttle", "get_manual_throttle");
    ADD_GROUP("Power", "");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "solar_array_area_m2"), "set_solar_array_area_m2", "get_solar_array_area_m2");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "solar_array_efficiency", PROPERTY_HINT_RANGE, "0,1,0.001"), "set_solar_array_efficiency", "get_solar_array_efficiency");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "bus_load_w"), "set_bus_load_w", "get_bus_load_w");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "safe_load_w"), "set_safe_load_w", "get_safe_load_w");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "battery_capacity_wh"), "set_battery_capacity_wh", "get_battery_capacity_wh");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "battery_initial_fraction", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_battery_initial_fraction", "get_battery_initial_fraction");
    ADD_GROUP("Mode policy", "");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "soc_safe_enter", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_soc_safe_enter", "get_soc_safe_enter");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "soc_safe_exit", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_soc_safe_exit", "get_soc_safe_exit");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "soc_thrust_stop", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_soc_thrust_stop", "get_soc_thrust_stop");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "soc_thrust_start", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_soc_thrust_start", "get_soc_thrust_start");
    ADD_PROPERTY(PropertyInfo(Variant::BOOL, "thrust_in_eclipse"), "set_thrust_in_eclipse", "get_thrust_in_eclipse");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "fault_hold_s"), "set_fault_hold_s", "get_fault_hold_s");
}
