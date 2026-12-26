// The pieces as they go together once printed, whatever the plates they are printed on. A project of the desktop says where each one goes,
// and so does what cuts or splits an object; the others are where they are on their plate. Printing does not depend on it.
#include "util.hpp"

namespace sc {
Transform3d Engine::assembled(const ModelInstance &instance, size_t plate) const
{
    if (const_cast<ModelInstance &>(instance).is_assemble_initialized()) return instance.get_assemble_transformation().get_matrix();
    // The plates are side by side, as on the desktop.
    return Geometry::translation_transform(Vec3d(1.2 * m_volume.bounding_volume().size().x() * double(plate), 0., 0.)) * instance.get_matrix();
}

std::vector<ModelInstance *> Engine::keep_assembled(ModelObject &object) const
{
    for (ModelInstance *instance : object.instances)
        if (!instance->is_assemble_initialized()) instance->set_assemble_from_transform(assembled(*instance, m_plate));
    return object.instances;
}

// All that is printed. apart: how many times farther from the middle of all each part is, 1 when they touch.
std::vector<SceneVolume> Engine::assembly_volumes() const
{
    std::vector<SceneVolume>   volumes;
    std::vector<BoundingBoxf3> boxes;
    BoundingBoxf3              all;
    for (size_t plate = 0; plate < m_plates.size(); ++plate) {
        const Model &model = plate == m_plate ? m_model : *m_plates[plate].model;
        for (const ModelObject *object : model.objects)
            for (const ModelInstance *instance : object->instances) {
                if (m_assembly->hidden.count(instance->id().id) != 0) continue;
                const Transform3d there = assembled(*instance, plate);
                for (const ModelVolume *volume : object->volumes) {
                    if (!volume->is_model_part()) continue;
                    SceneVolume item;
                    item.object_id   = object->id().id;
                    item.instance_id = instance->id().id;
                    item.volume_id   = volume->id().id;
                    item.mesh        = volume->mesh_ptr();
                    item.world       = there * volume->get_matrix();
                    item.extruder    = std::max(1, volume->extruder_id());
                    item.pivot       = there.translation();
                    item.drops       = false;
                    item.hull        = volume->get_convex_hull_shared_ptr();
                    item.paint[int(PaintKind::Color)] = {volume->mmu_segmentation_facets.timestamp(), &volume->mmu_segmentation_facets, volume};
                    boxes.push_back((item.hull ? *item.hull : *item.mesh).transformed_bounding_box(item.world));
                    all.merge(boxes.back());
                    volumes.push_back(std::move(item));
                }
            }
    }
    if (m_assembly->apart > 1.)
        for (size_t i = 0; i < volumes.size(); ++i)
            volumes[i].world = Geometry::translation_transform((m_assembly->apart - 1.) * (boxes[i].center() - all.center())) * volumes[i].world;
    return volumes;
}

// These copies, whatever their plate: another one than the plate shown is shared with what can be undone, hence copied first.
void Engine::move_assembled(const json &ids, const std::function<Transform3d(const Transform3d &)> &move)
{
    size_t left = ids.size();
    for (size_t plate = 0; plate < m_plates.size(); ++plate) {
        auto listed = [&](const ModelInstance *instance) { return std::find(ids.begin(), ids.end(), json(instance->id().id)) != ids.end(); };
        auto each   = [&](const Model &model, const std::function<void(ModelInstance &)> &action) {
            for (const ModelObject *object : model.objects)
                for (ModelInstance *instance : object->instances)
                    if (listed(instance)) action(*instance);
        };
        size_t here = 0;
        each(plate == m_plate ? m_model : *m_plates[plate].model, [&](ModelInstance &) { ++here; });
        if (here == 0) continue;
        std::shared_ptr<Model> copy;
        if (plate != m_plate) copy = std::make_shared<Model>(*m_plates[plate].model);
        each(copy ? *copy : m_model, [&](ModelInstance &instance) { instance.set_assemble_from_transform(move(assembled(instance, plate))); });
        if (copy) m_plates[plate].model = std::move(copy);
        left -= here;
    }
    if (left != 0) throw UserError("Unknown instance");
}

void Engine::register_assembly()
{
    // {apart: 1 to 4, hidden: [instances], selected: [instances]} -> {pieces: [{object, instance, name, plate, min, max}], known: whether anything says where
    // they go}. {} goes back to the plate.
    m_methods["assembly.show"] = [this](const json &a) {
        const bool was = m_assembly.has_value();
        if (!a.contains("apart")) {
            m_assembly.reset();
            view.show_bed(true);
            if (was) sync_view();
            return json(true);
        }
        Assembly wanted;
        wanted.apart = std::clamp(a["apart"].get<double>(), 1., 10.);
        for (const json &id : a.value("hidden", json::array())) wanted.hidden.insert(id.get<size_t>());
        if (!was) set_overlay(nullptr);
        m_assembly = std::move(wanted);
        view.show_bed(false);
        sync_view();
        std::set<size_t> selected;
        for (const json &id : a.value("selected", json::array())) selected.insert(id.get<size_t>());
        view.set_selection(std::move(selected));
        json pieces = json::array();
        bool known  = false;
        for (size_t plate = 0; plate < m_plates.size(); ++plate)
            for (const ModelObject *object : (plate == m_plate ? m_model : *m_plates[plate].model).objects)
                for (ModelInstance *instance : object->instances) {
                    BoundingBoxf3     box; // while nothing is moved apart
                    const Transform3d there = assembled(*instance, plate);
                    for (const ModelVolume *volume : object->volumes)
                        if (volume->is_model_part()) box.merge(volume->get_convex_hull().transformed_bounding_box(there * volume->get_matrix()));
                    pieces.push_back({{"object", object->id().id}, {"instance", instance->id().id}, {"name", object->name}, {"plate", plate},
                                      {"min", {box.min.x(), box.min.y(), box.min.z()}}, {"max", {box.max.x(), box.max.y(), box.max.z()}}});
                    known |= instance->is_assemble_initialized();
                }
        return json{{"pieces", pieces}, {"known", known}};
    };
    // {instances, delta}: in mm
    m_methods["assembly.move"] = edit("Move in the assembly", [this](const json &a) {
        const Transform3d by = Geometry::translation_transform(Vec3d(a.at("delta")[0], a.at("delta")[1], a.at("delta")[2]));
        move_assembled(a.at("instances"), [&](const Transform3d &from) { return Transform3d(by * from); });
    }, ONLY_PLATES);
    // {instances, axis, angle}: in degrees, each around its own middle
    m_methods["assembly.rotate"] = edit("Rotate in the assembly", [this](const json &a) {
        const Vec3d axis = Vec3d(a.at("axis")[0], a.at("axis")[1], a.at("axis")[2]);
        if (axis.norm() < 1e-6) throw UserError(tr("Invalid value"));
        const Transform3d turn = Transform3d(Eigen::AngleAxisd(radians(a.at("angle").get<double>()), axis.normalized()));
        move_assembled(a.at("instances"), [&](const Transform3d &from) {
            const Vec3d middle = from.translation();
            return Transform3d(Geometry::translation_transform(middle) * turn * Geometry::translation_transform(-middle) * from);
        });
    }, ONLY_PLATES);
}
} // namespace sc
