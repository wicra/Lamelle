// The selection in the hand of the user: it turns, moves and changes its size with the finger. The engine only knows at the end.
#include "view.hpp"

#include <cfloat>

#include "libslic3r/Geometry.hpp"

namespace sc {
namespace {
constexpr double LEVEL = 0.02; // a face is upright, or a direction horizontal

// Degrees to turn around an axis for a direction to become another one. Both are square to the axis.
double between(const Vec3d &from, const Vec3d &to, const Vec3d &axis) { return Geometry::rad2deg(std::atan2(axis.dot(from.cross(to)), from.dot(to))); }
} // namespace

void View::set_handles(HandleKind kind, double dp)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        if (kind == m_handles && dp == m_dp) return;
        m_handles = kind;
        m_dp      = std::clamp(dp, 0.2, 10.);
    }
    touch();
}

std::vector<Handle> View::handles(const Camera &camera) const
{
    if (m_handles == HandleKind::None || m_preview || m_paint_kind != PaintKind::None) return {};
    BoundingBoxf3    box;
    std::set<size_t> instances;
    Vec3d            pivot = Vec3d::Zero();
    for (const Volume &volume : m_volumes) {
        if (!in_hand(volume)) continue;
        // The modifiers of an object may be much larger than it.
        if (m_part == 0 && volume.source.type != ModelVolumeType::MODEL_PART) continue;
        BoundingBoxf3 here = volume.box;
        here.translate(m_drag);
        box.merge(here);
        instances.insert(volume.source.instance_id);
        pivot = pivot_of(volume) + m_drag;
    }
    return handles_around(m_handles, box, instances.size() == 1 ? pivot : box.center(), camera, m_dp, !m_bed);
}

int View::grip(double x, double y)
{
    std::lock_guard<std::mutex> lock(m_state_mutex);
    const Camera                camera = current_camera();
    const std::vector<Handle>   all    = handles(camera);
    const Handle               *found  = handle_at(all, camera, x, y, m_dp);
    return found == nullptr ? 0 : found->id;
}

// Where it may stop by itself: with one of its faces on the plate, or along its sides, and every eighth of a turn.
void View::find_rests(const Handle &handle)
{
    m_rests.clear();
    if (handle.kind == HandleKind::Size) {
        for (const double size : {0.5, 1., 1.5, 2., 3.}) m_rests.push_back({size, 0.02 * size, false});
        return;
    }
    if (handle.kind == HandleKind::Move && !m_bed) {
        // Against another piece, or level with it.
        BoundingBoxf3 mine;
        for (const Volume &volume : m_volumes)
            if (in_hand(volume)) mine.merge(volume.box);
        const int  axis = handle.axis.x() > 0.5 ? 0 : handle.axis.y() > 0.5 ? 1 : 2;
        const auto near = [&](double at) {
            if (std::none_of(m_rests.begin(), m_rests.end(), [&](const Rest &rest) { return std::abs(rest.at - at) < 0.01; })) m_rests.push_back({at, 1., true});
        };
        m_rests.push_back({0., 1., false});
        for (const Volume &volume : m_volumes)
            if (!in_hand(volume)) {
                const double low = volume.box.min[axis], high = volume.box.max[axis];
                for (const double at : {low - mine.max[axis], high - mine.min[axis], low - mine.min[axis], high - mine.max[axis], (low + high) / 2. - mine.center()[axis]}) near(at);
            }
        return;
    }
    if (handle.kind == HandleKind::Move) {
        m_rests.push_back({(m_bed_box.center() - handle.center).dot(handle.axis), 2.5, true});
        m_rests.push_back({0., 1., false});
        return;
    }
    // The faces of what surrounds the first of the selected objects: on others, an object cannot stand.
    struct Face
    {
        Vec3d  normal = Vec3d::Zero(), at = Vec3d::Zero();
        double area = 0.;
    };
    std::map<std::array<int, 3>, Face> faces;
    std::vector<Vec3d>                 points;
    size_t                             instance = 0;
    for (const Volume &volume : m_volumes) {
        if (!in_hand(volume) || !volume.source.hull || (instance != 0 && volume.source.instance_id != instance)) continue;
        if (m_part == 0 && volume.source.type != ModelVolumeType::MODEL_PART) continue;
        instance                         = volume.source.instance_id;
        const indexed_triangle_set &its  = volume.source.hull->its;
        const size_t                first = points.size();
        for (const Vec3f &vertex : its.vertices) points.push_back(volume.source.world * vertex.cast<double>());
        const double side = volume.source.world.linear().determinant() < 0. ? -0.5 : 0.5;
        for (const Vec3i32 &triangle : its.indices) {
            const Vec3d &a = points[first + triangle[0]], &b = points[first + triangle[1]], &c = points[first + triangle[2]];
            const Vec3d  cross = (b - a).cross(c - a) * side;
            const double area  = cross.norm();
            if (area < 1e-6) continue;
            const Vec3d normal = cross / area;
            Face       &face   = faces[{int(std::lround(normal.x() * 40.)), int(std::lround(normal.y() * 40.)), int(std::lround(normal.z() * 40.))}];
            if (face.area == 0.) face.at = a;
            face.normal += cross;
            face.area += area;
        }
    }
    double largest = 0.;
    for (const auto &[key, face] : faces) largest = std::max(largest, face.area);
    const bool   upright = std::abs(handle.axis.z()) > 0.5;
    const Vec3d &axis    = handle.axis;
    std::vector<double> flat;
    const Face         *side = nullptr;
    for (auto &[key, face] : faces) {
        face.normal.normalize();
        if (face.area < std::max(4., largest * 0.04) || std::abs(face.normal.dot(axis)) > LEVEL) continue;
        if (upright) {
            if (side == nullptr || face.area > side->area) side = &face;
            continue;
        }
        const double    angle = between(face.normal, -Vec3d::UnitZ(), axis);
        const Matrix3d  turn  = Eigen::AngleAxisd(Geometry::deg2rad(angle), axis).toRotationMatrix();
        double          low   = DBL_MAX;
        for (const Vec3d &point : points) low = std::min(low, (turn * point).z());
        if ((turn * face.at).z() < low + 0.2) flat.push_back(angle);
    }
    if (side != nullptr)
        for (int quarter = 0; quarter < 4; ++quarter) flat.push_back(between(side->normal, Vec3d::UnitX(), axis) + 90. * quarter);
    auto near = [](double a, double b) { return std::abs(std::remainder(a - b, 360.)); };
    std::vector<Rest> found;
    for (const double angle : flat)
        if (std::none_of(found.begin(), found.end(), [&](const Rest &rest) { return near(rest.at, angle) < 1.; })) found.push_back({angle, 5., true});
    for (int eighth = 0; eighth < 8; ++eighth)
        if (std::none_of(found.begin(), found.end(), [&](const Rest &rest) { return near(rest.at, 45. * eighth) < 6.; })) found.push_back({45. * eighth, eighth % 2 == 0 ? 4. : 3., false});
    // The finger may go around more than once.
    for (const Rest &rest : found)
        for (int turn = -3; turn <= 3; ++turn) m_rests.push_back({std::remainder(rest.at, 360.) + 360. * turn, rest.hold, rest.flat});
}

// What was turned or sized stands on the plate again, as the engine will do it.
void View::drop()
{
    std::map<size_t, double> low;
    m_lift.clear();
    if (m_shape == Matrix3d::Identity()) return;
    for (const Volume &volume : m_volumes) {
        const SceneVolume &source = volume.source;
        if (m_selection.count(source.instance_id) == 0 || !source.drops || !source.hull || source.type != ModelVolumeType::MODEL_PART) continue;
        const Eigen::Matrix<double, 3, 4> world = shown_at(volume).matrix().topRows<3>();
        double                    &least = low.try_emplace(source.instance_id, DBL_MAX).first->second;
        for (const Vec3f &vertex : source.hull->its.vertices) least = std::min(least, world.row(2).head<3>().dot(vertex.cast<double>()) + world(2, 3));
    }
    for (const auto &[instance, least] : low)
        if (least != DBL_MAX) m_lift[instance] = -least;
}

void View::forget_hold()
{
    m_drag  = Vec3d::Zero();
    m_shape = Matrix3d::Identity();
    m_lift.clear();
    m_holding.reset();
    m_held = {};
}

View::Hold View::take(double x, double y)
{
    Hold result;
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        const Camera                camera = current_camera();
        const std::vector<Handle>   all    = handles(camera);
        const Handle               *found  = handle_at(all, camera, x, y, m_dp);
        if (found == nullptr) return result;
        const Handle handle = *found;
        forget_hold();
        m_holding.emplace(handle, camera, x, y);
        m_held = {handle.kind == HandleKind::Size ? 1. : 0., false, false};
        find_rests(handle);
        result = {handle.id, handle.axis, m_held};
    }
    touch();
    return result;
}

View::Hold View::hold(double x, double y)
{
    Hold result;
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        if (!m_holding) return result; // the scene changed meanwhile
        const Handle &handle = m_holding->handle();
        m_held               = held_at(m_rests, m_holding->to(x, y), handle.kind == HandleKind::Turn ? 1. : handle.kind == HandleKind::Move ? 0.1 : 0.01);
        switch (handle.kind) {
        case HandleKind::Turn: m_shape = Eigen::AngleAxisd(Geometry::deg2rad(m_held.value), handle.axis).toRotationMatrix(); break;
        case HandleKind::Move: m_drag = handle.axis * m_held.value; break;
        default: m_shape = Matrix3d::Identity() * m_held.value;
        }
        drop();
        result = {handle.id, handle.axis, m_held};
    }
    touch();
    return result;
}

void View::let_go(bool back)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        if (back) forget_hold();
        else m_holding.reset();
    }
    touch();
}
} // namespace sc
