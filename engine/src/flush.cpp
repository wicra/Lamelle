// What the printer purges between two filaments: computed from their colours as the desktop does, or set by the user.
#include "util.hpp"

#include "libslic3r/Color.hpp"
#include "libslic3r/FlushVolCalc.hpp"

namespace sc {
namespace {
// From Plater.cpp: what the nozzle keeps at least, less what is pulled back before cutting.
std::vector<int> get_min_flush_volumes(const DynamicPrintConfig &full_config, size_t nozzle_id)
{
    std::vector<int>extra_flush_volumes;

    const ConfigOptionFloatsNullable* nozzle_volume_opt = full_config.option<ConfigOptionFloatsNullable>("nozzle_volume");
    int nozzle_volume_val = nozzle_volume_opt ? (int)nozzle_volume_opt->get_at(nozzle_id) : 0;

    const ConfigOptionInt* enable_long_retraction_when_cut_opt = full_config.option<ConfigOptionInt>("enable_long_retraction_when_cut");
    int machine_enabled_level = 0;
    if (enable_long_retraction_when_cut_opt) {
        machine_enabled_level = enable_long_retraction_when_cut_opt->value;
    }
    const ConfigOptionBools* long_retractions_when_cut_opt = full_config.option<ConfigOptionBools>("long_retractions_when_cut");
    bool machine_activated = false;
    if (long_retractions_when_cut_opt) {
        machine_activated = long_retractions_when_cut_opt->values[nozzle_id] == 1;
    }

    size_t filament_size = full_config.option<ConfigOptionFloats>("filament_diameter")->values.size();
    std::vector<double> filament_retraction_distance_when_cut(filament_size, 18.0f), printer_retraction_distance_when_cut(filament_size, 18.0f);
    std::vector<unsigned char> filament_long_retractions_when_cut(filament_size, 0);
    const ConfigOptionFloats* filament_retraction_distances_when_cut_opt = full_config.option<ConfigOptionFloats>("filament_retraction_distances_when_cut");
    if (filament_retraction_distances_when_cut_opt) {
        filament_retraction_distance_when_cut = filament_retraction_distances_when_cut_opt->values;
    }

    const ConfigOptionFloats* printer_retraction_distance_when_cut_opt = full_config.option<ConfigOptionFloats>("retraction_distances_when_cut");
    if (printer_retraction_distance_when_cut_opt) {
        printer_retraction_distance_when_cut = printer_retraction_distance_when_cut_opt->values;
    }

    const ConfigOptionBools* filament_long_retractions_when_cut_opt = full_config.option<ConfigOptionBools>("filament_long_retractions_when_cut");
    if (filament_long_retractions_when_cut_opt) {
        filament_long_retractions_when_cut = filament_long_retractions_when_cut_opt->values;
    }

    for (size_t idx = 0; idx < filament_size; ++idx) {
        int extra_flush_volume = nozzle_volume_val;
        int retract_length = machine_enabled_level && machine_activated ? printer_retraction_distance_when_cut[nozzle_id] : 0;

        unsigned char filament_activated = filament_long_retractions_when_cut[idx];
        double filament_retract_length = filament_retraction_distance_when_cut[idx];

        if (filament_activated == 0)
            retract_length = 0;
        else if (filament_activated == 1 && machine_enabled_level == LongRectrationLevel::EnableFilament) {
            if (!std::isnan(filament_retract_length))
                retract_length = (int)filament_retraction_distance_when_cut[idx];
            else
                retract_length = printer_retraction_distance_when_cut[nozzle_id];
        }

        extra_flush_volume -= PI * 1.75 * 1.75 / 4 * retract_length;
        extra_flush_volumes.emplace_back(extra_flush_volume);
    }
    return extra_flush_volumes;
}

constexpr double MAX_MULTIPLIER = 3.; // WipeTowerDialog.cpp

std::vector<double> &volumes_of(DynamicPrintConfig &project) { return project.option<ConfigOptionFloats>("flush_volumes_matrix")->values; }
std::vector<double> &multipliers_of(DynamicPrintConfig &project) { return project.option<ConfigOptionFloats>("flush_multiplier")->values; }
} // namespace

// One matrix after the other for each nozzle, its lines are what was in it. Same computation as Sidebar::auto_calc_flushing_volumes().
std::vector<double> Engine::automatic_flush() const
{
    const DynamicPrintConfig config     = m_presets->full_config();
    const size_t             nozzles    = size_t(m_presets->get_printer_extruder_count());
    const auto              &colors     = m_presets->project_config.option<ConfigOptionStrings>("filament_colour")->values;
    const size_t             count      = colors.size();
    const auto              *dataset    = config.option<ConfigOptionIntsNullable>("nozzle_flush_dataset");
    const auto              *support    = config.option<ConfigOptionBools>("filament_is_support");
    const std::string        printer_id = config.opt_string("printer_settings_id");
    std::vector<double>      all(count * count * nozzles, 0.);
    if (count < 2) return all;

    std::vector<ColorRGB> rgb(count);
    for (size_t i = 0; i < count; ++i) decode_color(colors[i], rgb[i]);
    auto is_support = [&](size_t i) { return support != nullptr && support->get_at(i); };
    for (size_t nozzle = 0; nozzle < nozzles; ++nozzle) {
        const std::vector<int> minimum = get_min_flush_volumes(config, nozzle);
        for (size_t from = 0; from < count; ++from)
            for (size_t to = 0; to < count; ++to) {
                if (from == to) continue;
                int volume = g_flush_volume_to_support;
                if (!is_support(to)) {
                    FlushVolCalculator calculator(minimum[from], g_max_flush_volume, dataset == nullptr ? 0 : dataset->get_at(nozzle));
                    volume = calculator.calc_flush_vol(255, rgb[from].r_uchar(), rgb[from].g_uchar(), rgb[from].b_uchar(), 255,
                                                       rgb[to].r_uchar(), rgb[to].g_uchar(), rgb[to].b_uchar(), printer_id);
                    if (is_support(from)) volume = std::max(volume, g_min_flush_volume_from_support);
                }
                all[(nozzle * count + from) * count + to] = volume;
            }
    }
    return all;
}

// Makes a change of printer or filaments. The volumes follow it, except those set by hand between filaments that stay.
void Engine::keep_flush(const std::function<void()> &change)
{
    using Slots = std::vector<std::pair<std::string, std::string>>; // profile, colour
    auto slots  = [this] {
        Slots       list;
        const auto &colors = m_presets->project_config.option<ConfigOptionStrings>("filament_colour")->values;
        for (size_t i = 0; i < m_presets->filament_presets.size(); ++i) list.emplace_back(m_presets->filament_presets[i], i < colors.size() ? colors[i] : "");
        return list;
    };
    const Slots               before    = m_printer_chosen ? slots() : Slots();
    const std::vector<double> volumes   = volumes_of(m_presets->project_config);
    const std::vector<double> automatic = before.size() < 2 ? std::vector<double>() : automatic_flush();
    change();
    const Slots         after = slots();
    std::vector<double> next  = automatic_flush();
    const size_t        was = before.size(), now = after.size();
    if (was > 1 && now > 1 && volumes.size() == automatic.size()) {
        size_t gone = was; // when one was taken away, the next ones move
        for (size_t i = 0; i < was && was == now + 1 && gone == was; ++i) {
            Slots rest = before;
            rest.erase(rest.begin() + long(i));
            if (rest == after) gone = i;
        }
        auto old = [&](size_t i) { return i < gone ? i : i + 1; };
        for (size_t nozzle = 0; nozzle < std::min(volumes.size() / (was * was), next.size() / (now * now)); ++nozzle)
            for (size_t from = 0; from < now; ++from)
                for (size_t to = 0; to < now; ++to) {
                    if (old(from) >= was || old(to) >= was || before[old(from)] != after[from] || before[old(to)] != after[to]) continue;
                    const size_t at = (nozzle * was + old(from)) * was + old(to);
                    if (std::abs(volumes[at] - automatic[at]) > 0.5) next[(nozzle * now + from) * now + to] = volumes[at];
                }
    }
    volumes_of(m_presets->project_config) = std::move(next);
}

// {nozzles: [{volumes: [[mm3]], automatic: [[mm3]], multiplier}], densities: [g/cm3]}
json Engine::flush_state() const
{
    const size_t count     = m_presets->filament_presets.size();
    const auto  &volumes   = volumes_of(m_presets->project_config), &multipliers = multipliers_of(m_presets->project_config);
    const auto   automatic = automatic_flush();
    json         nozzles   = json::array(), densities = json::array();
    for (size_t nozzle = 0; nozzle < volumes.size() / (count * count); ++nozzle) {
        auto table = [&](const std::vector<double> &all) {
            json lines = json::array();
            for (size_t from = 0; from < count; ++from) {
                const auto line = all.begin() + long((nozzle * count + from) * count);
                lines.push_back(std::vector<double>(line, line + long(count)));
            }
            return lines;
        };
        nozzles.push_back({{"volumes", table(volumes)}, {"automatic", table(automatic)}, {"multiplier", nozzle < multipliers.size() ? multipliers[nozzle] : 1.}});
    }
    for (const std::string &name : m_presets->filament_presets) densities.push_back(m_presets->filaments.find_preset(name, true)->config.opt_float("filament_density", 0u));
    return {{"nozzles", nozzles}, {"densities", densities}, {"max", g_max_flush_volume}, {"maxMultiplier", MAX_MULTIPLIER}};
}

// {automatic: true}, or {nozzle, from, to: slots from 0, volume}, or {nozzle, multiplier}
void Engine::set_flush(const json &args)
{
    auto        &volumes = volumes_of(m_presets->project_config), &multipliers = multipliers_of(m_presets->project_config);
    const size_t count = m_presets->filament_presets.size(), nozzle = args.value("nozzle", size_t(0));
    if (args.value("automatic", false)) {
        volumes = automatic_flush();
        std::fill(multipliers.begin(), multipliers.end(), 1.);
        return;
    }
    if ((nozzle + 1) * count * count > volumes.size() || nozzle >= multipliers.size()) throw UserError(tr("Invalid value"));
    // Nothing purged at all leaves the old colour in the new one: the desktop warns, here it is not offered.
    if (args.contains("multiplier")) {
        const double value = args["multiplier"];
        if (!(value >= 0.1 && value <= MAX_MULTIPLIER)) throw UserError(tr("Value is out of range."));
        multipliers[nozzle] = value;
    }
    if (args.contains("volume")) {
        const size_t from = args.at("from"), to = args.at("to");
        const double value = args["volume"];
        if (from >= count || to >= count || from == to) throw UserError(tr("Invalid value"));
        if (!(value >= 1. && value <= g_max_flush_volume)) throw UserError(tr("Value is out of range."));
        volumes[(nozzle * count + from) * count + to] = value;
    }
}

void Engine::register_flush()
{
    m_methods["flush"]     = [this](const json &) { return flush_state(); };
    m_methods["flush.set"] = [this](const json &a) {
        set_flush(a);
        return flush_state();
    };
}
} // namespace sc
