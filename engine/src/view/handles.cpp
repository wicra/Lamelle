#include "handles.hpp"

#include <map>
#include <mutex>

#include "libslic3r/Geometry.hpp"

namespace sc {
namespace {
// Sizes on the screen, in the units of the app.
constexpr double BALL = 11., LINE = 2.6, HEAD = 7.5, HEAD_LENGTH = 13.; // drawn
constexpr double REACH = 27., ALONG = 15.;                              // of a finger around a grip, and around the rest of its shape
constexpr double SPAN = 30. * PI / 180.;                                // of the arc on each side of the grip

void add(indexed_triangle_set &to, indexed_triangle_set part, const Transform3d &where)
{
    its_transform(part, where);
    its_merge(to, part);
}

// Looks along X instead of Z.
Transform3d along(const Vec3d &from, const Vec3d &direction)
{
    Transform3d result = Transform3d::Identity();
    result.linear()    = Eigen::Quaterniond::FromTwoVectors(Vec3d::UnitZ(), direction).toRotationMatrix();
    result.translation() = from;
    return result;
}

Vec3d on_circle(double angle) { return Vec3d(std::cos(angle), std::sin(angle), 0.); }

// Part of a circle of radius 1 around Z, as a tube.
void add_arc(indexed_triangle_set &to, double from, double end, double thick)
{
    const int  steps = std::max(8, int(std::ceil((end - from) / (2. * PI) * 96.))), sides = 8, first = int(to.vertices.size());
    for (int i = 0; i <= steps; ++i) {
        const Vec3d out = on_circle(from + (end - from) * i / steps);
        for (int s = 0; s < sides; ++s) {
            const double a = 2. * PI * s / sides;
            to.vertices.push_back((out * (1. + thick * std::cos(a)) + Vec3d::UnitZ() * thick * std::sin(a)).cast<float>());
        }
    }
    for (int i = 0; i < steps; ++i)
        for (int s = 0; s < sides; ++s) {
            const int a = first + i * sides + s, b = first + i * sides + (s + 1) % sides, c = a + sides, d = b + sides;
            to.indices.emplace_back(a, c, b);
            to.indices.emplace_back(b, c, d);
        }
}

// unit: one unit of the app, when the radius is 1.
indexed_triangle_set turning(double unit, bool whole)
{
    indexed_triangle_set mesh;
    if (whole) {
        add_arc(mesh, 0., 2. * PI, LINE * 0.6 * unit);
    } else {
        add_arc(mesh, -SPAN, SPAN, LINE * unit);
        for (const double side : {-1., 1.}) {
            const Vec3d end = on_circle(side * SPAN), way = side * Vec3d(-end.y(), end.x(), 0.);
            add(mesh, its_make_cone(HEAD * unit, HEAD_LENGTH * unit), along(end, way));
        }
    }
    add(mesh, its_make_sphere(BALL * unit, PI / 12.), along(Vec3d::UnitX(), Vec3d::UnitZ()));
    return mesh;
}

indexed_triangle_set moving(double unit)
{
    indexed_triangle_set mesh;
    const double         start = std::max(0., 1. - 44. * unit);
    add(mesh, its_make_cylinder(LINE * unit, 1. - start), along(Vec3d::UnitX() * start, Vec3d::UnitX()));
    add(mesh, its_make_cone(BALL * unit, 1.9 * BALL * unit), along(Vec3d::UnitX() * (1. - 0.6 * BALL * unit), Vec3d::UnitX()));
    return mesh;
}

indexed_triangle_set sizing(double unit)
{
    indexed_triangle_set mesh;
    const double         side = 1.7 * BALL * unit;
    add(mesh, its_make_cube(side, side, side), Geometry::translation_transform(Vec3d(1. - side / 2., -side / 2., -side / 2.)));
    return mesh;
}
} // namespace

ColorRGBA Handle::color() const
{
    // The usual ones of the three directions, light enough for a dark plate and dark enough for a light one.
    if (kind == HandleKind::Size && id == 10) return ColorRGBA(0.98f, 0.75f, 0.18f, 1.f);
    if (axis.x() != 0.) return ColorRGBA(0.94f, 0.27f, 0.27f, 1.f);
    if (axis.y() != 0.) return ColorRGBA(0.20f, 0.74f, 0.35f, 1.f);
    return ColorRGBA(0.24f, 0.52f, 0.98f, 1.f);
}

std::pair<std::shared_ptr<const indexed_triangle_set>, Transform3d> Handle::shape(double dp, bool whole) const
{
    // They are made again when their thickness would be seen to change.
    const int                                                                                  step = int(std::lround(std::log(dp / radius) / std::log(1.06)));
    static std::mutex                                                                          mutex;
    static std::map<std::tuple<HandleKind, bool, int>, std::shared_ptr<const indexed_triangle_set>> made;
    std::lock_guard<std::mutex>                                                                lock(mutex);
    if (made.size() > 64) made.clear();
    std::shared_ptr<const indexed_triangle_set> &mesh = made[{kind, whole, step}];
    if (!mesh) {
        const double unit = std::pow(1.06, step);
        mesh              = std::make_shared<indexed_triangle_set>(kind == HandleKind::Turn ? turning(unit, whole) : kind == HandleKind::Move ? moving(unit) : sizing(unit));
    }
    Transform3d where = Transform3d::Identity();
    const Vec3d up    = std::abs(axis.dot(towards)) < 0.5 ? axis : Vec3d(towards.unitOrthogonal());
    where.linear().col(0) = towards * radius;
    where.linear().col(1) = up.cross(towards).normalized() * radius;
    where.linear().col(2) = up * radius;
    where.translation()   = center;
    return {mesh, where};
}

std::vector<Handle> handles_around(HandleKind kind, const BoundingBoxf3 &box, const Vec3d &pivot, const Camera &camera, double dp, bool free)
{
    std::vector<Handle> handles;
    if (kind == HandleKind::None || !box.defined) return handles;
    const Vec3d  size = box.size(), middle(pivot.x(), pivot.y(), box.center().z());
    const double pixel = camera.mm_per_pixel_at(middle);
    // They stay within reach of the finger, whatever the size of the object and the distance.
    const double room  = std::max(120. * dp, std::min(camera.width - camera.left - camera.right_side, camera.height - camera.top - camera.bottom));
    const double least = 62. * dp * pixel, most = std::max(least, 0.40 * room * pixel);
    const auto   fit   = [&](double a, double b) { return std::clamp(0.5 * std::hypot(a, b) + 14. * dp * pixel, least, most); };
    // Horizontal ways, towards the eye and to its right.
    const Vec3d right = camera.right(), near = Vec3d(right.y(), -right.x(), 0.);
    const auto  side  = [&](const Vec3d &axis) { return axis.dot(near) + 0.3 * axis.dot(right) < 0. ? -1. : 1.; };

    if (kind == HandleKind::Turn) {
        handles.push_back({1, kind, Vec3d::UnitX(), middle, fit(size.y(), size.z()), (Vec3d::UnitZ() * 0.72 + Vec3d::UnitY() * side(Vec3d::UnitY()) * 0.69).normalized()});
        handles.push_back({2, kind, Vec3d::UnitY(), middle, fit(size.x(), size.z()), (Vec3d::UnitZ() * 0.72 + Vec3d::UnitX() * side(Vec3d::UnitX()) * 0.69).normalized()});
        // This one lies on the plate, in front.
        handles.push_back({3, kind, Vec3d::UnitZ(), Vec3d(middle.x(), middle.y(), box.min.z()), fit(size.x(), size.y()), (near + right * 0.12).normalized()});
    } else if (kind == HandleKind::Move) {
        for (int i = 0; i < 2; ++i) {
            const Vec3d axis = Vec3d::Unit(i);
            handles.push_back({4 + i, kind, axis, free ? middle : Vec3d(middle.x(), middle.y(), box.min.z()), std::clamp(size[i] / 2. + 44. * dp * pixel, least, most), axis * side(axis)});
        }
        if (free) handles.push_back({6, kind, Vec3d::UnitZ(), middle, std::clamp(size.z() / 2. + 44. * dp * pixel, least, most), Vec3d::UnitZ()});
    } else {
        // The corner in front, for all at once; the others along one direction.
        const Vec3d corner(near.x() + 0.3 * right.x() < 0. ? box.min.x() : box.max.x(), near.y() + 0.3 * right.y() < 0. ? box.min.y() : box.max.y(), box.max.z());
        const Vec3d base(middle.x(), middle.y(), box.min.z());
        handles.push_back({10, kind, (corner - base).normalized(), base, (corner - base).norm() + 10. * dp * pixel, (corner - base).normalized()});
    }
    return handles;
}

const Handle *handle_at(const std::vector<Handle> &handles, const Camera &camera, double x, double y, double dp)
{
    const Handle *best    = nullptr;
    double        nearest = 1.; // of what it reaches
    const Vec2d   finger(x, y);
    for (const Handle &handle : handles) {
        const auto look = [&](const Vec3d &point, double reach) {
            Vec2d pixel;
            if (!camera.project(point, pixel)) return;
            const double far = (pixel - finger).norm() / (reach * dp);
            if (far < nearest) {
                nearest = far;
                best    = &handle;
            }
        };
        look(handle.grip(), REACH);
        if (handle.kind == HandleKind::Turn)
            for (double angle = -SPAN; angle <= SPAN + 1e-6; angle += SPAN / 4.) look(handle.center + Eigen::AngleAxisd(angle, handle.axis) * handle.towards * handle.radius, ALONG);
    }
    return best;
}

Held held_at(const std::vector<Rest> &rests, double value, double step)
{
    const Rest *best = nullptr;
    double      far  = std::numeric_limits<double>::max();
    for (const Rest &rest : rests)
        if (const double by = std::abs(value - rest.at) / rest.hold; by <= 1. && by < far) {
            far  = by;
            best = &rest;
        }
    if (best != nullptr) return {best->at, true, best->flat};
    return {std::round(value / step) * step, false, false};
}

Holding::Holding(const Handle &handle, const Camera &camera, double x, double y) : m_handle(handle), m_camera(camera), m_from(x, y)
{
    const Vec3d grip = handle.grip();
    Vec2d       at, next;
    camera.project(handle.center, m_middle);
    const double small = handle.kind == HandleKind::Turn ? 0.01 : handle.radius * 0.01;
    const Vec3d  moved = handle.kind == HandleKind::Turn ? handle.center + Eigen::AngleAxisd(small, handle.axis) * handle.towards * handle.radius : Vec3d(grip + handle.axis * small);
    camera.project(grip, at);
    camera.project(moved, next);
    m_way = (next - at) / small;
    if (handle.kind == HandleKind::Turn) {
        // Nearly from the side, a circle is a line: the finger pulls along it.
        m_facing = std::abs(handle.axis.dot((camera.eye() - handle.center).normalized())) > 0.3;
        if (m_facing) m_last = angle_of(x, y, m_facing);
    }
}

double Holding::angle_of(double x, double y, bool &known) const
{
    Vec3d origin, direction;
    m_camera.ray(x, y, origin, direction);
    const double along = direction.dot(m_handle.axis);
    const double far   = std::abs(along) < 1e-9 ? -1. : (m_handle.center - origin).dot(m_handle.axis) / along;
    known              = far > 0.;
    if (!known) return 0.;
    const Vec3d out = origin + direction * far - m_handle.center;
    return std::atan2(out.dot(m_handle.axis.cross(m_handle.towards)), out.dot(m_handle.towards));
}

double Holding::to(double x, double y)
{
    const Vec2d by = Vec2d(x, y) - m_from;
    if (m_handle.kind == HandleKind::Turn) {
        if (m_facing) {
            bool         known = false;
            const double now   = angle_of(x, y, known);
            if (known) {
                m_total += std::remainder(now - m_last, 2. * PI); // more than one turn
                m_last = now;
            }
            return m_total * 180. / PI;
        }
        // A finger's width at least for a quarter of a turn, even when the circle is small.
        const double long_way = std::max(m_way.norm(), 1.);
        return by.dot(m_way) / (long_way * long_way) * 180. / PI;
    }
    if (m_handle.kind == HandleKind::Move) return m_way.squaredNorm() < 1e-6 ? 0. : by.dot(m_way) / m_way.squaredNorm();
    // Its corner follows the finger, as far from the foot of the object.
    const Vec2d  out  = m_from - m_middle;
    const double size = std::max(out.squaredNorm(), 1.);
    return std::clamp(1. + by.dot(out) / size, 0.02, 50.);
}
} // namespace sc
