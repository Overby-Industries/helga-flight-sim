#ifndef HELGA_TERRAIN_H
#define HELGA_TERRAIN_H

// HelgaTerrain -- procedurally generated ground terrain that follows the
// aircraft, giving low-altitude flight (taxi/takeoff/climb/approach/
// landing) real relief to look at and fly over instead of the flat green
// plane main.tscn shipped with before this. This is the "complete C++
// procedurally generated world" the user asked for -- deliberately scoped
// to terrain relief + collision, not a full planet: the sim's coordinate
// system stays the flat-plane-not-geocentric model documented in
// gravity.h, so "the world" here means "the ground looks and collides
// like real terrain wherever the aircraft flies," not a rendered sphere.
//
// A fixed-size grid of square chunks (see grid_radius/chunk_size) is kept
// centered on a follow target (the aircraft) in whole-chunk steps: each
// physics frame checks which chunk cell the target is in, and if that
// cell changed, resyncs the grid around the new center. Chunk slots are
// indexed by cell modulo the grid span, so only the chunks entering view
// are re-meshed (a chunk's height data can't change once its cell is
// fixed -- the noise field is deterministic).
//
// Height comes from a single FastNoiseLite field sampled in *world*
// space (not chunk-local), so adjacent chunks' shared edge vertices
// always agree exactly -- no seams. That raw noise is then blended
// toward exactly zero within flatten_radius_m of the world origin (where
// the airfield and the aircraft's spawn sit), ramping up to full relief by flatten_radius_m +
// flatten_blend_m out. This is what keeps HelgaFlightComputer's altitude
// guard conditions (which read the aircraft's raw world-Y position, see
// aircraft_control.gd) and the gear-contact physics honest: the ground
// under the runway is still exactly Y=0, same as before terrain existed.
//
// Hidden entirely above hide_above_altitude_m -- from orbital altitude,
// individual terrain relief isn't visible or meaningful anyway (rendering
// a curved-Earth view from orbit is a separate, much bigger art task, out
// of scope here per docs/DESIGN.md's "top-tier visuals are separate,
// additional work" note), and skipping regeneration work up there is a
// real perf win during ascent/orbit/reentry.
//
// Collision for the whole grid is ONE ConcavePolygonShape3D, built from
// the same height samples as the visual chunks. It used to be one body
// per chunk, and rolling wheels snagged on the seams between those
// separate trimeshes: about a third of seam crossings in testing threw
// the nose up or down at up to 70 deg/s. Within a single mesh the
// physics engine ignores flat internal edges, and no crossing jolted.
// This collision also covers the runway, and the terrain is the only ground
// drawn there: main.tscn's flat 4 km "Ground" plane, which coincided with
// it at Y=0, was removed on 2026-12-08.
//
// Floating origin: the scene is periodically re-centred on the aircraft
// (see godot/scripts/floating_origin.gd) to keep single-precision
// positions accurate over long high-speed flights. shift_origin() keeps
// every height sample tied to its true world position; get_height_at()
// takes scene coordinates.

#include <godot_cpp/classes/node3d.hpp>
#include <godot_cpp/classes/fast_noise_lite.hpp>
#include <godot_cpp/classes/mesh_instance3d.hpp>
#include <godot_cpp/classes/static_body3d.hpp>
#include <godot_cpp/classes/collision_shape3d.hpp>
#include <godot_cpp/classes/standard_material3d.hpp>
#include <godot_cpp/variant/vector2i.hpp>
#include <godot_cpp/variant/node_path.hpp>

#include <vector>

namespace godot {

class HelgaTerrain : public Node3D {
    GDCLASS(HelgaTerrain, Node3D)

private:
    struct Chunk {
        MeshInstance3D *mesh_instance = nullptr;
        std::vector<float> heights; // (subdivisions + 1)^2 samples, row by row
        Vector2i cell;
        bool has_cell = false;
    };

    NodePath follow_target_path;
    Node3D *follow_target = nullptr;

    Ref<FastNoiseLite> noise;
    Ref<StandardMaterial3D> material;
    // Draws the ground when set; main.tscn gives it terrain.gdshader, which
    // colours and hazes it to match the planet the sky draws beyond it. The
    // fallback is the plain height-coloured material above.
    Ref<Material> terrain_material;

    std::vector<Chunk> chunks;
    Vector2i center_cell = Vector2i(0, 0);
    bool grid_built = false;

    StaticBody3D *ground_body = nullptr;
    CollisionShape3D *ground_collision = nullptr;

    // Ground from the edge of the near grid out toward the horizon, so
    // clear weather doesn't show the near grid's edge. Drawn only, with one
    // vertex per chunk corner: the near grid moves with the aircraft, so
    // nothing can reach it.
    MeshInstance3D *distant_mesh = nullptr;
    int distant_radius = 48;           // chunks out from the center cell: about 38 km

    // Its corner samples, kept between rebuilds: a corner keeps the same slot
    // while it stays in view, so only corners coming into view are sampled.
    struct DistantCorner {
        Vector2i cell;
        bool has_cell = false;
        float height = 0.0f;
        Vector3 normal;
    };
    std::vector<DistantCorner> distant_corners;

    // True world position = scene position + this offset. Doubles, so it
    // stays exact however far the aircraft has travelled.
    double origin_offset_x = 0.0;
    double origin_offset_z = 0.0;

    int grid_radius = 4;               // chunks out from center in each direction
    double chunk_size = 800.0;         // meters per chunk edge
    int subdivisions = 4;              // quads per chunk edge (5x5 verts)
    double height_amplitude = 90.0;    // meters, peak relief -- gentle rolling terrain,
                                        // not the sim's own mountains: a full-elevator
                                        // takeoff roll gone wrong (see aircraft_control.gd's
                                        // ground-recovery safety net) shouldn't be able to
                                        // sink into a 200m+ valley a couple km out and read
                                        // as "fell through the world."
    double noise_frequency = 1.0 / 1800.0;
    double flatten_radius_m = 2000.0;  // fully flat within this radius of world origin --
                                        // covers a full early takeoff/landing roll with margin
    double flatten_blend_m = 1500.0;   // ramps to full relief over this additional distance
    double hide_above_altitude_m = 30000.0;

    double height_at(double world_x, double world_z) const; // noise sample, for grid vertices
    double surface_height_at(double world_x, double world_z) const; // the triangles between them
    Vector3 scene_position_of_cell(const Vector2i &cell) const;
    void build_chunk(Chunk &chunk, const Vector2i &cell);
    void rebuild_grid();
    void rebuild_collision();
    void rebuild_distant();

protected:
    static void _bind_methods();

public:
    HelgaTerrain();
    ~HelgaTerrain() override;

    void _ready() override;
    void _physics_process(double p_delta) override;

    NodePath get_follow_target_path() const { return follow_target_path; }
    void set_follow_target_path(const NodePath &p_path) { follow_target_path = p_path; }

    int get_grid_radius() const { return grid_radius; }
    void set_grid_radius(int v) { grid_radius = v; }
    double get_chunk_size() const { return chunk_size; }
    void set_chunk_size(double v) { chunk_size = v; }
    int get_subdivisions() const { return subdivisions; }
    void set_subdivisions(int v) { subdivisions = v; }
    double get_height_amplitude() const { return height_amplitude; }
    void set_height_amplitude(double v) { height_amplitude = v; }
    double get_flatten_radius_m() const { return flatten_radius_m; }
    void set_flatten_radius_m(double v) { flatten_radius_m = v; }
    double get_flatten_blend_m() const { return flatten_blend_m; }
    void set_flatten_blend_m(double v) { flatten_blend_m = v; }
    Ref<Material> get_terrain_material() const { return terrain_material; }
    void set_terrain_material(const Ref<Material> &p_material) { terrain_material = p_material; }
    double get_hide_above_altitude_m() const { return hide_above_altitude_m; }
    void set_hide_above_altitude_m(double v) { hide_above_altitude_m = v; }

    // Height of the ground surface, exactly as drawn and collided with. Used
    // by aircraft_control.gd's below-ground recovery, pitch_law.gd and
    // orbit_camera.gd. It must not return the smooth noise value: that made
    // the recovery treat an aircraft on its wheels as underground and reset
    // it about once a second, so it stayed stuck on the hillside.
    double get_height_at(double scene_x, double scene_z) const { return surface_height_at(scene_x + origin_offset_x, scene_z + origin_offset_z); }

    // Everything in the scene has just moved by p_shift (horizontal only).
    void shift_origin(const Vector3 &p_shift);
};

}

#endif // HELGA_TERRAIN_H
