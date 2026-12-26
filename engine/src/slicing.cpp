// From the plate to G-code, following what the desktop's BackgroundSlicingProcess does.
#include "util.hpp"

#include <cstring>
#include <numeric>
#include <sstream>

#include <boost/algorithm/string.hpp>
#include <boost/filesystem.hpp>

#include "libslic3r/GCode/Thumbnails.hpp"

namespace fs = boost::filesystem;

namespace Slic3r {
void forget_support_spacing(); // added to a copy of FillBase.cpp by support-arches.patch
}

namespace sc {
void compute(Print &print)
{
    forget_support_spacing();
    print.process();
}

namespace {
// Texts of Plater::get_slice_warning_string().
constexpr int ANY_NOZZLE_HRC = 3; // what the profiles ask for when the filament wears nothing

std::string warning_text(const GCodeProcessorResult::SliceWarning &warning)
{
    if (warning.msg == BED_TEMP_TOO_HIGH_THAN_FILAMENT)
        return tr("The current hot bed temperature is relatively high. The nozzle may be clogged when printing this filament in a closed enclosure. Please open the front door and/or remove the upper glass.");
    if (warning.msg == NOZZLE_HRC_CHECKER)
        return tr("The nozzle hardness required by the filament is higher than the default nozzle hardness of the printer. Please replace the hardened nozzle or filament, otherwise, the nozzle will be attrited or damaged.");
    if (warning.msg == NOT_SUPPORT_TRADITIONAL_TIMELAPSE)
        return tr("Enabling traditional timelapse photography may cause surface imperfections. It is recommended to change to smooth mode.");
    if (warning.msg == NOT_GENERATE_TIMELAPSE) return std::string();
    if (warning.msg == SMOOTH_TIMELAPSE_WITHOUT_PRIME_TOWER)
        return tr("Smooth mode for timelapse is enabled, but the prime tower is off, which may cause print defects. Please enable the prime tower, re-slice and print again.");
    return warning.msg;
}

// 0 for an advice, 2 for what spoils the print, -1 for nothing. The desktop only tells some of them, when it sends to a Bambu Lab printer.
int level_of(const GCodeProcessorResult::SliceWarning &warning, const GCodeProcessorResult &gcode, bool closed)
{
    if (warning.msg == BED_TEMP_TOO_HIGH_THAN_FILAMENT) return closed ? 0 : -1; // of any PLA: it only matters behind a door
    if (warning.msg == NOZZLE_HRC_CHECKER) {
        // Any nozzle does for most filaments, which ask for a bit more than brass has.
        const bool hard = std::any_of(warning.params.begin(), warning.params.end(), [&](const std::string &slot) {
            const size_t index = size_t(std::atoi(slot.c_str()));
            return index < gcode.required_nozzle_HRC.size() && gcode.required_nozzle_HRC[index] > ANY_NOZZLE_HRC;
        });
        return hard ? 2 : -1;
    }
    return warning.error_code == "1000C003" ? -1 : warning.level; // said twice, for older printers
}

std::string message_of(const StringObjectException &e)
{
    std::string text = e.string;
    if (const auto *object = dynamic_cast<const ModelObject *>(e.object)) {
        if (text.find(object->name) == std::string::npos) text = object->name + ": " + text;
    }
    return text;
}

/// One line for each different problem, with the object it is about.
std::string message_of(const SlicingErrors &problems, const Print &print)
{
    std::vector<std::string> lines;
    for (const SlicingError &problem : problems.errors_) {
        std::string line = problem.what();
        for (const PrintObject *object : print.objects())
            if (object->id().id == problem.objectId() && line.find(object->model_object()->name) == std::string::npos)
                line = object->model_object()->name + ": " + line;
        if (std::find(lines.begin(), lines.end(), line) == lines.end()) lines.push_back(line);
    }
    return boost::algorithm::join(lines, "\n");
}
// In the name of a G-code, for the plate it comes from: it can be named after it was sliced.
constexpr const char *PLATE_MARK = "@plate@";

constexpr size_t COURSE_STEPS = 100; // enough to say when a spool ends

// The grams of each filament that are used once each step is over: step i is over when ceil((i + 1) * layers / steps) layers are.
// The answer is the time that each step ends, in seconds.
json tell_course(json &filaments, const GCodeProcessorResult &gcode)
{
    auto   prints = [](const GCodeProcessorResult::MoveVertex &move) { return move.type == EMoveType::Extrude && move.delta_extruder > 0.f; };
    size_t layers = 0;
    for (const auto &move : gcode.moves)
        if (prints(move)) layers = std::max<size_t>(layers, move.layer_id + 1);
    const size_t                          steps = std::min(layers, COURSE_STEPS);
    std::vector<double>                   times(steps, 0.);
    std::map<size_t, std::vector<double>> used;
    for (const auto &move : gcode.moves) {
        if (steps == 0) break;
        const size_t step = std::min<size_t>(move.layer_id, layers - 1) * steps / layers;
        times[step] += move.time[0];
        if (!prints(move)) continue;
        std::vector<double> &course = used[move.extruder_id];
        course.resize(steps, 0.);
        course[step] += move.delta_extruder;
    }
    std::partial_sum(times.begin(), times.end(), times.begin());
    for (json &filament : filaments) {
        std::vector<double> &course = used[filament["slot"].get<size_t>()];
        if (course.empty()) course.assign(steps, 1.); // only purged
        std::partial_sum(course.begin(), course.end(), course.begin());
        json grams = json::array(); // what no move tells, such as the purge of the printer, is shared among all
        for (double length : course) grams.push_back(std::round(length / course.back() * filament["grams"].get<double>() * 10.) / 10.);
        filament["course"] = grams;
    }
    json ends = json::array();
    for (double time : times) ends.push_back(std::round(time));
    return ends;
}

// Which profile a value comes from does not change what is printed.
bool only_a_name(const std::string &key) { return key == "inherits_group" || key == "different_settings_to_system" || key == "wipe_tower_x" || key == "wipe_tower_y" || boost::ends_with(key, "_settings_id"); }
} // namespace

SliceResult::~SliceResult()
{
    boost::system::error_code ignored;
    if (!gcode_path.empty())
        for (const char *beside : {"", ".png", ".json"}) fs::remove(gcode_path + beside, ignored);
}

json Engine::summarize(const SliceResult &result, const ConfigBase &config, json warnings)
{
    const auto *structure = config.option<ConfigOptionEnum<PrinterStructure>>("printer_structure");
    const bool  closed    = structure != nullptr && structure->value == psCoreXY;
    const GCodeProcessorResult     &gcode = result.gcode;
    const PrintEstimatedStatistics &stats = gcode.print_statistics;
    json   filaments = json::array();
    double grams = 0, meters = 0, cost = 0;
    auto   volume_of = [](const std::map<size_t, double> &volumes, size_t slot) {
        const auto found = volumes.find(slot);
        return found == volumes.end() ? 0. : found->second;
    };
    for (const auto &[slot, volume] : stats.total_volumes_per_extruder) {
        const double density  = slot < gcode.filament_densities.size() ? gcode.filament_densities[slot] : 1.24;
        const double diameter = slot < gcode.filament_diameters.size() ? gcode.filament_diameters[slot] : 1.75;
        const double price    = slot < gcode.filament_costs.size() ? gcode.filament_costs[slot] : 0.;
        const double weight   = volume * density * 0.001;
        const double length   = volume / (PI * diameter * diameter / 4.) * 0.001;
        auto         g        = [&](const std::map<size_t, double> &volumes) { return volume_of(volumes, slot) * density * 0.001; };
        filaments.push_back({{"slot", slot}, {"grams", weight}, {"meters", length}, {"cost", weight * price * 0.001},
                             {"model", g(stats.model_volumes_per_extruder)}, {"support", g(stats.support_volumes_per_extruder)},
                             {"tower", g(stats.wipe_tower_volumes_per_extruder)}, {"flushed", g(stats.flush_per_filament)}});
        grams += weight;
        meters += length;
        cost += weight * price * 0.001;
    }
    const json course = tell_course(filaments, gcode);
    for (const auto &warning : gcode.warnings) {
        const std::string text = warning_text(warning);
        if (const int level = level_of(warning, gcode, closed); level >= 0 && !text.empty()) warnings.push_back({{"level", level}, {"text", text}});
    }
    if (gcode.toolpath_outside) warnings.push_back({{"level", 2}, {"text", tr("A G-code path goes beyond the plate boundaries.")}});
    if (gcode.conflict_result.has_value()) {
        const auto       &conflict = *gcode.conflict_result;
        const auto        name     = [](const std::string &object) { return object == "WipeTower" ? tr("Prime tower") : object; };
        char              text[512];
        const std::string format = tr("Conflicts of G-code paths have been found at layer %d, z = %.2lf mm. Please separate the conflicted objects farther (%s <-> %s).");
        std::snprintf(text, sizeof(text), format.c_str(), conflict.layer, conflict._height, name(conflict._objName1).c_str(), name(conflict._objName2).c_str());
        warnings.push_back({{"level", 2}, {"text", text}});
    }

    return {{"time", stats.modes[0].time},
            {"prepareTime", stats.modes[0].prepare_time},
            {"filaments", filaments},
            {"course", course},
            {"grams", grams},
            {"meters", meters},
            {"cost", cost},
            {"filamentChanges", stats.total_filament_changes},
            {"warnings", warnings},
            {"path", result.gcode_path},
            {"bytes", fs::file_size(result.gcode_path)}};
}

Engine::Run::Run(Engine &engine, Print &print) : engine(engine), print(print)
{
    {
        std::lock_guard<std::mutex> status(engine.m_status_mutex);
        engine.m_running = &print;
        engine.m_percent = 0;
        engine.m_status.clear();
        engine.m_slicing = true;
    }
    print.set_plate_origin(Vec3d::Zero()); // the desktop sets it for each of its plates
    print.set_plate_index(int(engine.m_plate));
    print.set_plate_name(engine.shown().name);
    print.restart();
    print.set_status_callback([this](const PrintBase::SlicingStatus &status) {
        if ((status.flags & (PrintBase::SlicingStatus::UPDATE_PRINT_STEP_WARNINGS | PrintBase::SlicingStatus::UPDATE_PRINT_OBJECT_STEP_WARNINGS)) != 0) {
            if (status.text.empty()) return;
            std::lock_guard<std::mutex> guard(mutex);
            warnings.emplace(status.warning_level == PrintStateBase::WarningLevel::CRITICAL ? 1 : 0, status.text,
                             status.message_type == PrintStateBase::SlicingNeedSupportOn ? "supports" : "");
            return;
        }
        std::lock_guard<std::mutex> guard(this->engine.m_status_mutex);
        if (status.percent >= 0) this->engine.m_percent = std::max(int(this->engine.m_percent), std::min(status.percent, 99));
        if (!status.text.empty()) this->engine.m_status = tr(status.text);
    });
}

Engine::Run::~Run()
{
    print.set_status_silent();
    std::lock_guard<std::mutex> status(engine.m_status_mutex);
    engine.m_running = nullptr;
    engine.m_slicing = false;
    engine.m_percent = -1;
}

void Engine::Run::apply(const Model &plate, const DynamicPrintConfig &config)
{
    Model model = plate;
    complete_ranges(model, config);
    engine.draw_pattern(model, config);
    // Print::apply() decides on the prime tower from the filaments it found the time before. The desktop applies again at
    // each change of the plate, so it always ends up right.
    for (int i = 0; i < 3 && print.apply(model, config) != PrintBase::APPLY_STATUS_UNCHANGED; ++i) {}
    if (print.empty()) throw UserError("none-printed");
    StringObjectException       caution;
    const StringObjectException problem = print.validate(&caution);
    if (problem.type == STRING_EXCEPT_FILAMENTS_DIFFERENT_TEMP && print.need_check_multi_filaments_compatibility()) {
        // The desktop names one of its preferences here. The app asks instead, unless the profiles themselves are wrong.
        print.set_check_multi_filaments_compatibility(false);
        if (print.validate(&caution).type != STRING_EXCEPT_FILAMENTS_DIFFERENT_TEMP) throw UserError("mixed-temperatures");
    }
    if (!problem.string.empty()) throw UserError(message_of(problem));
    if (!caution.string.empty()) {
        std::lock_guard<std::mutex> guard(mutex);
        warnings.emplace(1, message_of(caution), "");
    }
}

void Engine::Run::work(std::unique_lock<std::recursive_mutex> &lock, const std::function<void()> &job)
{
    struct Unlocked
    {
        std::unique_lock<std::recursive_mutex> &lock;
        explicit Unlocked(std::unique_lock<std::recursive_mutex> &held) : lock(held) { lock.unlock(); }
        ~Unlocked() { lock.lock(); }
    } unlocked(lock);
    const Humble behind;
    try {
        job();
    } catch (const CanceledException &) {
        throw;
    } catch (const UserError &) {
        throw;
    } catch (const SlicingErrors &e) {
        throw UserError(message_of(e, print));
    } catch (const std::exception &e) {
        if (std::strstr(e.what(), "Is the disk full?") != nullptr) throw UserError("disk-full");
        throw UserError(tr(e.what()));
    }
}

bool Engine::Run::asks_for_supports()
{
    std::lock_guard<std::mutex> guard(mutex);
    return std::any_of(warnings.begin(), warnings.end(), [](const auto &warning) { return std::get<2>(warning) == "supports"; });
}

void Engine::Run::forget_warnings()
{
    std::lock_guard<std::mutex> guard(mutex);
    warnings.clear();
}

json Engine::Run::notes()
{
    std::lock_guard<std::mutex> guard(mutex);
    json                        list = json::array();
    for (const auto &[level, text, remedy] : warnings) list.push_back({{"level", level}, {"text", text}, {"remedy", remedy}});
    return list;
}

// ---- What was sliced ---------------------------------------------------------------------------

std::string Engine::settings_text() const
{
    const DynamicPrintConfig config = m_presets->full_config(false);
    std::string              text;
    for (const std::string &key : config.keys())
        if (!only_a_name(key)) text += key + '=' + config.opt_serialize(key) + '\n';
    return text;
}

size_t Engine::settings_stamp(size_t index, const std::string &common) const
{
    const Plate       &plate = m_plates[index];
    std::ostringstream own;
    for (const std::string &key : plate.config.keys()) own << key << '=' << plate.config.opt_serialize(key) << '\n';
    own << plate.tower.x() << ' ' << plate.tower.y() << '\n';
    if (common.find("plate_name") != std::string::npos || common.find("plate_number") != std::string::npos) own << index << ' ' << plate.name; // for the G-code of the user
    return std::hash<std::string>()(common + own.str());
}

std::shared_ptr<SliceResult> Engine::result_of(size_t plate) const
{
    if (m_plates[plate].file) return m_plates[plate].file;
    const auto found = m_results.find(m_plates[plate].id);
    return found == m_results.end() ? nullptr : found->second;
}

std::shared_ptr<SliceResult> Engine::result_shown() const
{
    if (auto result = result_of(m_plate)) return result;
    throw UserError(tr("Please slice the plate first."));
}

// As the desktop names what it sends: the plate comes after the project, when there are several or when it has a name.
json Engine::result_state(size_t index) const
{
    const auto result = result_of(index);
    if (!result) return nullptr;
    if (m_plates[index].file) { // it keeps its name, but the printer may have changed since
        json state = result->summary;
        if (!m_volume.all_paths_inside(GCodeProcessorResult(), result->box))
            state["warnings"].push_back({{"level", 2}, {"text", tr("A G-code path goes beyond the plate boundaries.")}});
        return state;
    }
    std::string mark = m_plates[index].name;
    for (char &c : mark)
        if (std::strchr("<>:/\\|?*\"", c) != nullptr) c = '_';
    if (!mark.empty()) mark = "_" + mark;
    else if (m_plates.size() > 1) mark = "_plate_" + std::to_string(index + 1);
    json state    = result->summary;
    state["name"] = boost::replace_all_copy(state["name"].get<std::string>(), PLATE_MARK, mark);
    return state;
}

void Engine::forget_results()
{
    auto forget = [this](auto &all) {
        for (auto it = all.begin(); it != all.end();)
            it = std::none_of(m_plates.begin(), m_plates.end(), [&](const Plate &plate) { return plate.id == it->first; }) ? all.erase(it) : std::next(it);
    };
    forget(m_results);
    forget(m_pictures);
}

void Engine::keep_layers(const std::shared_ptr<SliceResult> &result)
{
    view.load_preview(result->gcode, result->colors);
    if (const auto before = m_layers.lock(); before && before != result) std::vector<size_t>().swap(before->gcode.lines_ends);
    m_layers = result;
}

void Engine::show_layers()
{
    const std::shared_ptr<SliceResult> result = result_shown();
    if (m_layers.lock() == result) return;
    m_layers.reset(); // room for them
    view.clear_preview();
    read_gcode(result->gcode_path, result->gcode);
    keep_layers(result);
}

json Engine::slice()
{
    if (m_slicing) throw UserError(tr("Slicing"));
    if (shown().file) return result_state(m_plate);
    end_paint(true);

    update_volume_states();
    place_tower_inside();
    const ModelObject *first = nullptr;
    bool               any   = false;
    for (const ModelObject *object : m_model.objects) {
        for (const ModelInstance *instance : object->instances) {
            any |= instance->is_printable();
            if (instance->printable && instance->print_volume_state == ModelInstancePVS_Partly_Outside)
                throw UserError(object->name + ": " + tr("An object is laid over the boundary of plate or exceeds the height limit.\nPlease solve the problem by moving it totally on or off the plate, and confirming that the height is within the build volume."));
        }
        if (first == nullptr && !object->instances.empty() && object->instances.front()->is_printable()) first = object;
    }
    if (!any) throw UserError("none-printed");

    const size_t revision = shown().revision, settings = settings_stamp(m_plate, settings_text());
    const auto   known    = result_of(m_plate);
    if (known && known->revision == revision && known->settings == settings) return result_state(m_plate);

    const DynamicPrintConfig       config = full_config();
    const std::vector<std::string> colors = m_presets->project_config.option<ConfigOptionStrings>("filament_colour")->values;
    if (!m_print) m_print = std::make_unique<Print>();
    Run run(*this, *m_print);
    Model::setExtruderParams(config, int(m_presets->filament_presets.size()));
    Model::setPrintSpeedTable(config, m_print->config());
    m_print->is_BBL_printer() = m_presets->is_bbl_vendor();
    m_print->set_check_multi_filaments_compatibility(!m_mixed);
    m_print->set_calib_params(calibration_params(config));
    run.apply(m_model, config);
    const std::string name      = (first == nullptr ? m_model.objects.front() : first)->name + PLATE_MARK;
    auto              file_name = [&] { return fs::path(m_print->print_statistics().finalize_output_path(m_print->output_filename(name))).filename().string(); };
    if (m_print->finished()) {
        // What changed does not matter to the G-code: the one of the last time is still right.
        if (known && known == m_printed.lock() && known->colors == colors) {
            known->revision        = revision;
            known->settings        = settings;
            known->summary["name"] = file_name();
            return result_state(m_plate);
        }
        m_print->clear(); // it would not write the G-code again
        run.apply(m_model, config);
    }

    const View::Shot shot = plate_shot();
    view.clear_preview();
    m_layers.reset();
    m_results.erase(shown().id);
    auto result        = std::make_shared<SliceResult>();
    result->gcode_path = m_temp + "/sliced-" + std::to_string(++m_slices) + ".gcode";
    result->colors     = colors;
    result->revision   = revision;
    result->settings   = settings;

    // The model is only read again once this is done.
    std::string file;
    run.work(*m_call_lock, [&] {
        compute(*m_print);
        m_print->export_gcode(result->gcode_path, &result->gcode, [&](const ThumbnailsParams &params) {
            ThumbnailsList list;
            for (const Vec2d &size : params.sizes) {
                ThumbnailData thumbnail = view.thumbnail(int(size.x()), int(size.y()), &shot);
                if (thumbnail.is_valid()) list.push_back(std::move(thumbnail));
            }
            return list;
        });
        file = file_name();
    });

    result->summary         = summarize(*result, config, run.notes());
    result->summary["name"] = file;
    try {
        keep_layers(result);
        result->summary["layers"] = view.preview_info().layer_z.size();
    } catch (const std::exception &) {
        result->summary["layers"] = 0;
    }
    m_results[shown().id] = result;
    m_printed             = result;
    // What was computed makes the next slicing shorter, but it is large.
    if (memory_now().tight()) m_print->clear();
    return_memory();
    return result_state(m_plate);
}

void Engine::register_slicing()
{
    // Of the plate shown. Answers at once when nothing changed since the last time.
    // mixed: filaments made for other temperatures may be printed together, until told otherwise.
    m_methods["slice"]      = [this](const json &a) {
        m_mixed = a.value("mixed", m_mixed);
        return slice();
    };
    m_methods["result"]     = [this](const json &a) { return result_state(plate_of(a)); };
    m_methods["gcode.save"] = [this](const json &a) {
        fs::copy_file(result_shown()->gcode_path, a.at("path").get<std::string>(), fs::copy_option::overwrite_if_exists);
        return json(true);
    };
}
} // namespace sc
