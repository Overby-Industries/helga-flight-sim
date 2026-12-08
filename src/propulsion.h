#ifndef HELGA_PROPULSION_H
#define HELGA_PROPULSION_H

// HelgaPropulsion -- the SSTO-44 Starlifter II's unified hybrid drive.
//
// Per overbyindustries.space/aerospace/propulsion, this is deliberately
// NOT a set of discrete switchable engines -- it's one propulsion
// controller continuously blending four subsystems every physics frame,
// the same way the real design's controller does across every flight
// regime:
//
//   1. ABEP (air-breathing electric propulsion) -- ionizes ambient
//      atmospheric mass for continuous thrust with no propellant draw.
//      Strong at sea level, tapering with air density exactly like
//      HelgaAerodynamics' own atmosphere model (0-80km per the site;
//      falls out naturally from the same exponential falloff rather
//      than a hard cutoff).
//   2. MHD-Lorentz rail accelerator -- accelerates onboard ionic liquid
//      propellant through magnetic rails for thrust that doesn't care
//      about ambient air at all (works to orbit and beyond).
//   3. IL afterburner -- injects ionic liquid into the MHD exhaust for
//      a big extra kick during launch and orbital insertion. It lights
//      above afterburner_throttle_threshold and stays lit for as long as
//      the throttle stays there.
//      In the published design, an MHD generation mode charges a power
//      reserve that the afterburner drains. The sim deliberately leaves
//      that limit out: with it, thrust faded away about 8 s after full
//      throttle, which in flight read as losing power for no reason.
//   4. Solar wind capture -- electromagnetic sail collection, real but
//      vanishingly small this close to Earth; included for HUD/flavor
//      completeness rather than meaningful thrust in this sim's
//      LEO/MEO scope. It was 500 N wherever the air was thin, which in
//      orbit is a steady 0.011 m/s^2 push: about 60 m/s per revolution,
//      raising a 300 km orbit by roughly 100 km each time round. The solar
//      wind doesn't reach inside the magnetosphere (its boundary, the
//      magnetopause, stands about 10 Earth radii out on the sunward side),
//      so the sail now only pulls beyond magnetopause_altitude_m.
//
// The airframe carries four propulsion units, two per side, each in its
// own nacelle with a movable inlet spike (the visuals live in
// godot/scripts/engine_nacelles.gd). Each unit is rated at a FICTIONAL
// 30,000 lbf with the IL afterburner lit at sea level. Whether a real
// MHD/ABEP unit could produce that is an open question; the number
// stays until real-world testing says otherwise. The 30/40/30 split
// between ABEP, MHD-Lorentz and afterburner is also this sim's own
// tuning. Because ABEP tapers with air density, outside the atmosphere a
// unit delivers about 21,000 lbf with the afterburner lit and 12,000
// without it.
//
// The four properties below (abep/mhd/il_afterburner max thrust) are
// totals for all four units. Each unit applies its quarter at its own
// spanwise station.
//
// ABEP in thin air. The ABEP figure above is an atmospheric one: thrust in
// proportion to the air's density, at any speed. Above about 86 km (where
// the flight model's air becomes the 1976 standard's thermosphere, see
// air_density.h) the ABEP share becomes what an air-breathing electric
// thruster is in orbit, abep::IntakeThruster from the vendored ABEP library
// (thrust.hpp): electrical power times a thrust density, or the air the
// inlets collect times the exhaust velocity, whichever is less,
//   F = min( tau * P , eta_c * rho * v * A_in * c_e ).
// The inlets are the intake (A_in: the four lip circles, radius 0.90 m, in
// engine_nacelles.gd), v is the speed into them (along the nose), and P is
// electrical power from the aircraft's bus: up to abep_electric_power_max_w
// times the throttle, or what HelgaStationKeeping asks for, and never more
// than it says the bus can give (abep_power_available_w). The two models are
// blended across 86-100 km with the same weight as the air. tau, c_e and
// eta_c are test knobs: the ABEP library's own note is that real intake
// efficiency is unproven and no ground test has yet shown net thrust.
// Whether the inlets can ever beat drag doesn't depend on altitude (both go
// with density): it needs eta_c * c_e above C_D * v * A_front / (2 * A_in).
// Helga's inlets are a fifth of its frontal area (10.2 of 51.8 m^2, where
// the ABEP library's example intake is twice its satellite's), so nose-first
// in low orbit that is 43 km/s: an exhaust velocity of 94 km/s at JAXA's 46%
// capture. The default 120 km/s gives the intake 28% more than the drag; at
// tau = 13.7 mN/kW it implies a thruster efficiency of 82%
// (abep::implied_thruster_efficiency), more than flown gridded ion engines
// manage (about 60-70%). With the library's own example, 20 km/s, Helga's inlets collect a
// fifth of what the drag takes. And every degree of angle of attack adds
// 8 m^2 of planform (15%) to the area the drag acts on.
//
// The force applied each physics frame is kept, with the frame number, for
// HelgaGravity's 64-bit orbit integration (gravity.h).
//
// throttle is set externally each physics frame (see
// aircraft_control.gd), the same pattern HelgaAerodynamics uses for
// elevator/aileron/rudder.

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/classes/rigid_body3d.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include <cstdint>
#include <limits>

namespace godot {

class HelgaPropulsion : public Node {
    GDCLASS(HelgaPropulsion, Node)

private:
public:
    static constexpr int ENGINE_COUNT = 4;
    static constexpr double NEWTONS_PER_LBF = 4.4482216152605;
    static constexpr double RATED_UNIT_THRUST_LBF = 30000.0; // fictional, see above
    static constexpr double RATED_TOTAL_THRUST_NEWTONS = ENGINE_COUNT * RATED_UNIT_THRUST_LBF * NEWTONS_PER_LBF;

private:
    RigidBody3D *body = nullptr;

    double throttle = 0.0; // 0..1

    double abep_max_thrust_newtons = RATED_TOTAL_THRUST_NEWTONS * 0.3;
    double mhd_max_thrust_newtons = RATED_TOTAL_THRUST_NEWTONS * 0.4;
    double il_afterburner_max_thrust_newtons = RATED_TOTAL_THRUST_NEWTONS * 0.3;

    // Spanwise station (meters, +X right) of each unit, left outboard to
    // right outboard. Must match engine_nacelles.gd's UNIT_X.
    double engine_station_x[ENGINE_COUNT] = { -6.55, -4.35, 4.35, 6.55 };
    double solar_wind_max_thrust_newtons = 500.0;
    double afterburner_throttle_threshold = 0.85;

    double atmosphere_scale_height = 8500.0; // meters, matches HelgaAerodynamics
    double magnetopause_altitude_m = 57000000.0; // about 10 Earth radii from the centre

    // ABEP in thin air (abep::IntakeThruster; see the class comment).
    double abep_thrust_density_mn_per_kw = 13.7; // tau: JAXA's concept, as Romano et al. (2018) report it
    double abep_exhaust_velocity_ms = 120000.0;  // c_e: an open input, set so the inlets can beat drag (see the class comment)
    double abep_capture_efficiency = 0.46;       // eta_c: JAXA's concept, ibid.
    double abep_intake_area_m2 = 10.18;          // the four inlet lips, radius 0.90 m
    double abep_electric_power_max_w = 30000.0;  // what the four thrusters can take
    double abep_power_command_w = 0.0;           // HelgaStationKeeping's request
    double abep_power_available_w = std::numeric_limits<double>::infinity(); // what the bus can give now

    double abep_thrust = 0.0;
    double mhd_thrust = 0.0;
    double afterburner_thrust = 0.0;
    double solar_wind_thrust = 0.0;

    double thin_air_fraction = 0.0;     // 0 below 86 km, 1 above 100 km
    double abep_power_w = 0.0;          // electrical power the thin-air ABEP drew
    double abep_intake_limit_n = 0.0;   // the most thrust the air collected could give now
    bool abep_intake_limited = false;   // the intake, not the power, set the thin-air thrust

    Vector3 applied_force;      // world axes, everything this node applied last frame
    uint64_t applied_frame = 0; // the physics frame it was applied in

    // abep::validate() throws on bad inputs, and this build has no
    // exceptions (a throw would end the game), so the same checks come first.
    bool abep_inputs_valid() const;

protected:
    static void _bind_methods();

public:
    HelgaPropulsion();
    ~HelgaPropulsion() override;

    void _ready() override;
    void _physics_process(double p_delta) override;

    double get_throttle() const { return throttle; }
    void set_throttle(double p_value) { throttle = p_value < 0.0 ? 0.0 : (p_value > 1.0 ? 1.0 : p_value); }

    double get_abep_thrust() const { return abep_thrust; }
    double get_mhd_thrust() const { return mhd_thrust; }
    double get_afterburner_thrust() const { return afterburner_thrust; }
    double get_solar_wind_thrust() const { return solar_wind_thrust; }
    double get_total_thrust() const { return abep_thrust + mhd_thrust + afterburner_thrust + solar_wind_thrust; }
    int get_engine_count() const { return ENGINE_COUNT; }
    // Thrust from one of the four units (solar wind is a vehicle-level
    // sail effect, so it is not attributed to any unit).
    double get_engine_thrust(int p_index) const {
        if (p_index < 0 || p_index >= ENGINE_COUNT) {
            return 0.0;
        }
        return (abep_thrust + mhd_thrust + afterburner_thrust) / ENGINE_COUNT;
    }
    bool is_afterburner_active() const { return afterburner_thrust > 0.0; }

    double get_thin_air_fraction() const { return thin_air_fraction; }
    double get_abep_power_w() const { return abep_power_w; }
    double get_abep_intake_limit_n() const { return abep_intake_limit_n; }
    bool is_abep_intake_limited() const { return abep_intake_limited; }
    // The force applied in physics frame `frame`, world axes; zero if none.
    Vector3 get_applied_force(uint64_t frame) const { return frame == applied_frame ? applied_force : Vector3(); }

    double get_abep_thrust_density_mn_per_kw() const { return abep_thrust_density_mn_per_kw; }
    void set_abep_thrust_density_mn_per_kw(double v) { abep_thrust_density_mn_per_kw = v; }
    double get_abep_exhaust_velocity_ms() const { return abep_exhaust_velocity_ms; }
    void set_abep_exhaust_velocity_ms(double v) { abep_exhaust_velocity_ms = v; }
    double get_abep_capture_efficiency() const { return abep_capture_efficiency; }
    void set_abep_capture_efficiency(double v) { abep_capture_efficiency = v; }
    double get_abep_intake_area_m2() const { return abep_intake_area_m2; }
    void set_abep_intake_area_m2(double v) { abep_intake_area_m2 = v; }
    double get_abep_electric_power_max_w() const { return abep_electric_power_max_w; }
    void set_abep_electric_power_max_w(double v) { abep_electric_power_max_w = v; }
    double get_abep_power_command_w() const { return abep_power_command_w; }
    void set_abep_power_command_w(double v) { abep_power_command_w = v; }
    double get_abep_power_available_w() const { return abep_power_available_w; }
    void set_abep_power_available_w(double v) { abep_power_available_w = v; }
    double get_magnetopause_altitude_m() const { return magnetopause_altitude_m; }
    void set_magnetopause_altitude_m(double v) { magnetopause_altitude_m = v; }

    double get_abep_max_thrust_newtons() const { return abep_max_thrust_newtons; }
    void set_abep_max_thrust_newtons(double v) { abep_max_thrust_newtons = v; }
    double get_mhd_max_thrust_newtons() const { return mhd_max_thrust_newtons; }
    void set_mhd_max_thrust_newtons(double v) { mhd_max_thrust_newtons = v; }
    double get_il_afterburner_max_thrust_newtons() const { return il_afterburner_max_thrust_newtons; }
    void set_il_afterburner_max_thrust_newtons(double v) { il_afterburner_max_thrust_newtons = v; }
    double get_solar_wind_max_thrust_newtons() const { return solar_wind_max_thrust_newtons; }
    void set_solar_wind_max_thrust_newtons(double v) { solar_wind_max_thrust_newtons = v; }
    double get_afterburner_throttle_threshold() const { return afterburner_throttle_threshold; }
    void set_afterburner_throttle_threshold(double v) { afterburner_throttle_threshold = v; }
    double get_atmosphere_scale_height() const { return atmosphere_scale_height; }
    void set_atmosphere_scale_height(double v) { atmosphere_scale_height = v; }
};

}

#endif // HELGA_PROPULSION_H
