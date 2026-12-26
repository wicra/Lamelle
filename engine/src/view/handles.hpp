// What a finger takes on the screen to turn, move or size what is selected.
#pragma once
#include <memory>
#include <vector>

#include "camera.hpp"
#include "libslic3r/Color.hpp"
#include "libslic3r/TriangleMesh.hpp"

namespace sc {
enum class HandleKind { None, Turn, Move, Size };

struct Handle
{
    int        id   = 0; // for the app: what it is does not change when the view turns
    HandleKind kind = HandleKind::None;
    Vec3d      axis = Vec3d::UnitZ(); // to turn around, or to move along
    Vec3d      center = Vec3d::Zero();
    double     radius = 1.;            // mm, from the centre to the grip
    Vec3d      towards = Vec3d::UnitX(); // where the grip is, seen from the centre

    Vec3d     grip() const { return center + towards * radius; }
    ColorRGBA color() const;
    // Its shape in the coordinates of the plate, for a pixel ratio of dp mm on the screen. whole: all the way around.
    std::pair<std::shared_ptr<const indexed_triangle_set>, Transform3d> shape(double dp, bool whole) const;
};

// Those that go with a box, for this camera. pivot: what it turns around. dp: pixels of the picture in one of the units in which
// the app draws, which are the same size on all the phones.
// free: nothing holds it on the plate, it also goes up and down.
std::vector<Handle> handles_around(HandleKind kind, const BoundingBoxf3 &box, const Vec3d &pivot, const Camera &camera, double dp, bool free = false);
// The one under a finger, or null.
const Handle *handle_at(const std::vector<Handle> &handles, const Camera &camera, double x, double y, double dp);

// Where something stops by itself for a moment.
struct Rest
{
    double at    = 0.;
    double hold  = 0.; // how far on each side
    bool   flat  = false; // a face lies on the plate, or along its side
};
// {value, true when it rests there}
struct Held
{
    double value = 0.;
    bool   rests = false, flat = false;
};
// The closest rest that holds this value, or the value rounded to a step.
Held held_at(const std::vector<Rest> &rests, double value, double step);

// A finger that holds a handle, from where it took it.
class Holding
{
public:
    Holding(const Handle &handle, const Camera &camera, double x, double y);
    // Degrees around the axis, mm along it, or how many times larger.
    double to(double x, double y);
    const Handle &handle() const { return m_handle; }

private:
    double angle_of(double x, double y, bool &known) const;

    Handle m_handle;
    Camera m_camera;
    Vec2d  m_from, m_middle; // pixels
    Vec2d  m_way;            // on the screen, for one mm or one radian
    bool   m_facing = false; // the circle is seen as one
    double m_last = 0., m_total = 0.;
};
} // namespace sc
