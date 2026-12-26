// The pieces as they go together once printed, whatever the plates they are printed on. A project of the desktop says where each one goes,
// and so does what cuts or splits an object; the others are where they are on their plate. Printing does not depend on it.
#include "util.hpp"

namespace sc {
namespace {
// All that is flat around a facet: its middle and the way it looks, in the coordinates of the mesh.
struct Face
{
    std::vector<size_t> facets;
    Vec3d               middle = Vec3d::Zero(), normal = Vec3d::Zero();
};
Face face_of(const indexed_triangle_set &its, size_t facet)
{
    const std::vector<Vec3i32> beside = its_face_neighbors(its);
    const Vec3f                normal = its_face_normal(its, int(facet)), at = its.vertices[size_t(its.indices[facet][0])];
    Face                       face;
    std::vector<bool>          seen(its.indices.size(), false);
    double                     area = 0.;
    face.facets.push_back(facet);
    seen[facet] = true;
    for (size_t i = 0; i < face.facets.size(); ++i) {
        const auto &corners = its.indices[face.facets[i]];
        const Vec3d a = its.vertices[size_t(corners[0])].cast<double>(), b = its.vertices[size_t(corners[1])].cast<double>(), c = its.vertices[size_t(corners[2])].cast<double>();
        const double here = (b - a).cross(c - a).norm();
        area += here;
        face.middle += here * (a + b + c) / 3.;
        for (const int next : beside[face.facets[i]]) {
            if (next < 0 || seen[size_t(next)]) continue;
            const Vec3f corner = its.vertices[size_t(its.indices[size_t(next)][0])];
            if (its_face_normal(its, next).dot(normal) < 0.9998f || std::abs((corner - at).dot(normal)) > 0.05f) continue;
            seen[size_t(next)] = true;
            face.facets.push_back(size_t(next));
        }
    }
    face.normal = normal.cast<double>();
    face.middle = area > 0. ? Vec3d(face.middle / area) : Vec3d(at.cast<double>());
    return face;
}

// The turn from one way to another that goes the least far. To the opposite one: around the vertical if possible, to stay upright.
Transform3d turn_to(const Vec3d &from, const Vec3d &to)
{
    if (from.dot(to) > -0.99999) return Transform3d(Eigen::Quaterniond::FromTwoVectors(from, to));
    const Vec3d axis = std::abs(from.z()) < 0.9 ? Vec3d(Vec3d::UnitZ() - from.z() * from) : Vec3d(Vec3d::UnitX() - from.x() * from);
    return Transform3d(Eigen::AngleAxisd(PI, axis.normalized()));
}
} // namespace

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
    if (left != 0) throw UserError(tr("This object is no longer there."));
}

// Where it is on the screen, a little in front so that one sees it.
void Engine::mark_face()
{
    std::vector<View::Mark> marks;
    if (m_assembly && m_assembly->face)
        for (const SceneVolume &volume : assembly_volumes())
            if (volume.instance_id == m_assembly->face->instance_id && volume.volume_id == m_assembly->face->volume_id) {
                const indexed_triangle_set &its  = volume.mesh->its;
                const Face                  face = face_of(its, size_t(m_assembly->face->facet));
                auto                        flat = std::make_shared<indexed_triangle_set>();
                for (const size_t facet : face.facets) {
                    const int first = int(flat->vertices.size());
                    for (int i = 0; i < 3; ++i) flat->vertices.push_back(its.vertices[size_t(its.indices[facet][i])]);
                    flat->indices.emplace_back(first, first + 1, first + 2);
                }
                const Vec3d out = (volume.world.linear().inverse().transpose() * face.normal).normalized();
                marks.push_back({flat, Geometry::translation_transform(0.1 * out) * volume.world, ColorRGBA(0.98f, 0.55f, 0.10f, 1.f)});
            }
    view.set_marks(std::move(marks));
}

void Engine::register_assembly()
{
    // {apart: 1 to 4, hidden: [instances], selected: [instances], face: keep the one touched} -> {pieces: [{object, instance, name, plate, min, max}], known: whether anything says where
    // they go}. {} goes back to the plate.
    m_methods["assembly.show"] = [this](const json &a) {
        const bool was = m_assembly.has_value();
        if (!a.contains("apart")) {
            m_assembly.reset();
            view.show_bed(true);
            if (was) view.set_marks({});
            if (was) sync_view();
            return json(true);
        }
        Assembly wanted;
        wanted.apart = std::clamp(a["apart"].get<double>(), 1., 10.);
        for (const json &id : a.value("hidden", json::array())) wanted.hidden.insert(id.get<size_t>());
        if (!was) set_overlay(nullptr);
        if (was && a.value("face", false)) wanted.face = m_assembly->face; // still waits for the other one
        m_assembly = std::move(wanted);
        view.show_bed(false);
        sync_view();
        mark_face();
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
    // {x, y}: of a face that will go against another one -> its instance, or null when there is none
    m_methods["assembly.face"] = [this](const json &a) {
        Pick found;
        if (!m_assembly || !view.pick(a.at("x"), a.at("y"), found) || found.facet < 0) return json(nullptr);
        m_assembly->face = found;
        mark_face();
        return json(found.instance_id);
    };
    // {x, y}: of that other face. The piece of the first one turns and comes to it, middle against middle.
    m_methods["assembly.join"] = edit("Join in the assembly", [this](const json &a) {
        Pick to;
        if (!m_assembly || !m_assembly->face || !view.pick(a.at("x"), a.at("y"), to) || to.facet < 0 || to.instance_id == m_assembly->face->instance_id)
            throw UserError("other-face");
        const Pick from = *m_assembly->face;
        // Where they really are, not where they are shown apart from each other.
        const double apart = std::exchange(m_assembly->apart, 1.);
        Vec3d        middles[2], normals[2];
        for (const SceneVolume &volume : assembly_volumes())
            for (int i = 0; i < 2; ++i)
                if (const Pick &pick = i == 0 ? from : to; volume.instance_id == pick.instance_id && volume.volume_id == pick.volume_id) {
                    const Face face = face_of(volume.mesh->its, size_t(pick.facet));
                    middles[i]      = volume.world * face.middle;
                    normals[i]      = (volume.world.linear().inverse().transpose() * face.normal).normalized();
                }
        m_assembly->apart = apart;
        const Transform3d turn = turn_to(normals[0], -normals[1]);
        const Transform3d by   = Geometry::translation_transform(middles[1]) * turn * Geometry::translation_transform(-middles[0]);
        move_assembled(json::array({from.instance_id}), [&](const Transform3d &old) { return Transform3d(by * old); });
        m_assembly->face.reset();
        view.set_marks({});
    }, ONLY_PLATES);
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
