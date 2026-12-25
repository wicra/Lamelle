// From the plate to G-code, following what the desktop's BackgroundSlicingProcess does.
#include "util.hpp"

#include <boost/algorithm/string/join.hpp>
#include <boost/filesystem.hpp>

#include "libslic3r/GCode/Thumbnails.hpp"

namespace fs = boost::filesystem;

namespace sc {
namespace {
// Texts of Plater::get_slice_warning_string().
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
} // namespace

json Engine::summarize(const Print &print, SliceResult &result, json warnings)
{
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
    for (const auto &warning : gcode.warnings) {
        const std::string text = warning_text(warning);
        if (!text.empty()) warnings.push_back({{"level", warning.level}, {"text", text}});
    }
    if (gcode.toolpath_outside) warnings.push_back({{"level", 2}, {"text", tr("A G-code path goes beyond the plate boundaries.")}});
    if (gcode.conflict_result.has_value()) {
        const auto       &conflict = *gcode.conflict_result;
        char              text[512];
        const std::string format = tr("Conflicts of G-code paths have been found at layer %d, z = %.2lf mm. Please separate the conflicted objects farther (%s <-> %s).");
        std::snprintf(text, sizeof(text), format.c_str(), conflict.layer, conflict._height, conflict._objName1.c_str(), conflict._objName2.c_str());
        warnings.push_back({{"level", 2}, {"text", text}});
    }

    size_t left_out = 0;
    for (const ModelObject *object : m_model.objects)
        for (const ModelInstance *instance : object->instances) left_out += instance->printable && !instance->is_printable();

    return {{"time", stats.modes[0].time},
            {"prepareTime", stats.modes[0].prepare_time},
            {"filaments", filaments},
            {"grams", grams},
            {"meters", meters},
            {"cost", cost},
            {"filamentChanges", stats.total_filament_changes},
            {"warnings", warnings},
            {"leftOut", left_out},
            {"path", result.gcode_path},
            {"bytes", fs::file_size(result.gcode_path)}};
}

json Engine::slice()
{
    std::unique_lock<std::recursive_mutex> &lock = *m_call_lock;
    if (m_slicing) throw UserError(tr("Slicing"));
    end_paint(true);

    update_volume_states();
    bool any = false;
    for (const ModelObject *object : m_model.objects)
        for (const ModelInstance *instance : object->instances) {
            any |= instance->is_printable();
            if (instance->printable && instance->print_volume_state == ModelInstancePVS_Partly_Outside)
                throw UserError(object->name + ": " + tr("An object is laid over the boundary of plate or exceeds the height limit.\nPlease solve the problem by moving it totally on or off the plate, and confirming that the height is within the build volume."));
        }
    if (!any) throw UserError(tr("No object can be printed. It may be too small"));

    const DynamicPrintConfig config = full_config();
    {
        std::lock_guard<std::mutex> status(m_status_mutex);
        if (!m_print) m_print = std::make_unique<Print>();
        m_percent = 0;
        m_status.clear();
        m_slicing = true;
    }
    m_print->restart();
    struct Finish // whatever happens
    {
        Engine &engine;
        ~Finish()
        {
            std::lock_guard<std::mutex> status(engine.m_status_mutex);
            engine.m_slicing = false;
            engine.m_percent = -1;
        }
    } finish{*this};

    // Warnings may come from several threads.
    std::mutex                                           warnings_mutex;
    std::set<std::tuple<int, std::string, std::string>>  warnings; // level, text, what the app can do about it
    m_print->set_status_callback([&](const PrintBase::SlicingStatus &status) {
        if ((status.flags & (PrintBase::SlicingStatus::UPDATE_PRINT_STEP_WARNINGS | PrintBase::SlicingStatus::UPDATE_PRINT_OBJECT_STEP_WARNINGS)) != 0) {
            if (status.text.empty()) return;
            std::lock_guard<std::mutex> guard(warnings_mutex);
            warnings.emplace(status.warning_level == PrintStateBase::WarningLevel::CRITICAL ? 1 : 0, status.text,
                             status.message_type == PrintStateBase::SlicingNeedSupportOn ? "supports" : "");
            return;
        }
        std::lock_guard<std::mutex> guard(m_status_mutex);
        if (status.percent >= 0) m_percent = std::max(int(m_percent), std::min(status.percent, 99));
        if (!status.text.empty()) m_status = tr(status.text);
    });

    Model::setExtruderParams(config, int(m_presets->filament_presets.size()));
    Model::setPrintSpeedTable(config, m_print->config());
    m_print->is_BBL_printer() = m_presets->is_bbl_vendor();
    m_print->set_check_multi_filaments_compatibility(true);
    m_print->set_calib_params(calibration_params(config));
    // Print::apply() decides on the prime tower from the filaments it found the time before. The desktop applies again at
    // each change of the plate, so it always ends up right.
    for (int i = 0; i < 3 && m_print->apply(m_model, config) != PrintBase::APPLY_STATUS_UNCHANGED; ++i) {}
    if (m_print->empty()) throw UserError(tr("No object can be printed. It may be too small"));
    StringObjectException       caution;
    const StringObjectException problem = m_print->validate(&caution);
    if (!problem.string.empty()) throw UserError(message_of(problem));
    if (!caution.string.empty()) warnings.emplace(1, message_of(caution), "");
    // Nothing changed since the last time: Print would not write the G-code again, and the one we have is still right.
    if (m_print->finished()) {
        if (m_result) return m_result->summary;
        m_print->clear();
        for (int i = 0; i < 3 && m_print->apply(m_model, config) != PrintBase::APPLY_STATUS_UNCHANGED; ++i) {}
    }

    const View::Shot shot = view.capture();
    std::string      name = m_model.objects.front()->name;
    for (const ModelObject *object : m_model.objects)
        if (!object->instances.empty() && object->instances.front()->is_printable()) {
            name = object->name;
            break;
        }

    view.clear_preview();
    m_result.reset();
    auto result        = std::make_shared<SliceResult>();
    result->gcode_path = m_temp + "/plate.gcode";
    result->colors     = m_presets->project_config.option<ConfigOptionStrings>("filament_colour")->values;

    // The app stays usable: the model is only read again once this is done.
    std::string file_name;
    lock.unlock();
    try {
        m_print->process();
        m_print->export_gcode(result->gcode_path, &result->gcode, [&](const ThumbnailsParams &params) {
            ThumbnailsList list;
            for (const Vec2d &size : params.sizes) {
                ThumbnailData thumbnail = view.thumbnail(int(size.x()), int(size.y()), &shot);
                if (thumbnail.is_valid()) list.push_back(std::move(thumbnail));
            }
            return list;
        });
        file_name = fs::path(m_print->print_statistics().finalize_output_path(m_print->output_filename(name))).filename().string();
    } catch (const CanceledException &) {
        lock.lock();
        throw;
    } catch (const SlicingErrors &e) {
        lock.lock();
        throw UserError(message_of(e, *m_print));
    } catch (const std::exception &e) {
        lock.lock();
        throw UserError(tr(e.what()));
    } catch (...) {
        lock.lock();
        throw;
    }
    lock.lock();

    json notes = json::array();
    for (const auto &[level, text, remedy] : warnings) notes.push_back({{"level", level}, {"text", text}, {"remedy", remedy}});
    result->summary             = summarize(*m_print, *result, std::move(notes));
    result->summary["name"]     = file_name;
    try {
        view.load_preview(std::shared_ptr<const GCodeProcessorResult>(result, &result->gcode), result->colors);
        const auto info           = view.preview_info();
        result->summary["layers"] = info.layer_z.size();
    } catch (const std::exception &) {
        result->summary["layers"] = 0;
    }
    // The viewer has its own copy of the moves, by far the largest part.
    std::vector<GCodeProcessorResult::MoveVertex>().swap(result->gcode.moves);
    m_result = result;
    return result->summary;
}

void Engine::register_slicing()
{
    m_methods["slice"] = [this](const json &) { return slice(); };
    // Summary of the last slicing, null when the plate changed since.
    m_methods["result"] = [this](const json &) { return m_result ? m_result->summary : json(nullptr); };
    m_methods["gcode.save"] = [this](const json &a) {
        if (!m_result) throw UserError(tr("Please slice the plate first."));
        fs::copy_file(m_result->gcode_path, a.at("path").get<std::string>(), fs::copy_option::overwrite_if_exists);
        return json(true);
    };
}
} // namespace sc
