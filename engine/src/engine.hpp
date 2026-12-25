#pragma once
#include <atomic>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <vector>

#include <nlohmann/json.hpp>

#include "libslic3r/AppConfig.hpp"
#include "libslic3r/BuildVolume.hpp"
#include "libslic3r/GCode/GCodeProcessor.hpp"
#include "libslic3r/Model.hpp"
#include "libslic3r/PresetBundle.hpp"
#include "libslic3r/Print.hpp"
#include "libslic3r/calib.hpp"

#include "view/view.hpp"

namespace sc {
using json = nlohmann::json;
using namespace Slic3r;

// Shown to the user as is, already translated.
struct UserError : std::runtime_error
{
    using std::runtime_error::runtime_error;
};

struct Snapshot
{
    std::string name;
    Model       model;
};

struct SliceResult
{
    GCodeProcessorResult     gcode;
    std::string              gcode_path;
    json                     summary;
    std::vector<std::string> colors;
};

class Engine
{
public:
    Engine(const std::string &resources, const std::string &data, const std::string &temp);
    ~Engine();

    json call(const std::string &method, const json &args);

    int  progress(std::string &text) const;
    void cancel();
    View view;

    // Painting strokes come from the view, on the UI thread.
    bool paint_stroke(int phase, double x, double y);

private:
    using Method = std::function<json(const json &)>;
    std::map<std::string, Method> m_methods;
    void                          register_presets();
    void                          register_model();
    void                          register_paint();
    void                          register_slicing();
    void                          register_preview();

    // ---- presets (presets.cpp)
    PresetCollection &collection(const std::string &type);
    json              session_state();
    void              restore_session(const json &state);
    json              presets_state();
    json              preset_list(PresetCollection &presets);
    json              printer_models();
    json              option_definitions(const std::string &type);
    json              config_state(const std::string &type);
    json              set_options(const json &args);
    void              select_printer(const std::string &name);
    void              set_filaments(const json &slots);
    void              update_flush_volumes();
    void              after_printer_change();
    DynamicPrintConfig full_config() const;

    // ---- model (model.cpp)
    json           scene();
    void           sync_view();
    void           take_snapshot(const std::string &name);
    void           restore(const Snapshot &snapshot);
    ModelObject   *object_by_id(size_t id);
    ModelInstance *instance_by_id(size_t id);
    ModelVolume   *volume_by_id(size_t id);
    std::vector<ModelInstance *> instances_of(const json &args);
    std::vector<ModelObject *>   objects_of(const json &args);
    // plate: which one of the file, or -1 for all of them.
    json           add_file(const std::string &path, const std::string &name, bool use_settings, int plate);
    void           set_layer_code(const json &args);
    void           place_new(const std::vector<ModelObject *> &objects);
    void           arrange(bool rotate, double distance);
    void           update_volume_states();
    json           object_config_state(ModelConfig &config);
    ModelConfig   &config_target(const json &args);
    void           save_project(const std::string &path);

    void           put_text(const json &args); // text.cpp
    size_t         m_added_volume = 0;

    // ---- slicing (slicing.cpp)
    json slice();
    json summarize(const Print &print, SliceResult &result, json warnings);

    // ---- calibration prints (calibration.cpp)
    struct Calibration
    {
        json             request;
        std::set<size_t> objects;
    };
    std::vector<Calibration> m_calibrations; // several, for undo
    void         start_calibration(const json &args);
    void         adopt_calibration(const std::string &text, const std::vector<ModelObject *> &objects);
    const json  *calibration() const; // of the objects on the plate, or null
    Calib_Params calibration_params(const DynamicPrintConfig &config) const;

    // ---- prime tower (tower.cpp)
    struct Tower
    {
        bool   visible = false;
        double x = 0, y = 0, width = 0, depth = 0, height = 0, brim = 0, rotation = 0;
    };
    std::vector<int> used_filaments(bool with_layer_codes = true);
    Tower            prime_tower();
    void             place_tower_inside();

    // ---- painting (paint.cpp)
    void end_paint(bool keep);

    mutable std::recursive_mutex  m_mutex;
    std::unique_lock<std::recursive_mutex> *m_call_lock = nullptr;
    std::string                   m_resources, m_data, m_temp;

    AppConfig                     m_app_config;
    std::unique_ptr<PresetBundle> m_presets;
    Model                         m_model;
    bool m_printer_chosen = false;
    BuildVolume                   m_volume;
    std::vector<Snapshot>         m_undo, m_redo;
    std::string                   m_note; // something to tell the user after a successful edit

    std::unique_ptr<Print>        m_print;
    std::shared_ptr<SliceResult>  m_result;
    std::atomic<bool>             m_slicing{false};
    std::atomic<int>              m_percent{-1};
    mutable std::mutex            m_status_mutex;
    std::string                   m_status;

    struct Painter;
    struct PainterDeleter { void operator()(Painter *painter) const; };
    std::unique_ptr<Painter, PainterDeleter> m_painter;
    std::mutex                    m_painter_mutex; // the pointer, shared with the UI thread
};
} // namespace sc
