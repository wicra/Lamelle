// Test prints that tune a filament. Same objects and settings as Plater::calib_*() of the desktop, except that the
// presets of the user stay as they are: what a test needs is added to the settings while its object is on the plate.
#include "util.hpp"

#include <cmath>
#include <fstream>
#include <locale>
#include <sstream>

#include "libslic3r/Flow.hpp"
#include "libslic3r/TriangleMeshSlicer.hpp"

namespace sc {
namespace {
constexpr double TOWER_TOP_TEMPERATURE = 500., TOWER_BLOCK = 10., TOWER_DEGREES = 5.;

// The first value, or the one of a filament, whatever the kind of list.
double value_of(const DynamicPrintConfig &config, const char *key, size_t index = 0)
{
    const auto *list = dynamic_cast<const ConfigOptionVector<double> *>(config.option(key));
    if (list == nullptr || list->values.empty()) throw std::invalid_argument(std::string("Missing setting: ") + key);
    return list->get_at(index);
}

template<class T> void set_all(DynamicPrintConfig &config, const char *key, T value)
{
    if (auto *list = dynamic_cast<ConfigOptionVector<T> *>(config.option(key))) std::fill(list->values.begin(), list->values.end(), value);
}

void allow_layer(DynamicPrintConfig &config, double height)
{
    if (auto *list = dynamic_cast<ConfigOptionVector<double> *>(config.option("max_layer_height")))
        for (double &value : list->values) value = std::max(value, height);
}

double retraction_layer(double nozzle) { return nozzle <= 0.1 ? 0.05 : nozzle <= 0.2 ? 0.1 : 0.2; }
double first_layer(const DynamicPrintConfig &config, double layer) { return std::max(config.opt_float("initial_layer_print_height"), layer); }

} // namespace

indexed_triangle_set read_mesh(const std::string &path)
{
    std::ifstream file(path, std::ios::binary);
    int32_t       count[2] = {0, 0};
    file.read(reinterpret_cast<char *>(count), sizeof(count));
    indexed_triangle_set mesh;
    if (file && count[0] > 0 && count[1] > 0) {
        mesh.vertices.resize(size_t(count[0]));
        mesh.indices.resize(size_t(count[1]));
        file.read(reinterpret_cast<char *>(mesh.vertices.data()), std::streamsize(mesh.vertices.size() * sizeof(stl_vertex)));
        file.read(reinterpret_cast<char *>(mesh.indices.data()), std::streamsize(mesh.indices.size() * sizeof(stl_triangle_vertex_indices)));
    }
    if (!file || mesh.indices.empty()) throw std::runtime_error("Missing file: " + path);
    return mesh;
}

namespace {

void keep_below(indexed_triangle_set &mesh, double z)
{
    if (z >= bounding_box(mesh).max.z()) return;
    indexed_triangle_set part;
    cut_mesh(mesh, float(z), nullptr, &part);
    mesh = std::move(part);
}

void keep_above(indexed_triangle_set &mesh, double z)
{
    if (z <= bounding_box(mesh).min.z()) return;
    indexed_triangle_set part;
    cut_mesh(mesh, float(z), &part, nullptr);
    mesh = std::move(part);
}

bool drawn(const json &test) { return test.value("way", "tower") != "tower"; } // lines on the plate instead of a tower

double tower_height(const json &test)
{
    const double start = test["start"], end = test["end"], step = test["step"];
    if (test["kind"] == "vfa") return 5. * ((end - start) / step + 1.);
    if (test["kind"] == "pressure") return std::ceil((end - start) / step - EPSILON) + 1.;
    if (test["kind"] == "retraction") return 1. + 0.4 + (end - start) / step - EPSILON;
    return (end - start + 1.) / step; // volumetric
}

// What the app or a project asks for, checked.
json checked(const json &args)
{
    const std::string kind = args.at("kind");
    json              test = {{"kind", kind}, {"slot", args.value("slot", 0)}};
    if (test["slot"].get<int>() < 0) throw std::invalid_argument("Unknown filament");
    if (kind == "flow") {
        test["fine"] = args.value("fine", false);
        return test;
    }
    const double start = args.at("start"), end = args.at("end"), step = args.value("step", TOWER_DEGREES);
    auto         number = [&args](const char *key, double other) {
        const double value = args.value(key, other);
        if (!std::isfinite(value)) throw UserError(tr("Invalid value"));
        return value;
    };
    if (!std::isfinite(start) || !std::isfinite(end) || !std::isfinite(step)) throw UserError(tr("Invalid value"));
    if (kind == "frequency" || kind == "damping" || kind == "cornering") { // something changes little by little, on a tower as it is
        test["start"] = start;
        test["end"]   = end;
        test["model"] = args.value("model", std::string("ringing"));
        if (test["model"] != "ringing" && test["model"] != "fast" && (kind != "cornering" || test["model"] != "corners")) throw std::invalid_argument("Unknown object");
        if (kind == "cornering") {
            if (start < 0. || end <= start) throw UserError(tr("Please input valid values:") + " (0 <= start < end)");
            return test;
        }
        test["shaper"] = args.value("shaper", std::string());
        if (kind == "frequency") {
            const double start_y = number("startY", start), end_y = number("endY", end), damp = number("damp", 0.);
            if (start < 0. || start_y < 0. || end > 500. || end_y > 500. || end <= start || end_y <= start_y)
                throw UserError(tr("Please input valid values:\n(0 < FreqStart < FreqEnd < 500)"));
            if (damp < 0. || damp >= 1.) throw UserError(tr("Please input a valid damping factor (0 < Damping/zeta factor <= 1)"));
            test["startY"] = start_y;
            test["endY"]   = end_y;
            test["damp"]   = damp;
        } else {
            const double x = number("x", 0.), y = number("y", x);
            if (x <= 0. || y <= 0. || x > 500. || y > 500.) throw UserError(tr("Please input valid values:\n(0 < Freq < 500)"));
            if (start < 0. || end > 1. || end <= start) throw UserError(tr("Please input a valid damping factor (0 <= DampingStart < DampingEnd <= 1)"));
            test["x"] = x;
            test["y"] = y;
        }
        return test;
    }
    double room = 0.; // height of the original tower
    if (kind == "temperature") {
        if (start > TOWER_TOP_TEMPERATURE || end < 155. || end > start - TOWER_DEGREES)
            throw UserError(tr("Please input valid values:\nStart temp: <= 500\nEnd temp: >= 155\nStart temp >= End temp + 5"));
        test["start"] = std::round(start / TOWER_DEGREES) * TOWER_DEGREES;
        test["end"]   = std::round(end / TOWER_DEGREES) * TOWER_DEGREES;
        test["step"]  = TOWER_DEGREES;
        return test;
    }
    if (kind == "pressure") {
        room = 60.;
        if (start < 0. || step < 0.001 || end < start + step)
            throw UserError(tr("Please input valid values:\nStart PA: >= 0.0\nEnd PA: > Start PA\nPA step: >= 0.001"));
        const std::string way = args.value("way", std::string("tower"));
        if (way != "tower" && way != "line" && way != "pattern") throw std::invalid_argument("Unknown calibration: " + way);
        test["way"] = way;
    } else if (kind == "vfa") {
        room = 300.;
        if (start <= 10. || step <= 0. || end < start + step) throw UserError(tr("Please input valid values:\nstart > 10\nstep >= 0\nend > start + step"));
    } else if (kind == "retraction" || kind == "volumetric") {
        room = kind == "retraction" ? 80.4 : 280.;
        if (start < 0. || (kind == "volumetric" && start <= 0.) || step <= 0. || end < start + step)
            throw UserError(tr("Please input valid values:\nstart > 0\nstep >= 0\nend > start + step"));
    } else
        throw std::invalid_argument("Unknown calibration: " + kind);
    test["start"] = start;
    test["end"]   = end;
    test["step"]  = step;
    if (!drawn(test) && tower_height(test) > room) throw UserError(tr("Please input valid values:") + " (end - start) / step");
    return test;
}

template<class T> void set(ModelObject *object, const char *key, T *option) { object->config.set_key_value(key, option); }

void common_settings(ModelObject *object)
{
    set(object, "alternate_extra_wall", new ConfigOptionBool(false));
    set(object, "precise_z_height", new ConfigOptionBool(false));
    set(object, "overhang_reverse", new ConfigOptionBool(false));
    set(object, "enable_support", new ConfigOptionBool(false));
    set(object, "seam_slope_type", new ConfigOptionEnum<SeamScarfType>(SeamScarfType::None));
}

void hollow(ModelObject *object, int walls, int bottom)
{
    set(object, "wall_loops", new ConfigOptionInt(walls));
    set(object, "top_shell_layers", new ConfigOptionInt(0));
    set(object, "bottom_shell_layers", new ConfigOptionInt(bottom));
    set(object, "sparse_infill_density", new ConfigOptionPercent(0));
}

void brim(ModelObject *object, BrimType type, double width)
{
    set(object, "brim_type", new ConfigOptionEnum<BrimType>(type));
    set(object, "brim_width", new ConfigOptionFloat(width));
    set(object, "brim_object_gap", new ConfigOptionFloat(0.));
}

bool has_junction_deviation(const DynamicPrintConfig &config)
{
    const auto *flavor = config.option<ConfigOptionEnum<GCodeFlavor>>("gcode_flavor");
    const auto *most   = config.option<ConfigOptionFloats>("machine_max_junction_deviation");
    return flavor != nullptr && flavor->value == gcfMarlinFirmware && most != nullptr && !most->values.empty() && most->values.front() > 0.;
}

// As Tab.cpp of the desktop, without what turns them off.
std::vector<std::string> shapers(const DynamicPrintConfig &config)
{
    const auto *flavor = config.option<ConfigOptionEnum<GCodeFlavor>>("gcode_flavor");
    switch (flavor == nullptr ? gcfMarlinLegacy : flavor->value) {
    case gcfKlipper: return {"Default", "ZV", "MZV", "ZVD", "EI", "2HUMP_EI", "3HUMP_EI"};
    case gcfRepRapFirmware: return {"Default", "MZV", "ZVD", "ZVDD", "ZVDDD", "EI2", "EI3", "DAA"};
    case gcfMarlinFirmware: return {"ZV"};
    default: return {"Default"};
    }
}

// One wall, with nothing that would slow it down: only the vibrations of the printer show.
void single_wall(DynamicPrintConfig &config)
{
    set_all(config, "slow_down_layer_time", 0.);
    config.set_key_value("enable_overhang_speed", new ConfigOptionBool(false));
    config.set_key_value("timelapse_type", new ConfigOptionEnum<TimelapseType>(tlTraditional));
    config.set_key_value("wall_loops", new ConfigOptionInt(1));
    config.set_key_value("top_shell_layers", new ConfigOptionInt(0));
    config.set_key_value("bottom_shell_layers", new ConfigOptionInt(1));
    config.set_key_value("sparse_infill_density", new ConfigOptionPercent(0));
    config.set_key_value("detect_thin_wall", new ConfigOptionBool(false));
}

void resonance_settings(DynamicPrintConfig &config, const json &test)
{
    const bool cornering = test["kind"] == "cornering";
    single_wall(config);
    set_all(config, "slow_down_min_speed", 0.);
    set_all(config, "slow_down_for_layer_cooling", static_cast<unsigned char>(false));
    if (cornering) set_all(config, "filament_max_volumetric_speed", 200.);
    if (const auto *advance = config.option<ConfigOptionBools>("enable_pressure_advance"); advance != nullptr && !advance->get_at(test["slot"].get<size_t>())) {
        set_all(config, "enable_pressure_advance", static_cast<unsigned char>(true));
        set_all(config, "pressure_advance", 0.);
        set_all(config, "adaptive_pressure_advance", static_cast<unsigned char>(false));
    }

    auto at_least = [&config, cornering](const char *key, double value) {
        const auto *now = config.option<ConfigOptionFloats>(key);
        config.set_key_value(key, new ConfigOptionFloats{cornering || now == nullptr || now->values.empty() ? value : std::max(now->values.front(), value)});
    };
    if (has_junction_deviation(config)) {
        at_least("machine_max_junction_deviation", cornering ? test["end"].get<double>() : 0.25);
        config.set_key_value("default_junction_deviation", new ConfigOptionFloat(0.));
    } else {
        const auto  *flavor = config.option<ConfigOptionEnum<GCodeFlavor>>("gcode_flavor");
        const double jerk   = cornering ? test["end"].get<double>() : flavor != nullptr && flavor->value == gcfKlipper ? 5. : 10.;
        at_least("machine_max_jerk_x", jerk);
        at_least("machine_max_jerk_y", jerk);
        config.set_key_value("default_jerk", new ConfigOptionFloat(0.));
    }

    config.set_key_value("input_shaping_emit", new ConfigOptionBool(cornering));
    if (cornering) config.set_key_value("input_shaping_type", new ConfigOptionEnum<InputShaperType>(InputShaperType::Disable));
    if (test["kind"] == "frequency") config.set_key_value("layer_height", new ConfigOptionFloat(0.2));
    config.set_key_value("spiral_mode_smooth", new ConfigOptionBool(false));
    config.set_key_value("bottom_surface_pattern", new ConfigOptionEnum<InfillPattern>(ipRectilinear));
    config.set_key_value("outer_wall_speed", new ConfigOptionFloat(200.));
    const double acceleration = cornering ? 2000. : 20000.;
    config.set_key_value("default_acceleration", new ConfigOptionFloat(acceleration));
    config.set_key_value("outer_wall_acceleration", new ConfigOptionFloat(acceleration));
}

void pattern_settings(DynamicPrintConfig &config, double nozzle, int slot)
{
    const auto no = static_cast<unsigned char>(false);
    for (const char *key : {"filament_retract_when_changing_layer", "filament_wipe", "wipe", "retract_when_changing_layer"}) set_all(config, key, no);

    auto first_of = [&config](std::initializer_list<const char *> keys) {
        double value = 0.;
        for (const char *key : keys)
            if (value == 0.) value = config.opt_float(key);
        return value;
    };
    config.set_key_value("outer_wall_acceleration", new ConfigOptionFloat(first_of({"outer_wall_acceleration", "inner_wall_acceleration", "default_acceleration"})));
    config.set_key_value("print_sequence", new ConfigOptionEnum<PrintSequence>(PrintSequence::ByLayer));
    if (has_junction_deviation(config))
        config.set_key_value("default_junction_deviation", new ConfigOptionFloat(0.));
    else if (config.opt_float("default_jerk") > 0.) {
        const double jerk = first_of({"outer_wall_jerk", "inner_wall_jerk", "default_jerk"});
        for (const char *key : {"default_jerk", "outer_wall_jerk", "inner_wall_jerk", "top_surface_jerk", "infill_jerk", "travel_jerk"})
            config.set_key_value(key, new ConfigOptionFloat(jerk));
    }
    const SuggestedConfigCalibPAPattern suggested;
    for (const auto &[key, value] : suggested.float_pairs) config.set_key_value(key, new ConfigOptionFloat(value));
    for (const auto &[key, value] : suggested.nozzle_ratio_pairs) config.set_key_value(key, new ConfigOptionFloatOrPercent(nozzle * value / 100., false));
    for (const auto &[key, value] : suggested.int_pairs) config.set_key_value(key, new ConfigOptionInt(value));
    config.set_key_value(suggested.brim_pair.first, new ConfigOptionEnum<BrimType>(suggested.brim_pair.second));
    const double speed = CalibPressureAdvance::find_optimal_PA_speed(config, config.get_abs_value("line_width", nozzle), config.opt_float("layer_height"), 0, slot);
    config.set_key_value("outer_wall_speed", new ConfigOptionFloat(speed));
}

// The number at the end of "flowrate_0.01" or "flowrate_m0.01".
double modifier_of(const std::string &name)
{
    const size_t at = name.find('_');
    if (at == std::string::npos) return 0.;
    const bool        minus = name.compare(at + 1, 1, "m") == 0;
    std::istringstream text(name.substr(at + (minus ? 2 : 1)));
    text.imbue(std::locale::classic());
    double value = 0.;
    text >> value;
    return minus ? -value : value;
}
} // namespace

const json *Engine::calibration(const Model &model) const
{
    for (auto it = m_calibrations.rbegin(); it != m_calibrations.rend(); ++it)
        for (const ModelObject *object : model.objects)
            if (it->objects.count(object->id().id) > 0) return &it->request;
    return nullptr;
}

void Engine::follow_calibration(const ModelObject &object, const ModelObject &copy)
{
    for (Calibration &test : m_calibrations)
        if (test.objects.count(object.id().id) > 0) test.objects.insert(copy.id().id);
}

DynamicPrintConfig Engine::full_config() const
{
    DynamicPrintConfig config = m_presets->full_config(false);
    auto               x = new ConfigOptionFloats(), y = new ConfigOptionFloats();
    for (const Plate &plate : m_plates) {
        x->values.push_back(plate.tower.x());
        y->values.push_back(plate.tower.y());
    }
    config.set_key_value("wipe_tower_x", x);
    config.set_key_value("wipe_tower_y", y);
    config.apply(shown().config, true);
    const json *test = calibration();
    if (test == nullptr) return config;

    const std::string kind   = (*test)["kind"];
    const double      nozzle = value_of(config, "nozzle_diameter");
    config.set_key_value("enable_wrapping_detection", new ConfigOptionBool(false));
    config.set_key_value("resonance_avoidance", new ConfigOptionBool(false));
    config.set_key_value("spiral_mode", new ConfigOptionBool(kind == "volumetric" || kind == "vfa" || test->contains("model")));
    if (kind == "temperature") {
        const int start = (*test)["start"].get<int>();
        set_all(config, "nozzle_temperature", start);
        set_all(config, "nozzle_temperature_initial_layer", start);
        config.set_key_value("initial_layer_print_height", new ConfigOptionFloat(nozzle / 2.));
    } else if (kind == "flow") {
        const double layer = nozzle / 2.;
        config.set_key_value("initial_layer_print_height", new ConfigOptionFloat(first_layer(config, layer)));
        config.set_key_value("layer_height", new ConfigOptionFloat(layer));
        config.set_key_value("reduce_crossing_wall", new ConfigOptionBool(true));
        config.set_key_value("max_volumetric_extrusion_rate_slope", new ConfigOptionFloat(0.));
    } else if (kind == "vfa") {
        single_wall(config);
    } else if (test->contains("model")) {
        resonance_settings(config, *test);
    } else if (drawn(*test)) {
        if ((*test)["way"] == "pattern") pattern_settings(config, nozzle, (*test)["slot"].get<int>());
    } else if (kind == "pressure") {
        set_all(config, "slow_down_layer_time", 1.);
        config.set_key_value("max_volumetric_extrusion_rate_slope", new ConfigOptionFloat(0.));
    } else if (kind == "retraction") {
        const double layer = retraction_layer(nozzle);
        allow_layer(config, layer);
        config.set_key_value("use_firmware_retraction", new ConfigOptionBool(false));
        config.set_key_value("initial_layer_print_height", new ConfigOptionFloat(layer));
    } else if (kind == "volumetric") {
        allow_layer(config, nozzle * 0.8);
        set_all(config, "filament_max_volumetric_speed", 200.);
        set_all(config, "slow_down_layer_time", 0.);
        config.set_key_value("timelapse_type", new ConfigOptionEnum<TimelapseType>(tlTraditional));
        config.set_key_value("max_volumetric_extrusion_rate_slope", new ConfigOptionFloat(0.));
    }
    return config;
}

// Tells the G-code writer what to change along the height.
Calib_Params Engine::calibration_params(const DynamicPrintConfig &config) const
{
    Calib_Params params;
    params.start = params.end = params.step = 0.;
    params.print_numbers                    = false;
    params.freqStartX = params.freqEndX = params.freqStartY = params.freqEndY = 0.;
    params.test_model                                                         = 0;
    const json *test                                                          = calibration();
    if (test == nullptr || (*test)["kind"] == "flow") return params;

    const std::string kind = (*test)["kind"];
    params.start           = (*test)["start"];
    params.end             = (*test)["end"];
    params.step            = test->value("step", 0.);
    if (test->contains("model")) {
        const std::string model = (*test)["model"];
        params.test_model       = model == "ringing" ? 0 : model == "fast" ? 1 : 2;
        params.shaper_type      = test->value("shaper", std::string());
        if (kind == "frequency") {
            params.mode       = CalibMode::Calib_Input_shaping_freq;
            params.freqStartX = params.start;
            params.freqEndX   = params.end;
            params.freqStartY = (*test)["startY"];
            params.freqEndY   = (*test)["endY"];
            params.start      = (*test)["damp"];
            params.end        = 0.;
        } else if (kind == "damping") {
            params.mode       = CalibMode::Calib_Input_shaping_damp;
            params.freqStartX = (*test)["x"];
            params.freqStartY = (*test)["y"];
        } else
            params.mode = CalibMode::Calib_Cornering;
        return params;
    }
    params.print_numbers = drawn(*test);
    params.mode          = drawn(*test)            ? ((*test)["way"] == "line" ? CalibMode::Calib_PA_Line : CalibMode::Calib_PA_Pattern) :
                             kind == "vfa"         ? CalibMode::Calib_VFA_Tower :
                             kind == "temperature" ? CalibMode::Calib_Temp_Tower :
                             kind == "pressure"    ? CalibMode::Calib_PA_Tower :
                             kind == "retraction"  ? CalibMode::Calib_Retraction_tower :
                                                     CalibMode::Calib_Vol_speed_Tower;
    if (kind == "volumetric") { // the writer wants speeds
        const double nozzle = value_of(config, "nozzle_diameter");
        const double area   = Flow(float(nozzle * 1.75), float(nozzle * 0.8), float(nozzle)).mm3_per_mm() *
                              value_of(config, "filament_flow_ratio", (*test)["slot"].get<size_t>());
        params.start /= area;
        params.end /= area;
        params.step /= area;
    }
    return params;
}

// The pattern is not made of objects: its lines are written before each slicing, next to the small block that holds its place.
void Engine::draw_pattern(Model &model, const DynamicPrintConfig &config) const
{
    const json *test = calibration(model);
    if (test == nullptr || (*test)["kind"] != "pressure" || (*test)["way"] != "pattern") return;
    const Calib_Params params = calibration_params(config);
    CustomGCode::Info &codes  = model.plates_custom_gcodes[model.curr_plate_index];
    codes                     = CustomGCode::Info();
    const BoundingBoxf bed    = get_extents(config.option<ConfigOptionPoints>("printable_area")->values);
    for (const ModelObject *object : model.objects) {
        if (object->instances.empty() || object->volumes.empty()) continue;
        CalibPressureAdvancePattern pattern(params, config, m_presets->is_bbl_vendor(), *object, Vec3d::Zero());
        const Vec3d                 from = pattern.get_start_offset();
        if (from.x() < bed.min.x() || from.y() < bed.min.y() || from.x() + pattern.print_size_x() > bed.max.x() || from.y() + pattern.print_size_y() > bed.max.y())
            throw UserError(tr("An object is laid over the boundary of plate or exceeds the height limit.\nPlease solve the problem by moving it totally on or off the plate, and confirming that the height is within the build volume."));
        CustomGCode::Info mine = pattern.generate_custom_gcodes(config, m_presets->is_bbl_vendor(), *object, Vec3d::Zero());
        if (codes.gcodes.empty())
            codes = std::move(mine);
        else
            for (size_t i = 0; i < codes.gcodes.size() && i < mine.gcodes.size(); ++i) codes.gcodes[i].extra += mine.gcodes[i].extra;
    }
}

void Engine::adopt_calibration(const std::string &text, int plate, const std::vector<ModelObject *> &objects)
{
    try {
        json saved = json::parse(text);
        if (saved.is_array()) { // one for each plate that has a test
            const auto mine = std::find_if(saved.begin(), saved.end(), [plate](const json &test) { return test.value("plate", 0) == plate; });
            if (mine == saved.end()) return;
            saved = json(*mine);
        }
        json test = checked(saved);
        if (test["slot"].get<size_t>() >= m_presets->filament_presets.size()) test["slot"] = 0;
        if (test["kind"] == "flow") {
            test["flow"]      = saved.at("flow").get<double>();
            test["modifiers"] = saved.at("modifiers").get<std::vector<double>>();
        }
        if (test["kind"] == "cornering") test["deviation"] = saved.value("deviation", false);
        Calibration entry{std::move(test), {}};
        for (const ModelObject *object : objects) entry.objects.insert(object->id().id);
        m_calibrations.push_back(std::move(entry));
    } catch (const std::exception &) {} // not from this app: a plain project
}

// {shapers: the kinds this printer knows, corners: {unit, end, most: before layers may shift}}
json Engine::calibration_choices() const
{
    const DynamicPrintConfig config = m_presets->full_config(false);
    const bool               deviation = has_junction_deviation(config);
    return {{"shapers", shapers(config)},
            {"corners", {{"unit", deviation ? "mm" : "mm/s"}, {"start", deviation ? 0. : 1.}, {"end", deviation ? 0.25 : 15.}, {"most", deviation ? 0.25 : 20.}}}};
}

void Engine::start_calibration(const json &args)
{
    json              test = checked(args);
    const std::string kind = test["kind"], folder = m_resources + "/calibration/", name = args.value("name", kind);
    const size_t      slot = test["slot"];
    if (slot >= m_presets->filament_presets.size()) throw std::invalid_argument("Unknown filament");

    // On a plate of its own. The settings are read once the one before is gone: it had its own.
    if (shown().file || (calibration() == nullptr && !m_model.objects.empty())) {
        add_plate(m_plates.size());
        show_plate(m_plates.size() - 1);
    }
    m_model.clear_objects();
    m_model.plates_custom_gcodes.clear();
    const DynamicPrintConfig config = full_config();
    const double             nozzle = value_of(config, "nozzle_diameter");
    const Vec3d              bed    = m_volume.bounding_volume().size();
    std::vector<ModelObject *> added;

    if (test.contains("shaper")) {
        const std::vector<std::string> known = shapers(config);
        if (test["shaper"] == "") test["shaper"] = known.front();
        if (std::find(known.begin(), known.end(), test["shaper"].get<std::string>()) == known.end()) throw std::invalid_argument("Unknown shaper: " + test["shaper"].get<std::string>());
    }
    if (kind == "cornering" && test["end"].get<double>() > (has_junction_deviation(config) ? 0.3 : 100.))
        throw UserError(tr("Please input valid values:") + (has_junction_deviation(config) ? " (0 - 0.3)" : " (0 - 100)"));

    const Vec2d plate = get_extents(config.option<ConfigOptionPoints>("printable_area")->values).size();
    if (kind == "cornering") test["deviation"] = has_junction_deviation(config);
    if (test.value("way", "") == "line" && ((test["end"].get<double>() - test["start"].get<double>()) / test["step"].get<double>() + 1.) * 3.5 > plate.y() - 10.)
        throw UserError("too-many-lines"); // the desktop leaves the last ones out

    if (test.value("way", "") == "pattern") {
        // A block of 5 mm in the corner of the pattern, for the slicer to have something to print.
        m_calibrations.push_back({test, {}});
        ModelObject *object = m_model.add_object();
        object->name        = name;
        object->add_volume(TriangleMesh(make_cube(5., 5., 1.)))->name = name;
        object->add_instance();
        m_calibrations.back().objects.insert(object->id().id);
        const DynamicPrintConfig          all    = full_config();
        const Calib_Params                params = calibration_params(all);
        const CalibPressureAdvancePattern pattern(params, all, m_presets->is_bbl_vendor(), *object, Vec3d::Zero());
        m_calibrations.pop_back();
        if (pattern.print_size_x() > plate.x() - 10. || pattern.print_size_y() > plate.y() - 10.) throw UserError("too-many-lines");
        object->clear_volumes();
        object->add_volume(TriangleMesh(make_cube(pattern.handle_xy_size(), pattern.handle_xy_size(), pattern.max_layer_z())))->name = name;
        object->center_around_origin();
        const Vec2d center = m_volume.bed_center();
        object->instances.front()->set_offset(Vec3d(center.x(), center.y(), 0.) + pattern.handle_pos_offset());
        to_bed(*object);
        added.push_back(object);
    } else if (kind == "flow") {
        const bool fine   = test["fine"];
        Model      loaded = Model::read_from_file(folder + (fine ? "flow-fine.3mf" : "flow.3mf"), nullptr, nullptr, LoadStrategy::LoadModel);
        // Drawn for a 0.4 nozzle, ten layers high.
        const double        layer = nozzle / 2., wide = nozzle / 0.6 > 1.2 ? nozzle / 0.6 : 1.;
        const double        high  = (first_layer(config, layer) + 9. * layer) / 2.;
        const double        flow  = value_of(config, "filament_flow_ratio", slot);
        const double        most  = value_of(config, "filament_max_volumetric_speed", slot) /
                                    (Flow(float(nozzle * 1.2), float(layer), float(nozzle)).mm3_per_mm() * (flow + (fine ? 0.035 : 0.05)) / flow);
        const BoundingBoxf3 box   = loaded.bounding_box_exact();
        std::vector<double> modifiers;
        for (const ModelObject *source : loaded.objects) {
            ModelObject *object   = m_model.add_object(*source);
            const double modifier = modifier_of(source->name);
            modifiers.push_back(modifier);
            for (ModelInstance *instance : object->instances) {
                const Vec3d from = instance->get_offset() - box.center();
                instance->set_scaling_factor(instance->get_scaling_factor().cwiseProduct(Vec3d(wide, wide, high)));
                instance->set_offset(Vec3d(m_volume.bed_center().x() + from.x() * wide, m_volume.bed_center().y() + from.y() * wide, 0.));
            }
            object->invalidate_bounding_box();
            to_bed(*object);
            std::ostringstream label;
            label.imbue(std::locale::classic());
            label << name << (modifier > 0 ? " +" : " ") << modifier;
            object->name = label.str();
            common_settings(object);
            set(object, "wall_loops", new ConfigOptionInt(1));
            set(object, "only_one_wall_top", new ConfigOptionBool(true));
            set(object, "thick_internal_bridges", new ConfigOptionBool(false));
            set(object, "enable_extra_bridge_layer", new ConfigOptionEnum<EnableExtraBridgeLayer>(eblDisabled));
            set(object, "internal_bridge_density", new ConfigOptionPercent(100));
            set(object, "sparse_infill_density", new ConfigOptionPercent(35));
            set(object, "min_width_top_surface", new ConfigOptionFloatOrPercent(100, true));
            set(object, "bottom_shell_layers", new ConfigOptionInt(2));
            set(object, "top_shell_layers", new ConfigOptionInt(5));
            set(object, "top_shell_thickness", new ConfigOptionFloat(0));
            set(object, "bottom_shell_thickness", new ConfigOptionFloat(0));
            set(object, "detect_thin_wall", new ConfigOptionBool(true));
            set(object, "filter_out_gap_fill", new ConfigOptionFloat(0));
            set(object, "sparse_infill_pattern", new ConfigOptionEnum<InfillPattern>(ipRectilinear));
            set(object, "top_surface_line_width", new ConfigOptionFloatOrPercent(nozzle * 1.2, false));
            set(object, "internal_solid_infill_line_width", new ConfigOptionFloatOrPercent(nozzle * 1.2, false));
            set(object, "top_surface_pattern", new ConfigOptionEnum<InfillPattern>(ipArchimedeanChords));
            set(object, "top_solid_infill_flow_ratio", new ConfigOptionFloat(1.));
            set(object, "infill_direction", new ConfigOptionFloat(45));
            set(object, "solid_infill_direction", new ConfigOptionFloat(135));
            set(object, "align_infill_direction_to_model", new ConfigOptionBool(true));
            set(object, "ironing_type", new ConfigOptionEnum<IroningType>(IroningType::NoIroning));
            set(object, "internal_solid_infill_speed", new ConfigOptionFloat(std::floor(std::min(config.opt_float("internal_solid_infill_speed"), most))));
            set(object, "top_surface_speed", new ConfigOptionFloat(std::floor(std::min(config.opt_float("top_surface_speed"), most))));
            set(object, "gap_fill_target", new ConfigOptionEnum<GapFillTarget>(GapFillTarget::gftNowhere));
            set(object, "calib_flowrate_topinfill_special_order", new ConfigOptionBool(true));
            set(object, "print_flow_ratio", new ConfigOptionFloat((flow + modifier) / flow));
            added.push_back(object);
        }
        std::sort(modifiers.begin(), modifiers.end());
        test["flow"]      = flow;
        test["modifiers"] = modifiers;
    } else {
        indexed_triangle_set mesh = read_mesh(folder + (test.contains("model") ? test["model"].get<std::string>() : drawn(test) ? "line" : kind) + ".mesh");
        if (kind == "temperature") { // one block for each 5 degrees, 500 at the bottom
            keep_below(mesh, (std::round((TOWER_TOP_TEMPERATURE - test["end"].get<double>()) / TOWER_DEGREES) + 1.) * TOWER_BLOCK - EPSILON);
            keep_above(mesh, std::round((TOWER_TOP_TEMPERATURE - test["start"].get<double>()) / TOWER_DEGREES) * TOWER_BLOCK + EPSILON);
        } else if (!test.contains("model") && !drawn(test))
            keep_below(mesh, tower_height(test));
        TriangleMesh tower(std::move(mesh));
        if (kind == "temperature") tower.scale(float(nozzle / 0.4));
        if (const double width = tower.bounding_box().size().x(); kind == "volumetric" && bed.x() - 10. < width)
            tower.scale(Vec3f(float((bed.x() - 10.) / width), 1.f, 1.f));
        ModelObject *object = m_model.add_object();
        object->name        = name;
        object->add_volume(std::move(tower))->name = name;
        common_settings(object);
        if (kind == "temperature") {
            set(object, "layer_height", new ConfigOptionFloat(nozzle / 2.));
            brim(object, btOuterOnly, 5.);
        } else if (kind == "vfa" || test.contains("model")) {
            brim(object, btOuterOnly, 3.);
        } else if (drawn(test)) {
            // Only lines are printed, on the first layer: the object shows where.
        } else if (kind == "pressure") {
            const double speed = CalibPressureAdvance::find_optimal_PA_speed(config, config.get_abs_value("line_width", nozzle), config.opt_float("layer_height"), 0, int(slot));
            set(object, "outer_wall_speed", new ConfigOptionFloat(speed));
            set(object, "inner_wall_speed", new ConfigOptionFloat(speed));
            set(object, "seam_position", new ConfigOptionEnum<SeamPosition>(spRear));
            hollow(object, 2, 0);
            brim(object, btEar, 6.);
            set(object, "brim_ears_max_angle", new ConfigOptionFloat(135.));
        } else if (kind == "retraction") {
            set(object, "layer_height", new ConfigOptionFloat(retraction_layer(nozzle)));
            set(object, "seam_position", new ConfigOptionEnum<SeamPosition>(spAligned));
            set(object, "wall_sequence", new ConfigOptionEnum<WallSequence>(WallSequence::InnerOuter));
            hollow(object, 2, 3);
        } else {
            set(object, "enable_overhang_speed", new ConfigOptionBool(false));
            set(object, "outer_wall_line_width", new ConfigOptionFloatOrPercent(nozzle * 1.75, false));
            set(object, "layer_height", new ConfigOptionFloat(nozzle * 0.8));
            hollow(object, 1, 0);
            brim(object, btOuterAndInner, 5.);
        }
        added.push_back(object);
    }
    Calibration entry{std::move(test), {}};
    for (ModelObject *object : added) {
        object->config.set("extruder", int(slot) + 1);
        entry.objects.insert(object->id().id);
    }
    place_new(added);
    update_volume_states();
    for (const ModelObject *object : added)
        for (const ModelInstance *instance : object->instances)
            if (instance->print_volume_state != ModelInstancePVS_Inside) throw UserError(tr("An object is laid over the boundary of plate or exceeds the height limit.\nPlease solve the problem by moving it totally on or off the plate, and confirming that the height is within the build volume."));
    if (m_calibrations.size() >= 500) m_calibrations.erase(m_calibrations.begin());
    m_calibrations.push_back(std::move(entry));
}
} // namespace sc
