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
#include "workers.hpp"

namespace sc {
using json = nlohmann::json;
using namespace Slic3r;

// Shown to the user as is, already translated.
struct UserError : std::runtime_error
{
    using std::runtime_error::runtime_error;
};

// Of the format of scripts/pack-calibration.py.
indexed_triangle_set read_mesh(const std::string &path);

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

struct SliceResult;

/// One of the plates of the project. The objects of the one shown are in Engine::m_model.
struct Plate
{
    size_t                       id       = 0;
    size_t                       revision = 0;     // another one each time that something changes on it
    std::string                  name;
    bool                         locked   = false; // spreading the objects over the plates leaves this one alone
    DynamicPrintConfig           config;           // what only this plate changes, see PLATE_KEYS in plates.cpp
    Vec2d                        tower    = Vec2d(165., 250.); // where the desktop first puts it, before it is brought back inside
    std::shared_ptr<const Model> model;            // null for the one shown
    std::shared_ptr<SliceResult> file;             // a G-code that was opened: it takes the whole plate, in place of objects
};

/// The project before an edit.
struct Snapshot
{
    std::string                  name;
    Model                        model;
    std::vector<Plate>           plates;
    size_t                       plate = 0;
    std::optional<PrintSettings> settings; // for the edits that also change them
    std::optional<FilamentSlots> filaments;
};

/// What an edit changes besides the objects of the plate shown. ONLY_PLATES: the plates themselves, and not these objects.
enum Also : unsigned { ALSO_NOTHING = 0, ALSO_PRINT = 1, ALSO_FILAMENTS = 2, ONLY_PLATES = 4 };

/// The G-code of a plate, sliced here or opened. Its file lasts as long, with what is beside it.
struct SliceResult
{
    SliceResult() = default;
    ~SliceResult();
    SliceResult(const SliceResult &)            = delete;
    SliceResult &operator=(const SliceResult &) = delete;

    GCodeProcessorResult     gcode;
    std::string              gcode_path;
    json                     summary;
    std::vector<std::string> colors;
    size_t                   revision = 0, settings = 0; // of the plate, and of all the settings, when it was sliced
    // Of one that was opened.
    BoundingBoxf3            box;             // of what it prints
    std::string              picture;         // the path of a PNG
    bool                     lasting = false; // the app opens it again the next time: it stays when the engine closes
};

/// Several plates of the desktop are side by side, in rows. The first one is where the plate shown is here.
struct PlateGrid
{
    PlateGrid(const BoundingBoxf &bed, int count);
    Vec3d origin(int plate) const;
    // For something at this point of the plate. What lies beside it would be on its neighbour: it goes beside all of them.
    Vec3d origin(int plate, const Vec3d &point) const;
    int   plate_at(const Vec3d &point) const; // -1: beside all of them

    BoundingBoxf bed;
    Vec2d        stride;
    int          count, across, down;
};

// Slices, owing nothing to what was sliced before.
void compute(Print &print);

class Engine
{
public:
    Engine(const std::string &resources, const std::string &data, const std::string &temp);
    ~Engine();

    json call(const std::string &method, const json &args);

    int  progress(std::string &text) const;
    void cancel();
    void give_way() { m_give_way = true; }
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
    void                          register_transform();
    void                          register_parts();
    void                          register_plates();
    void                          register_cut();
    void                          register_ranges();
    void                          register_ears();
    void                          register_measure();
    void                          register_emboss();
    void                          register_picture();
    void                          register_assembly();
    void                          register_paint();
    void                          register_slicing();
    void                          register_gcode();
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
    // Every setting for the plate shown.
    DynamicPrintConfig full_config() const;
    // The print settings of the plate shown: some may be its own.
    DynamicPrintConfig plate_config() const;
    // the filaments of the plate (filaments.cpp)
    void                set_filaments(const json &slots);
    void                change_filaments(const json &slots);
    void                remove_filament(size_t slot, size_t instead);
    // Objects cannot use more filaments than there are.
    void                limit_filaments();
    void                check_filament(const std::string &key, const DynamicPrintConfig &config) const; // throws when it names one that is not there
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
    double         extent() const;
    Method         edit(const char *name, std::function<void(const json &)> action, unsigned also = ALSO_NOTHING);
    json           scene();
    std::vector<SceneVolume> scene_volumes(const Model &model) const;
    std::vector<ColorRGBA>   palette() const;
    void           sync_view();
    // What the thumbnails show: the plate, whatever is on the screen.
    View::Shot     plate_shot();

    // ---- the pieces together, see assembly.cpp
    struct Assembly
    {
        double           apart = 1.;
        std::set<size_t> hidden;
        std::optional<Pick> face; // that will go against another one
    };
    std::optional<Assembly> m_assembly; // while it is shown in place of the plate
    // Where a copy goes when all are put together.
    Transform3d                  assembled(const ModelInstance &instance, size_t plate) const;
    // From now on it says so itself: something is about to change its place, or to make several pieces of it.
    std::vector<ModelInstance *> keep_assembled(ModelObject &object) const;
    std::vector<SceneVolume>     assembly_volumes() const;
    void                         mark_face();
    void                         move_assembled(const json &ids, const std::function<Transform3d(const Transform3d &)> &move);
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
    std::vector<ModelVolume *>   parts_of(const json &args);
    Model          read_shapes(const std::string &path, json &notes); // of any kind of file
    // {path, name, settings: take those of the file, plate: which one of the file (-1: all), restore: the project of the last time}
    json           add_file(const json &args);
    void           set_layer_code(const json &args);
    void           place_new(const std::vector<ModelObject *> &objects);
    // Moves these to the free places nearest to the middle of the plate. Everything else stays where it is.
    // Answers with those that have no room.
    std::vector<ModelInstance *> place(const std::vector<ModelInstance *> &moving);
    // The same, for what is new on the plate: the rest goes on a new one, which is shown if nothing could stay here.
    void                         make_room(const std::vector<ModelInstance *> &moving);
    bool                         crowded(const ModelInstance &instance);
    // Arranges the plate shown, or only this object around the others. Answers with those that need another plate. What fits on none is put aside.
    std::vector<ModelInstance *> arrange(bool rotate, double distance, const ModelObject *only = nullptr);
    // The same, and the rest goes on the next plates: those given first, which are empty, then new ones.
    void           arrange_on(std::vector<size_t> plates, bool rotate, double distance);
    arrangement::ArrangePolygons reserved(const DynamicPrintConfig &config);
    void           put_aside(const std::vector<ModelInstance *> &instances);
    void           update_volume_states(bool everywhere = false);
    json           object_config_state(ModelConfig &config);
    ModelConfig   &config_target(const json &args);
    void           set_own_option(ModelConfig &target, const std::string &key, const json &value);
    struct Project;
    std::shared_ptr<Project> project();
    void           save_project(const std::string &path);
    void           keep_project(const std::string &path, bool empty);

    // ---- placing (transform.cpp)
    ModelInstance *instance_showing(const ModelVolume &volume, const json &args);
    void           reshape(const json &args, const std::function<Matrix3d(const Matrix3d &)> &change);
    void           settle(ModelInstance &instance);
    void           settle(ModelObject &object);

    // ---- shapes (parts.cpp)
    void           combine(const json &args);
    void           set_unit(const json &args);
    void           replace_shape(const json &args);

    // ---- plates (plates.cpp)
    Plate                     &shown() { return m_plates[m_plate]; }
    const Plate               &shown() const { return m_plates[m_plate]; }
    const Model               &model_of(size_t plate) const { return plate == m_plate ? m_model : *m_plates[plate].model; }
    // Something changed on it: what was sliced is of the past.
    void                       touch(Plate &plate) { plate.revision = ++m_revisions; }
    size_t                     plate_index(size_t id) const;
    size_t                     plate_of(const json &args) const; // {plate: index}, the one shown when absent
    void                       show_plate(size_t plate);
    // An empty one, at this place among the others.
    void                       add_plate(size_t at);
    void                       delete_plate(size_t plate);
    void                       duplicate_plate(size_t plate);
    void                       start_over(); // with a single empty plate
    bool                       empty_project() const;
    bool                       blank(size_t plate) const; // nothing was done with it
    // Changes the objects of every plate. The action tells whether it did something.
    void                       each_plate(const std::function<bool(Model &)> &action);
    void                       set_plate_option(size_t plate, const std::string &key, const json &value);
    // Filaments are named by their number: gone is the one taken away, or 0 when only their count changed.
    void                       follow_filaments(DynamicPrintConfig &plate, int count, int gone = 0) const;
    // Gives objects new on the plate shown what its own settings ask of them.
    void                       follow_plate(const std::vector<ModelObject *> &objects);
    // Takes copies away from the plate shown, with what they are made of.
    Model                      take_away(const std::vector<ModelInstance *> &instances);
    // Puts objects on the plate shown, as they are.
    std::vector<ModelObject *> bring(Model from);
    void                       spill(const std::vector<ModelInstance *> &instances, std::vector<size_t> plates, bool rotate, double distance);
    void                       move_to_plate(const std::vector<ModelInstance *> &instances, std::optional<size_t> plate);
    void                       arrange_all(bool rotate, double distance);
    json                       plates_state() const;
    json                       plate_pictures(const std::string &folder);
    struct Picture
    {
        size_t                 revision = 0; // of the plate
        std::vector<ColorRGBA> palette;
        ThumbnailData          image;
        std::string            path; // once written for the app
    };
    Picture                   &picture_of(size_t plate);

    // ---- settings between two heights (ranges.cpp)
    ModelConfig &range_config(const json &args);
    void         put_range(const json &args);
    static void  complete_ranges(Model &model, const DynamicPrintConfig &plate);
    static void  simplify_ranges(Model &model, const DynamicPrintConfig &plate);

    // ---- brim ears (ears.cpp)
    std::optional<std::vector<BrimPoint>> touch_ears(const json &args);
    json                                  show_ears(const json &args);
    void                                  forget_lost_ears(ModelObject &object);

    // ---- measuring (measure.cpp)
    struct Solid;
    std::shared_ptr<const Solid>              solid_of(const ModelInstance &instance, const ModelVolume &volume);
    json                                      touch_measure(const json &args);
    json                                      measure(const json &args);
    std::vector<std::shared_ptr<const Solid>> m_solids; // the last ones used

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

    size_t         m_added_volume = 0; // by the edit at work

    // ---- texts and drawings on objects (emboss.cpp)
    struct Stamp;
    std::string              font_path(const std::string &name) const;
    std::string              font_path(const EmbossStyle &style) const;
    std::vector<std::string> backup_fonts() const;
    Stamp                    stamp(TextConfiguration text, const std::string &font, const std::vector<std::string> &backup);
    Stamp                    stamp(EmbossShape::SvgFile file, double scale);
    std::optional<Stamp>     stamp_of(const ModelVolume &volume);
    void                     emboss(const json &args);
    json                     embossed(const json &args);
    void                     follow_surface(ModelVolume &volume);
    void                     place_stamp(const json &args);
    double                   too_thin(const Stamp &made, double wide) const;
    std::string              m_emboss_missing;    // letters that no font has, in the last text
    double                   m_emboss_beside = 0; // the part of the last text or drawing that found no surface
    double                   m_emboss_thin   = 0; // the part of it that is thinner than a line of the printer
    bool                     m_emboss_flat   = false; // it is on one flat face: there is nothing to follow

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
    static json summarize(const SliceResult &result, const ConfigBase &config, json warnings);
    // Everything the G-code depends on, besides what is on the plate.
    std::string                  settings_text() const;
    size_t                       settings_stamp(size_t plate, const std::string &common) const;
    std::shared_ptr<SliceResult> result_of(size_t plate) const; // null when it was never sliced
    std::shared_ptr<SliceResult> result_shown() const;          // refused when it was never sliced
    // The summary for the app, null when it was never sliced.
    json                         result_state(size_t plate) const;
    void                         forget_results(); // of the plates that are gone
    void                         keep_layers(const std::shared_ptr<SliceResult> &result); // gives them to the view, in place of the others
    void                         show_layers(); // of the plate shown, read again from its file when the view has others

    // ---- a G-code made here, or by another slicer (gcode_file.cpp)
    struct GcodeFile
    {
        DynamicPrintConfig config;        // complete, for as many filaments as it uses
        bool               known = false; // the file has its own
        std::string        producer;
    };
    GcodeFile read_gcode(const std::string &path, GCodeProcessorResult &gcode);
    void      find_out(const std::shared_ptr<SliceResult> &result);
    void      open_gcode(const json &args);
    void      leave_file(); // what is new does not go on the plate of a G-code

    // ---- the best way to print an object (advisor.cpp)
    json postures(const json &args);
    double apply_plan(const json &plan);
    void   print_one_by_one();
    json try_plan(const json &plan);
    int  m_trials = 0;
    bool m_mixed  = false; // the user accepts filaments made for different temperatures in one print

    // ---- calibration prints (calibration.cpp)
    struct Calibration
    {
        json             request;
        std::set<size_t> objects;
    };
    std::vector<Calibration> m_calibrations; // several, for undo
    void         start_calibration(const json &args);
    // text: what a project says of the test on one of its plates.
    void         adopt_calibration(const std::string &text, int plate, const std::vector<ModelObject *> &objects);
    void         follow_calibration(const ModelObject &object, const ModelObject &copy);
    const json  *calibration(const Model &model) const; // of the objects on a plate, or null
    const json  *calibration() const { return calibration(m_model); }
    Calib_Params calibration_params(const DynamicPrintConfig &config) const;
    void         draw_pattern(Model &model, const DynamicPrintConfig &config) const;
    json         calibration_choices() const; // what depends on the printer

    // ---- prime tower (tower.cpp)
    struct Tower
    {
        bool   visible = false;
        double x = 0, y = 0, width = 0, depth = 0, height = 0, brim = 0, rotation = 0;
    };
    std::vector<int> used_filaments(const Model &model, bool with_layer_codes = true) const;
    Tower            prime_tower();
    void             place_tower_inside();

    // ---- painting (paint.cpp)
    void end_paint(bool keep);

    mutable std::recursive_mutex  m_mutex;
    std::unique_lock<std::recursive_mutex> *m_call_lock = nullptr;
    Workers                                 m_workers;
    std::string                   m_resources, m_data, m_temp;

    AppConfig                     m_app_config;
    std::unique_ptr<PresetBundle> m_presets;
    Model                         m_model; // of the plate shown
    std::vector<Plate>            m_plates;
    size_t                        m_plate = 0, m_revisions = 0, m_plate_ids = 0;
    bool m_printer_chosen = false;
    BuildVolume                   m_volume;
    std::vector<Snapshot>         m_undo, m_redo;
    std::string                   m_note; // something to tell the user after a successful edit

    std::unique_ptr<Print>        m_print;
    std::map<size_t, std::shared_ptr<SliceResult>> m_results; // of each plate, by its id
    std::weak_ptr<SliceResult>    m_layers;  // the one the view has the layers of
    std::weak_ptr<SliceResult>    m_printed; // the one the print engine made last
    size_t                        m_slices = 0;
    std::map<size_t, Picture>     m_pictures; // of each plate, by its id
    size_t                        m_pictures_made = 0;
    Print                        *m_running = nullptr; // the one at work, under m_status_mutex
    std::atomic<bool>             m_slicing{false}, m_stop{false}; // m_stop: for what is not a print at work
    std::atomic<bool>             m_give_way{false};               // see sc_give_way()
    std::atomic<int>              m_percent{-1};
    mutable std::mutex            m_status_mutex;
    std::string                   m_status;
    // A long work that is not a slicing: how far it is, and it can be stopped.
    struct Work
    {
        Engine &engine;
        Humble  behind;
        explicit Work(Engine &engine);
        ~Work();
        void percent(double done);
        // Throws when nobody wants it any more.
        void at(double part);
    };
    Keeper                        m_keeper;

    struct Painter;
    struct PainterDeleter { void operator()(Painter *painter) const; };
    std::unique_ptr<Painter, PainterDeleter> m_painter;
    std::mutex                    m_painter_mutex; // the pointer, shared with the UI thread
};
} // namespace sc
