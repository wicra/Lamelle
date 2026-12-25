// Printers, print settings and filaments, on top of the desktop application's PresetBundle.
#include "engine.hpp"

#include <fstream>

#include <boost/algorithm/string.hpp>
#include <boost/filesystem.hpp>

#include "ConfigManipulation.hpp" // upstream file, see gui/gui_shim.hpp
#include "gui/gui_shim.hpp"
#undef _
#undef _L
#include "i18n.hpp"
#include "util.hpp"
#include "libslic3r/Color.hpp"
#include "libslic3r/FlushVolCalc.hpp"

namespace fs = boost::filesystem;

namespace sc {

json option_value(const ConfigOption &option)
{
    if (option.type() == coString) return static_cast<const ConfigOptionString &>(option).value;
    if (option.type() == coStrings) return static_cast<const ConfigOptionStrings &>(option).values;
    if (option.is_scalar()) return option.serialize();
    return static_cast<const ConfigOptionVectorBase &>(option).vserialize();
}

static const char *type_name(ConfigOptionType type)
{
    switch (type) {
    case coFloat: case coFloats: return "float";
    case coInt: case coInts: return "int";
    case coPercent: case coPercents: return "percent";
    case coFloatOrPercent: case coFloatsOrPercents: return "floatOrPercent";
    case coBool: case coBools: return "bool";
    case coEnum: case coEnums: return "enum";
    case coString: case coStrings: return "string";
    case coPoint: case coPoints: case coPoint3: return "point";
    default: return "other";
    }
}

// Values shared by all elements of a list, or one element of it when index >= 0.
void assign_option(DynamicPrintConfig &config, const std::string &key, const json &value, int index)
{
    ConfigOption *option = config.option(key, true);
    if (option == nullptr) throw UserError(tr("Unknown option") + ": " + key);
    std::unique_ptr<ConfigOption> updated(option->clone());
    bool                          ok = true;
    auto text = [](const json &v) { return v.is_string() ? v.get<std::string>() : v.is_boolean() ? (v.get<bool>() ? "1" : "0") : v.dump(); };

    if (updated->type() == coString)
        static_cast<ConfigOptionString &>(*updated).value = text(value);
    else if (updated->type() == coStrings) {
        auto &values = static_cast<ConfigOptionStrings &>(*updated).values;
        if (value.is_array())
            values = value.get<std::vector<std::string>>();
        else {
            const size_t at = index < 0 ? 0 : size_t(index);
            if (values.size() <= at) values.resize(at + 1);
            values[at] = text(value);
        }
    } else if (updated->is_scalar())
        ok = updated->deserialize(text(value));
    else {
        std::vector<std::string> values = static_cast<ConfigOptionVectorBase &>(*updated).vserialize();
        if (value.is_array())
            values = value.get<std::vector<std::string>>();
        else if (index < 0)
            std::fill(values.begin(), values.end(), text(value));
        else if (size_t(index) < values.size())
            values[index] = text(value);
        ok = updated->deserialize(boost::algorithm::join(values, ","));
    }
    if (!ok) throw UserError(tr("Invalid value") + ": " + text(value));

    // Same limits as the desktop fields.
    if (const ConfigOptionDef *def = config.def()->get(key)) {
        auto check = [&](double v) {
            if (v < def->min || v > def->max) throw UserError(tr("Value is out of range.") + " (" + tr(def->label) + ")");
        };
        switch (updated->type()) {
        case coFloat: case coInt: case coPercent: check(updated->type() == coInt ? double(updated->getInt()) : updated->getFloat()); break;
        case coFloats: for (double v : static_cast<ConfigOptionFloats &>(*updated).values) if (!std::isnan(v)) check(v); break;
        case coInts: for (int v : static_cast<ConfigOptionInts &>(*updated).values) if (!def->nullable) check(v); break;
        default: break;
        }
    }
    config.set_key_value(key, updated.release());
}


PresetCollection &Engine::collection(const std::string &type)
{
    if (type == "print") return m_presets->prints;
    if (type == "filament") return m_presets->filaments;
    if (type == "printer") return m_presets->printers;
    throw UserError("Unknown preset type: " + type);
}

json Engine::printer_models()
{
    json models = json::array();
    for (const auto &[vendor_id, vendor] : m_presets->vendors)
        for (const VendorProfile::PrinterModel &model : vendor.models) {
            if (model.technology != ptFFF) continue;
            json variants = json::array();
            for (const VendorProfile::PrinterVariant &variant : model.variants)
                if (const Preset *preset = m_presets->printers.find_system_preset_by_model_and_variant(model.id, variant.name))
                    variants.push_back({{"nozzle", variant.name}, {"preset", preset->name}});
            if (variants.empty()) continue;
            const fs::path cover = fs::path(m_resources) / "profiles" / vendor_id / (model.id + "_cover.png");
            models.push_back({{"id", model.id}, {"name", model.name}, {"vendor", vendor.name}, {"variants", variants},
                              {"cover", fs::exists(cover) ? cover.string() : std::string()}});
        }
    return models;
}

json Engine::preset_list(PresetCollection &presets)
{
    json list = json::array();
    for (const Preset &preset : presets) {
        if (!preset.is_visible || !preset.is_compatible || preset.is_default) continue;
        json item = {{"name", preset.name},
                     {"label", preset.alias.empty() ? preset.name : preset.alias},
                     {"user", !preset.is_system}};
        if (presets.type() == Preset::TYPE_FILAMENT) {
            item["type"]   = preset.config.opt_string("filament_type", 0u);
            item["vendor"] = preset.config.opt_string("filament_vendor", 0u);
        } else if (presets.type() == Preset::TYPE_PRINT)
            item["layerHeight"] = preset.config.opt_float("layer_height");
        list.push_back(std::move(item));
    }
    return list;
}

json Engine::presets_state()
{
    const Preset &printer = m_presets->printers.get_edited_preset();
    const Preset &print   = m_presets->prints.get_edited_preset();

    json        filaments = json::array();
    const auto &colors    = m_presets->project_config.option<ConfigOptionStrings>("filament_colour")->values;
    for (size_t i = 0; i < m_presets->filament_presets.size(); ++i) {
        const Preset *preset = m_presets->filaments.find_preset(m_presets->filament_presets[i], true);
        filaments.push_back({{"preset", preset->name},
                             {"label", preset->alias.empty() ? preset->name : preset->alias},
                             {"type", preset->config.opt_string("filament_type", 0u)},
                             {"dirty", preset->is_dirty},
                             {"color", i < colors.size() ? colors[i] : std::string("#36A8E1")}});
    }

    const BoundingBoxf3 &box  = m_volume.bounding_volume();
    json                 area = json::array();
    for (const Vec2d &p : m_volume.printable_area()) area.push_back({p.x(), p.y()});
    const std::string plate = m_presets->project_config.option("curr_bed_type")->serialize();
    json              plates = json::array();
    const ConfigOptionDef *def = print_config_def.get("curr_bed_type");
    if (def != nullptr && m_presets->printers.get_edited_preset().config.opt_bool("support_multi_bed_types"))
        for (size_t i = 0; i < def->enum_values.size(); ++i)
            plates.push_back({{"value", def->enum_values[i]}, {"label", tr(def->enum_labels[i])}});

    json own = json::array();
    for (const Preset &preset : m_presets->printers)
        if (preset.is_user())
            own.push_back({{"preset", preset.name}, {"model", preset.config.opt_string("printer_model")}, {"nozzle", preset.config.opt_string("printer_variant")}});

    return {{"printer",
             {{"preset", printer.name},
              {"model", printer.config.opt_string("printer_model")},
              {"nozzle", printer.config.opt_string("printer_variant")},
              {"dirty", m_presets->printers.current_is_dirty()},
              {"size", {box.size().x(), box.size().y(), box.size().z()}},
              {"area", area}}},
            {"print", {{"preset", print.name}, {"label", print.alias.empty() ? print.name : print.alias},
                       {"dirty", m_presets->prints.current_is_dirty()}}},
            {"filaments", filaments},
            {"plate", plate},
            {"plates", plates},
            {"ownPrinters", own},
            {"prints", preset_list(m_presets->prints)},
            {"filamentPresets", preset_list(m_presets->filaments)}};
}

// ---- Settings screens --------------------------------------------------------------------------

json Engine::option_definitions(const std::string &type)
{
    json list = json::array();
    for (const std::string &key : collection(type).default_preset().config.keys()) {
        const ConfigOptionDef *def = print_config_def.get(key);
        if (def == nullptr) continue;
        json item = {{"key", key}, {"type", type_name(def->type)}, {"label", tr(def->label)}, {"help", boost::replace_all_copy(tr(def->tooltip), "%%", "%")}};
        if (!def->full_label.empty() && def->full_label != def->label) item["fullLabel"] = tr(def->full_label);
        if (!def->sidetext.empty()) item["unit"] = tr(def->sidetext);
        if (!def->category.empty()) item["category"] = tr(def->category);
        if (!def->is_scalar()) item["list"] = true;
        if (def->nullable) item["nullable"] = true;
        if (def->multiline || def->is_code) item["multiline"] = true;
        if (def->readonly) item["readonly"] = true;
        if (def->gui_type == ConfigOptionDef::GUIType::color) item["color"] = true;
        if (def->min > -FLT_MAX) item["min"] = def->min;
        if (def->max < FLT_MAX) item["max"] = def->max;
        if (def->mode == comAdvanced) item["level"] = 1;
        else if (def->mode == comDevelop) item["level"] = 2;
        if (!def->enum_values.empty()) {
            json choices = json::array();
            for (size_t i = 0; i < def->enum_values.size(); ++i)
                choices.push_back({def->enum_values[i], tr(i < def->enum_labels.size() ? def->enum_labels[i] : def->enum_values[i])});
            item["choices"] = std::move(choices);
        }
        list.push_back(std::move(item));
    }
    return list;
}

json Engine::config_state(const std::string &type)
{
    PresetCollection &presets = collection(type);
    const Preset     &edited  = presets.get_edited_preset();
    json              values  = json::object();
    for (const std::string &key : edited.config.keys()) values[key] = option_value(*edited.config.option(key));

    // Changes compared to the saved preset, and to the system preset it comes from.
    json reference = json::object();
    for (const std::string &key : presets.current_dirty_options())
        if (const ConfigOption *option = presets.get_selected_preset().config.option(key)) reference[key] = option_value(*option);
    json overridden = json::array();
    if (presets.get_selected_preset_parent() != nullptr)
        for (const std::string &key : presets.current_different_from_parent_options()) overridden.push_back(key);

    json hidden = json::array(), disabled = json::array();
    if (type == "print") {
        GUI::Dialogs dialogs;
        GUI::current_dialogs()        = &dialogs;
        GUI::wxGetApp().preset_bundle = m_presets.get();
        DynamicPrintConfig      config = edited.config; // the rules also adjust values: keep them out of a read
        GUI::ConfigManipulation rules(
            nullptr, [&](const std::string &key, bool on, int) { if (!on) disabled.push_back(key); },
            [&](const std::string &key, bool on, int) { if (!on) hidden.push_back(key); }, nullptr);
        try {
            rules.toggle_print_fff_options(&config, true);
        } catch (const GUI::QuestionPending &) {}
        GUI::current_dialogs() = nullptr;
    }
    return {{"preset", edited.name}, {"system", edited.is_system}, {"values", values}, {"saved", reference},
            {"overridden", overridden}, {"hidden", hidden}, {"disabled", disabled}};
}

// {type, values: {key: value}, index?, answers?: [bool]} -> {messages, changed} or {question}
json Engine::set_options(const json &args)
{
    const std::string type    = args.at("type");
    PresetCollection &presets = collection(type);
    if (type == "filament" && args.contains("slot")) {
        const std::string &name = m_presets->filament_presets.at(args["slot"].get<size_t>());
        if (presets.get_selected_preset_name() != name) presets.select_preset_by_name(name, false);
    }
    DynamicPrintConfig config = presets.get_edited_preset().config;
    const DynamicPrintConfig before = config;
    for (const auto &[key, value] : args.at("values").items()) assign_option(config, key, value, args.value("index", -1));

    GUI::Dialogs dialogs;
    if (args.contains("answers")) dialogs.answers = args["answers"].get<std::vector<bool>>();
    GUI::current_dialogs()        = &dialogs;
    GUI::wxGetApp().preset_bundle = m_presets.get();
    GUI::ConfigManipulation rules([] {}, [](const std::string &, bool, int) {}, [](const std::string &, bool, int) {}, nullptr);
    try {
        if (type == "print")
            rules.update_print_fff_config(&config, true);
        else if (type == "filament") {
            rules.check_filament_max_volumetric_speed(&config);
            const json &values = args["values"];
            if (values.contains("nozzle_temperature")) rules.check_nozzle_temperature_range(&config);
            if (values.contains("nozzle_temperature_initial_layer")) rules.check_nozzle_temperature_initial_layer_range(&config);
            if (values.contains("nozzle_temperature_range_low") || values.contains("nozzle_temperature_range_high"))
                rules.check_nozzle_recommended_temperature_range(&config);
            if (values.contains("chamber_temperature")) rules.check_chamber_temperature(&config);
        }
    } catch (const GUI::QuestionPending &question) {
        GUI::current_dialogs() = nullptr;
        return {{"question", question.text}};
    }
    GUI::current_dialogs() = nullptr;

    json changed = json::array();
    for (const std::string &key : before.diff(config)) changed.push_back(key);
    presets.get_edited_preset().config = config;
    presets.update_dirty();
    if (type == "printer") after_printer_change();
    return {{"messages", dialogs.messages}, {"changed", changed}};
}

// ---- Selection ---------------------------------------------------------------------------------

void Engine::after_printer_change()
{
    const DynamicPrintConfig &config  = m_presets->printers.get_edited_preset().config;
    const auto               *areas   = config.option<ConfigOptionPointsGroups>("extruder_printable_area");
    const auto               *heights = config.option<ConfigOptionFloatsNullable>("extruder_printable_height");
    m_volume = BuildVolume(config.option<ConfigOptionPoints>("printable_area")->values, config.opt_float("printable_height"),
                           areas == nullptr ? std::vector<Pointfs>() : areas->values, heights == nullptr ? std::vector<double>() : heights->values);
    update_volume_states();

    const Preset &printer = m_presets->printers.get_edited_preset();
    const Preset *base    = printer.is_system ? &printer : m_presets->printers.get_preset_parent(printer);
    const Preset &source  = base == nullptr ? printer : *base;
    view.set_bed(m_volume, PresetUtils::system_printer_bed_model(source), PresetUtils::system_printer_bed_texture(source));
}

void Engine::select_printer(const std::string &name)
{
    const Preset *preset = m_presets->printers.find_preset(name);
    if (preset == nullptr) throw UserError("Unknown printer: " + name);
    const std::string previous_model = m_printer_chosen ? m_presets->printers.get_edited_preset().config.opt_string("printer_model") : "";
    if (preset->is_system) {
        // Also picks the printer's default print settings and filament.
        PresetBundle::PresetPreferences preferred;
        preferred.printer_model_id = preset->config.opt_string("printer_model");
        preferred.printer_variant  = preset->config.opt_string("printer_variant");
        m_presets->load_selections(m_app_config, preferred);
    } else {
        m_presets->printers.select_preset_by_name(name, true);
        m_presets->update_compatible(PresetSelectCompatibleType::Always);
        m_presets->update_multi_material_filament_presets();
    }
    // Keep one valid filament per slot.
    for (std::string &slot : m_presets->filament_presets) {
        const Preset *filament = m_presets->filaments.find_preset(slot, false);
        if (filament == nullptr || !filament->is_compatible) slot = m_presets->filaments.get_selected_preset_name();
    }
    // The plate decides the bed temperature: start with the one sold with the printer, as the desktop does.
    Preset &printer = m_presets->printers.get_edited_preset();
    if (printer.config.opt_string("printer_model") != previous_model || !printer.config.opt_bool("support_multi_bed_types"))
        m_presets->project_config.set_key_value("curr_bed_type", new ConfigOptionEnum<BedType>(printer.get_default_bed_type(m_presets.get())));
    m_printer_chosen = true;
    after_printer_change();
}

// slots: [{preset, color}]
void Engine::set_filaments(const json &slots)
{
    if (!slots.is_array() || slots.empty() || slots.size() > 16) throw UserError("filaments: 1 to 16 slots");
    for (const json &slot : slots) {
        const std::string name = slot.at("preset");
        if (m_presets->filaments.find_preset(name, false) == nullptr) throw UserError("Unknown filament: " + name);
    }
    m_presets->set_num_filaments(unsigned(slots.size()));
    auto &colors = m_presets->project_config.option<ConfigOptionStrings>("filament_colour")->values;
    auto &multi  = m_presets->project_config.option<ConfigOptionStrings>("filament_multi_colour")->values;
    colors.resize(slots.size());
    multi.resize(slots.size());
    for (size_t i = 0; i < slots.size(); ++i) {
        m_presets->filament_presets[i] = slots[i].at("preset").get<std::string>();
        colors[i] = multi[i] = slots[i].value("color", std::string("#36A8E1"));
    }
    // The first slot is the one whose edited values count when there is a single filament.
    if (m_presets->filaments.get_selected_preset_name() != m_presets->filament_presets[0])
        m_presets->filaments.select_preset_by_name(m_presets->filament_presets[0], false);
    m_presets->update_compatible(PresetSelectCompatibleType::Never);
    m_presets->update_multi_material_filament_presets();
    update_flush_volumes();
}

// From Plater.cpp: what the nozzle keeps at least, less what is pulled back before cutting.
static std::vector<int> get_min_flush_volumes(const DynamicPrintConfig &full_config, size_t nozzle_id)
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

// Purge volumes from the filament colours. Same computation as Sidebar::auto_calc_flushing_volumes().
void Engine::update_flush_volumes()
{
    const DynamicPrintConfig config     = m_presets->full_config();
    const size_t             extruders  = size_t(m_presets->get_printer_extruder_count());
    const auto              &colors     = m_presets->project_config.option<ConfigOptionStrings>("filament_colour")->values;
    const size_t             count      = colors.size();
    auto                    &all        = m_presets->project_config.option<ConfigOptionFloats>("flush_volumes_matrix")->values;
    const auto              *dataset    = config.option<ConfigOptionIntsNullable>("nozzle_flush_dataset");
    const std::string        printer_id = config.opt_string("printer_settings_id");
    if (count < 2 || all.size() != count * count * extruders) return;

    std::vector<ColorRGB> rgb(count);
    for (size_t i = 0; i < count; ++i) decode_color(colors[i], rgb[i]);
    auto is_support = [&](size_t i) {
        const auto *option = config.option<ConfigOptionBools>("filament_is_support");
        return option != nullptr && option->get_at(i);
    };
    for (size_t extruder = 0; extruder < extruders; ++extruder) {
        std::vector<double>    matrix  = get_flush_volumes_matrix(all, extruder, extruders);
        const std::vector<int> minimum = get_min_flush_volumes(config, extruder);
        for (size_t from = 0; from < count; ++from)
            for (size_t to = 0; to < count; ++to) {
                if (from == to) continue;
                int volume = g_flush_volume_to_support;
                if (!is_support(to)) {
                    FlushVolCalculator calculator(minimum[from], g_max_flush_volume, dataset == nullptr ? 0 : dataset->get_at(extruder));
                    volume = calculator.calc_flush_vol(255, rgb[from].r_uchar(), rgb[from].g_uchar(), rgb[from].b_uchar(), 255,
                                                       rgb[to].r_uchar(), rgb[to].g_uchar(), rgb[to].b_uchar(), printer_id);
                    if (is_support(from)) volume = std::max(volume, g_min_flush_volume_from_support);
                }
                matrix[count * from + to] = volume;
            }
        set_flush_volumes_matrix(all, matrix, extruder, extruders);
    }
}

// ---- Session: what was selected and modified, to find it again after the app was closed ----------

json Engine::session_state()
{
    auto changes = [](PresetCollection &presets) {
        json values = json::object();
        for (const std::string &key : presets.current_dirty_options()) values[key] = presets.get_edited_preset().config.option(key)->serialize();
        return values;
    };
    json        slots  = json::array();
    const auto &colors = m_presets->project_config.option<ConfigOptionStrings>("filament_colour")->values;
    for (size_t i = 0; i < m_presets->filament_presets.size(); ++i) slots.push_back({{"preset", m_presets->filament_presets[i]}, {"color", colors.at(i)}});
    return {{"printer", m_presets->printers.get_selected_preset_name()}, {"printerChanges", changes(m_presets->printers)},
            {"print", m_presets->prints.get_selected_preset_name()},     {"printChanges", changes(m_presets->prints)},
            {"filament", m_presets->filaments.get_selected_preset_name()}, {"filamentChanges", changes(m_presets->filaments)},
            {"slots", slots},
            {"plate", m_presets->project_config.option("curr_bed_type")->serialize()},
            {"tower", {m_presets->project_config.option<ConfigOptionFloats>("wipe_tower_x")->values.front(),
                       m_presets->project_config.option<ConfigOptionFloats>("wipe_tower_y")->values.front()}}};
}

// Skips what no longer exists instead of failing: profiles change between versions of the app.
void Engine::restore_session(const json &state)
{
    ConfigSubstitutionContext substitutions(ForwardCompatibilitySubstitutionRule::EnableSilent);
    auto apply = [&](PresetCollection &presets, const json &changes) {
        for (const auto &[key, value] : changes.items()) {
            if (!presets.get_edited_preset().config.has(key)) continue;
            try {
                presets.get_edited_preset().config.set_deserialize(key, value.get<std::string>(), substitutions);
            } catch (const std::exception &) {}
        }
        presets.update_dirty();
    };
    if (m_presets->printers.find_preset(state.at("printer").get<std::string>(), false) == nullptr) return;
    select_printer(state["printer"]);
    apply(m_presets->printers, state.value("printerChanges", json::object()));
    after_printer_change();
    if (m_presets->prints.find_preset(state.at("print").get<std::string>(), false) != nullptr) {
        m_presets->prints.select_preset_by_name(state["print"].get<std::string>(), true);
        m_presets->update_compatible(PresetSelectCompatibleType::Never);
        apply(m_presets->prints, state.value("printChanges", json::object()));
    }
    json slots = json::array();
    for (const json &slot : state.at("slots")) {
        const Preset *preset = m_presets->filaments.find_preset(slot.at("preset").get<std::string>(), false);
        slots.push_back({{"preset", preset == nullptr ? m_presets->filaments.get_selected_preset_name() : preset->name}, {"color", slot.at("color")}});
    }
    set_filaments(slots);
    const std::string filament = state.value("filament", std::string());
    if (std::find(m_presets->filament_presets.begin(), m_presets->filament_presets.end(), filament) != m_presets->filament_presets.end()) {
        m_presets->filaments.select_preset_by_name(filament, true);
        apply(m_presets->filaments, state.value("filamentChanges", json::object()));
    }
    m_presets->project_config.set_deserialize("curr_bed_type", state.value("plate", m_presets->project_config.option("curr_bed_type")->serialize()), substitutions);
    if (state.contains("tower")) {
        m_presets->project_config.option<ConfigOptionFloats>("wipe_tower_x")->values.front() = state["tower"].at(0);
        m_presets->project_config.option<ConfigOptionFloats>("wipe_tower_y")->values.front() = state["tower"].at(1);
    }
}

// What the user changed in the print settings without saving it.
DynamicPrintConfig Engine::print_changes() const
{
    DynamicPrintConfig changes;
    std::vector<std::string> keys = m_presets->prints.current_dirty_options();
    // What a profile is chosen for comes from the new one.
    keys.erase(std::remove(keys.begin(), keys.end(), "layer_height"), keys.end());
    changes.apply_only(m_presets->prints.get_edited_preset().config, keys, true);
    return changes;
}

void Engine::change_print(const DynamicPrintConfig &changes)
{
    DynamicPrintConfig &config = m_presets->prints.get_edited_preset().config;
    for (const std::string &key : changes.keys()) {
        const ConfigOption *from = changes.option(key), *to = config.option(key);
        // Another printer may have more nozzles.
        const bool fits = to != nullptr && (from->is_scalar() || static_cast<const ConfigOptionVectorBase *>(from)->size() == static_cast<const ConfigOptionVectorBase *>(to)->size());
        if (fits) config.set_key_value(key, from->clone());
    }
    m_presets->prints.update_dirty();
}

PrintSettings Engine::print_settings() const
{
    return {m_presets->printers.get_selected_preset_name(), m_presets->prints.get_selected_preset_name(), m_presets->prints.get_edited_preset().config};
}

void Engine::set_print_settings(const PrintSettings &settings)
{
    // Those of another printer, or of a profile deleted since, would not fit.
    if (m_presets->printers.get_selected_preset_name() != settings.printer || m_presets->prints.find_preset(settings.preset, false) == nullptr) return;
    if (m_presets->prints.get_selected_preset_name() != settings.preset) {
        m_presets->prints.select_preset_by_name(settings.preset, true);
        m_presets->update_compatible(PresetSelectCompatibleType::Never);
    }
    m_presets->prints.get_edited_preset().config = settings.config;
    m_presets->prints.update_dirty();
}

void Engine::register_presets()
{
    m_methods["session"]         = [this](const json &) { return session_state(); };
    m_methods["session.restore"] = [this](const json &a) {
        restore_session(a);
        sync_view();
        return presets_state();
    };
    m_methods["printers"]    = [this](const json &) { return printer_models(); };
    m_methods["presets"]     = [this](const json &) { return presets_state(); };
    m_methods["definitions"] = [this](const json &a) { return option_definitions(a.at("type")); };
    // How the desktop arranges the settings, extracted by scripts/extract-ui.py.
    m_methods["layout"] = [this](const json &a) {
        std::ifstream file(m_resources + "/layout.json");
        json          pages = json::parse(file).at(a.at("type").get<std::string>());
        auto translate = [](json &item, const char *key) { if (item.contains(key)) item[key] = tr(item[key]); };
        for (json &page : pages) {
            translate(page, "title");
            for (json &group : page["groups"]) {
                translate(group, "title");
                for (json &line : group["lines"]) {
                    translate(line, "label");
                    translate(line, "help");
                }
            }
        }
        return pages;
    };
    m_methods["config"]      = [this](const json &a) {
        if (a.at("type") == "filament" && a.contains("slot")) {
            const std::string &name = m_presets->filament_presets.at(a["slot"].get<size_t>());
            if (m_presets->filaments.get_selected_preset_name() != name) m_presets->filaments.select_preset_by_name(name, false);
        }
        return config_state(a.at("type"));
    };
    m_methods["config.set"] = [this](const json &a) { return set_options(a); };
    m_methods["language"]   = [this](const json &a) {
        const std::string code = a.value("code", std::string());
        load_catalog(code.empty() || code == "en" ? std::string() : m_resources + "/i18n/" + code + "/ElegooSlicer.mo");
        return json(true);
    };
    m_methods["printer.select"] = [this](const json &a) {
        const DynamicPrintConfig changes = a.value("keep", false) ? print_changes() : DynamicPrintConfig();
        select_printer(a.at("preset"));
        change_print(changes);
        sync_view();
        return presets_state();
    };
    // keep: with the changes that are not saved
    m_methods["print.select"] = [this](const json &a) {
        const std::string name = a.at("preset");
        if (m_presets->prints.find_preset(name, false) == nullptr) throw UserError("Unknown print settings: " + name);
        const DynamicPrintConfig changes = a.value("keep", false) ? print_changes() : DynamicPrintConfig();
        m_presets->prints.select_preset_by_name(name, true);
        m_presets->update_compatible(PresetSelectCompatibleType::Never);
        change_print(changes);
        return presets_state();
    };
    m_methods["filaments.set"] = [this](const json &a) {
        set_filaments(a.at("slots"));
        sync_view();
        return presets_state();
    };
    m_methods["plate.set"] = [this](const json &a) {
        m_presets->project_config.set_deserialize_strict("curr_bed_type", a.at("value").get<std::string>());
        return presets_state();
    };
    m_methods["preset.save"] = [this](const json &a) {
        const std::string type = a.at("type");
        const std::string name = checked_name(a.at("name"));
        PresetCollection &presets = collection(type);
        const Preset *existing = presets.find_preset(name, false);
        if (existing != nullptr && (existing->is_system || existing->is_default))
            throw UserError(tr("Overwriting a system profile is not allowed."));
        const std::string old_name = presets.get_selected_preset_name();
        m_presets->save_changes_for_preset(name, presets.type(), {});
        if (type == "filament")
            for (std::string &slot : m_presets->filament_presets)
                if (slot == old_name) slot = name;
        m_presets->update_compatible(PresetSelectCompatibleType::Never);
        return presets_state();
    };
    m_methods["preset.discard"] = [this](const json &a) {
        const std::string type = a.at("type");
        collection(type).discard_current_changes();
        if (type == "printer") after_printer_change();
        return presets_state();
    };
}
} // namespace sc
