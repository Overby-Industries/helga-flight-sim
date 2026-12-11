#ifndef HELGA_REACTION_CONTROL_H
#define HELGA_REACTION_CONTROL_H

// HelgaReactionControl -- the reaction control system: attitude control
// where the air is too thin for the control surfaces, laid out like the
// X-15's ballistic control system.
//
// Above about 100 km the surfaces have nothing to push on (air_density.h,
// aerodynamics.h): without this, Helga can't turn in orbit at all, so it
// can't point retrograde for a deorbit burn or raise its nose for entry.
// The X-15 met the same wall at the top of its altitude flights, which went
// past 100 km, and answered it with small hydrogen-peroxide rockets: in the
// nose, firing up, down, left and right for pitch and yaw, and near the
// wingtips, firing up and down for roll. Helga's are laid out the same way:
//
//   - a nose cluster at nose_jet_position (body axes, level with the centre
//     of mass so a yaw jet doesn't also roll), firing up/down for pitch and
//     left/right for yaw, nose_jet_thrust_n in each direction;
//   - a jet firing up and one firing down at each wingtip (x = +/-
//     roll_jet_span_m, z = roll_jet_z_m), roll_jet_thrust_n each, fired as
//     couples (one tip up, the other down), so roll is a pure torque.
//
// The nose jets are not couples: like the X-15's, each pushes the whole
// aircraft a little as well as turning it, and that force goes into the
// orbit (it is reported to HelgaGravity, as every force is; gravity.h).
// With the defaults they give about 1 deg/s^2 in pitch and yaw and 1.1 in
// roll, on a 44 t aircraft.
//
// Propellant is 90% hydrogen peroxide over a silver catalyst, as the X-15's
// was: a monopropellant of roughly 140 to 160 s specific impulse
// (specific_impulse_s). The tank (propellant_kg) empties as the jets fire;
// its mass isn't taken off the aircraft (a few hundred kg on 44 t).
//
// Control: the pilot's own stick, blended in automatically the way the
// X-15-3's MH-96 adaptive control blended its reaction jets with the
// surfaces. The jets are armed in ASCENT, ORBIT and the reentry states
// whenever the dynamic pressure is below arm_dynamic_pressure_pa (1,000 Pa,
// about where the Shuttle's pitch jets handed over to its elevons), so on
// the ground and in ordinary flight nothing changes. Armed, the stick
// commands rate (up to max_*_rate_dps at full deflection); let go, the jets
// null the rates and then hold that attitude (attitude hold, within
// attitude_deadband_deg). With station keeping engaged (station_keeping.h)
// the hold is prograde instead: nose along the velocity, wings level, which
// is what the ABEP needs. The jets are on or off, like real reaction jets,
// switched with a rate deadband.
//
// In those same flight phases the body's angular damping (Godot's default
// 0.1/s, on top of the damping the aero surfaces model themselves) fades out
// with the dynamic pressure below arm_dynamic_pressure_pa, jets on or off,
// so in vacuum a rotation keeps going until the jets stop it, as it would.
// In every other phase, and above that pressure, it is exactly as before.
//
// Lives under HelgaAircraft like the other systems; aircraft_control.gd
// hands it the stick each physics frame, as it does the surfaces.

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/classes/rigid_body3d.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include <cstdint>

namespace godot {

class HelgaAerodynamics;
class HelgaFlightComputer;
class HelgaStationKeeping;

class HelgaReactionControl : public Node {
    GDCLASS(HelgaReactionControl, Node)

public:
    enum Axis { PITCH = 0, YAW = 1, ROLL = 2 };

private:
    RigidBody3D *body = nullptr;
    HelgaAerodynamics *aerodynamics = nullptr;
    HelgaFlightComputer *flight_computer = nullptr;
    HelgaStationKeeping *station_keeping = nullptr;

    bool enabled = true;
    bool inhibited = false; // the entry law has the attitude (entry_law.gd)

    // The jets.
    Vector3 nose_jet_position = Vector3(0.0, 0.344, -16.0);
    double nose_jet_thrust_n = 3800.0;
    double roll_jet_span_m = 15.0;
    double roll_jet_z_m = 12.0;
    double roll_jet_thrust_n = 400.0;
    double specific_impulse_s = 140.0;
    double propellant_capacity_kg = 600.0;
    double propellant_kg = 600.0;

    // The control law.
    double arm_dynamic_pressure_pa = 1000.0;
    double max_pitch_rate_dps = 5.0;
    double max_yaw_rate_dps = 5.0;
    double max_roll_rate_dps = 10.0;
    double rate_deadband_dps = 0.1;
    double attitude_deadband_deg = 0.5;
    double attitude_gain = 0.5;     // 1/s: commanded rate per unit of attitude error
    double hold_rate_max_dps = 2.0; // the fastest the hold turns back
    double stick_center = 0.05;     // |stick| below this is centred

    // Pilot's commands, -1..1 (aircraft_control.gd).
    double pitch_command = 0.0;
    double roll_command = 0.0;
    double yaw_command = 0.0;

    // State.
    bool armed = false;
    bool holding = false;    // attitude captured
    bool nulling = false;    // stick released, rates being nulled before capture
    bool prograde = false;   // the hold is prograde (station keeping)
    Basis hold_attitude;
    double hold_error[3] = { 0.0, 0.0, 0.0 }; // rad, to the hold: pitch up, yaw right, roll right
    int firing[3] = { 0, 0, 0 }; // per axis: -1, 0 or +1
    double dynamic_pressure_pa = 0.0;
    bool damping_replaced = false;
    double default_angular_damp = 0.1;

    Vector3 applied_force;
    uint64_t applied_frame = 0;
    double propellant_used_kg = 0.0;

    bool in_rcs_phase() const;
    Basis prograde_attitude(const Basis &current) const;
    // Attitude error from `current` to `target` as body-axis rates' signs:
    // [pitch up, yaw right, roll right], radians.
    void attitude_error(const Basis &current, const Basis &target, double out[3]) const;
    void apply_damping(bool rcs_phase);

protected:
    static void _bind_methods();

public:
    HelgaReactionControl();
    ~HelgaReactionControl() override;

    void _ready() override;
    void _physics_process(double p_delta) override;

    void set_commands(double pitch, double roll, double yaw);

    bool get_enabled() const { return enabled; }
    void set_enabled(bool v) { enabled = v; }
    bool is_armed() const { return armed; }
    bool get_inhibited() const { return inhibited; }
    void set_inhibited(bool v) { inhibited = v; }
    // Whether the air is too thin for the control surfaces in a flight phase
    // where the jets work (ASCENT, ORBIT, reentry): when they would be armed
    // if switched on. For the HUD's cue to use J.
    bool is_needed() const;
    // OFF, STANDBY (not armed), RATE (stick), NULL (rates to zero), HOLD,
    // PROGRADE (station keeping's hold) or EMPTY.
    String get_mode_name() const;
    // Which jets fire, as "P+ Y- R+" (pitch up, yaw left, roll right).
    String get_firing_text() const;
    int get_firing(int axis) const { return axis >= 0 && axis < 3 ? firing[axis] : 0; }
    double get_dynamic_pressure_pa() const { return dynamic_pressure_pa; }
    // Holding an attitude (HOLD or PROGRADE), and how far off it, degrees:
    // (pitch up, yaw right, roll right) to turn through to get there.
    bool is_holding_attitude() const { return armed && (holding || prograde); }
    Vector3 get_attitude_error_deg() const;
    // Body rates, deg/s: (pitch up, yaw right, roll right).
    Vector3 get_body_rates_dps() const;
    double get_propellant_used_kg() const { return propellant_used_kg; }
    // The force applied in physics frame `frame`, world axes; zero if none.
    Vector3 get_applied_force(uint64_t frame) const { return frame == applied_frame ? applied_force : Vector3(); }

    Vector3 get_nose_jet_position() const { return nose_jet_position; }
    void set_nose_jet_position(const Vector3 &v) { nose_jet_position = v; }
    double get_nose_jet_thrust_n() const { return nose_jet_thrust_n; }
    void set_nose_jet_thrust_n(double v) { nose_jet_thrust_n = v; }
    double get_roll_jet_span_m() const { return roll_jet_span_m; }
    void set_roll_jet_span_m(double v) { roll_jet_span_m = v; }
    double get_roll_jet_z_m() const { return roll_jet_z_m; }
    void set_roll_jet_z_m(double v) { roll_jet_z_m = v; }
    double get_roll_jet_thrust_n() const { return roll_jet_thrust_n; }
    void set_roll_jet_thrust_n(double v) { roll_jet_thrust_n = v; }
    double get_specific_impulse_s() const { return specific_impulse_s; }
    void set_specific_impulse_s(double v) { specific_impulse_s = v; }
    double get_propellant_capacity_kg() const { return propellant_capacity_kg; }
    void set_propellant_capacity_kg(double v) { propellant_capacity_kg = v; }
    double get_propellant_kg() const { return propellant_kg; }
    void set_propellant_kg(double v) { propellant_kg = v; }

    double get_arm_dynamic_pressure_pa() const { return arm_dynamic_pressure_pa; }
    void set_arm_dynamic_pressure_pa(double v) { arm_dynamic_pressure_pa = v; }
    double get_max_pitch_rate_dps() const { return max_pitch_rate_dps; }
    void set_max_pitch_rate_dps(double v) { max_pitch_rate_dps = v; }
    double get_max_yaw_rate_dps() const { return max_yaw_rate_dps; }
    void set_max_yaw_rate_dps(double v) { max_yaw_rate_dps = v; }
    double get_max_roll_rate_dps() const { return max_roll_rate_dps; }
    void set_max_roll_rate_dps(double v) { max_roll_rate_dps = v; }
    double get_rate_deadband_dps() const { return rate_deadband_dps; }
    void set_rate_deadband_dps(double v) { rate_deadband_dps = v; }
    double get_attitude_deadband_deg() const { return attitude_deadband_deg; }
    void set_attitude_deadband_deg(double v) { attitude_deadband_deg = v; }
    double get_attitude_gain() const { return attitude_gain; }
    void set_attitude_gain(double v) { attitude_gain = v; }
    double get_hold_rate_max_dps() const { return hold_rate_max_dps; }
    void set_hold_rate_max_dps(double v) { hold_rate_max_dps = v; }
};

}

#endif // HELGA_REACTION_CONTROL_H
