// The 3D view: plate, models, painting and G-code preview, drawn with OpenGL ES 3 from its own thread.
#pragma once
#include <array>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <thread>
#include <vector>

#include "libslic3r/BuildVolume.hpp"
#include "libslic3r/Color.hpp"
#include "libslic3r/GCode/GCodeProcessor.hpp"
#include "libslic3r/GCode/ThumbnailData.hpp"
#include "libslic3r/Model.hpp"

#include "camera.hpp"
#include "handles.hpp"
#include "look.hpp"
#include "speed.hpp"

namespace sc {
using namespace Slic3r;

enum class PaintKind { None = -1, Support = 0, Seam = 1, Color = 2, Fuzzy = 3 };

// Reference to a painting of the model, only valid while set_scene() runs.
struct PaintSource
{
    uint64_t                timestamp = 0;
    const FacetsAnnotation *facets    = nullptr;
    const ModelVolume      *volume    = nullptr;
};

struct SceneVolume
{
    size_t                              object_id = 0, instance_id = 0, volume_id = 0;
    std::shared_ptr<const TriangleMesh> mesh;
    Transform3d                         world = Transform3d::Identity();
    ModelVolumeType                     type  = ModelVolumeType::MODEL_PART;
    int                                 extruder  = 1;
    bool                                printable = true, outside = false;
    std::optional<Transform3d>          stamp; // a text or a drawing: where it is on the surface, which it looks away from
    bool                                inlaid = false; // it is level with the object, in another colour
    std::array<PaintSource, 4>          paint;
    // To turn it or to change its size: what stays in place then, whether it falls back on the plate, and what is around it.
    Vec3d                               pivot = Vec3d::Zero();
    bool                                drops = true;
    std::shared_ptr<const TriangleMesh> hull;
};

struct Pick
{
    size_t object_id = 0, instance_id = 0, volume_id = 0;
    int    facet     = -1;
    Vec3f  mesh_hit  = Vec3f::Zero(); // in the part's own coordinates
    Vec3d  hit       = Vec3d::Zero(), normal = Vec3d::UnitZ(); // world
};

class Renderer;

class View
{
    struct Volume
    {
        SceneVolume   source;
        BoundingBoxf3 box; // world
    };
    using PaintMeshes = std::vector<indexed_triangle_set>; // one mesh per state
    struct Paint
    {
        uint64_t                           timestamp = 0;
        std::shared_ptr<const PaintMeshes> meshes;
    };
    using PaintKey = std::pair<size_t, int>; // volume, kind

public:
    struct Shot
    {
        std::vector<Volume>       volumes;
        std::map<PaintKey, Paint> paint;
        std::vector<ColorRGBA>    palette;
        // Drawn with them, in the coordinates of the plate.
        std::vector<std::pair<std::shared_ptr<const indexed_triangle_set>, ColorRGBA>> extra;
    };

    View();
    ~View();
    // Stops the drawing thread and frees OpenGL resources.
    void stop();

    // ---- output
    // Called by the main thread of the app: does not wait for the drawing. Null takes the window back.
    bool    attach_window(void *native_window, int width, int height);
    void    resize(int width, int height);
    // Nothing is drawn from the return of pause(true) to pause(false).
    void    pause(bool on);
    bool    paused();
    // segments: of the layers, at most. 0: all of them.
    bool    read(int width, int height, uint8_t *rgba);
    void    set_read_segments(size_t segments) { m_read_segments = segments; }
    Speed   speed();
    int64_t revision();
    // Bottom row first, as the desktop application stores it. Without wait, none when the view is paused.
    ThumbnailData thumbnail(int width, int height, const Shot *shot = nullptr, bool wait = true);
    // The scene as it is now, for thumbnails made later.
    Shot capture();
    // Another scene, that only thumbnails will show. What it shares with the one on the screen is not computed again.
    Shot prepare(std::vector<SceneVolume> volumes, std::vector<ColorRGBA> palette);
    // The layers of the preview in the colours of their filaments, as a thumbnail. box: of what is to be seen.
    ThumbnailData layers_picture(const BoundingBoxf3 &box, int width, int height);

    // ---- content
    void set_bed(const BuildVolume &volume, const std::string &model_file, const std::string &texture_file);
    void show_bed(bool on);
    void set_scene(std::vector<SceneVolume> volumes, std::vector<ColorRGBA> palette);
    // part: the one worked on, inside these copies of its object. The rest is only a shadow around it.
    void set_selection(std::set<size_t> instances, size_t part = 0);
    void set_cut_plane(bool visible, const Transform3d &placement, double size);
    // Shapes a tool shows over the plate, in its coordinates. hidden: an instance that is not drawn meanwhile.
    struct Mark
    {
        std::shared_ptr<const indexed_triangle_set> mesh;
        Transform3d                                 world = Transform3d::Identity();
        ColorRGBA                                   color;
        Vec3d                                       pixels = Vec3d::Zero(); // along these axes of its own, of the screen rather than mm. Then nothing hides it.
    };
    void set_marks(std::vector<Mark> marks, size_t hidden = 0);
    // Points out what of an object is between two heights. 0: nothing.
    void set_band(size_t object, double from, double to);
    void set_look(Look look);
    void set_paint(PaintKind kind, float overhang_angle_deg);
    // Live painting of one part: triangles per state, replacing the stored ones until the next scene.
    void set_live_paint(size_t volume_id, PaintKind kind, std::vector<indexed_triangle_set> per_state);
    void set_wipe_tower(bool visible, const Vec3d &size, const Transform3d &placement);

    void drag(const Vec3d &delta);
    // What the finger takes to turn, move or size the selection. dp: pixels of the picture in one of the units in which the app draws.
    void set_handles(HandleKind kind, double dp);
    // The one at a pixel, 0 when there is none.
    int  grip(double x, double y);
    struct Hold
    {
        int   id = 0;
        Vec3d axis = Vec3d::Zero();
        Held  held; // degrees around the axis, mm along it, or how many times larger
    };
    // A finger takes the one at this pixel, then moves: the selection follows, on the screen only and until the next scene. id 0:
    // there is nothing to hold any more.
    Hold take(double x, double y);
    Hold hold(double x, double y);
    // back: it was for nothing.
    void let_go(bool back);
    // A text or a drawing goes where a pixel meets the matter of its object, on the screen only and until the next scene.
    // False when there is none. Without a part, all is back where it was.
    bool slide(size_t instance, size_t part, const Vec2d &from, const Vec2d &to, Pick &out);
    // Where to write on an object: in the middle of the flat face that one sees best, with room around it for this radius in mm, away
    // from what is already written. Without a flat face, the point one sees closest to its middle.
    bool front(size_t instance, double radius, Pick &out);
    // The point of its matter closest to one, all on the plate, without looking at a part of it.
    bool nearest(size_t instance, size_t part, const Vec3d &point, Pick &out);

    // ---- preview
    void show_preview(bool on);
    // Takes the moves: the view keeps them in its own way.
    void load_preview(GCodeProcessorResult &gcode, std::vector<std::string> colors);
    void clear_preview();
    struct PreviewInfo
    {
        std::vector<float>   layer_z, layer_times;
        std::vector<uint8_t> roles, options;
        std::vector<float>   role_times;
        float                travel_time = 0.f, total_time = 0.f;
    };
    PreviewInfo preview_info();
    struct Legend
    {
        std::vector<std::pair<float, std::array<uint8_t, 3>>> range; // value, colour
    };
    Legend  set_preview_mode(int view_type);
    void    set_preview_layers(int first, int last);
    void    set_preview_moves(int64_t last_move); // -1: whole layer
    struct MoveInfo
    {
        int64_t first = 0, last = 0, current = 0;
        float   x = 0, y = 0, z = 0, speed = 0, flow = 0, width = 0, height = 0, fan = 0, temperature = 0, time = 0;
        int     role = 0, type = 0;
        uint32_t gcode_line = 0;
    };
    MoveInfo move_info();
    void     toggle_preview(bool option, int id, bool visible);
    std::array<uint8_t, 3> role_color(int role);

    // ---- camera and picking
    void gesture(int kind, double a, double b, double c);
    void look(const std::string &direction);
    void frame(bool selection_only);
    // Brings what is selected close enough to work on, unless one sees it well already, and keeps it so when the panels change.
    // Again: keeps it in sight as it grows, if the user has not moved the view since.
    void approach(bool again);
    // Pixels of the picture that the app covers.
    void set_margins(double left, double top, double right, double bottom);
    bool pick(double x, double y, Pick &out);
    bool ray(double x, double y, Vec3d &origin, Vec3d &direction);
    bool project(const Vec3d &point, Vec2d &pixel);
    Camera camera();
    // For a mesh of the scene: where a ray first meets it, in units of its direction, and the facet. Nothing when it misses.
    // Everything is in the coordinates of the mesh.
    using Ray = std::function<std::optional<std::pair<double, int>>(const Vec3d &from, const Vec3d &along)>;
    Ray ray_to(const TriangleMesh *mesh);

private:
    using Job = std::function<void(Renderer &)>;
    void run();
    // Runs on the drawing thread and waits for it. Without wait, not at all when the view is paused: then false.
    bool on_gl(const Job &job, bool wait = true);
    void post(Job job);
    void touch();
    BoundingBoxf3 content_box(bool selection_only);

    std::thread             m_thread;
    std::mutex              m_queue_mutex;
    std::condition_variable m_wake, m_rests_now;
    std::deque<Job>         m_jobs;
    bool                    m_quit = false, m_paused = false, m_resting = false;
    bool                    m_dirty = false;
    std::atomic<int64_t>    m_revision{0};
    std::atomic<size_t>     m_read_segments{0};

    // ---- everything below is protected by m_state_mutex
    struct RayMesh;

    struct Frame build_frame();
    Camera       current_camera();
    Camera       next_camera();
    void         move_camera(const Camera &to);
    ColorRGBA    filament_color(int extruder) const { return color_of(m_palette, extruder); }
    static ColorRGBA color_of(const std::vector<ColorRGBA> &palette, int extruder);
    // What the finger moves: the part worked on, or whole objects.
    bool         in_hand(const Volume &volume) const { return m_selection.count(volume.source.instance_id) != 0 && (m_part == 0 || volume.source.volume_id == m_part); }
    Transform3d  shown_at(const Volume &volume) const;
    Vec3d        pivot_of(const Volume &volume) const { return m_part == 0 ? volume.source.pivot : Vec3d(volume.source.world.translation()); }
    std::vector<Handle> handles(const Camera &camera) const;
    void         find_rests(const Handle &handle);
    void         drop();
    void         forget_hold();
    // What a pixel meets first among these parts. One of rank 2 comes before those of rank 1, even behind them; 0 is not there.
    bool         cast(const Camera &camera, double x, double y, Pick &out, const std::function<int(const Volume &)> &rank);

    Speed                                 m_speed;
    std::mutex                            m_state_mutex;
    Camera                                m_camera, m_camera_from;
    std::chrono::steady_clock::time_point m_camera_since{};
    bool                                  m_margins = false;
    // What the app put in the middle, until the user moves the view.
    enum class Framed { No, All, Selection, Close } m_framed = Framed::No;
    std::vector<Volume>                   m_volumes;
    std::vector<ColorRGBA>                m_palette;
    std::map<PaintKey, Paint>             m_paint, m_live_paint;
    std::map<const TriangleMesh *, std::shared_ptr<RayMesh>> m_ray_meshes;
    std::set<size_t>                      m_selection;
    size_t                                m_part = 0;
    Vec3d                                 m_drag = Vec3d::Zero();
    Matrix3d                              m_shape = Matrix3d::Identity(); // turned or sized by a handle, around the pivot of each
    std::map<size_t, double>              m_lift;                         // then on the plate again, for each instance
    HandleKind                            m_handles = HandleKind::None;
    double                                m_dp      = 1.;
    std::optional<Holding>                m_holding;
    Held                                  m_held;
    std::vector<Rest>                     m_rests;
    size_t                                m_slid = 0; // the part that slides, and by how much in its own coordinates
    Transform3d                           m_slide = Transform3d::Identity();
    std::vector<Mark>                     m_marks;
    size_t                                m_hidden = 0, m_band_object = 0;
    Vec2f                                 m_band = Vec2f::Zero();
    BoundingBoxf3                         m_bed_box;
    bool                                  m_bed = true;
    Look                                  m_look = Look::dark;
    PaintKind                             m_paint_kind = PaintKind::None;
    float                                 m_overhang_angle = 0.f;
    bool                                  m_cut_visible = false, m_tower_visible = false;
    Transform3d                           m_cut_matrix = Transform3d::Identity(), m_tower_matrix = Transform3d::Identity();
    std::shared_ptr<indexed_triangle_set> m_unit_cube;
    bool                                  m_preview = false, m_preview_loaded = false;
    BoundingBoxf3                         m_preview_box;
};
} // namespace sc
