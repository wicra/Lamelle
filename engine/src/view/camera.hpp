// Turntable camera: turns around a target, Z stays up. Same feel as the desktop application.
#pragma once
#include <algorithm>
#include <cmath>

#include "libslic3r/BoundingBox.hpp"
#include "libslic3r/Point.hpp"

namespace sc {
using namespace Slic3r;

struct Camera
{
    Vec3d  target   = Vec3d::Zero();
    double azimuth  = -35.; // degrees, 0 looks along +Y
    double elevation = 40.; // degrees above the plate
    double distance = 500.;
    int    width = 1, height = 1;
    double fov  = 35.; // vertical, degrees
    double reach = 1000.; // size of the scene, for the clipping planes
    // Pixels hidden by the panels of the app: the target is drawn in the middle of the rest.
    double left = 0., top = 0., right_side = 0., bottom = 0.;

    double shift_x() const { return (left - right_side) / 2.; }
    double shift_y() const { return (top - bottom) / 2.; }

    static double rad(double d) { return d * PI / 180.; }

    Vec3d forward() const
    {
        const double a = rad(azimuth), e = rad(elevation);
        return Vec3d(-std::sin(a) * std::cos(e), std::cos(a) * std::cos(e), -std::sin(e));
    }
    Vec3d right() const { return Vec3d(std::cos(rad(azimuth)), std::sin(rad(azimuth)), 0.); }
    Vec3d up() const { return right().cross(forward()); }
    Vec3d eye() const { return target - forward() * distance; }

    Matrix4d view_matrix() const
    {
        const Vec3d r = right(), u = up(), f = forward(), e = eye();
        Matrix4d    m;
        m << r.x(), r.y(), r.z(), -r.dot(e), u.x(), u.y(), u.z(), -u.dot(e), -f.x(), -f.y(), -f.z(), f.dot(e), 0, 0, 0, 1;
        return m;
    }
    Matrix4d projection_matrix() const
    {
        const double near = std::max(1., distance - reach), far = distance + reach;
        const double t = tan_half();
        Matrix4d     m = Matrix4d::Zero();
        m(0, 0)        = 1. / (t * aspect());
        m(0, 2)        = -2. * shift_x() / width;
        m(1, 1)        = 1. / t;
        m(1, 2)        = 2. * shift_y() / height;
        m(2, 2)        = -(far + near) / (far - near);
        m(2, 3)        = -2. * far * near / (far - near);
        m(3, 2)        = -1.;
        return m;
    }
    double aspect() const { return double(width) / std::max(1, height); }
    // Narrow (portrait) screens keep the same horizontal opening as square ones.
    double tan_half() const { return std::tan(rad(fov) / 2.) * std::max(1., 1. / aspect()); }
    double mm_per_pixel_at(const Vec3d &p) const { return 2. * std::max(1., (p - eye()).dot(forward())) * tan_half() / std::max(1, height); }
    double mm_per_pixel() const { return 2. * distance * tan_half() / std::max(1, height); }

    void ray(double x, double y, Vec3d &origin, Vec3d &direction) const
    {
        const double nx = (2. * (x - shift_x()) / std::max(1, width) - 1.) * tan_half() * aspect();
        const double ny = (1. - 2. * (y - shift_y()) / std::max(1, height)) * tan_half();
        origin          = eye();
        direction       = (forward() + right() * nx + up() * ny).normalized();
    }
    bool project(const Vec3d &p, Vec2d &pixel) const
    {
        const Vec3d  d = p - eye();
        const double z = d.dot(forward());
        if (z <= 1e-6) return false;
        pixel.x() = (d.dot(right()) / (z * tan_half() * aspect()) + 1.) * width / 2. + shift_x();
        pixel.y() = (1. - d.dot(up()) / (z * tan_half())) * height / 2. + shift_y();
        return true;
    }

    void orbit(double dx, double dy)
    {
        azimuth   = std::fmod(azimuth - dx * 0.35, 360.);
        elevation = std::clamp(elevation + dy * 0.35, -89., 89.);
    }
    void pan(double dx, double dy) { target += (-right() * dx + up() * dy) * mm_per_pixel(); }
    void zoom(double factor, double x, double y)
    {
        const double before = distance;
        distance            = std::clamp(distance / std::clamp(factor, 0.2, 5.), 5., 5000.);
        // Keep what is under the fingers in place.
        const double px = x - width / 2. - shift_x(), py = y - height / 2. - shift_y();
        const double k  = 2. * tan_half() / std::max(1, height) * (before - distance);
        target += right() * px * k - up() * py * k;
    }
    void frame(const BoundingBoxf3 &box, double margin = 1.15)
    {
        if (!box.defined) return;
        target = box.center();
        const double open_x = tan_half() * aspect() * (width - left - right_side) / width, open_y = tan_half() * (height - top - bottom) / height;
        // Smallest distance at which the eight corners are visible.
        double needed = 10.;
        for (int i = 0; i < 8; ++i) {
            const Vec3d  c(i & 1 ? box.max.x() : box.min.x(), i & 2 ? box.max.y() : box.min.y(), i & 4 ? box.max.z() : box.min.z());
            const Vec3d  d     = c - target;
            const double depth = d.dot(forward());
            needed = std::max(needed, std::abs(d.dot(right())) * margin / open_x - depth);
            needed = std::max(needed, std::abs(d.dot(up())) * margin / open_y - depth);
        }
        distance = needed;
    }
};
} // namespace sc
