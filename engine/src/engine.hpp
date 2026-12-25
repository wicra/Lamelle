#pragma once
#include <atomic>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <vector>

#include <nlohmann/json.hpp>

#include "libslic3r/AppConfig.hpp"
#include "libslic3r/Arrange.hpp"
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

/// The print profile in use, with the changes made to it.
struct PrintSettings
{
    std::string        printer, preset;
    DynamicPrintConfig config;
};

/// The filaments of the plate: their profiles, and what the project says of them.
struct FilamentSlots
{
    std::string              printer;
    std::vector<std::string> presets;
    DynamicPrintConfig       project;
};

struct Snapshot
{
    std::string                  name;
    Model                        model;
    std::optional<PrintSettings> settings; // for the edits that also change them
    std::optional<FilamentSlots> filaments;
};

/// What an edit changes besides the plate.
enum Also : unsigned { ALSO_NOTHING = 0, ALSO_PRINT = 1, ALSO_FILAMENTS = 2 };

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
    void                          register_profiles();
    void                          register_filaments();
    void                          register_flush();
    void                          register_model();
    void                          register_cut();
    void                          register_ranges();
    void                          register_ears();
    void                          register_paint();
    void                          register_slicing();
    void                          register_advisor();
    void                          register_preview();

    // ---- presets (presets.cpp)
    PresetCollection &collection(const std::string &type);
    json              session_state();
    void              restore_session(const json &state);
    json              presets_state();
    json              preset_list(PresetCollection &presets);
    json              printer_models();
    json              option_definitions(const std::string &type);
    json              config_state(const std::string &type, const json &target = {});
    json              set_options(const json &args);
    void              select_printer(const std::string &name);
    void              change_printer(const std::string &name);
    void              after_printer_change();
    DynamicPrintConfig full_config() const;
    // the filaments of the plate (filaments.cpp)
    void                set_filaments(const json &slots);
    void                change_filaments(const json &slots);
    void                remove_filament(size_t slot, size_t instead);
    // Objects cannot use more filaments than there are.
    void                limit_filaments();
    FilamentSlots       filament_slots() const;
    void                set_filament_slots(const FilamentSlots &slots);
    // what is purged between filaments (flush.cpp)
    std::vector<double> automatic_flush() const;
    void                keep_flush(const std::function<void()> &change);
    json                flush_state() const;
    void                set_flush(const json &args);
    // the user's own (profiles.cpp)
    json              user_profiles();
    json              import_profiles(const json &args);
    json              export_profiles(const json &args);
    Preset           &own_profile(const std::string &type, const std::string &name);
    void              delete_profile(const std::string &type, const std::string &name);
    void              rename_profile(const std::string &type, const std::string &from, const std::string &to);
    DynamicPrintConfig print_changes() const;
    void              change_print(const DynamicPrintConfig &changes);
    PrintSettings     print_settings() const;
    void              set_print_settings(const PrintSettings &settings);

    // ---- model (model.cpp)
    // Runs an edit, records it for undo, refreshes the view and answers with the new scene.
    Method         edit(const char *name, std::function<void(const json &)> action, unsigned also = ALSO_NOTHING);
    json           scene();
    std::vector<SceneVolume> scene_volumes() const;
    std::vector<ColorRGBA>   palette() const;
    void           sync_view();
    Snapshot       snapshot(const std::string &name, unsigned also = ALSO_NOTHING) const;
    void           restore(const Snapshot &snapshot);
    // Records what the plate was before an edit.
    void           remember(Snapshot before);
    // Goes back, and leaves in the other list how to come here again.
    json           step(std::vector<Snapshot> &from, std::vector<Snapshot> &to);
    ModelObject   *object_by_id(size_t id);
    ModelInstance *instance_by_id(size_t id);
    ModelVolume   *volume_by_id(size_t id);
    std::vector<ModelInstance *> instances_of(const json &args);
    std::vector<ModelObject *>   objects_of(const json &args);
    // plate: which one of the file, or -1 for all of them.
    json           add_file(const std::string &path, const std::string &name, bool use_settings, int plate);
    void           set_layer_code(const json &args);
    void           place_new(const std::vector<ModelObject *> &objects);
    // Moves these to the free places nearest to the middle of the plate. Everything else stays where it is.
    void           place(const std::vector<ModelInstance *> &moving);
    void           arrange(bool rotate, double distance);
    arrangement::ArrangePolygons reserved(const DynamicPrintConfig &config);
    void           put_aside(const std::vector<ModelInstance *> &instances);
    void           update_volume_states();
    json           object_config_state(ModelConfig &config);
    ModelConfig   &config_target(const json &args);
    void           set_own_option(ModelConfig &target, const std::string &key, const json &value);
    void           save_project(const std::string &path);

    // ---- settings between two heights (ranges.cpp)
    ModelConfig &range_config(const json &args);
    void         put_range(const json &args);
    static void  complete_ranges(Model &model, const DynamicPrintConfig &plate);
    static void  simplify_ranges(Model &model, const DynamicPrintConfig &plate);

    // ---- brim ears (ears.cpp)
    std::optional<std::vector<BrimPoint>> touch_ears(const json &args);
    json                                  show_ears(const json &args);
    void                                  forget_lost_ears(ModelObject &object);

    // What a tool shows over the plate: drawn again whenever the plate changes, until it cannot be.
    void                  set_overlay(std::function<void()> draw);
    void                  draw_overlay();
    std::function<void()> m_overlay;

    // ---- cutting (cut.cpp)
    std::vector<ModelObject *> cut(const json &args);
    json                       show_cut(const json &args);
    json                       cut_points(const json &args);
    json                       touch_cut(const json &args);
    json                       cut_groove(const json &args);

    void           put_text(const json &args); // text.cpp
    size_t         m_added_volume = 0;

    // ---- slicing (slicing.cpp)
    // One at work: tells the progress, can be cancelled, and keeps what the print engine has to say.
    struct Run
    {
        Run(Engine &engine, Print &print);
        ~Run();
        // Gives the plate to the print engine. Refuses what cannot be printed.
        void apply(const Model &plate, const DynamicPrintConfig &config);
        // The rest of the engine stays usable meanwhile: the job must not touch the plate.
        void work(std::unique_lock<std::recursive_mutex> &lock, const std::function<void()> &job);
        bool asks_for_supports();
        void forget_warnings();
        json notes();

        Engine                                             &engine;
        Print                                              &print;
        std::mutex                                          mutex; // warnings may come from several threads
        std::set<std::tuple<int, std::string, std::string>> warnings; // level, text, what the app can do about it
    };
    json slice();
    static json summarize(const SliceResult &result, json warnings);

    // ---- the best way to print an object (advisor.cpp)
    json postures(const json &args);
    void apply_plan(const json &plan);
    json try_plan(const json &plan);
    int  m_trials = 0;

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
    Print                        *m_running = nullptr; // the one at work, under m_status_mutex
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
