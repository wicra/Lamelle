// Text raised from a surface, or carved into it.
#include "util.hpp"

#include <boost/algorithm/string.hpp>

#include "libslic3r/Emboss.hpp"

namespace sc {
namespace {
// Letters start a little inside the object, so that they hold on a curved surface and leave no thin skin when carved.
constexpr double INSIDE = 1.;

Emboss::FontFileWithCache open_font(const std::string &path)
{
    Emboss::FontFileWithCache font(Emboss::create_font_file(path.c_str()));
    if (font.font_file == nullptr || font.font_file->infos.empty()) throw UserError(tr("The selected font can't be used."));
    return font;
}
} // namespace

// {instance, text, size: height of capitals, depth, carve, point, normal, angle, font, volume: the one to replace}
void Engine::put_text(const json &a)
{
    ModelInstance *instance = instance_by_id(a.at("instance").get<size_t>());
    ModelObject   *object   = instance->get_object();
    std::string    text     = a.at("text");
    boost::trim(text);
    const double size = a.value("size", 10.), depth = a.value("depth", 1.);
    if (text.empty()) throw UserError("Empty text");
    if (!(size >= 0.5 && size <= 1000.) || !(depth >= 0.05 && depth <= 200.)) throw UserError(tr("Value is out of range."));

    Emboss::FontFileWithCache font = open_font(a.value("font", std::string()).empty() ? m_resources + "/fonts/text.ttf" : a["font"].get<std::string>());
    FontProp                  style(10.f);
    // The size of a font is the one of its lines: what people measure is the height of a capital.
    const BoundingBox capital = get_extents(Emboss::text2shapes(font, "H", style).expolygons);
    const double      height  = capital.defined ? capital.size().y() * Emboss::get_text_shape_scale(style, *font.font_file) : 0.;
    style.size_in_mm          = float(height > 0.1 ? 10. * size / height : size);

    const ExPolygons shapes = Emboss::text2shapes(font, text.c_str(), style).expolygons;
    if (shapes.empty()) throw UserError(tr("The selected font can't be used."));
    const double scale  = Emboss::get_text_shape_scale(style, *font.font_file);
    const bool   carve  = a.value("carve", false);
    auto         solid  = std::make_unique<Emboss::ProjectZ>((depth + INSIDE) / scale);
    TriangleMesh mesh(Emboss::polygons2model(shapes, Emboss::ProjectScale(std::move(solid), scale)));
    if (mesh.empty()) throw UserError(tr("The selected font can't be used."));
    mesh.translate(0.f, 0.f, float(carve ? -depth : -INSIDE));

    const Vec3d       normal = to_vec3(a.at("normal")).normalized();
    const Transform3d world  = Emboss::create_transformation_onto_surface(to_vec3(a.at("point")), normal) *
                              Geometry::rotation_transform(Vec3d(0., 0., radians(a.value("angle", 0.))));

    int extruder = 0;
    if (a.contains("volume") && !a["volume"].is_null()) {
        ModelVolume *old = volume_by_id(a["volume"].get<size_t>());
        if (old->get_object() == object && object->volumes.size() > 1) {
            extruder = std::max(0, old->config.has("extruder") ? old->config.extruder() : 0);
            object->delete_volume(size_t(std::find(object->volumes.begin(), object->volumes.end(), old) - object->volumes.begin()));
        }
    }
    ModelVolume *volume = object->add_volume(std::move(mesh), carve ? ModelVolumeType::NEGATIVE_VOLUME : ModelVolumeType::MODEL_PART, false);
    boost::replace_all(text, "\n", " ");
    volume->name = text;
    if (!carve) volume->config.set("extruder", extruder);
    volume->set_transformation(Geometry::Transformation(instance->get_matrix().inverse() * world));
    m_added_volume = volume->id().id;
    object->sort_volumes(true);
    object->invalidate_bounding_box();
}
} // namespace sc
