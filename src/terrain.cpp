#include "terrain.h"

#include <godot_cpp/classes/surface_tool.hpp>
#include <godot_cpp/classes/array_mesh.hpp>
#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/classes/concave_polygon_shape3d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/object.hpp>
#include <godot_cpp/core/memory.hpp>
#include <godot_cpp/variant/color.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include <cmath>
#include <utility>

using namespace godot;

namespace {
double smoothstep01(double t) {
    t = t < 0.0 ? 0.0 : (t > 1.0 ? 1.0 : t);
    return t * t * (3.0 - 2.0 * t);
}

// Posterized dark/base/highlight/peak bands, echoing the palette
// approach docs/DESIGN.md describes for the ported ProceduralArtGenerator
// texturing tool -- the "base" band matches the flat Ground plane that
// main.tscn used to draw over the airfield. Only the fallback material uses
// these; terrain.gdshader colours the ground as the sky's planet does.
Color color_for_height(double h) {
    if (h < -20.0) return Color(0.20, 0.32, 0.22);
    if (h < 80.0) return Color(0.30, 0.45, 0.28);
    if (h < 180.0) return Color(0.42, 0.38, 0.30);
    return Color(0.78, 0.78, 0.80);
}
}

HelgaTerrain::HelgaTerrain() {}

HelgaTerrain::~HelgaTerrain() {}

double HelgaTerrain::height_at(double world_x, double world_z) const {
    if (noise.is_null()) {
        return 0.0;
    }
    double r = std::sqrt(world_x * world_x + world_z * world_z);
    double blend;
    if (r <= flatten_radius_m) {
        blend = 0.0;
    } else if (r >= flatten_radius_m + flatten_blend_m) {
        blend = 1.0;
    } else {
        blend = smoothstep01((r - flatten_radius_m) / flatten_blend_m);
    }
    double raw = static_cast<double>(noise->get_noise_2d(static_cast<float>(world_x), static_cast<float>(world_z)));
    return raw * height_amplitude * blend;
}

double HelgaTerrain::surface_height_at(double world_x, double world_z) const {
    // The ground that is drawn and collided with is flat triangles between
    // samples one grid step apart. Between samples it can be many metres off
    // the noise curve, so this follows the triangles: same grid, float
    // samples and diagonal as build_chunk().
    double step = chunk_size / static_cast<double>(subdivisions);
    double i = std::floor(world_x / step);
    double j = std::floor(world_z / step);
    double fx = world_x / step - i;
    double fz = world_z / step - j;
    auto sample = [&](double u, double v) {
        return static_cast<double>(static_cast<float>(height_at(u * step, v * step)));
    };
    double h10 = sample(i + 1.0, j);
    double h01 = sample(i, j + 1.0);
    if (fx + fz <= 1.0) {
        double h00 = sample(i, j);
        return h00 + fx * (h10 - h00) + fz * (h01 - h00);
    }
    double h11 = sample(i + 1.0, j + 1.0);
    return h11 + (1.0 - fx) * (h01 - h11) + (1.0 - fz) * (h10 - h11);
}

Vector3 HelgaTerrain::scene_position_of_cell(const Vector2i &cell) const {
    return Vector3(
        static_cast<real_t>(static_cast<double>(cell.x) * chunk_size - origin_offset_x), 0.0,
        static_cast<real_t>(static_cast<double>(cell.y) * chunk_size - origin_offset_z));
}

void HelgaTerrain::build_chunk(Chunk &chunk, const Vector2i &cell) {
    double origin_x = static_cast<double>(cell.x) * chunk_size;
    double origin_z = static_cast<double>(cell.y) * chunk_size;
    double step = chunk_size / static_cast<double>(subdivisions);
    int stride = subdivisions + 1;

    Ref<SurfaceTool> st;
    st.instantiate();
    st->begin(Mesh::PRIMITIVE_TRIANGLES);

    chunk.heights.resize(static_cast<size_t>(stride * stride));
    for (int j = 0; j < stride; ++j) {
        for (int i = 0; i < stride; ++i) {
            double wx = origin_x + static_cast<double>(i) * step;
            double wz = origin_z + static_cast<double>(j) * step;
            double h = height_at(wx, wz);
            chunk.heights[static_cast<size_t>(j * stride + i)] = static_cast<float>(h);
            st->set_color(color_for_height(h));
            st->add_vertex(Vector3(static_cast<real_t>(i) * static_cast<real_t>(step),
                                    static_cast<real_t>(h),
                                    static_cast<real_t>(j) * static_cast<real_t>(step)));
        }
    }

    // Winding verified to produce an upward (+Y) normal for a Y-up grid:
    // for corners a=(i,j) b=(i+1,j) c=(i,j+1) d=(i+1,j+1), (a,c,b) and
    // (b,c,d) both give edge1 x edge2 = (0,1,0).
    for (int j = 0; j < subdivisions; ++j) {
        for (int i = 0; i < subdivisions; ++i) {
            int a = j * stride + i;
            int b = a + 1;
            int c = a + stride;
            int d = c + 1;
            st->add_index(a);
            st->add_index(c);
            st->add_index(b);
            st->add_index(b);
            st->add_index(c);
            st->add_index(d);
        }
    }

    st->generate_normals();
    Ref<ArrayMesh> mesh = st->commit();

    chunk.mesh_instance->set_mesh(mesh);
    chunk.mesh_instance->set_position(scene_position_of_cell(cell));
}

void HelgaTerrain::rebuild_grid() {
    int span = grid_radius * 2 + 1;
    auto wrap = [span](int v) { return ((v % span) + span) % span; };
    for (int j = 0; j < span; ++j) {
        for (int i = 0; i < span; ++i) {
            Vector2i cell = center_cell + Vector2i(i - grid_radius, j - grid_radius);
            // A cell keeps the same slot while it stays in view, so only
            // cells entering the grid are re-meshed.
            Chunk &chunk = chunks[static_cast<size_t>(wrap(cell.y) * span + wrap(cell.x))];
            if (chunk.has_cell && chunk.cell == cell) {
                continue;
            }
            build_chunk(chunk, cell);
            chunk.cell = cell;
            chunk.has_cell = true;
        }
    }
    rebuild_collision();
    rebuild_distant();
}

void HelgaTerrain::rebuild_distant() {
    // One cell per chunk out to distant_radius, leaving out the cells the
    // near grid covers. Cell offsets run from -r to r around the center, so
    // corner offsets run from -r to r + 1.
    const int r = distant_radius;
    const int g = grid_radius;
    const int side = 2 * r + 2;
    auto corner = [r, side](int ci, int cj) { return (cj + r) * side + (ci + r); };
    auto world_x = [this](double cells) { return (static_cast<double>(center_cell.x) + cells) * chunk_size; };
    auto world_z = [this](double cells) { return (static_cast<double>(center_cell.y) + cells) * chunk_size; };

    distant_corners.resize(static_cast<size_t>(side * side));
    auto wrap = [side](int v) { return ((v % side) + side) % side; };

    Ref<SurfaceTool> st;
    st.instantiate();
    st->begin(Mesh::PRIMITIVE_TRIANGLES);
    std::vector<Vector3> positions; // local to the center cell, by vertex index
    auto add_vertex = [&](double x, double z, double h, const Vector3 &normal) {
        Vector3 p(static_cast<real_t>(x), static_cast<real_t>(h), static_cast<real_t>(z));
        st->set_normal(normal);
        st->set_color(color_for_height(h));
        st->add_vertex(p);
        positions.push_back(p);
        return static_cast<int>(positions.size()) - 1;
    };
    // Shaded from slopes over the near grid's vertex spacing, so the two
    // look alike where they meet.
    const double step = chunk_size / static_cast<double>(subdivisions);
    auto normal_at = [this, step](double wx, double wz) {
        return Vector3(static_cast<real_t>((height_at(wx - step, wz) - height_at(wx + step, wz)) / (2.0 * step)), 1.0,
                       static_cast<real_t>((height_at(wx, wz - step) - height_at(wx, wz + step)) / (2.0 * step)))
                .normalized();
    };
    // Corner vertices first, in corner() order.
    for (int cj = -r; cj <= r + 1; ++cj) {
        for (int ci = -r; ci <= r + 1; ++ci) {
            const Vector2i cell = center_cell + Vector2i(ci, cj);
            DistantCorner &sample = distant_corners[static_cast<size_t>(wrap(cell.y) * side + wrap(cell.x))];
            if (!sample.has_cell || sample.cell != cell) {
                sample.cell = cell;
                sample.has_cell = true;
                sample.height = static_cast<float>(height_at(world_x(ci), world_z(cj)));
                sample.normal = normal_at(world_x(ci), world_z(cj));
            }
            add_vertex(ci * chunk_size, cj * chunk_size, static_cast<double>(sample.height), sample.normal);
        }
    }

    // Wound as front faces seen from above, whatever order the corners
    // arrive in, to match the upward normals. Godot flips the normal on a
    // face seen from behind, so getting this backwards lights the ground from
    // underneath. (build_chunk's triangles face the other way, with downward
    // normals, which that flip turns upward: the same result.)
    auto add_triangle = [&](int a, int b, int c) {
        const Vector3 ab = positions[static_cast<size_t>(b)] - positions[static_cast<size_t>(a)];
        const Vector3 ac = positions[static_cast<size_t>(c)] - positions[static_cast<size_t>(a)];
        if (ab.z * ac.x - ab.x * ac.z > 0.0) {
            std::swap(b, c);
        }
        st->add_index(a);
        st->add_index(b);
        st->add_index(c);
    };

    for (int cj = -r; cj <= r; ++cj) {
        for (int ci = -r; ci <= r; ++ci) {
            if (ci >= -g && ci <= g && cj >= -g && cj <= g) {
                continue; // drawn in detail by the near grid
            }
            const bool west_of_near = ci == -g - 1 && cj >= -g && cj <= g;
            const bool east_of_near = ci == g + 1 && cj >= -g && cj <= g;
            const bool north_of_near = cj == -g - 1 && ci >= -g && ci <= g;
            const bool south_of_near = cj == g + 1 && ci >= -g && ci <= g;
            if (!(west_of_near || east_of_near || north_of_near || south_of_near)) {
                add_triangle(corner(ci, cj), corner(ci, cj + 1), corner(ci + 1, cj));
                add_triangle(corner(ci + 1, cj), corner(ci, cj + 1), corner(ci + 1, cj + 1));
                continue;
            }
            // A cell touching the near grid follows the near chunk's own
            // edge points along that side, so no gap opens between them.
            const bool along_z = west_of_near || east_of_near;
            const int edge_cx = west_of_near ? ci + 1 : ci;
            const int edge_cz = north_of_near ? cj + 1 : cj;
            std::vector<int> edge;
            edge.push_back(corner(edge_cx, edge_cz));
            for (int i = 1; i < subdivisions; ++i) {
                const double x = edge_cx * chunk_size + (along_z ? 0.0 : i * step);
                const double z = edge_cz * chunk_size + (along_z ? i * step : 0.0);
                const double wx = world_x(edge_cx) + (along_z ? 0.0 : i * step);
                const double wz = world_z(edge_cz) + (along_z ? i * step : 0.0);
                edge.push_back(add_vertex(x, z, height_at(wx, wz), normal_at(wx, wz)));
            }
            edge.push_back(along_z ? corner(edge_cx, edge_cz + 1) : corner(edge_cx + 1, edge_cz));
            // The two far corners, next to the first and last edge points.
            const int far_cx = west_of_near ? ci : ci + 1;
            const int far_cz = north_of_near ? cj : cj + 1;
            const int far_first = along_z ? corner(far_cx, edge_cz) : corner(edge_cx, far_cz);
            const int far_last = along_z ? corner(far_cx, edge_cz + 1) : corner(edge_cx + 1, far_cz);
            const int middle = subdivisions / 2;
            for (int i = 0; i < subdivisions; ++i) {
                add_triangle(i < middle ? far_first : far_last, edge[static_cast<size_t>(i)], edge[static_cast<size_t>(i + 1)]);
            }
            add_triangle(far_first, edge[static_cast<size_t>(middle)], far_last);
        }
    }

    distant_mesh->set_mesh(st->commit());
    distant_mesh->set_position(scene_position_of_cell(center_cell));
}

void HelgaTerrain::rebuild_collision() {
    double step = chunk_size / static_cast<double>(subdivisions);
    int stride = subdivisions + 1;

    PackedVector3Array faces;
    faces.resize(static_cast<int64_t>(chunks.size()) * subdivisions * subdivisions * 6);
    int64_t out = 0;
    for (const Chunk &chunk : chunks) {
        // Positions relative to the center cell. Worked out in doubles so
        // neighbouring chunks produce bit-identical shared vertices, which
        // is what lets the physics engine treat their shared edge as
        // internal.
        double base_x = static_cast<double>(chunk.cell.x - center_cell.x) * chunk_size;
        double base_z = static_cast<double>(chunk.cell.y - center_cell.y) * chunk_size;
        auto vertex = [&](int i, int j) {
            return Vector3(static_cast<real_t>(base_x + static_cast<double>(i) * step),
                           static_cast<real_t>(chunk.heights[static_cast<size_t>(j * stride + i)]),
                           static_cast<real_t>(base_z + static_cast<double>(j) * step));
        };
        for (int j = 0; j < subdivisions; ++j) {
            for (int i = 0; i < subdivisions; ++i) {
                faces.set(out++, vertex(i, j));
                faces.set(out++, vertex(i, j + 1));
                faces.set(out++, vertex(i + 1, j));
                faces.set(out++, vertex(i + 1, j));
                faces.set(out++, vertex(i, j + 1));
                faces.set(out++, vertex(i + 1, j + 1));
            }
        }
    }

    Ref<ConcavePolygonShape3D> shape;
    shape.instantiate();
    shape->set_faces(faces);
    // The physics engine treats a concave trimesh as single-sided by
    // default (collidable only from the winding's front face). Terrain
    // should stop the aircraft from any approach angle -- a botched
    // landing or an odd attitude near a hillside shouldn't clip through
    // from the "back" -- so this is enabled explicitly rather than
    // relying on getting triangle winding exactly right.
    shape->set_backface_collision_enabled(true);
    ground_body->set_position(scene_position_of_cell(center_cell));
    ground_collision->set_shape(shape);
}

void HelgaTerrain::shift_origin(const Vector3 &p_shift) {
    origin_offset_x -= static_cast<double>(p_shift.x);
    origin_offset_z -= static_cast<double>(p_shift.z);
    for (auto &chunk : chunks) {
        if (chunk.has_cell) {
            chunk.mesh_instance->set_position(scene_position_of_cell(chunk.cell));
        }
    }
    if (grid_built) {
        ground_body->set_position(scene_position_of_cell(center_cell));
        distant_mesh->set_position(scene_position_of_cell(center_cell));
    }
}

void HelgaTerrain::_ready() {
    follow_target = Object::cast_to<Node3D>(get_node_or_null(follow_target_path));

    noise.instantiate();
    noise->set_noise_type(FastNoiseLite::TYPE_SIMPLEX_SMOOTH);
    noise->set_fractal_type(FastNoiseLite::FRACTAL_FBM);
    noise->set_fractal_octaves(3);
    noise->set_frequency(static_cast<float>(noise_frequency));
    noise->set_seed(1);

    material.instantiate();
    material->set_flag(BaseMaterial3D::FLAG_ALBEDO_FROM_VERTEX_COLOR, true);
    // The colors are sRGB. Read as linear they came out much paler than
    // the old flat Ground plane, leaving it as dark stripes.
    material->set_flag(BaseMaterial3D::FLAG_SRGB_VERTEX_COLOR, true);
    // Cull disabled rather than hand-verified winding trusted alone --
    // same defensive choice src/airframe.h documents for its own
    // procedural mesh: correctness of shape/collision is the goal here,
    // not polish, and this can't be visually confirmed in this dev
    // environment.
    material->set_cull_mode(BaseMaterial3D::CULL_DISABLED);
    material->set_roughness(0.95);

    Ref<Material> drawn_with = terrain_material.is_valid() ? terrain_material : Ref<Material>(material);
    int span = grid_radius * 2 + 1;
    chunks.resize(static_cast<size_t>(span * span));
    for (auto &chunk : chunks) {
        chunk.mesh_instance = memnew(MeshInstance3D);
        add_child(chunk.mesh_instance);
        chunk.mesh_instance->set_material_override(drawn_with);
    }

    distant_mesh = memnew(MeshInstance3D);
    add_child(distant_mesh);
    distant_mesh->set_material_override(drawn_with);

    ground_body = memnew(StaticBody3D);
    add_child(ground_body);
    ground_collision = memnew(CollisionShape3D);
    ground_body->add_child(ground_collision);

    grid_built = false;
}

void HelgaTerrain::_physics_process(double p_delta) {
    (void)p_delta;
    if (follow_target == nullptr || chunks.empty()) {
        return;
    }

    Vector3 target_pos = follow_target->get_global_transform().origin;
    bool above_hide_altitude = static_cast<double>(target_pos.y) > hide_above_altitude_m;
    set_visible(!above_hide_altitude);
    if (above_hide_altitude) {
        return;
    }

    Vector2i new_center(
        static_cast<int32_t>(std::floor((static_cast<double>(target_pos.x) + origin_offset_x) / chunk_size)),
        static_cast<int32_t>(std::floor((static_cast<double>(target_pos.z) + origin_offset_z) / chunk_size)));

    if (!grid_built || new_center != center_cell) {
        center_cell = new_center;
        rebuild_grid();
        grid_built = true;
    }
}

void HelgaTerrain::_bind_methods() {
    ClassDB::bind_method(D_METHOD("get_follow_target_path"), &HelgaTerrain::get_follow_target_path);
    ClassDB::bind_method(D_METHOD("set_follow_target_path", "path"), &HelgaTerrain::set_follow_target_path);
    ClassDB::bind_method(D_METHOD("get_grid_radius"), &HelgaTerrain::get_grid_radius);
    ClassDB::bind_method(D_METHOD("set_grid_radius", "value"), &HelgaTerrain::set_grid_radius);
    ClassDB::bind_method(D_METHOD("get_chunk_size"), &HelgaTerrain::get_chunk_size);
    ClassDB::bind_method(D_METHOD("set_chunk_size", "value"), &HelgaTerrain::set_chunk_size);
    ClassDB::bind_method(D_METHOD("get_subdivisions"), &HelgaTerrain::get_subdivisions);
    ClassDB::bind_method(D_METHOD("set_subdivisions", "value"), &HelgaTerrain::set_subdivisions);
    ClassDB::bind_method(D_METHOD("get_height_amplitude"), &HelgaTerrain::get_height_amplitude);
    ClassDB::bind_method(D_METHOD("set_height_amplitude", "value"), &HelgaTerrain::set_height_amplitude);
    ClassDB::bind_method(D_METHOD("get_flatten_radius_m"), &HelgaTerrain::get_flatten_radius_m);
    ClassDB::bind_method(D_METHOD("set_flatten_radius_m", "value"), &HelgaTerrain::set_flatten_radius_m);
    ClassDB::bind_method(D_METHOD("get_flatten_blend_m"), &HelgaTerrain::get_flatten_blend_m);
    ClassDB::bind_method(D_METHOD("set_flatten_blend_m", "value"), &HelgaTerrain::set_flatten_blend_m);
    ClassDB::bind_method(D_METHOD("get_terrain_material"), &HelgaTerrain::get_terrain_material);
    ClassDB::bind_method(D_METHOD("set_terrain_material", "material"), &HelgaTerrain::set_terrain_material);
    ClassDB::bind_method(D_METHOD("get_hide_above_altitude_m"), &HelgaTerrain::get_hide_above_altitude_m);
    ClassDB::bind_method(D_METHOD("set_hide_above_altitude_m", "value"), &HelgaTerrain::set_hide_above_altitude_m);
    ClassDB::bind_method(D_METHOD("get_height_at", "scene_x", "scene_z"), &HelgaTerrain::get_height_at);
    ClassDB::bind_method(D_METHOD("shift_origin", "shift"), &HelgaTerrain::shift_origin);

    ADD_PROPERTY(PropertyInfo(Variant::NODE_PATH, "follow_target_path"), "set_follow_target_path", "get_follow_target_path");
    ADD_PROPERTY(PropertyInfo(Variant::INT, "grid_radius"), "set_grid_radius", "get_grid_radius");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "chunk_size"), "set_chunk_size", "get_chunk_size");
    ADD_PROPERTY(PropertyInfo(Variant::INT, "subdivisions"), "set_subdivisions", "get_subdivisions");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "height_amplitude"), "set_height_amplitude", "get_height_amplitude");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "flatten_radius_m"), "set_flatten_radius_m", "get_flatten_radius_m");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "flatten_blend_m"), "set_flatten_blend_m", "get_flatten_blend_m");
    ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "hide_above_altitude_m"), "set_hide_above_altitude_m", "get_hide_above_altitude_m");
    ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "terrain_material", PROPERTY_HINT_RESOURCE_TYPE, "Material"), "set_terrain_material", "get_terrain_material");
}
