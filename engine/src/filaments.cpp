// The filaments of the plate. Objects name theirs by its number, from 1: these numbers follow when one is taken away.
#include "util.hpp"

namespace sc {
namespace {
// Settings that name a filament. 0: the one of the object.
constexpr const char *ROLES[] = {"support_filament", "support_interface_filament", "wipe_tower_filament", "sparse_infill_filament_id", "outer_wall_filament_id",
                                 "inner_wall_filament_id", "internal_solid_filament_id", "top_surface_filament_id", "bottom_surface_filament_id"};

// gone: the number taken away, instead: what replaces it, once the others have moved.
struct Renumbering
{
    int gone, instead, left;

    int operator()(int filament) const { return filament == gone ? instead : filament > gone ? filament - 1 : filament; }

    void follow(ModelConfig &config) const
    {
        for (const char *key : ROLES)
            if (const ConfigOption *option = config.option(key); option != nullptr && option->getInt() > 0) config.set(key, (*this)(option->getInt()));
        if (const ConfigOption *option = config.option("extruder"); option != nullptr && option->getInt() > 0) config.set("extruder", (*this)(option->getInt()));
    }

    void follow(Model &model) const
    {
        for (ModelObject *object : model.objects) {
            follow(object->config);
            for (auto &[range, config] : object->layer_config_ranges) follow(config);
            for (ModelVolume *volume : object->volumes) {
                follow(volume->config);
                if (volume->is_mm_painted())
                    volume->mmu_segmentation_facets.set_enforcer_block_type_limit(*volume, EnforcerBlockerType(left), EnforcerBlockerType(gone), EnforcerBlockerType(instead));
            }
        }
        for (auto &[plate, codes] : model.plates_custom_gcodes)
            for (CustomGCode::Item &item : codes.gcodes)
                if (item.type == CustomGCode::ToolChange) item.extruder = (*this)(item.extruder);
    }
};
} // namespace

// slots: [{preset, color}]
void Engine::set_filaments(const json &slots)
{
    if (!slots.is_array() || slots.empty() || slots.size() > 16) throw std::invalid_argument("filaments: 1 to 16 slots");
    for (const json &slot : slots) {
        const std::string name = slot.at("preset");
        if (m_presets->filaments.find_preset(name, false) == nullptr) throw UserError(tr("This profile is no longer there:") + " " + name);
    }
    keep_flush([&] { change_filaments(slots); });
    limit_filaments();
}

void Engine::change_filaments(const json &slots)
{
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
}

// Both from 0. What used the first one takes the other.
void Engine::remove_filament(size_t slot, size_t instead)
{
    const size_t count = m_presets->filament_presets.size();
    if (count < 2 || slot >= count || instead >= count || instead == slot) throw UserError(tr("Invalid value"));
    json        slots  = json::array();
    const auto &colors = m_presets->project_config.option<ConfigOptionStrings>("filament_colour")->values;
    for (size_t i = 0; i < count; ++i)
        if (i != slot) slots.push_back({{"preset", m_presets->filament_presets[i]}, {"color", colors.at(i)}});

    const Renumbering next{int(slot) + 1, int(instead > slot ? instead : instead + 1), int(count) - 1};
    each_plate([&](Model &model) {
        next.follow(model);
        return true;
    });
    for (Plate &plate : m_plates) follow_filaments(plate.config, int(count) - 1, int(slot) + 1);
    DynamicPrintConfig &print = m_presets->prints.get_edited_preset().config;
    for (const char *key : ROLES)
        if (auto *option = print.option<ConfigOptionInt>(key); option != nullptr && option->value > 0) option->value = next(option->value);
    m_presets->prints.update_dirty();
    keep_flush([&] { change_filaments(slots); });
}

void Engine::check_filament(const std::string &key, const DynamicPrintConfig &config) const
{
    if (key != "extruder" && std::find(std::begin(ROLES), std::end(ROLES), key) == std::end(ROLES)) return;
    if (const ConfigOption *option = config.option(key); option != nullptr && option->getInt() > int(m_presets->filament_presets.size()))
        throw UserError(tr("Invalid value") + ": " + std::to_string(option->getInt()));
}

void Engine::limit_filaments()
{
    const int count = int(m_presets->filament_presets.size());
    each_plate([count](Model &model) {
        bool changed = false;
        auto limit   = [&](ModelConfig &config, const char *key, int instead) {
            if (const ConfigOption *option = config.option(key); option == nullptr || option->getInt() <= count) return;
            config.set(key, instead);
            changed = true;
        };
        auto limit_all = [&](ModelConfig &config, int own) {
            limit(config, "extruder", own);
            for (const char *key : ROLES) limit(config, key, 0);
        };
        for (ModelObject *object : model.objects) {
            limit_all(object->config, 1);
            for (auto &[range, config] : object->layer_config_ranges) limit_all(config, 0);
            for (ModelVolume *volume : object->volumes) {
                limit_all(volume->config, 0);
                if (!volume->is_mm_painted()) continue;
                const std::vector<int> used = volume->get_extruders();
                if (std::none_of(used.begin(), used.end(), [count](int filament) { return filament > count; })) continue;
                volume->mmu_segmentation_facets.set_enforcer_block_type_limit(*volume, EnforcerBlockerType(count));
                changed = true;
            }
        }
        return changed;
    });
    for (Plate &plate : m_plates) follow_filaments(plate.config, count);
}

FilamentSlots Engine::filament_slots() const { return {m_presets->printers.get_selected_preset_name(), m_presets->filament_presets, m_presets->project_config}; }

void Engine::set_filament_slots(const FilamentSlots &slots)
{
    // Those of another printer, or deleted since, would not fit.
    if (m_presets->printers.get_selected_preset_name() != slots.printer) return;
    for (const std::string &name : slots.presets)
        if (m_presets->filaments.find_preset(name, false) == nullptr) return;
    m_presets->set_num_filaments(unsigned(slots.presets.size()));
    m_presets->filament_presets = slots.presets;
    m_presets->project_config   = slots.project;
    if (std::find(slots.presets.begin(), slots.presets.end(), m_presets->filaments.get_selected_preset_name()) == slots.presets.end())
        m_presets->filaments.select_preset_by_name(slots.presets.front(), false);
    m_presets->update_compatible(PresetSelectCompatibleType::Never);
}

void Engine::register_filaments()
{
    m_methods["filaments.set"] = [this](const json &a) {
        set_filaments(a.at("slots"));
        sync_view();
        return presets_state();
    };
    // {slot, instead?}: from 0
    m_methods["filament.remove"] = edit("Remove filament", [this](const json &a) {
        const size_t slot = a.at("slot");
        remove_filament(slot, a.value("instead", size_t(slot == 0 ? 1 : 0)));
    }, ALSO_PRINT | ALSO_FILAMENTS);
}
} // namespace sc
