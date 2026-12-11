#ifndef HELGA_AERODYNAMICS_H
#define HELGA_AERODYNAMICS_H

// HelgaAerodynamics -- drives the aircraft's HelgaAeroSurface children
// each physics frame.
//
// Expected scene layout: a RigidBody3D (the aircraft body) with a
// HelgaAerodynamics node as a direct child at the origin, which in turn
// has one HelgaAeroSurface child per lifting panel (left wing, right
// wing, horizontal stabilizer/elevons, vertical fin/rudder, canard --
// whatever the airframe actually has). Each surface's own Node3D
// transform in the scene *is* its position and orientation for
// aerodynamic purposes -- a dihedral wing panel tilted a few degrees in
// the editor gets that dihedral's roll stability for free, because this
// class evaluates relative wind in each surface's own local frame.
//
// Per physics frame: for each surface, compute the velocity of the air
// at that surface's specific location (the body's velocity at the
// center of mass plus the velocity contributed by the body's own
// rotation, v = v_com + omega x r) so surfaces further from the axis of
// rotation -- and surfaces on the outside of a roll or yaw -- see a
// different, physically correct relative wind than surfaces near the
// center. That's what produces real damping and real (unscripted)
// post-stall spin behavior instead of hand-tuned damping coefficients.
//
// Fast flight in dense air makes that damping stiff: evaluated once per
// physics tick it overshoots, and above about density x airspeed = 700
// the roll rate grew without limit (a dive to 9 km at 2,000 m/s spun the
// aircraft at the engine's 47 rad/s cap and even sped it up). So above
// substep_density_speed, each tick is split into sub-steps that predict
// the motion, and the average force and torque are applied. Below it
// there is one step, exactly as before.
//
// Thin air. The density comes from helga::air::density (air_density.h):
// this node's own exponential atmosphere below 86 km, the 1976 standard
// above 100 km. The surfaces' lift and drag are continuum aerodynamics,
// which stops being true once the air is so thin that a molecule crosses
// the aircraft without meeting another: the free-molecular flow of low
// orbit. There each molecule that hits gives up its momentum, and the
// usual estimate is a drag coefficient of about 2.2 on the area the
// aircraft presents to the flow (Romano et al. 2018, as the ABEP library
// uses it), with next to no lift. Continuum drag (the surfaces' parasite
// drag, 0.02 on 240 m^2 of wing and tail) would give a nose-first Helga a
// drag area of about 5 m^2 in orbit; free-molecular flow gives 2.2 times its
// 51.8 m^2 frontal area, 114 m^2, 22 times as much. So the surfaces' forces
// fade out, and a
// free-molecular drag fades in, with the Knudsen number (mean free path over
// rarefied_reference_length_m) across the usual bridge from Kn = 0.001 to
// 10: with the default 10 m it starts at 92 km, is half-way at 111 km and
// complete at 169 km. The free-molecular drag
// acts at the centre of mass, along the flow, on the projected area of a box
// with the airframe's frontal, planform and side areas (measured from the
// model's silhouettes). Below 92 km nothing here changes.
//
// Entry. entry_trim (0..1) is set by the entry law (entry_law.gd) on a
// return from orbit, and is 0 in all other flight. At 1 the flight computer
// trims out the surfaces' moments (their forces act through the centre of
// mass, and the entry law does the turning), and the lifting body the panels
// leave out joins in: the surfaces total 240 m^2 of a 457 m^2 planform. Its
// force is Newtonian, Cn = 2 sin^2(alpha), normal to the planform, which is
// the usual hypersonic estimate for a flat underside.
//
// The force this node applied each physics frame is kept, with the frame
// number, for HelgaGravity's 64-bit orbit integration, which needs every
// force on the aircraft (gravity.h).

#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/classes/rigid_body3d.hpp>
#include <godot_cpp/variant/basis.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include <cstdint>
#include <vector>

namespace godot {

class HelgaAeroSurface;

class HelgaAerodynamics : public Node3D {
    GDCLASS(HelgaAerodynamics, Node3D)

private:
    RigidBody3D *body = nullptr;
    std::vector<HelgaAeroSurface *> surfaces;

    double elevator = 0.0; // -1..1
    double aileron = 0.0;  // -1..1
    double rudder = 0.0;   // -1..1
    double flaps = 0.0;    // 0..1, symmetric flap lever position
    double spoilers = 0.0; // 0..1, ground spoilers (see aircraft_control.gd)

    double air_density_sea_level = 1.225;   // kg/m^3
    double atmosphere_scale_height = 8500.0; // meters

    // Free-molecular flow (see the class comment). Areas in m^2: the
    // airframe's silhouette seen from ahead, from above and from the side.
    double free_molecular_drag_coefficient = 2.2;
    // Measured 2026-12-08 by rasterizing every visible mesh, gear up.
    double frontal_area_m2 = 51.8;
    double planform_area_m2 = 456.8;
    double side_area_m2 = 132.3;
    double rarefied_reference_length_m = 10.0;
    double entry_body_area_m2 = 216.8; // planform minus the surfaces' 240 m^2
    double entry_trim = 0.0;           // 0..1, see the class comment

    // Whole-aircraft readings, refreshed once per physics frame for
    // HUD/debug/FSM guard-condition use -- distinct from each surface's
    // own local angle of attack.
    double airspeed = 0.0;
    double angle_of_attack_deg = 0.0;
    double sideslip_deg = 0.0;
    double air_density = 1.225;
    double free_molecular_fraction = 0.0; // 0 continuum .. 1 free-molecular
    double drag_force_n = 0.0;            // the aero force's component against the velocity

    double continuum_scale = 1.0;         // 1 - free_molecular_fraction, applied to the surfaces
    Vector3 applied_force;      // world axes, the whole aero force of the last frame
    uint64_t applied_frame = 0; // the physics frame it was applied in

    static double clamp_input(double p_value) { return p_value < -1.0 ? -1.0 : (p_value > 1.0 ? 1.0 : p_value); }
    static double clamp_unit(double p_value) { return p_value < 0.0 ? 0.0 : (p_value > 1.0 ? 1.0 : p_value); }

    // Area the airframe presents to a flow coming from `flow_dir_body` (a
    // unit vector in body axes), m^2: the box model of the class comment.
    double projected_area(const Vector3 &flow_dir_body) const;

    // One sub-step per this much density x airspeed (kg/m^2/s).
    static constexpr double substep_density_speed = 250.0;
    static constexpr int max_substeps = 64;

    // World-space force on one surface, given its pose relative to the body
    // origin and the body's motion.
    Vector3 surface_force(HelgaAeroSurface *surface, const Basis &surface_basis, const Vector3 &offset,
                          const Vector3 &velocity, const Vector3 &angular_velocity) const;
    // Returns the total force applied.
    Vector3 apply_substepped(double p_delta, int substeps);

protected:
    static void _bind_methods();

public:
    HelgaAerodynamics();
    ~HelgaAerodynamics() override;

    void _ready() override;
    void _physics_process(double p_delta) override;

    double get_elevator() const { return elevator; }
    void set_elevator(double p_value) { elevator = clamp_input(p_value); }
    double get_aileron() const { return aileron; }
    void set_aileron(double p_value) { aileron = clamp_input(p_value); }
    double get_rudder() const { return rudder; }
    void set_rudder(double p_value) { rudder = clamp_input(p_value); }
    double get_flaps() const { return flaps; }
    void set_flaps(double p_value) { flaps = clamp_unit(p_value); }
    double get_spoilers() const { return spoilers; }
    void set_spoilers(double p_value) { spoilers = clamp_unit(p_value); }

    double get_air_density_sea_level() const { return air_density_sea_level; }
    void set_air_density_sea_level(double p_value) { air_density_sea_level = p_value; }
    double get_atmosphere_scale_height() const { return atmosphere_scale_height; }
    void set_atmosphere_scale_height(double p_value) { atmosphere_scale_height = p_value; }

    double get_free_molecular_drag_coefficient() const { return free_molecular_drag_coefficient; }
    void set_free_molecular_drag_coefficient(double v) { free_molecular_drag_coefficient = v; }
    double get_frontal_area_m2() const { return frontal_area_m2; }
    void set_frontal_area_m2(double v) { frontal_area_m2 = v; }
    double get_planform_area_m2() const { return planform_area_m2; }
    void set_planform_area_m2(double v) { planform_area_m2 = v; }
    double get_side_area_m2() const { return side_area_m2; }
    void set_side_area_m2(double v) { side_area_m2 = v; }
    double get_rarefied_reference_length_m() const { return rarefied_reference_length_m; }
    void set_rarefied_reference_length_m(double v) { rarefied_reference_length_m = v; }

    double get_entry_trim() const { return entry_trim; }
    void set_entry_trim(double v) { entry_trim = clamp_unit(v); }
    double get_entry_body_area_m2() const { return entry_body_area_m2; }
    void set_entry_body_area_m2(double v) { entry_body_area_m2 = v; }

    double get_airspeed() const { return airspeed; }
    double get_angle_of_attack_deg() const { return angle_of_attack_deg; }
    double get_sideslip_deg() const { return sideslip_deg; }
    // The density the lift/drag pass above uses (air_density.h) -- exposed
    // so other systems (e.g. HelgaReentrySystem's dynamic pressure / heat
    // flux) read the one atmosphere model instead of each keeping their own
    // copy of it.
    double get_air_density() const { return air_density; }
    // The same model at any altitude, with this node's low-altitude settings.
    double get_density_at(double altitude_m) const;
    double get_free_molecular_fraction() const { return free_molecular_fraction; }
    // Drag, N: the whole aero force's component against the velocity.
    double get_drag_force_n() const { return drag_force_n; }
    // The force applied in physics frame `frame`, world axes; zero if none.
    Vector3 get_applied_force(uint64_t frame) const { return frame == applied_frame ? applied_force : Vector3(); }
};

}

#endif // HELGA_AERODYNAMICS_H
