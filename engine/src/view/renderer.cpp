#include "renderer.hpp"

#include <EGL/eglext.h>

#include <array>
#include <chrono>
#include <cstring>
#include <set>
#include <stdexcept>

#include <boost/algorithm/string.hpp>
#include <boost/filesystem.hpp>
#include <boost/log/trivial.hpp>
#include <boost/nowide/cstdio.hpp>
#include <boost/nowide/fstream.hpp>
#include <png.h>

#include "libslic3r/ClipperUtils.hpp"
#include "libslic3r/Tesselate.hpp"
#include "nanosvg/nanosvg.h"
#include "nanosvg/nanosvgrast.h"

namespace sc {
namespace {
// How many segments of the layers are drawn while the view moves, from what the last pictures took in milliseconds.
constexpr size_t SEGMENTS = 150000, SEGMENTS_LEAST = 30000, SEGMENTS_MOST = 1200000;
constexpr double GOAL = 12., SLOW = 17., FAST = 8.;
// How long the GPU is kept at a time for the whole picture.
constexpr double PART = 10.;

// The light setup of the desktop application, evaluated per pixel with flat normals.
const char *MESH_VS = R"(#version 300 es
precision highp float;
layout(location = 0) in vec3 position;
uniform mat4 model;
uniform mat4 view;
uniform mat4 projection;
out vec3 world;
out vec3 eye;
void main() {
    vec4 w = model * vec4(position, 1.0);
    vec4 e = view * w;
    world = w.xyz;
    eye = e.xyz;
    gl_Position = projection * e;
})";
const char *MESH_FS = R"(#version 300 es
precision highp float;
in vec3 world;
in vec3 eye;
uniform vec4 color;
uniform float selected;
uniform float outside;
uniform float flipped;
uniform float overhang;   // cosine limit, 0: off
uniform float below;      // darken what is under the plate
uniform vec2 band;        // heights to point out
uniform float polish;     // shines like metal in a studio, 0: off
out vec4 result;
const vec3 TOP = vec3(-0.4574957, 0.4574957, 0.7624929);
const vec3 FRONT = vec3(0.6985074, 0.1397015, 0.6985074);
// A dark room, with a wide lamp above and a narrow one on the right.
float studio(vec3 to) { return 0.75 * smoothstep(0.1, 0.95, to.y) + 0.45 * exp(-16.0 * (to.x - 0.6) * (to.x - 0.6)) * smoothstep(-0.3, 0.5, to.z); }
void main() {
    vec3 n = normalize(cross(dFdx(eye), dFdy(eye)));
    float light = 0.34 + 0.48 * max(dot(n, TOP), 0.0) + 0.22 * max(dot(n, FRONT), 0.0);
    float shine = 0.075 * pow(max(dot(-normalize(eye), reflect(-TOP, n)), 0.0), 20.0);
    vec3 base = color.rgb;
    if (overhang > 0.0) {
        vec3 w = normalize(cross(dFdx(world), dFdy(world)));
        bool front = gl_FrontFacing != (flipped > 0.5);
        if (!front) w = -w;
        if (w.z < -overhang && world.z > 0.05) base = mix(base, vec3(0.24, 0.58, 1.0), 0.65);
    }
    if (outside > 0.5) base = mix(base, vec3(0.9, 0.2, 0.2), 0.6);
    if (selected > 0.5) {
        float rim = pow(1.0 - abs(n.z), 2.0);
        base = mix(base, vec3(1.0), 0.18);
        light = max(light, 0.45);
        base = mix(base, vec3(0.20, 0.72, 1.0), rim * 0.75);
    }
    if (band.y > band.x) {
        float thick = 1.2 * fwidth(world.z);
        if (world.z < band.x || world.z > band.y) base = mix(base, vec3(dot(base, vec3(0.3, 0.59, 0.11)) > 0.5 ? 0.38 : 0.72), 0.8);
        if (thick < 0.5 && min(abs(world.z - band.x), abs(world.z - band.y)) < thick) base = vec3(1.0, 0.45, 0.05);
    }
    if (below > 0.5 && world.z < -0.02) base *= 0.45;
    vec3 seen = base * light * 1.16 + vec3(shine);
    if (polish > 0.0) {
        vec3 there = normalize(eye), facing = dot(n, there) > 0.0 ? -n : n;
        float edge = 1.0 - abs(dot(facing, there));
        seen += polish * (0.22 + 0.78 * edge * edge * edge) * studio(reflect(there, facing)) * mix(vec3(1.0), base, 0.35);
    }
    result = vec4(seen, color.a);
})";
const char *FLAT_VS = R"(#version 300 es
precision highp float;
layout(location = 0) in vec3 position;
uniform mat4 matrix;
void main() { gl_Position = matrix * vec4(position, 1.0); })";
const char *FLAT_FS = R"(#version 300 es
precision mediump float;
uniform vec4 color;
out vec4 result;
void main() { result = color; })";
const char *TEXTURE_VS = R"(#version 300 es
precision highp float;
layout(location = 0) in vec3 position;
uniform mat4 matrix;
uniform vec4 area; // min x, min y, size x, size y
out vec2 uv;
void main() {
    uv = vec2((position.x - area.x) / area.z, 1.0 - (position.y - area.y) / area.w);
    gl_Position = matrix * vec4(position, 1.0);
})";
const char *TEXTURE_FS = R"(#version 300 es
precision mediump float;
in vec2 uv;
uniform sampler2D image;
uniform float opacity;
out vec4 result;
void main() {
    vec4 c = texture(image, uv);
    result = vec4(c.rgb, c.a * opacity);
})";
const char *SKY_VS = R"(#version 300 es
precision highp float;
out vec2 at;
void main() {
    vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));
    at = p;
    gl_Position = vec4(p * 2.0 - 1.0, 1.0, 1.0);
})";
const char *SKY_FS = R"(#version 300 es
precision highp float;
in vec2 at;
uniform vec4 low;
uniform vec4 high;
uniform float polish;     // light across a sheet of black metal, 0: off
out vec4 result;
void main() {
    vec3 color = mix(low.rgb, high.rgb, clamp(at.y, 0.0, 1.0));
    float across = at.y + 0.5 * at.x;
    color += polish * (0.05 * exp(-22.0 * (across - 1.12) * (across - 1.12)) + 0.022 * exp(-160.0 * (across - 0.8) * (across - 0.8)));
    // Dark shades side by side would show as steps.
    color += (fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715)))) - 0.5) / 255.0;
    result = vec4(color, 1.0);
})";

void set_matrix(GLuint program, const char *name, const Matrix4f &m) { glUniformMatrix4fv(glGetUniformLocation(program, name), 1, GL_FALSE, m.data()); }
void set_color(GLuint program, const char *name, const ColorRGBA &c) { glUniform4f(glGetUniformLocation(program, name), c.r(), c.g(), c.b(), c.a()); }
void set_float(GLuint program, const char *name, float v) { glUniform1f(glGetUniformLocation(program, name), v); }

struct Image
{
    int                  width = 0, height = 0;
    std::vector<uint8_t> rgba;
};

Image load_png(const std::string &file)
{
    Image     image;
    png_image png{};
    png.version = PNG_IMAGE_VERSION;
    if (png_image_begin_read_from_file(&png, file.c_str()) == 0) return image;
    png.format = PNG_FORMAT_RGBA;
    image.rgba.resize(PNG_IMAGE_SIZE(png));
    if (png_image_finish_read(&png, nullptr, image.rgba.data(), 0, nullptr) == 0) image.rgba.clear();
    image.width  = int(png.width);
    image.height = int(png.height);
    png_image_free(&png);
    return image;
}

Image load_svg_image(const std::string &file, int size)
{
    Image      image;
    NSVGimage *svg = nsvgParseFromFile(file.c_str(), "px", 96.f);
    if (svg == nullptr) return image;
    if (svg->width > 0 && svg->height > 0) {
        const float scale = float(size) / std::max(svg->width, svg->height);
        image.width       = std::max(1, int(svg->width * scale));
        image.height      = std::max(1, int(svg->height * scale));
        image.rgba.resize(size_t(image.width) * image.height * 4);
        NSVGrasterizer *raster = nsvgCreateRasterizer();
        nsvgRasterize(raster, svg, 0, 0, scale, image.rgba.data(), image.width, image.height, image.width * 4);
        nsvgDeleteRasterizer(raster);
    }
    nsvgDelete(svg);
    return image;
}
} // namespace

Renderer::Renderer()
{
#ifndef __ANDROID__
    // No window system needed: works on servers and under tests.
    auto platform_display = reinterpret_cast<PFNEGLGETPLATFORMDISPLAYEXTPROC>(eglGetProcAddress("eglGetPlatformDisplayEXT"));
    if (platform_display != nullptr) m_display = platform_display(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, nullptr);
    if (m_display != EGL_NO_DISPLAY && !eglInitialize(m_display, nullptr, nullptr)) m_display = EGL_NO_DISPLAY;
#endif
    if (m_display == EGL_NO_DISPLAY) {
        m_display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
        if (m_display == EGL_NO_DISPLAY || !eglInitialize(m_display, nullptr, nullptr)) throw std::runtime_error("No EGL display");
    }
    eglBindAPI(EGL_OPENGL_ES_API);
#ifdef __ANDROID__
    const EGLint surfaces = EGL_WINDOW_BIT | EGL_PBUFFER_BIT;
#else
    const EGLint surfaces = EGL_PBUFFER_BIT;
#endif
    for (EGLint samples : {4, 2, 0}) {
        const EGLint wanted[] = {EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT, EGL_SURFACE_TYPE, surfaces, EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8,
                                 EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8, EGL_DEPTH_SIZE, 24, EGL_SAMPLES, samples, EGL_NONE};
        EGLint       count    = 0;
        if (eglChooseConfig(m_display, wanted, &m_config, 1, &count) && count > 0) break;
        m_config = nullptr;
    }
    if (m_config == nullptr) throw std::runtime_error("OpenGL ES 3 is not available");
    // The interface goes first when both want the GPU.
    const char          *known    = eglQueryString(m_display, EGL_EXTENSIONS);
    const bool           priority = known != nullptr && std::strstr(known, "EGL_IMG_context_priority") != nullptr;
    std::vector<EGLint>  wishes   = {EGL_CONTEXT_CLIENT_VERSION, 3};
    if (priority) wishes.insert(wishes.end(), {EGL_CONTEXT_PRIORITY_LEVEL_IMG, EGL_CONTEXT_PRIORITY_LOW_IMG});
    wishes.push_back(EGL_NONE);
    m_context = eglCreateContext(m_display, m_config, EGL_NO_CONTEXT, wishes.data());
    const EGLint size[]    = {EGL_WIDTH, 1, EGL_HEIGHT, 1, EGL_NONE};
    m_small                = eglCreatePbufferSurface(m_display, m_config, size);
    if (m_context == EGL_NO_CONTEXT || !eglMakeCurrent(m_display, m_small, m_small, m_context)) throw std::runtime_error("Could not start OpenGL ES 3");

    if (gladLoaderLoadGLES2() == 0) throw std::runtime_error("Could not load OpenGL ES");
    // libvgcode expects "3.2 ..." while OpenGL ES reports "OpenGL ES 3.2 ...".
    std::string gl_version = reinterpret_cast<const char *>(glGetString(GL_VERSION));
    BOOST_LOG_TRIVIAL(info) << "View: " << gl_version << ", " << reinterpret_cast<const char *>(glGetString(GL_RENDERER));
    m_speed.gpu = std::string(reinterpret_cast<const char *>(glGetString(GL_RENDERER))) + ", " + gl_version;
    m_speed.segments = SEGMENTS;
    if (const size_t digit = gl_version.find_first_of("0123456789"); digit != std::string::npos) gl_version = gl_version.substr(digit);
    m_viewer.init(gl_version);

    m_mesh_program    = program(MESH_VS, MESH_FS);
    m_flat_program    = program(FLAT_VS, FLAT_FS);
    m_texture_program = program(TEXTURE_VS, TEXTURE_FS);
    m_sky_program     = program(SKY_VS, SKY_FS);
    glGenVertexArrays(1, &m_empty_vao);
    glGenVertexArrays(1, &m_dynamic_vao);
    glGenBuffers(1, &m_dynamic_vbo);
    glBindVertexArray(m_dynamic_vao);
    glBindBuffer(GL_ARRAY_BUFFER, m_dynamic_vbo);
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, 0, nullptr);
    glBindVertexArray(0);
}

Renderer::~Renderer()
{
    m_viewer.shutdown();
    detach();
    if (m_display != EGL_NO_DISPLAY) {
        eglMakeCurrent(m_display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        if (m_small != EGL_NO_SURFACE) eglDestroySurface(m_display, m_small);
        if (m_context != EGL_NO_CONTEXT) eglDestroyContext(m_display, m_context);
        eglReleaseThread();
    }
}

bool Renderer::attach(void *native_window, int width, int height)
{
    detach();
#ifdef __ANDROID__
    (void) width, (void) height;
    m_window = eglCreateWindowSurface(m_display, m_config, reinterpret_cast<EGLNativeWindowType>(native_window), nullptr);
#else
    (void) native_window;
    const EGLint size[] = {EGL_WIDTH, std::max(1, width), EGL_HEIGHT, std::max(1, height), EGL_NONE};
    m_window            = eglCreatePbufferSurface(m_display, m_config, size);
#endif
    if (m_window == EGL_NO_SURFACE || !eglMakeCurrent(m_display, m_window, m_window, m_context)) {
        BOOST_LOG_TRIVIAL(error) << "View: could not use the window, EGL error " << eglGetError();
        detach();
        return false;
    }
    eglSwapInterval(m_display, 1);
    return true;
}

void Renderer::detach()
{
    if (m_window == EGL_NO_SURFACE) return;
    eglMakeCurrent(m_display, m_small, m_small, m_context);
    eglDestroySurface(m_display, m_window);
    m_window = EGL_NO_SURFACE;
}

GLuint Renderer::program(const char *vertex, const char *fragment)
{
    auto compile = [](GLenum type, const char *source) {
        const GLuint shader = glCreateShader(type);
        glShaderSource(shader, 1, &source, nullptr);
        glCompileShader(shader);
        GLint ok = 0;
        glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
        if (ok == 0) {
            char log[1024] = "";
            glGetShaderInfoLog(shader, sizeof(log), nullptr, log);
            throw std::runtime_error(std::string("Shader: ") + log);
        }
        return shader;
    };
    const GLuint v = compile(GL_VERTEX_SHADER, vertex), f = compile(GL_FRAGMENT_SHADER, fragment);
    const GLuint id = glCreateProgram();
    glAttachShader(id, v);
    glAttachShader(id, f);
    glLinkProgram(id);
    glDeleteShader(v);
    glDeleteShader(f);
    GLint ok = 0;
    glGetProgramiv(id, GL_LINK_STATUS, &ok);
    if (ok == 0) throw std::runtime_error("Shader program could not be linked");
    return id;
}

// ---- Meshes ------------------------------------------------------------------------------------

Renderer::Gpu Renderer::upload(const indexed_triangle_set &mesh)
{
    Gpu gpu;
    if (mesh.indices.empty()) return gpu;
    glGenVertexArrays(1, &gpu.vao);
    glGenBuffers(1, &gpu.vertices);
    glGenBuffers(1, &gpu.indices);
    glBindVertexArray(gpu.vao);
    glBindBuffer(GL_ARRAY_BUFFER, gpu.vertices);
    glBufferData(GL_ARRAY_BUFFER, GLsizeiptr(mesh.vertices.size() * sizeof(Vec3f)), mesh.vertices.data(), GL_STATIC_DRAW);
    glEnableVertexAttribArray(0);
    glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, sizeof(Vec3f), nullptr);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, gpu.indices);
    glBufferData(GL_ELEMENT_ARRAY_BUFFER, GLsizeiptr(mesh.indices.size() * sizeof(Vec3i32)), mesh.indices.data(), GL_STATIC_DRAW);
    glBindVertexArray(0);
    gpu.count = GLsizei(mesh.indices.size() * 3);
    return gpu;
}

Renderer::Gpu &Renderer::gpu(const Frame::Item &item)
{
    auto found = m_meshes.find(item.mesh);
    if (found == m_meshes.end()) {
        Gpu uploaded   = upload(*item.mesh);
        uploaded.owner = item.key;
        found          = m_meshes.emplace(item.mesh, std::move(uploaded)).first;
    }
    return found->second;
}

void Renderer::release(Gpu &gpu)
{
    if (gpu.vao != 0) glDeleteVertexArrays(1, &gpu.vao);
    if (gpu.vertices != 0) glDeleteBuffers(1, &gpu.vertices);
    if (gpu.indices != 0) glDeleteBuffers(1, &gpu.indices);
    gpu = Gpu();
}

void Renderer::free_unused_meshes(const Frame &frame)
{
    std::set<const void *> used;
    for (const auto *list : {&frame.opaque, &frame.transparent, &frame.shadows, &frame.over})
        for (const Frame::Item &item : *list) used.insert(item.mesh);
    for (auto it = m_meshes.begin(); it != m_meshes.end();)
        if (used.count(it->first) == 0) {
            release(it->second);
            it = m_meshes.erase(it);
        } else
            ++it;
}

// ---- Plate -------------------------------------------------------------------------------------

void Renderer::load_texture(const std::string &file)
{
    if (m_bed_texture != 0) glDeleteTextures(1, &m_bed_texture);
    m_bed_texture = 0;
    if (file.empty() || !boost::filesystem::exists(file)) return;
    const Image image = boost::iends_with(file, ".svg") ? load_svg_image(file, 2048) : load_png(file);
    if (image.rgba.empty()) return;
    glGenTextures(1, &m_bed_texture);
    glBindTexture(GL_TEXTURE_2D, m_bed_texture);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, image.width, image.height, 0, GL_RGBA, GL_UNSIGNED_BYTE, image.rgba.data());
    glGenerateMipmap(GL_TEXTURE_2D);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR_MIPMAP_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    glBindTexture(GL_TEXTURE_2D, 0);
}

void Renderer::set_bed(const BedData &bed)
{
    m_bed = bed;
    release(m_bed_model);
    release(m_bed_plate);
    load_texture(bed.texture_file);

    Polygon outline;
    for (const Vec2f &p : bed.outline) outline.points.push_back(scaled(Vec2d(p.cast<double>())));
    indexed_triangle_set plate;
    for (const Vec2f &p : triangulate_expolygon_2f(ExPolygon(outline), NORMALS_UP)) plate.vertices.emplace_back(p.x(), p.y(), 0.f);
    for (int i = 0; i + 2 < int(plate.vertices.size()); i += 3) plate.indices.emplace_back(i, i + 1, i + 2);
    m_bed_plate = upload(plate);

    if (!bed.model_file.empty() && boost::filesystem::exists(bed.model_file)) {
        TriangleMesh mesh;
        if (mesh.ReadSTLFile(bed.model_file.c_str())) {
            // The file is centred on the plate; the top goes just under z = 0.
            const Vec2f center = 0.5f * (bed.min + bed.max);
            mesh.translate(center.x(), center.y(), -0.45f);
            m_bed_model = upload(mesh.its);
        }
    }

    m_bed_grid.clear();
    m_bed_grid_bold.clear();
    auto lines = [&](int axis) {
        const float low = bed.min[axis], high = bed.max[axis];
        for (int i = int(std::ceil(low / 10.f)); float(i) * 10.f <= high + 0.01f; ++i) {
            Polyline line;
            Vec2d    a, b;
            a[axis] = b[axis] = i * 10.;
            a[1 - axis]       = bed.min[1 - axis] - 1.;
            b[1 - axis]       = bed.max[1 - axis] + 1.;
            line.points       = {scaled(a), scaled(b)};
            for (const Polyline &piece : intersection_pl(Polylines{line}, Polygons{outline}))
                for (const Point *p : {&piece.points.front(), &piece.points.back()})
                    (i % 5 == 0 ? m_bed_grid_bold : m_bed_grid).emplace_back(float(unscaled(p->x())), float(unscaled(p->y())), -0.015f);
        }
    };
    lines(0);
    lines(1);
    for (size_t i = 0; i < bed.outline.size(); ++i)
        for (const Vec2f &p : {bed.outline[i], bed.outline[(i + 1) % bed.outline.size()]}) m_bed_grid_bold.emplace_back(p.x(), p.y(), -0.015f);
}

void Renderer::draw_lines(const std::vector<Vec3f> &points, const Matrix4f &matrix, const ColorRGBA &color)
{
    if (points.empty()) return;
    glUseProgram(m_flat_program);
    set_matrix(m_flat_program, "matrix", matrix);
    set_color(m_flat_program, "color", color);
    glBindVertexArray(m_dynamic_vao);
    glBindBuffer(GL_ARRAY_BUFFER, m_dynamic_vbo);
    glBufferData(GL_ARRAY_BUFFER, GLsizeiptr(points.size() * sizeof(Vec3f)), points.data(), GL_STREAM_DRAW);
    glDrawArrays(GL_LINES, 0, GLsizei(points.size()));
    glBindVertexArray(0);
}

void Renderer::draw_bed(const Frame &frame, const Matrix4f &matrix)
{
    const Room &around = room(frame.look);
    const bool from_below = frame.camera.elevation < 0.;
    glEnable(GL_BLEND);
    glBlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    glDisable(GL_CULL_FACE);

    if (m_bed_model.count > 0 && !from_below) {
        const Matrix4f identity = Matrix4f::Identity();
        glUseProgram(m_mesh_program);
        set_matrix(m_mesh_program, "model", identity);
        set_matrix(m_mesh_program, "view", frame.camera.view_matrix().cast<float>());
        set_matrix(m_mesh_program, "projection", frame.camera.projection_matrix().cast<float>());
        set_color(m_mesh_program, "color", around.bed);
        set_float(m_mesh_program, "polish", 0.16f * around.polish);
        for (const char *name : {"selected", "outside", "flipped", "overhang", "below"}) set_float(m_mesh_program, name, 0.f);
        glUniform2f(glGetUniformLocation(m_mesh_program, "band"), 0.f, 0.f);
        glBindVertexArray(m_bed_model.vao);
        glDrawElements(GL_TRIANGLES, m_bed_model.count, GL_UNSIGNED_INT, nullptr);
    }
    glDepthMask(GL_FALSE);
    // From above the plate is drawn first: painting it in order leaves nothing to depth precision.
    if (!from_below) glDisable(GL_DEPTH_TEST);
    glEnable(GL_POLYGON_OFFSET_FILL);
    if (m_bed_plate.count > 0) {
        Matrix4f lowered = Matrix4f::Identity();
        lowered(2, 3)    = -0.04f;
        const Matrix4f placed = matrix * lowered;
        glBindVertexArray(m_bed_plate.vao);
        if (m_bed_model.count == 0 || from_below) {
            glUseProgram(m_flat_program);
            set_matrix(m_flat_program, "matrix", placed);
            const float opacity = from_below ? 0.25f : 1.f;
            set_color(m_flat_program, "color", {around.plate.r(), around.plate.g(), around.plate.b(), opacity});
            glPolygonOffset(2.f, 2.f);
            glDrawElements(GL_TRIANGLES, m_bed_plate.count, GL_UNSIGNED_INT, nullptr);
        }
        if (m_bed_texture != 0) {
            glUseProgram(m_texture_program);
            set_matrix(m_texture_program, "matrix", placed);
            glUniform4f(glGetUniformLocation(m_texture_program, "area"), m_bed.min.x(), m_bed.min.y(), m_bed.max.x() - m_bed.min.x(), m_bed.max.y() - m_bed.min.y());
            set_float(m_texture_program, "opacity", from_below ? 0.2f : 1.f);
            glActiveTexture(GL_TEXTURE0);
            glBindTexture(GL_TEXTURE_2D, m_bed_texture);
            glUniform1i(glGetUniformLocation(m_texture_program, "image"), 0);
            glPolygonOffset(1.f, 1.f);
            glDrawElements(GL_TRIANGLES, m_bed_plate.count, GL_UNSIGNED_INT, nullptr);
            glBindTexture(GL_TEXTURE_2D, 0);
        }
    }
    glDisable(GL_POLYGON_OFFSET_FILL);
    const float ink = around.ink, strength = from_below ? 0.4f : 1.f;
    draw_lines(m_bed_grid, matrix, ColorRGBA(ink, ink, ink, 0.07f * strength));
    draw_lines(m_bed_grid_bold, matrix, ColorRGBA(ink, ink, ink, 0.20f * strength));
    glEnable(GL_DEPTH_TEST);
    glDepthMask(GL_TRUE);
    glBindVertexArray(0);
}

// ---- Frame -------------------------------------------------------------------------------------

void Renderer::draw_items(const std::vector<Frame::Item> &items, const Frame &frame, const Matrix4f &view, const Matrix4f &projection)
{
    if (items.empty()) return;
    glUseProgram(m_mesh_program);
    set_matrix(m_mesh_program, "view", view);
    set_matrix(m_mesh_program, "projection", projection);
    set_float(m_mesh_program, "below", frame.thumbnail ? 0.f : 1.f);
    set_float(m_mesh_program, "polish", frame.thumbnail ? 0.f : 0.32f * room(frame.look).polish);
    for (const Frame::Item &item : items) {
        if (item.mesh == nullptr || item.mesh->indices.empty()) continue;
        const Gpu &mesh = gpu(item);
        set_matrix(m_mesh_program, "model", item.model);
        set_color(m_mesh_program, "color", item.color);
        set_float(m_mesh_program, "selected", item.selected ? 1.f : 0.f);
        set_float(m_mesh_program, "outside", item.outside ? 1.f : 0.f);
        set_float(m_mesh_program, "flipped", item.flipped ? 1.f : 0.f);
        set_float(m_mesh_program, "overhang", item.overhangs ? frame.overhang_cos : 0.f);
        glUniform2f(glGetUniformLocation(m_mesh_program, "band"), item.band.x(), item.band.y());
        glBindVertexArray(mesh.vao);
        glDrawElements(GL_TRIANGLES, mesh.count, GL_UNSIGNED_INT, nullptr);
    }
    glBindVertexArray(0);
}

bool Renderer::draw(const Frame &frame, int width, int height, const Layers &layers)
{
    glViewport(0, 0, width, height);
    glDisable(GL_SCISSOR_TEST);
    glDepthMask(GL_TRUE);
    glClearColor(0.f, 0.f, 0.f, 0.f);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);

    const Matrix4f view = frame.camera.view_matrix().cast<float>(), projection = frame.camera.projection_matrix().cast<float>();
    const Matrix4f matrix = (frame.camera.projection_matrix() * frame.camera.view_matrix()).cast<float>();
    if (!frame.thumbnail) {
        glDisable(GL_DEPTH_TEST);
        glDisable(GL_BLEND);
        glUseProgram(m_sky_program);
        const Room &around = room(frame.look);
        set_color(m_sky_program, "low", around.low);
        set_color(m_sky_program, "high", around.high);
        set_float(m_sky_program, "polish", around.polish);
        glBindVertexArray(m_empty_vao);
        glDrawArrays(GL_TRIANGLES, 0, 3);
        glBindVertexArray(0);
    }
    glEnable(GL_DEPTH_TEST);
    glDepthFunc(GL_LESS);

    const bool bed_last = frame.camera.elevation < 0.;
    if (frame.bed && !bed_last) draw_bed(frame, matrix);

    glDisable(GL_BLEND);
    glDisable(GL_CULL_FACE); // shows meshes with holes or wrong normals too
    if (frame.gcode) {
        libvgcode::Mat4x4 v, p;
        std::copy_n(view.data(), 16, v.data());
        std::copy_n(projection.data(), 16, p.data());
        glEnable(GL_CULL_FACE);
        const bool more = !layers || layers(v, p);
        if (!layers) m_viewer.render(v, p);
        glDisable(GL_CULL_FACE);
        glBindVertexArray(0);
        if (!more) return false;
    }
    draw_items(frame.opaque, frame, view, projection);

    if (frame.bed && bed_last) draw_bed(frame, matrix);

    glEnable(GL_BLEND);
    glBlendFuncSeparate(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA, GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    glDepthMask(GL_FALSE);
    draw_items(frame.transparent, frame, view, projection);

    if (frame.cut_plane) {
        const std::vector<Vec3f> corners = {{-1.f, -1.f, 0.f}, {1.f, -1.f, 0.f}, {1.f, 1.f, 0.f}, {-1.f, -1.f, 0.f}, {1.f, 1.f, 0.f}, {-1.f, 1.f, 0.f}};
        glUseProgram(m_flat_program);
        set_matrix(m_flat_program, "matrix", matrix * frame.cut_matrix);
        set_color(m_flat_program, "color", ColorRGBA(0.20f, 0.72f, 1.f, 0.30f));
        glBindVertexArray(m_dynamic_vao);
        glBindBuffer(GL_ARRAY_BUFFER, m_dynamic_vbo);
        glBufferData(GL_ARRAY_BUFFER, GLsizeiptr(corners.size() * sizeof(Vec3f)), corners.data(), GL_STREAM_DRAW);
        glDrawArrays(GL_TRIANGLES, 0, GLsizei(corners.size()));
        glBindVertexArray(0);
    }

    // Corner brackets around what is selected.
    std::vector<Vec3f> brackets;
    for (const BoundingBoxf3 &box : frame.selection_boxes) {
        const Vec3f low = box.min.cast<float>(), size = box.size().cast<float>();
        for (int i = 0; i < 8; ++i) {
            const Vec3f corner(low.x() + (i & 1 ? size.x() : 0.f), low.y() + (i & 2 ? size.y() : 0.f), low.z() + (i & 4 ? size.z() : 0.f));
            for (int axis = 0; axis < 3; ++axis) {
                Vec3f end = corner;
                end[axis] += ((i >> axis) & 1 ? -1.f : 1.f) * std::min(size[axis] * 0.25f, 12.f);
                brackets.push_back(corner);
                brackets.push_back(end);
            }
        }
    }
    glLineWidth(2.f);
    draw_lines(brackets, matrix, ColorRGBA(0.20f, 0.72f, 1.f, 1.f));
    glDepthMask(GL_TRUE);

    // Over what they hide, and only their side in front: their depth first, then their colour.
    if (!frame.shadows.empty()) {
        glColorMask(GL_FALSE, GL_FALSE, GL_FALSE, GL_FALSE);
        draw_items(frame.shadows, frame, view, projection);
        glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
        glDepthFunc(GL_LEQUAL);
        draw_items(frame.shadows, frame, view, projection);
        glDepthFunc(GL_LESS);
    }
    glDisable(GL_BLEND);
    if (!frame.over.empty()) {
        glClear(GL_DEPTH_BUFFER_BIT);
        draw_items(frame.over, frame, view, projection);
    }
    return true;
}

bool Renderer::swap()
{
    if (eglSwapBuffers(m_display, m_window)) return true;
    // Android took the window back: it will give another one.
    BOOST_LOG_TRIVIAL(warning) << "View: the window is gone, EGL error " << eglGetError();
    detach();
    return false;
}

double Renderer::wait_for_gpu()
{
    const auto   start = std::chrono::steady_clock::now();
    const GLsync fence = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
    if (fence == nullptr) {
        glFinish();
    } else {
        // Never for ever: a driver in trouble must not take this thread with it.
        for (int i = 0; i < 40 && glClientWaitSync(fence, GL_SYNC_FLUSH_COMMANDS_BIT, 50000000) == GL_TIMEOUT_EXPIRED; ++i) {}
        glDeleteSync(fence);
    }
    return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
}

void Renderer::learn(size_t drawn, bool light, double milliseconds)
{
    size_t &most = m_speed.segments;
    if (milliseconds > SLOW && drawn > SEGMENTS_LEAST) {
        most        = std::max(SEGMENTS_LEAST, size_t(double(std::min(drawn, most)) * std::clamp(GOAL / milliseconds, 0.35, 0.85)));
        m_too_many = drawn; // not again before long: the picture would go back and forth between two amounts of details
    } else if (milliseconds < FAST) {
        m_too_many = std::min(SEGMENTS_MOST, m_too_many + m_too_many / 200);
        if (light) most = std::max(most, std::min({SEGMENTS_MOST, m_too_many - 1, most + most / 3}));
    }
}

bool Renderer::draw_window(const Frame &frame)
{
    if (m_window == EGL_NO_SURFACE) return false;
    EGLint width = 0, height = 0;
    eglQuerySurface(m_display, m_window, EGL_WIDTH, &width);
    eglQuerySurface(m_display, m_window, EGL_HEIGHT, &height);
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    bool   light = false;
    size_t drawn = 0;
    if (frame.gcode) {
        m_viewer.set_budget(m_speed.segments);
        light = m_viewer.is_light();
        drawn = m_viewer.get_drawn_segments_count();
    }
    const auto start = std::chrono::steady_clock::now();
    draw(frame, width, height);
    if (!swap()) return false;
    wait_for_gpu();
    const double taken = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
    if (frame.gcode) learn(drawn, light, taken);
    m_speed.width   = width;
    m_speed.height  = height;
    m_speed.last    = taken;
    m_speed.longest = std::max(m_speed.longest, taken);
    ++m_speed.pictures;
    if (light) ++m_speed.light;
    return light;
}

bool Renderer::draw_window_whole(const Frame &frame, const std::function<bool()> &stop)
{
    if (m_window == EGL_NO_SURFACE) return true;
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    const auto start  = std::chrono::steady_clock::now();
    const bool all    = draw(frame, m_speed.width, m_speed.height, [&](const libvgcode::Mat4x4 &view, const libvgcode::Mat4x4 &projection) {
        const size_t count = m_viewer.get_shown_segments_count();
        for (size_t first = 0; first < count || first == 0;) {
            const size_t part = m_rate == 0. ? SEGMENTS_LEAST : std::clamp(size_t(m_rate * PART), SEGMENTS_LEAST, SEGMENTS_MOST);
            const auto   from = std::chrono::steady_clock::now();
            m_viewer.render_part(view, projection, first, part);
            wait_for_gpu();
            const double taken = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - from).count();
            if (first + part <= count) m_rate = double(part) / std::max(taken, 0.1);
            first += part;
            if (stop()) return false;
        }
        return true;
    });
    if (!all) {
        ++m_speed.stopped;
        return false;
    }
    if (!swap()) return true;
    wait_for_gpu();
    m_speed.whole_last = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
    ++m_speed.whole;
    return true;
}

void Renderer::release(Target &target)
{
    if (target.fbo != 0) {
        glDeleteFramebuffers(1, &target.fbo);
        glDeleteFramebuffers(1, &target.resolve_fbo);
        glDeleteRenderbuffers(1, &target.color);
        glDeleteRenderbuffers(1, &target.depth);
        glDeleteRenderbuffers(1, &target.resolve);
    }
    target = Target();
}

std::vector<uint8_t> Renderer::draw_offscreen(const Frame &frame, int width, int height, size_t segments)
{
    if (m_target.width != width || m_target.height != height) {
        release(m_target);
        GLint samples = 0;
        glGetIntegerv(GL_MAX_SAMPLES, &samples);
        samples = std::min(samples, 4);
        glGenFramebuffers(1, &m_target.fbo);
        glGenFramebuffers(1, &m_target.resolve_fbo);
        glGenRenderbuffers(1, &m_target.color);
        glGenRenderbuffers(1, &m_target.depth);
        glGenRenderbuffers(1, &m_target.resolve);
        glBindRenderbuffer(GL_RENDERBUFFER, m_target.color);
        glRenderbufferStorageMultisample(GL_RENDERBUFFER, samples, GL_RGBA8, width, height);
        glBindRenderbuffer(GL_RENDERBUFFER, m_target.depth);
        glRenderbufferStorageMultisample(GL_RENDERBUFFER, samples, GL_DEPTH_COMPONENT24, width, height);
        glBindRenderbuffer(GL_RENDERBUFFER, m_target.resolve);
        glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8, width, height);
        glBindFramebuffer(GL_FRAMEBUFFER, m_target.fbo);
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, m_target.color);
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, m_target.depth);
        glBindFramebuffer(GL_FRAMEBUFFER, m_target.resolve_fbo);
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, m_target.resolve);
        m_target.width  = width;
        m_target.height = height;
    }
    glBindFramebuffer(GL_FRAMEBUFFER, m_target.fbo);
    if (frame.gcode) m_viewer.set_budget(segments);
    draw(frame, width, height);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, m_target.fbo);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, m_target.resolve_fbo);
    glBlitFramebuffer(0, 0, width, height, 0, 0, width, height, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    glBindFramebuffer(GL_FRAMEBUFFER, m_target.resolve_fbo);
    std::vector<uint8_t> pixels(size_t(width) * height * 4);
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
    glReadPixels(0, 0, width, height, GL_RGBA, GL_UNSIGNED_BYTE, pixels.data());
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    return pixels;
}
} // namespace sc
