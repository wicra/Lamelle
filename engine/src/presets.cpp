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
    if (option == nullptr) throw std::invalid_argument("Unknown option: " + key);
    std::unique_ptr<ConfigOption> updated(option->clone());
    bool                          ok = true;
    auto text = [](const json &v) { return v.is_string() ? v.get<std::string>() : v.is_boolean() ? (v.get<bool>() ? "1" : "0") : v.dump(); };

    // Read as 0 by the core.
    static const std::set<ConfigOptionType> numbers = {coFloat, coInt, coPercent, coFloatOrPercent, coBool};
    const auto nothing = [](const json &v) { return v.is_string() && v.get_ref<const std::string &>().empty(); };
    if (numbers.count(ConfigOptionType(updated->type() & ~coVectorType)) > 0 &&
        (value.is_array() ? value.empty() || std::any_of(value.begin(), value.end(), nothing) : nothing(value)))
        throw UserError(tr("Invalid value"));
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
    const ConfigOptionDef *def   = config.def()->get(key);
    const auto             empty = [](const ConfigOption *o) { return o != nullptr && o->is_vector() && static_cast<const ConfigOptionVectorBase *>(o)->empty(); };
    // One value for each filament or extruder: without any, nothing can be calculated any more.
    if (ok && def != nullptr && empty(updated.get()) && !empty(def->default_value.get())) ok = false;
    if (ok && key == "printable_area") ok = std::abs(Polygon::new_scale(static_cast<const ConfigOptionPoints &>(*updated).values).area()) > scaled(1.) * double(scaled(1.));
    if (!ok) throw UserError(tr("Invalid value") + ": " + text(value));

    // Same limits as the desktop fields.
    if (def != nullptr) {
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
    throw std::invalid_argument("Unknown preset type: " + type);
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
    const std::string plate = (shown().config.has("curr_bed_type") ? shown().config : m_presets->project_config).option("curr_bed_type")->serialize();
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
                       {"dirty", m_presets->prints.current_is_dirty()},
                       {"oneByOne", plate_config().opt_enum<PrintSequence>("print_sequence") == PrintSequence::ByObject}, // in the order of the objects
                       {"ordered", print.config.opt_enum<PrintOrder>("print_order") == PrintOrder::AsObjectList}}},     // each layer too
            {"filaments", filaments},
            {"plate", plate},
            {"plates", plates},
            {"ownPrinters", own},
            {"prints", preset_list(m_presets->prints)},
            {"filamentPresets", preset_list(m_presets->filaments)}};
}

// ---- Settings screens --------------------------------------------------------------------------

// The settings that an object, or even a part of it, can have of its own. TabPrintObject and TabPrintPart in Tab.cpp.
bool of_part(const std::string &key) { return PrintRegionConfig::defaults().option(key) != nullptr; }
bool of_object(const std::string &key) { return of_part(key) || PrintObjectConfig::defaults().option(key) != nullptr; }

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
        if (type == "print" && of_object(key)) item["scope"] = of_part(key) ? "part" : "object";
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

// target: of one object, part or height range, whose own values come first.
json Engine::config_state(const std::string &type, const json &target)
{
    PresetCollection &presets = collection(type);
    const Preset     &edited  = presets.get_edited_preset();
    const bool        plate   = !target.contains("object") && !target.contains("volume");
    json              values  = json::object();
    for (const std::string &key : edited.config.keys()) values[key] = option_value(*edited.config.option(key));
    json own = json::array(); // what only the plate shown has
    if (type == "print")
        for (const std::string &key : shown().config.keys())
            if (values.contains(key)) {
                values[key] = option_value(*shown().config.option(key));
                own.push_back(key);
            }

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
        DynamicPrintConfig config = plate_config(); // the rules also adjust values: keep them out of a read
        if (!plate) {
            const ModelObject *object = target.contains("volume") ? volume_by_id(target["volume"].get<size_t>())->get_object() : object_by_id(target["object"].get<size_t>());
            config.apply_only(object->config.get(), config.keys(), true);
            config.apply_only(config_target(target).get(), config.keys(), true);
        }
        GUI::ConfigManipulation rules(
            nullptr, [&](const std::string &key, bool on, int) { if (!on) disabled.push_back(key); },
            [&](const std::string &key, bool on, int) { if (!on) hidden.push_back(key); }, nullptr);
        try {
            rules.toggle_print_fff_options(&config, plate);
        } catch (const GUI::QuestionPending &) {}
        GUI::current_dialogs() = nullptr;
    }
    return {{"preset", edited.name}, {"system", edited.is_system}, {"values", values}, {"saved", reference},
            {"overridden", overridden}, {"hidden", hidden}, {"disabled", disabled}, {"own", own}};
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
    for (const auto &[key, value] : args.at("values").items()) {
        if (key == "printer_technology") throw UserError(tr("Invalid value")); // nothing here knows about resin
        assign_option(config, key, value, args.value("index", -1));
        check_filament(key, config);
    }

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
    auto put = [&] {
        presets.get_edited_preset().config = config;
        presets.update_dirty();
    };
    if (type == "print") {
        put();
        for (const auto &[key, value] : args["values"].items()) shown().config.erase(key); // the plate shown follows, like the others
    } else
        try {
            keep_flush(put);
            if (type == "printer") after_printer_change();
        } catch (...) { // values that do not go together: those of before are still right
            config = before;
            put();
            if (type == "printer") after_printer_change();
            throw;
        }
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
    update_volume_states(true);

    const Preset &printer = m_presets->printers.get_edited_preset();
    const Preset *base    = printer.is_system ? &printer : m_presets->printers.get_preset_parent(printer);
    const Preset &source  = base == nullptr ? printer : *base;
    view.set_bed(m_volume, PresetUtils::system_printer_bed_model(source), PresetUtils::system_printer_bed_texture(source));
}

void Engine::select_printer(const std::string &name)
{
    if (m_presets->printers.find_preset(name) == nullptr) throw UserError(tr("This profile is no longer there:") + " " + name);
    keep_flush([&] { change_printer(name); });
    limit_filaments();
    after_printer_change();
}

void Engine::change_printer(const std::string &name)
{
    const Preset     *preset         = m_presets->printers.find_preset(name);
    const std::string previous_model = m_printer_chosen ? m_presets->printers.get_edited_preset().config.opt_string("printer_model") : "";
    struct Spool { std::string preset, alias, type, color; };
    std::vector<Spool> spools;
    const auto         colors = m_presets->project_config.option<ConfigOptionStrings>("filament_colour")->values;
    for (size_t i = 0; m_printer_chosen && i < m_presets->filament_presets.size(); ++i)
        if (const Preset *filament = m_presets->filaments.find_preset(m_presets->filament_presets[i], false))
            spools.push_back({filament->name, filament->alias, filament->config.opt_string("filament_type", 0u), i < colors.size() ? colors[i] : ""});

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

    // The spools stay the same, each with the profile that this printer has for it.
    json slots = json::array();
    for (const Spool &spool : spools) {
        const Preset *best      = nullptr;
        int           best_rank = 4;
        for (const Preset &filament : m_presets->filaments) {
            if (!filament.is_visible || !filament.is_compatible || filament.is_default) continue;
            const int rank = filament.name == spool.preset                                            ? 0
                           : !spool.alias.empty() && filament.alias == spool.alias                    ? 1
                           : filament.config.opt_string("filament_type", 0u) == spool.type            ? 2
                           : filament.name == m_presets->filaments.get_selected_preset_name()         ? 3
                                                                                                      : 4;
            if (rank < best_rank) {
                best      = &filament;
                best_rank = rank;
            }
        }
        if (best != nullptr) slots.push_back({{"preset", best->name}, {"color", spool.color}});
    }
    if (!slots.empty()) change_filaments(slots);

    // The plate decides the bed temperature: start with the one sold with the printer, as the desktop does.
    Preset &printer = m_presets->printers.get_edited_preset();
    if (printer.config.opt_string("printer_model") != previous_model || !printer.config.opt_bool("support_multi_bed_types")) {
        m_presets->project_config.set_key_value("curr_bed_type", new ConfigOptionEnum<BedType>(printer.get_default_bed_type(m_presets.get())));
        for (Plate &plate : m_plates) plate.config.erase("curr_bed_type");
    }
    m_printer_chosen = true;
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
            {"flush", {{"volumes", m_presets->project_config.option<ConfigOptionFloats>("flush_volumes_matrix")->values},
                       {"multipliers", m_presets->project_config.option<ConfigOptionFloats>("flush_multiplier")->values}}},
            {"shown", m_plate}}; // for project.open
}

// Skips what is missing or no longer exists instead of failing: profiles change between versions of the app.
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
    if (m_presets->printers.find_preset(state.value("printer", std::string()), false) == nullptr) return;
    select_printer(state["printer"]);
    apply(m_presets->printers, state.value("printerChanges", json::object()));
    after_printer_change();
    if (m_presets->prints.find_preset(state.value("print", std::string()), false) != nullptr) {
        m_presets->prints.select_preset_by_name(state["print"].get<std::string>(), true);
        m_presets->update_compatible(PresetSelectCompatibleType::Never);
        apply(m_presets->prints, state.value("printChanges", json::object()));
    }
    json slots = json::array();
    for (const json &slot : state.value("slots", json::array())) {
        const Preset *preset = m_presets->filaments.find_preset(slot.at("preset").get<std::string>(), false);
        slots.push_back({{"preset", preset == nullptr ? m_presets->filaments.get_selected_preset_name() : preset->name}, {"color", slot.at("color")}});
    }
    if (!slots.empty()) set_filaments(slots);
    const std::string filament = state.value("filament", std::string());
    if (std::find(m_presets->filament_presets.begin(), m_presets->filament_presets.end(), filament) != m_presets->filament_presets.end()) {
        m_presets->filaments.select_preset_by_name(filament, true);
        apply(m_presets->filaments, state.value("filamentChanges", json::object()));
    }
    if (state.contains("flush"))
        for (const auto &[key, name] : {std::pair("volumes", "flush_volumes_matrix"), std::pair("multipliers", "flush_multiplier")}) {
            auto &values = m_presets->project_config.option<ConfigOptionFloats>(name)->values;
            const auto saved = state["flush"].at(key).get<std::vector<double>>();
            if (saved.size() == values.size()) values = saved;
        }
    m_presets->project_config.set_deserialize("curr_bed_type", state.value("plate", m_presets->project_config.option("curr_bed_type")->serialize()), substitutions);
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
        return config_state(a.at("type"), a);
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
        if (m_presets->prints.find_preset(name, false) == nullptr) throw UserError(tr("This profile is no longer there:") + " " + name);
        const DynamicPrintConfig changes = a.value("keep", false) ? print_changes() : DynamicPrintConfig();
        m_presets->prints.select_preset_by_name(name, true);
        m_presets->update_compatible(PresetSelectCompatibleType::Never);
        change_print(changes);
        return presets_state();
    };
    m_methods["plate.set"] = [this](const json &a) {
        m_presets->project_config.set_deserialize_strict("curr_bed_type", a.at("value").get<std::string>());
        shown().config.erase("curr_bed_type");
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
