// Just enough for slic3r/Utils/ColorSpaceConvert.cpp, which libslic3r needs for the purge volumes.
#pragma once

class wxColour
{
public:
    wxColour() = default;
    wxColour(int red, int green, int blue, int alpha = 255) : m_rgba{red, green, blue, alpha} {}
    int Red() const { return m_rgba[0]; }
    int Green() const { return m_rgba[1]; }
    int Blue() const { return m_rgba[2]; }
    int Alpha() const { return m_rgba[3]; }

private:
    int m_rgba[4] = {0, 0, 0, 255};
};
