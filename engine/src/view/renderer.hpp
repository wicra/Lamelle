// OpenGL ES 3 drawing. Every method runs on the view's drawing thread.
#pragma once
#include <functional>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

#include <EGL/egl.h>
#include <glad/gles2.h>

#include "libvgcode/include/GCodeInputData.hpp"
#include "libvgcode/include/Viewer.hpp"

#include "camera.hpp"
#include "look.hpp"
#include "speed.hpp"
#include "libslic3r/Color.hpp"
#include "libslic3r/Model.hpp"
#include "libslic3r/TriangleMesh.hpp"

namespace sc {
using namespace Slic3r;

// Everything one frame shows.
struct Frame
{
    struct Item
    {
        std::shared_ptr<const void> key; // keeps the uploaded mesh identified
        const indexed_triangle_set *mesh = nullptr;
        Matrix4f                    model;
        ColorRGBA                   color;
        bool                        selected = false, outside = false, overhangs = false, flipped = false;
        Vec2f                       band = Vec2f::Zero(); // heights to point out, when the second is above the first
    };
    std::vector<Item>          opaque, transparent;
    std::vector<Item>          shadows, over; // what is around the part worked on; what nothing hides
    std::vector<BoundingBoxf3> selection_boxes;
    Camera                     camera;
    Look                       look = Look::dark;
    bool                       bed = true, gcode = false, thumbnail = false;
    float                      overhang_cos = 0.f; // normals below -cos are highlighted
    bool                       cut_plane = false;
    Matrix4f                   cut_matrix;
    float                      bed_height = 0.f;
};

struct BedData
{
    std::vector<Vec2f>   outline;
    Vec2f                min, max;
    float                height = 0.f;
    std::string          model_file, texture_file;
};

class Renderer
{
public:
    Renderer();
    ~Renderer();

    // Without a window system, a picture in memory of this size stands for the window: only its speed can be seen.
    bool attach(void *native_window, int width, int height);
    void detach();
    bool has_window() const { return m_window != EGL_NO_SURFACE; }
    // As much as the GPU can draw while the view moves, one picture at a time: the rest of the phone uses it too. True when it is
    // not everything.
    bool draw_window(const Frame &frame);
    // Everything, in several times. False when stopped meanwhile: the window keeps its last picture.
    bool draw_window_whole(const Frame &frame, const std::function<bool()> &stop);
    // Bottom row first. segments: how many of the layers at most, 0: everything.
    std::vector<uint8_t> draw_offscreen(const Frame &frame, int width, int height, size_t segments = 0);

    const Speed &speed() const { return m_speed; }

    void set_bed(const BedData &bed);
    void free_unused_meshes(const Frame &frame);

    libvgcode::Viewer &viewer() { return m_viewer; }

private:
    struct Gpu
    {
        GLuint vao = 0, vertices = 0, indices = 0;
        GLsizei count = 0;
        std::shared_ptr<const void> owner;
    };
    struct Target
    {
        GLuint fbo = 0, color = 0, depth = 0, resolve_fbo = 0, resolve = 0;
        int    width = 0, height = 0;
    };
    Gpu    upload(const indexed_triangle_set &mesh);
    Gpu   &gpu(const Frame::Item &item);
    void   release(Gpu &gpu);
    void   release(Target &target);
    GLuint program(const char *vertex, const char *fragment);
    // layers: draws those of the G-code, and tells whether to go on.
    using Layers = std::function<bool(const libvgcode::Mat4x4 &view, const libvgcode::Mat4x4 &projection)>;
    bool   draw(const Frame &frame, int width, int height, const Layers &layers = {});
    bool   swap();
    double wait_for_gpu(); // milliseconds
    void   learn(size_t drawn, bool light, double milliseconds);
    void   draw_bed(const Frame &frame, const Matrix4f &matrix);
    void   draw_items(const std::vector<Frame::Item> &items, const Frame &frame, const Matrix4f &view, const Matrix4f &projection);
    void   draw_lines(const std::vector<Vec3f> &points, const Matrix4f &matrix, const ColorRGBA &color);
    void   load_texture(const std::string &file);

    EGLDisplay m_display = EGL_NO_DISPLAY;
    EGLConfig  m_config  = nullptr;
    EGLContext m_context = EGL_NO_CONTEXT;
    EGLSurface m_window = EGL_NO_SURFACE, m_small = EGL_NO_SURFACE;

    GLuint m_mesh_program = 0, m_flat_program = 0, m_texture_program = 0, m_sky_program = 0;
    GLuint m_dynamic_vao = 0, m_dynamic_vbo = 0, m_empty_vao = 0;
    Target m_target;
    std::unordered_map<const void *, Gpu> m_meshes;

    BedData m_bed;
    Gpu     m_bed_model, m_bed_plate;
    GLuint  m_bed_texture = 0;
    std::vector<Vec3f> m_bed_grid, m_bed_grid_bold;

    libvgcode::Viewer m_viewer;
    Speed             m_speed;
    double            m_rate = 0.; // segments drawn in a millisecond
    size_t            m_too_many = size_t(-1) / 2; // segments that took too long
};
} // namespace sc
