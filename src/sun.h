#ifndef HELGA_SUN_H
#define HELGA_SUN_H

// HelgaSun -- day and night: the sun as it moves across Helga's sky while the
// aircraft goes round the Earth, and the Earth's shadow.
//
// The flat world is the local-level frame of a round Earth carried along
// under the aircraft (gravity.h). That frame turns, relative to the stars,
// at w = (up x v_h) / r as the aircraft travels: once per orbit in orbit,
// hardly at all in ordinary flight (1.3 degrees in ten minutes at 250 m/s).
// The sun is fixed among the stars, so in the flat world it turns the other
// way, at -w: this node carries its direction in 64 bits, turns it by -w
// every physics step from HelgaGravity's state, and points the scene's
// DirectionalLight3D along it, so the sky shader, the terrain and the
// aircraft's lighting all follow, sunrise to sunset. On the ground nothing
// moves: the Earth doesn't rotate in this sim, so there is no time of day
// beyond what flying round it brings.
//
// The shadow is the ABEP library's (abep/eclipse.hpp): a cylinder of the
// Earth's radius behind it, no penumbra. The aircraft is at (0, R + h, 0)
// from the Earth's centre in the flat frame, so that is all it needs. In it,
// station keeping's solar array gives nothing (station_keeping.h) and the
// light goes out, faded over penumbra_m of shadow depth so the dark doesn't
// arrive in one frame (the power switches sharply, as the library's model
// has it).
//
// Readings for the HUD and tests: whether the aircraft is in sunlight, the
// beta angle (the sun's angle out of the orbit plane; positive on the side
// the angular momentum points to, as abep::beta_angle has it), the share of
// a circular orbit at this altitude and beta spent in shadow
// (abep::circular_orbit_eclipse_fraction), and the time to the next sunrise
// or sunset along the present heading.
//
// The sun's direction at the start is the scene's DirectionalLight3D's, so
// the airfield looks as it did; set_sun_direction() points it anywhere.
// It sits ahead of the aircraft in the scene tree, so station keeping reads
// the shadow of the same physics frame.

#include <godot_cpp/classes/directional_light3d.hpp>
#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/classes/rigid_body3d.hpp>
#include <godot_cpp/variant/node_path.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace godot {

class HelgaGravity;

class HelgaSun : public Node {
    GDCLASS(HelgaSun, Node)

private:
    NodePath light_path;
    NodePath aircraft_path;
    DirectionalLight3D *light = nullptr;
    RigidBody3D *aircraft = nullptr;
    HelgaGravity *gravity = nullptr;

    bool follow_orbit = true;
    double penumbra_m = 20000.0;

    double toward_sun[3] = { 0.0, 1.0, 0.0 }; // unit, flat-world axes
    double light_energy = 1.0;                // the light's energy in full sun, from the scene
    bool sunlit = true;
    double shadow_depth_m = 0.0;              // how far inside the shadow cylinder, m (0 outside)
    double beta_deg = 0.0;
    double eclipse_fraction = 0.0;
    double seconds_to_terminator = -1.0;
    double terminator_timer = 0.0;

    double radius() const;
    double altitude() const;
    void place_light();
    void update_shadow();
    void update_terminator();

protected:
    static void _bind_methods();

public:
    HelgaSun();
    ~HelgaSun() override;

    void _ready() override;
    void _physics_process(double p_delta) override;

    NodePath get_light_path() const { return light_path; }
    void set_light_path(const NodePath &p) { light_path = p; }
    NodePath get_aircraft_path() const { return aircraft_path; }
    void set_aircraft_path(const NodePath &p) { aircraft_path = p; }
    bool get_follow_orbit() const { return follow_orbit; }
    void set_follow_orbit(bool v) { follow_orbit = v; }
    double get_penumbra_m() const { return penumbra_m; }
    void set_penumbra_m(double v) { penumbra_m = v; }

    // Unit vector toward the sun, flat-world axes.
    Vector3 get_sun_direction() const;
    void set_sun_direction(const Vector3 &direction);
    // Points the sun in the orbit's frame: beta out of the orbit plane, and
    // `phase_deg` round it from straight overhead, towards prograde. Uses the
    // aircraft's present velocity for the orbit plane.
    void set_sun_in_orbit_frame(double beta, double phase_deg);

    bool is_sunlit() const { return sunlit; }
    double get_shadow_depth_m() const { return shadow_depth_m; }
    double get_sun_elevation_deg() const;
    double get_beta_deg() const { return beta_deg; }
    double get_eclipse_fraction() const { return eclipse_fraction; }
    // Seconds until the aircraft crosses into or out of the shadow, flying on
    // as now at this altitude; -1 if it never does (a high beta angle).
    double get_seconds_to_terminator() const { return seconds_to_terminator; }
};

}

#endif // HELGA_SUN_H
