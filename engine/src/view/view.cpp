#include "view.hpp"

#include <future>

#ifdef __ANDROID__
#include <android/native_window.h>
#endif

#include <boost/log/trivial.hpp>

#include "libslic3r/AABBTreeIndirect.hpp"
#include "libslic3r/Emboss.hpp"
#include "libslic3r/Geometry.hpp"
#include "engine.h"
#include "renderer.hpp"
#include "slic3r/GUI/LibVGCode/LibVGCodeWrapper.hpp"
#include "workers.hpp"

namespace sc {
namespace {
constexpr double ANIMATION_SECONDS = 0.28;
const ColorRGBA  ENFORCER(0.30f, 0.52f, 1.0f, 1.f), BLOCKER(1.0f, 0.36f, 0.33f, 1.f), FUZZY(0.62f, 0.45f, 0.95f, 1.f);
} // namespace

struct View::RayMesh
{
    std::shared_ptr<const TriangleMesh> mesh;
    AABBTreeIndirect::Tree3f            tree;
};

View::View()
{
    m_unit_cube = std::make_shared<indexed_triangle_set>(its_make_cube(1., 1., 1.));
    m_thread    = std::thread([this] { run(); });
}

View::~View() { stop(); }

void View::stop()
{
    {
        std::lock_guard<std::mutex> lock(m_queue_mutex);
        m_quit = true;
    }
    m_wake.notify_all();
    if (m_thread.joinable()) m_thread.join();
}

// ---- Drawing thread ----------------------------------------------------------------------------

void View::run()
{
    std::unique_ptr<Renderer> renderer;
    std::string               error;
    try {
        renderer = std::make_unique<Renderer>();
    } catch (const std::exception &e) {
        error = e.what();
        BOOST_LOG_TRIVIAL(error) << "View: " << error;
        std::lock_guard<std::mutex> state(m_state_mutex);
        m_speed.gpu = error; // where the ones who look for the reason will see it
    }
    come_first();
    using Clock = std::chrono::steady_clock;
    Clock::time_point ready{};         // for the next picture: some time stays for the rest of the phone
    Clock::time_point still{};         // when what does not move any more is drawn whole
    bool              partial = false; // the window does not show everything
    const auto        busy    = [this] { return m_quit || m_paused || !m_jobs.empty(); };

    std::unique_lock<std::mutex> lock(m_queue_mutex);
    while (true) {
        while (!m_jobs.empty() && !m_paused) {
            Job job = std::move(m_jobs.front());
            m_jobs.pop_front();
            lock.unlock();
            // A job that never runs breaks its promise and on_gl() reports it.
            if (renderer) job(*renderer);
            job = nullptr;
            lock.lock();
        }
        if (m_quit) break;
        if (m_paused) {
            m_resting = true;
            m_rests_now.notify_all();
            m_wake.wait(lock, [this] { return m_quit || !m_paused; });
            m_resting = false;
            m_dirty   = true;
            continue;
        }
        if (!renderer || !renderer->has_window()) {
            m_wake.wait(lock, busy);
            continue;
        }
        const Clock::time_point now = Clock::now();
        if (m_dirty && now < ready) {
            m_wake.wait_until(lock, ready, busy);
        } else if (m_dirty) {
            m_dirty = false;
            lock.unlock();
            const Frame frame = build_frame();
            renderer->free_unused_meshes(frame);
            partial = renderer->draw_window(frame);
            bool animating;
            {
                std::lock_guard<std::mutex> state(m_state_mutex);
                m_speed   = renderer->speed();
                animating = std::chrono::duration<double>(Clock::now() - m_camera_since).count() < ANIMATION_SECONDS;
            }
            const Clock::time_point done = Clock::now();
            still = done + std::chrono::milliseconds(140);
            ready = std::max(now + std::chrono::milliseconds(7), done + (done - now) / 5);
            lock.lock();
            if (animating) m_dirty = true;
        } else if (partial && now < still) {
            m_wake.wait_until(lock, still, [&] { return busy() || m_dirty; });
        } else if (partial) {
            lock.unlock();
            const bool all = renderer->draw_window_whole(build_frame(), [&] {
                std::lock_guard<std::mutex> guard(m_queue_mutex);
                return busy() || m_dirty;
            });
            {
                std::lock_guard<std::mutex> state(m_state_mutex);
                m_speed = renderer->speed();
            }
            lock.lock();
            if (all) partial = false;
        } else {
            m_wake.wait(lock, [&] { return busy() || m_dirty; });
        }
    }
}

void View::post(Job job)
{
    {
        std::lock_guard<std::mutex> lock(m_queue_mutex);
        m_jobs.push_back(std::move(job));
    }
    m_wake.notify_all();
}

void View::pause(bool on)
{
    std::unique_lock<std::mutex> lock(m_queue_mutex);
    m_paused = on;
    m_wake.notify_all();
    if (on) m_rests_now.wait(lock, [this] { return m_resting || m_quit || !m_paused; });
}

bool View::paused()
{
    std::lock_guard<std::mutex> lock(m_queue_mutex);
    return m_paused;
}

bool View::on_gl(const Job &job, bool wait)
{
    auto              done   = std::make_shared<std::promise<void>>();
    auto              taken  = std::make_shared<std::atomic<bool>>(false); // by the one that runs it, or that gives up
    std::future<void> future = done->get_future();
    post([done, taken, &job](Renderer &renderer) {
        if (taken->exchange(true)) return;
        try {
            job(renderer);
            done->set_value();
        } catch (...) {
            done->set_exception(std::current_exception());
        }
    });
    done.reset();
    while (!wait && future.wait_for(std::chrono::milliseconds(10)) != std::future_status::ready) {
        std::lock_guard<std::mutex> lock(m_queue_mutex);
        if (m_paused && !taken->exchange(true)) return false;
    }
    future.get();
    return true;
}

void View::touch()
{
    ++m_revision;
    {
        std::lock_guard<std::mutex> lock(m_queue_mutex);
        m_dirty = true;
    }
    m_wake.notify_all();
}

int64_t View::revision()
{
    std::lock_guard<std::mutex> lock(m_state_mutex);
    if (std::chrono::duration<double>(std::chrono::steady_clock::now() - m_camera_since).count() < ANIMATION_SECONDS + 0.05) ++m_revision;
    return m_revision;
}

// ---- Output ------------------------------------------------------------------------------------

bool View::attach_window(void *native_window, int width, int height)
{
    if (native_window == nullptr) {
        auto done = std::make_shared<std::promise<void>>();
        auto gone = done->get_future();
        post([done](Renderer &renderer) {
            renderer.detach();
            done->set_value();
        });
        done.reset();
        // Drawing may itself be waiting for the main thread to show its last picture. Then it finds the window gone by itself.
        return gone.wait_for(std::chrono::milliseconds(120)) == std::future_status::ready;
    }
#ifdef __ANDROID__
    ANativeWindow_acquire(static_cast<ANativeWindow *>(native_window));
    const std::shared_ptr<void> window(native_window, [](void *kept) { ANativeWindow_release(static_cast<ANativeWindow *>(kept)); });
#elif defined(__APPLE__)
    const std::shared_ptr<void> window(new sc_window(*static_cast<sc_window *>(native_window)), [](void *kept) {
        auto *const given = static_cast<sc_window *>(kept);
        given->release(given->owner);
        delete given;
    });
#else
    const std::shared_ptr<void> window(native_window, [](void *) {});
#endif
    post([window, width, height](Renderer &renderer) { renderer.attach(window, width, height); });
    resize(width, height);
    return true;
}

Speed View::speed()
{
    // Without a job, which would stop the picture being drawn.
    std::lock_guard<std::mutex> lock(m_state_mutex);
    return m_speed;
}

void View::resize(int width, int height)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        const bool first = m_camera.width <= 1;
        m_camera.width = m_camera_from.width = std::max(1, width);
        m_camera.height = m_camera_from.height = std::max(1, height);
        if (first && m_bed_box.defined) m_camera.frame(m_bed_box, 1.05);
    }
    touch();
}

bool View::read(int width, int height, uint8_t *rgba)
{
    if (width <= 0 || height <= 0) return false;
    Camera size;
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        size = m_camera;
    }
    if (size.width != width || size.height != height) resize(width, height);
    try {
        on_gl([&](Renderer &renderer) {
            const Frame frame = build_frame();
            if (!renderer.has_window()) renderer.free_unused_meshes(frame);
            const std::vector<uint8_t> pixels = renderer.draw_offscreen(frame, width, height, m_read_segments);
            const size_t               row    = size_t(width) * 4;
            for (int y = 0; y < height; ++y) std::copy_n(pixels.data() + size_t(height - 1 - y) * row, row, rgba + size_t(y) * row);
        });
    } catch (const std::exception &) {
        return false;
    }
    return true;
}

View::Shot View::capture()
{
    std::lock_guard<std::mutex> lock(m_state_mutex);
    return {m_volumes, m_paint, m_palette, {}};
}

View::Shot View::prepare(std::vector<SceneVolume> volumes, std::vector<ColorRGBA> palette)
{
    const Shot                                          old = capture();
    std::map<std::pair<size_t, size_t>, const Volume *> known;
    for (const Volume &volume : old.volumes) known[{volume.source.instance_id, volume.source.volume_id}] = &volume;

    Shot shot;
    shot.palette = std::move(palette);
    for (SceneVolume &source : volumes) {
        Volume     item;
        const auto before = known.find({source.instance_id, source.volume_id});
        if (before != known.end() && before->second->source.mesh == source.mesh && before->second->source.world.isApprox(source.world, 1e-12))
            item.box = before->second->box;
        else
            item.box = source.mesh->transformed_bounding_box(source.world);

        for (int kind = 0; kind < 4; ++kind) {
            const PaintSource &from = source.paint[kind];
            const PaintKey     key{source.volume_id, kind};
            if (from.facets == nullptr || from.facets->empty() || shot.paint.count(key) != 0) continue;
            const auto cached = old.paint.find(key);
            if (cached != old.paint.end() && cached->second.timestamp == from.timestamp)
                shot.paint[key] = cached->second;
            else {
                auto meshes = std::make_shared<PaintMeshes>();
                from.facets->get_facets(*from.volume, *meshes);
                shot.paint[key] = {from.timestamp, meshes};
            }
        }
        source.paint = {}; // points into the model, must not outlive this call
        item.source  = std::move(source);
        shot.volumes.push_back(std::move(item));
    }
    return shot;
}

// Same angle and framing as the desktop: seen from the front right corner.
static void aim(Camera &camera, const BoundingBoxf3 &box, int width, int height)
{
    camera.width     = width;
    camera.height    = height;
    camera.azimuth   = -45.;
    camera.elevation = 35.;
    camera.frame(box, 1.08);
    camera.reach = std::max(10., box.size().norm() * 2.);
}

// On a transparent background.
ThumbnailData View::thumbnail(int width, int height, const Shot *given, bool wait)
{
    const Shot shot = given == nullptr ? capture() : *given;

    Frame frame;
    frame.thumbnail = true;
    frame.bed       = false;
    BoundingBoxf3 box;
    for (const Volume &volume : shot.volumes) {
        const SceneVolume &source = volume.source;
        if (source.type != ModelVolumeType::MODEL_PART || !source.printable || source.outside) continue;
        box.merge(volume.box);
        Frame::Item item;
        item.model       = source.world.matrix().cast<float>();
        const auto paint = shot.paint.find({source.volume_id, int(PaintKind::Color)});
        if (paint == shot.paint.end()) {
            item.key   = source.mesh;
            item.mesh  = &source.mesh->its;
            item.color = color_of(shot.palette, source.extruder);
            frame.opaque.push_back(item);
            continue;
        }
        for (size_t state = 0; state < paint->second.meshes->size(); ++state) {
            item.key   = paint->second.meshes;
            item.mesh  = &(*paint->second.meshes)[state];
            item.color = color_of(shot.palette, state == 0 ? source.extruder : int(state));
            frame.opaque.push_back(item);
        }
    }
    for (const auto &[mesh, color] : shot.extra) {
        if (mesh->indices.empty()) continue;
        box.merge(Slic3r::bounding_box(*mesh));
        Frame::Item item;
        item.key   = mesh;
        item.mesh  = mesh.get();
        item.model = Matrix4f::Identity();
        item.color = color;
        frame.opaque.push_back(item);
    }
    ThumbnailData data;
    if (!box.defined) return data;
    aim(frame.camera, box, width, height);
    try {
        on_gl([&](Renderer &renderer) {
            const std::vector<uint8_t> pixels = renderer.draw_offscreen(frame, width, height);
            data.set(unsigned(width), unsigned(height));
            data.pixels.assign(pixels.begin(), pixels.end());
        }, wait);
    } catch (const std::exception &) {
        data.reset();
    }
    return data;
}

ThumbnailData View::layers_picture(const BoundingBoxf3 &box, int width, int height)
{
    ThumbnailData data;
    if (!box.defined) return data;
    Frame frame;
    frame.thumbnail = frame.gcode = true;
    frame.bed                     = false;
    aim(frame.camera, box, width, height);
    try {
        on_gl([&](Renderer &renderer) {
            libvgcode::Viewer &viewer = renderer.viewer();
            if (viewer.get_layers_count() == 0) return;
            // Nor what the printer draws beside to clean its nozzle.
            const auto apart = libvgcode::EGCodeExtrusionRole::Custom;
            const auto type  = viewer.get_view_type();
            const bool shown = viewer.is_extrusion_role_visible(apart);
            if (shown) viewer.toggle_extrusion_role_visibility(apart);
            viewer.set_view_type(libvgcode::EViewType::ColorPrint);
            const std::vector<uint8_t> pixels = renderer.draw_offscreen(frame, width, height);
            viewer.set_view_type(type);
            if (shown) viewer.toggle_extrusion_role_visibility(apart);
            data.set(unsigned(width), unsigned(height));
            data.pixels.assign(pixels.begin(), pixels.end());
        });
    } catch (const std::exception &) {
        data.reset();
    }
    return data;
}

// ---- Content -----------------------------------------------------------------------------------

void View::set_bed(const BuildVolume &volume, const std::string &model_file, const std::string &texture_file)
{
    BedData bed;
    for (const Vec2d &p : volume.printable_area()) bed.outline.push_back(p.cast<float>());
    const BoundingBoxf3 box = volume.bounding_volume();
    bed.min          = Vec2f(float(box.min.x()), float(box.min.y()));
    bed.max          = Vec2f(float(box.max.x()), float(box.max.y()));
    bed.height       = float(volume.printable_height());
    bed.model_file   = model_file;
    bed.texture_file = texture_file;
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        BoundingBoxf3 plate(Vec3d(box.min.x(), box.min.y(), 0.), Vec3d(box.max.x(), box.max.y(), 0.));
        const bool    changed = !m_bed_box.defined || !m_bed_box.min.isApprox(plate.min) || !m_bed_box.max.isApprox(plate.max);
        m_bed_box = plate;
        m_bed_box.defined = true;
        if (changed) m_camera.frame(m_bed_box, 1.05);
    }
    post([bed](Renderer &renderer) { renderer.set_bed(bed); });
    touch();
}

void View::show_bed(bool on)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_bed = on;
    }
    touch();
}

void View::set_scene(std::vector<SceneVolume> volumes, std::vector<ColorRGBA> palette)
{
    std::map<const TriangleMesh *, std::shared_ptr<RayMesh>> old_rays, rays;
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        old_rays = m_ray_meshes;
    }
    // Only what changed is computed, without blocking the drawing thread.
    Shot next = prepare(std::move(volumes), std::move(palette));
    for (const Volume &volume : next.volumes) {
        const auto &mesh = volume.source.mesh;
        auto       &ray  = rays[mesh.get()];
        if (ray) continue;
        const auto cached = old_rays.find(mesh.get());
        if (cached != old_rays.end()) ray = cached->second;
        else {
            ray       = std::make_shared<RayMesh>();
            ray->mesh = mesh;
            ray->tree = AABBTreeIndirect::build_aabb_tree_over_indexed_triangle_set(mesh->its.vertices, mesh->its.indices);
        }
    }
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_volumes    = std::move(next.volumes);
        m_paint      = std::move(next.paint);
        m_palette    = std::move(next.palette);
        m_ray_meshes = std::move(rays);
        m_live_paint.clear();
        forget_hold();
        m_slid = 0;
        for (auto it = m_selection.begin(); it != m_selection.end();)
            if (std::none_of(m_volumes.begin(), m_volumes.end(), [&](const Volume &v) { return v.source.instance_id == *it; })) it = m_selection.erase(it);
            else ++it;
        if (std::none_of(m_volumes.begin(), m_volumes.end(), [&](const Volume &v) { return v.source.volume_id == m_part; })) m_part = 0;
    }
    touch();
}

void View::set_selection(std::set<size_t> instances, size_t part)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_selection = std::move(instances);
        m_part      = part;
        m_slid      = 0;
        forget_hold();
    }
    touch();
}

void View::set_cut_plane(bool visible, const Transform3d &placement, double size)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_cut_visible = visible;
        m_cut_matrix  = placement * Geometry::scale_transform(Vec3d(size / 2., size / 2., 1.));
    }
    touch();
}

void View::set_marks(std::vector<Mark> marks, size_t hidden)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_marks  = std::move(marks);
        m_hidden = hidden;
    }
    touch();
}

void View::set_band(size_t object, double from, double to)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_band_object = object;
        m_band        = Vec2f(float(from), float(to));
    }
    touch();
}

void View::set_look(Look look)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_look = look;
    }
    touch();
}

void View::set_paint(PaintKind kind, float overhang_angle_deg)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_paint_kind     = kind;
        m_overhang_angle = overhang_angle_deg;
        if (kind == PaintKind::None) m_live_paint.clear();
    }
    touch();
}

void View::set_live_paint(size_t volume_id, PaintKind kind, std::vector<indexed_triangle_set> per_state)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_live_paint[{volume_id, int(kind)}] = {0, std::make_shared<PaintMeshes>(std::move(per_state))};
    }
    touch();
}

void View::set_wipe_tower(bool visible, const Vec3d &size, const Transform3d &placement)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_tower_visible = visible;
        m_tower_matrix  = placement * Geometry::scale_transform(size);
    }
    touch();
}

void View::drag(const Vec3d &delta)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_drag = delta;
    }
    touch();
}

ColorRGBA View::color_of(const std::vector<ColorRGBA> &palette, int extruder)
{
    if (palette.empty()) return ColorRGBA(0.95f, 0.55f, 0.15f, 1.f);
    return palette[size_t(std::clamp(extruder - 1, 0, int(palette.size()) - 1))];
}

Transform3d View::shown_at(const Volume &volume) const
{
    if (m_slid != 0 && volume.source.volume_id == m_slid) return volume.source.world * m_slide;
    if (!in_hand(volume)) return volume.source.world;
    const Vec3d pivot = pivot_of(volume);
    const auto  lift  = m_lift.find(volume.source.instance_id);
    Transform3d result = Transform3d::Identity();
    result.linear()      = m_shape;
    result.translation() = pivot + m_drag - m_shape * pivot + Vec3d(0., 0., lift == m_lift.end() ? 0. : lift->second);
    return result * volume.source.world;
}

Frame View::build_frame()
{
    std::lock_guard<std::mutex> lock(m_state_mutex);
    Frame frame;
    frame.camera = current_camera();
    frame.look   = m_look;

    BoundingBoxf3 all = m_bed_box;
    for (const Volume &volume : m_volumes) all.merge(volume.box);
    if (all.defined) frame.camera.reach = all.size().norm() + (frame.camera.target - all.center()).norm() + 50.;

    if (m_preview) {
        frame.gcode = m_preview_loaded;
        return frame;
    }

    frame.bed          = m_bed;
    frame.overhang_cos = m_paint_kind == PaintKind::Support && m_overhang_angle > 0.f ? float(std::cos(Geometry::deg2rad(double(m_overhang_angle)))) : 0.f;
    std::map<size_t, BoundingBoxf3> boxes;
    for (const Volume &volume : m_volumes) {
        const SceneVolume &source   = volume.source;
        if (m_hidden != 0 && source.instance_id == m_hidden) continue;
        const bool         selected = in_hand(volume), beside = m_part != 0 && !selected && m_selection.count(source.instance_id) != 0;
        const Transform3d  world    = shown_at(volume);
        if (selected) {
            BoundingBoxf3 box = volume.box;
            if (source.volume_id == m_slid) box = source.mesh->transformed_bounding_box(world);
            else if (m_shape == Matrix3d::Identity()) box.translate(m_drag);
            else box = (source.hull ? source.hull : source.mesh)->transformed_bounding_box(world);
            boxes[source.instance_id].merge(box);
        }
        Frame::Item item;
        item.model    = world.matrix().cast<float>();
        item.selected = selected && m_paint_kind == PaintKind::None;
        item.outside  = source.outside && source.printable;
        item.flipped  = world.linear().determinant() < 0.;
        if (m_band_object != 0 && source.object_id == m_band_object) {
            item.band     = m_band;
            item.selected = false;
        }

        if (source.type != ModelVolumeType::MODEL_PART && !source.inlaid) {
            item.key  = source.mesh;
            item.mesh = &source.mesh->its;
            switch (source.type) {
            // Letters cut in an object look like their shadow. A larger hole does not hide what is behind.
            case ModelVolumeType::NEGATIVE_VOLUME: item.color = source.stamp ? ColorRGBA(0.05f, 0.05f, 0.08f, 0.6f) : ColorRGBA(0.5f, 0.5f, 0.5f, 0.45f); break;
            case ModelVolumeType::SUPPORT_BLOCKER: item.color = ColorRGBA(BLOCKER.r(), BLOCKER.g(), BLOCKER.b(), 0.4f); break;
            case ModelVolumeType::SUPPORT_ENFORCER: item.color = ColorRGBA(ENFORCER.r(), ENFORCER.g(), ENFORCER.b(), 0.4f); break;
            default: item.color = ColorRGBA(0.95f, 0.85f, 0.2f, 0.35f);
            }
            if (m_part != 0) item.color.a(selected ? 0.6f : item.color.a() * 0.4f);
            item.outside = false;
            frame.transparent.push_back(std::move(item));
            continue;
        }

        const PaintKind kind = m_paint_kind == PaintKind::None ? PaintKind::Color : m_paint_kind;
        const Paint    *paint = nullptr;
        const PaintKey  key{source.volume_id, int(kind)};
        if (const auto live = m_live_paint.find(key); live != m_live_paint.end()) paint = &live->second;
        else if (const auto stored = m_paint.find(key); stored != m_paint.end()) paint = &stored->second;

        const ColorRGBA base = filament_color(source.extruder);
        item.overhangs       = frame.overhang_cos > 0.f;
        auto add = [&](const std::shared_ptr<const void> &owner, const indexed_triangle_set &mesh, ColorRGBA color, bool overhangs) {
            if (mesh.indices.empty()) return;
            Frame::Item part = item;
            part.key         = owner;
            part.mesh        = &mesh;
            part.overhangs   = overhangs && item.overhangs;
            if (beside) {
                part.color = ColorRGBA(color.r(), color.g(), color.b(), 0.3f);
                frame.shadows.push_back(std::move(part));
            } else if (!source.printable) {
                part.color = ColorRGBA(color.r(), color.g(), color.b(), 0.25f);
                frame.transparent.push_back(std::move(part));
            } else {
                part.color = ColorRGBA(color.r(), color.g(), color.b(), 1.f);
                frame.opaque.push_back(std::move(part));
            }
        };
        if (paint == nullptr) {
            add(source.mesh, source.mesh->its, base, true);
            continue;
        }
        for (size_t state = 0; state < paint->meshes->size(); ++state) {
            ColorRGBA color = base;
            if (state > 0) color = kind == PaintKind::Color ? filament_color(int(state)) : kind == PaintKind::Fuzzy ? FUZZY : state == 1 ? ENFORCER : BLOCKER;
            add(paint->meshes, (*paint->meshes)[state], color, state == 0);
        }
    }
    if (m_paint_kind == PaintKind::None)
        for (const auto &[id, box] : boxes) frame.selection_boxes.push_back(box);
    for (const Mark &mark : m_marks) {
        if (mark.mesh->indices.empty()) continue;
        Frame::Item item;
        item.key     = mark.mesh;
        item.mesh    = mark.mesh.get();
        item.color   = mark.color;
        item.flipped = mark.world.linear().determinant() < 0.;
        Transform3d world = mark.world;
        const bool  over  = !mark.pixels.isZero();
        if (over) {
            const double pixel = frame.camera.mm_per_pixel_at(world.translation());
            for (int axis = 0; axis < 3; ++axis)
                if (mark.pixels[axis] > 0.) world.matrix().col(axis) *= mark.pixels[axis] * pixel;
        }
        item.model = world.matrix().cast<float>();
        (over ? frame.over : mark.color.a() < 1.f ? frame.transparent : frame.opaque).push_back(std::move(item));
    }
    if (m_paint_kind == PaintKind::None) {
        // Held, it goes all the way around, with where it may rest. The others are out of the way then.
        auto add = [&](const Handle &handle, bool whole, ColorRGBA color) {
            Frame::Item item;
            const auto [mesh, where] = handle.shape(m_dp * frame.camera.mm_per_pixel_at(handle.center), whole);
            item.key   = mesh;
            item.mesh  = mesh.get();
            item.model = where.matrix().cast<float>();
            item.color = color;
            frame.over.push_back(std::move(item));
        };
        if (m_holding) {
            Handle handle = m_holding->handle();
            if (handle.kind == HandleKind::Turn) handle.towards = Eigen::AngleAxisd(Geometry::deg2rad(m_held.value), handle.axis) * handle.towards;
            else if (handle.kind == HandleKind::Move) handle.center += handle.axis * m_held.value;
            else handle.radius *= m_held.value;
            add(handle, handle.kind == HandleKind::Turn, m_held.rests ? ColorRGBA(1.f, 0.80f, 0.20f, 1.f) : handle.color());
        } else {
            for (const Handle &handle : handles(frame.camera)) add(handle, false, handle.color());
        }
    }
    if (m_tower_visible) {
        Frame::Item tower;
        tower.key   = m_unit_cube;
        tower.mesh  = m_unit_cube.get();
        tower.model = m_tower_matrix.matrix().cast<float>();
        tower.color = ColorRGBA(0.55f, 0.75f, 0.45f, 0.55f);
        frame.transparent.push_back(std::move(tower));
    }
    frame.cut_plane  = m_cut_visible;
    frame.cut_matrix = m_cut_matrix.matrix().cast<float>();
    return frame;
}

// ---- G-code preview ----------------------------------------------------------------------------

void View::show_preview(bool on)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_preview = on;
    }
    touch();
}

void View::load_preview(GCodeProcessorResult &gcode, std::vector<std::string> colors)
{
    const libvgcode::Viewer *shown = nullptr;
    on_gl([&](Renderer &renderer) { shown = &renderer.viewer(); });
    // The numbers of a G-code are rounded, which gives each move a flow of its own. The viewer would start a new line for each.
    for (size_t i = 1, first = 0; i < gcode.moves.size(); ++i) {
        const GCodeProcessorResult::MoveVertex &start = gcode.moves[first];
        GCodeProcessorResult::MoveVertex       &move  = gcode.moves[i];
        if (move.type == start.type && move.extrusion_role == start.extrusion_role && move.width == start.width && move.height == start.height &&
            std::abs(move.mm3_per_mm - start.mm3_per_mm) <= 0.05f * start.mm3_per_mm)
            move.mm3_per_mm = start.mm3_per_mm;
        else
            first = i;
    }
    // Here, and without the drawing thread. The viewer only tells this function from its brothers.
    libvgcode::GCodeInputData data = libvgcode::convert(gcode, colors, {}, *shown);
    std::vector<GCodeProcessorResult::MoveVertex>().swap(gcode.moves);
    on_gl([&](Renderer &renderer) {
        libvgcode::Viewer       &viewer = renderer.viewer();
        const libvgcode::Palette tools  = data.tools_colors;
        viewer.reset();
        viewer.load(std::move(data));
        viewer.set_tool_colors(tools);
        viewer.set_color_print_colors(tools);
        viewer.set_view_type(libvgcode::EViewType::FeatureType);
        if (viewer.get_layers_count() > 0) viewer.set_layers_view_range(0, uint32_t(viewer.get_layers_count() - 1));
        const auto box = viewer.get_extrusion_bounding_box();
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_preview_box    = BoundingBoxf3(Vec3d(box[0][0], box[0][1], box[0][2]), Vec3d(box[1][0], box[1][1], box[1][2]));
        m_preview_loaded = true;
    });
    touch();
}

void View::clear_preview()
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_preview_loaded = false;
        m_preview        = false;
    }
    post([](Renderer &renderer) { renderer.viewer().reset(); });
    touch();
}

View::PreviewInfo View::preview_info()
{
    PreviewInfo info;
    on_gl([&](Renderer &renderer) {
        const libvgcode::Viewer &viewer = renderer.viewer();
        info.layer_z     = viewer.get_layers_zs();
        info.layer_times = viewer.get_layers_estimated_times();
        for (const auto role : viewer.get_extrusion_roles()) {
            info.roles.push_back(uint8_t(role));
            info.role_times.push_back(viewer.get_extrusion_role_estimated_time(role));
        }
        for (const auto option : viewer.get_options()) info.options.push_back(uint8_t(option));
        info.travel_time = viewer.get_travels_estimated_time();
        info.total_time  = viewer.get_estimated_time();
    });
    return info;
}

View::Legend View::set_preview_mode(int view_type)
{
    Legend legend;
    if (view_type < 0 || view_type >= int(libvgcode::EViewType::COUNT)) return legend;
    on_gl([&](Renderer &renderer) {
        const auto type = static_cast<libvgcode::EViewType>(view_type);
        renderer.viewer().set_view_type(type);
        const Frame frame = build_frame(); // colour ranges are computed when drawing
        renderer.draw_offscreen(frame, 8, 8);
        switch (type) {
        case libvgcode::EViewType::Summary:
        case libvgcode::EViewType::FeatureType:
        case libvgcode::EViewType::ColorPrint:
        case libvgcode::EViewType::Tool: return;
        default: break;
        }
        const libvgcode::ColorRange &range = renderer.viewer().get_color_range(type);
        for (const float value : range.get_values()) legend.range.push_back({value, range.get_color_at(value)});
    });
    touch();
    return legend;
}

void View::set_preview_layers(int first, int last)
{
    post([this, first, last](Renderer &renderer) {
        libvgcode::Viewer &viewer = renderer.viewer();
        const int          count  = int(viewer.get_layers_count());
        if (count == 0) return;
        const int high = std::clamp(last, 0, count - 1), low = std::clamp(first, 0, high);
        viewer.set_layers_view_range(uint32_t(low), uint32_t(high));
        touch();
    });
}

void View::set_preview_moves(int64_t last_move)
{
    post([this, last_move](Renderer &renderer) {
        libvgcode::Viewer &viewer = renderer.viewer();
        if (viewer.get_layers_count() == 0) return;
        const auto range = viewer.get_view_enabled_range();
        const auto last  = last_move < 0 ? range[1] : uint32_t(std::clamp<int64_t>(last_move, range[0], range[1]));
        viewer.set_view_visible_range(viewer.get_view_visible_range()[0], last);
        touch();
    });
}

View::MoveInfo View::move_info()
{
    MoveInfo info;
    on_gl([&](Renderer &renderer) {
        const libvgcode::Viewer &viewer = renderer.viewer();
        if (viewer.get_vertices_count() == 0) return;
        const auto enabled = viewer.get_view_enabled_range();
        info.first         = enabled[0];
        info.last          = enabled[1];
        const size_t id    = viewer.get_current_vertex_id();
        const auto  &v     = viewer.get_current_vertex();
        info.current       = int64_t(id);
        info.x             = v.position[0];
        info.y             = v.position[1];
        info.z             = v.position[2];
        info.speed         = v.feedrate;
        info.flow          = v.volumetric_rate();
        info.width         = v.width;
        info.height        = v.height;
        info.fan           = v.fan_speed;
        info.temperature   = v.temperature;
        info.role          = int(v.role);
        info.type          = int(v.type);
        info.gcode_line    = v.gcode_id;
        info.time          = viewer.get_estimated_time_at(id);
    });
    return info;
}

void View::toggle_preview(bool option, int id, bool visible)
{
    post([this, option, id, visible](Renderer &renderer) {
        libvgcode::Viewer &viewer = renderer.viewer();
        if (option) {
            const auto type = static_cast<libvgcode::EOptionType>(id);
            if (type < libvgcode::EOptionType::COUNT && viewer.is_option_visible(type) != visible) viewer.toggle_option_visibility(type);
        } else {
            const auto role = static_cast<libvgcode::EGCodeExtrusionRole>(id);
            if (role < libvgcode::EGCodeExtrusionRole::COUNT && viewer.is_extrusion_role_visible(role) != visible) viewer.toggle_extrusion_role_visibility(role);
        }
        touch();
    });
}

std::array<uint8_t, 3> View::role_color(int role)
{
    std::array<uint8_t, 3> color{};
    on_gl([&](Renderer &renderer) { color = renderer.viewer().get_extrusion_role_color(static_cast<libvgcode::EGCodeExtrusionRole>(role)); });
    return color;
}

// ---- Camera ------------------------------------------------------------------------------------

Camera View::current_camera()
{
    const double t = std::chrono::duration<double>(std::chrono::steady_clock::now() - m_camera_since).count() / ANIMATION_SECONDS;
    if (t >= 1.) return m_camera;
    const double k = 1. - std::pow(1. - std::clamp(t, 0., 1.), 3.);
    Camera       c = m_camera;
    double       turn = std::fmod(m_camera.azimuth - m_camera_from.azimuth, 360.);
    if (turn > 180.) turn -= 360.;
    if (turn < -180.) turn += 360.;
    c.azimuth   = m_camera_from.azimuth + turn * k;
    c.elevation = m_camera_from.elevation + (m_camera.elevation - m_camera_from.elevation) * k;
    c.distance  = m_camera_from.distance + (m_camera.distance - m_camera_from.distance) * k;
    c.target    = m_camera_from.target + (m_camera.target - m_camera_from.target) * k;
    for (double Camera::*side : {&Camera::left, &Camera::top, &Camera::right_side, &Camera::bottom})
        c.*side = m_camera_from.*side + (m_camera.*side - m_camera_from.*side) * k;
    return c;
}

// Where a new movement starts from. The panels are already in their final place.
Camera View::next_camera()
{
    Camera c = current_camera();
    for (double Camera::*side : {&Camera::left, &Camera::top, &Camera::right_side, &Camera::bottom}) c.*side = m_camera.*side;
    return c;
}

void View::move_camera(const Camera &to)
{
    m_camera_from  = current_camera();
    m_camera       = to;
    m_camera_since = std::chrono::steady_clock::now();
}

// What takes less than this of the free part of the view is too far to work on.
static constexpr double CLOSE = 0.45;

// Is all of the box in what the panels leave free, and how much of that does it take, in the direction where it takes the most?
static bool in_sight(const Camera &camera, const BoundingBoxf3 &box, double &share)
{
    Vec2d low(1e9, 1e9), high(-1e9, -1e9);
    bool  all = true;
    for (int i = 0; i < 8; ++i) {
        Vec2d pixel = Vec2d::Zero();
        all &= camera.project(Vec3d(i & 1 ? box.max.x() : box.min.x(), i & 2 ? box.max.y() : box.min.y(), i & 4 ? box.max.z() : box.min.z()), pixel);
        low  = low.cwiseMin(pixel);
        high = high.cwiseMax(pixel);
    }
    const Vec2d from(camera.left, camera.top), to(camera.width - camera.right_side, camera.height - camera.bottom);
    share = (high.cwiseMin(to) - low.cwiseMax(from)).cwiseQuotient(to - from).maxCoeff();
    return all && (low.array() >= from.array() - 1.).all() && (high.array() <= to.array() + 1.).all();
}

void View::set_margins(double left, double top, double right, double bottom)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        Camera to = m_camera;
        // At least a third of the view stays.
        const double x = std::min(1., to.width * 2. / 3. / std::max(1., left + right)), y = std::min(1., to.height * 2. / 3. / std::max(1., top + bottom));
        to.left       = left * x;
        to.right_side = right * x;
        to.top        = top * y;
        to.bottom     = bottom * y;
        // The plate was framed before the panels were known.
        if (!m_margins && m_bed_box.defined) to.frame(m_bed_box, 1.05);
        m_margins = true;
        // What the app put in the middle stays in sight, and close when it was brought there.
        if (double share = 0.; m_framed != Framed::No)
            if (const BoundingBoxf3 box = content_box(m_framed != Framed::All);
                box.defined && (!in_sight(to, box, share) || (m_framed == Framed::Close && share < CLOSE)))
                to.frame(box, 1.25);
        move_camera(to);
    }
    touch();
}

Camera View::camera()
{
    std::lock_guard<std::mutex> lock(m_state_mutex);
    return current_camera();
}

void View::gesture(int kind, double a, double b, double c)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        m_camera       = next_camera();
        m_camera_since = {};
        m_framed       = Framed::No;
        if (kind == 0) m_camera.orbit(a, b);
        else if (kind == 1) m_camera.pan(a, b);
        else if (kind == 2) m_camera.zoom(a, b, c);
    }
    touch();
}

BoundingBoxf3 View::content_box(bool selection_only)
{
    BoundingBoxf3 box;
    if (m_preview && m_preview_loaded && !selection_only) {
        // What is printed, not the line that cleans the nozzle far from it.
        for (const Volume &volume : m_volumes)
            if (volume.source.printable && volume.source.type == ModelVolumeType::MODEL_PART) box.merge(volume.box);
        if (!box.defined) return m_preview_box; // a G-code from elsewhere
        if (m_tower_visible) box.merge(BoundingBoxf3(Vec3d::Zero(), Vec3d::Ones()).transformed(m_tower_matrix));
        return box;
    }
    for (const Volume &volume : m_volumes)
        if (!selection_only || m_selection.count(volume.source.instance_id) != 0) box.merge(volume.box);
    return box;
}

void View::look(const std::string &direction)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        Camera to = next_camera();
        struct { const char *name; double azimuth, elevation; } const views[] = {
            {"iso", -35., 40.}, {"top", 0., 89.}, {"bottom", 0., -89.}, {"front", 0., 0.}, {"back", 180., 0.}, {"left", -90., 0.}, {"right", 90., 0.}};
        for (const auto &view : views)
            if (direction == view.name) {
                to.azimuth   = view.azimuth;
                to.elevation = view.elevation;
            }
        BoundingBoxf3 box = content_box(false);
        box.merge(m_bed_box);
        to.frame(box, 1.05);
        m_framed = Framed::No;
        move_camera(to);
    }
    touch();
}

void View::frame(bool selection_only)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        Camera        to  = next_camera();
        BoundingBoxf3 box = content_box(selection_only);
        if (!box.defined) box = m_bed_box;
        // Something small keeps some of the plate around it.
        for (int axis = 0; axis < 2; ++axis)
            if (const double missing = 60. - box.size()[axis]; missing > 0.) {
                box.min[axis] -= missing / 2.;
                box.max[axis] += missing / 2.;
            }
        to.frame(box, 1.25);
        m_framed = selection_only ? Framed::Selection : Framed::All;
        move_camera(to);
    }
    touch();
}

void View::approach(bool again)
{
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        const BoundingBoxf3 box = content_box(true);
        if (!box.defined) return;
        Camera     to    = m_camera;
        double     share = 0.;
        const bool all   = in_sight(to, box, share);
        if (again ? all || m_framed == Framed::No : share >= CLOSE) {
            if (all) m_framed = Framed::Close;
            return;
        }
        to.frame(box, 1.25);
        m_framed = Framed::Close;
        move_camera(to);
    }
    touch();
}

bool View::ray(double x, double y, Vec3d &origin, Vec3d &direction)
{
    std::lock_guard<std::mutex> lock(m_state_mutex);
    current_camera().ray(x, y, origin, direction);
    return true;
}

bool View::project(const Vec3d &point, Vec2d &pixel)
{
    std::lock_guard<std::mutex> lock(m_state_mutex);
    return current_camera().project(point, pixel);
}

View::Ray View::ray_to(const TriangleMesh *mesh)
{
    std::lock_guard<std::mutex> lock(m_state_mutex);
    const auto                  found = m_ray_meshes.find(mesh);
    if (found == m_ray_meshes.end()) return {};
    return [ray = found->second](const Vec3d &from, const Vec3d &along) -> std::optional<std::pair<double, int>> {
        igl::Hit<float> hit;
        const auto     &its = ray->mesh->its;
        if (!AABBTreeIndirect::intersect_ray_first_hit(its.vertices, its.indices, ray->tree, from, along, hit)) return std::nullopt;
        return std::make_pair(double(hit.t), hit.id);
    };
}

bool View::cast(const Camera &camera, double x, double y, Pick &out, const std::function<int(const Volume &)> &rank)
{
    Vec3d origin, direction;
    camera.ray(x, y, origin, direction);
    double best  = std::numeric_limits<double>::max();
    int    taken = 0;
    for (const Volume &volume : m_volumes) {
        const auto found = m_ray_meshes.find(volume.source.mesh.get());
        const int  mine  = found == m_ray_meshes.end() ? 0 : rank(volume);
        if (mine == 0 || mine < taken) continue;
        const Transform3d world = shown_at(volume), local = world.inverse();
        const Vec3d       from = local * origin, along = local.linear() * direction;
        igl::Hit<float>   hit;
        const auto       &its = found->second->mesh->its;
        if (!AABBTreeIndirect::intersect_ray_first_hit(its.vertices, its.indices, found->second->tree, from, along, hit)) continue;
        const Vec3d  local_hit = from + along * double(hit.t);
        const Vec3d  point     = world * local_hit;
        const double distance  = (point - origin).norm();
        if (mine == taken && distance >= best) continue;
        taken           = mine;
        best            = distance;
        out.object_id   = volume.source.object_id;
        out.instance_id = volume.source.instance_id;
        out.volume_id   = volume.source.volume_id;
        out.facet       = hit.id;
        out.mesh_hit    = local_hit.cast<float>();
        out.hit         = point;
        const Vec3d normal = its_face_normal(its, hit.id).cast<double>();
        out.normal         = (world.linear().inverse().transpose() * normal).normalized();
    }
    return taken != 0;
}

bool View::pick(double x, double y, Pick &out)
{
    std::lock_guard<std::mutex> lock(m_state_mutex);
    return cast(current_camera(), x, y, out, [this](const Volume &volume) {
        if (m_paint_kind != PaintKind::None && volume.source.type != ModelVolumeType::MODEL_PART) return 0;
        return m_part != 0 && in_hand(volume) ? 2 : 1; // the part worked on comes first
    });
}

bool View::slide(size_t instance, size_t part, const Vec2d &from, const Vec2d &to, Pick &out)
{
    bool found = false;
    {
        std::lock_guard<std::mutex> lock(m_state_mutex);
        const auto held = std::find_if(m_volumes.begin(), m_volumes.end(), [&](const Volume &v) { return v.source.instance_id == instance && v.source.volume_id == part; });
        if (held == m_volumes.end() || !held->source.stamp) {
            m_slid = 0;
        } else {
            const Transform3d &world = held->source.world, &stamp = *held->source.stamp;
            const Camera       camera = current_camera();
            Vec2d              middle; // it stays as far from the finger as it was
            if (!camera.project(stamp.translation(), middle)) return false;
            middle += to - from;
            found = cast(camera, middle.x(), middle.y(), out, [&](const Volume &volume) {
                return int(volume.source.instance_id == instance && volume.source.volume_id != part && volume.source.type == ModelVolumeType::MODEL_PART);
            });
            if (!found) return false;
            m_slide = world.inverse() * Emboss::create_transformation_onto_surface(out.hit, out.normal) *
                      Emboss::create_transformation_onto_surface(stamp.translation(), stamp.linear().col(2).normalized()).inverse() * world;
            m_slid = part;
        }
    }
    touch();
    return found;
}

bool View::nearest(size_t instance, size_t part, const Vec3d &point, Pick &out)
{
    std::lock_guard<std::mutex> lock(m_state_mutex);
    double                      best = std::numeric_limits<double>::max();
    for (const Volume &volume : m_volumes) {
        if (volume.source.instance_id != instance || volume.source.volume_id == part || volume.source.type != ModelVolumeType::MODEL_PART) continue;
        const auto found = m_ray_meshes.find(volume.source.mesh.get());
        if (found == m_ray_meshes.end()) continue;
        const Transform3d &world = volume.source.world;
        const auto        &its   = found->second->mesh->its;
        const Vec3d        local = world.inverse() * point;
        size_t             facet = 0;
        Vec3d              there = Vec3d::Zero();
        if (AABBTreeIndirect::squared_distance_to_indexed_triangle_set(its.vertices, its.indices, found->second->tree, local, facet, there) < 0.) continue;
        const Vec3d  hit  = world * there;
        const double away = (hit - point).norm();
        if (away >= best) continue;
        best            = away;
        out.object_id   = volume.source.object_id;
        out.instance_id = instance;
        out.volume_id   = volume.source.volume_id;
        out.facet       = int(facet);
        out.mesh_hit    = there.cast<float>();
        out.hit         = hit;
        out.normal      = (world.linear().inverse().transpose() * its_face_normal(its, int(facet)).cast<double>()).normalized();
    }
    return best < std::numeric_limits<double>::max();
}

bool View::front(size_t instance, double radius, Pick &out)
{
    std::lock_guard<std::mutex> lock(m_state_mutex);
    BoundingBoxf3    box;
    std::set<size_t> written;
    for (const Volume &volume : m_volumes) {
        if (volume.source.instance_id != instance || volume.source.type != ModelVolumeType::MODEL_PART) continue;
        box.merge(volume.box);
        if (volume.source.stamp) written.insert(volume.source.volume_id);
    }
    if (!box.defined) return false;
    const Camera camera = m_camera; // where it is going
    Vec2d        low    = Vec2d::Constant(std::numeric_limits<double>::max()), high = -low, middle;
    for (int corner = 0; corner < 8; ++corner) {
        Vec2d pixel;
        if (!camera.project({corner & 1 ? box.max.x() : box.min.x(), corner & 2 ? box.max.y() : box.min.y(), corner & 4 ? box.max.z() : box.min.z()}, pixel)) return false;
        low  = low.cwiseMin(pixel);
        high = high.cwiseMax(pixel);
    }
    const auto its = [&](const Volume &volume) { return int(volume.source.instance_id == instance && volume.source.type == ModelVolumeType::MODEL_PART); };

    // What is seen of it, point by point, and which flat face each one is on.
    struct Face { Vec3d normal; double at; std::vector<int> seen; };
    constexpr int                    SIDE = 28;
    std::vector<std::optional<Pick>> seen(SIDE * SIDE);
    std::vector<int>                 face_of(SIDE * SIDE, -1);
    std::vector<Face>                faces;
    const auto                       pixel_of = [&](int i) { return Vec2d(low + (high - low).cwiseProduct(Vec2d((i % SIDE + 0.5) / SIDE, (i / SIDE + 0.5) / SIDE))); };
    size_t                           hits     = 0;
    for (int i = 0; i < SIDE * SIDE; ++i) {
        Pick        pick;
        const Vec2d pixel = pixel_of(i);
        if (!cast(camera, pixel.x(), pixel.y(), pick, its)) continue;
        ++hits;
        seen[i] = pick;
        if (written.count(pick.volume_id) != 0) continue;
        const double at    = pick.normal.dot(pick.hit);
        const auto   found = std::find_if(faces.begin(), faces.end(), [&](const Face &face) { return face.normal.dot(pick.normal) > 0.9999 && std::abs(face.at - at) < 0.05; });
        face_of[i]         = int(found - faces.begin());
        if (found == faces.end()) faces.push_back({pick.normal, at, {}});
        faces[face_of[i]].seen.push_back(i);
    }

    double best = 0.;
    for (size_t f = 0; f < faces.size(); ++f) {
        const Face &face = faces[f];
        // A facet of a round shape is not a face.
        if (face.seen.size() < 8 || double(face.seen.size()) < 0.12 * double(hits)) continue;
        std::vector<Vec3d> around; // where it stops, on its own plane
        for (int i = 0; i < SIDE * SIDE; ++i) {
            if (face_of[i] == int(f)) continue;
            Vec3d       origin, along;
            const Vec2d pixel = pixel_of(i);
            camera.ray(pixel.x(), pixel.y(), origin, along);
            const double towards = along.dot(face.normal);
            if (std::abs(towards) > 1e-6) around.push_back(origin + along * ((face.at - origin.dot(face.normal)) / towards));
        }
        Vec3d center = Vec3d::Zero();
        for (int i : face.seen) center += seen[i]->hit / double(face.seen.size());
        for (int i : face.seen) {
            double room = std::numeric_limits<double>::max();
            for (const Vec3d &edge : around) room = std::min(room, (edge - seen[i]->hit).norm());
            // First the room it has, then how large the face looks, upright ones being easier to read, then how close it is to its middle.
            const double score = std::floor(std::min(1., room / radius) * 20.) * 1000. +
                                 100. * double(face.seen.size()) / double(hits) * (std::abs(face.normal.z()) < 0.3 ? 1.2 : 1.) - (seen[i]->hit - center).norm() / box.size().norm();
            if (score <= best) continue;
            best = score;
            out  = *seen[i];
        }
        // The middle itself, between the points that were looked at.
        Vec2d pixel;
        Pick  there;
        if (!camera.project(center, pixel) || !cast(camera, pixel.x(), pixel.y(), there, its) || written.count(there.volume_id) != 0) continue;
        const double step = 1.5 * box.size().norm() / SIDE;
        if ((there.hit - center).norm() < 0.05 && (out.hit - center).norm() < step && out.normal.dot(face.normal) > 0.9999) out = there;
    }
    if (best > 0.) return true;

    // Around the middle, for an object that is hollow there.
    if (!camera.project(box.center(), middle)) return false;
    const double reach = 0.5 * box.size().norm() / camera.mm_per_pixel_at(box.center());
    for (int ring = 0; ring <= 8; ++ring)
        for (int i = 0, count = std::max(1, ring * 6); i < count; ++i) {
            const double angle = 2. * PI * i / count, away = reach * ring / 8.;
            if (cast(camera, middle.x() + away * std::cos(angle), middle.y() + away * std::sin(angle), out, its)) return true;
        }
    return false;
}
} // namespace sc
