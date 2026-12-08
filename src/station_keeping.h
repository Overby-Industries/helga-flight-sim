#ifndef HELGA_STATION_KEEPING_H
#define HELGA_STATION_KEEPING_H

// HelgaStationKeeping -- holds Helga's orbit against drag with the ABEP, in
// the ORBIT phase, and runs the electrical bus it draws on.
//
// The mode machine is the ABEP Ion Propulsion Simulator's own, vendored
// unchanged (abep/flight.hpp): SAFE, CHARGE, COAST, THRUST and FAULT, decided
// each physics step from the battery's state of charge, sunlight, the air's
// density, the thruster's temperature and a fault flag (the library's
// docs/FLIGHT_MODES.md has the table). Its thresholds are operating policy,
// not physics: the soc_* and fault_hold_s knobs below, defaulting to the
// library's own. A brownout (the battery asked for more than it held) is a
// fault, as in the library's mission run.
//
// Power, from abep/power.hpp: a solar array (irradiance x area x efficiency)
// and an ideal battery, minus the bus load, which drops to safe_load_w in
// SAFE and FAULT. As in the library's mission run, in THRUST the ABEP is
// offered what it is rated for, or what the array and the battery can give
// over this step if that is less. Sunlight is HelgaSun's (sun.h): the array
// faces the sun whenever it is lit (the library's assumption), and gives
// nothing in the Earth's shadow, where the battery carries the bus and,
// with thrust_in_eclipse, the ABEP. The thruster has no temperature model,
// so the thermal thresholds are off (infinite, the library's default).
//
// Helga's battery is not a separate pack: it is the ionic liquid of its
// active heat shield, in a tank near the bottom of the airframe, which
// stores the energy as well as carrying away reentry heat. So what station
// keeping draws from it is charge the heat shield won't have at reentry.
// The mode machine's soc_thrust_stop is that reserve: below it the ABEP
// stops and the tank only recharges, so station keeping never takes the
// heat shield's last fifth (the library's default 20%). Only the bus,
// shedding to safe_load_w in SAFE, draws below it, and only with no sun.
//
// The hold. Thrust only changes the orbit's energy, so what is held is the
// semi-major axis, the orbit's mean radius, at the value it had when station
// keeping took over. In THRUST the ABEP is asked for
//   F = D + m * mu * (a_target - a) / (2 a^2 v T)
// (D the drag, v the speed, T = hold_time_constant_s), which makes
// da/dt = (a_target - a) / T: drag is cancelled, and any error decays with
// time constant T. Thrust can't be negative, so above the target it coasts
// down on drag alone. The thrust is along the nose, so it is prograde when
// the nose is; the ABEP's intake also needs the nose into the flow.
//
// Engaged in ORBIT, with `enabled` (the pilot's switch, K) and the throttle
// at idle. Opening the throttle hands the engines to the pilot (MANUAL) and
// the target follows the orbit; closing it again holds the orbit there.
//
// Lives as a sibling of HelgaPropulsion under HelgaAircraft, ahead of it in
// the tree so that its power command is in place before HelgaPropulsion's
// step each frame.

#include "abep/flight.hpp"
#include "abep/power.hpp"

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/classes/rigid_body3d.hpp>
#include <godot_cpp/variant/node_path.hpp>
#include <godot_cpp/variant/string.hpp>

#include <memory>

namespace godot {

class HelgaAerodynamics;
class HelgaFlightComputer;
class HelgaGravity;
class HelgaPropulsion;
class HelgaSun;

class HelgaStationKeeping : public Node {
    GDCLASS(HelgaStationKeeping, Node)

private:
    RigidBody3D *body = nullptr;
    HelgaAerodynamics *aerodynamics = nullptr;
    HelgaFlightComputer *flight_computer = nullptr;
    HelgaGravity *gravity = nullptr;
    HelgaPropulsion *propulsion = nullptr;
    NodePath sun_path;
    HelgaSun *sun = nullptr;

    bool enabled = true;
    double hold_time_constant_s = 1800.0;
    double manual_throttle = 0.02;

    // Power (power.hpp). 29.5% is the beginning-of-life efficiency Romano et
    // al. (2018) give; the rest are Helga's own sizing.
    double solar_array_area_m2 = 60.0;
    double solar_array_efficiency = 0.295;
    double bus_load_w = 5000.0;
    double safe_load_w = 1500.0;
    double battery_capacity_wh = 50000.0;
    double battery_initial_fraction = 1.0;

    // Mode machine policy (flight.hpp): the library's defaults, but for
    // thrust_in_eclipse. The library's is false; Helga's ABEP is
    // intake-limited, so it can't make up in daylight what it loses coasting
    // through the 40% of a low orbit in the Earth's shadow (measured: 300 km
    // then sinks 3.9 m a revolution). Thrusting on the battery through the
    // shadow holds it, and costs 12% of the charge a night.
    double soc_safe_enter = 0.10;
    double soc_safe_exit = 0.30;
    double soc_thrust_stop = 0.20;
    double soc_thrust_start = 0.50;
    bool thrust_in_eclipse = true;
    double fault_hold_s = 600.0;

    std::unique_ptr<abep::Battery> battery;
    std::unique_ptr<abep::FlightComputer> computer;

    // State.
    bool engaged = false;
    bool in_orbit = false;
    bool manual = false;
    double target_semi_major_axis_m = 0.0;
    double array_power_w = 0.0;
    double load_w = 0.0;
    double offered_power_w = 0.0;
    double command_thrust_n = 0.0;
    double last_abep_power_w = 0.0; // what the ABEP drew in the step just ended
    double last_net_power_w = 0.0;
    bool brownout = false;
    bool config_valid = true;

    abep::ControllerConfig config() const;
    void restart_computer();

protected:
    static void _bind_methods();

public:
    HelgaStationKeeping();
    ~HelgaStationKeeping() override;

    void _ready() override;
    void _physics_process(double p_delta) override;

    bool get_enabled() const { return enabled; }
    void set_enabled(bool v) { enabled = v; }
    NodePath get_sun_path() const { return sun_path; }
    void set_sun_path(const NodePath &p) { sun_path = p; }
    bool is_engaged() const { return engaged; }
    // OFF, STANDBY (not in ORBIT), MANUAL (throttle open), or the mode
    // machine's SAFE / CHARGE / COAST / THRUST / FAULT.
    String get_mode_name() const;
    // The mode machine's mode as the library numbers it (0 SAFE .. 4 FAULT),
    // or -1 when not engaged.
    int get_mode() const;

    double get_target_altitude_m() const;
    void set_target_altitude_m(double v);
    double get_command_thrust_n() const { return command_thrust_n; }
    double get_offered_power_w() const { return offered_power_w; }

    double get_battery_energy_wh() const;
    double get_battery_fraction() const;
    double get_array_power_w() const { return array_power_w; }
    double get_load_w() const { return load_w; }
    double get_net_power_w() const { return last_net_power_w; }

    double get_hold_time_constant_s() const { return hold_time_constant_s; }
    void set_hold_time_constant_s(double v) { hold_time_constant_s = v; }
    double get_manual_throttle() const { return manual_throttle; }
    void set_manual_throttle(double v) { manual_throttle = v; }

    double get_solar_array_area_m2() const { return solar_array_area_m2; }
    void set_solar_array_area_m2(double v) { solar_array_area_m2 = v; }
    double get_solar_array_efficiency() const { return solar_array_efficiency; }
    void set_solar_array_efficiency(double v) { solar_array_efficiency = v; }
    double get_bus_load_w() const { return bus_load_w; }
    void set_bus_load_w(double v) { bus_load_w = v; }
    double get_safe_load_w() const { return safe_load_w; }
    void set_safe_load_w(double v) { safe_load_w = v; }
    double get_battery_capacity_wh() const { return battery_capacity_wh; }
    void set_battery_capacity_wh(double v);
    double get_battery_initial_fraction() const { return battery_initial_fraction; }
    void set_battery_initial_fraction(double v);
    // Refills (or empties) the battery to a fraction of its capacity.
    void set_battery_fraction(double fraction);

    double get_soc_safe_enter() const { return soc_safe_enter; }
    void set_soc_safe_enter(double v);
    double get_soc_safe_exit() const { return soc_safe_exit; }
    void set_soc_safe_exit(double v);
    double get_soc_thrust_stop() const { return soc_thrust_stop; }
    void set_soc_thrust_stop(double v);
    double get_soc_thrust_start() const { return soc_thrust_start; }
    void set_soc_thrust_start(double v);
    bool get_thrust_in_eclipse() const { return thrust_in_eclipse; }
    void set_thrust_in_eclipse(bool v);
    double get_fault_hold_s() const { return fault_hold_s; }
    void set_fault_hold_s(double v);
};

}

#endif // HELGA_STATION_KEEPING_H
