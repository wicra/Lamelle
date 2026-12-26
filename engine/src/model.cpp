// The plate: loading, placing and editing models.
#include "util.hpp"

#include <chrono>
#include <fstream>

#include <boost/algorithm/string.hpp>
#include <boost/filesystem.hpp>

#include "libslic3r/ClipperUtils.hpp"
#include "libslic3r/Format/DRC.hpp"
#include "libslic3r/Format/STL.hpp"
#include "libslic3r/Format/bbs_3mf.hpp"
#include "libslic3r/GCode/WipeTower.hpp"
#include "libslic3r/Geometry/ConvexHull.hpp"
#include "libslic3r/ModelArrange.hpp"
#include "libslic3r/Slicing.hpp"

namespace fs = boost::filesystem;

namespace sc {
namespace {
constexpr size_t MAX_UNDO          = 30;
constexpr double LARGEST          = 10000.; // mm, that an action may lead to
// In the projects. The app was once called Strate: the name of a key must never change.
constexpr char   CALIBRATION_KEY[] = "StrateCalibration";

const char *instance_state(ModelInstanceEPrintVolumeState state)
{
    switch (state) {
    case ModelInstancePVS_Inside: return "inside";
    case ModelInstancePVS_Fully_Outside: return "outside";
    default: return "partly";
    }
}

// What the user asked for at some layers, see set_layer_code().
json layer_codes(const Model &model)
{
    json list = json::array();
    for (const CustomGCode::Item &item : model.get_curr_plate_custom_gcodes().gcodes)
        list.push_back({{"z", item.print_z}, {"filament", item.extruder}, {"text", item.extra},
                        {"type", item.type == CustomGCode::PausePrint ? "pause" : item.type == CustomGCode::ToolChange ? "filament" : "code"}});
    return list;
}

int extruder_of(const ModelObject &object)
{
    const auto *option = object.config.option("extruder");
    return option == nullptr ? 1 : std::max(1, option->getInt());
}
} // namespace

// ---- Lookups -----------------------------------------------------------------------------------

ModelObject *Engine::object_by_id(size_t id)
{
    for (ModelObject *object : m_model.objects)
        if (object->id().id == id) return object;
    throw UserError(tr("This object is no longer there."));
}

ModelInstance *Engine::instance_by_id(size_t id)
{
    for (ModelObject *object : m_model.objects)
        for (ModelInstance *instance : object->instances)
            if (instance->id().id == id) return instance;
    throw UserError(tr("This object is no longer there."));
}

ModelVolume *Engine::volume_by_id(size_t id)
{
    for (ModelObject *object : m_model.objects)
        for (ModelVolume *volume : object->volumes)
            if (volume->id().id == id) return volume;
    throw UserError(tr("This part is no longer there."));
}

// {"instances": [ids]}; every instance when absent.
std::vector<ModelInstance *> Engine::instances_of(const json &args)
{
    std::vector<ModelInstance *> list;
    if (args.contains("instances"))
        for (const json &id : args["instances"]) list.push_back(instance_by_id(id.get<size_t>()));
    else
        for (ModelObject *object : m_model.objects) list.insert(list.end(), object->instances.begin(), object->instances.end());
    return list;
}

std::vector<ModelObject *> Engine::objects_of(const json &args)
{
    std::vector<ModelObject *> list;
    if (args.contains("objects"))
        for (const json &id : args["objects"]) list.push_back(object_by_id(id.get<size_t>()));
    else
        for (ModelInstance *instance : instances_of(args))
            if (std::find(list.begin(), list.end(), instance->get_object()) == list.end()) list.push_back(instance->get_object());
    return list;
}

// ---- State -------------------------------------------------------------------------------------

void Engine::update_volume_states(bool everywhere)
{
    if (!m_volume.valid()) return;
    m_model.update_print_volume_state(m_volume);
    if (!everywhere) return;
    // Shared with what can be undone, but this only depends on the printer.
    for (Plate &plate : m_plates)
        if (plate.model) std::const_pointer_cast<Model>(plate.model)->update_print_volume_state(m_volume);
}

json Engine::object_config_state(ModelConfig &config)
{
    json values = json::object();
    for (const std::string &key : config.keys())
        if (const ConfigOption *option = config.option(key)) values[key] = option_value(*option);
    return values;
}

json Engine::scene()
{
    update_volume_states();
    place_tower_inside();
    json objects = json::array();
    for (ModelObject *object : m_model.objects) {
        json              volumes = json::array();
        const Transform3d there   = object->instances.front()->get_matrix();
        for (ModelVolume *volume : object->volumes) {
            const auto         &stats = volume->mesh().stats();
            const Transform3d   world = there * volume->get_matrix();
            const BoundingBoxf3 box   = volume->mesh().transformed_bounding_box(world);
            volumes.push_back({{"id", volume->id().id},
                               {"name", volume->name},
                               {"type", volume_type(volume->type())},
                               {"extruder", volume->extruder_id()},
                               {"min", to_json(box.min)}, // on the plate, in the first copy of the object
                               {"max", to_json(box.max)},
                               {"scale", to_json(own_scale(volume->get_matrix().linear()))},
                               {"square", square_to_plate(world.linear())},
                               {"round", round_on_plate(volume->mesh(), world.linear())},
                               {"triangles", volume->mesh().facets_count()},
                               {"emboss", volume->is_text() ? "text" : volume->is_svg() ? "drawing" : ""},
                               {"openEdges", stats.open_edges},
                               {"supportPainted", volume->is_fdm_support_painted()},
                               {"seamPainted", volume->is_seam_painted()},
                               {"colorPainted", volume->is_mm_painted()},
                               {"fuzzyPainted", volume->is_fuzzy_skin_painted()},
                               {"config", object_config_state(volume->config)}});
        }
        json instances = json::array();
        for (size_t i = 0; i < object->instances.size(); ++i) {
            const ModelInstance *instance = object->instances[i];
            const BoundingBoxf3  box      = object->instance_bounding_box(i);
            const Vec3d          rotation = instance->get_rotation();
            instances.push_back({{"id", instance->id().id},
                                 {"offset", to_json(instance->get_offset())},
                                 {"rotation", {degrees(rotation.x()), degrees(rotation.y()), degrees(rotation.z())}},
                                 {"scale", to_json(own_scale(instance->get_matrix().linear()))},
                                 {"min", to_json(box.min)},
                                 {"max", to_json(box.max)},
                                 {"square", square_to_plate(instance->get_matrix().linear())},
                                 {"round", object->volumes.size() == 1 && round_on_plate(object->volumes.front()->mesh(), instance->get_matrix().linear() * object->volumes.front()->get_matrix().linear())},
                                 {"printable", instance->printable},
                                 {"state", instance_state(instance->print_volume_state)}});
        }
        json ranges = json::array();
        for (auto &[range, config] : object->layer_config_ranges) ranges.push_back({{"from", range.first}, {"to", range.second}, {"config", object_config_state(config)}});
        objects.push_back({{"id", object->id().id},
                           {"name", object->name},
                           {"extruder", extruder_of(*object)},
                           {"variableLayers", !object->layer_height_profile.empty()},
                           {"ranges", ranges},
                           {"ears", object->brim_points.size()},
                           {"unit", file_unit(*object)},
                           {"volumes", volumes},
                           {"instances", instances},
                           {"config", object_config_state(object->config)}});
    }
    const Tower tower = prime_tower();
    json        tower_state;
    if (tower.visible)
        tower_state = {{"x", tower.x}, {"y", tower.y}, {"width", tower.width}, {"depth", tower.depth}, {"rotation", tower.rotation}};
    std::set<int> in_use; // on any plate, printed or not
    for (size_t i = 0; i < m_plates.size(); ++i) {
        const std::vector<int> printed = used_filaments(model_of(i), false);
        in_use.insert(printed.begin(), printed.end());
        for (const ModelObject *object : model_of(i).objects)
            for (const ModelVolume *volume : object->volumes) in_use.insert(std::max(1, volume->extruder_id()));
    }
    return {{"objects", objects},
            {"plate", m_plate},
            {"plates", plates_state()},
            {"tower", tower_state},
            {"calibration", calibration() == nullptr ? json(nullptr) : *calibration()},
            {"layerCodes", layer_codes(m_model)},
            {"usedFilaments", used_filaments(m_model, false)},
            {"filamentsInUse", in_use},
            {"undo", m_undo.empty() ? json(nullptr) : json(m_undo.back().name)},
            {"redo", m_redo.empty() ? json(nullptr) : json(m_redo.back().name)}};
}

std::vector<ColorRGBA> Engine::palette() const
{
    std::vector<ColorRGBA> colors;
    for (const std::string &text : m_presets->project_config.option<ConfigOptionStrings>("filament_colour")->values) {
        ColorRGBA color;
        decode_color(text, color);
        colors.push_back(color);
    }
    return colors;
}

std::vector<SceneVolume> Engine::scene_volumes(const Model &model) const
{
    std::vector<SceneVolume> volumes;
    for (const ModelObject *object : model.objects)
        for (const ModelInstance *instance : object->instances)
            for (const ModelVolume *volume : object->volumes) {
                SceneVolume item;
                item.object_id   = object->id().id;
                item.instance_id = instance->id().id;
                item.volume_id   = volume->id().id;
                item.mesh        = volume->mesh_ptr();
                item.world       = instance->get_matrix() * volume->get_matrix();
                item.type        = volume->type();
                item.extruder    = std::max(1, volume->extruder_id());
                item.printable   = instance->printable;
                item.outside     = instance->print_volume_state != ModelInstancePVS_Inside;
                item.pivot       = instance->get_offset();
                item.drops       = instance->auto_drop;
                item.hull        = volume->get_convex_hull_shared_ptr();
                if (volume->emboss_shape) {
                    item.stamp  = instance->get_matrix() * place_of(*volume);
                    item.inlaid = volume->is_modifier() && item.extruder != extruder_of(*object);
                }
                if (volume->is_model_part()) {
                    item.paint[0] = {volume->supported_facets.timestamp(), &volume->supported_facets, volume};
                    item.paint[1] = {volume->seam_facets.timestamp(), &volume->seam_facets, volume};
                    item.paint[2] = {volume->mmu_segmentation_facets.timestamp(), &volume->mmu_segmentation_facets, volume};
                    item.paint[3] = {volume->fuzzy_skin_facets.timestamp(), &volume->fuzzy_skin_facets, volume};
                }
                volumes.push_back(std::move(item));
            }
    return volumes;
}

View::Shot Engine::plate_shot() { return m_assembly ? view.prepare(scene_volumes(m_model), palette()) : view.capture(); }

void Engine::sync_view()
{
    if (m_assembly) {
        view.set_scene(assembly_volumes(), palette());
        view.set_wipe_tower(false, Vec3d::Ones(), Transform3d::Identity());
        return;
    }
    view.set_scene(scene_volumes(m_model), palette());

    place_tower_inside();
    const Tower tower = prime_tower();
    view.set_wipe_tower(tower.visible, Vec3d(tower.width, tower.depth, std::max(0.2, tower.height)),
                        Geometry::translation_transform(Vec3d(tower.x, tower.y, 0.)) * Geometry::rotation_transform(radians(tower.rotation) * Vec3d::UnitZ()));
    draw_overlay();
}

void Engine::draw_overlay()
{
    if (!m_overlay) return;
    try {
        m_overlay();
    } catch (const std::exception &) { // what it was about is gone
        set_overlay(nullptr);
    }
}

void Engine::set_overlay(std::function<void()> draw)
{
    m_overlay = std::move(draw);
    if (m_overlay) {
        try {
            m_overlay();
            return;
        } catch (...) {
            set_overlay(nullptr);
            throw;
        }
    }
    view.set_marks({});
    view.set_cut_plane(false, Transform3d::Identity(), 1.);
}

void Engine::remember(Snapshot before)
{
    m_undo.push_back(std::move(before));
    if (m_undo.size() > MAX_UNDO) m_undo.erase(m_undo.begin());
    m_redo.clear();
}

Snapshot Engine::snapshot(const std::string &name, unsigned also) const
{
    Snapshot now{name, m_model, m_plates, m_plate, std::nullopt, std::nullopt};
    if ((also & ALSO_PRINT) != 0) now.settings = print_settings();
    if ((also & ALSO_FILAMENTS) != 0) now.filaments = filament_slots();
    return now;
}

void Engine::restore(const Snapshot &snapshot)
{
    m_model  = snapshot.model;
    m_plates = snapshot.plates;
    m_plate  = snapshot.plate;
    if (snapshot.filaments) set_filament_slots(*snapshot.filaments);
    if (snapshot.settings) set_print_settings(*snapshot.settings);
    limit_filaments();
}

json Engine::step(std::vector<Snapshot> &from, std::vector<Snapshot> &to)
{
    unsigned also = ALSO_NOTHING;
    if (!from.empty()) {
        const Snapshot next = std::move(from.back());
        from.pop_back();
        also = (next.settings ? ALSO_PRINT : 0u) | (next.filaments ? ALSO_FILAMENTS : 0u);
        // The way back also shows where it happened.
        const bool known = std::any_of(next.plates.begin(), next.plates.end(), [this](const Plate &plate) { return plate.id == shown().id; });
        for (size_t i = 0; known && i < m_plates.size(); ++i)
            if (m_plates[i].id == next.plates[next.plate].id) show_plate(i);
        to.push_back(snapshot(next.name, also));
        restore(next);
        forget_results();
        sync_view();
    }
    json result = scene();
    if (also != ALSO_NOTHING) result["presets"] = true;
    return result;
}

// ---- Loading and placing -----------------------------------------------------------------------

namespace {
// What two convex shapes cover when one slides over the other. Both go around counter-clockwise.
Polygon minkowski(const Polygon &a, const Polygon &b)
{
    auto lowest = [](const Points &p) {
        return size_t(std::min_element(p.begin(), p.end(), [](const Point &l, const Point &r) { return l.y() < r.y() || (l.y() == r.y() && l.x() < r.x()); }) - p.begin());
    };
    const Points &p = a.points, &q = b.points;
    const size_t  start = lowest(p), other = lowest(q);
    Polygon       sum;
    for (size_t i = 0, j = 0; i < p.size() || j < q.size();) {
        const Point &from = p[(start + i) % p.size()], &there = q[(other + j) % q.size()];
        sum.points.push_back(from + there);
        const Vec2d along = (p[(start + i + 1) % p.size()] - from).cast<double>(), beside = (q[(other + j + 1) % q.size()] - there).cast<double>();
        const double turn = i == p.size() ? -1. : j == q.size() ? 1. : cross2(along, beside);
        if (turn >= 0.) ++i;
        if (turn <= 0.) ++j;
    }
    return sum;
}

// How far to move a convex shape to the free place nearest to a target. Nothing when there is no room.
std::optional<Point> way_to_room(const Polygon &shape, const Polygon &bed, const Polygons &taken, const Point &target, double gap)
{
    // The shape stays on the bed: only its extreme points in the direction of each side matter.
    Polygons allowed = {bed};
    allowed.front().translate(-shape.points.front());
    for (const Line &side : bed.lines()) {
        const Vec2d out(double(side.b.y() - side.a.y()), double(side.a.x() - side.b.x()));
        const Point &far = *std::max_element(shape.points.begin(), shape.points.end(), [&](const Point &l, const Point &r) { return out.dot(l.cast<double>()) < out.dot(r.cast<double>()); });
        Polygon      moved(bed);
        moved.translate(-far);
        allowed = intersection(allowed, Polygons{moved});
    }
    Polygon mirrored(shape);
    for (Point &p : mirrored.points) p = -p;
    Polygons blocked;
    for (const Polygon &other : taken) blocked.push_back(minkowski(other, mirrored));
    const ExPolygons free = diff_ex(allowed, offset(union_(blocked), scaled<float>(gap), jtRound));
    const Point      wish = target - get_extents(shape).center();
    if (std::any_of(free.begin(), free.end(), [&](const ExPolygon &room) { return room.contains(wish); })) return wish;

    std::optional<Point> best;
    double               distance = 0.;
    for (const ExPolygon &room : free)
        for (const Line &side : to_lines(room)) {
            const Point  point = wish.projection_onto(side);
            const double away  = (point - wish).cast<double>().norm();
            // As far on every side: on the right, then behind.
            const bool same = best && std::abs(away - distance) < scaled<double>(0.01);
            if (!best || (same ? std::make_pair(point.x(), point.y()) > std::make_pair(best->x(), best->y()) : away < distance)) {
                best     = point;
                distance = away;
            }
        }
    return best;
}
} // namespace

// What the printer keeps for itself on the plate: a part of the bed, the prime tower.
arrangement::ArrangePolygons Engine::reserved(const DynamicPrintConfig &config)
{
    arrangement::ArrangePolygons zones;
    if (const auto &area = config.option<ConfigOptionPoints>("bed_exclude_area")->values; area.size() >= 4) {
        arrangement::ArrangePolygon zone;
        for (const Vec2d &p : area) zone.poly.contour.points.push_back(scaled(p));
        zone.bed_idx        = 0;
        zone.is_virt_object = true;
        if (std::abs(zone.poly.contour.area()) > 0) zones.push_back(std::move(zone));
    }
    if (const Tower tower = prime_tower(); tower.visible) {
        arrangement::ArrangePolygon zone;
        zone.poly.contour.points = {Point(0, 0), scaled(Vec2d(tower.width, 0.)), scaled(Vec2d(tower.width, tower.depth)), scaled(Vec2d(0., tower.depth))};
        zone.poly                = offset_ex(zone.poly, scaled(tower.brim)).front();
        zone.translation         = scaled(Vec2d(tower.x, tower.y));
        zone.rotation            = radians(tower.rotation);
        zone.bed_idx             = 0;
        zone.is_wipe_tower       = true;
        zone.name                = "WipeTower";
        zones.push_back(std::move(zone));
    }
    return zones;
}

// No room left for these: beside the plate, where they will not be printed.
void Engine::put_aside(const std::vector<ModelInstance *> &instances)
{
    const double edge  = m_volume.bounding_volume().max.x();
    double       aside = edge + 20.;
    for (ModelInstance *instance : instances_of(json::object()))
        if (std::find(instances.begin(), instances.end(), instance) == instances.end())
            if (const BoundingBoxf3 box = instance->get_object()->instance_bounding_box(*instance); box.min.x() > edge) aside = std::max(aside, box.max.x() + 5.);
    for (ModelInstance *instance : instances) {
        const BoundingBoxf3 box    = instance->get_object()->instance_bounding_box(*instance);
        Vec3d               offset = instance->get_offset();
        offset.x() += aside - box.min.x();
        aside += box.size().x() + 5.;
        instance->set_offset(offset);
        instance->get_object()->invalidate_bounding_box();
    }
    if (!instances.empty()) m_note = tr("Arranging is done but there are unpacked items. Reduce spacing and try again.");
}

std::vector<ModelInstance *> Engine::place(const std::vector<ModelInstance *> &moving)
{
    place_tower_inside();
    const DynamicPrintConfig config = full_config();
    auto                     shape  = [&](ModelInstance *instance) {
        Polygon outline = Geometry::convex_hull(get_instance_arrange_poly(instance, config).transformed_poly().contour.points);
        if (outline.points.size() < 3) { // too thin or too small to have one
            const Vec3d center = instance->get_object()->instance_bounding_box(*instance).center();
            const Point at     = scaled(Vec2d(center.x(), center.y())), corner(scaled(0.05), scaled(0.05));
            return BoundingBox(at - corner, at + corner).polygon();
        }
        outline.douglas_peucker(scaled<double>(0.02));
        return outline;
    };
    Polygons kept; // by the printer
    for (const auto &zone : reserved(config)) kept.push_back(Geometry::convex_hull(zone.transformed_poly().contour.points));
    Polygons taken = kept;
    for (ModelInstance *instance : instances_of(json::object()))
        if (std::find(moving.begin(), moving.end(), instance) == moving.end()) taken.push_back(shape(instance));
    Polygon bed;
    for (const Vec2d &p : m_volume.printable_area()) bed.points.push_back(scaled(p));
    bed.make_counter_clockwise();
    const bool                   one_by_one = config.opt_enum<PrintSequence>("print_sequence") == PrintSequence::ByObject;
    const double                 wide       = one_by_one ? config.opt_float("extruder_clearance_radius") + 1. : 5.;
    const Point                  center     = scaled(m_volume.bed_center());
    std::vector<ModelInstance *> left, aside;
    for (ModelInstance *instance : moving) {
        const Polygon outline = shape(instance);
        auto          way     = way_to_room(outline, bed, taken, center, wide);
        if (!way && !one_by_one) way = way_to_room(outline, bed, taken, center, 1.);
        if (!way) {
            (way_to_room(outline, bed, kept, center, 0.) ? left : aside).push_back(instance);
            continue;
        }
        const Vec2d by = unscale(*way);
        instance->set_offset(instance->get_offset() + Vec3d(by.x(), by.y(), 0.));
        instance->get_object()->invalidate_bounding_box();
        taken.push_back(shape(instance));
    }
    put_aside(aside);
    return left;
}

void Engine::make_room(const std::vector<ModelInstance *> &moving)
{
    const size_t                       here = shown().id;
    const std::vector<ModelInstance *> left = place(moving);
    if (left.empty()) return;
    spill(left, {}, false, 0.);
    m_note = left.size() < moving.size() ? "spilled" : "next-plate";
    if (left.size() < moving.size()) show_plate(plate_index(here));
}

// Is it where something else is?
bool Engine::crowded(const ModelInstance &instance)
{
    const BoundingBoxf3 box = instance.get_object()->instance_bounding_box(instance);
    for (const ModelInstance *other : instances_of(json::object()))
        if (other != &instance && box.intersects(other->get_object()->instance_bounding_box(*other))) return true;
    return false;
}

// Those that have no place yet: centre when the plate is empty, otherwise next to the others.
void Engine::place_new(const std::vector<ModelObject *> &added)
{
    const Vec2d                  center = m_volume.bed_center();
    std::vector<ModelInstance *> moving;
    for (ModelObject *object : added) {
        if (!object->instances.empty()) continue;
        object->center_around_origin();
        ModelInstance *instance = object->add_instance();
        instance->set_offset(Vec3d(center.x(), center.y(), -object->origin_translation.z()));
        to_bed(*object);
        moving.push_back(instance);
    }
    follow_plate(added);
    if (!moving.empty() && m_model.objects.size() > 1) make_room(moving);
}

// The usual reader tells binary STL files from text ones by looking for bytes above 127 near the start: small models
// with round coordinates have none. The size of the file leaves no doubt.
static bool read_small_binary_stl(const std::string &path, Model &model)
{
    std::ifstream file(path, std::ios::binary);
    std::vector<char>       data((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
    uint32_t                count = 0;
    if (data.size() < 84) return false;
    std::memcpy(&count, data.data() + 80, 4);
    if (count == 0 || data.size() != 84 + size_t(count) * 50) return false;
    indexed_triangle_set mesh;
    for (uint32_t i = 0; i < count; ++i) {
        float corners[9];
        std::memcpy(corners, data.data() + 84 + size_t(i) * 50 + 12, sizeof(corners));
        const int first = int(mesh.vertices.size());
        for (int c = 0; c < 3; ++c) mesh.vertices.emplace_back(corners[3 * c], corners[3 * c + 1], corners[3 * c + 2]);
        mesh.indices.emplace_back(first, first + 1, first + 2);
    }
    its_merge_vertices(mesh);
    its_remove_degenerate_faces(mesh);
    if (mesh.indices.empty()) return false;
    model.add_object("", path.c_str(), TriangleMesh(std::move(mesh)));
    return true;
}

// Before the layer at height z: {z, type: "pause" | "filament" | "code", filament: from 1, text}, or type null for nothing.
// As IMSlider::add_code_as_tick() of the desktop.
void Engine::set_layer_code(const json &args)
{
    const double       z    = args.at("z");
    CustomGCode::Info &info = m_model.plates_custom_gcodes[m_model.curr_plate_index];
    info.gcodes.erase(std::remove_if(info.gcodes.begin(), info.gcodes.end(), [z](const auto &item) { return std::abs(item.print_z - z) < 0.01; }), info.gcodes.end());
    if (args.contains("type") && !args["type"].is_null()) {
        const std::string type = args["type"];
        const int         slot = args.value("filament", 1), count = int(m_presets->filament_presets.size());
        CustomGCode::Item item{z, CustomGCode::PausePrint, 1, "", args.value("text", std::string())};
        if (type == "filament") {
            if (slot < 1 || slot > count) throw UserError(tr("Invalid value"));
            item.type     = CustomGCode::ToolChange;
            item.extruder = slot;
            item.color    = m_presets->project_config.option<ConfigOptionStrings>("filament_colour")->values.at(size_t(slot - 1));
        } else if (type == "code")
            item.type = CustomGCode::Custom;
        else if (type != "pause")
            throw std::invalid_argument("Unknown layer code: " + type);
        info.gcodes.push_back(std::move(item));
        std::sort(info.gcodes.begin(), info.gcodes.end());
        info.mode = count == 1 ? CustomGCode::SingleExtruder : CustomGCode::MultiAsSingle;
    }
    if (info.gcodes.empty()) m_model.plates_custom_gcodes.clear();
}

static UserError unreadable(const std::exception &e)
{
    const std::string text = tr("Loading of a model file failed.");
    return UserError(text == e.what() ? text : text + "\n" + e.what());
}

// The shapes of a file, without the settings that a project also has. notes: what was done to them.
Model Engine::read_shapes(const std::string &path, json &notes)
{
    Model loaded;
    if (boost::iends_with(path, ".mesh")) { // see scripts/pack-calibration.py
        loaded.add_object()->add_volume(TriangleMesh(read_mesh(path)));
        return loaded;
    }
    try {
        if (boost::iends_with(path, ".step") || boost::iends_with(path, ".stp")) {
            Work       work(*this);
            using Clock = std::chrono::steady_clock;
            const Clock::time_point start = Clock::now();
            Clock::time_point       since = start;
            double                  told = 0., shown = 0.;
            const auto follow = [&](int stage, int current, int total, bool &stop) {
                const double done = stage == LOAD_STEP_STAGE_READ_FILE ? 90. * current / total : stage == LOAD_STEP_STAGE_GET_SOLID ? 90. + 8. * current / total : 98.;
                const auto   now  = Clock::now();
                if (done > told) {
                    told  = done;
                    since = now;
                }
                // The surfaces are mended without a word, for about as long as all that came before: it still has to be seen to work.
                const double silent = std::chrono::duration<double>(now - since).count(), before = std::chrono::duration<double>(since - start).count();
                shown = std::max(shown, told + std::max(0., 55. - told) * (1. - std::exp(-silent / std::max(1., 1.5 * before))));
                work.percent(shown);
                stop = m_stop;
            };
            // Turned into triangles as finely as the desktop does by default.
            loaded = Model::read_from_step(path, LoadStrategy::LoadModel, follow, nullptr, nullptr, 0.003, 0.5, false);
            if (m_stop) throw CanceledException();
        }        else
            loaded = Model::read_from_file(path, nullptr, nullptr, LoadStrategy::LoadModel);
    } catch (const CanceledException &) {
        throw;
    } catch (const std::exception &e) {
        if (!boost::iends_with(path, ".stl") || !read_small_binary_stl(path, loaded)) throw unreadable(e);
    }
    if (boost::iends_with(path, ".3mf")) return loaded;
    // The others do not say their unit.
    if (loaded.looks_like_saved_in_meters()) {
        loaded.convert_from_meters(true);
        notes.push_back(tr("The model looked like it was in meters, it was converted."));
    } else if (loaded.looks_like_imperial_units()) {
        loaded.convert_from_imperial_units(true);
        notes.push_back(tr("The model looked like it was in inches, it was converted."));
    }
    return loaded;
}

// {path} or {ready: one of the models that come with the app}
json Engine::add_file(const json &args)
{
    std::string path = args.value("path", std::string()), given_name = args.value("name", std::string());
    if (args.contains("ready")) {
        const std::string which = args["ready"];
        if (which.empty() || which.find_first_not_of("abcdefghijklmnopqrstuvwxyz-") != std::string::npos) throw std::invalid_argument("Unknown model: " + which);
        path = m_resources + "/models/" + which + ".mesh";
        if (!fs::exists(path)) path = m_resources + "/models/" + which + ".3mf";
    }
    const int                 wanted = args.value("plate", -1);
    json                      notes  = json::array();
    DynamicPrintConfig        config;
    ConfigSubstitutionContext substitutions(ForwardCompatibilitySubstitutionRule::EnableSilent);
    PlateDataPtrs             plates;
    std::vector<Preset *>     project_presets;
    bool                      is_project = false;
    Semver                    version;
    const bool                is_3mf = boost::iends_with(path, ".3mf");
    Model                     loaded;
    if (is_3mf) {
        try {
            loaded = Model::read_from_file(path, &config, &substitutions, LoadStrategy::LoadModel | LoadStrategy::LoadConfig, &plates, &project_presets, &is_project, &version);
        } catch (const std::exception &e) {
            throw unreadable(e);
        }
    } else
        loaded = read_shapes(path, notes);
    if (loaded.objects.empty()) throw UserError(tr("The supplied file couldn't be read because it's empty"));

    // A file written by a slicer also carries its settings. Only usable if we know the printer.
    bool settings_loaded = false;
    if (is_3mf && args.value("settings", true) && !config.empty() && config.has("printer_model")) {
        const std::string printer = config.opt_string("printer_model");
        const std::string variant = config.has("printer_variant") ? config.opt_string("printer_variant") : std::string("0.4");
        if (m_presets->printers.find_system_preset_by_model_and_variant(printer, variant) != nullptr) {
            Preset::normalize(config);
            m_presets->load_project_embedded_presets(project_presets, ForwardCompatibilitySubstitutionRule::EnableSilent);
            m_presets->load_config_model(fs::path(path).filename().string(), config, version);
            after_printer_change();
            settings_loaded = true;
        } else
            notes.push_back(tr("The 3mf file's printer is not available here, only the models were loaded.") + " (" + printer + ")");
    }
    for (Preset *preset : project_presets) delete preset;

    simplify_ranges(loaded, settings_loaded || !config.has("layer_height") ? m_presets->prints.get_edited_preset().config : config);

    // What goes on each plate, with what the file says of it.
    struct Part
    {
        Model model;
        int   index; // in the file
        Plate plate;
    };
    const auto        *area     = is_3mf ? config.option<ConfigOptionPoints>("printable_area") : nullptr;
    const bool         same_bed = area != nullptr && area->values == m_volume.printable_area(), several = plates.size() > 1;
    std::vector<Model> models;
    if (several) models = split_plates(loaded, plates, config);
    std::vector<Part>  parts;
    for (int i = 0; i < std::max(1, int(plates.size())); ++i) {
        if (several && wanted >= 0 && i != wanted) continue;
        Part part{several ? models[size_t(i)] : loaded, i, {}};
        if (part.model.objects.empty() && (wanted >= 0 || !empty_project())) continue; // nothing to bring to another project
        if (i < int(plates.size())) {
            part.plate.name   = plates[size_t(i)]->plate_name;
            part.plate.locked = plates[size_t(i)]->locked;
            part.plate.config = plate_settings(*plates[size_t(i)]);
        }
        const auto *x = config.option<ConfigOptionFloats>("wipe_tower_x"), *y = config.option<ConfigOptionFloats>("wipe_tower_y");
        if (!same_bed) part.plate.config.erase("curr_bed_type");
        else if (x != nullptr && y != nullptr && !x->values.empty() && !y->values.empty()) part.plate.tower = {x->get_at(size_t(i)), y->get_at(size_t(i))};
        parts.push_back(std::move(part));
    }
    release_PlateData_list(plates);
    if (parts.empty()) throw UserError(tr("The supplied file couldn't be read because it's empty"));

    // Made for a bed of another size: what was in the middle stays in the middle.
    const Vec2d       shift = area == nullptr || area->values.empty() || same_bed ? Vec2d(0., 0.) : Vec2d(m_volume.bed_center() - BoundingBoxf(area->values).center());
    const std::string name  = given_name.empty() ? fs::path(path).filename().string() : given_name;
    const Vec3d       bed   = m_volume.bounding_volume().size();
    json              ids   = json::array();
    bool              large = false;
    auto              add   = [&](const ModelObject &source) {
        ModelObject *object = m_model.add_object(source);
        object->sort_volumes(true);
        if (!is_3mf || object->name.empty()) object->name = fs::path(name).stem().string() + (loaded.objects.size() > 1 ? " " + std::to_string(ids.size() + 1) : "");
        if (!is_3mf)
            for (ModelVolume *volume : object->volumes)
                if (object->volumes.size() == 1) volume->name = object->name;
        for (ModelInstance *instance : object->instances) instance->set_offset(instance->get_offset() + Vec3d(shift.x(), shift.y(), 0.));
        object->invalidate_bounding_box();
        ids.push_back(object->id().id);
        return object;
    };
    auto copies_of = [](const std::vector<ModelObject *> &objects) {
        std::vector<ModelInstance *> instances;
        for (ModelObject *object : objects) instances.insert(instances.end(), object->instances.begin(), object->instances.end());
        return instances;
    };

    m_note.clear();
    size_t first = 0; // the plate where the user will look
    for (Part &part : parts) {
        if (parts.size() > 1) { // each on its own, after the others
            if (first != 0 || !blank(m_plates.size() - 1)) add_plate(m_plates.size());
            show_plate(m_plates.size() - 1);
        } else
            leave_file();
        touch(shown());
        const bool alone = m_model.objects.empty();
        if (alone && is_3mf) {
            Plate &plate = shown();
            plate.tower  = part.plate.tower;
            plate.locked |= part.plate.locked;
            if (plate.name.empty()) plate.name = part.plate.name;
            if (plate.config.empty()) plate.config = part.plate.config;
            m_model.plates_custom_gcodes.clear();
            if (const auto codes = loaded.plates_custom_gcodes.find(part.index); codes != loaded.plates_custom_gcodes.end() && !codes->second.gcodes.empty())
                m_model.plates_custom_gcodes[m_model.curr_plate_index] = codes->second;
        }

        std::vector<ModelObject *> added, lost;
        for (const ModelObject *source : part.model.objects) added.push_back(add(*source));
        // The desktop asks: the raised letters of this one need all the walls, up to the top.
        if (args.value("ready", std::string()) == "strings")
            for (ModelObject *object : added) object->config.set_key_value("min_width_top_surface", new ConfigOptionFloatOrPercent(0., false));
        if (several && wanted < 0 && first == 0)
            for (const ModelObject *source : models.back().objects) lost.push_back(add(*source));
        for (const ModelObject *object : added) {
            const Vec3d size = object->instances.empty() ? object->raw_mesh_bounding_box().size() : object->instance_bounding_box(0).size();
            large |= size.x() > bed.x() || size.y() > bed.y() || size.z() > bed.z();
        }
        if (alone && loaded.model_info)
            if (const auto item = loaded.model_info->metadata_items.find(CALIBRATION_KEY); item != loaded.model_info->metadata_items.end()) adopt_calibration(item->second, part.index, added);
        place_new(added);
        if (first == 0) first = shown().id;

        // Positions from the plate of another printer may fall outside ours, and those of a second file on what is already there.
        if (!is_3mf || args.value("restore", false)) continue;
        update_volume_states();
        const std::vector<ModelInstance *> moving  = copies_of(added);
        bool                               crowded = false;
        for (const ModelInstance *instance : moving) {
            crowded |= !same_bed && instance->print_volume_state != ModelInstancePVS_Inside;
            const BoundingBoxf3 box = instance->get_object()->instance_bounding_box(*instance);
            for (const ModelObject *other : m_model.objects)
                if (!alone && std::find(added.begin(), added.end(), other) == added.end())
                    for (const ModelInstance *there : other->instances) crowded |= box.intersects(other->instance_bounding_box(*there));
        }
        if (crowded && alone) arrange_on({}, false, 5.);
        else if (crowded) make_room(moving);
        put_aside(copies_of(lost));
    }
    limit_filaments();
    show_plate(plate_index(first));
    if (const size_t before = args.value("show", m_plate); before < m_plates.size()) show_plate(before);
    update_volume_states(true);
    if (large) notes.push_back("too-large");
    if (!m_note.empty()) notes.push_back(m_note);
    return {{"objects", ids}, {"notes", notes}, {"settings", settings_loaded}};
}

std::vector<ModelInstance *> Engine::arrange(bool rotate, double distance, const ModelObject *only)
{
    place_tower_inside();
    const DynamicPrintConfig config = full_config();
    std::vector<ModelInstance *> targets;
    arrangement::ArrangePolygons items, still;
    for (ModelInstance *instance : instances_of(json::object())) {
        if (only != nullptr && instance->get_object() != only) {
            still.push_back(get_instance_arrange_poly(instance, config));
            still.back().bed_idx = 0;
            continue;
        }
        if (!instance->printable) continue;
        auto item   = get_instance_arrange_poly(instance, config);
        if (rotate) item.allowed_rotations = {0., PI / 4, PI / 2, 3 * PI / 4};
        targets.push_back(instance);
        items.push_back(std::move(item));
    }
    if (items.empty()) return {};

    arrangement::ArrangeParams params;
    params.allow_rotations         = rotate;
    params.min_obj_distance        = scaled(distance);
    params.printable_height        = float(config.opt_float("printable_height"));
    params.is_seq_print            = config.opt_enum<PrintSequence>("print_sequence") == PrintSequence::ByObject;
    params.clearance_height_to_rod = float(config.opt_float("extruder_clearance_height_to_rod"));
    params.clearance_height_to_lid = float(config.opt_float("extruder_clearance_height_to_lid"));
    params.clearance_radius        = float(config.opt_float("extruder_clearance_radius"));
    params.nozzle_height           = float(config.opt_float("nozzle_height"));
    params.align_center            = config.option<ConfigOptionPoint>("best_object_pos")->value;
    if (params.is_seq_print) params.bed_shrink_x = params.bed_shrink_y = BED_SHRINK_SEQ_PRINT;
    params.progressind = [](unsigned, std::string) {};

    arrangement::update_arrange_params(params, &config, items);
    arrangement::update_selected_items_inflation(items, &config, params);
    arrangement::update_selected_items_axis_align(items, &config, params);

    arrangement::update_unselected_items_inflation(still, &config, params);
    if (!still.empty()) params.do_final_align = false; // it looks at the outline of the whole, with those that do not move

    arrangement::ArrangePolygons kept = reserved(config);
    kept.insert(kept.end(), still.begin(), still.end());
    arrangement::arrange(items, kept, arrangement::get_shrink_bedpts(&config, params), params);

    std::vector<ModelInstance *> next, aside;
    for (size_t i = 0; i < items.size(); ++i) { // not their ids: the arrangement writes its own order over them
        const auto    &item     = items[i];
        ModelInstance *instance = targets[i];
        if (item.bed_idx == 0) instance->apply_arrange_result(item.translation.cast<double>(), item.rotation);
        else (item.bed_idx > 0 ? next : aside).push_back(instance);
        instance->get_object()->invalidate_bounding_box();
    }
    if (next.size() + aside.size() == items.size()) { // another plate would not do better
        aside.insert(aside.end(), next.begin(), next.end());
        next.clear();
    }
    put_aside(aside);
    return next;
}

ModelConfig &Engine::config_target(const json &args)
{
    if (args.contains("volume")) return volume_by_id(args["volume"].get<size_t>())->config;
    if (args.contains("range")) return range_config(args);
    return object_by_id(args.at("object").get<size_t>())->config;
}

// A setting of one object or part. Null: back to the one of the plate.
void Engine::set_own_option(ModelConfig &target, const std::string &key, const json &value)
{
    if (value.is_null()) {
        target.erase(key);
        return;
    }
    DynamicPrintConfig config = target.get();
    if (!config.has(key)) {
        const ConfigOption *global = m_presets->prints.get_edited_preset().config.option(key);
        if (global == nullptr) throw std::invalid_argument("Unknown option: " + key);
        config.set_key_value(key, global->clone());
    }
    assign_option(config, key, value);
    check_filament(key, config);
    if (key == "layer_height") { // what the nozzle can do, as the desktop checks it for a height range
        const DynamicPrintConfig &printer = m_presets->printers.get_edited_preset().config;
        const double              low = printer.opt_float("min_layer_height", 0u), most = printer.opt_float("max_layer_height", 0u), nozzle = printer.opt_float("nozzle_diameter", 0u);
        const double              high = most < EPSILON ? 0.75 * nozzle : most, chosen = config.opt_float(key);
        if (chosen < low - EPSILON || chosen > high + EPSILON) {
            char limits[64];
            std::snprintf(limits, sizeof(limits), " (%g - %g mm)", low, high);
            throw UserError(tr("Value is out of range.") + limits);
        }
    }
    target.assign_config(std::move(config));
}

// All the plates side by side, as the desktop has them. Those with a G-code are not in a project: it is a file of its own.
// All that a project file holds, on its own: it can be written while the plates change.
struct Engine::Project
{
    Model                      all;
    DynamicPrintConfig         config;
    std::vector<PlateData>     plates;
    std::vector<ThumbnailData> pictures;
    std::vector<Preset>        presets;

    bool write(const std::string &path)
    {
        StoreParams params;
        params.path   = path.c_str();
        params.model  = &all;
        params.config = &config;
        for (PlateData &plate : plates) params.plate_data_list.push_back(&plate);
        for (Preset &preset : presets) params.project_presets.push_back(&preset);
        for (ThumbnailData &picture : pictures) params.thumbnail_data.push_back(&picture);
        params.strategy = SaveStrategy::Zip64 | SaveStrategy::Silence | SaveStrategy::SplitModel | SaveStrategy::ShareMesh | SaveStrategy::SkipAuxiliary;
        return store_bbs_3mf(params);
    }
};

// Nothing when no plate can be in a project.
std::shared_ptr<Engine::Project> Engine::project()
{
    std::vector<size_t> kept;
    for (size_t i = 0; i < m_plates.size(); ++i)
        if (!m_plates[i].file) kept.push_back(i);
    if (kept.empty()) return nullptr;
    update_volume_states();
    place_tower_inside();
    auto                    result = std::make_shared<Project>();
    Model                  &all    = result->all;
    DynamicPrintConfig     &config = result->config;
    std::vector<PlateData> &plates = result->plates;
    config                         = m_presets->full_config_secure();
    plates.resize(kept.size());
    const PlateGrid grid(BoundingBoxf(m_volume.printable_area()), int(kept.size()));
    auto            tower_x = new ConfigOptionFloats(), tower_y = new ConfigOptionFloats();
    json            beside = json::array(), tests = json::array();
    for (size_t p = 0; p < kept.size(); ++p) {
        const Plate &plate = m_plates[kept[p]];
        const Model &model = model_of(kept[p]);
        plates[p].plate_index = int(p);
        plates[p].plate_name  = plate.name;
        plates[p].locked      = plate.locked;
        plates[p].config.apply(plate.config);
        tower_x->values.push_back(plate.tower.x());
        tower_y->values.push_back(plate.tower.y());
        for (const ModelObject *source : model.objects) {
            ModelObject *object = all.add_object(*source);
            const int    o      = int(all.objects.size()) - 1;
            for (int i = 0; i < int(object->instances.size()); ++i) {
                ModelInstance *instance = object->instances[size_t(i)];
                plates[p].objects_and_instances.emplace_back(o, i);
                Vec3d to = grid.origin(int(p));
                if (kept.size() > 1 && instance->print_volume_state != ModelInstancePVS_Inside) {
                    const Vec3d center = source->instance_bounding_box(size_t(i)).center();
                    to                 = grid.origin(int(p), center);
                    if (grid.plate_at(center + to) != int(p)) beside.push_back({o, i, p});
                }
                instance->set_offset(instance->get_offset() + to);
            }
            object->invalidate_bounding_box();
        }
        if (const auto codes = model.plates_custom_gcodes.find(model.curr_plate_index); codes != model.plates_custom_gcodes.end()) all.plates_custom_gcodes[int(p)] = codes->second;
        if (const json *test = calibration(model)) {
            tests.push_back(*test);
            tests.back()["plate"] = p;
        }
        result->pictures.push_back(picture_of(kept[p]).image);
        if (result->pictures.back().is_valid()) plates[p].plate_thumbnail.set(1, 1); // only tells the writer to name the file of the picture
    }
    config.set_key_value("wipe_tower_x", tower_x);
    config.set_key_value("wipe_tower_y", tower_y);
    complete_ranges(all, config);
    name_drawings(all);

    all.model_info = std::make_shared<ModelInfo>();
    // A test tower means nothing without what changes along its height.
    if (!tests.empty()) all.model_info->metadata_items[CALIBRATION_KEY] = tests.dump();
    if (!beside.empty()) all.model_info->metadata_items[BESIDE_KEY] = beside.dump();

    for (const Preset *preset : m_presets->get_current_project_embedded_presets()) result->presets.push_back(*preset);
    return result;
}

void Engine::save_project(const std::string &path)
{
    const std::shared_ptr<Project> all = project();
    if (!all) throw UserError("only-gcode");
    if (!all->write(path)) throw UserError(tr("Failed to save the project."));
}

// Behind the rest, for the next time.
void Engine::keep_project(const std::string &path, bool empty)
{
    m_keeper.keep([path, all = empty ? nullptr : project()] {
        if (all) return all->write(path);
        boost::system::error_code error;
        fs::remove(path, error);
        return !error;
    });
}

// How far apart the corners of the largest shape are, in mm. Whether it is printed does not matter: it costs as much.
double Engine::extent() const
{
    double most = 0.;
    for (const ModelObject *object : m_model.objects)
        for (const ModelInstance *instance : object->instances)
            for (const ModelVolume *volume : object->volumes) {
                const Vec3d scale = own_scale(instance->get_matrix().linear() * volume->get_matrix().linear());
                most              = std::max(most, scale.cwiseProduct(volume->mesh().bounding_box().size()).norm());
            }
    return most;
}

Engine::Method Engine::edit(const char *name, std::function<void(const json &)> action, unsigned also)
{
    return [this, name, action = std::move(action), also](const json &args) {
        Snapshot     before = snapshot(name, also);
        const double was    = extent();
        m_note.clear();
        m_added_volume = 0;
        try {
            action(args);
            // Many calculations go through every millimetre: they would never end. A file may bring something larger, to be made smaller.
            if (const double is = extent(); is > LARGEST && is > was * 1.01) throw UserError("ten-metres");
        } catch (...) {
            restore(before);
            throw;
        }
        if ((also & ONLY_PLATES) == 0) touch(shown());
        // more: goes on with the last one, as when typing. They are undone together. restore: as it was the last time, nothing is to be undone.
        if (args.value("more", false) && !m_undo.empty() && m_undo.back().name == name) m_redo.clear();
        else if (!args.value("restore", false)) remember(std::move(before));
        forget_results();
        json result = scene();
        if ((also & (ALSO_PRINT | ALSO_FILAMENTS)) != 0) result["presets"] = true;
        if (!m_note.empty()) result["note"] = m_note;
        if (m_added_volume != 0) result["volume"] = m_added_volume; // the part made, or the one it replaces
        sync_view();
        return result;
    };
}

void Engine::register_model()
{
    m_methods["scene"] = [this](const json &) { return scene(); };
    m_methods["model.add"] = [this](const json &args) {
        Snapshot before = snapshot("Import");
        json           result;
        try {
            result = add_file(args);
        } catch (...) {
            restore(before);
            throw;
        }
        remember(std::move(before));
        forget_results();
        result["scene"] = scene();
        sync_view();
        return result;
    };
    // Puts a test print on a plate of its own, see calibration.cpp.
    m_methods["calibration.start"]   = edit("Calibration", [this](const json &a) { start_calibration(a); });
    m_methods["calibration.choices"] = [this](const json &) { return calibration_choices(); };
    m_methods["delete"] = edit("Delete", [this](const json &a) {
        if (a.contains("volume")) {
            ModelVolume *volume = volume_by_id(a["volume"].get<size_t>());
            ModelObject *object = volume->get_object();
            if (volume->is_model_part() && object->parts_count() == 1) throw UserError(tr("Deleting the last solid part is not allowed."));
            remove_part(*object, volume);
            settle(*object);
            return;
        }
        for (ModelInstance *instance : instances_of(a)) {
            ModelObject *object = instance->get_object();
            if (object->instances.size() > 1)
                object->delete_instance(size_t(std::find(object->instances.begin(), object->instances.end(), instance) - object->instances.begin()));
            else
                m_model.delete_object(object);
        }
    });
    m_methods["clear"]      = edit("Delete all", [this](const json &) { start_over(); }, ONLY_PLATES);
    m_methods["layer.code"] = edit("Layer", [this](const json &a) {
        if (shown().file) throw UserError("gcode-plate");
        set_layer_code(a);
    });
    m_methods["rename"] = edit("Rename", [this](const json &a) {
        if (a.contains("volume")) volume_by_id(a["volume"].get<size_t>())->name = a.at("name").get<std::string>();
        else object_by_id(a.at("object").get<size_t>())->name = a.at("name").get<std::string>();
    });

    m_methods["arrange"] = edit("Arrange", [this](const json &a) {
        if (shown().locked) throw UserError("locked-plate");
        arrange_on({}, a.value("rotate", false), a.value("distance", 0.));
    });

    m_methods["duplicate"] = edit("Duplicate", [this](const json &a) {
        const int                    copies = std::clamp(a.value("copies", 1), 1, 200);
        std::vector<ModelInstance *> added;
        for (ModelObject *object : objects_of(a)) {
            const ModelInstance *source = object->instances.back();
            for (int i = 0; i < copies; ++i) {
                if (a.value("linked", true)) {
                    added.push_back(object->add_instance(*source));
                } else {
                    ModelObject *copy = m_model.add_object(*object);
                    follow_calibration(*object, *copy);
                    while (copy->instances.size() > 1) copy->delete_last_instance();
                    added.push_back(copy->instances.front());
                }
            }
        }
        if (shown().locked) make_room(added); // what is there does not move
        else arrange_on({}, false, 0.);
    });
    // Objects printed one after the other are printed in this order. {object, to: index}
    m_methods["order"] = edit("Order", [this](const json &a) {
        ModelObject *object = object_by_id(a.at("object").get<size_t>());
        auto        &all    = m_model.objects;
        const size_t to     = a.at("to");
        if (to >= all.size()) throw UserError(tr("Invalid value"));
        all.erase(std::find(all.begin(), all.end(), object));
        all.insert(all.begin() + long(to), object);
    });
    // Copies that can then differ.
    m_methods["separate"] = edit("Separate copies", [this](const json &a) {
        ModelObject *object = object_by_id(a.at("object").get<size_t>());
        for (size_t i = 1; i < object->instances.size(); ++i) {
            ModelObject *copy = m_model.add_object(*object);
            follow_calibration(*object, *copy);
            std::rotate(m_model.objects.begin() + long(std::find(m_model.objects.begin(), m_model.objects.end(), object) - m_model.objects.begin() + long(i)),
                        m_model.objects.end() - 1, m_model.objects.end());
            while (copy->instances.size() > i + 1) copy->delete_last_instance();
            while (copy->instances.size() > 1) copy->delete_instance(0);
            copy->name = object->name + " " + std::to_string(i + 1);
        }
        while (object->instances.size() > 1) object->delete_last_instance();
    });
    m_methods["fill"] = edit("Fill plate", [this](const json &a) {
        if (shown().locked) throw UserError("locked-plate");
        ModelObject *object = objects_of(a).at(0);
        // Add copies until the arrangement does not fit, then remove the extra ones. The other objects stay where they are.
        auto inside = [&] {
            update_volume_states();
            return std::count_if(object->instances.begin(), object->instances.end(), [](const ModelInstance *i) { return i->print_volume_state == ModelInstancePVS_Inside; });
        };
        const auto          before = inside();
        const BoundingBoxf3 box    = object->instance_bounding_box(0);
        const double        gap    = std::max(1., a.value("distance", 5.));
        const Vec3d         bed    = m_volume.bounding_volume().size();
        const int           most   = std::min(200, int(bed.x() * bed.y() / ((box.size().x() + gap) * (box.size().y() + gap)) * 1.2) + 1);
        for (ModelInstance *instance : object->instances) instance->printable = true;
        while (int(object->instances.size()) < most) object->add_instance(*object->instances.front());
        put_aside(arrange(false, gap, object));
        m_note.clear();
        if (inside() <= before) throw UserError("no-room");
        for (size_t i = object->instances.size(); i-- > 0;)
            if (object->instances.size() > 1 && object->instances[i]->print_volume_state != ModelInstancePVS_Inside) object->delete_instance(i);
    });
    // From 1. 0 for a {volume}: that of its object.
    m_methods["extruder"] = edit("Filament", [this](const json &a) {
        const int  extruder = a.at("extruder").get<int>();
        const bool part     = a.contains("volume");
        if (extruder < (part ? 0 : 1) || extruder > int(m_presets->filament_presets.size())) throw UserError(tr("Invalid value"));
        if (part) {
            ModelConfigObject &config = volume_by_id(a["volume"].get<size_t>())->config;
            if (extruder == 0) config.erase("extruder");
            else config.set("extruder", extruder);
            return;
        }
        for (ModelObject *object : objects_of(a)) {
            object->config.set("extruder", extruder);
            for (ModelVolume *volume : object->volumes) volume->config.erase("extruder");
        }
    });
    m_methods["printable"] = edit("Printable", [this](const json &a) {
        for (ModelInstance *instance : instances_of(a)) instance->printable = a.at("value").get<bool>();
    });
    // Settings of one object or part. {object|volume, key, value (null: back to the plate's)}
    m_methods["object.config"] = edit("Object settings", [this](const json &a) {
        const std::string key  = a.at("key");
        const bool        part = a.contains("volume"), range = a.contains("range");
        if (!a.at("value").is_null() && !(part ? of_part(key) : range ? of_part(key) || key == "layer_height" : of_object(key)))
            throw std::invalid_argument("This setting is for the whole plate: " + key);
        set_own_option(config_target(a), key, a["value"]);
        if (!range || key != "layer_height" || a["value"].is_null()) return;
        // The heights painted along the object would come before those of the range.
        ModelObject *object = object_by_id(a.at("object").get<size_t>());
        if (object->layer_height_profile.empty()) return;
        object->layer_height_profile.clear();
        m_note = "layers-lost";
    });
    // These {objects} take the settings of another one, {from}, instead of theirs. Without it: those of the plate. Each keeps its filament.
    m_methods["object.settings"] = edit("Object settings", [this](const json &a) {
        DynamicPrintConfig given;
        if (a.contains("from")) given = object_by_id(a["from"].get<size_t>())->config.get();
        for (const json &id : a.at("objects")) {
            ModelConfig       &own    = object_by_id(id.get<size_t>())->config;
            DynamicPrintConfig config = given;
            if (own.has("extruder")) config.set_key_value("extruder", own.option("extruder")->clone());
            else config.erase("extruder");
            own.assign_config(std::move(config));
        }
    });
    // What the assistant proposed, see advisor.cpp.
    m_methods["advice.apply"] = edit("Best settings", [this](const json &a) { apply_plan(a); }, ALSO_PRINT | ALSO_FILAMENTS);
    m_methods["layers.adaptive"] = edit("Variable layer height", [this](const json &a) {
        ModelObject *object = object_by_id(a.at("object").get<size_t>());
        if (a.value("off", false)) {
            object->layer_height_profile.clear();
            return;
        }
        // The desktop expects a height in every range, and follows it. Here a range may have other settings only, and these layers replace its height.
        t_layer_config_ranges ranges;
        ranges.swap(object->layer_config_ranges);
        for (auto &[range, own] : ranges)
            if (own.has("layer_height")) {
                own.erase("layer_height");
                m_note = "heights-lost";
            }
        const DynamicPrintConfig config  = full_config();
        const auto               params  = PrintObject::slicing_parameters(config, *object, 0.f, Vec3d(1., 1., 1.));
        std::vector<double>      profile = layer_height_profile_adaptive(params, *object, float(a.value("quality", 0.5)));
        const int                smooth  = a.value("smooth", 5);
        if (smooth > 0) profile = smooth_height_profile(profile, params, HeightProfileSmoothingParams(unsigned(smooth), false));
        object->layer_height_profile.set(std::move(profile));
        object->layer_config_ranges.swap(ranges);
    });

    m_methods["tower.move"] = edit("Move tower", [this](const json &a) { shown().tower = {a.at("x").get<double>(), a.at("y").get<double>()}; }, ONLY_PLATES);

    m_methods["undo"] = [this](const json &) { return step(m_undo, m_redo); };
    m_methods["redo"] = [this](const json &) { return step(m_redo, m_undo); };

    m_methods["project.save"] = [this](const json &a) {
        save_project(a.at("path"));
        return json(true);
    };
    // Answers before it is written. The former file stays until the new one is whole. empty: there is nothing to keep, nor a file.
    m_methods["project.keep"] = [this](const json &a) {
        keep_project(a.at("path"), a.value("empty", false));
        return json(true);
    };
    // Waits until it is written, and tells whether it is.
    m_methods["project.kept"] = [this](const json &) { return json(m_keeper.wait()); };
    // As model.add, in place of the whole project. restore: the one of the last time, with the plate to show
    m_methods["project.open"] = [this](const json &a) {
        const Snapshot before = snapshot("");
        json           result;
        try {
            start_over();
            result = add_file(a);
        } catch (...) {
            restore(before);
            throw;
        }
        m_undo.clear();
        m_redo.clear();
        forget_results();
        result["scene"] = scene();
        sync_view();
        return result;
    };
    // {path, objects}: one shape for all of them, in STL or, much smaller, in DRC
    m_methods["export.stl"] = [this](const json &a) {
        TriangleMesh mesh;
        for (ModelObject *object : objects_of(a)) mesh.merge(object->mesh());
        const std::string path = a.at("path");
        const bool        drc  = boost::iends_with(path, ".drc");
        if (mesh.empty() || !(drc ? store_drc(path.c_str(), &mesh, DRC_BITS_DEFAULT) : store_stl(path.c_str(), &mesh, true))) throw UserError(tr("Export failed."));
        return json(true);
    };
}
} // namespace sc
