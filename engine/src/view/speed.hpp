// How the window is drawn, for who has to tell why it is slow.
#pragma once
#include <cstddef>
#include <string>

namespace sc {
struct Speed
{
    std::string gpu;
    int         width = 0, height = 0;
    size_t      pictures = 0, light = 0, whole = 0, stopped = 0; // since the start
    double      last = 0., longest = 0., whole_last = 0.;       // milliseconds
    size_t      segments = 0;                                   // drawn at most while the view moves
};
} // namespace sc
