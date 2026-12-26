// Lengths, distances and angles between what the finger touches. As GLGizmoMeasure of the desktop, whose mathematics these are, with
// what suits a finger: the nearest thing on the screen counts, the lines inside a rounded surface do not, and the wall of a hole
// gives its diameter.
#include "util.hpp"

#include <unordered_set>

#include "libslic3r/Geometry/Circle.hpp"
#include "libslic3r/Measure.hpp"

namespace sc {
using Measure::SurfaceFeature;
using Type = Measure::SurfaceFeatureType;

namespace {
constexpr double SOFT  = 0.94;               // cosine: below 20 degrees between two facets, the surface is round
constexpr double REACH = 14.;                // of a finger, in points of the screen
constexpr size_t MOST_FACETS = 200000;       // of a round wall
const ColorRGBA  COLORS[] = {{0.98f, 0.55f, 0.10f, 1.f}, {0.20f, 0.62f, 1.f, 1.f}};
const ColorRGBA  BETWEEN(0.93f, 0.22f, 0.55f, 1.f);

double from_segment(const Vec2d &p, const Vec2d &a, const Vec2d &b)
{
    const Vec2d  way = b - a;
    const double k   = way.squaredNorm() < 1e-12 ? 0. : std::clamp((p - a).dot(way) / way.squaredNorm(), 0., 1.);
    return (a + k * way - p).norm();
}

Vec3d on_segment(const Vec3d &p, const Vec3d &a, const Vec3d &b)
{
    const Vec3d way = b - a;
    return a + (way.squaredNorm() < 1e-12 ? 0. : std::clamp((p - a).dot(way) / way.squaredNorm(), 0., 1.)) * way;
}

Vec3d on_circle(const Vec3d &p, const Vec3d &center, const Vec3d &axis, double radius)
{
    Vec3d out = p - center;
    out -= out.dot(axis) * axis;
    if (out.norm() < 1e-9) out = Measure::get_one_point_in_plane(center, axis) - center;
    return center + radius * out.normalized();
}
} // namespace

// A part as it stands on the plate, turned and stretched, around its own origin.
struct Engine::Solid
{
    std::shared_ptr<const TriangleMesh> source;
    Matrix3d                            way;
    TriangleMesh                        mesh;
    std::vector<Vec3i32>                beside; // the facets next to each one
    std::vector<Vec3f>                  normals;
    std::unique_ptr<Measure::Measuring> planes;

    Solid(std::shared_ptr<const TriangleMesh> from, const Matrix3d &matrix) : source(std::move(from)), way(matrix), mesh(*source)
    {
        Transform3d turned = Transform3d::Identity();
        turned.linear()    = way;
        mesh.transform(turned, true);
        beside  = its_face_neighbors(mesh.its);
        normals = its_face_normals(mesh.its);
        planes  = std::make_unique<Measure::Measuring>(mesh.its);
    }

    Vec3d corner(int facet, int i) const { return mesh.its.vertices[size_t(mesh.its.indices[size_t(facet)][i])].cast<double>(); }
    int   plane_of(int facet) const
    {
        const auto plane = planes->get_feature(size_t(facet), Vec3d::Zero(), Transform3d::Identity(), true);
        return std::get<0>(plane->get_plane());
    }

    struct Wall
    {
        Vec3d  center, axis;
        double radius;
        bool   ball;
    };
    // Where the surface folds around one of its flat areas.
    struct Side
    {
        Vec3d a, b;
        bool  soft;
    };
    std::vector<Side> outline(int plane) const
    {
        const std::vector<int> &facets = planes->get_plane_triangle_indices(plane);
        std::vector<Side>       sides;
        for (const int facet : facets)
            for (int i = 0; i < 3; ++i) {
                const int other = beside[size_t(facet)][i];
                if (other >= 0 && std::binary_search(facets.begin(), facets.end(), other)) continue;
                sides.push_back({corner(facet, i), corner(facet, (i + 1) % 3), other >= 0 && normals[size_t(facet)].dot(normals[size_t(other)]) > SOFT});
            }
        return sides;
    }

    // The ball this facet is a part of, from the facets around.
    std::optional<Wall> ball(int facet) const
    {
        std::vector<int>        found{facet};
        std::unordered_set<int> seen{facet};
        for (size_t i = 0; i < found.size() && found.size() < 80; ++i)
            for (const int next : beside[size_t(found[i])])
                if (next >= 0 && normals[size_t(next)].dot(normals[size_t(found[i])]) > SOFT && seen.insert(next).second) found.push_back(next);
        if (found.size() < 20) return std::nullopt;
        // |p|^2 = 2 p.c + r^2 - |c|^2, from a point of it to keep the numbers small
        const Vec3d     from = corner(facet, 0);
        Eigen::MatrixXd points(found.size() * 3, 4);
        Eigen::VectorXd squares(found.size() * 3);
        for (size_t i = 0; i < found.size() * 3; ++i) {
            const Vec3d p     = corner(found[i / 3], int(i % 3)) - from;
            points.row(long(i)) << 2. * p.x(), 2. * p.y(), 2. * p.z(), 1.;
            squares[long(i)] = p.squaredNorm();
        }
        const Eigen::Vector4d fit    = points.colPivHouseholderQr().solve(squares);
        const Vec3d           center = fit.head<3>();
        const double          radius = std::sqrt(std::max(0., fit[3] + center.squaredNorm()));
        if (!(radius > 0.05 && radius < 10000.)) return std::nullopt;
        for (const int f : found) {
            Vec3d middle = Vec3d::Zero();
            for (int i = 0; i < 3; ++i) {
                const Vec3d p = corner(f, i) - from - center;
                if (std::abs(p.norm() - radius) > std::max(0.003, radius * 0.001)) return std::nullopt;
                middle += p / 3.;
            }
            if (std::abs(middle.normalized().dot(normals[size_t(f)].cast<double>())) < 0.998) return std::nullopt;
        }
        return Wall{from + center, normals[size_t(facet)].cast<double>(), radius, true};
    }

    // The cylinder this facet is a part of: a hole, a pin, a rounded corner. Or the ball.
    std::optional<Wall> wall(int facet) const
    {
        const Vec3f       first = normals[size_t(facet)];
        std::vector<Vec3f> axes;
        for (const int same : planes->get_plane_triangle_indices(plane_of(facet)))
            for (const int other : beside[size_t(same)]) {
                if (other < 0 || normals[size_t(other)].dot(first) <= SOFT) continue;
                const Vec3f axis = first.cross(normals[size_t(other)]);
                if (axis.norm() < 1e-3f) continue;
                if (std::none_of(axes.begin(), axes.end(), [&](const Vec3f &a) { return std::abs(a.dot(axis.normalized())) > 0.999f; })) axes.push_back(axis.normalized());
            }
        if (axes.size() > 1)
            if (auto round = ball(facet)) return round;
        std::optional<Wall> best;
        size_t              most = 0;
        for (const Vec3f &axis : axes) {
            std::vector<int>        found{facet};
            std::unordered_set<int> seen{facet};
            for (size_t i = 0; i < found.size() && found.size() < MOST_FACETS; ++i)
                for (const int next : beside[size_t(found[i])])
                    if (next >= 0 && std::abs(normals[size_t(next)].dot(axis)) < 0.01f && normals[size_t(next)].dot(normals[size_t(found[i])]) > SOFT && seen.insert(next).second)
                        found.push_back(next);
            if (found.size() <= most) continue;
            const Vec3d up = axis.cast<double>(), across = up.cross(first.cast<double>()).normalized(), out = across.cross(up);
            Vec2ds      points;
            double      low = std::numeric_limits<double>::max(), high = -low, widest = 1.;
            for (const int f : found) {
                widest = std::min(widest, double(normals[size_t(f)].dot(first)));
                for (int i = 0; i < 3; ++i) {
                    const Vec3d p = corner(f, i);
                    points.emplace_back(p.dot(out), p.dot(across));
                    low  = std::min(low, p.dot(up));
                    high = std::max(high, p.dot(up));
                }
            }
            if (widest > 0.8) continue; // less than 37 degrees of it: that could be anything
            const Geometry::Circled circle = Geometry::circle_taubin_newton(points);
            const double            limit  = std::max(0.02, circle.radius * 0.01);
            if (!(circle.radius > 0.) || std::any_of(points.begin(), points.end(), [&](const Vec2d &p) { return std::abs((p - circle.center).norm() - circle.radius) > limit; })) continue;
            best = Wall{circle.center.x() * out + circle.center.y() * across + (low + high) / 2. * up, up, circle.radius, false};
            most = found.size();
        }
        return best;
    }
};

std::shared_ptr<const Engine::Solid> Engine::solid_of(const ModelInstance &instance, const ModelVolume &volume)
{
    const std::shared_ptr<const TriangleMesh> mesh = volume.mesh_ptr();
    const Matrix3d                            way  = (instance.get_matrix() * volume.get_matrix()).linear();
    for (const auto &known : m_solids)
        if (known->source == mesh && known->way.isApprox(way, 1e-9)) return known;
    if (m_solids.size() >= 4) m_solids.erase(m_solids.begin());
    m_solids.push_back(std::make_shared<Solid>(mesh, way));
    return m_solids.back();
}

namespace {
// What was touched: of which part, near which point of its mesh.
struct Touched
{
    size_t      instance, volume;
    int         facet;
    Vec3d       at;
    std::string kind; // corner, point, edge, circle, wall, ball, face
};

Touched touched(const json &j) { return {j.at("instance"), j.at("volume"), j.at("facet"), to_vec3(j.at("at")), j.at("kind")}; }

struct Found
{
    SurfaceFeature feature; // on the plate
    json           about;
    std::vector<int> facets;    // of a face
    double           ball = 0.; // its radius
};

SurfaceFeature moved(SurfaceFeature feature, const Vec3d &by)
{
    feature.translate(by);
    return feature;
}
} // namespace

// What the finger is on, or nothing. {x, y: pixels, density: of these, free: the very point, not what is around}
json Engine::touch_measure(const json &args)
{
    const double density = args.value("density", 1.), x = args.at("x"), y = args.at("y");
    const Vec2d  finger(x, y);
    std::vector<Pick> hits;
    Pick              under;
    const bool        on_it = view.pick(x, y, under);
    if (on_it) hits.push_back(under);
    for (const double ring : {REACH / 2., REACH})
        for (int i = 0; i < 8; ++i) {
            Pick hit;
            if (view.pick(x + ring * density * std::cos(i * PI / 4.), y + ring * density * std::sin(i * PI / 4.), hit)) hits.push_back(hit);
        }
    if (hits.empty()) return nullptr;

    auto touch = [this](const Pick &pick, const char *kind, const Vec3d &there) {
        const Transform3d world = instance_by_id(pick.instance_id)->get_matrix() * volume_by_id(pick.volume_id)->get_matrix();
        return json{{"instance", pick.instance_id}, {"volume", pick.volume_id}, {"facet", pick.facet}, {"at", to_json(world.inverse() * there)}, {"kind", kind}};
    };
    if (args.value("free", false)) return on_it ? touch(under, "point", under.hit) : json(nullptr);

    const Camera camera = view.camera();
    json         best;
    double       nearest = REACH * density;
    std::set<std::tuple<size_t, size_t, int>> done;
    for (const Pick &hit : hits) {
        const ModelInstance &instance = *instance_by_id(hit.instance_id);
        const ModelVolume   &volume   = *volume_by_id(hit.volume_id);
        const auto           solid    = solid_of(instance, volume);
        const int            plane    = solid->plane_of(hit.facet);
        if (!done.insert({hit.instance_id, hit.volume_id, plane}).second) continue;
        const Vec3d  origin  = (instance.get_matrix() * volume.get_matrix()).translation();
        const Vec3d  from    = hit.hit - origin;
        const double beside  = on_it && under.instance_id == hit.instance_id && under.volume_id == hit.volume_id && solid->plane_of(under.facet) == plane ? 0. : 2. * density;
        auto         propose = [&](const char *kind, const Vec3d &there, double distance) {
            if (distance > REACH * density || distance + beside >= nearest) return;
            nearest = distance + beside;
            best    = touch(hit, kind, origin + there);
        };
        auto on_screen = [&](const Vec3d &p) {
            Vec2d pixel(1e9, 1e9);
            camera.project(origin + p, pixel);
            return pixel;
        };
        std::optional<std::vector<Solid::Side>> sides; // only needed when something is close
        auto side_at = [&](const Vec3d &p) {
            if (!sides) sides = solid->outline(plane);
            const Solid::Side *closest = nullptr;
            double             gap     = std::numeric_limits<double>::max();
            for (const Solid::Side &side : *sides)
                if (const double d = (on_segment(p, side.a, side.b) - p).norm(); d < gap) {
                    gap     = d;
                    closest = &side;
                }
            return std::make_pair(closest, gap);
        };
        for (const SurfaceFeature &feature : solid->planes->get_plane_features(unsigned(plane))) {
            if (feature.get_type() == Type::Edge) {
                const auto [a, b] = feature.get_edge();
                const Vec2d  pa = on_screen(a), pb = on_screen(b);
                const double distance = from_segment(finger, pa, pb);
                if (distance > REACH * density) continue;
                // The point of the edge that is under the finger, as far as its ends allow.
                const double k     = (pb - pa).squaredNorm() < 1e-9 ? 0. : std::clamp((finger - pa).dot(pb - pa) / (pb - pa).squaredNorm(), 0., 1.);
                const Vec3d  there = a + k * (b - a);
                const auto   side  = side_at((a + b) / 2.);
                if (side.first == nullptr || side.first->soft) continue;
                propose("edge", there, distance);
                for (const auto &[end, pixel] : {std::make_pair(a, pa), std::make_pair(b, pb)})
                    propose("corner", end, (pixel - finger).norm() - 8. * density); // an end is on its edge: it has to win
            } else if (feature.get_type() == Type::Circle) {
                const auto [center, radius, axis] = feature.get_circle();
                Vec2d  before   = on_screen(on_circle(from, center, axis, radius));
                double distance = std::numeric_limits<double>::max();
                Vec3d  there    = Vec3d::Zero();
                const Vec3d first = on_circle(from, center, axis, radius) - center;
                for (int i = 1; i <= 72; ++i) {
                    const Vec3d p     = center + Eigen::AngleAxisd(i * PI / 36., axis) * first;
                    const Vec2d pixel = on_screen(p);
                    if (const double d = from_segment(finger, before, pixel); d < distance) {
                        distance = d;
                        there    = p;
                    }
                    before = pixel;
                }
                if (distance > REACH * density) continue;
                if (side_at(there).second > std::max(0.2, radius * 0.08)) continue; // the part of the circle that is not there
                propose("circle", there, distance);
            }
        }
    }
    if (!best.is_null() || !on_it) return best;

    const auto solid = solid_of(*instance_by_id(under.instance_id), *volume_by_id(under.volume_id));
    if (const auto wall = solid->wall(under.facet)) return touch(under, wall->ball ? "ball" : "wall", under.hit);
    const std::vector<Solid::Side> sides = solid->outline(solid->plane_of(under.facet));
    const bool round = std::any_of(sides.begin(), sides.end(), [](const Solid::Side &side) { return side.soft; });
    return touch(under, round ? "point" : "face", under.hit);
}

// {touches: one or two, density}: what they are, what is between them, and shows it. No touch: hides it.
json Engine::measure(const json &args)
{
    set_overlay(nullptr);
    if (args.value("touches", json::array()).empty()) {
        m_solids.clear();
        return nullptr;
    }
    const double density = args.value("density", 1.);

    auto find = [this](const Touched &touch) -> std::optional<Found> {
        const ModelInstance *instance;
        const ModelVolume   *volume;
        try {
            instance = instance_by_id(touch.instance);
            volume   = volume_by_id(touch.volume);
        } catch (const UserError &) {
            return std::nullopt;
        }
        if (volume->get_object() != instance->get_object() || touch.facet < 0 || size_t(touch.facet) >= volume->mesh().its.indices.size()) return std::nullopt;
        const auto  solid  = solid_of(*instance, *volume);
        const Vec3d origin = (instance->get_matrix() * volume->get_matrix()).translation(), at = solid->way * touch.at;
        json        about{{"kind", touch.kind}, {"instance", touch.instance}, {"volume", touch.volume}, {"facet", touch.facet}, {"at", to_json(touch.at)}};
        if (touch.kind == "corner" || touch.kind == "point") {
            about["point"] = to_json(origin + at);
            return Found{SurfaceFeature(origin + at), about, {}};
        }
        if (touch.kind == "wall" || touch.kind == "ball") {
            const auto wall = solid->wall(touch.facet);
            if (!wall || wall->ball != (touch.kind == "ball")) return std::nullopt;
            // Of a cylinder, as high as the finger.
            const Vec3d center = origin + wall->center + (wall->ball ? 0. : (at - wall->center).dot(wall->axis)) * wall->axis;
            about["diameter"]  = 2. * wall->radius;
            about["center"]    = to_json(center);
            about["hollow"]    = (solid->corner(touch.facet, 0) - wall->center).dot(solid->normals[size_t(touch.facet)].cast<double>()) < 0.;
            return Found{wall->ball ? SurfaceFeature(center) : SurfaceFeature(Type::Circle, center, wall->axis, std::nullopt, wall->radius), about, {}, wall->ball ? wall->radius : 0.};
        }
        const int             plane = solid->plane_of(touch.facet);
        const auto           &all   = solid->planes->get_plane_features(unsigned(plane));
        const SurfaceFeature *best  = nullptr;
        double                gap   = std::numeric_limits<double>::max();
        for (const SurfaceFeature &feature : all) {
            double away = std::numeric_limits<double>::max();
            if (touch.kind == "face" && feature.get_type() == Type::Plane) away = 0.;
            if (touch.kind == "edge" && feature.get_type() == Type::Edge) away = (on_segment(at, feature.get_edge().first, feature.get_edge().second) - at).norm();
            if (touch.kind == "circle" && feature.get_type() == Type::Circle) {
                const auto [center, radius, axis] = feature.get_circle();
                away                              = (on_circle(at, center, axis, radius) - at).norm();
            }
            if (away < gap) {
                gap  = away;
                best = &feature;
            }
        }
        if (best == nullptr) return std::nullopt;
        Found found{moved(*best, origin), about, {}};
        if (touch.kind == "edge") {
            const auto [a, b]     = found.feature.get_edge();
            found.about["length"] = (b - a).norm();
            found.about["from"]   = to_json(a);
            found.about["to"]     = to_json(b);
        } else if (touch.kind == "circle") {
            const auto [center, radius, axis] = found.feature.get_circle();
            found.about["diameter"]           = 2. * radius;
            found.about["center"]             = to_json(center);
        } else {
            const auto [index, normal, center] = found.feature.get_plane();
            found.facets                       = solid->planes->get_plane_triangle_indices(plane);
            double area                        = 0.;
            for (const int facet : found.facets) area += (solid->corner(facet, 1) - solid->corner(facet, 0)).cross(solid->corner(facet, 2) - solid->corner(facet, 0)).norm() / 2.;
            found.about["area"]  = area;
            found.about["slope"] = degrees(std::acos(std::min(1., std::abs(normal.z())))); // 0: as the plate
            found.about["down"]  = normal.z() < -1e-6;
            found.about["point"] = to_json(center);
            auto features        = std::make_shared<std::vector<SurfaceFeature>>();
            for (const SurfaceFeature &feature : all) features->push_back(moved(feature, origin));
            found.feature.world_plane_features = features;
        }
        return found;
    };

    json                   reply{{"features", json::array()}, {"touches", json::array()}};
    std::vector<Touched>   touches;
    std::vector<Found>     found;
    // Those that are no longer there are left out, and what is touched twice counts once.
    for (const json &j : args["touches"]) {
        const Touched touch = touched(j);
        auto          feature = find(touch);
        if (!feature || touches.size() == 2 || (touches.size() == 1 && found[0].feature == feature->feature)) continue;
        reply["features"].push_back(feature->about);
        reply["touches"].push_back(j);
        touches.push_back(touch);
        found.push_back(std::move(*feature));
    }
    auto between = [](const std::vector<Found> &pair) -> std::optional<Measure::MeasurementResult> {
        if (pair.size() != 2) return std::nullopt;
        return Measure::get_measurement(pair[0].feature, pair[1].feature, true);
    };
    // Between two circles, these are their centres.
    auto line = [](const Measure::MeasurementResult &m) { return m.distance_strict ? m.distance_strict : m.distance_infinite; };
    if (const auto result = between(found)) {
        const auto direct = line(*result);
        if (direct) {
            reply["distance"] = direct->dist;
            const Vec3d delta = direct->to - direct->from;
            reply["delta"]    = {std::abs(delta.x()), std::abs(delta.y()), std::abs(delta.z())};
        }
        if (result->distance_infinite && direct && std::abs(result->distance_infinite->dist - direct->dist) > EPSILON) reply["perpendicular"] = result->distance_infinite->dist;
        if (result->angle && result->angle->angle > 1e-6) reply["angle"] = degrees(result->angle->angle);
        if (found[0].feature.get_type() == Type::Circle && found[1].feature.get_type() == Type::Circle) {
            const auto [c0, r0, n0] = found[0].feature.get_circle();
            const auto [c1, r1, n1] = found[1].feature.get_circle();
            if (Measure::are_parallel(n0, n1)) reply["axes"] = ((c1 - c0) - (c1 - c0).dot(n0) * n0).norm();
            else reply["angle"] = degrees(std::acos(std::min(1., std::abs(n0.dot(n1)))));
        }
    }

    set_overlay([this, touches, find, between, line, density] {
        static const auto rod  = std::make_shared<const indexed_triangle_set>([] {
            indexed_triangle_set mesh = its_make_cylinder(1., 1., PI / 8.);
            its_translate(mesh, Vec3f(0.f, 0.f, -0.5f));
            return mesh;
        }());
        static const auto ball = std::make_shared<const indexed_triangle_set>(its_make_sphere(1., PI / 10.));
        std::vector<View::Mark> marks;
        auto dot  = [&](const Vec3d &at, double size, const ColorRGBA &color) { marks.push_back({ball, Geometry::translation_transform(at), color, Vec3d::Constant(size * density)}); };
        auto draw = [&](const Vec3d &a, const Vec3d &b, double width, const ColorRGBA &color) {
            const double length = (b - a).norm();
            if (length < 1e-6) return;
            Transform3d world = Geometry::translation_transform((a + b) / 2.);
            world.rotate(Eigen::Quaterniond::FromTwoVectors(Vec3d::UnitZ(), b - a));
            world.scale(Vec3d(1., 1., length));
            marks.push_back({rod, world, color, Vec3d(width * density, width * density, 0.)});
        };
        auto ring = [&](const Vec3d &center, const Vec3d &axis, double radius, const ColorRGBA &color) {
            const Vec3d out = on_circle(center, center, axis, radius) - center;
            for (int i = 0; i < 48; ++i) draw(center + Eigen::AngleAxisd(i * PI / 24., axis) * out, center + Eigen::AngleAxisd((i + 1) * PI / 24., axis) * out, 2.4, color);
        };
        std::vector<Found> all;
        for (const Touched &touch : touches) {
            auto feature = find(touch);
            if (!feature) throw UserError(tr("This object is no longer there."));
            const ColorRGBA &color = COLORS[all.size()];
            switch (feature->feature.get_type()) {
            case Type::Point:
                dot(feature->feature.get_point(), feature->ball > 0. ? 4. : 5.5, color);
                if (feature->ball > 0.)
                    for (const Vec3d &axis : {Vec3d(Vec3d::UnitZ()), Vec3d(Vec3d::UnitX()), Vec3d(Vec3d::UnitY())}) ring(feature->feature.get_point(), axis, feature->ball, color);
                break;
            case Type::Edge: draw(feature->feature.get_edge().first, feature->feature.get_edge().second, 2.4, color); break;
            case Type::Circle: {
                const auto [center, radius, axis] = feature->feature.get_circle();
                ring(center, axis, radius, color);
                dot(center, 4., color);
                break;
            }
            default: {
                const ModelInstance &instance = *instance_by_id(touch.instance);
                const ModelVolume   &volume   = *volume_by_id(touch.volume);
                const auto           solid    = solid_of(instance, volume);
                auto                 face     = std::make_shared<indexed_triangle_set>();
                for (const int facet : feature->facets) {
                    const int   first = int(face->vertices.size());
                    const Vec3f lift  = solid->normals[size_t(facet)] * 0.03f;
                    for (int i = 0; i < 3; ++i) face->vertices.push_back(solid->corner(facet, i).cast<float>() + lift);
                    face->indices.emplace_back(first, first + 1, first + 2);
                }
                marks.push_back({face, Geometry::translation_transform((instance.get_matrix() * volume.get_matrix()).translation()), ColorRGBA(color.r(), color.g(), color.b(), 0.75f)});
            }
            }
            all.push_back(std::move(*feature));
        }
        if (const auto result = between(all))
            if (const auto direct = line(*result); direct && direct->dist > 1e-3) {
                draw(direct->from, direct->to, 1.6, BETWEEN);
                dot(direct->from, 3.2, BETWEEN);
                dot(direct->to, 3.2, BETWEEN);
            }
        view.set_marks(std::move(marks));
    });
    return reply;
}

void Engine::register_measure()
{
    m_methods["measure.touch"] = [this](const json &a) { return touch_measure(a); };
    m_methods["measure"]       = [this](const json &a) { return measure(a); };
}
} // namespace sc
