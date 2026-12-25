// Settings of an object between two heights: the "height range modifier" of the desktop.
#include "util.hpp"

namespace sc {
namespace {
constexpr double SHORTEST = 0.1; // mm

double top_of(const ModelObject &object) { return object.instance_bounding_box(0).size().z(); }

t_layer_config_ranges::iterator range_at(ModelObject &object, size_t index)
{
    if (index >= object.layer_config_ranges.size()) throw UserError(tr("Invalid value"));
    return std::next(object.layer_config_ranges.begin(), long(index));
}

double layer_height_of(const ModelObject &object, const DynamicPrintConfig &plate)
{
    return object.config.has("layer_height") ? object.config.opt_float("layer_height") : plate.opt_float("layer_height");
}
} // namespace

ModelConfig &Engine::range_config(const json &args)
{
    return range_at(*object_by_id(args.at("object").get<size_t>()), args.at("range").get<size_t>())->second;
}

// {object, from, to: mm, range?: the one to change}. The others stay: it stops where they start.
void Engine::put_range(const json &args)
{
    ModelObject *object = object_by_id(args.at("object").get<size_t>());
    auto        &ranges = object->layer_config_ranges;
    ModelConfig  config;
    if (args.contains("range")) {
        const auto old = range_at(*object, args["range"].get<size_t>());
        config         = old->second;
        ranges.erase(old);
    }
    auto   round = [](double v) { return std::round(v * 100.) / 100.; };
    double from  = round(std::max(0., args.at("from").get<double>())), to = round(std::min(args.at("to").get<double>(), std::max(top_of(*object), SHORTEST)));
    const double middle = (args.at("from").get<double>() + args.at("to").get<double>()) / 2.;
    for (const auto &[other, settings] : ranges)
        if (other.second <= middle) from = std::max(from, other.second);
        else if (other.first >= middle) to = std::min(to, other.first);
        else to = from; // the place is taken
    if (to - from < SHORTEST - EPSILON) throw UserError(tr("Invalid value"));
    ranges[{from, to}] = std::move(config);
}

// A range whose layers are as high as the others says nothing about them, so that they follow the plate. The print engine
// and the desktop want a value.
void Engine::complete_ranges(Model &model, const DynamicPrintConfig &plate)
{
    for (ModelObject *object : model.objects)
        for (auto &[range, config] : object->layer_config_ranges) {
            if (!config.has("layer_height")) config.set_key_value("layer_height", new ConfigOptionFloat(layer_height_of(*object, plate)));
            if (!config.has("extruder")) config.set_key_value("extruder", new ConfigOptionInt(0));
        }
}

// The other way, for what comes from a file.
void Engine::simplify_ranges(Model &model, const DynamicPrintConfig &plate)
{
    for (ModelObject *object : model.objects)
        for (auto &[range, config] : object->layer_config_ranges) {
            if (config.has("layer_height") && std::abs(config.opt_float("layer_height") - layer_height_of(*object, plate)) < EPSILON) config.erase("layer_height");
            if (config.has("extruder") && config.extruder() == 0) config.erase("extruder");
        }
}

void Engine::register_ranges()
{
    m_methods["range.put"]    = edit("Height range", [this](const json &a) { put_range(a); });
    m_methods["range.delete"] = edit("Height range", [this](const json &a) {
        ModelObject *object = object_by_id(a.at("object").get<size_t>());
        object->layer_config_ranges.erase(range_at(*object, a.at("range").get<size_t>()));
    });
    // Shows which part of an object is between two heights. {object, from, to}, or {} for nothing.
    m_methods["view.band"] = [this](const json &a) {
        if (a.contains("object")) view.set_band(object_by_id(a["object"].get<size_t>())->id().id, a.at("from"), a.at("to"));
        else view.set_band(0, 0., 0.);
        return true;
    };
}
} // namespace sc
