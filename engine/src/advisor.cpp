// The best way to print an object: which side down, and what each choice costs.
// The geometry finds the postures worth a try, then real slicings compare them.
#include "util.hpp"
#include "workers.hpp"

#include <chrono>
#include <functional>
#include <optional>

#include <boost/filesystem.hpp>
#include <tbb/parallel_for.h>

#include "libslic3r/ClipperUtils.hpp"
#include "libslic3r/Geometry.hpp"
#include "libslic3r/Layer.hpp"
#include "libslic3r/Geometry/ConvexHull.hpp"
#include "libslic3r/Tesselate.hpp"

namespace fs = boost::filesystem;

namespace sc {
namespace {
// In mm, or mm².
constexpr double FIRST_LAYER   = 0.25; // what is this close to the plate rests on it
constexpr double TOO_LOW       = 0.8;  // no support fits under an overhang this low, and it prints well without
constexpr double SMALL_CEILING = 8.;   // the top of a hole this low closes by itself
constexpr double HANGING       = 60.;  // an object with more than this hanging needs supports
constexpr double EDGE          = 2.;   // on less than this, it stands on an edge or a corner
constexpr double BRIDGE        = 30.;  // from one wall to the other: a flat ceiling this wide is printed in the air
constexpr float  FLAT          = 0.985f;
constexpr size_t SAMPLES       = 12000;
const ColorRGBA  SUPPORT_COLOR(0.36f, 0.80f, 0.47f, 1.f);

// The smallest rectangle around points. MinAreaBoundigBox crashes when they are all at the same place, or in line.
struct SmallestBox
{
    Vec2d  size  = Vec2d::Zero(); // mm, the longest side first
    double angle = 0.;            // of one of its sides
};

SmallestBox smallest_box(Points points)
{
    SmallestBox   best;
    const Polygon hull = Geometry::convex_hull(std::move(points));
    double        least = std::numeric_limits<double>::max();
    for (size_t i = 0; i < hull.points.size(); ++i) {
        const Vec2d side = (hull.points[(i + 1) % hull.points.size()] - hull.points[i]).cast<double>();
        if (side.squaredNorm() < 1.) continue;
        const Vec2d along = side.normalized(), across(-along.y(), along.x());
        Vec2d       low = Vec2d::Constant(std::numeric_limits<double>::max()), high = -low;
        for (const Point &point : hull.points) {
            const Vec2d at = point.cast<double>(), seen(at.dot(along), at.dot(across));
            low  = low.cwiseMin(seen);
            high = high.cwiseMax(seen);
        }
        const Vec2d size = (high - low) * SCALING_FACTOR;
        if (size.x() * size.y() >= least) continue;
        least = size.x() * size.y();
        best  = {Vec2d(size.maxCoeff(), size.minCoeff()), std::atan2(along.y(), along.x())};
    }
    return best;
}

struct Side
{
    Vec3f  normal;
    double area;
};

// The flat sides, or nearly so, the largest first. Each one with the normal of its largest triangle: an average would
// not lie flat on the plate.
class Sides
{
public:
    void add(const Vec3f &normal, double area)
    {
        const std::array<int, 3> key{int(std::lround(normal.x() * 60.f)), int(std::lround(normal.y() * 60.f)), int(std::lround(normal.z() * 60.f))};
        auto                    &side = m_sides[key];
        side.area += area;
        if (area > side.largest) {
            side.largest = area;
            side.normal  = normal;
        }
    }

    std::vector<Side> largest(size_t count) const
    {
        std::vector<Side> list;
        for (const auto &[key, side] : m_sides) list.push_back({side.normal, side.area});
        std::stable_sort(list.begin(), list.end(), [](const Side &a, const Side &b) { return a.area > b.area; });
        if (list.size() > count) list.resize(count);
        return list;
    }

private:
    struct Known
    {
        Vec3f  normal  = Vec3f::Zero();
        double largest = 0., area = 0.;
    };
    std::map<std::array<int, 3>, Known> m_sides;
};

struct Posture
{
    Vec3d  up      = Vec3d::UnitZ();
    double height  = 0., width = 0., depth = 0.;
    double contact = 0.; // on the plate
    double base    = 0.; // the smallest width of what is on the plate
    double hanging = 0.; // seen from below, without the ceilings that close by themselves
    double bridged = 0.; // those that close from one wall to the other
    double support = 0.; // the space below, down to the plate or the object
    double scars   = 0.; // the supports that would stand on the object itself
    double shallow = 0.; // gentle slopes, where the layers show
    bool   fits    = true;
    bool   diagonal = false; // the only way to fit
    bool   spun    = false; // the side it already rests on, turned to fit
    double cost    = 0.; // see weigh()
    double risk    = 0.;

    bool needs_supports() const { return hanging > HANGING || contact < EDGE; }

    bool same_as(const Posture &other) const
    {
        auto close = [](double a, double b, double least) { return std::abs(a - b) <= std::max(least, std::max(a, b) * 0.04); };
        return close(height, other.height, 0.1) && close(contact, other.contact, 2.) && close(hanging, other.hanging, 4.) && close(support, other.support, 40.) &&
               close(shallow, other.shallow, 20.);
    }
};

// The solid parts of an object, turned and scaled as they are on the plate.
class Shape
{
public:
    Shape(const ModelObject &object, const ModelInstance &instance, View &view)
    {
        double total = 0.;
        for (const ModelVolume *volume : object.volumes) {
            if (!volume->is_model_part()) continue;
            const Transform3d           world = instance.get_matrix_no_offset() * volume->get_matrix();
            const indexed_triangle_set &its   = volume->mesh().its;
            m_parts.push_back({volume, view.ray_to(volume->mesh_ptr().get()), world.inverse(), &its});
            const int   first  = int(m_points.size());
            const float inside = world.linear().determinant() < 0. ? -1.f : 1.f;
            for (const stl_vertex &p : its.vertices) m_points.push_back((world * p.cast<double>()).cast<float>());
            for (size_t i = 0; i < its.indices.size(); ++i) {
                const Vec3i32 at     = its.indices[i] + Vec3i32(first, first, first);
                const Vec3f   across = (m_points[at.y()] - m_points[at.x()]).cross(m_points[at.z()] - m_points[at.x()]) * inside;
                const float   length = across.norm();
                if (!(length > 1e-9f)) continue;
                m_facets.push_back({across / length, length / 2.f, at, int(m_parts.size()) - 1, int(i)});
                total += length / 2.f;
            }
        }
        // Points spread evenly over the surface: large triangles get several, small ones share.
        m_sample_area = std::max(1e-6, total / double(SAMPLES));
        double   due  = m_sample_area / 2.;
        uint32_t n    = 0;
        for (const Facet &facet : m_facets)
            for (due += facet.area; due >= m_sample_area; due -= m_sample_area) {
                // A sequence without gaps nor heaps, folded into the triangle.
                ++n;
                float a = std::fmod(0.7548776662f * float(n % 1000003), 1.f), b = std::fmod(0.5698402910f * float(n % 1000003), 1.f);
                if (a + b > 1.f) { a = 1.f - a; b = 1.f - b; }
                const Vec3f &p = m_points[facet.corners.x()], &q = m_points[facet.corners.y()], &r = m_points[facet.corners.z()];
                m_samples.push_back({p + (q - p) * a + (r - p) * b, facet.normal});
            }
    }

    // The directions worth pointing up, the present one first.
    std::vector<Vec3d> directions()
    {
        const indexed_triangle_set hull = its_convex_hull(m_points);
        if (!hull.vertices.empty()) m_outline = hull.vertices;

        std::vector<Vec3d> list{Vec3d::UnitZ()};
        auto add = [&list](const Vec3d &up) {
            if (std::none_of(list.begin(), list.end(), [&](const Vec3d &known) { return known.dot(up) > 0.9998; })) list.push_back(up);
        };
        Sides own, outer;
        for (const Facet &facet : m_facets) own.add(facet.normal, facet.area);
        for (const stl_triangle_vertex_indices &corners : hull.indices) {
            const Vec3f across = (hull.vertices[corners.y()] - hull.vertices[corners.x()]).cross(hull.vertices[corners.z()] - hull.vertices[corners.x()]);
            if (across.norm() > 1e-6f) outer.add(across.normalized(), across.norm() / 2.f);
        }
        for (const Side &side : outer.largest(16)) add(-side.normal.cast<double>().normalized());
        for (const Side &side : own.largest(10)) add(-side.normal.cast<double>().normalized());
        for (int x = -1; x <= 1; ++x)
            for (int y = -1; y <= 1; ++y)
                for (int z = -1; z <= 1; ++z)
                    if (const int count = std::abs(x) + std::abs(y) + std::abs(z); count == 1 || count == 2) add(Vec3d(x, y, z).normalized());
        return list;
    }

    // threshold: the steepest overhang that needs a support, in degrees from the horizontal.
    Posture measure(const Vec3d &direction, double threshold, const std::function<void()> &pause = [] {}) const
    {
        pause();
        Posture posture;
        posture.up     = direction;
        const Vec3f up = direction.cast<float>();
        float       low = std::numeric_limits<float>::max(), high = std::numeric_limits<float>::lowest();
        for (const Vec3f &p : m_outline.empty() ? m_points : m_outline) {
            const float z = p.dot(up);
            low  = std::min(low, z);
            high = std::max(high, z);
        }
        posture.height = double(high) - double(low);

        // Seen from above.
        const Matrix3f flat = Eigen::Quaternionf().setFromTwoVectors(up, Vec3f::UnitZ()).toRotationMatrix();
        auto           seen = [&flat](const Vec3f &p) { const Vec3f q = flat * p; return Point::new_scale(q.x(), q.y()); };
        auto           box  = [](Points points) { return smallest_box(std::move(points)).size; };
        Points outline;
        for (const Vec3f &p : m_outline.empty() ? m_points : m_outline) outline.push_back(seen(p));
        const Vec2d size = box(outline);
        posture.width    = size.x();
        posture.depth    = size.y();

        Points      resting;
        const float near_plate = low + float(FIRST_LAYER);
        for (const Facet &facet : m_facets) {
            const float facing = facet.normal.dot(up);
            if (facing > 0.9703f && facing < 0.9997f) posture.shallow += facet.area; // from 1.4 to 14 degrees, as the desktop
            if (facing > -0.9f) continue;
            const Vec3f &p = m_points[facet.corners.x()], &q = m_points[facet.corners.y()], &r = m_points[facet.corners.z()];
            if (std::max({p.dot(up), q.dot(up), r.dot(up)}) > near_plate) continue;
            posture.contact -= double(facet.area) * facing;
            for (const Vec3f &corner : {p, q, r}) resting.push_back(seen(corner));
        }
        posture.base = box(resting).y();

        const float steep = -float(std::cos(radians(threshold)));
        const Vec3d down  = -direction;
        size_t      seen_from_below = 0;
        for (const Sample &sample : m_samples) {
            const float facing = sample.normal.dot(up);
            if (facing > steep) continue;
            if (++seen_from_below % 64 == 0) pause();
            const double above = double(sample.at.dot(up)) - low;
            if (above < TOO_LOW) continue;
            const auto [gap, on_object] = space_below(sample.at.cast<double>(), down, above);
            if (gap < 0.3 || (on_object && gap < SMALL_CEILING)) continue;
            const double area = m_sample_area * -facing;
            if (facing < -FLAT && between_walls(sample.at.cast<double>(), direction)) {
                posture.bridged += area;
                continue;
            }
            posture.hanging += area;
            posture.support += area * gap;
            if (on_object) posture.scars += area;
        }
        return posture;
    }

    // The ceilings that hold by themselves, painted as places without supports: one painting for each part of the object, if it has any.
    std::map<const ModelVolume *, std::unique_ptr<TriangleSelector>> bridges() const
    {
        const Vec3f up  = Vec3f::UnitZ();
        float       low = std::numeric_limits<float>::max();
        for (const Vec3f &p : m_points) low = std::min(low, p.z());
        std::vector<char> found(m_facets.size(), 0);
        tbb::parallel_for(size_t(0), m_facets.size(), [&](size_t n) {
            const Facet &facet = m_facets[n];
            if (facet.normal.dot(up) > -FLAT) return;
            const Vec3f &p = m_points[facet.corners.x()], &q = m_points[facet.corners.y()], &r = m_points[facet.corners.z()];
            if (std::min({p.z(), q.z(), r.z()}) - low < TOO_LOW) return;
            // Many places in a large triangle, and never on its sides.
            const int steps = std::clamp(int(std::max({(q - p).norm(), (r - q).norm(), (p - r).norm()}) / 4.f), 1, 16);
            for (int i = 0; i <= steps; ++i)
                for (int j = 0; i + j <= steps; ++j) {
                    const float a = 0.02f + 0.94f * float(i) / float(steps), b = 0.02f + 0.94f * float(j) / float(steps);
                    if (!between_walls((p + (q - p) * a + (r - p) * b).cast<double>(), up.cast<double>())) return;
                }
            found[n] = 1;
        });
        std::map<const ModelVolume *, std::unique_ptr<TriangleSelector>> paint;
        for (size_t n = 0; n < m_facets.size(); ++n) {
            if (found[n] == 0) continue;
            const ModelVolume *volume   = m_parts[m_facets[n].part].volume;
            auto              &selector = paint[volume];
            if (!selector) selector = std::make_unique<TriangleSelector>(volume->mesh());
            selector->set_facet(m_facets[n].index, EnforcerBlockerType::BLOCKER);
        }
        return paint;
    }

private:
    struct Part
    {
        const ModelVolume          *volume;
        View::Ray                   ray;
        Transform3d                 to_mesh;
        const indexed_triangle_set *its;
    };
    struct Facet
    {
        Vec3f   normal; // outwards
        float   area;
        Vec3i32 corners;
        int     part, index;
    };
    struct Sample
    {
        Vec3f at, normal;
    };

    // Down to the object itself, or to the plate. Nothing at all inside of another part.
    std::pair<double, bool> space_below(const Vec3d &at, const Vec3d &down, double above) const
    {
        const Vec3d from = at + down * 0.01;
        double      gap  = above;
        bool        on_object = false;
        for (const Part &part : m_parts) {
            if (!part.ray) continue;
            const Vec3d along = part.to_mesh.linear() * down;
            const auto  hit   = part.ray(part.to_mesh * from, along);
            if (!hit) continue;
            if (its_face_normal(*part.its, hit->second).cast<double>().dot(along) > 0.) return {0., true};
            if (hit->first < gap) {
                gap       = hit->first;
                on_object = true;
            }
        }
        return {gap, on_object};
    }

    // How far the object is this way. Further than the limit: the limit.
    double reach(const Vec3d &from, const Vec3d &way, double limit) const
    {
        for (const Part &part : m_parts)
            if (part.ray)
                if (const auto hit = part.ray(part.to_mesh * from, part.to_mesh.linear() * way); hit && hit->first < limit) limit = hit->first;
        return limit;
    }

    // Under a flat ceiling: a wall on either side, close enough, and the ceiling goes all the way from one to the other.
    bool between_walls(const Vec3d &at, const Vec3d &up) const
    {
        constexpr double below = 0.25, step = 1.5;
        const Vec3d      from = at - up * below, side = up.unitOrthogonal(), other = up.cross(side);
        for (int i = 0; i < 8; ++i) {
            const double angle = PI * double(i) / 8.;
            const Vec3d  way   = side * std::cos(angle) + other * std::sin(angle);
            const double ahead = reach(from, way, BRIDGE + 1.);
            if (ahead > BRIDGE) continue;
            const double behind = reach(from, -way, BRIDGE + 1.);
            if (ahead + behind > BRIDGE) continue;
            bool whole = true;
            for (double t = -behind + 0.1; whole && t < ahead; t += step) whole = reach(from + way * t, up, 1.) < below + 0.35;
            if (whole) return true;
        }
        return false;
    }

    std::vector<Part>   m_parts;
    std::vector<Vec3f>  m_points, m_outline;
    std::vector<Facet>  m_facets;
    std::vector<Sample> m_samples;
    double              m_sample_area = 1.;
};

// In minutes, more or less: printing the supports then taking them off, the layers, the marks left, and the risk to fall.
void weigh(Posture &posture, double layer_height)
{
    const double supports = posture.support * 0.12 / 480. + posture.hanging * 0.01 + posture.scars * 0.01 + posture.bridged * 0.0005;
    const double layers   = posture.height / layer_height * 0.04;
    // The larger the object, the more it needs to hold on; and nothing tall stands well on a narrow base.
    const double enough   = std::clamp(posture.width * posture.depth * 0.03, 25., 250.);
    const double grip     = std::clamp((enough - posture.contact) / enough, 0., 1.) * 12.;
    const double balance  = std::max(0., posture.height / std::max(0.5, posture.base) - 4.) * 2.;
    posture.risk          = grip + balance;
    posture.cost          = supports + layers + posture.shallow * 0.002 + posture.risk;
}

double overhang_threshold(const ModelObject &object, const DynamicPrintConfig &config)
{
    const ConfigOption *own   = object.config.option("support_threshold_angle");
    const int           angle = own == nullptr ? config.opt_int("support_threshold_angle") : own->getInt();
    return angle > 0 ? std::min(angle, 80) : 30.;
}

// The angle of the sides of an object seen from above: that of its walls when most of them agree, or else of the smallest box around it.
double straight(const ModelInstance &instance, const Points &outline)
{
    const SmallestBox box = smallest_box(outline);

    constexpr int       PARTS = 180; // of a quarter of a turn
    std::vector<double> walls(PARTS, 0.), beside(PARTS, 0.); // their size, and how far they are from the middle of their part
    double              total = 0.;
    for (const ModelVolume *volume : instance.get_object()->volumes) {
        if (!volume->is_model_part()) continue;
        const Transform3f           world = (instance.get_matrix_no_offset() * volume->get_matrix()).cast<float>();
        const indexed_triangle_set &its   = volume->mesh().its;
        for (const stl_triangle_vertex_indices &corners : its.indices) {
            const Vec3f a = world * its.vertices[corners[0]], b = world * its.vertices[corners[1]], c = world * its.vertices[corners[2]];
            const Vec3f across = (b - a).cross(c - a);
            const float size = across.norm();
            if (size < 1e-6f || std::abs(across.z()) > size * 0.02f) continue;
            const double turn = std::atan2(across.y(), across.x()) / (PI / 2.), at = (turn - std::floor(turn)) * PARTS, middle = std::floor(at + 0.5);
            const size_t part = size_t(middle) % PARTS;
            walls[part] += size;
            beside[part] += size * (at - middle);
            total += size;
        }
    }
    const int    best  = int(std::max_element(walls.begin(), walls.end()) - walls.begin());
    if (total <= 0. || walls[best] < total * 0.4) return box.angle;
    const double angle = (double(best) + beside[best] / walls[best]) / PARTS * PI / 2.;
    BoundingBox around;
    for (Point p : outline) {
        p.rotate(-angle);
        around.merge(p);
    }
    const Vec2d size = unscaled(around.size());
    return size.x() * size.y() <= box.size.x() * box.size.y() * 1.5 ? angle : box.angle;
}

// How far a rectangle has to be turned to be on the bed, in radians: the least, or the one that leaves the most room.
std::optional<double> turn_to_fit(double width, double depth, const Vec3d &room)
{
    auto spare = [&](double angle) {
        const double c = std::cos(angle), s = std::sin(angle);
        return std::min(room.x() - width * c - depth * s, room.y() - width * s - depth * c);
    };
    double best = 0.;
    for (const double angle : {0., PI / 2.})
        if (spare(angle) >= -EPSILON) return angle;
    for (int degrees = 5; degrees < 90; degrees += 5)
        if (spare(radians(degrees)) > spare(best)) best = radians(degrees);
    return spare(best) >= 0. ? std::optional<double>(best) : std::nullopt;
}

// Turns an object around until this direction points up, with its sides along those of the plate, unless it only fits another way.
void stand(ModelInstance &instance, const Vec3d &up, const Vec3d &room)
{
    auto turn = [&instance](const Eigen::Quaterniond &by) {
        const auto &placed = instance.get_transformation();
        instance.set_transformation(Geometry::Transformation(placed.get_offset_matrix() * Transform3d(by) * placed.get_matrix_no_offset()));
    };
    turn(Eigen::Quaterniond().setFromTwoVectors(up, Vec3d::UnitZ()));
    const Polygon outline = instance.get_object()->convex_hull_2d(instance.get_matrix());
    if (const double angle = std::remainder(-straight(instance, outline.points), PI / 2.); std::abs(angle) > radians(0.5))
        turn(Eigen::Quaterniond(Eigen::AngleAxisd(angle, Vec3d::UnitZ())));
    const Vec2d size = unscaled(instance.get_object()->convex_hull_2d(instance.get_matrix()).bounding_box().size());
    if (const auto angle = turn_to_fit(size.x(), size.y(), room); angle && *angle > 0.) turn(Eigen::Quaterniond(Eigen::AngleAxisd(*angle, Vec3d::UnitZ())));
    instance.get_object()->invalidate_bounding_box();
    to_bed(*instance.get_object());
}

// The supports of a sliced plate as blocks, for a picture.
indexed_triangle_set support_blocks(const Print &print)
{
    indexed_triangle_set mesh;
    for (const PrintObject *object : print.objects()) {
        const auto  &layers = object->support_layers();
        const size_t every  = layers.size() / 70 + 1;
        for (size_t i = 0; i < layers.size(); i += every) {
            const float low = float(layers[i]->bottom_z()), high = float(layers[std::min(i + every, layers.size()) - 1]->print_z);
            for (const PrintInstance &instance : object->instances())
                for (ExPolygon island : expolygons_simplify(layers[i]->support_islands, scale_(0.15))) {
                    island.translate(instance.shift);
                    for (const Polygon &ring : to_polygons(island)) {
                        const int first = int(mesh.vertices.size()), count = int(ring.points.size());
                        for (const Point &p : ring.points)
                            for (const float z : {low, high}) mesh.vertices.emplace_back(unscaled<float>(p.x()), unscaled<float>(p.y()), z);
                        for (int k = 0; k < count; ++k) {
                            const int a = first + 2 * k, b = first + 2 * ((k + 1) % count);
                            mesh.indices.emplace_back(a, b, b + 1);
                            mesh.indices.emplace_back(a, b + 1, a + 1);
                        }
                    }
                    const std::vector<Vec2f> top = triangulate_expolygon_2f(island, NORMALS_UP);
                    for (size_t k = 0; k + 2 < top.size(); k += 3) {
                        const int first = int(mesh.vertices.size());
                        for (size_t c = 0; c < 3; ++c) mesh.vertices.emplace_back(top[k + c].x(), top[k + c].y(), high);
                        mesh.indices.emplace_back(first, first + 1, first + 2);
                    }
                }
        }
    }
    return mesh;
}

// Whether the user said where the supports go. The bridges left without supports by a former plan do not count.
bool has_own_supports(const ModelObject &object, View &view)
{
    bool painted = false;
    for (const ModelVolume *volume : object.volumes) {
        if (volume->is_support_enforcer()) return true;
        painted |= volume->is_fdm_support_painted();
    }
    if (!painted || object.instances.empty()) return painted;
    const auto paint = Shape(object, *object.instances.front(), view).bridges();
    return std::any_of(object.volumes.begin(), object.volumes.end(), [&](const ModelVolume *volume) {
        const auto found = paint.find(volume);
        return found == paint.end() ? volume->is_fdm_support_painted() : !(volume->supported_facets.get_data() == found->second->serialize());
    });
}

// Returns how large they are, in mm².
double leave_bridges_free(ModelObject &object, View &view)
{
    const auto paint = Shape(object, *object.instances.front(), view).bridges();
    for (ModelVolume *volume : object.volumes)
        if (const auto found = paint.find(volume); found != paint.end())
            volume->supported_facets.set(*found->second);
        else if (volume->is_model_part())
            volume->supported_facets.reset();
    double size = 0.;
    for (const auto &[volume, selector] : paint) {
        const Transform3d world = object.instances.front()->get_matrix_no_offset() * volume->get_matrix_no_offset();
        for (const auto &[triangle, start] : selector->serialize().triangles_to_split) {
            const stl_triangle_vertex_indices &corners = volume->mesh().its.indices[triangle];
            const Vec3d a = volume->mesh().its.vertices[corners[0]].cast<double>(), b = volume->mesh().its.vertices[corners[1]].cast<double>(), c = volume->mesh().its.vertices[corners[2]].cast<double>();
            size += (world.linear() * (b - a)).cross(world.linear() * (c - a)).norm() / 2.;
        }
    }
    return size;
}
} // namespace

// {object, glance?} -> the present posture first, then those worth a try, the most promising first.
// glance: only to say something about it. Works behind everything else, and gives way to the next call: see sc_give_way().
json Engine::postures(const json &args)
{
    const bool            glance = args.value("glance", false);
    std::optional<Humble> behind;
    if (glance) behind.emplace();
    const std::function<void()> pause = [&] { if (glance && m_give_way) throw CanceledException(); };
    const ModelObject &object = *object_by_id(args.at("object").get<size_t>());
    if (object.instances.empty()) throw UserError(tr("This object is no longer there."));
    const DynamicPrintConfig &config    = m_presets->prints.get_edited_preset().config;
    const double              threshold = overhang_threshold(object, config), layer_height = std::max(0.05, config.opt_float("layer_height"));
    const Vec3d               room      = m_volume.bounding_volume().size();

    pause();
    Shape shape(object, *object.instances.front(), view);
    pause();
    const std::vector<Vec3d> directions = shape.directions();
    std::vector<Posture>     all(directions.size());
    tbb::parallel_for(size_t(0), directions.size(), [&](size_t i) {
        Posture posture = shape.measure(directions[i], threshold, pause);
        const auto turned = turn_to_fit(posture.width, posture.depth, room);
        posture.fits      = posture.height <= room.z() + EPSILON && turned;
        posture.diagonal  = turned && *turned > 0. && *turned < PI / 2.;
        weigh(posture, layer_height);
        all[i] = posture;
    });

    // How it is now is not only the side it rests on.
    Posture    now  = all.front();
    const Vec3d size = object.instance_bounding_box(0).size();
    now.fits     = size.x() <= room.x() + EPSILON && size.y() <= room.y() + EPSILON && size.z() <= room.z() + EPSILON;
    now.diagonal = false;
    all.front().spun = !now.fits;

    std::vector<Posture> kept{now};
    const bool           stands = std::any_of(all.begin(), all.end(), [](const Posture &posture) { return posture.contact >= EDGE; });
    std::stable_sort(all.begin() + (now.fits ? 1 : 0), all.end(), [](const Posture &a, const Posture &b) { return a.cost < b.cost; });
    for (size_t i = now.fits ? 1 : 0; i < all.size() && kept.size() < 9; ++i) {
        const Posture &posture = all[i];
        if (!posture.fits || (stands && posture.contact < EDGE)) continue;
        // Symmetrical objects have many equal postures.
        if (std::none_of(kept.begin() + (now.fits ? 0 : 1), kept.end(), [&](const Posture &known) { return known.same_as(posture); })) kept.push_back(posture);
    }

    json list = json::array();
    for (const Posture &posture : kept)
        list.push_back({{"up", to_json(posture.up)}, {"height", posture.height}, {"width", posture.width}, {"depth", posture.depth}, {"contact", posture.contact},
                        {"base", posture.base}, {"hanging", posture.hanging}, {"bridged", posture.bridged}, {"support", posture.support / 1000.}, {"scars", posture.scars},
                        {"shallow", posture.shallow}, {"fits", posture.fits}, {"diagonal", posture.diagonal}, {"spun", posture.spun}, {"needed", posture.needs_supports()}, {"risk", posture.risk}, {"cost", posture.cost}});
    return list;
}

// Each object whole before the next one. The nozzle needs room around those already printed: they are moved if they are too close.
void Engine::print_one_by_one()
{
    shown().config.set_key_value("print_sequence", new ConfigOptionEnum<PrintSequence>(PrintSequence::ByObject));
    const DynamicPrintConfig config = full_config();
    const double             reach = config.opt_float("extruder_clearance_radius"), low = config.opt_float("extruder_clearance_height_to_rod");
    std::vector<BoundingBoxf3> boxes;
    bool                       close = false;
    for (const ModelInstance *instance : instances_of(json::object())) {
        if (!instance->is_printable()) continue;
        const BoundingBoxf3 box = instance->get_object()->instance_bounding_box(*instance);
        BoundingBoxf3       around(box.min - Vec3d(reach, reach, 0.), box.max + Vec3d(reach, reach, 0.));
        close |= box.size().z() > low || std::any_of(boxes.begin(), boxes.end(), [&](const BoundingBoxf3 &other) { return around.intersects(other); });
        boxes.push_back(box);
    }
    if (boxes.size() < 2) throw UserError(tr("Invalid value"));
    if (close && !arrange(false, 0.).empty()) throw UserError("no-room");
}

// {turns?: [{object, up}], preset?, values?: {key: value}, objects?: [ids], bridges?: true, purge?: multiplier, oneByOne?: true}
// With objects, the values are for these ones only. Without, they go in the settings of the plate.
// bridges: no supports under the ceilings that hold from one wall to the other. It is painted, for the user to see and to change.
// Returns how large they are, in mm².
double Engine::apply_plan(const json &plan)
{
    const bool                       partly  = plan.contains("objects");
    const std::vector<ModelObject *> objects = partly ? objects_of(plan) : std::vector<ModelObject *>(m_model.objects.begin(), m_model.objects.end());
    if (partly && objects.empty()) throw UserError(tr("This object is no longer there."));
    std::set<const ModelObject *> free; // for this plan to choose where the supports go
    if (plan.contains("bridges"))
        for (const ModelObject *object : objects)
            if (!object->instances.empty() && !has_own_supports(*object, view)) free.insert(object);

    std::vector<ModelInstance *> turned;
    for (const json &item : plan.value("turns", json::array())) {
        ModelObject &object = *object_by_id(item.at("object").get<size_t>());
        const Vec3d  up     = to_vec3(item.at("up")).normalized();
        // The same side of every copy goes down, however each one is turned.
        const Vec3d  side   = object.instances.front()->get_matrix_no_offset().linear().transpose() * up;
        for (ModelInstance *instance : object.instances) {
            stand(*instance, (instance->get_matrix_no_offset().linear().inverse().transpose() * side).normalized(), m_volume.bounding_volume().size());
            turned.push_back(instance);
        }
        object.layer_height_profile.clear(); // was made for the other posture
    }
    if (plan.contains("preset")) {
        const std::string name = plan["preset"];
        if (m_presets->prints.find_preset(name, false) == nullptr) throw UserError(tr("This profile is no longer there:") + " " + name);
        if (m_presets->prints.get_selected_preset_name() != name) {
            m_presets->prints.select_preset_by_name(name, true);
            m_presets->update_compatible(PresetSelectCompatibleType::Never);
        }
    }
    if (const json values = plan.value("values", json::object()); !values.empty()) {
        if (partly) {
            for (ModelObject *object : objects)
                for (const auto &[key, value] : values.items()) set_own_option(object->config, key, value);
        } else {
            for (const char *key : {"enable_support", "flush_into_infill"})
                if (values.contains(key))
                    for (ModelObject *object : m_model.objects) object->config.erase(key);
            // Yes to what the desktop would ask: these settings go together.
            set_options({{"type", "print"}, {"values", values}, {"answers", {true, true, true}}});
        }
    }
    if (plan.contains("purge")) {
        auto &multipliers = m_presets->project_config.option<ConfigOptionFloats>("flush_multiplier")->values;
        for (size_t nozzle = 0; nozzle < multipliers.size(); ++nozzle) set_flush({{"nozzle", nozzle}, {"multiplier", plan["purge"]}});
    }
    if (plan.value("oneByOne", false)) print_one_by_one();
    double bridges = 0.;
    for (ModelObject *object : objects)
        if (free.count(object) != 0) {
            if (plan["bridges"].get<bool>()) bridges += leave_bridges_free(*object, view);
            else
                for (ModelVolume *volume : object->volumes) volume->supported_facets.reset();
        }
    if (turned.empty()) return bridges;

    update_volume_states();
    bool crowded = false;
    for (const ModelInstance *instance : turned) {
        const BoundingBoxf3 box = instance->get_object()->instance_bounding_box(*instance);
        crowded |= instance->print_volume_state != ModelInstancePVS_Inside;
        for (const ModelInstance *other : instances_of(json::object())) crowded |= other != instance && box.intersects(other->get_object()->instance_bounding_box(*other));
    }
    if (crowded) put_aside(shown().locked ? place(turned) : arrange(false, 0.));
    return bridges;
}

// Slices what a plan would give, apart from the plate, which does not change. With supports only if the object needs them,
// or with sameSupports: true, as the plate has them.
json Engine::try_plan(const json &plan)
{
    if (m_slicing) throw UserError(tr("Slicing"));
    end_paint(true);
    const auto since = std::chrono::steady_clock::now();

    Model              model;
    DynamicPrintConfig config;
    View::Shot         shot;
    Calib_Params       test;
    std::set<size_t>   decided; // the user already painted the supports of these objects
    const bool         as_now  = plan.value("sameSupports", false);
    bool               hanging = false;
    double             bridges = 0.;
    Vec3d              size    = Vec3d::Zero();
    {
        struct Borrowed // the plate and the settings, given back whatever happens
        {
            Engine        &engine;
            const Snapshot before;
            ~Borrowed()
            {
                engine.restore(before);
                engine.m_note.clear();
            }
        } borrowed{*this, snapshot("", ALSO_PRINT | ALSO_FILAMENTS)};

        if (plan.contains("objects")) {
            const std::vector<ModelObject *> only = objects_of(plan);
            for (ModelObject *object : ModelObjectPtrs(m_model.objects))
                if (std::find(only.begin(), only.end(), object) == only.end()) m_model.delete_object(object);
            m_model.plates_custom_gcodes.clear();
        }
        for (const ModelObject *object : m_model.objects)
            if (as_now || has_own_supports(*object, view)) decided.insert(object->id().id);
        bridges = apply_plan(plan);
        update_volume_states();
        place_tower_inside();
        BoundingBoxf3 around;
        for (const ModelObject *object : m_model.objects)
            for (const ModelInstance *instance : object->instances) {
                if (!instance->printable) continue;
                if (instance->print_volume_state != ModelInstancePVS_Inside) {
                    const std::string why = tr("An object is laid over the boundary of plate or exceeds the height limit.\nPlease solve the problem by moving it totally on or off the plate, and confirming that the height is within the build volume.");
                    throw UserError(object->name + ": " + why.substr(0, why.find('\n')));
                }
                around.merge(object->instance_bounding_box(*instance));
            }
        size   = around.size();
        config = full_config();
        test   = calibration_params(config);
        for (const ModelObject *object : m_model.objects)
            if (!hanging && !object->instances.empty() && decided.count(object->id().id) == 0)
                hanging = Shape(*object, *object->instances.front(), view).measure(Vec3d::UnitZ(), overhang_threshold(*object, config)).needs_supports();
        shot  = view.prepare(scene_volumes(m_model), palette());
        model = m_model;
    }

    m_print.reset(); // a phone has little memory, and the last result does not need it
    const auto owner = std::make_unique<Print>(); // never on the stack: libslic3r counts on members being zero
    Print     &print = *owner;
    Run        run(*this, print);
    Model::setExtruderParams(config, int(m_presets->filament_presets.size()));
    Model::setPrintSpeedTable(config, print.config());
    print.is_BBL_printer() = m_presets->is_bbl_vendor();
    print.set_check_multi_filaments_compatibility(!m_mixed);
    print.set_calib_params(test);
    auto set_supports = [&](bool on) {
        for (ModelObject *object : model.objects)
            if (decided.count(object->id().id) == 0) object->config.set("enable_support", on);
        run.apply(model, config);
    };

    bool             needed = hanging;
    const std::string path = m_temp + "/trial-" + std::to_string(++m_trials), picture = path + ".png";
    SliceResult      result;
    result.gcode_path = path + ".gcode";

    set_supports(hanging);
    run.work(*m_call_lock, [&] {
        compute(print);
        if (!needed && !as_now && run.asks_for_supports()) {
            // Only the supports are computed again.
            needed = true;
            run.forget_warnings();
            set_supports(true);
            compute(print);
        }
        print.export_gcode(result.gcode_path, &result.gcode, [](const ThumbnailsParams &) { return ThumbnailsList(); });
        shot.extra.emplace_back(std::make_shared<const indexed_triangle_set>(support_blocks(print)), SUPPORT_COLOR);
        write_png(view.thumbnail(480, 360, &shot), picture);
    });

    json   reply   = summarize(result, config, run.notes());
    double support = 0., contact = 0.;
    size_t layers  = 0;
    for (const json &filament : reply["filaments"]) support += filament["support"].get<double>();
    for (const PrintObject *object : print.objects()) {
        layers = std::max(layers, object->layer_count());
        if (object->layer_count() > 0)
            contact += area(object->layers().front()->lslices) * SCALING_FACTOR * SCALING_FACTOR * double(object->instances().size());
    }
    reply["layers"]   = layers;
    reply["size"]     = to_json(size);
    reply["contact"]  = contact;
    reply["supports"] = support;
    reply["needed"]   = !needed && !decided.empty() ? json() : json(needed); // null: painted supports need the setting as it is
    reply["bridges"]  = bridges > (needed ? 0. : HANGING); // small ones are not worth any painting when there are no supports
    reply["picture"]  = picture;
    reply["seconds"]  = std::chrono::duration<double>(std::chrono::steady_clock::now() - since).count();
    reply.erase("path");
    return reply;
}

void Engine::register_advisor()
{
    m_methods["advice"]     = [this](const json &a) { return postures(a); };
    m_methods["advice.try"] = [this](const json &a) { return try_plan(a); };
}
} // namespace sc
