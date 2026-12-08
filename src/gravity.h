#ifndef HELGA_GRAVITY_H
#define HELGA_GRAVITY_H

// HelgaGravity -- gravity over a round Earth, in the sim's flat world, and
// the orbital motion that comes with it.
//
// The world is flat: position.y is altitude and x/z run along the ground.
// That flat frame is the local-level frame of a round Earth, carried along
// under the aircraft and turning with it so "down" always points at the
// planet's centre. Gravity alone would make that frame wrong for anything
// fast: in it, two more accelerations appear,
//
//   up, along +y:                      v_h^2 / r
//   along the horizontal velocity:   - v_h * v_r / r
//
// where r = R + h is the distance from the Earth's centre, v_h the speed
// along the ground (x/z) and v_r the vertical speed. The first is why an
// orbit doesn't fall: at v_h = sqrt(mu / r) it exactly balances gravity,
// mu / r^2, and level flight at that speed is a circular orbit. The second
// conserves angular momentum: climbing trades horizontal speed for height,
// as it does on a real Kepler orbit. Together with gravity they are exactly
// the two-body equations of motion in polar form (r'' = r theta'^2 - mu/r^2
// and d(r^2 theta')/dt = 0), so an orbit flown here has the period, the
// apoapsis and the periapsis it would have around a real point-mass Earth.
// They are exact for any heading: the frame is "free-azimuth" (it doesn't
// spin about the vertical), so a great circle is a straight line in x/z.
//
// What this leaves out, and why:
//   - Attitude stays referenced to the local horizon. An aircraft with no
//     rate holds its pitch to the horizon (an orbiter's LVLH hold), where a
//     real one that held still in inertial space would see the horizon turn
//     at v_h / r (0.066 deg/s in low orbit). Rotation is Jolt's business and
//     unchanged.
//   - The ground under a fast, high aircraft passes at v_h, not v_h * R / r
//     (4.5% slower at 300 km). x/z distance is distance flown at altitude.
//   - The Earth doesn't turn: no Coriolis, no 465 m/s at the equator, and
//     the air (HelgaAerodynamics) doesn't move with the ground.
//   - No J2 (oblateness), Moon, Sun or radiation pressure.
//
// mu is the WGS 84 value the ABEP library uses (abep::constants::kEarthGM,
// 3.986004418e14 m^3/s^2) and R the mean radius, 6,371 km, the sphere the
// sky shader draws. Surface gravity follows from them: 9.8203 m/s^2 (it was
// a round 9.81 before; the 0.1% is the cost of orbits that agree with the
// library's propagator to the metre).
//
// Precision. Godot's physics (Jolt in a single-precision build) keeps
// positions and velocities in 32-bit floats. At 7.7 km/s a velocity can only
// change in steps of 0.5 mm/s, and at 300 km altitude moves in steps of 3 cm:
// a tick's worth of orbital drag (about 1e-9 m/s) is rounded away entirely,
// a vertical speed under 0.9 m/s never moves the aircraft, and an eccentric
// orbit flown by Jolt alone (32-bit, first-order steps) is kilometres off
// within a revolution: 5.7 km in altitude on a 300 x 511 km orbit. So
// above precise_above_m this node keeps the translational state -- the
// altitude of the centre of mass and the velocity -- in 64-bit floats and
// integrates it itself, with RK4 over each tick, from gravity and the curved-
// world terms plus the forces HelgaAerodynamics, HelgaPropulsion and
// HelgaReactionControl report.
// Each tick it writes the result back to the body, which then only ever
// differs from it by Jolt's last rounding. Rotation, and every force's
// moment, are still Jolt's.
//
// Anything else that moves the aircraft -- a script setting its velocity or
// teleporting it, a collision -- shows up as a step that doesn't match those
// forces, and the 64-bit state starts again from the body's (a resync). So
// the 64-bit state is never a second, competing truth: it is the body's own
// state, carried at higher precision while nothing else touches it. Below
// precise_above_m (30 km; well clear of the ground and of every force a
// script applies) the body is integrated by Jolt alone, as before.
//
// Lives as a sibling of HelgaAerodynamics/HelgaPropulsion under
// HelgaAircraft, reaching its parent RigidBody3D the same way those do.

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/classes/rigid_body3d.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include <cstdint>

namespace godot {

class HelgaAerodynamics;
class HelgaPropulsion;
class HelgaReactionControl;

class HelgaGravity : public Node {
    GDCLASS(HelgaGravity, Node)

public:
    // Translational state of the centre of mass: altitude above R, the
    // velocity in the flat world's axes (y up), and the angle travelled
    // round the Earth's centre (the downrange angle).
    struct Motion {
        double altitude_m = 0.0;
        double vx = 0.0;
        double vy = 0.0;
        double vz = 0.0;
        double angle_rad = 0.0;
    };

private:
    RigidBody3D *body = nullptr;
    HelgaAerodynamics *aerodynamics = nullptr;
    HelgaPropulsion *propulsion = nullptr;
    HelgaReactionControl *reaction_control = nullptr;

    double earth_radius_m = 6371000.0;
    bool precise_enabled = true;
    double precise_above_m = 30000.0;

    // Readings, refreshed every physics frame.
    double local_gravity_ms2 = 9.81;
    double orbital_velocity_ms = 0.0;
    Motion motion;              // best estimate: the 64-bit state while precise, else the body's
    double semi_major_axis_m = 0.0;
    double eccentricity = 0.0;
    double apoapsis_altitude_m = 0.0;
    double periapsis_altitude_m = 0.0;
    double orbital_period_s = 0.0;
    bool orbit_bound = true;

    // The 64-bit integration (see the class comment).
    bool precise = false;
    Motion truth;
    Vector3 velocity_set;           // the body's velocity at the start of the last step
    double altitude_set = 0.0;      // its centre of mass altitude at the start of the last step
    Vector3 force_applied;          // what this node applied for the last step
    uint64_t step_frame = 0;        // the physics frame of the last step
    bool stepped = false;           // step_frame is set
    bool placed = false;            // place() set `truth` for the coming step
    int resync_count = 0;

    double mu() const;
    // Gravity and the curved-world terms at a state, m/s^2, plus `other`.
    static void acceleration(double mu, double radius, const Motion &m, const double other[3], double out[3]);
    // One RK4 step of length dt under gravity, the curved-world terms and a
    // constant extra acceleration.
    static Motion rk4(double mu, double radius, const Motion &m, const double other[3], double dt);
    Vector3 reported_force(uint64_t frame) const;
    void update_elements();

protected:
    static void _bind_methods();

public:
    HelgaGravity();
    ~HelgaGravity() override;

    void _ready() override;
    void _physics_process(double p_delta) override;

    // Current local gravitational acceleration, mu / r^2, m/s^2.
    double get_local_gravity_ms2() const { return local_gravity_ms2; }
    // Circular-orbit speed at the current altitude, sqrt(mu / r), m/s: the
    // horizontal speed at which level flight is an orbit (the curved-world
    // relief v^2 / r equals gravity). HelgaFlightComputer's ASCENT->ORBIT
    // guard checks against it.
    double get_orbital_velocity_ms() const { return orbital_velocity_ms; }

    double get_earth_radius_m() const { return earth_radius_m; }
    void set_earth_radius_m(double v) { earth_radius_m = v; }
    // mu / R^2: 9.8203 m/s^2 with the defaults.
    double get_surface_gravity_ms2() const;
    double get_gravitational_parameter() const { return mu(); }

    bool get_precise_enabled() const { return precise_enabled; }
    void set_precise_enabled(bool v) { precise_enabled = v; }
    double get_precise_above_m() const { return precise_above_m; }
    void set_precise_above_m(double v) { precise_above_m = v; }
    bool is_precise() const { return precise; }
    int get_resync_count() const { return resync_count; }

    // The best translational state: 64-bit while precise, else the body's.
    double get_true_altitude_m() const { return motion.altitude_m; }
    Vector3 get_true_velocity() const;
    double get_true_vertical_speed_ms() const { return motion.vy; }
    double get_true_horizontal_speed_ms() const;
    // The angle travelled round the Earth's centre, at the same instant as
    // the state above (with the 64-bit state, integrated with it).
    double get_downrange_angle_rad() const { return motion.angle_rad; }
    void set_downrange_angle_rad(double v) {
        motion.angle_rad = v;
        truth.angle_rad = v;
    }

    // The osculating orbit (two-body, from abep/orbit.hpp), from the best
    // state. Altitudes are above R. On an escape trajectory orbit_bound is
    // false, the apoapsis and period are 0, and the semi-major axis negative.
    double get_semi_major_axis_m() const { return semi_major_axis_m; }
    double get_eccentricity() const { return eccentricity; }
    double get_apoapsis_altitude_m() const { return apoapsis_altitude_m; }
    double get_periapsis_altitude_m() const { return periapsis_altitude_m; }
    double get_orbital_period_s() const { return orbital_period_s; }
    bool is_orbit_bound() const { return orbit_bound; }

    // Puts the aircraft's centre of mass at altitude_m, moving at (vx, vy,
    // vz), with the 64-bit state set exactly from these values where it is
    // on (the body gets them rounded to 32 bits): a script setting
    // linear_velocity directly can only set a 32-bit velocity, which at
    // 7.7 km/s is up to 0.25 mm/s off, enough to make a "circular" orbit
    // 0.8 m eccentric. Call it before this node's physics step in a frame
    // (from a SceneTree script after `await physics_frame`). Attitude and
    // horizontal position are left as they are.
    void place(double altitude_m, double vx, double vy, double vz);

    // The reference for tests: abep::propagate (fixed-step RK4, two-body,
    // J2 off) from a point at altitude_m above a sphere of radius_m, moving
    // at horizontal_speed_ms along the ground and vertical_speed_ms up, for
    // seconds. Returns [altitude_m, vertical_speed_ms, horizontal_speed_ms,
    // angle travelled around the centre in radians].
    static PackedFloat64Array propagate_reference(double altitude_m, double horizontal_speed_ms, double vertical_speed_ms,
                                                  double seconds, double step_s, double radius_m);
};

}

#endif // HELGA_GRAVITY_H
