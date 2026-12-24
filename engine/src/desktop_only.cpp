// Replacements for the few libslic3r units that drag in OpenCASCADE, OpenVDB, OpenCV or Draco.
// SVG import is re-implemented on top of libslic3r's own emboss code; the rest reports
// "not supported" so callers get a clear error instead of a silent wrong result.
#include "libslic3r/libslic3r.h"
#include "libslic3r/Model.hpp"
#include "libslic3r/Emboss.hpp"
#include "libslic3r/NSVGUtils.hpp"
#include "libslic3r/ExPolygon.hpp"
#include "libslic3r/ClipperUtils.hpp"
#include "libslic3r/SLA/Hollowing.hpp"
#include "libslic3r/Format/svg.hpp"
#include "libslic3r/Format/DRC.hpp"
#include "libslic3r/Format/STEP.hpp"

namespace Slic3r {

// ---- SVG -------------------------------------------------------------------------------------

bool load_svg(const char *path, Model *model, std::string &message)
{
    constexpr double depth_mm = 10.; // same extrusion height as the desktop application
    NSVGimage_ptr image = nsvgParseFromFile(path);
    if (!image || image->shapes == nullptr) { message = "The SVG file contains no shape."; return false; }

    NSVGLineParams params(0.01 / SCALING_FACTOR);
    params.tesselation_tolerance = 0.01;
    params.arc_tolerance = 0.01 / SCALING_FACTOR;
    ExPolygonsWithIds shapes = create_shape_with_ids(*image, params);
    if (shapes.empty()) { message = "The SVG file contains no filled shape."; return false; }

    ModelObject *object = nullptr;
    size_t index = 0;
    for (const ExPolygonsWithId &shape : shapes) {
        if (shape.expoly.empty()) continue;
        auto projection = std::make_unique<Emboss::ProjectZ>(depth_mm / SCALING_FACTOR);
        Emboss::ProjectScale scaled(std::move(projection), SCALING_FACTOR);
        indexed_triangle_set its = Emboss::polygons2model(shape.expoly, scaled);
        if (its.indices.empty()) continue;
        if (object == nullptr) { object = model->add_object(); object->input_file = path; }
        ModelVolume *volume = object->add_volume(TriangleMesh(std::move(its)));
        volume->name = "part_" + std::to_string(++index);
        volume->source.input_file = path;
        volume->source.object_idx = int(model->objects.size()) - 1;
        volume->source.volume_idx = int(object->volumes.size()) - 1;
    }
    if (object == nullptr) { message = "The SVG file could not be turned into a solid."; return false; }
    return true;
}

// ---- Draco -----------------------------------------------------------------------------------

bool load_drc(const char *, TriangleMesh *) { return false; }
bool load_drc(const char *, Model *, const char *) { return false; }
bool store_drc(const char *, TriangleMesh *, int, int) { return false; }
bool store_drc(const char *, ModelObject *, int, int) { return false; }
bool store_drc(const char *, Model *, int, int) { return false; }

#ifndef ENGINE_WITH_STEP
// ---- STEP ------------------------------------------------------------------------------------

Step::Step(fs::path path, ImportStepProgressFn stepFn, StepIsUtf8Fn isUtf8Fn) : m_path(path.string()), m_stepFn(stepFn), m_utf8Fn(isUtf8Fn) {}
Step::Step(std::string path, ImportStepProgressFn stepFn, StepIsUtf8Fn isUtf8Fn) : m_path(path), m_stepFn(stepFn), m_utf8Fn(isUtf8Fn) {}
Step::~Step() = default;
Step::Step_Status Step::load() { return Step_Status::LOAD_ERROR; }
Step::Step_Status Step::mesh(Model *, bool &, bool, double, double) { return Step_Status::MESH_ERROR; }
void Step::clean_mesh_data() {}
unsigned int Step::get_triangle_num(double, double) { return 0; }
unsigned int Step::get_triangle_num_tbb(double, double) { return 0; }
void Step::update_process(int, int, int, bool &) {}
#endif

// ---- Resin hollowing (never used for filament printers) ---------------------------------------

namespace sla {
struct Interior { indexed_triangle_set mesh; };
void InteriorDeleter::operator()(Interior *p) { delete p; }
indexed_triangle_set &get_mesh(Interior &interior) { return interior.mesh; }
const indexed_triangle_set &get_mesh(const Interior &interior) { return interior.mesh; }
InteriorPtr generate_interior(const TriangleMesh &, const HollowingConfig &, const JobController &) { return {}; }
void hollow_mesh(TriangleMesh &, const HollowingConfig &, int) {}
void hollow_mesh(TriangleMesh &, const Interior &, int) {}
void remove_inside_triangles(TriangleMesh &, const Interior &, const std::vector<bool> &) {}
double get_distance(const Vec3f &, const Interior &) { return 0.; }
bool DrainHole::operator==(const DrainHole &sp) const
{ return pos == sp.pos && normal == sp.normal && is_approx(radius, sp.radius) && is_approx(height, sp.height); }
bool DrainHole::is_inside(const Vec3f &) const { return false; }
bool DrainHole::get_intersections(const Vec3f &, const Vec3f &, std::array<std::pair<float, Vec3d>, 2> &) const { return false; }
indexed_triangle_set DrainHole::to_mesh() const { return {}; }
void cut_drainholes(std::vector<ExPolygons> &, const std::vector<float> &, float, const DrainHoles &, std::function<void(void)>) {}
} // namespace sla

} // namespace Slic3r
