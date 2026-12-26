// The shapes objects are made of: their parts, and what becomes of their meshes.
#include "util.hpp"

#include <boost/algorithm/string.hpp>
#include <boost/filesystem.hpp>

#include "libslic3r/MeshBoolean.hpp"
#include "libslic3r/QuadricEdgeCollapse.hpp"
#include "libslic3r/TriangleMeshDeal.hpp"

namespace sc {
namespace {
constexpr size_t MOST_TRIANGLES = 2000000; // that smoothing may lead to

// In a box of this size, or only as wide for those that keep their proportions.
TriangleMesh primitive(const std::string &shape, const Vec3d &size)
{
    if (!(size.minCoeff() > 1e-3 && size.maxCoeff() < 1e5)) throw UserError(tr("Invalid value"));
    if (shape == "cube") return make_cube(size.x(), size.y(), size.z());
    if (shape == "cylinder") return make_cylinder(size.x() / 2, size.z());
    if (shape == "cone") return make_cone(size.x() / 2, size.z());
    if (shape == "sphere") return make_sphere(size.x() / 2, PI / 60);
    if (shape == "pyramid") return make_pyramid(float(size.x()), float(size.z()));
    if (shape == "torus") return make_torus(size.x() / 2, size.x() / 6);
    if (shape == "disc") return make_cylinder(size.x() / 2, 0.2);
    throw std::invalid_argument("Unknown shape: " + shape);
}

// Those that go through something when they are taken away from it.
bool bores(const std::string &shape) { return shape == "cube" || shape == "cylinder"; }

Vec3d size_in(const json &size) { return size.is_array() ? to_vec3(size) : Vec3d::Constant(size.get<double>()); }

TriangleMesh placed(const TriangleMesh &mesh, const Transform3d &matrix)
{
    TriangleMesh copy = mesh;
    copy.transform(matrix, true);
    return copy;
}

// What was painted on a part, where this part is in its object.
std::optional<TriangleSelector::SavedPainting> painting_of(const ModelVolume &volume, const Transform3d &to)
{
    auto painting = volume.save_painting();
    if (painting) painting->mesh.transform(to * volume.get_matrix(), true);
    return painting;
}

enum class Operation { Union, Difference, Intersection };

Operation operation_of(const json &args)
{
    const std::string name = args.at("operation");
    if (name == "union") return Operation::Union;
    if (name == "difference") return Operation::Difference;
    if (name == "intersection") return Operation::Intersection;
    throw std::invalid_argument("Unknown operation: " + name);
}

// The desktop only has the second way. The first one is exact, also with shapes in several pieces, but refuses meshes with defects.
TriangleMesh combined(const TriangleMesh &first, const TriangleMesh &second, Operation operation)
{
    const bool apart = !first.bounding_box().intersects(second.bounding_box());
    if (apart && operation != Operation::Union) throw UserError("no-overlap");
    TriangleMesh result = first;
    if (apart) {
        result.merge(second);
        return result;
    }
    try {
        switch (operation) {
        case Operation::Union: MeshBoolean::cgal::plus(result, second); break;
        case Operation::Difference: MeshBoolean::cgal::minus(result, second); break;
        case Operation::Intersection: MeshBoolean::cgal::intersect(result, second); break;
        }
    } catch (const std::exception &) {
        std::vector<TriangleMesh> made;
        try {
            MeshBoolean::mcut::make_boolean(first, second, made, operation == Operation::Union ? "UNION" : operation == Operation::Difference ? "A_NOT_B" : "INTERSECTION");
        } catch (const std::exception &) {
        }
        if (made.empty()) throw UserError(tr("Unable to perform boolean operation on selected parts"));
        result = std::move(made.front());
    }
    if (result.empty()) throw UserError(operation == Operation::Intersection ? "no-overlap" : "nothing-left");
    if (operation == Operation::Difference && std::abs(its_volume(result.its) - its_volume(first.its)) <= 1e-6 * std::abs(its_volume(first.its))) throw UserError("no-overlap");
    return result;
}

// What an object is once printed: its parts together, without what the negative ones take away. In its own coordinates.
TriangleMesh solid(const ModelObject &object)
{
    TriangleMesh whole;
    for (const ModelVolume *volume : object.volumes)
        if (volume->is_model_part()) whole = whole.empty() ? placed(volume->mesh(), volume->get_matrix()) : combined(whole, placed(volume->mesh(), volume->get_matrix()), Operation::Union);
    for (const ModelVolume *volume : object.volumes) {
        const TriangleMesh hole = volume->is_negative_volume() ? placed(volume->mesh(), volume->get_matrix()) : TriangleMesh();
        if (!hole.empty() && whole.bounding_box().intersects(hole.bounding_box())) whole = combined(whole, hole, Operation::Difference);
    }
    return whole;
}

// The core only looks at where an object is when it has one part.
void place_alone(ModelObject &object)
{
    if (object.volumes.size() != 1) return;
    const Transform3d there = object.volumes.front()->get_matrix();
    for (ModelInstance *instance : object.instances) instance->set_transformation(Geometry::Transformation(instance->get_matrix() * there));
    for (ModelInstance *instance : object.instances)
        if (instance->is_assemble_initialized()) instance->set_assemble_from_transform(instance->get_assemble_transformation().get_matrix() * there);
    for (BrimPoint &ear : object.brim_points) ear.set_transform(there.inverse());
    object.volumes.front()->set_transformation(Transform3d::Identity());
    object.invalidate_bounding_box();
}

void same_unit(ModelVolume &volume, const ModelVolume::Source &source)
{
    volume.source.is_converted_from_inches = source.is_converted_from_inches;
    volume.source.is_converted_from_meters = source.is_converted_from_meters;
}

// Its pieces, a part each. How many more there are.
size_t split_part(ModelVolume *volume, unsigned filaments)
{
    ModelObject              *object = volume->get_object();
    const Transform3d         there  = volume->get_matrix();
    const ModelVolume::Source source = volume->source;
    const std::set<ModelVolume *> before(object->volumes.begin(), object->volumes.end());
    if (volume->split(filaments, true) <= 1) return 0;
    size_t more = 0;
    for (ModelVolume *piece : object->volumes) {
        const bool made = before.count(piece) == 0;
        if (!made && piece != volume) continue;
        more += made ? 1 : 0;
        piece->set_offset(there * piece->source.mesh_offset); // the core forgets the way the part was turned
        same_unit(*piece, source);
        piece->text_configuration.reset(); // each is only a piece of what it was
        piece->emboss_shape.reset();
    }
    return more;
}

// One part with this shape in place of all those that were solid or hollow. What changes settings stays.
void become(ModelObject &object, TriangleMesh mesh, const std::vector<std::optional<TriangleSelector::SavedPainting>> &paintings)
{
    const ModelVolume *like = nullptr;
    for (const ModelVolume *volume : object.volumes)
        if (volume->is_model_part() && like == nullptr) like = volume;
    if (like == nullptr) throw UserError(tr("Unable to perform boolean operation on selected parts"));
    ModelVolume *made = object.add_volume(std::move(mesh));
    made->name        = object.name;
    made->config.assign_config(like->config);
    for (const auto &painting : paintings) made->restore_painting(painting, true);
    const ModelVolumePtrs all = object.volumes;
    for (const ModelVolume *volume : all)
        if (volume != made && (volume->is_model_part() || volume->is_negative_volume())) remove_part(object, volume);
    object.sort_volumes(true);
}

std::vector<std::optional<TriangleSelector::SavedPainting>> paintings_of(const ModelObject &object, const Transform3d &to = Transform3d::Identity())
{
    std::vector<std::optional<TriangleSelector::SavedPainting>> all;
    for (const ModelVolume *volume : object.volumes)
        if (volume->is_model_part()) all.push_back(painting_of(*volume, to));
    return all;
}

double unit_of(const ModelVolume &volume) { return volume.source.is_converted_from_inches ? 25.4 : volume.source.is_converted_from_meters ? 1000. : 1.; }
} // namespace

// Another mesh for a part, which becomes another part for the print engine. Painting only stays as it is on the same triangles.
void give_mesh(ModelVolume &volume, TriangleMesh mesh, bool same_triangles)
{
    const auto painting = same_triangles ? std::nullopt : volume.save_painting();
    volume.set_mesh(std::move(mesh));
    volume.calculate_convex_hull();
    volume.invalidate_convex_hull_2d();
    volume.set_new_unique_id();
    volume.text_configuration.reset(); // no longer what its text says
    volume.emboss_shape.reset();
    if (!same_triangles) volume.restore_painting(painting);
}

// The core then places the object where its last part was. It forgets the ears.
void remove_part(ModelObject &object, const ModelVolume *volume)
{
    Transform3d there = Transform3d::Identity();
    if (object.volumes.size() == 2) there = object.volumes[object.volumes.front() == volume ? 1 : 0]->get_matrix();
    object.delete_volume(size_t(std::find(object.volumes.begin(), object.volumes.end(), volume) - object.volumes.begin()));
    for (BrimPoint &ear : object.brim_points) ear.set_transform(there.inverse());
}

const char *volume_type(ModelVolumeType type)
{
    switch (type) {
    case ModelVolumeType::NEGATIVE_VOLUME: return "negative";
    case ModelVolumeType::PARAMETER_MODIFIER: return "modifier";
    case ModelVolumeType::SUPPORT_BLOCKER: return "blocker";
    case ModelVolumeType::SUPPORT_ENFORCER: return "enforcer";
    default: return "part";
    }
}

ModelVolumeType volume_type(const std::string &name)
{
    if (name == "part") return ModelVolumeType::MODEL_PART;
    if (name == "negative") return ModelVolumeType::NEGATIVE_VOLUME;
    if (name == "modifier") return ModelVolumeType::PARAMETER_MODIFIER;
    if (name == "blocker") return ModelVolumeType::SUPPORT_BLOCKER;
    if (name == "enforcer") return ModelVolumeType::SUPPORT_ENFORCER;
    throw std::invalid_argument("Unknown part type: " + name);
}

const char *file_unit(const ModelObject &object)
{
    const double unit = object.volumes.empty() ? 1. : unit_of(*object.volumes.front());
    return unit == 1. ? "mm" : unit == 1000. ? "meter" : "inch";
}

// {volume}, or all those of {objects} or {instances}
std::vector<ModelVolume *> Engine::parts_of(const json &args)
{
    if (args.contains("volume")) return {volume_by_id(args["volume"].get<size_t>())};
    std::vector<ModelVolume *> list;
    for (ModelObject *object : objects_of(args)) list.insert(list.end(), object->volumes.begin(), object->volumes.end());
    return list;
}

// {operation, volume, with} on two parts of an object, or {operation, objects: [first, second]}. keep: the second one stays.
void Engine::combine(const json &a)
{
    const Operation operation = operation_of(a);
    const bool      keep      = a.value("keep", false) && operation != Operation::Union, both = operation != Operation::Difference;
    if (a.contains("objects")) {
        const std::vector<ModelObject *> objects = objects_of(a);
        if (objects.size() != 2) throw UserError(tr("Select two or more objects to assemble."));
        ModelObject      *first = objects[0], *second = objects[1];
        const Transform3d there = first->instances.front()->get_matrix().inverse() * second->instances.front()->get_matrix();
        auto              paint = paintings_of(*first);
        if (both) append(paint, paintings_of(*second, there));
        become(*first, combined(solid(*first), placed(solid(*second), there), operation), paint);
        if (!keep) m_model.delete_object(second);
        settle(*first);
        return;
    }
    ModelVolume *first = volume_by_id(a.at("volume").get<size_t>()), *second = volume_by_id(a.at("with").get<size_t>());
    ModelObject *object = first->get_object();
    if (first == second || second->get_object() != object) throw UserError(tr("Unable to perform boolean operation on selected parts"));
    ModelVolume *made = object->add_volume(combined(placed(first->mesh(), first->get_matrix()), placed(second->mesh(), second->get_matrix()), operation), first->type());
    made->name        = first->name;
    made->config.assign_config(first->config);
    made->restore_painting(painting_of(*first, Transform3d::Identity()), true);
    if (both) made->restore_painting(painting_of(*second, Transform3d::Identity()), true);
    remove_part(*object, first);
    if (!keep) remove_part(*object, second);
    if (object->parts_count() == 0) throw UserError(tr("Deleting the last solid part is not allowed.")); // a modifier took it
    object->sort_volumes(true);
    m_added_volume = made->id().id;
    settle(*object);
}

// {objects, unit: mm, inch or meter}: what the numbers of their file mean.
void Engine::set_unit(const json &a)
{
    static const std::map<std::string, double> units = {{"mm", 1.}, {"inch", 25.4}, {"meter", 1000.}};
    const auto wanted = units.find(a.at("unit"));
    if (wanted == units.end()) throw UserError(tr("Invalid value"));
    for (ModelObject *object : objects_of(a)) {
        const double whole = wanted->second / unit_of(*object->volumes.front());
        for (ModelVolume *volume : object->volumes) {
            const double factor = wanted->second / unit_of(*volume);
            if (factor == 1.) continue;
            TriangleMesh mesh = volume->mesh();
            mesh.scale(float(factor));
            give_mesh(*volume, std::move(mesh), true);
            volume->set_offset(volume->get_offset() * factor);
            volume->source.mesh_offset *= factor;
            volume->source.is_converted_from_inches = wanted->second == 25.4;
            volume->source.is_converted_from_meters = wanted->second == 1000.;
        }
        for (BrimPoint &ear : object->brim_points) ear.pos *= float(whole);
        settle(*object);
    }
}

// {volume, path, name}: another version of its shape. What was decided for the one before holds for this one.
void Engine::replace_shape(const json &a)
{
    ModelVolume *volume = volume_by_id(a.at("volume").get<size_t>());
    ModelObject *object = volume->get_object();
    json         notes  = json::array();
    const Model  loaded = read_shapes(a.at("path"), notes);
    TriangleMesh mesh;
    for (const ModelObject *source : loaded.objects) mesh.merge(source->instances.empty() ? source->raw_mesh() : source->mesh());
    if (mesh.empty()) throw UserError(tr("The supplied file couldn't be read because it's empty"));
    // When both come from files drawn around the same origin, what did not change stays where it was.
    const BoundingBoxf3 box   = mesh.bounding_box();
    const Vec3d         moved = box.center() - volume->source.mesh_offset;
    const bool          same  = !volume->source.input_file.empty() && moved.norm() <= std::max(box.size().norm(), volume->mesh().bounding_box().size().norm()) / 2.;
    mesh.translate(-box.center().cast<float>());
    if (same) {
        mesh.set_init_shift(moved);
        volume->set_offset(volume->get_offset() + volume->get_matrix().linear() * moved);
    }
    give_mesh(*volume, std::move(mesh));
    volume->source             = {};
    volume->source.input_file  = a.at("path");
    volume->source.mesh_offset = box.center();
    const std::string name     = boost::filesystem::path(a.value("name", a.at("path").get<std::string>())).stem().string();
    if (object->volumes.size() == 1) object->name = name;
    volume->name   = name;
    m_added_volume = volume->id().id;
    settle(*object);
    if (!notes.empty()) m_note = notes.front();
}

void Engine::register_parts()
{
    // {shape, size: a number or [width, depth, height]} or {path}: on the plate, or in an {object} as a part of this {type}
    m_methods["shape.add"] = edit("Add shape", [this](const json &a) {
        const std::string shape = a.value("shape", std::string()), name = a.value("name", shape);
        if (!a.contains("object")) {
            leave_file();
            ModelObject *object = m_model.add_object();
            object->name        = name;
            ModelVolume *volume = object->add_volume(primitive(shape, size_in(a.value("size", json(20.)))));
            volume->name        = name;
            volume->source.is_from_builtin_objects = true;
            object->config.set("extruder", 1);
            place_new({object});
            return;
        }
        // Straight on the plate, whatever way the object is turned. at: its middle there. Else on top of the object when it
        // adds to it, or in the middle of it.
        ModelObject          *object = object_by_id(a["object"].get<size_t>());
        const Transform3d     there  = object->instances.front()->get_matrix();
        const BoundingBoxf3   box    = object->instance_bounding_box(0);
        const Vec3d           room   = box.size();
        const ModelVolumeType type   = volume_type(a.value("type", std::string("modifier")));
        const bool            solid = type == ModelVolumeType::MODEL_PART, hole = type == ModelVolumeType::NEGATIVE_VOLUME;
        TriangleMesh          mesh;
        if (a.contains("path")) {
            json notes = json::array();
            for (const ModelObject *source : read_shapes(a["path"], notes).objects) mesh.merge(source->instances.empty() ? source->raw_mesh() : source->mesh());
            if (mesh.empty()) throw UserError(tr("The supplied file couldn't be read because it's empty"));
            if (!notes.empty()) m_note = notes.front();
        } else if (a.contains("size"))
            mesh = primitive(shape, size_in(a["size"]));
        else {
            const double least = std::min(room.x(), room.y());
            Vec3d        size  = Vec3d::Constant(std::round(hole ? std::clamp(least / 4., 2., 20.) : std::clamp(least / 2., 5., 60.)));
            if (hole && bores(shape)) size.z() = room.z() + 2.; // right through
            mesh = primitive(shape, size);
        }
        mesh.translate(-mesh.bounding_box().center().cast<float>());
        Vec3d at = a.contains("at") ? to_vec3(a["at"]) : box.center();
        if (solid && !a.contains("at")) at.z() = box.max.z() + mesh.bounding_box().size().z() / 2.;
        ModelVolume *volume = object->add_volume(std::move(mesh), type);
        volume->name        = name;
        volume->source.is_from_builtin_objects = !a.contains("path");
        volume->set_transformation(there.inverse() * Geometry::translation_transform(at));
        if (solid) volume->config.set("extruder", 0);
        object->sort_volumes(true);
        m_added_volume = volume->id().id;
        settle(*object);
    });
    m_methods["volume.type"] = edit("Part type", [this](const json &a) {
        ModelVolume *volume = volume_by_id(a.at("volume").get<size_t>());
        ModelObject *object = volume->get_object();
        const auto   type   = volume_type(a.at("type").get<std::string>());
        if (volume->is_model_part() && type != ModelVolumeType::MODEL_PART && object->parts_count() == 1)
            throw UserError(tr("The type of the last solid object part is not to be changed."));
        volume->set_type(type);
        object->sort_volumes(true);
        settle(*object);
    });
    m_methods["split.objects"] = edit("Split to objects", [this](const json &a) {
        ModelObject    *object = object_by_id(a.at("object").get<size_t>());
        Model           copy   = m_model;
        ModelObject    *source = copy.objects[size_t(std::find(m_model.objects.begin(), m_model.objects.end(), object) - m_model.objects.begin())];
        ModelObjectPtrs pieces;
        place_alone(*source);
        for (ModelInstance *instance : keep_assembled(*source)) instance->set_offset_to_assembly(Vec3d::Zero());
        const std::vector<Transform3d> together = [&] {
            std::vector<Transform3d> places;
            for (const ModelInstance *instance : source->instances) places.push_back(instance->get_assemble_transformation().get_matrix());
            return places;
        }();
        const ModelVolume::Source file = source->volumes.front()->source;
        source->split(&pieces, true);
        if (pieces.size() <= 1) throw UserError(tr("The selected object couldn't be split."));
        m_model.delete_object(object);
        for (ModelObject *piece : pieces) {
            ModelObject *added = m_model.add_object(*piece);
            // What the desktop computes here is wrong for an object that was turned.
            for (size_t i = 0; i < added->instances.size() && i < together.size(); ++i)
                added->instances[i]->set_assemble_from_transform(together[i] * Geometry::translation_transform(added->instances[i]->get_offset_to_assembly()));
            same_unit(*added->volumes.front(), file);
            added->sort_volumes(true);
            to_bed(*added);
        }
    });
    // {object} or {volume}
    m_methods["split.parts"] = edit("Split to parts", [this](const json &a) {
        std::vector<ModelVolume *> volumes = a.contains("volume") ? parts_of(a) : object_by_id(a.at("object").get<size_t>())->volumes;
        ModelObject               *object  = volumes.front()->get_object();
        size_t                     count   = 0;
        for (size_t i = volumes.size(); i-- > 0;)
            if (volumes[i]->is_model_part() && volumes[i]->is_splittable()) count += split_part(volumes[i], unsigned(m_presets->filament_presets.size()));
        if (count == 0) throw UserError(tr("The target object contains only one part and can not be split."));
        object->invalidate_bounding_box();
    });
    m_methods["merge"] = edit("Assemble", [this](const json &a) {
        const std::vector<ModelObject *> sources = objects_of(a);
        if (sources.size() < 2) throw UserError(tr("Select two or more objects to assemble."));
        ModelObject *result = m_model.add_object();
        result->name        = sources.front()->name;
        result->config.assign_config(sources.front()->config);
        for (ModelObject *source : sources) {
            const Transform3d there = source->instances.front()->get_matrix();
            for (ModelVolume *volume : source->volumes) {
                ModelVolume *added = result->add_volume(*volume);
                added->set_transformation(there * volume->get_matrix());
                if (added->config.option("extruder") == nullptr || added->extruder_id() == 0)
                    added->config.set("extruder", std::max(1, volume->extruder_id()));
            }
            for (const auto &range : source->layer_config_ranges) result->layer_config_ranges.emplace(range);
            for (BrimPoint ear : source->brim_points) {
                ear.set_transform(there);
                result->brim_points.push_back(ear);
            }
        }
        result->add_instance();
        const Vec3d shift = result->instance_bounding_box(0).center();
        for (ModelVolume *volume : result->volumes) volume->set_offset(volume->get_offset() - shift);
        for (BrimPoint &ear : result->brim_points) ear.pos -= shift.cast<float>();
        result->instances.front()->set_offset(shift);
        result->invalidate_bounding_box();
        for (ModelObject *source : sources) m_model.delete_object(source);
        to_bed(*result);
    });
    // All its parts in one: {object}
    m_methods["fuse"] = edit("Fuse parts", [this](const json &a) {
        ModelObject *object = object_by_id(a.at("object").get<size_t>());
        become(*object, solid(*object), paintings_of(*object));
        settle(*object);
    });
    m_methods["boolean"]  = edit("Mesh boolean", [this](const json &a) { combine(a); });
    m_methods["units"]    = edit("Convert units", [this](const json &a) { set_unit(a); });
    m_methods["replace"]  = edit("Replace", [this](const json &a) { replace_shape(a); });
    // The next three on {objects} or {volume}. keep: how much of the triangles
    m_methods["simplify"] = edit("Simplify", [this](const json &a) {
        const double keep = std::clamp(a.value("keep", 0.5), 0.01, 1.);
        for (ModelVolume *volume : parts_of(a)) {
            indexed_triangle_set mesh = volume->mesh().its;
            its_quadric_edge_collapse(mesh, uint32_t(double(mesh.indices.size()) * keep));
            give_mesh(*volume, TriangleMesh(std::move(mesh)));
            if (a.contains("volume")) m_added_volume = volume->id().id;
        }
    });
    // Rounder, with four times as many triangles.
    m_methods["smooth"] = edit("Smooth", [this](const json &a) {
        const std::vector<ModelVolume *> volumes = parts_of(a);
        size_t                           after   = 0;
        for (const ModelVolume *volume : volumes) after += volume->mesh().facets_count() * 4;
        if (after > MOST_TRIANGLES) throw UserError("too-many-triangles");
        for (ModelVolume *volume : volumes) {
            if (volume->mesh().stats().open_edges > 0) throw UserError("repair-first");
            bool         done = false;
            TriangleMesh mesh = TriangleMeshDeal::smooth_triangle_mesh(volume->mesh(), done);
            if (!done) throw UserError("repair-first");
            give_mesh(*volume, std::move(mesh));
            if (a.contains("volume")) m_added_volume = volume->id().id;
        }
        for (ModelVolume *volume : volumes) settle(*volume->get_object());
    });
    m_methods["repair"] = edit("Repair", [this](const json &a) {
        for (ModelVolume *volume : parts_of(a)) {
            if (volume->mesh().stats().open_edges == 0) continue;
            TriangleMesh mesh = volume->mesh();
            std::string  error;
            if (!MeshBoolean::cgal::repair(mesh, nullptr, &error)) throw UserError(tr("Repair failed.") + " " + error);
            give_mesh(*volume, std::move(mesh));
            if (a.contains("volume")) m_added_volume = volume->id().id;
        }
    });
}
} // namespace sc
