// Project files with several plates: this engine has one, so the user picks which one to open.
#include "util.hpp"

#include <sstream>

#include <boost/filesystem.hpp>
#include <boost/property_tree/ptree.hpp>
#include <boost/property_tree/xml_parser.hpp>

#include "libslic3r/miniz_extension.hpp"

namespace fs = boost::filesystem;

namespace sc {
namespace {
// Distance between two plates of the desktop, as a part of their size (LOGICAL_PART_PLATE_GAP in PartPlate.cpp).
constexpr double PLATE_STRIDE = 1. + 1. / 5.;

// compute_colum_count() of PartPlate.hpp.
int columns(int count) { return int(std::ceil(std::sqrt(double(count)) - 1e-6)); }

class Archive
{
public:
    explicit Archive(const std::string &path)
    {
        mz_zip_zero_struct(&m_zip);
        m_open = open_zip_reader(&m_zip, path);
    }
    ~Archive()
    {
        if (m_open) close_zip_reader(&m_zip);
    }
    explicit operator bool() const { return m_open; }
    std::string text(std::string name)
    {
        if (!name.empty() && name.front() == '/') name.erase(0, 1);
        const int index = mz_zip_reader_locate_file(&m_zip, name.c_str(), nullptr, 0);
        if (index < 0) return {};
        size_t      size   = 0;
        void       *memory = mz_zip_reader_extract_to_heap(&m_zip, mz_uint(index), &size, 0);
        std::string data   = memory == nullptr ? std::string() : std::string(static_cast<char *>(memory), size);
        mz_free(memory);
        return data;
    }

private:
    mz_zip_archive m_zip;
    bool           m_open = false;
};
} // namespace

// The plates of a 3MF file that hold something: [{index, name, objects, picture?}]. Quick: the models are not read.
json file_plates(const std::string &path, const std::string &folder)
{
    json    plates = json::array();
    Archive archive(path);
    if (!archive) return plates;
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
        std::string name, picture;
        for (const auto &[kind, item] : plate) {
            if (kind == "model_instance") ++objects;
            if (kind != "metadata") continue;
            const std::string key = item.get("<xmlattr>.key", ""), value = item.get("<xmlattr>.value", "");
            if (key == "plater_id") index = std::atoi(value.c_str()) - 1;
            else if (key == "plater_name") name = value;
            else if (key == "thumbnail_file") picture = value;
        }
        if (objects == 0 || index < 0) continue;
        json found = {{"index", index}, {"name", name}, {"objects", objects}};
        if (const std::string image = picture.empty() || folder.empty() ? std::string() : archive.text(picture); !image.empty()) {
            const std::string target = folder + "/plate-" + std::to_string(index) + ".png";
            fs::ofstream(target, std::ios::binary | std::ios::trunc).write(image.data(), std::streamsize(image.size()));
            found["picture"] = target;
        }
        plates.push_back(std::move(found));
    }
    return plates;
}

// The desktop lays its plates out in a grid. Keeps what stands on one of them, brought back to the place of the first.
void keep_plate(Model &model, const PlateDataPtrs &plates, const DynamicPrintConfig &config, int index)
{
    const auto  *area = config.option<ConfigOptionPoints>("printable_area");
    const bool   grid = area != nullptr && !area->values.empty();
    BoundingBoxf bed;
    if (grid) bed = BoundingBoxf(area->values);
    const int   across = columns(int(plates.size()));
    const Vec2d stride(bed.size().x() * PLATE_STRIDE, bed.size().y() * PLATE_STRIDE);
    std::set<size_t> listed; // where the plates are unknown, what the file says must do
    for (const auto &[object, instance] : plates.at(size_t(index))->obj_inst_map) listed.insert(size_t(instance.second));

    auto plate_of = [&](const ModelInstance &instance) {
        if (!grid) return listed.count(instance.loaded_id) != 0 ? index : -1;
        const Vec3d center = instance.get_object()->instance_bounding_box(instance).center();
        const int   column = int(std::floor((center.x() - bed.min.x() + bed.size().x() * (PLATE_STRIDE - 1.) / 2) / stride.x()));
        const int   row    = int(std::floor((bed.max.y() + bed.size().y() * (PLATE_STRIDE - 1.) / 2 - center.y()) / stride.y()));
        return column < 0 || column >= across || row < 0 ? -1 : row * across + column;
    };
    for (size_t o = model.objects.size(); o-- > 0;) {
        ModelObject *object = model.objects[o];
        for (size_t i = object->instances.size(); i-- > 0;) {
            ModelInstance *instance = object->instances[i];
            if (plate_of(*instance) != index) {
                object->delete_instance(i);
                continue;
            }
            const Vec3d back(-(index % across) * stride.x(), (index / across) * stride.y(), 0.);
            instance->set_offset(instance->get_offset() + back);
        }
        if (object->instances.empty()) model.delete_object(o);
        else object->invalidate_bounding_box();
    }
}
} // namespace sc
