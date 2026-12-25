// Prime tower shown on the plate before slicing. The size is an estimate, computed like PartPlate does on the desktop.
#include "util.hpp"

#include "libslic3r/GCode/WipeTower.hpp"

namespace sc {
// Filaments (from 1) that the plate uses. Same rules as PartPlate::get_extruders().
std::vector<int> Engine::used_filaments(bool with_layer_codes)
{
    const DynamicPrintConfig &global = m_presets->prints.get_edited_preset().config;
    std::set<int>             used;
    auto value = [&](const ModelObject &object, const char *key) {
        const ConfigOption *option = object.config.option(key);
        if (option == nullptr) option = global.option(key);
        return option == nullptr ? 0 : option->getInt();
    };
    auto add = [&](int filament) { if (filament > 0) used.insert(filament); };
    for (const ModelObject *object : m_model.objects) {
        if (std::none_of(object->instances.begin(), object->instances.end(), [](const ModelInstance *i) { return i->is_printable(); })) continue;
        for (const ModelVolume *volume : object->volumes)
            for (int filament : volume->get_extruders()) add(filament);
        const ConfigOption *support = object->config.option("enable_support");
        const bool          supported = (support == nullptr ? global.opt_bool("enable_support") : support->getBool()) || value(*object, "raft_layers") > 0;
        if (supported) {
            add(value(*object, "support_interface_filament"));
            add(value(*object, "support_filament"));
        }
        auto either = [&](const char *first, const char *second) {
            const int v = value(*object, first);
            add(v != 0 ? v : value(*object, second));
        };
        either("outer_wall_filament_id", "inner_wall_filament_id");
        either("inner_wall_filament_id", "outer_wall_filament_id");
        add(value(*object, "sparse_infill_filament_id"));
        add(value(*object, "internal_solid_filament_id"));
        either("top_surface_filament_id", "internal_solid_filament_id");
        either("bottom_surface_filament_id", "internal_solid_filament_id");
    }
    if (with_layer_codes && !used.empty())
        for (const CustomGCode::Item &item : m_model.get_curr_plate_custom_gcodes().gcodes)
            if (item.type == CustomGCode::ToolChange && item.extruder <= int(m_presets->filament_presets.size())) add(item.extruder);
    return {used.begin(), used.end()};
}

Engine::Tower Engine::prime_tower()
{
    Tower                     tower;
    const DynamicPrintConfig &config = m_presets->prints.get_edited_preset().config;
    const auto               *smooth = config.option<ConfigOptionEnum<TimelapseType>>("timelapse_type");
    const bool                needed = (smooth != nullptr && smooth->value == TimelapseType::tlSmooth) || config.opt_bool("enable_wrapping_detection");
    const size_t              count  = used_filaments().size();
    if (!config.opt_bool("enable_prime_tower") || count == 0 || (count < 2 && !needed)) return tower;
    if (config.opt_enum<PrintSequence>("print_sequence") == PrintSequence::ByObject) {
        size_t instances = 0;
        for (const ModelObject *object : m_model.objects)
            for (const ModelInstance *instance : object->instances) instances += instance->is_printable();
        if (instances != 1) return tower;
    }
    tower.visible = true;
    for (const ModelObject *object : m_model.objects)
        if (!object->instances.empty() && object->instances.front()->is_printable()) tower.height = std::max(tower.height, object->bounding_box_exact().size().z());

    const double layer_height = config.opt_float("layer_height");
    const double gap          = config.option("prime_tower_infill_gap")->getFloat() / 100.;
    const double volume       = config.opt_float("prime_volume") * double(count - 1);
    const double minimum      = WipeTower::get_limit_depth_by_height(float(tower.height));
    const auto  *wall         = config.option<ConfigOptionEnum<WipeTowerWallType>>("wipe_tower_wall_type");
    if (wall != nullptr && wall->value == WipeTowerWallType::wtwRib) {
        const double by_volume = std::sqrt(volume / layer_height * gap);
        const double depth     = std::max(minimum, by_volume);
        const double rib       = std::min(config.opt_float("wipe_tower_rib_width"), depth / 2);
        const auto  *extra     = config.option<ConfigOptionFloat>("wipe_tower_extra_rib_length");
        tower.width = tower.depth = rib / std::sqrt(2.) + std::max(depth + (extra == nullptr ? 0. : extra->value), by_volume);
    } else {
        tower.width = config.opt_float("prime_tower_width");
        tower.depth = std::max(minimum, volume / (layer_height * tower.width) * gap);
    }
    tower.brim = config.opt_float("prime_tower_brim_width");
    if (tower.brim < 0) tower.brim = WipeTower::get_auto_brim_by_height(float(tower.height));
    const DynamicPrintConfig &project = m_presets->project_config;
    tower.x        = project.option<ConfigOptionFloats>("wipe_tower_x")->values.front();
    tower.y        = project.option<ConfigOptionFloats>("wipe_tower_y")->values.front();
    tower.rotation = project.opt_float("wipe_tower_rotation_angle");
    return tower;
}

void Engine::place_tower_inside()
{
    const Tower tower = prime_tower();
    if (!tower.visible) return;
    const BoundingBoxf3 bed    = m_volume.bounding_volume();
    const double        margin = WIPE_TOWER_MARGIN + tower.brim;
    auto fit = [margin](double at, double size, double low, double high) { return std::max(low + margin, std::min(at, high - margin - size)); };
    m_presets->project_config.option<ConfigOptionFloats>("wipe_tower_x")->values.front() = fit(tower.x, tower.width, bed.min.x(), bed.max.x());
    m_presets->project_config.option<ConfigOptionFloats>("wipe_tower_y")->values.front() = fit(tower.y, tower.depth, bed.min.y(), bed.max.y());
}
} // namespace sc
