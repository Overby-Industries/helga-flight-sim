#include "propulsion.h"
#include "air_density.h"

#include "abep/thrust.hpp"
#include "abep/units.hpp"

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/classes/physics_direct_body_state3d.hpp>
#include <godot_cpp/classes/physics_server3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/object.hpp>
#include <godot_cpp/variant/transform3d.hpp>

#include <algorithm>
#include <cmath>

using namespace godot;

HelgaPropulsion::HelgaPropulsion() {}

HelgaPropulsion::~HelgaPropulsion() {}

void HelgaPropulsion::_ready() {
    body = Object::cast_to<RigidBody3D>(get_parent());
}

bool HelgaPropulsion::abep_inputs_valid() const {
    const auto positive = [](double x) { return std::isfinite(x) && x > 0.0; };
    const double tau = abep::units::mn_per_kw_to_n_per_w(abep_thrust_density_mn_per_kw);
    return positive(tau) && positive(abep_exhaust_velocity_ms)
        && std::isfinite(abep_intake_area_m2) && abep_intake_area_m2 >= 0.0
        && abep_capture_efficiency >= 0.0 && abep_capture_efficiency <= 1.0
        && 0.5 * tau * abep_exhaust_velocity_ms <= 1.0;
}

void HelgaPropulsion::_physics_process(double p_delta) {
    if (body == nullptr) {
        return;
    }

    double altitude = static_cast<double>(body->get_global_transform().origin.y);
    // The flight model's air (air_density.h), as a share of sea level's.
    // Below 86 km it is the same exponential as always.
    double density_ratio = altitude <= helga::air::kThinAirStartM
        ? std::exp(-std::max(altitude, 0.0) / atmosphere_scale_height)
        : helga::air::density(altitude, helga::air::kSeaLevelDensity, atmosphere_scale_height) / helga::air::kSeaLevelDensity;

    Basis basis = body->get_global_transform().basis;
    Vector3 forward = basis.xform(Vector3(0.0, 0.0, -1.0));

    // ABEP: the atmospheric figure, and in thin air the electric thruster
    // (see the class comment), blended across 86-100 km.
    double atmospheric_abep = abep_max_thrust_newtons * throttle * density_ratio;
    thin_air_fraction = helga::air::thin_air_fraction(altitude);
    double electric_abep = 0.0;
    double electric_power = 0.0;
    abep_intake_limit_n = 0.0;
    abep_intake_limited = false;
    if (thin_air_fraction > 0.0 && abep_inputs_valid()) {
        abep::IntakeThruster thruster{};
        thruster.thrust_density_n_per_w = abep::units::mn_per_kw_to_n_per_w(abep_thrust_density_mn_per_kw);
        thruster.exhaust_velocity_m_s = abep_exhaust_velocity_ms;
        thruster.intake_area_m2 = abep_intake_area_m2;
        thruster.capture_efficiency = abep_capture_efficiency;
        double wanted = std::max(throttle * abep_electric_power_max_w, abep_power_command_w);
        double cap = std::min(abep_electric_power_max_w, abep_power_available_w);
        double offered = std::min(std::max(wanted, 0.0), std::max(cap, 0.0));
        double density = density_ratio * helga::air::kSeaLevelDensity;
        double inflow = std::max(0.0, static_cast<double>(body->get_linear_velocity().dot(forward)));
        if (std::isfinite(offered) && std::isfinite(density) && std::isfinite(inflow)) {
            abep::ThrustResult result = abep::abep_thrust(thruster, offered, density, inflow);
            electric_abep = result.thrust_n;
            electric_power = result.power_w;
            abep_intake_limit_n = result.collectable_mass_flow_kg_s * thruster.exhaust_velocity_m_s;
            abep_intake_limited = result.limit == abep::ThrustLimit::Propellant && offered > 0.0;
        }
    }
    abep_thrust = (1.0 - thin_air_fraction) * atmospheric_abep + thin_air_fraction * electric_abep;
    abep_power_w = thin_air_fraction * electric_power;
    mhd_thrust = mhd_max_thrust_newtons * throttle;

    // No time limit: the afterburner is lit whenever the throttle is above
    // the threshold.
    afterburner_thrust = 0.0;
    if (throttle > afterburner_throttle_threshold) {
        double afterburner_fraction = (throttle - afterburner_throttle_threshold) / (1.0 - afterburner_throttle_threshold);
        afterburner_thrust = il_afterburner_max_thrust_newtons * afterburner_fraction;
    }

    // Nothing to catch inside the magnetosphere, where all of this sim's
    // flying happens (real thrust is in deep space) -- kept so the HUD/
    // debug readout reflects that all four systems are always present.
    double beyond_magnetopause = altitude > magnetopause_altitude_m ? 1.0 : 0.0;
    solar_wind_thrust = solar_wind_max_thrust_newtons * (1.0 - density_ratio) * beyond_magnetopause;

    // Each unit pushes at its own spanwise station, so the four balance
    // in yaw only while they all make the same thrust. The units sit above
    // the wing (engine_nacelles.gd), but the thrust line is kept level with
    // the center of mass, as if the nozzles were vectored a few degrees to
    // trim it, so throttle alone adds no pitching moment.
    Vector3 center_of_mass;
    PhysicsDirectBodyState3D *state = PhysicsServer3D::get_singleton()->body_get_direct_state(body->get_rid());
    if (state != nullptr) {
        center_of_mass = state->get_center_of_mass_local();
    }
    Vector3 total;
    for (int i = 0; i < ENGINE_COUNT; i++) {
        Vector3 station(static_cast<real_t>(engine_station_x[i]), center_of_mass.y, center_of_mass.z);
        Vector3 force = forward * static_cast<real_t>(get_engine_thrust(i));
        body->apply_force(force, basis.xform(station));
        total += force;
    }

    Vector3 sail = forward * static_cast<real_t>(solar_wind_thrust);
    body->apply_central_force(sail);
    applied_force = total + sail;
    applied_frame = Engine::get_singleton()->get_physics_frames();
}

void HelgaPropulsion::_bind_methods() {
    ClassDB::bind_method(D_METHOD("get_throttle"), &HelgaPropulsion::get_throttle);
    ClassDB::bind_method(D_METHOD("set_throttle", "value"), &HelgaPropulsion::set_throttle);
    ClassDB::bind_method(D_METHOD("get_abep_thrust"), &HelgaPropulsion::get_abep_thrust);
    ClassDB::bind_method(D_METHOD("get_mhd_thrust"), &HelgaPropulsion::get_mhd_thrust);
    ClassDB::bind_method(D_METHOD("get_afterburner_thrust"), &HelgaPropulsion::get_afterburner_thrust);
    ClassDB::bind_method(D_METHOD("get_solar_wind_thrust"), &HelgaPropulsion::get_solar_wind_thrust);
    ClassDB::bind_method(D_METHOD("get_total_thrust"), &HelgaPropulsion::get_total_thrust);
    ClassDB::bind_method(D_METHOD("get_engine_count"), &HelgaPropulsion::get_engine_count);
    ClassDB::bind_method(D_METHOD("get_engine_thrust", "index"), &HelgaPropulsion::get_engine_thrust);
    ClassDB::bind_method(D_METHOD("is_afterburner_active"), &HelgaPropulsion::is_afterburner_active);
    ClassDB::bind_method(D_METHOD("get_thin_air_fraction"), &HelgaPropulsion::get_thin_air_fraction);
    ClassDB::bind_method(D_METHOD("get_abep_power_w"), &HelgaPropulsion::get_abep_power_w);
    ClassDB::bind_method(D_METHOD("get_abep_intake_limit_n"), &HelgaPropulsion::get_abep_intake_limit_n);
    ClassDB::bind_method(D_METHOD("is_abep_intake_limited"), &HelgaPropulsion::is_abep_intake_limited);

    ClassDB::bind_method(D_METHOD("get_abep_thrust_density_mn_per_kw"), &HelgaPropulsion::get_abep_thrust_density_mn_per_kw);
    ClassDB::bind_method(D_METHOD("set_abep_thrust_density_mn_per_kw", "value"), &HelgaPropulsion::set_abep_thrust_density_mn_per_kw);
    ClassDB::bind_method(D_METHOD("get_abep_exhaust_velocity_ms"), &HelgaPropulsion::get_abep_exhaust_velocity_ms);
    ClassDB::bind_method(D_METHOD("set_abep_exhaust_velocity_ms", "value"), &HelgaPropulsion::set_abep_exhaust_velocity_ms);
    ClassDB::bind_method(D_METHOD("get_abep_capture_efficiency"), &HelgaPropulsion::get_abep_capture_efficiency);
    ClassDB::bind_method(D_METHOD("set_abep_capture_efficiency", "value"), &HelgaPropulsion::set_abep_capture_efficiency);
    ClassDB::bind_method(D_METHOD("get_abep_intake_area_m2"), &HelgaPropulsion::get_abep_intake_area_m2);
    ClassDB::bind_method(D_METHOD("set_abep_intake_area_m2", "value"), &HelgaPropulsion::set_abep_intake_area_m2);
    ClassDB::bind_method(D_METHOD("get_abep_electric_power_max_w"), &HelgaPropulsion::get_abep_electric_power_max_w);
    ClassDB::bind_method(D_METHOD("set_abep_electric_power_max_w", "value"), &HelgaPropulsion::set_abep_electric_power_max_w);
    ClassDB::bind_method(D_METHOD("get_abep_power_command_w"), &HelgaPropulsion::get_abep_power_command_w);
    ClassDB::bind_method(D_METHOD("set_abep_power_command_w", "value"), &HelgaPropulsion::set_abep_power_command_w);
    ClassDB::bind_method(D_METHOD("get_abep_power_available_w"), &HelgaPropulsion::get_abep_power_available_w);
    ClassDB::bind_method(D_METHOD("set_abep_power_available_w", "value"), &HelgaPropulsion::set_abep_power_available_w);
    ClassDB::bind_method(D_METHOD("get_magnetopause_altitude_m"), &HelgaPropulsion::get_magnetopause_altitude_m);
    ClassDB::bind_method(D_METHOD("set_magnetopause_altitude_m", "value"), &HelgaPropulsion::set_magnetopause_altitude_m);

    ClassDB::bind_method(D_METHOD("get_abep_max_thrust_newtons"), &HelgaPropulsion::get_abep_max_thrust_newtons);
    ClassDB::bind_method(D_METHOD("set_abep_max_thrust_newtons", "value"), &HelgaPropulsion::set_abep_max_thrust_newtons);
    ClassDB::bind_method(D_METHOD("get_mhd_max_thrust_newtons"), &HelgaPropulsion::get_mhd_max_thrust_newtons);
    ClassDB::bind_method(D_METHOD("set_mhd_max_thrust_newtons", "value"), &HelgaPropulsion::set_mhd_max_thrust_newtons);
    ClassDB::bind_method(D_METHOD("get_il_afterburner_max_thrust_newtons"), &HelgaPropulsion::get_il_afterburner_max_thrust_newtons);
    ClassDB::bind_method(D_METHOD("set_il_afterburner_max_thrust_newtons", "value"), &HelgaPropulsion::set_il_afterburner_max_thrust_newtons);
    ClassDB::bind_method(D_METHOD("get_solar_wind_max_thrust_newtons"), &HelgaPropulsion::get_solar_wind_max_thrust_newtons);
    ClassDB::bind_method(D_METHOD("set_solar_wind_max_thrust_newtons", "value"), &HelgaPropulsion::set_solar_wind_max_thrust_newtons);
    ClassDB::bind_method(D_METHOD("get_afterburner_throttle_threshold"), &HelgaPropulsion::get_afterburner_throttle_threshold);
    ClassDB::bind_method(D_METHOD("set_afterburner_throttle_threshold", "value"), &HelgaPropulsion::set_afterburner_throttle_threshold);
    ClassDB::bind_method(D_METHOD("get_atmosphere_scale_height"), &HelgaPropulsion::get_atmosphere_scale_height);
    ClassDB::bind_method(D_METHOD("set_atmosphere_scale_height", "value"), &HelgaPropulsion::set_atmosphere_scale_height);

    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "throttle", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_throttle", "get_throttle");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "abep_max_thrust_newtons"), "set_abep_max_thrust_newtons", "get_abep_max_thrust_newtons");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "mhd_max_thrust_newtons"), "set_mhd_max_thrust_newtons", "get_mhd_max_thrust_newtons");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "il_afterburner_max_thrust_newtons"), "set_il_afterburner_max_thrust_newtons", "get_il_afterburner_max_thrust_newtons");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "solar_wind_max_thrust_newtons"), "set_solar_wind_max_thrust_newtons", "get_solar_wind_max_thrust_newtons");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "afterburner_throttle_threshold", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_afterburner_throttle_threshold", "get_afterburner_throttle_threshold");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "atmosphere_scale_height"), "set_atmosphere_scale_height", "get_atmosphere_scale_height");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "magnetopause_altitude_m"), "set_magnetopause_altitude_m", "get_magnetopause_altitude_m");
    ADD_GROUP("ABEP in thin air", "abep_");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "abep_thrust_density_mn_per_kw"), "set_abep_thrust_density_mn_per_kw", "get_abep_thrust_density_mn_per_kw");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "abep_exhaust_velocity_ms"), "set_abep_exhaust_velocity_ms", "get_abep_exhaust_velocity_ms");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "abep_capture_efficiency", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_abep_capture_efficiency", "get_abep_capture_efficiency");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "abep_intake_area_m2"), "set_abep_intake_area_m2", "get_abep_intake_area_m2");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "abep_electric_power_max_w"), "set_abep_electric_power_max_w", "get_abep_electric_power_max_w");
}
