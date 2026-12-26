// Moving, turning and sizing: copies of objects on the plate, or a part inside its object. Everything is asked for along the
// axes of the plate, as the eye and the finger see them.
#include "util.hpp"

#include "libslic3r/Orient.hpp"

namespace sc {
namespace {
// The same factors along its own axes, whatever way it is turned. When these are askew it would no longer be square: the
// proportions are then kept, with the factor that changes most.
Matrix3d sized(const Matrix3d &world, const Vec3d &by)
{
    const Matrix3d own   = world.inverse() * by.asDiagonal() * world;
    const Matrix3d along = own.diagonal().asDiagonal();
    if ((own - along).cwiseAbs().maxCoeff() < 1e-3) return world * along;
    double most = by.x();
    for (const double factor : {by.y(), by.z()})
        if (std::abs(std::log(factor)) > std::abs(std::log(most))) most = factor;
    return world * most;
}

Transform3d with_linear(const Transform3d &from, const Matrix3d &linear)
{
    Transform3d to = from;
    to.linear()    = linear;
    return to;
}
} // namespace

// Each of its own axes lies along one of the plate: it can be sized along one of them only.
bool square_to_plate(const Matrix3d &world)
{
    for (int i = 0; i < 3; ++i)
        if (world.col(i).cwiseAbs().maxCoeff() < world.col(i).norm() * (1. - 1e-6)) return false;
    return true;
}

// A cylinder or a cone that stands: it has a diameter. Only simple shapes are looked at.
bool round_on_plate(const TriangleMesh &mesh, const Matrix3d &world)
{
    if (mesh.its.vertices.size() > 2000 || mesh.its.vertices.size() < 9) return false;
    std::vector<Vec2d> points;
    BoundingBoxf       box;
    for (const Vec3f &vertex : mesh.its.vertices) {
        points.push_back((world * vertex.cast<double>()).head<2>());
        box.merge(points.back());
    }
    const double radius = box.size().x() / 2., play = radius * 1e-3;
    if (radius <= 0. || std::abs(box.size().y() / 2. - radius) > play) return false;
    return std::all_of(points.begin(), points.end(), [&](const Vec2d &p) {
        const double far = (p - box.center()).norm();
        return far < play || std::abs(far - radius) < play;
    });
}

// The copy in which a part is seen: {instance}, or the first one.
ModelInstance *Engine::instance_showing(const ModelVolume &volume, const json &args)
{
    ModelObject *object = object_by_id(volume.get_object()->id().id);
    if (args.contains("instance"))
        if (ModelInstance *instance = instance_by_id(args["instance"].get<size_t>()); instance->get_object() == object) return instance;
    return object->instances.front();
}

// The core lowers all the copies together, until the lowest one is on the bed: here each one is, even when they do not lean the same way.
void to_bed(ModelObject &object)
{
    object.ensure_on_bed();
    for (size_t i = 0; object.instances.size() > 1 && i < object.instances.size(); ++i) {
        const ModelInstance &instance = *object.instances[i];
        if (!instance.auto_drop) continue;
        if (const ModelInstance &last = *object.instances[i == 0 ? 0 : i - 1]; i > 0 && last.auto_drop && last.get_offset().z() == instance.get_offset().z() &&
            last.get_matrix_no_offset().linear().row(2) == instance.get_matrix_no_offset().linear().row(2))
            continue; // as high as the one before
        if (const double low = object.instance_bounding_box(i).min.z(); std::abs(low) > 1e-4) object.translate_instance(i, -low * Vec3d::UnitZ());
    }
}

// What moved stands on the plate again.
void Engine::settle(ModelInstance &instance)
{
    ModelObject *object = instance.get_object();
    object->invalidate_bounding_box();
    if (instance.auto_drop) to_bed(*object);
    forget_lost_ears(*object);
}

void Engine::settle(ModelObject &object)
{
    object.invalidate_bounding_box();
    if (object.instances.front()->auto_drop) to_bed(object);
    forget_lost_ears(object);
}

// Changes what {instances} or {volume, instance?} is on the plate, but where it stands: from its matrix there to the next one.
void Engine::reshape(const json &args, const std::function<Matrix3d(const Matrix3d &)> &change)
{
    if (args.contains("volume")) {
        ModelVolume   *volume = volume_by_id(args["volume"].get<size_t>());
        const Matrix3d object = instance_showing(*volume, args)->get_matrix().linear();
        volume->set_transformation(with_linear(volume->get_matrix(), object.inverse() * change(object * volume->get_matrix().linear())));
        follow_surface(*volume);
        settle(*volume->get_object());
        return;
    }
    for (ModelInstance *instance : instances_of(args)) {
        instance->set_transformation(Geometry::Transformation(with_linear(instance->get_matrix(), change(instance->get_matrix().linear()))));
        settle(*instance);
    }
}

void Engine::register_transform()
{
    // {delta, lift: stays in the air, or in the plate, where that puts it}
    m_methods["move"] = edit("Move", [this](const json &a) {
        const Vec3d delta = to_vec3(a.at("delta"));
        if (a.contains("volume")) {
            ModelVolume *volume = volume_by_id(a["volume"].get<size_t>());
            volume->set_offset(volume->get_offset() + instance_showing(*volume, a)->get_matrix().linear().inverse() * delta);
            follow_surface(*volume);
            settle(*volume->get_object());
            return;
        }
        for (ModelInstance *instance : instances_of(a)) {
            instance->set_offset(instance->get_offset() + delta);
            instance->get_object()->invalidate_bounding_box();
            // Else it falls back on the plate at once.
            if (a.value("lift", false)) instance->auto_drop = std::abs(instance->get_object()->instance_bounding_box(*instance).min.z()) < 1e-4;
            settle(*instance);
        }
    });
    // Around its own centre. {axis: [x, y, z], angle: degrees}
    m_methods["rotate"] = edit("Rotate", [this](const json &a) {
        const Vec3d    axis = to_vec3(a.at("axis")).normalized();
        const Matrix3d turn = Eigen::AngleAxisd(radians(a.at("angle").get<double>()), axis).toRotationMatrix();
        reshape(a, [&](const Matrix3d &world) { return Matrix3d(turn * world); });
    });
    // {by: [x, y, z]}: factors
    m_methods["scale"] = edit("Scale", [this](const json &a) {
        const Vec3d by = to_vec3(a.at("by"));
        if (!(by.minCoeff() > 1e-6 && by.maxCoeff() < 1e6)) throw UserError(tr("Invalid value"));
        reshape(a, [&](const Matrix3d &world) { return sized(world, by); });
    });
    // {axis: 0, 1 or 2}: what is on one side of its centre goes to the other
    m_methods["mirror"] = edit("Mirror", [this](const json &a) {
        const int axis = a.at("axis").get<int>();
        if (axis < 0 || axis > 2) throw std::invalid_argument("axis: 0, 1 or 2");
        Vec3d sides = Vec3d::Ones();
        sides[axis] = -1.;
        reshape(a, [&](const Matrix3d &world) { return Matrix3d(sides.asDiagonal() * world); });
    });
    // As it was in its file.
    m_methods["reset"] = edit("Reset", [this](const json &a) {
        if (a.contains("volume")) {
            ModelVolume *volume = volume_by_id(a["volume"].get<size_t>());
            volume->set_transformation(with_linear(volume->get_matrix(), Matrix3d::Identity()));
            follow_surface(*volume);
            settle(*volume->get_object());
            return;
        }
        reshape(a, [](const Matrix3d &) { return Matrix3d(Matrix3d::Identity()); });
    });
    // {volume}: long enough along its own height, whatever way it is turned, to come out of the object on both sides.
    m_methods["pierce"] = edit("Scale", [this](const json &a) {
        ModelVolume      *volume = volume_by_id(a.at("volume").get<size_t>());
        ModelObject      *object = volume->get_object();
        const Transform3d there  = object->instances.front()->get_matrix();
        BoundingBoxf3     solid;
        for (const ModelVolume *other : object->volumes)
            if (other != volume && other->is_model_part()) solid.merge(other->mesh().transformed_bounding_box(there * other->get_matrix()));
        if (!solid.defined) throw UserError("no-overlap");
        const BoundingBoxf3 own  = volume->mesh().bounding_box();
        const Transform3d   from = there * volume->get_matrix();
        const Vec3d         along = from.linear().col(2).normalized(), at = from * own.center();
        double              low = std::numeric_limits<double>::max(), high = -low;
        for (int i = 0; i < 8; ++i) {
            const Vec3d corner(i & 1 ? solid.max.x() : solid.min.x(), i & 2 ? solid.max.y() : solid.min.y(), i & 4 ? solid.max.z() : solid.min.z());
            low  = std::min(low, (corner - at).dot(along));
            high = std::max(high, (corner - at).dot(along));
        }
        Matrix3d linear = from.linear();
        linear.col(2)   = along * (high - low + 2.) / own.size().z();
        volume->set_transformation(with_linear(volume->get_matrix(), there.linear().inverse() * linear));
        const Vec3d now = there * volume->get_matrix() * own.center();
        volume->set_offset(volume->get_offset() + there.linear().inverse() * (at + (low + high) / 2. * along - now));
        settle(*object);
    });
    m_methods["fit"] = edit("Scale to fit", [this](const json &a) {
        const Vec3d bed = m_volume.bounding_volume().size() - Vec3d(2., 2., 0.1);
        for (ModelInstance *instance : instances_of(a)) {
            const Vec3d  size  = instance->get_object()->instance_bounding_box(*instance).size();
            const double ratio = bed.cwiseQuotient(size).minCoeff();
            instance->set_transformation(Geometry::Transformation(with_linear(instance->get_matrix(), instance->get_matrix().linear() * ratio)));
            settle(*instance);
            const Vec3d center = instance->get_object()->instance_bounding_box(*instance).center();
            Vec3d       offset = instance->get_offset();
            offset.x() += m_volume.bed_center().x() - center.x();
            offset.y() += m_volume.bed_center().y() - center.y();
            instance->set_offset(offset);
            settle(*instance);
        }
    });
    // Puts a face, given by its outward normal in world coordinates, on the plate.
    m_methods["layflat"] = edit("Lay on face", [this](const json &a) {
        const Matrix3d turn = Eigen::Quaterniond().setFromTwoVectors(to_vec3(a.at("normal")).normalized(), -Vec3d::UnitZ()).toRotationMatrix();
        reshape({{"instances", {a.at("instance")}}}, [&](const Matrix3d &world) { return Matrix3d(turn * world); });
    });
    m_methods["drop"] = edit("Drop", [this](const json &a) {
        const bool drop = a.value("auto", true);
        for (ModelInstance *instance : instances_of(a)) {
            instance->auto_drop = drop;
            if (drop) to_bed(*instance->get_object());
        }
    });
    m_methods["orient"] = edit("Auto orientation", [this](const json &a) {
        const DynamicPrintConfig config = full_config();
        orientation::OrientMeshs meshes, fixed;
        for (ModelInstance *instance : instances_of(a)) {
            orientation::OrientMesh item;
            const ModelObject      *object = instance->get_object();
            item.name                      = object->name;
            item.mesh                      = object->mesh();
            const auto *angle              = object->config.option("support_threshold_angle");
            item.overhang_angle            = angle == nullptr ? config.opt_int("support_threshold_angle") : angle->getInt();
            item.setter                    = [this, instance](const orientation::OrientMesh &result) {
                instance->rotate(result.rotation_matrix);
                instance->get_object()->invalidate_bounding_box();
                to_bed(*instance->get_object());
                forget_lost_ears(*instance->get_object());
            };
            meshes.push_back(std::move(item));
        }
        orientation::OrientParams params;
        if (a.value("minimizeArea", false)) {
            orientation::OrientParamsArea area;
            static_assert(sizeof(params) == sizeof(area));
            std::memcpy(static_cast<void *>(&params), &area, offsetof(orientation::OrientParams, progressind));
            params.min_volume = false;
        } else
            params.min_volume = true;
        params.progressind = [](unsigned, std::string) {};
        orientation::orient(meshes, fixed, params);
        for (auto &item : meshes) item.apply();
    });
}
} // namespace sc
