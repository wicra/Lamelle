// Brim ears: little discs that hold the corners of an object on the plate. As GLGizmoBrimEars of the desktop, except that an
// ear always goes to the edge of the object, where it is of use.
#include "util.hpp"

#include "libslic3r/ClipperUtils.hpp"
#include "libslic3r/TriangleMeshSlicer.hpp"

namespace sc {
namespace {
constexpr double SMALLEST = 3., LARGEST = 30.; // diameter, mm

// What of the object touches the plate, in the coordinates of the plate. GLGizmoBrimEars::first_layer_slicer()
ExPolygons first_layer(const ModelInstance &instance)
{
    ExPolygons solid, holes;
    for (const ModelVolume *volume : instance.get_object()->volumes) {
        if (!volume->is_model_part() && !volume->is_negative_volume()) continue;
        MeshSlicingParamsEx params;
        params.closing_radius     = 0.1f;
        params.extra_offset       = 0.05f;
        params.resolution         = 0.01;
        params.trafo              = instance.get_matrix() * volume->get_matrix();
        indexed_triangle_set mesh = volume->mesh().its;
        if (params.trafo.linear().determinant() < 0.) its_flip_triangles(mesh);
        append(volume->is_model_part() ? solid : holes, slice_mesh_ex(mesh, std::vector<float>{0.1f}, params).front());
    }
    return diff_ex(union_ex(solid), union_ex(holes));
}

// The corners sharper than an angle. GLGizmoBrimEars::generate_points()
Points corners(Polygon outline, double detail, double angle, bool outside)
{
    if (detail > 0.) {
        Points points = outline.points;
        points.push_back(points.front());
        points = MultiPoint::_douglas_peucker(points, scaled<double>(detail));
        if (points.size() > 4) points.pop_back();
        outline.points = points;
    }
    const double threshold = radians(180. - angle);
    return outside ? outline.convex_points(threshold) : outline.concave_points(threshold);
}

Points corners(const ExPolygons &area, double detail, double angle)
{
    Points found;
    for (const ExPolygon &part : area) {
        append(found, corners(part.contour, detail, angle, true));
        for (Polygon hole : part.holes) {
            hole.reverse();
            append(found, corners(hole, detail, angle, false));
        }
    }
    return found;
}

Vec2d on_plate(const BrimPoint &ear, const ModelInstance &instance)
{
    const Vec3d at = instance.get_matrix() * ear.pos.cast<double>();
    return {at.x(), at.y()};
}

BrimPoint ear_at(const Point &point, double size, const ModelInstance &instance)
{
    const Vec2d at = unscale(point);
    return {Vec3f((instance.get_matrix().inverse() * Vec3d(at.x(), at.y(), -0.0001)).cast<float>()), float(size / 2.)};
}

double size_of(const json &args)
{
    const double size = args.at("size");
    if (!(size >= SMALLEST && size <= LARGEST)) throw UserError(tr("Value is out of range."));
    return size;
}

// Ears are only printed when the brim of the object is made of them.
void put_ears(ModelObject &object, BrimPoints ears)
{
    object.brim_points = std::move(ears);
    if (!object.brim_points.empty()) object.config.set_key_value("brim_type", new ConfigOptionEnum<BrimType>(btPainted));
    else if (object.config.has("brim_type") && object.config.option("brim_type")->getInt() == btPainted) object.config.erase("brim_type");
}
} // namespace

// The object was turned: those that are no longer on the plate would not be printed.
void Engine::forget_lost_ears(ModelObject &object)
{
    BrimPoints left;
    for (const BrimPoint &ear : object.brim_points)
        if ((object.instances.front()->get_matrix() * ear.pos.cast<double>()).z() < 0.01) left.push_back(ear);
    if (left.size() == object.brim_points.size()) return;
    for (BrimPoint &ear : left) ear = ear_at(scaled(on_plate(ear, *object.instances.front())), 2. * ear.head_front_radius, *object.instances.front());
    put_ears(object, std::move(left));
    m_note = "ears-lost";
}

// The finger takes away the ear it touches, or puts one on the nearest edge. {instance, x, y: pixels, size: mm}
// Nothing when it is far from the object.
std::optional<std::vector<BrimPoint>> Engine::touch_ears(const json &args)
{
    const ModelInstance *instance = instance_by_id(args.at("instance").get<size_t>());
    const ModelObject   *object   = instance->get_object();
    const double         size     = size_of(args);
    Vec3d                origin, direction;
    if (!view.ray(args.at("x"), args.at("y"), origin, direction) || std::abs(direction.z()) < 1e-9) return std::nullopt;
    const Vec3d floor = origin - direction * (origin.z() / direction.z());
    BrimPoints  ears  = object->brim_points;
    const auto  near  = std::min_element(ears.begin(), ears.end(), [&](const BrimPoint &a, const BrimPoint &b) {
        return (on_plate(a, *instance) - floor.head<2>()).norm() < (on_plate(b, *instance) - floor.head<2>()).norm();
    });
    if (near != ears.end() && (on_plate(*near, *instance) - floor.head<2>()).norm() <= std::max(3., double(near->head_front_radius))) {
        ears.erase(near);
        return ears;
    }

    Pick        pick;
    const bool  touched = view.pick(args.at("x"), args.at("y"), pick) && pick.instance_id == instance->id().id;
    const Vec3d at      = touched ? pick.hit : floor;
    const Point there   = scaled(Vec2d(at.x(), at.y()));
    const ExPolygons base = first_layer(*instance);
    std::optional<Point> edge;
    for (const ExPolygon &part : base)
        for (const Line &side : to_lines(part))
            if (const Point p = there.projection_onto(side); !edge || (p - there).cast<double>().squaredNorm() < (*edge - there).cast<double>().squaredNorm()) edge = p;
    if (!edge || (!touched && (*edge - there).cast<double>().norm() > scaled<double>(std::max(5., size)))) return std::nullopt;
    // A corner nearby is what comes off first.
    double closest = scaled<double>(size / 2.);
    for (const Point &corner : corners(base, 1., 125.))
        if (const double away = (corner - *edge).cast<double>().norm(); away < closest) {
            closest = away;
            edge    = corner;
        }
    for (const BrimPoint &ear : ears)
        if ((on_plate(ear, *instance) - unscale(*edge)).norm() < 0.5) return std::nullopt;
    ears.push_back(ear_at(*edge, size, *instance));
    return ears;
}

// Where they stand, the lost ones in red: they no longer touch the object, or are not on the plate. {instance}, or {} for nothing.
json Engine::show_ears(const json &args)
{
    if (!args.contains("instance")) {
        set_overlay(nullptr);
        return true;
    }
    const size_t id = args["instance"];
    set_overlay([this, id] {
        const ModelInstance *instance = instance_by_id(id);
        const ExPolygons     base     = first_layer(*instance);
        const auto           disc     = std::make_shared<indexed_triangle_set>(its_make_cylinder(1., 1., PI / 24.));
        std::vector<View::Mark> marks;
        for (const BrimPoint &ear : instance->get_object()->brim_points) {
            const Vec2d at     = on_plate(ear, *instance);
            const auto  radius = double(ear.head_front_radius);
            const bool  low    = (instance->get_matrix() * ear.pos.cast<double>()).z() <= 0.;
            Polygon     round;
            for (int i = 0; i < 24; ++i) round.points.push_back(scaled(Vec2d(at + radius * Vec2d(std::cos(i * PI / 12.), std::sin(i * PI / 12.)))));
            const bool holds = low && !intersection_ex(base, ExPolygons{ExPolygon(round)}).empty();
            marks.push_back({disc, Geometry::translation_transform(Vec3d(at.x(), at.y(), 0.01)) * Geometry::scale_transform(Vec3d(radius, radius, 0.4)),
                             holds ? ColorRGBA(0.98f, 0.55f, 0.10f, 1.f) : ColorRGBA(0.90f, 0.20f, 0.20f, 1.f)});
        }
        view.set_marks(std::move(marks));
    });
    return true;
}

void Engine::register_ears()
{
    // Half of it is under the object. GLGizmoBrimEars::get_brim_default_radius()
    m_methods["ears"] = [this](const json &) {
        const double nozzle = m_presets->printers.get_edited_preset().config.option<ConfigOptionFloats>("nozzle_diameter")->get_at(0);
        const double size   = m_presets->prints.get_edited_preset().config.get_abs_value("initial_layer_line_width", nozzle) * 16.;
        return json{{"size", std::clamp(std::round(size), 5., 20.)}, {"min", SMALLEST}, {"max", LARGEST}};
    };
    m_methods["view.ears"]  = [this](const json &a) { return show_ears(a); };
    m_methods["ears.touch"] = [this](const json &a) {
        auto ears = touch_ears(a);
        if (!ears) return json{{"changed", false}};
        ModelObject *object = instance_by_id(a.at("instance").get<size_t>())->get_object();
        json         result = edit("Brim ears", [&](const json &) { put_ears(*object, std::move(*ears)); })(a);
        result["changed"]   = true;
        return result;
    };
    // At every sharp corner. {instance, size, angle?: of the corners, detail?: smaller shapes do not count}
    m_methods["ears.auto"] = edit("Brim ears", [this](const json &a) {
        const ModelInstance *instance = instance_by_id(a.at("instance").get<size_t>());
        BrimPoints           ears;
        for (const Point &corner : corners(first_layer(*instance), std::clamp(a.value("detail", 1.), 0., 100.), std::clamp(a.value("angle", 125.), 0., 180.)))
            ears.push_back(ear_at(corner, size_of(a), *instance));
        if (ears.empty()) throw UserError("no-corner");
        put_ears(*instance_by_id(a.at("instance").get<size_t>())->get_object(), std::move(ears));
    });
    m_methods["ears.size"] = edit("Brim ears", [this](const json &a) {
        ModelObject *object = object_by_id(a.at("object").get<size_t>());
        BrimPoints   ears   = object->brim_points;
        for (BrimPoint &ear : ears) ear.head_front_radius = float(size_of(a) / 2.);
        put_ears(*object, std::move(ears));
    });
    m_methods["ears.clear"] = edit("Brim ears", [this](const json &a) { put_ears(*object_by_id(a.at("object").get<size_t>()), {}); });
}
} // namespace sc
