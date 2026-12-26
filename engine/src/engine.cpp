#include "engine.h"
#include "engine.hpp"

#include <cstring>

#include <boost/filesystem.hpp>
#include <boost/log/trivial.hpp>

#include "i18n.hpp"
#include "libslic3r/Utils.hpp"
#include "libslic3r/miniz_extension.hpp"
#include "libslic3r_version.h"

namespace fs = boost::filesystem;

namespace sc {

Engine::Engine(const std::string &resources, const std::string &data, const std::string &temp) : m_resources(resources), m_data(data), m_temp(temp)
{
    fs::create_directories(data);
    fs::create_directories(temp);
    set_resources_dir(resources);
    set_data_dir(data);
    set_temporary_dir(temp);
    set_logging_level(1);

    // The system profiles are used in place, straight from the resources.
    const fs::path system = fs::path(data) / "system", profiles = fs::path(resources) / "profiles";
    boost::system::error_code error;
    if (fs::is_symlink(fs::symlink_status(system, error)) && fs::read_symlink(system, error) != profiles) fs::remove(system, error);
    if (!fs::exists(system)) {
        fs::remove(system, error); // a dangling link
        fs::create_directory_symlink(profiles, system);
    }

    m_presets = std::make_unique<PresetBundle>();
    m_presets->setup_directories();
    // The desktop asks which printers and filaments to install; here everything is available.
    m_presets->load_presets(m_app_config, ForwardCompatibilitySubstitutionRule::EnableSilentDisableSystem);
    for (const auto &[id, vendor] : m_presets->vendors)
        for (const auto &model : vendor.models)
            for (const auto &variant : model.variants) m_app_config.set_variant(id, model.id, variant.name, true);
    std::map<std::string, std::string> filaments;
    for (const Preset &preset : m_presets->filaments)
        if (preset.is_system) filaments[preset.name] = "true";
    m_app_config.set_section(AppConfig::SECTION_FILAMENTS, filaments);

    register_presets();
    register_profiles();
    register_filaments();
    register_flush();
    register_model();
    register_transform();
    register_parts();
    register_plates();
    register_cut();
    register_ranges();
    register_ears();
    register_measure();
    register_emboss();
    register_picture();
    register_assembly();
    register_paint();
    register_slicing();
    register_gcode();
    register_advisor();
    register_preview();
    m_methods["version"] = [](const json &) { return json({{"engine", SLIC3R_VERSION}, {"name", SLIC3R_APP_NAME}}); };

    // trim: gives back what can be computed again.
    m_methods["memory"] = [this](const json &a) {
        if (a.value("trim", false) && !m_slicing) {
            if (m_print) m_print->clear();
            return_memory();
        }
        const Memory now = memory_now();
        return json({{"used", now.used}, {"available", now.available}, {"total", now.total}, {"tight", now.tight()}});
    };

    // Left by an app that was stopped.
    std::vector<fs::path> old;
    for (const auto &file : fs::directory_iterator(temp))
        if (const std::string name = file.path().filename().string(); name.rfind("sliced-", 0) == 0 || name.rfind("trial-", 0) == 0) old.push_back(file.path());
    for (const fs::path &file : old) fs::remove(file, error);

    start_over();
    PresetBundle::PresetPreferences first;
    first.printer_model_id = "Elegoo Centauri 2";
    first.printer_variant  = "0.4";
    m_presets->load_selections(m_app_config, first);
    after_printer_change();
    sync_view();
}

Engine::~Engine()
{
    cancel();
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    end_paint(false);
    view.stop();
    for (const Plate &plate : m_plates)
        if (plate.file && plate.file->lasting) plate.file->gcode_path.clear();
}

json Engine::call(const std::string &method, const json &args)
{
    const auto found = m_methods.find(method);
    if (found == m_methods.end()) throw std::runtime_error("Unknown method: " + method);
    return m_workers.run([&] {
        std::unique_lock<std::recursive_mutex> lock(m_mutex);
        m_call_lock = &lock;
        if (!args.value("glance", false)) m_give_way = false; // the one that waited
        return found->second(args);
    });
}

int Engine::progress(std::string &text) const
{
    std::lock_guard<std::mutex> lock(m_status_mutex);
    text = m_status;
    return m_percent;
}

void Engine::cancel()
{
    std::lock_guard<std::mutex> lock(m_status_mutex);
    m_stop = true;
    if (m_running != nullptr) m_running->cancel();
}

Engine::Work::Work(Engine &engine) : engine(engine)
{
    std::lock_guard<std::mutex> lock(engine.m_status_mutex);
    engine.m_stop    = false;
    engine.m_percent = 0;
    engine.m_status.clear();
}

Engine::Work::~Work() { engine.m_percent = -1; }

void Engine::Work::percent(double done) { engine.m_percent = std::clamp(int(done), 0, 99); }

void Engine::Work::at(double part)
{
    if (engine.m_stop) throw CanceledException();
    percent(part * 100.);
}
} // namespace sc

// ---- C API ---------------------------------------------------------------------------------------

struct sc_engine
{
    std::unique_ptr<sc::Engine> engine;
};

namespace {
std::string startup_error;

char *copy_string(const std::string &text)
{
    char *memory = static_cast<char *>(std::malloc(text.size() + 1));
    if (memory != nullptr) std::memcpy(memory, text.c_str(), text.size() + 1);
    return memory;
}

std::string dump(const sc::json &value) { return value.dump(-1, ' ', false, sc::json::error_handler_t::replace); }

template<class F> auto guarded(F &&action, decltype(action()) fallback) -> decltype(action())
{
    try {
        return action();
    } catch (const std::exception &e) {
        BOOST_LOG_TRIVIAL(error) << "Engine: " << e.what();
    } catch (...) {}
    return fallback;
}
} // namespace

extern "C" {

sc_engine *sc_create(const char *resources, const char *data, const char *temp)
{
    try {
        auto handle    = std::make_unique<sc_engine>();
        handle->engine = std::make_unique<sc::Engine>(resources, data, temp);
        return handle.release();
    } catch (const std::exception &e) {
        startup_error = e.what();
    } catch (...) {
        startup_error = "Unknown error";
    }
    BOOST_LOG_TRIVIAL(fatal) << "Engine could not start: " << startup_error;
    return nullptr;
}

int sc_unpack(const char *zip, const char *folder)
{
    namespace fs = boost::filesystem;
    mz_zip_archive archive;
    mz_zip_zero_struct(&archive);
    if (!Slic3r::open_zip_reader(&archive, zip)) return 0;
    bool done = true;
    try {
        for (mz_uint i = 0; i < mz_zip_reader_get_num_files(&archive) && done; ++i) {
            mz_zip_archive_file_stat entry;
            done = mz_zip_reader_file_stat(&archive, i, &entry) != 0;
            const fs::path target = fs::path(folder) / entry.m_filename;
            if (!done || entry.m_is_directory || target.string().find("..") != std::string::npos) continue;
            fs::create_directories(target.parent_path());
            done = mz_zip_reader_extract_to_file(&archive, i, target.string().c_str(), 0) != 0;
        }
    } catch (const std::exception &e) {
        BOOST_LOG_TRIVIAL(error) << "Unpacking failed: " << e.what();
        done = false;
    }
    Slic3r::close_zip_reader(&archive);
    return done ? 1 : 0;
}

const char *sc_startup_error(void) { return startup_error.c_str(); }

void sc_destroy(sc_engine *handle) { delete handle; }

char *sc_call(sc_engine *handle, const char *method, const char *arguments)
{
    sc::json reply;
    try {
        const sc::json args = arguments == nullptr || *arguments == 0 ? sc::json::object() : sc::json::parse(arguments);
        reply["ok"]         = handle->engine->call(method, args);
    } catch (const sc::UserError &e) {
        reply = {{"error", e.what()}};
    } catch (const Slic3r::CanceledException &) {
        reply = {{"error", "canceled"}, {"canceled", true}};
    } catch (const std::bad_alloc &) {
        reply = {{"error", "Out of memory"}, {"memory", true}};
    } catch (const std::exception &e) {
        reply = {{"error", e.what()}, {"internal", true}};
    } catch (...) {
        reply = {{"error", "Unknown error"}, {"internal", true}};
    }
    return copy_string(dump(reply));
}

void sc_free(void *memory) { std::free(memory); }

int sc_progress(sc_engine *handle, char *text, int capacity)
{
    std::string status;
    const int   percent = handle->engine->progress(status);
    if (text != nullptr && capacity > 0) {
        size_t size = std::min(status.size(), size_t(capacity - 1));
        while (size > 0 && size < status.size() && (static_cast<unsigned char>(status[size]) & 0xC0) == 0x80) --size; // whole characters only
        std::memcpy(text, status.data(), size);
        text[size] = 0;
    }
    return percent;
}

void sc_cancel(sc_engine *handle) { handle->engine->cancel(); }
void sc_give_way(sc_engine *handle) { handle->engine->give_way(); }

int sc_view_window(sc_engine *handle, void *native_window, int width, int height)
{
    return guarded([&] { return handle->engine->view.attach_window(native_window, width, height) ? 1 : 0; }, 0);
}
void sc_view_resize(sc_engine *handle, int width, int height) { handle->engine->view.resize(width, height); }
void sc_view_pause(sc_engine *handle, int on) { handle->engine->view.pause(on != 0); }
int  sc_view_read(sc_engine *handle, int width, int height, uint8_t *rgba)
{
    return guarded([&] { return handle->engine->view.read(width, height, rgba) ? 1 : 0; }, 0);
}
int64_t sc_view_revision(sc_engine *handle) { return handle->engine->view.revision(); }
void    sc_view_gesture(sc_engine *handle, int kind, double a, double b, double c) { handle->engine->view.gesture(kind, a, b, c); }

static int tell(const sc::Pick &pick, double *out)
{
    const double values[] = {double(pick.object_id), double(pick.instance_id), double(pick.volume_id), double(pick.facet),
                             pick.hit.x(), pick.hit.y(), pick.hit.z(), pick.normal.x(), pick.normal.y(), pick.normal.z()};
    std::copy(std::begin(values), std::end(values), out);
    return 1;
}

int sc_view_pick(sc_engine *handle, double x, double y, double *out)
{
    return guarded([&] {
        sc::Pick pick;
        return handle->engine->view.pick(x, y, pick) ? tell(pick, out) : 0;
    }, 0);
}

int sc_view_slide(sc_engine *handle, int64_t instance, int64_t part, double from_x, double from_y, double x, double y, double *out)
{
    return guarded([&] {
        sc::Pick pick;
        return handle->engine->view.slide(size_t(instance), size_t(part), {from_x, from_y}, {x, y}, pick) ? tell(pick, out) : 0;
    }, 0);
}

int sc_view_unproject(sc_engine *handle, double x, double y, double z, double *out_xy)
{
    Slic3r::Vec3d origin, direction;
    handle->engine->view.ray(x, y, origin, direction);
    if (std::abs(direction.z()) < 1e-6) return 0;
    const double t = (z - origin.z()) / direction.z();
    if (t <= 0) return 0;
    out_xy[0] = origin.x() + direction.x() * t;
    out_xy[1] = origin.y() + direction.y() * t;
    return 1;
}

int sc_view_project(sc_engine *handle, double x, double y, double z, double *out_xy)
{
    Slic3r::Vec2d pixel;
    if (!handle->engine->view.project(Slic3r::Vec3d(x, y, z), pixel)) return 0;
    out_xy[0] = pixel.x();
    out_xy[1] = pixel.y();
    return 1;
}

void sc_view_drag(sc_engine *handle, double dx, double dy, double dz) { handle->engine->view.drag(Slic3r::Vec3d(dx, dy, dz)); }
void sc_view_handles(sc_engine *handle, int kind, double dp) { handle->engine->view.set_handles(sc::HandleKind(std::clamp(kind, 0, 3)), dp); }
int  sc_view_grip(sc_engine *handle, double x, double y)
{
    return guarded([&] { return handle->engine->view.grip(x, y); }, 0);
}
int sc_view_hold(sc_engine *handle, int phase, double x, double y, double *out)
{
    return guarded([&] {
        sc::View &view = handle->engine->view;
        if (phase >= 2) {
            view.let_go(phase == 3);
            return 0;
        }
        const sc::View::Hold now = phase == 0 ? view.take(x, y) : view.hold(x, y);
        for (int i = 0; i < 3; ++i) out[i] = now.axis[i];
        out[3] = now.held.value;
        out[4] = now.held.rests ? 1. : 0.;
        out[5] = now.held.flat ? 1. : 0.;
        return now.id;
    }, 0);
}
int  sc_view_paint(sc_engine *handle, int phase, double x, double y)
{
    return guarded([&] { return handle->engine->paint_stroke(phase, x, y) ? 1 : 0; }, 0);
}
void sc_view_layers(sc_engine *handle, int first, int last) { handle->engine->view.set_preview_layers(first, last); }
void sc_view_moves(sc_engine *handle, int64_t last_move) { handle->engine->view.set_preview_moves(last_move); }

} // extern "C"
