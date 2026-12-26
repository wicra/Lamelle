// The plates of a project. The desktop lays them out side by side; here one is shown at a time, always at the same place, and
// the others wait. Each has its objects, the place of its prime tower, its G-code, and a few settings of its own.
#include "archive.hpp"
#include "util.hpp"

#include <sstream>

#include <boost/algorithm/string.hpp>
#include <boost/filesystem.hpp>
#include <boost/property_tree/ptree.hpp>
#include <boost/property_tree/xml_parser.hpp>

#include "libslic3r/ParameterUtils.hpp"

namespace fs = boost::filesystem;

namespace sc {
namespace {
constexpr size_t MAX_PLATES = 36; // PartPlateList::MAX_PLATES_COUNT

// The gap between two plates of the desktop, as a part of their size: LOGICAL_PART_PLATE_GAP in PartPlate.cpp.
constexpr double PLATE_GAP = 1. / 5.;

constexpr const char *FIRST_LAYER = "first_layer_print_sequence", *OTHER_LAYERS = "other_layers_print_sequence", *OTHER_LAYERS_COUNT = "other_layers_print_sequence_nums";

// Filaments one after the other: each of them once, those left out at the end.
std::vector<int> whole_order(const std::vector<int> &wish, int count)
{
    std::vector<int> order;
    auto             add = [&](int filament) {
        if (filament >= 1 && filament <= count && std::find(order.begin(), order.end(), filament) == order.end()) order.push_back(filament);
    };
    for (int filament : wish) add(filament);
    for (int filament = 1; filament <= count; ++filament) add(filament);
    return order;
}

std::vector<LayerPrintSequence> other_layers(const DynamicPrintConfig &config)
{
    const auto *orders = config.option<ConfigOptionInts>(OTHER_LAYERS);
    const auto *count  = config.option<ConfigOptionInt>(OTHER_LAYERS_COUNT);
    if (orders == nullptr || count == nullptr || count->value < 1) return {};
    const size_t each = orders->values.size() / size_t(count->value); // two layers, then the filaments
    return each < 3 || each * size_t(count->value) != orders->values.size() ? std::vector<LayerPrintSequence>() : get_other_layers_print_sequence(count->value, orders->values);
}

void set_other_layers(DynamicPrintConfig &config, const std::vector<LayerPrintSequence> &orders)
{
    int              count = 0;
    std::vector<int> flat;
    get_other_layers_print_sequence(orders, count, flat);
    config.erase(OTHER_LAYERS);
    config.erase(OTHER_LAYERS_COUNT);
    if (count == 0) return;
    config.set_key_value(OTHER_LAYERS, new ConfigOptionInts(flat));
    config.set_key_value(OTHER_LAYERS_COUNT, new ConfigOptionInt(count));
}

json own_settings(const DynamicPrintConfig &config)
{
    json own = json::object();
    for (const char *key : {"curr_bed_type", "print_sequence", "spiral_mode"})
        if (const ConfigOption *option = config.option(key)) own[key] = option->serialize();
    if (const auto *order = config.option<ConfigOptionInts>(FIRST_LAYER)) own[FIRST_LAYER] = order->values;
    if (const auto orders = other_layers(config); !orders.empty()) {
        json list = json::array();
        for (const auto &[layers, order] : orders) list.push_back({{"from", layers.first}, {"to", layers.second}, {"order", order}});
        own[OTHER_LAYERS] = std::move(list);
    }
    return own;
}
} // namespace

// What a single plate can change: the plate settings of the desktop.
bool of_plate(const std::string &key)
{
    return key == "curr_bed_type" || key == "print_sequence" || key == "spiral_mode" || key == FIRST_LAYER || key == OTHER_LAYERS || key == OTHER_LAYERS_COUNT;
}

// ---- The plates of a file ----------------------------------------------------------------------

PlateGrid::PlateGrid(const BoundingBoxf &bed, int count) : bed(bed), count(count), across(int(std::ceil(std::sqrt(double(count)) - 1e-6))), down((count + across - 1) / across)
{
    // The desktop keeps the size of its plates in whole millimetres.
    stride = Vec2d(std::floor(bed.size().x() + 1e-3), std::floor(bed.size().y() + 1e-3)) * (1. + PLATE_GAP);
}

Vec3d PlateGrid::origin(int plate) const { return {(plate % across) * stride.x(), -(plate / across) * stride.y(), 0.}; }

Vec3d PlateGrid::origin(int plate, const Vec3d &point) const
{
    const Vec2d gap    = (stride - bed.size()) / 2.;
    int         column = plate % across, row = plate / across;
    if (point.x() < bed.min.x() - gap.x()) column = 0;
    if (point.x() > bed.max.x() + gap.x()) column = across - 1;
    if (point.y() > bed.max.y() + gap.y()) row = 0;
    if (point.y() < bed.min.y() - gap.y()) row = down - 1;
    return {column * stride.x(), -row * stride.y(), 0.};
}

int PlateGrid::plate_at(const Vec3d &point) const
{
    const Vec2d gap    = stride - bed.size();
    const int   column = int(std::floor((point.x() - bed.min.x() + gap.x() / 2.) / stride.x()));
    const int   row    = int(std::floor((bed.max.y() + gap.y() / 2. - point.y()) / stride.y()));
    const int   plate  = row * across + column;
    return column < 0 || column >= across || row < 0 || plate >= count ? -1 : plate;
}

// The plates of a 3MF file that hold something: [{index, name, objects, picture?, gcode?}]. Quick: the models are not read.
// gcode: the plate has no objects but is already sliced. The number of the file in the archive, for zip.extract.
json file_plates(const std::string &path, const std::string &folder)
{
    json    plates = json::array();
    Archive archive(path);
    if (!archive) return plates;
    std::map<std::string, unsigned> sliced;
    for (const Archive::Entry &entry : archive.files())
        if (boost::iends_with(entry.path, ".gcode")) sliced[entry.path] = entry.index;
    const std::string settings = archive.text("Metadata/model_settings.config");
    if (settings.empty()) return plates;
    boost::property_tree::ptree tree;
    try {
        std::istringstream stream(settings);
        boost::property_tree::read_xml(stream, tree);
    } catch (const boost::property_tree::ptree_error &) {
        return plates;
    }
    if (tree.count("config") == 0) return plates;
    for (const auto &[tag, plate] : tree.get_child("config")) {
        if (tag != "plate") continue;
        int         index = 0, objects = 0;
        std::string name, picture, gcode;
        for (const auto &[kind, item] : plate) {
            if (kind == "model_instance") ++objects;
            if (kind != "metadata") continue;
            const std::string key = item.get("<xmlattr>.key", ""), value = item.get("<xmlattr>.value", "");
            if (key == "plater_id") index = std::atoi(value.c_str()) - 1;
            else if (key == "plater_name") name = value;
            else if (key == "thumbnail_file") picture = value;
            else if (key == "gcode_file") gcode = boost::trim_left_copy_if(value, boost::is_any_of("/"));
        }
        const auto file = objects == 0 ? sliced.find(gcode) : sliced.end();
        if ((objects == 0 && file == sliced.end()) || index < 0) continue;
        json found = {{"index", index}, {"name", name}, {"objects", objects}};
        if (file != sliced.end()) found["gcode"] = file->second;
        if (const std::string image = picture.empty() || folder.empty() ? std::string() : archive.text(picture); !image.empty()) {
            const std::string target = folder + "/plate-" + std::to_string(index) + ".png";
            fs::ofstream(target, std::ios::binary | std::ios::trunc).write(image.data(), std::streamsize(image.size()));
            found["picture"] = target;
        }
        plates.push_back(std::move(found));
    }
    return plates;
}

// What stands on each plate of a file, brought back to the place of the first, then what stands on none.
std::vector<Model> split_plates(const Model &model, const PlateDataPtrs &plates, const DynamicPrintConfig &config)
{
    const int                          count = int(plates.size());
    const auto                        *area  = config.option<ConfigOptionPoints>("printable_area");
    const bool                         known = area != nullptr && !area->values.empty();
    const PlateGrid                    grid(known ? BoundingBoxf(area->values) : BoundingBoxf(), count);
    std::map<std::pair<int, int>, int> beside; // what this app says of what lies beside its plate
    std::map<size_t, int>              listed; // what the desktop says, but of one copy of each object only
    if (model.model_info)
        if (const auto item = model.model_info->metadata_items.find(BESIDE_KEY); item != model.model_info->metadata_items.end())
            try {
                for (const json &told : json::parse(item->second)) beside[{told.at(0), told.at(1)}] = told.at(2);
            } catch (const json::exception &) {}
    for (int plate = 0; plate < count; ++plate)
        for (const auto &[object, copy] : plates[size_t(plate)]->obj_inst_map)
            if (copy.second > 0) listed.emplace(size_t(copy.second), plate);

    struct Place
    {
        int   plate = -1;
        Vec3d back  = Vec3d::Zero();
    };
    auto place_of = [&](int o, int i) {
        const ModelObject   &object   = *model.objects[size_t(o)];
        const ModelInstance &instance = *object.instances[size_t(i)];
        const Vec3d          center   = object.instance_bounding_box(size_t(i)).center();
        Place                place;
        if (known) place.plate = grid.plate_at(center);
        if (place.plate >= 0) {
            place.back = grid.origin(place.plate);
            return place;
        }
        if (const auto told = beside.find({o, i}); told != beside.end()) place.plate = told->second;
        else if (const auto found = listed.find(instance.loaded_id); found != listed.end()) place.plate = found->second;
        if (place.plate < 0 || place.plate >= count) return Place();
        if (known) place.back = grid.origin(place.plate, center - grid.origin(place.plate));
        return place;
    };
    std::vector<std::vector<Place>> places;
    for (int o = 0; o < int(model.objects.size()); ++o) {
        places.emplace_back();
        for (int i = 0; i < int(model.objects[size_t(o)]->instances.size()); ++i) places.back().push_back(place_of(o, i));
    }

    std::vector<Model> parts;
    for (int plate = 0; plate <= count; ++plate) {
        Model part = model;
        for (size_t o = part.objects.size(); o-- > 0;) {
            ModelObject *object = part.objects[o];
            for (size_t i = object->instances.size(); i-- > 0;) {
                ModelInstance *instance = object->instances[i];
                if (places[o][i].plate != (plate == count ? -1 : plate)) object->delete_instance(i);
                else instance->set_offset(instance->get_offset() - places[o][i].back);
            }
            if (object->instances.empty()) part.delete_object(o);
            else object->invalidate_bounding_box();
        }
        parts.push_back(std::move(part));
    }
    return parts;
}

// What a file says of one of its plates.
DynamicPrintConfig plate_settings(const PlateData &plate)
{
    DynamicPrintConfig own;
    for (const std::string &key : plate.config.keys())
        if (of_plate(key)) own.set_key_value(key, plate.config.option(key)->clone());
    if (own.has("print_sequence") && own.opt_enum<PrintSequence>("print_sequence") == PrintSequence::ByDefault) own.erase("print_sequence");
    if (const auto *order = own.option<ConfigOptionInts>(FIRST_LAYER); order != nullptr && (order->values.empty() || order->values.front() < 1)) own.erase(FIRST_LAYER);
    set_other_layers(own, other_layers(own));
    return own;
}

// ---- The plates of the project -----------------------------------------------------------------

size_t Engine::plate_index(size_t id) const
{
    for (size_t i = 0; i < m_plates.size(); ++i)
        if (m_plates[i].id == id) return i;
    throw UserError(tr("This plate is no longer there."));
}

size_t Engine::plate_of(const json &args) const
{
    const size_t plate = args.value("plate", m_plate);
    if (plate >= m_plates.size()) throw UserError(tr("This plate is no longer there."));
    return plate;
}

bool Engine::empty_project() const
{
    for (size_t i = 0; i < m_plates.size(); ++i)
        if (m_plates[i].file || !model_of(i).objects.empty()) return false;
    return true;
}

bool Engine::blank(size_t index) const
{
    const Plate &plate = m_plates[index];
    return !plate.file && !plate.locked && plate.name.empty() && plate.config.empty() && model_of(index).objects.empty();
}

void Engine::show_plate(size_t plate)
{
    if (plate == m_plate) return;
    update_volume_states(); // how it is seen in the list of plates
    auto left     = std::make_shared<Model>(std::move(m_model));
    m_model       = *m_plates.at(plate).model;
    shown().model = std::move(left);
    m_plate       = plate;
    shown().model = nullptr;
}

void Engine::add_plate(size_t at)
{
    if (m_plates.size() >= MAX_PLATES) throw UserError("too-many-plates");
    Plate plate;
    plate.id    = ++m_plate_ids;
    plate.model = std::make_shared<const Model>();
    touch(plate);
    m_plates.insert(m_plates.begin() + long(at), std::move(plate));
    if (at <= m_plate) ++m_plate;
}

void Engine::delete_plate(size_t plate)
{
    if (m_plates.size() == 1) return start_over();
    if (plate == m_plate) show_plate(plate + 1 < m_plates.size() ? plate + 1 : plate - 1);
    m_plates.erase(m_plates.begin() + long(plate));
    if (plate < m_plate) --m_plate;
}

void Engine::start_over()
{
    Plate plate;
    plate.id = ++m_plate_ids;
    touch(plate);
    m_plates = {plate};
    m_plate  = 0;
    m_model  = Model();
}

void Engine::duplicate_plate(size_t plate)
{
    Model copy;
    for (const ModelObject *object : model_of(plate).objects) follow_calibration(*object, *copy.add_object(*object));
    copy.plates_custom_gcodes = model_of(plate).plates_custom_gcodes;
    add_plate(plate + 1);
    Plate &source = m_plates[plate], &added = m_plates[plate + 1];
    added.config = source.config;
    added.tower  = source.tower;
    added.file   = source.file;
    added.model  = std::make_shared<const Model>(std::move(copy));
}

void Engine::each_plate(const std::function<bool(Model &)> &action)
{
    for (size_t i = 0; i < m_plates.size(); ++i) {
        if (i == m_plate) {
            if (action(m_model)) touch(shown());
            continue;
        }
        // Shared with what can be undone: only a copy may change.
        auto model = std::make_shared<Model>(*m_plates[i].model);
        if (!action(*model)) continue;
        m_plates[i].model = std::move(model);
        touch(m_plates[i]);
    }
}

// ---- What moves from one to another ------------------------------------------------------------

Model Engine::take_away(const std::vector<ModelInstance *> &instances)
{
    const std::set<const ModelInstance *> leaving(instances.begin(), instances.end());
    Model                                 taken;
    for (ModelObject *object : ModelObjectPtrs(m_model.objects)) {
        const auto count = std::count_if(object->instances.begin(), object->instances.end(), [&](const ModelInstance *i) { return leaving.count(i) != 0; });
        if (count == 0) continue;
        if (size_t(count) == object->instances.size()) { // the object itself, so that a test print is still known
            m_model.objects.erase(std::find(m_model.objects.begin(), m_model.objects.end(), object));
            taken.objects.push_back(object);
            continue;
        }
        ModelObject *copy = taken.add_object(*object);
        follow_calibration(*object, *copy);
        for (size_t i = object->instances.size(); i-- > 0;) (leaving.count(object->instances[i]) != 0 ? object : copy)->delete_instance(i);
        object->invalidate_bounding_box();
        copy->invalidate_bounding_box();
    }
    Model result;
    result = std::move(taken); // this also tells the objects whose they are
    return result;
}

std::vector<ModelObject *> Engine::bring(Model from)
{
    Model        all   = std::move(m_model);
    const size_t first = all.objects.size();
    all.objects.insert(all.objects.end(), from.objects.begin(), from.objects.end());
    from.objects.clear();
    m_model = std::move(all); // this also tells the objects whose they are
    const std::vector<ModelObject *> added(m_model.objects.begin() + long(first), m_model.objects.end());
    follow_plate(added);
    return added;
}

// Puts these on the next plates, as many as it takes, and shows the last one.
void Engine::spill(const std::vector<ModelInstance *> &instances, std::vector<size_t> plates, bool rotate, double distance)
{
    std::vector<ModelInstance *> left = instances;
    while (!left.empty()) {
        if (plates.empty() && m_plates.size() >= MAX_PLATES) return put_aside(left);
        Model rest = take_away(left);
        touch(shown());
        if (plates.empty()) {
            add_plate(m_plate + 1);
            show_plate(m_plate + 1);
        } else {
            show_plate(plate_index(plates.front()));
            plates.erase(plates.begin());
        }
        bring(std::move(rest));
        touch(shown());
        left = arrange(rotate, distance);
    }
}

void Engine::arrange_on(std::vector<size_t> plates, bool rotate, double distance)
{
    const size_t                       here = shown().id;
    const std::vector<ModelInstance *> left = arrange(rotate, distance);
    if (left.empty()) return;
    spill(left, std::move(plates), rotate, distance);
    show_plate(plate_index(here));
    if (m_note.empty()) m_note = "spilled";
}

// Without a plate: on a new one, after all the others.
void Engine::move_to_plate(const std::vector<ModelInstance *> &instances, std::optional<size_t> plate)
{
    if (instances.empty() || plate == m_plate) return;
    if (plate && m_plates[*plate].file) throw UserError("gcode-plate");
    const size_t here  = shown().id;
    Model        moved = take_away(instances);
    if (!plate) {
        plate = m_plates.size();
        add_plate(*plate);
    }
    show_plate(*plate);
    const bool                   alone = m_model.objects.empty();
    std::vector<ModelInstance *> moving;
    for (ModelObject *object : bring(std::move(moved))) moving.insert(moving.end(), object->instances.begin(), object->instances.end());
    // On an empty plate, they stay where they were on the other one.
    update_volume_states();
    if (!alone || std::any_of(moving.begin(), moving.end(), [](const ModelInstance *i) { return i->print_volume_state != ModelInstancePVS_Inside; }))
        if (!place(moving).empty()) throw UserError("no-room");
    touch(shown());
    show_plate(plate_index(here));
}

// Every object on as few plates as possible. A plate that is locked, or that prints in its own way, stays as it is.
void Engine::arrange_all(bool rotate, double distance)
{
    const size_t        here = shown().id;
    std::vector<size_t> plates;
    for (const Plate &plate : m_plates)
        if (!plate.locked && plate.config.empty() && !plate.file) plates.push_back(plate.id);
    if (plates.empty()) throw UserError("locked-plate");

    std::vector<Model> taken;
    for (size_t id : plates) {
        show_plate(plate_index(id));
        std::vector<ModelInstance *> moving; // what will not be printed stays where it was put
        for (ModelInstance *instance : instances_of(json::object()))
            if (instance->printable) moving.push_back(instance);
        taken.push_back(take_away(moving));
        touch(shown());
    }
    show_plate(plate_index(plates.front()));
    for (Model &model : taken) bring(std::move(model));
    arrange_on({plates.begin() + 1, plates.end()}, rotate, distance);
    if (m_note == "spilled") m_note.clear();

    for (size_t i = m_plates.size(); i-- > 0;) // those that are not needed any more
        if (m_plates.size() > 1 && std::find(plates.begin(), plates.end(), m_plates[i].id) != plates.end() && model_of(i).objects.empty() && m_plates[i].name.empty())
            delete_plate(i);
    for (size_t i = 0; i < m_plates.size(); ++i)
        if (m_plates[i].id == here) return show_plate(i);
}

// ---- Their own settings ------------------------------------------------------------------------

DynamicPrintConfig Engine::plate_config() const
{
    DynamicPrintConfig config = m_presets->prints.get_edited_preset().config;
    config.apply(shown().config, true);
    return config;
}

// Null: the one of the project again. The orders of filaments are lists of their numbers, from 1:
// first_layer_print_sequence: [...], other_layers_print_sequence: [{from, to, order: [...]}]
void Engine::set_plate_option(size_t index, const std::string &key, const json &value)
{
    if (!of_plate(key) || key == OTHER_LAYERS_COUNT) throw std::invalid_argument("Unknown option: " + key);
    if (m_plates[index].file) throw UserError("gcode-plate");
    const int           count  = int(m_presets->filament_presets.size());
    DynamicPrintConfig &config = m_plates[index].config;
    if (key == OTHER_LAYERS) {
        std::vector<LayerPrintSequence> orders;
        for (const json &item : value.is_null() ? json::array() : value) {
            const int from = std::max(2, item.at("from").get<int>()), to = item.at("to");
            if (to < from) throw UserError(tr("Invalid value"));
            orders.push_back({{from, to}, whole_order(item.at("order").get<std::vector<int>>(), count)});
        }
        set_other_layers(config, orders);
    } else if (value.is_null())
        config.erase(key);
    else if (key == FIRST_LAYER)
        config.set_key_value(key, new ConfigOptionInts(whole_order(value.get<std::vector<int>>(), count)));
    else
        assign_option(config, key, value);
    if (key == "spiral_mode") {
        const size_t here = m_plate;
        show_plate(index);
        follow_plate(m_model.objects);
        touch(shown());
        show_plate(here);
    }
}

// On a plate that prints vases: a single wall, neither supports nor infill. PartPlate::set_vase_mode_related_object_config().
void Engine::follow_plate(const std::vector<ModelObject *> &objects)
{
    if (!shown().config.has("spiral_mode") || !shown().config.opt_bool("spiral_mode")) return;
    DynamicPrintConfig vase;
    vase.set_key_value("wall_loops", new ConfigOptionInt(1));
    vase.set_key_value("top_shell_layers", new ConfigOptionInt(0));
    vase.set_key_value("sparse_infill_density", new ConfigOptionPercent(0));
    vase.set_key_value("enable_support", new ConfigOptionBool(false));
    vase.set_key_value("enforce_support_layers", new ConfigOptionInt(0));
    vase.set_key_value("detect_thin_wall", new ConfigOptionBool(false));
    vase.set_key_value("timelapse_type", new ConfigOptionEnum<TimelapseType>(tlTraditional));
    vase.set_key_value("overhang_reverse", new ConfigOptionBool(false));
    const std::vector<std::string> others = m_presets->prints.get_edited_preset().config.diff(vase);
    for (ModelObject *object : objects) {
        for (const std::string &key : others) object->config.set_key_value(key, vase.option(key)->clone());
        for (const std::string &key : object->config.get().diff(vase)) object->config.set_key_value(key, vase.option(key)->clone());
    }
}

void Engine::follow_filaments(DynamicPrintConfig &plate, int count, int gone) const
{
    auto follow = [&](std::vector<int> order) {
        order.erase(std::remove(order.begin(), order.end(), gone), order.end());
        for (int &filament : order)
            if (gone > 0 && filament > gone) --filament;
        return whole_order(order, count);
    };
    if (auto *order = plate.option<ConfigOptionInts>(FIRST_LAYER)) order->values = follow(order->values);
    if (auto orders = other_layers(plate); !orders.empty()) {
        for (auto &[layers, order] : orders) order = follow(order);
        set_other_layers(plate, orders);
    }
}

// ---- What the app shows of them ----------------------------------------------------------------

// [{id, name, objects, locked, config, file: the name of a G-code or null, result: null, or {fresh, time, grams}}]
json Engine::plates_state() const
{
    json              list   = json::array();
    const std::string common = m_results.empty() ? std::string() : settings_text();
    for (size_t i = 0; i < m_plates.size(); ++i) {
        const Plate &plate   = m_plates[i];
        size_t       objects = 0;
        for (const ModelObject *object : model_of(i).objects) objects += object->instances.size();
        json item = {{"id", plate.id}, {"name", plate.name}, {"objects", objects}, {"locked", plate.locked}, {"config", own_settings(plate.config)},
                     {"file", nullptr}, {"result", nullptr}};
        if (plate.file) item["file"] = {{"name", plate.file->summary["name"]}, {"path", plate.file->gcode_path}};
        if (const auto result = result_of(i))
            item["result"] = {{"fresh", plate.file || (result->revision == plate.revision && result->settings == settings_stamp(i, common))},
                              {"time", result->summary["time"]}, {"grams", result->summary["grams"]}};
        list.push_back(std::move(item));
    }
    return list;
}

Engine::Picture &Engine::picture_of(size_t index)
{
    const Plate           &plate   = m_plates[index];
    Picture               &picture = m_pictures[plate.id];
    std::vector<ColorRGBA> colors  = palette();
    if (picture.revision != plate.revision || picture.palette != colors) {
        const View::Shot shot = view.prepare(scene_volumes(model_of(index)), colors);
        ThumbnailData    now  = view.thumbnail(PLATE_PICTURE, PLATE_PICTURE, &shot, false);
        // Nobody sees the app, which saves the project now or never: the last picture will do.
        if (!now.is_valid() && !shot.volumes.empty() && view.paused()) return picture;
        picture = {plate.revision, colors, std::move(now), {}};
    }
    return picture;
}

// One file for each plate, whose name changes with what it shows. Empty text for an empty plate.
json Engine::plate_pictures(const std::string &folder)
{
    fs::create_directories(folder);
    json                  paths = json::array();
    std::set<std::string> kept;
    for (size_t i = 0; i < m_plates.size(); ++i) {
        if (m_plates[i].file) {
            paths.push_back(m_plates[i].file->picture);
            continue;
        }
        Picture &picture = picture_of(i);
        if (picture.path.empty() && picture.image.is_valid()) {
            const std::string path = folder + "/plate-" + std::to_string(++m_pictures_made) + ".png";
            if (write_png(picture.image, path)) picture.path = path;
        }
        kept.insert(picture.path);
        paths.push_back(picture.path);
    }
    std::vector<fs::path> old;
    for (const auto &file : fs::directory_iterator(folder))
        if (kept.count(folder + "/" + file.path().filename().string()) == 0) old.push_back(file.path());
    boost::system::error_code ignored;
    for (const fs::path &file : old) fs::remove(file, ignored);
    return paths;
}

void Engine::register_plates()
{
    // Of a file, before opening it: {path, folder for the pictures}
    m_methods["file.plates"] = [](const json &a) { return file_plates(a.at("path"), a.value("folder", std::string())); };

    // Shows another plate. Nothing changes, so there is nothing to undo.
    m_methods["plate.select"] = [this](const json &a) {
        const size_t plate = plate_of(a);
        end_paint(true);
        set_overlay(nullptr);
        view.set_selection({});
        show_plate(plate);
        json result = scene();
        sync_view();
        return result;
    };
    // The new one is shown.
    m_methods["plate.add"] = edit("Add plate", [this](const json &) {
        add_plate(m_plates.size());
        show_plate(m_plates.size() - 1);
    }, ONLY_PLATES);
    m_methods["plate.duplicate"] = edit("Duplicate plate", [this](const json &a) {
        const size_t plate = plate_of(a);
        duplicate_plate(plate);
        show_plate(plate + 1);
    }, ONLY_PLATES);
    m_methods["plate.delete"] = edit("Delete plate", [this](const json &a) { delete_plate(plate_of(a)); }, ONLY_PLATES);
    m_methods["plate.rename"] = edit("Rename plate", [this](const json &a) {
        std::string name = a.at("name");
        boost::trim(name);
        m_plates[plate_of(a)].name = std::move(name);
    }, ONLY_PLATES);
    m_methods["plate.lock"] = edit("Lock plate", [this](const json &a) { m_plates[plate_of(a)].locked = a.at("locked"); }, ONLY_PLATES);
    // {plate, to: index}
    m_methods["plate.order"] = edit("Order plates", [this](const json &a) {
        const size_t from = plate_of(a), to = a.at("to"), here = shown().id;
        if (to >= m_plates.size()) throw UserError(tr("Invalid value"));
        const Plate moved = m_plates[from];
        m_plates.erase(m_plates.begin() + long(from));
        m_plates.insert(m_plates.begin() + long(to), moved);
        m_plate = plate_index(here);
    }, ONLY_PLATES);
    // {plate, key, value}
    m_methods["plate.config"] = edit("Plate settings", [this](const json &a) { set_plate_option(plate_of(a), a.at("key"), a.at("value")); }, ONLY_PLATES);
    // {instances, plate?: index, a new one when absent}
    m_methods["plate.move"] = edit("Move to plate", [this](const json &a) {
        move_to_plate(instances_of(a), a.contains("plate") ? std::optional<size_t>(plate_of(a)) : std::nullopt);
    });
    m_methods["plates.arrange"]  = edit("Arrange all plates", [this](const json &a) { arrange_all(a.value("rotate", false), a.value("distance", 0.)); }, ONLY_PLATES);
    m_methods["plates.pictures"] = [this](const json &a) { return plate_pictures(a.at("folder")); };
}
} // namespace sc
