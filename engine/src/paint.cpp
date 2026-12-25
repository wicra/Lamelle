// Painting with the finger: supports, seam, filaments and fuzzy skin, on upstream's TriangleSelector.
#include "util.hpp"

#include <condition_variable>
#include <deque>
#include <thread>

#include "libslic3r/TriangleSelector.hpp"

namespace sc {

struct Engine::Painter
{
    enum class Tool { Circle, Sphere, Triangle, Height, Fill, Smart };
    struct Settings
    {
        Tool                tool   = Tool::Circle;
        float               radius = 2.f; // mm
        float               height = 0.4f;
        float               angle  = 30.f; // faces turning more than this stop a fill
        EnforcerBlockerType state  = EnforcerBlockerType::ENFORCER;
        bool                overhangs_only = false;
    };
    struct Part
    {
        std::shared_ptr<const TriangleMesh> mesh;
        std::unique_ptr<TriangleSelector>   selector;
        Transform3d                         world, world_no_offset;
        bool                                changed = false;
    };
    using Saved = std::map<size_t, TriangleSelector::TriangleSplittingData>;

    PaintKind              kind;
    float                  overhang_angle = 0.f;
    std::map<size_t, Part> parts; // by instance and volume would be the same painting: first instance wins
    Settings               settings;
    std::vector<Saved>     undo, redo;

    struct Dab
    {
        int      phase;
        Pick     from, to;
        bool     line;
        Vec3d    eye;
        Settings settings;
    };
    View                   &view;
    std::thread             thread;
    std::mutex              mutex; // queue, settings
    std::mutex              work;  // parts, undo, redo
    std::condition_variable wake, idle;
    std::deque<Dab>         queue;
    bool                    quit = false, busy = false;

    // UI thread only
    bool  stroke = false;
    Vec2d last_pixel = Vec2d::Zero();
    Pick  last_pick;

    explicit Painter(View &v) : view(v) {}
    ~Painter()
    {
        {
            std::lock_guard<std::mutex> lock(mutex);
            quit = true;
        }
        wake.notify_all();
        if (thread.joinable()) thread.join();
    }

    void wait_idle()
    {
        std::unique_lock<std::mutex> lock(mutex);
        idle.wait(lock, [this] { return queue.empty() && !busy; });
    }

    Saved snapshot() const
    {
        Saved saved;
        for (const auto &[id, part] : parts) saved[id] = part.selector->serialize();
        return saved;
    }

    void show(size_t id, Part &part)
    {
        std::vector<indexed_triangle_set> facets;
        part.selector->get_facets(facets);
        view.set_live_paint(id, kind, std::move(facets));
        part.changed = false;
    }

    void restore(const Saved &saved)
    {
        for (const auto &[id, data] : saved) {
            Part &part = parts.at(id);
            part.selector->deserialize(data, true);
            show(id, part);
        }
    }

    void apply(const Dab &dab)
    {
        const auto found = parts.find(dab.to.volume_id);
        if (found == parts.end()) return;
        Part              &part = found->second;
        TriangleSelector  &selector = *part.selector;
        const Settings    &s = dab.settings;
        const Vec3f        eye = (part.world.inverse() * dab.eye).cast<float>();
        const float        only = s.overhangs_only ? overhang_angle : 0.f;
        const TriangleSelector::ClippingPlane clip;
        switch (s.tool) {
        case Tool::Fill:
        case Tool::Triangle:
        case Tool::Smart:
            if (s.tool == Tool::Smart) selector.seed_fill_select_triangles(dab.to.mesh_hit, dab.to.facet, part.world_no_offset, clip, s.angle, only, true);
            else selector.bucket_fill_select_triangles(dab.to.mesh_hit, dab.to.facet, clip, s.tool == Tool::Fill ? s.angle : -1.f, s.tool == Tool::Fill, true);
            selector.seed_fill_apply_on_triangles(s.state);
            break;
        case Tool::Height: {
            // A slice of the whole part, starting from every face that touches it.
            const float z = float(dab.to.hit.z());
            const auto &its = part.mesh->its;
            for (int facet = 0; facet < int(its.indices.size()); ++facet) {
                float low = FLT_MAX, high = -FLT_MAX;
                for (int i = 0; i < 3; ++i) {
                    const float vz = float((part.world * its.vertices[its.indices[facet][i]].cast<double>()).z());
                    low = std::min(low, vz);
                    high = std::max(high, vz);
                }
                if (high < z - s.height / 2 || low > z + s.height / 2) continue;
                auto cursor = TriangleSelector::SinglePointCursor::cursor_factory(z - s.height / 2, eye, s.height, part.world, clip);
                selector.select_patch(facet, std::move(cursor), s.state, part.world_no_offset, true, only);
            }
            break;
        }
        default: {
            const auto type = s.tool == Tool::Sphere ? TriangleSelector::CursorType::SPHERE : TriangleSelector::CursorType::CIRCLE;
            std::unique_ptr<TriangleSelector::Cursor> cursor;
            int                                       start = dab.to.facet;
            if (dab.line && dab.from.volume_id == dab.to.volume_id) {
                cursor = TriangleSelector::DoublePointCursor::cursor_factory(dab.from.mesh_hit, dab.to.mesh_hit, eye, s.radius, type, part.world, clip);
                start  = dab.from.facet;
            } else
                cursor = TriangleSelector::SinglePointCursor::cursor_factory(dab.to.mesh_hit, eye, s.radius, type, part.world, clip);
            selector.select_patch(start, std::move(cursor), s.state, part.world_no_offset, true, only);
        }
        }
        part.changed = true;
    }

    void run()
    {
        std::unique_lock<std::mutex> lock(mutex);
        while (true) {
            wake.wait(lock, [this] { return quit || !queue.empty(); });
            if (quit) return;
            std::deque<Dab> batch;
            batch.swap(queue);
            busy = true;
            lock.unlock();
            {
                std::lock_guard<std::mutex> guard(work);
                for (const Dab &dab : batch) {
                    if (dab.phase == 0) {
                        undo.push_back(snapshot());
                        if (undo.size() > 40) undo.erase(undo.begin());
                        redo.clear();
                    }
                    apply(dab);
                }
                for (auto &[id, part] : parts)
                    if (part.changed) show(id, part);
            }
            lock.lock();
            busy = false;
            idle.notify_all();
        }
    }
};

// Painter is incomplete elsewhere.
void Engine::PainterDeleter::operator()(Painter *painter) const { delete painter; }

namespace {
constexpr double LARGEST_PAINTED = 2500.; // mm: painting cuts triangles down to a fraction of a millimetre
PaintKind paint_kind(const std::string &name)
{
    if (name == "support") return PaintKind::Support;
    if (name == "seam") return PaintKind::Seam;
    if (name == "color") return PaintKind::Color;
    if (name == "fuzzy") return PaintKind::Fuzzy;
    throw UserError("Unknown painting: " + name);
}

FacetsAnnotation &annotation(ModelVolume &volume, PaintKind kind)
{
    switch (kind) {
    case PaintKind::Support: return volume.supported_facets;
    case PaintKind::Seam: return volume.seam_facets;
    case PaintKind::Color: return volume.mmu_segmentation_facets;
    default: return volume.fuzzy_skin_facets;
    }
}
} // namespace

// UI thread. Returns whether the finger is on a model: if not, the gesture belongs to the camera.
bool Engine::paint_stroke(int phase, double x, double y)
{
    std::lock_guard<std::mutex> guard(m_painter_mutex);
    Painter *painter = m_painter.get();
    if (painter == nullptr) return false;
    Pick       pick;
    const bool hit   = view.pick(x, y, pick);
    const Vec2d pixel(x, y);
    if (phase == 0) painter->stroke = hit;
    if (!painter->stroke) return false;

    std::vector<Painter::Dab> dabs;
    {
        std::lock_guard<std::mutex> lock(painter->mutex);
        const Vec3d eye = view.camera().eye();
        const bool  fill = painter->settings.tool != Painter::Tool::Circle && painter->settings.tool != Painter::Tool::Sphere;
        if (phase == 0)
            dabs.push_back({0, pick, pick, false, eye, painter->settings});
        else if (!fill) {
            // Follow the surface between two touch events.
            const double distance = (pixel - painter->last_pixel).norm();
            const int    steps    = std::clamp(int(distance / 14.), 1, 24);
            if (distance < 1.5) return true;
            for (int i = 1; i <= steps; ++i) {
                const Vec2d at = painter->last_pixel + (pixel - painter->last_pixel) * (double(i) / steps);
                Pick        next;
                if (!view.pick(at.x(), at.y(), next)) {
                    painter->last_pick = Pick();
                    continue;
                }
                dabs.push_back({1, painter->last_pick, next, painter->last_pick.facet >= 0, eye, painter->settings});
                painter->last_pick = next;
            }
        } else if (painter->settings.tool == Painter::Tool::Triangle && hit && (pick.facet != painter->last_pick.facet || pick.volume_id != painter->last_pick.volume_id))
            dabs.push_back({1, pick, pick, false, eye, painter->settings});
        if (phase == 0 || fill) painter->last_pick = pick;
        painter->last_pixel = pixel;
        for (Painter::Dab &dab : dabs) painter->queue.push_back(std::move(dab));
        if (phase == 2) painter->stroke = false;
    }
    if (!dabs.empty()) painter->wake.notify_all();
    return true;
}

void Engine::end_paint(bool keep)
{
    if (!m_painter) return;
    m_painter->wait_idle();
    std::unique_ptr<Painter, PainterDeleter> painter;
    {
        std::lock_guard<std::mutex> guard(m_painter_mutex);
        painter = std::move(m_painter);
    }
    if (keep) {
        Snapshot       before  = snapshot("Painting");
        bool           changed = false;
        for (ModelObject *object : m_model.objects)
            for (ModelVolume *volume : object->volumes)
                if (const auto part = painter->parts.find(volume->id().id); part != painter->parts.end())
                    changed |= annotation(*volume, painter->kind).set(*part->second.selector);
        if (changed) {
            touch(shown());
            remember(std::move(before));
        }
    }
    painter.reset();
    view.set_paint(PaintKind::None, 0.f);
}

void Engine::register_paint()
{
    auto state = [this] {
        if (!m_painter) return json({{"active", false}});
        m_painter->wait_idle();
        std::lock_guard<std::mutex> work(m_painter->work);
        return json({{"active", true}, {"undo", !m_painter->undo.empty()}, {"redo", !m_painter->redo.empty()}});
    };

    // {kind, overhangAngle?: degrees from vertical shown in blue}
    m_methods["paint.begin"] = [this, state](const json &a) {
        end_paint(true);
        if (extent() > LARGEST_PAINTED) throw UserError("paint-too-large");
        std::unique_ptr<Painter, PainterDeleter> painter(new Painter(view));
        painter->kind           = paint_kind(a.at("kind"));
        painter->overhang_angle = a.value("overhangAngle", 0.f);
        for (ModelObject *object : m_model.objects)
            for (ModelVolume *volume : object->volumes) {
                if (!volume->is_model_part()) continue;
                Painter::Part part;
                const Geometry::Transformation &instance = object->instances.front()->get_transformation();
                part.mesh            = volume->mesh_ptr();
                part.world           = instance.get_matrix() * volume->get_matrix();
                part.world_no_offset = instance.get_matrix_no_offset() * volume->get_matrix_no_offset();
                part.selector        = std::make_unique<TriangleSelector>(*part.mesh);
                // Same rule as the desktop: finer triangles for small models.
                part.selector->deserialize(annotation(*volume, painter->kind).get_data(), false);
                painter->parts.emplace(volume->id().id, std::move(part));
            }
        Painter *raw    = painter.get();
        painter->thread = std::thread([raw] { raw->run(); });
        view.set_paint(painter->kind, painter->overhang_angle);
        {
            std::lock_guard<std::mutex> guard(m_painter_mutex);
            m_painter = std::move(painter);
        }
        return state();
    };
    // {tool, radius, height, angle, state, overhangsOnly}. state: 0 erase, support/seam 1 add 2 block, colour: filament number
    m_methods["paint.tool"] = [this](const json &a) {
        if (!m_painter) return json(false);
        static const std::map<std::string, Painter::Tool> tools = {{"circle", Painter::Tool::Circle}, {"sphere", Painter::Tool::Sphere},
                                                                   {"triangle", Painter::Tool::Triangle}, {"height", Painter::Tool::Height},
                                                                   {"fill", Painter::Tool::Fill}, {"smart", Painter::Tool::Smart}};
        std::lock_guard<std::mutex> lock(m_painter->mutex);
        Painter::Settings          &s = m_painter->settings;
        if (a.contains("tool")) s.tool = tools.at(a["tool"].get<std::string>());
        s.radius         = std::clamp(a.value("radius", s.radius), 0.1f, 50.f);
        s.height         = std::clamp(a.value("height", s.height), 0.05f, 50.f);
        s.angle          = std::clamp(a.value("angle", s.angle), 0.f, 90.f);
        s.overhangs_only = a.value("overhangsOnly", s.overhangs_only);
        if (a.contains("state")) s.state = EnforcerBlockerType(std::clamp(a["state"].get<int>(), 0, m_painter->kind == PaintKind::Color ? int(m_presets->filament_presets.size()) : int(EnforcerBlockerType::BLOCKER)));
        return json(true);
    };
    auto change = [this, state](const std::function<void(Painter &)> &action) {
        if (m_painter) {
            m_painter->wait_idle();
            std::lock_guard<std::mutex> work(m_painter->work);
            action(*m_painter);
        }
        return state();
    };
    m_methods["paint.undo"] = [change](const json &) {
        return change([](Painter &p) {
            if (p.undo.empty()) return;
            p.redo.push_back(p.snapshot());
            p.restore(p.undo.back());
            p.undo.pop_back();
        });
    };
    m_methods["paint.redo"] = [change](const json &) {
        return change([](Painter &p) {
            if (p.redo.empty()) return;
            p.undo.push_back(p.snapshot());
            p.restore(p.redo.back());
            p.redo.pop_back();
        });
    };
    m_methods["paint.clear"] = [change](const json &) {
        return change([](Painter &p) {
            p.undo.push_back(p.snapshot());
            p.redo.clear();
            for (auto &[id, part] : p.parts) {
                part.selector->reset();
                p.show(id, part);
            }
        });
    };
    // Paints every face steeper than an angle. {angle, state}. From GLGizmoFdmSupports::select_facets_by_angle().
    m_methods["paint.overhangs"] = [change](const json &a) {
        const float angle = float(radians(a.value("angle", 45.)));
        const auto  value = EnforcerBlockerType(a.value("state", 1));
        return change([&](Painter &p) {
            p.undo.push_back(p.snapshot());
            p.redo.clear();
            for (auto &[id, part] : p.parts) {
                const Transform3d back  = part.world_no_offset.inverse();
                const Vec3f       down  = (back * Vec3d(-Vec3d::UnitZ())).cast<float>().normalized();
                const Vec3f       limit = (back * Vec3d(std::sin(angle), 0., -std::cos(angle))).cast<float>().normalized();
                const auto       &its   = part.mesh->its;
                for (int facet = 0; facet < int(its.indices.size()); ++facet)
                    if (its_face_normal(its, facet).dot(down) > limit.dot(down)) part.selector->set_facet(facet, value);
                p.show(id, part);
            }
        });
    };
    m_methods["paint.end"] = [this](const json &a) {
        end_paint(a.value("keep", true));
        json result = scene();
        sync_view();
        return result;
    };
}
} // namespace sc
