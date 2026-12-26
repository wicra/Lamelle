// Cutting an object in two, with what holds the pieces together again: pins, dowels, snaps or dovetails.
// The cut is the one of the desktop (GLGizmoCut3D). Here the connectors find their place by themselves.
#include "util.hpp"

#include "libslic3r/ClipperUtils.hpp"
#include "libslic3r/CutUtils.hpp"
#include "libslic3r/TriangleMeshSlicer.hpp"

namespace sc {
namespace {
using Geometry::rotation_transform;
using Geometry::scale_transform;
using Geometry::translation_transform;

constexpr double WALL = 1.; // what a connector leaves around it, mm

// {instance, axis: 0 1 2 (the direction it faces), at: where along this axis, tiltX, tiltY, turn: all three in degrees}
struct Plane
{
    ModelInstance *instance = nullptr;
    int            index    = 0; // of the instance in its object
    Vec3d          center   = Vec3d::Zero();
    Transform3d    rotation = Transform3d::Identity();

    Transform3d world() const { return translation_transform(center) * rotation; }
    // As Cut wants it.
    Transform3d matrix() const { return translation_transform(center - instance->get_offset()) * rotation; }
    ModelObject *object() const { return instance->get_object(); }
};

struct Connectors
{
    CutConnectorAttributes kind;
    double                 size = 5., depth = 5., gap = 0.1; // diameter, length on each side, room between a pin and its hole
    double                 angle = 0.;
    std::vector<Vec3d>     points; // on the plane, in the coordinates of the plate
};

Plane plane_of(ModelInstance *instance, const json &a)
{
    Plane plane;
    plane.instance = instance;
    const auto &all = instance->get_object()->instances;
    plane.index     = int(std::find(all.begin(), all.end(), instance) - all.begin());
    const int axis  = a.value("axis", 2);
    if (axis < 0 || axis > 2) throw std::invalid_argument("axis: 0, 1 or 2");
    plane.center       = instance->get_object()->instance_bounding_box(size_t(plane.index)).center();
    plane.center[axis] = a.at("at").get<double>();
    const Vec3d facing = axis == 0 ? Vec3d(0., PI / 2., 0.) : axis == 1 ? Vec3d(-PI / 2., 0., 0.) : Vec3d(0., 0., 0.);
    plane.rotation     = rotation_transform(facing) * rotation_transform(Vec3d(radians(a.value("tiltX", 0.)), radians(a.value("tiltY", 0.)), 0.)) *
                     rotation_transform(Vec3d(0., 0., radians(a.value("turn", 0.))));
    return plane;
}

Connectors connectors_of(const json &a)
{
    static const std::map<std::string, CutConnectorType>  types  = {{"plug", CutConnectorType::Plug}, {"dowel", CutConnectorType::Dowel}, {"snap", CutConnectorType::Snap}};
    static const std::map<std::string, CutConnectorShape> shapes = {{"circle", CutConnectorShape::Circle}, {"square", CutConnectorShape::Square},
                                                                    {"hexagon", CutConnectorShape::Hexagon}, {"triangle", CutConnectorShape::Triangle}};
    Connectors c;
    c.kind.type  = types.at(a.value("type", std::string("plug")));
    c.kind.shape = c.kind.type == CutConnectorType::Snap ? CutConnectorShape::Circle : shapes.at(a.value("shape", std::string("circle")));
    c.kind.style = a.value("tapered", false) && c.kind.type != CutConnectorType::Snap ? CutConnectorStyle::Frustum : CutConnectorStyle::Prism;
    c.size       = a.value("size", c.size);
    c.depth      = a.value("depth", c.depth);
    c.gap        = std::clamp(a.value("gap", c.gap), 0., 1.);
    c.angle      = a.value("angle", 0.);
    if (!(c.size >= 0.5 && c.size <= 200.) || !(c.depth >= 0.5 && c.depth <= 200.)) throw UserError(tr("Value is out of range."));
    if (a.contains("points"))
        for (const json &p : a["points"]) c.points.push_back(to_vec3(p));
    return c;
}

Cut::Groove groove_of(const json &a)
{
    Cut::Groove groove;
    groove.width           = groove.width_init = float(a.value("width", 10.));
    groove.depth           = groove.depth_init = float(a.value("depth", 4.));
    groove.flaps_angle     = groove.flaps_angle_init = float(radians(std::clamp(a.value("flaps", 60.), 30., 120.)));
    groove.angle           = groove.angle_init = float(radians(std::clamp(a.value("angle", 0.), 0., 15.)));
    groove.width_tolerance = groove.depth_tolerance = float(std::clamp(a.value("gap", 0.1), 0., 2.));
    // GLGizmoCut3D::has_valid_groove()
    if (groove.width <= 0.f || groove.depth <= 0.f || -2.f * groove.depth / std::tan(groove.flaps_angle) > groove.width) throw UserError(tr("Value is out of range."));
    return groove;
}

// What the object shows at some heights above the plane, seen from its front.
std::vector<ExPolygons> sections(const Plane &plane, const std::vector<float> &heights)
{
    std::vector<ExPolygons> solid(heights.size()), holes(heights.size());
    for (const ModelVolume *volume : plane.object()->volumes) {
        if (!volume->is_model_part() && !volume->is_negative_volume()) continue;
        MeshSlicingParamsEx params;
        params.trafo             = plane.world().inverse() * plane.instance->get_matrix() * volume->get_matrix();
        indexed_triangle_set its = volume->mesh().its;
        if (params.trafo.linear().determinant() < 0.) its_flip_triangles(its);
        const std::vector<ExPolygons> slices = slice_mesh_ex(its, heights, params);
        for (size_t i = 0; i < heights.size(); ++i) append(volume->is_model_part() ? solid[i] : holes[i], slices[i]);
    }
    for (size_t i = 0; i < heights.size(); ++i) solid[i] = diff_ex(union_ex(solid[i]), holes[i]);
    return solid;
}

// Where a connector of this depth stays inside the object, on every side it goes.
ExPolygons inside(const Plane &plane, const Connectors &c)
{
    const float deep = float(c.depth + WALL / 2.);
    std::vector<float> heights = {0.f, deep / 3.f, deep * 2.f / 3.f, deep};
    if (c.kind.type == CutConnectorType::Dowel)
        for (int i = 1; i <= 3; ++i) heights.insert(heights.begin(), -deep * float(i) / 3.f);
    std::vector<ExPolygons> all    = sections(plane, heights);
    ExPolygons              common = std::move(all.front());
    for (size_t i = 1; i < all.size() && !common.empty(); ++i) common = intersection_ex(common, all[i]);
    return common;
}

ExPolygons shrunk(const ExPolygons &area, double by) { return offset_ex(area, -scaled<float>(by)); }

// The middle of the widest place, and how far the edge is from it.
std::pair<Point, double> widest(const ExPolygons &area)
{
    if (area.empty()) return {Point(0, 0), 0.};
    const BoundingBox box  = get_extents(area);
    double            low  = 0., high = unscale<double>(std::min(box.size().x(), box.size().y())) / 2.;
    ExPolygons        last = area;
    while (high - low > 0.02) {
        const double middle = (low + high) / 2.;
        ExPolygons   next   = shrunk(area, middle);
        if (next.empty()) high = middle;
        else {
            low  = middle;
            last = std::move(next);
        }
    }
    const auto biggest = std::max_element(last.begin(), last.end(), [](const ExPolygon &a, const ExPolygon &b) { return a.area() < b.area(); });
    const Point center = biggest->contour.centroid();
    return {biggest->contains(center) ? center : biggest->contour.points.front(), low};
}

// As far as possible from each other, so that the pieces cannot turn.
Points spread(const ExPolygons &area, int count)
{
    if (area.empty() || count <= 0) return {};
    if (count == 1) return {widest(area).first};
    Points candidates;
    for (const ExPolygon &part : area) {
        const Points around = part.contour.equally_spaced_points(std::max(scaled<double>(0.5), part.contour.length() / 400.));
        append(candidates, around);
        append(candidates, part.contour.points);
    }
    const Point center = get_extents(area).center();
    Points      chosen;
    std::vector<double> distance(candidates.size(), std::numeric_limits<double>::max());
    auto farthest = [&](auto &&of) {
        size_t best = 0;
        for (size_t i = 1; i < candidates.size(); ++i)
            if (of(i) > of(best) * (1. + 1e-9)) best = i;
        return best;
    };
    size_t next = farthest([&](size_t i) { return (candidates[i] - center).cast<double>().squaredNorm(); });
    while (int(chosen.size()) < count) {
        chosen.push_back(candidates[next]);
        for (size_t i = 0; i < candidates.size(); ++i) distance[i] = std::min(distance[i], (candidates[i] - candidates[next]).cast<double>().squaredNorm());
        next = farthest([&](size_t i) { return distance[i]; });
        if (distance[next] <= 0.) break;
    }
    return chosen;
}

bool holds(const ExPolygons &area, const Point &point)
{
    return std::any_of(area.begin(), area.end(), [&](const ExPolygon &part) { return part.contains(point); });
}

// GLGizmoCut3D::get_connector_mesh()
indexed_triangle_set connector_mesh(const CutConnectorAttributes &kind)
{
    const CutConnectorParas shape;
    const int sides = kind.shape == CutConnectorShape::Triangle ? 3 : kind.shape == CutConnectorShape::Square ? 4 : kind.shape == CutConnectorShape::Hexagon ? 6 : 360;
    if (kind.type == CutConnectorType::Snap) return its_make_snap(1.0, 1.0, shape.snap_space_proportion, shape.snap_bulge_proportion);
    if (kind.style == CutConnectorStyle::Prism) return its_make_cylinder(1.0, 1.0, 2 * PI / sides);
    if (kind.type == CutConnectorType::Plug) return its_make_frustum(1.0, 1.0, 2 * PI / sides);
    return its_make_frustum_dowel(1.0, 1.0, sides);
}

// Where one stands: pins start at the plane and go up, dowels go both ways. The mesh is centred, one millimetre in radius and height.
Transform3d placed(const Plane &plane, const Connectors &c, const Vec3d &point)
{
    const bool   dowel  = c.kind.type == CutConnectorType::Dowel;
    const double height = dowel && c.kind.style == CutConnectorStyle::Prism ? 2. * c.depth : c.depth;
    const Vec3d  up     = plane.rotation * Vec3d::UnitZ();
    return translation_transform(dowel ? point : Vec3d(point + up * 0.5 * height)) * plane.rotation * rotation_transform(Vec3d(0., 0., -radians(c.angle))) *
           scale_transform(Vec3d(c.size / 2., c.size / 2., height));
}

// GLGizmoCut3D::apply_cut_connectors(). They must be in the object before it is cut.
void put_connectors(ModelObject &object, const Plane &plane, const Connectors &c)
{
    int number = 0;
    for (const Vec3d &point : c.points) {
        ModelVolume *volume = object.add_volume(TriangleMesh(connector_mesh(c.kind)), ModelVolumeType::NEGATIVE_VOLUME);
        volume->set_transformation(Geometry::Transformation(translation_transform(-plane.instance->get_offset()) * placed(plane, c, point)));
        volume->cut_info = ModelVolume::CutInfo(c.kind.type, float(c.gap / 2.), float(c.gap));
        volume->name     = tr("Connector") + " " + std::to_string(++number);
    }
}

double reach(const Plane &plane) { return plane.object()->instance_bounding_box(size_t(plane.index)).radius(); }
} // namespace

// {plane (see Plane), keepUpper, keepLower, flipUpper, flipLower, placeUpper, asParts, connectors?, groove?}
std::vector<ModelObject *> Engine::cut(const json &a)
{
    const Plane plane      = plane_of(instance_by_id(a.at("instance").get<size_t>()), a);
    const bool  grooved    = a.contains("groove") && !a["groove"].is_null();
    Connectors  connectors = !grooved && a.contains("connectors") && !a["connectors"].is_null() ? connectors_of(a["connectors"]) : Connectors();
    const bool  held       = !connectors.points.empty();
    if (sections(plane, {0.f}).front().empty()) throw UserError(tr("Invalid cut plane"));

    ModelObjectCutAttributes what;
    if (held || grooved || a.value("keepUpper", true)) what = what | ModelObjectCutAttribute::KeepUpper;
    if (held || grooved || a.value("keepLower", true)) what = what | ModelObjectCutAttribute::KeepLower;
    if (!held && !grooved && a.value("asParts", false)) what = what | ModelObjectCutAttribute::KeepAsParts;
    else {
        if (a.value("flipUpper", false)) what = what | ModelObjectCutAttribute::FlipUpper;
        if (a.value("flipLower", false)) what = what | ModelObjectCutAttribute::FlipLower;
        if (a.value("placeUpper", false)) what = what | ModelObjectCutAttribute::PlaceOnCutUpper;
        if (a.value("placeLower", false)) what = what | ModelObjectCutAttribute::PlaceOnCutLower;
    }
    if (held && connectors.kind.type == CutConnectorType::Dowel) what = what | ModelObjectCutAttribute::CreateDowels;
    for (const ModelVolume *volume : plane.object()->volumes)
        if (volume->is_any_painted()) what = what | ModelObjectCutAttribute::KeepPaint;

    Model        copy;
    ModelObject *source = copy.add_object(*plane.object());
    // The meshes of the pieces are where they were around the middle of each copy, not turned any more.
    std::vector<Transform3d> together;
    std::vector<Vec3d>       middles;
    for (const ModelInstance *instance : keep_assembled(*source)) {
        middles.push_back(instance->get_offset());
        const Transform3d before = instance->get_matrix();
        Transform3d       after  = Geometry::translation_transform(instance->get_offset());
        if (int(together.size()) != plane.index) after = after * Geometry::rotation_transform(instance->get_rotation().z() * Vec3d::UnitZ());
        together.push_back(instance->get_assemble_transformation().get_matrix() * before.inverse() * after);
    }
    if (held) put_connectors(*source, plane, connectors);
    std::vector<Transform3d> dowels; // where each one goes, in the same way
    if (what.has(ModelObjectCutAttribute::CreateDowels))
        for (const ModelVolume *volume : source->volumes)
            if (volume->cut_info.is_connector && volume->cut_info.connector_type == CutConnectorType::Dowel) dowels.push_back(volume->get_matrix());
    Cut                         work(source, plane.index, plane.matrix(), what);
    const ModelObjectPtrs      &pieces = grooved ? work.perform_with_groove(groove_of(a["groove"]), plane.rotation, std::clamp(a["groove"].value("count", 1), 1, 20),
                                                                            float(std::max(0., a["groove"].value("spacing", 10.))), float(reach(plane))) :
                                                   work.perform_with_plane();
    std::vector<ModelObject *>  added;
    for (const ModelObject *piece : pieces)
        if (piece->parts_count() == 0) throw UserError(tr("Invalid cut plane"));
    for (const ModelObject *piece : pieces) {
        ModelObject *object = m_model.add_object(*piece);
        object->invalidate_cut();
        const size_t index = added.size(), first = pieces.size() - std::min(pieces.size(), dowels.size()); // they come last
        const Transform3d own = index < first ? Transform3d::Identity() : Transform3d(dowels[index - first] * object->volumes.front()->get_matrix().inverse());
        for (size_t i = 0; i < object->instances.size() && i < together.size(); ++i) {
            ModelInstance *instance = object->instances[i];
            // Pieces made of a single part come with their own middle.
            const Vec3d aside = index < first ? Vec3d(instance->get_matrix_no_offset().inverse() * (instance->get_offset() - middles[i])) : Vec3d::Zero();
            instance->set_assemble_from_transform(together[i] * own * Geometry::translation_transform(aside));
        }
        object->sort_volumes(true);
        to_bed(*object);
        added.push_back(object);
    }
    if (added.empty() || (grooved && added.size() < 2)) throw UserError(tr("Invalid cut plane"));
    m_model.delete_object(plane.object());
    return added;
}

// Shows where the object would be cut, and with connectors what is inside. {} hides it.
// Answers {room: the widest connector that fits, points: those given, with whether they fit}.
json Engine::show_cut(const json &a)
{
    if (!a.contains("instance")) {
        set_overlay(nullptr);
        view.set_cut_plane(false, Transform3d::Identity(), 1.);
        return true;
    }
    const Plane plane = plane_of(instance_by_id(a["instance"].get<size_t>()), a);
    const double size = std::max(10., 2.2 * reach(plane));
    const bool  pinned = a.contains("connectors") && !a["connectors"].is_null(), grooved = a.contains("groove") && !a["groove"].is_null();
    json        reply  = json::object();
    if (pinned) {
        const Connectors c    = connectors_of(a["connectors"]);
        const ExPolygons area = inside(plane, c);
        const Transform3d back = plane.world().inverse();
        reply["room"]   = std::max(0., 2. * (widest(area).second - WALL));
        reply["points"] = json::array();
        const ExPolygons free = shrunk(area, c.size / 2. + WALL / 2.);
        for (const Vec3d &point : c.points) {
            const Vec3d at = back * point;
            reply["points"].push_back(holds(free, scaled(Vec2d(at.x(), at.y()))));
        }
    }
    set_overlay([this, a, pinned, grooved, size] {
        const Plane at = plane_of(instance_by_id(a["instance"].get<size_t>()), a); // the plate may have changed
        view.set_cut_plane(!pinned && !grooved, at.world(), size);
        std::vector<View::Mark> marks;
        if (pinned || grooved) {
            const auto colors = palette();
            auto       color  = [&](const ModelVolume &volume, float alpha) {
                ColorRGBA c = colors[size_t(std::clamp(volume.extruder_id() - 1, 0, int(colors.size()) - 1))];
                c.a(alpha);
                return c;
            };
            // The front goes away, except its shadow.
            for (const ModelVolume *volume : at.object()->volumes)
                if (volume->is_model_part())
                    marks.push_back({std::shared_ptr<const indexed_triangle_set>(volume->mesh_ptr(), &volume->mesh().its), at.instance->get_matrix() * volume->get_matrix(), color(*volume, 0.16f)});
            if (grooved) {
                Model        copy;
                ModelObject *source = copy.add_object(*at.object());
                Cut          work(source, at.index, at.matrix(), ModelObjectCutAttribute::KeepUpper | ModelObjectCutAttribute::KeepLower);
                const auto  &groove = a["groove"];
                const auto  &pieces = work.perform_with_groove(groove_of(groove), at.rotation, std::clamp(groove.value("count", 1), 1, 20), float(std::max(0., groove.value("spacing", 10.))), float(reach(at)));
                if (pieces.size() > 1)
                    for (const ModelVolume *volume : pieces.back()->volumes)
                        if (volume->is_model_part())
                            marks.push_back({std::make_shared<indexed_triangle_set>(volume->mesh().its), pieces.back()->instances[size_t(at.index)]->get_matrix() * volume->get_matrix(), color(*volume, 1.f)});
            } else {
                const Transform3d back = at.world().inverse();
                for (const ModelVolume *volume : at.object()->volumes) {
                    if (!volume->is_model_part()) continue;
                    TriangleMesh mesh(volume->mesh());
                    mesh.transform(back * at.instance->get_matrix() * volume->get_matrix(), true);
                    auto lower = std::make_shared<indexed_triangle_set>();
                    cut_mesh(mesh.its, 0.f, nullptr, lower.get());
                    marks.push_back({lower, at.world(), color(*volume, 1.f)});
                }
                const Connectors c    = connectors_of(a["connectors"]);
                TriangleMesh     mesh = TriangleMesh(connector_mesh(c.kind));
                mesh.translate(-mesh.bounding_box().center().cast<float>());
                const auto shape = std::make_shared<indexed_triangle_set>(mesh.its);
                for (const Vec3d &point : c.points) marks.push_back({shape, placed(at, c, point), ColorRGBA(0.98f, 0.55f, 0.10f, 1.f)});
            }
        }
        view.set_marks(std::move(marks), pinned || grooved ? at.instance->id().id : 0);
    });
    return reply;
}

// Connectors that find their place: {plane, connectors, count, fit: also chooses their size} -> {points, room, size, depth}
json Engine::cut_points(const json &a)
{
    const Plane plane = plane_of(instance_by_id(a.at("instance").get<size_t>()), a);
    Connectors  c     = connectors_of(a.at("connectors"));
    ExPolygons  area;
    if (a.value("fit", false)) {
        // As long as the object allows, and thick enough not to break.
        double best = 0.;
        for (const double depth : {8., 6., 5., 4., 3., 2.}) {
            Connectors other = c;
            other.depth      = depth;
            ExPolygons   there = inside(plane, other);
            const double room  = 2. * (widest(there).second - WALL), size = std::floor(std::clamp(0.4 * room, 0., depth) * 2.) / 2.;
            if (size <= best) continue;
            best    = size;
            c.depth = depth;
            c.size  = std::max(size, 0.5);
            area    = std::move(there);
        }
    } else
        area = inside(plane, c);
    json points = json::array();
    // A thinner wall is better than nothing.
    for (const double wall : {2. * WALL, WALL, WALL / 2.}) {
        const Points found = spread(shrunk(area, c.size / 2. + wall), std::clamp(a.value("count", 2), 1, 50));
        if (found.empty()) continue;
        for (const Point &p : found) {
            const Vec2d at = unscale(p);
            points.push_back(to_json(plane.world() * Vec3d(at.x(), at.y(), 0.)));
        }
        break;
    }
    return {{"points", points}, {"room", std::max(0., 2. * (widest(area).second - WALL))}, {"size", c.size}, {"depth", c.depth}};
}

// The dovetail that suits the object there: {plane} -> {width, depth}
json Engine::cut_groove(const json &a)
{
    const Plane plane = plane_of(instance_by_id(a.at("instance").get<size_t>()), a);
    // The groove goes along the second direction of the plane: only the first one limits its width.
    const BoundingBox box  = get_extents(sections(plane, {0.f}).front());
    const double      wide = box.defined ? unscale<double>(box.size().x()) : 0.;
    const double      width = std::clamp(std::round(wide * 0.3), 3., 40.);
    return {{"width", width}, {"depth", std::clamp(std::round(width * 0.4 * 2.) / 2., 1., 12.)}};
}

// The finger on the cut: takes away the connector it touches, or puts one there. {plane, connectors, x, y: pixels} -> {points}
json Engine::touch_cut(const json &a)
{
    const Plane plane = plane_of(instance_by_id(a.at("instance").get<size_t>()), a);
    Connectors  c     = connectors_of(a.at("connectors"));
    Vec3d       origin, direction;
    view.ray(a.at("x"), a.at("y"), origin, direction);
    const Transform3d back  = plane.world().inverse();
    const Vec3d       from  = back * origin, along = back.linear() * direction;
    json              reply = {{"points", json::array()}, {"changed", false}};
    if (std::abs(along.z()) > 1e-9) {
        const Vec3d at    = from - along * (from.z() / along.z());
        const Vec3d point = plane.world() * Vec3d(at.x(), at.y(), 0.);
        const auto  near  = std::min_element(c.points.begin(), c.points.end(), [&](const Vec3d &p, const Vec3d &q) { return (p - point).norm() < (q - point).norm(); });
        // One pin stands above the plane: the finger may be on its side.
        const double close = c.size / 2. + std::max(1., c.size / 4.);
        bool         taken = false;
        for (auto it = c.points.begin(); it != c.points.end() && !taken; ++it) {
            const Vec3d base = back * *it;
            for (int i = 0; i <= 4 && !taken; ++i) {
                const double height = c.kind.type == CutConnectorType::Dowel ? c.depth : c.depth * i / 4.;
                const Vec3d  there  = from + along * ((height - from.z()) / along.z());
                if ((Vec2d(there.x(), there.y()) - Vec2d(base.x(), base.y())).norm() <= c.size / 2.) {
                    c.points.erase(it);
                    taken = true;
                    break;
                }
            }
            if (taken) break;
        }
        if (!taken && near != c.points.end() && (*near - point).norm() < close) {
            c.points.erase(near);
            taken = true;
        }
        if (!taken) {
            if (!holds(shrunk(inside(plane, c), c.size / 2. + WALL / 2.), scaled(Vec2d(at.x(), at.y())))) reply["refused"] = true;
            else {
                c.points.push_back(point);
                taken = true;
            }
        }
        reply["changed"] = taken;
    }
    for (const Vec3d &p : c.points) reply["points"].push_back(to_json(p));
    return reply;
}

void Engine::register_cut()
{
    m_methods["cut"] = edit("Cut", [this](const json &a) {
        std::vector<ModelObject *> pieces = cut(a);
        std::vector<ModelInstance *> moving;
        for (ModelObject *piece : pieces) append(moving, piece->instances);
        if (pieces.size() > 1) place(moving);
    });
    m_methods["view.cut"]   = [this](const json &a) { return show_cut(a); };
    m_methods["cut.points"] = [this](const json &a) { return cut_points(a); };
    m_methods["cut.touch"]  = [this](const json &a) { return touch_cut(a); };
    m_methods["cut.groove"] = [this](const json &a) { return cut_groove(a); };
}
} // namespace sc
