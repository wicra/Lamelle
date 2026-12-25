// The colours of the 3D view, which go with those of the app.
#pragma once
#include "libslic3r/Color.hpp"

namespace sc {
using Slic3r::ColorRGBA;

enum class Look { light, dark, glass }; // glass: black metal, behind the glass panels of the app

// What is around the objects: the background from the bottom of the screen to the top, the bed, its plate and its lines.
struct Room
{
    ColorRGBA low, high, bed, plate;
    float     ink;    // of the lines: 0 black, 1 white
    float     polish; // how much everything shines
};

inline const Room &room(Look look)
{
    static const Room light{{0.86f, 0.88f, 0.91f, 1.f}, {0.97f, 0.975f, 0.985f, 1.f}, {0.72f, 0.73f, 0.75f, 1.f}, {0.80f, 0.81f, 0.83f, 1.f}, 0.f, 0.f};
    static const Room dark{{0.075f, 0.082f, 0.098f, 1.f}, {0.145f, 0.160f, 0.190f, 1.f}, {0.21f, 0.22f, 0.24f, 1.f}, {0.24f, 0.25f, 0.27f, 1.f}, 1.f, 0.f};
    static const Room glass{{0.010f, 0.011f, 0.013f, 1.f}, {0.075f, 0.080f, 0.090f, 1.f}, {0.085f, 0.090f, 0.100f, 1.f}, {0.100f, 0.105f, 0.115f, 1.f}, 1.f, 1.f};
    return look == Look::light ? light : look == Look::glass ? glass : dark;
}
} // namespace sc
