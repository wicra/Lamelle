// Texts and drawings: raised from an object, carved into it or level with it, flat or along its surface; or objects by themselves.
// They are kept in projects as the desktop does, and either can change what the other made. The surfaces are those of the desktop
// (EmbossJob.cpp and TextLines.cpp), computed here in the coordinates of the shape.
#include "util.hpp"

#include <cwctype>

#include <boost/algorithm/string.hpp>
#include <boost/filesystem.hpp>
#include <boost/nowide/convert.hpp>

#include "libslic3r/AABBMesh.hpp"
#include "libslic3r/AABBTreeLines.hpp"
#include "libslic3r/ClipperUtils.hpp"
#include "libslic3r/CutSurface.hpp"
#include "libslic3r/Emboss.hpp"
#include "libslic3r/ExPolygonsIndex.hpp"
#include "libslic3r/NSVGUtils.hpp"
#include "libslic3r/TriangleMeshSlicer.hpp"

namespace fs = boost::filesystem;

namespace sc {
namespace {
using Meshes = std::vector<indexed_triangle_set>;

// How far a shape goes into the surface it is on, or out of it when it is carved: they share no face.
constexpr double SKIN = 0.015;
// How far flat letters reach for a curved surface.
constexpr double DEEPEST = 10.;
// More triangles than this under a shape, and nobody looks whether they are one flat face.
constexpr size_t FLAT_FACE = 5000;
constexpr double ACROSS    = 5.; // the desktop looks this far around a letter for the way it faces, in mm

constexpr char DEFAULT_FONT[] = "text.ttf";
// Those of Android that have what the others lack, smallest first.
constexpr const char *BACKUP_FONTS[] = {"Roboto-Regular.ttf", "NotoSansSymbols-Regular-Subsetted.ttf", "NotoSansSymbols-Regular-Subsetted2.ttf", "NotoSansCJK-Regular.ttc"};

struct Failed : std::runtime_error // there is no surface where the shape is
{
    Failed() : std::runtime_error("no surface") {}
};

// From one height to another above the surface.
indexed_triangle_set prism(const ExPolygons &shapes, double scale, double low, double high)
{
    indexed_triangle_set mesh = Emboss::polygons2model(shapes, Emboss::ProjectScale(std::make_unique<Emboss::ProjectZ>((high - low) / scale), scale));
    its_translate(mesh, Vec3f(0.f, 0.f, float(low)));
    return mesh;
}

// What sees the shape from in front, turned this way, between two heights. A little more on both sides.
Emboss::OrthoProject facing(const Transform3d &turn, double scale, double low, double high)
{
    Transform3d from = turn;
    from.translate(Vec3d(0., 0., low - 1.));
    from.scale(scale);
    return Emboss::OrthoProject(from, turn.linear() * Vec3d(0., 0., high - low + 2.));
}

// The surface under a shape, seen from it.
SurfaceCut surface_under(const ExPolygons &shapes, double scale, const Transform3d &turn, const Meshes &pieces, double low, double high)
{
    // A corner of the shape exactly on a corner of the mesh is too much for the cut: elsewhere by less than a micron, it is not there.
    constexpr int TRIES = 4;
    for (int i = 0;; ++i) {
        Transform3d there = turn;
        there.translate(Vec3d(0.00037, 0.00023, 0.) * i);
        there.rotate(Eigen::AngleAxisd(0.00001 * i, Vec3d::UnitZ()));
        try {
            // The last number: where the shape is on the way. The surface nearest to it is the one wanted.
            return cut_surface(shapes, pieces, facing(there, scale, low, high), float((1. - low) / (high - low + 2.)));
        } catch (const std::exception &) {
            if (i + 1 == TRIES) return {};
        }
    }
}

// The surface under a shape, closed: from `front` above it to `back`. Nothing when there is no surface. covered: in mm2, seen from in front
indexed_triangle_set along_surface(const ExPolygons &shapes, double scale, const Transform3d &turn, const Meshes &pieces, double front, double back, double &covered)
{
    const BoundingBox box = get_extents(shapes);
    const Transform3d own = turn.inverse();
    BoundingBoxf3     room;
    Meshes            near;
    for (const indexed_triangle_set &piece : pieces) {
        indexed_triangle_set part = its_cut_AoI(piece, box, facing(turn, scale, 0., 1.));
        if (part.indices.empty()) continue;
        for (const Vec3f &vertex : part.vertices) room.merge(own * vertex.cast<double>());
        near.push_back(std::move(part));
    }
    if (near.empty()) return {};
    SurfaceCut cut = surface_under(shapes, scale, turn, near, room.min.z(), room.max.z());
    if (cut.empty()) return {};
    its_transform(cut, Transform3d(Geometry::translation_transform(Vec3d(0., 0., front)) * own));
    for (const auto &triangle : cut.indices) {
        const Vec2d a = cut.vertices[triangle[0]].head<2>().cast<double>(), b = cut.vertices[triangle[1]].head<2>().cast<double>(), c = cut.vertices[triangle[2]].head<2>().cast<double>();
        covered += cross2(Vec2d(b - a), Vec2d(c - a)) / 2.;
    }
    indexed_triangle_set solid = cut2model(cut, Emboss::OrthoProject3d(Vec3d(0., 0., back - front)));
    its_transform(solid, turn);
    return solid;
}

// The whole shape lies on one flat face: there is nothing to follow, and plain letters are exact.
bool on_flat_face(const ExPolygons &shapes, double scale, const Meshes &pieces)
{
    ExPolygons drawn = shapes;
    for (ExPolygon &shape : drawn) shape.scale(scale / SCALING_FACTOR);
    const BoundingBox box = get_extents(drawn);
    Polygons          faces;
    for (const indexed_triangle_set &piece : pieces)
        for (const auto &triangle : piece.indices) {
            const Vec3f &a = piece.vertices[triangle[0]], &b = piece.vertices[triangle[1]], &c = piece.vertices[triangle[2]];
            if (std::max({std::abs(a.z()), std::abs(b.z()), std::abs(c.z())}) > 1e-3f) continue;
            const Polygon face({Point::new_scale(a.x(), a.y()), Point::new_scale(b.x(), b.y()), Point::new_scale(c.x(), c.y())});
            if (face.area() <= 0. || !box.overlap(get_extents(face))) continue;
            if (faces.size() == FLAT_FACE) return false;
            faces.push_back(face);
        }
    return !faces.empty() && area(diff_ex(drawn, offset(union_(faces), scaled<float>(0.001)))) < scaled<double>(0.01) * scaled<double>(0.01);
}

// How far the surface goes away from a flat shape: under it, or over it when it is carved. covered: in mm2, how much of it has a surface near
double reach(const ExPolygons &shapes, double scale, const Meshes &pieces, bool outside, double &covered)
{
    const BoundingBox    box = get_extents(shapes);
    indexed_triangle_set near;
    for (const indexed_triangle_set &piece : pieces) its_merge(near, its_cut_AoI(piece, box, facing(Transform3d::Identity(), scale, 0., 1.)));
    if (near.indices.empty()) return SKIN;
    const AABBMesh mesh(near);
    double         far  = 0.;
    int            met = 0, all = 0;
    auto           look = [&](const Vec2d &at) {
        std::optional<double> height;
        for (const AABBMesh::hit_result &hit : mesh.query_ray_hits(Vec3d(at.x(), at.y(), DEEPEST), -Vec3d::UnitZ())) {
            const double z = DEEPEST - hit.distance();
            if (z >= -DEEPEST && hit.normal().z() > 0. && (!height || std::abs(z) < std::abs(*height))) height = z;
        }
        if (height) far = std::max(far, outside ? -*height : *height);
        ++all;
        if (height) ++met;
    };
    for (const ExPolygon &shape : shapes) {
        for (const Point &point : shape.contour.points) look(point.cast<double>() * scale);
        for (const Polygon &hole : shape.holes)
            for (const Point &point : hole.points) look(point.cast<double>() * scale);
    }
    constexpr int STEPS = 24;
    for (int i = 1; i < STEPS; ++i)
        for (int j = 1; j < STEPS; ++j) {
            const Point point(box.min.x() + coord_t(double(box.size().x()) * i / STEPS), box.min.y() + coord_t(double(box.size().y()) * j / STEPS));
            if (std::any_of(shapes.begin(), shapes.end(), [&](const ExPolygon &shape) { return shape.contains(point); })) look(point.cast<double>() * scale);
        }
    covered += area(shapes) * scale * scale * met / std::max(all, 1);
    return std::clamp(far + SKIN, SKIN, DEEPEST);
}

// Where the lines of a text go around the object: the outlines nearest to its middle, at the height of each.
Emboss::TextLines lines_around(const Meshes &pieces, const Emboss::FontFile &font, const FontProp &prop, unsigned count)
{
    const double      height = Emboss::get_line_height(font, prop) * Emboss::get_text_shape_scale(prop, font);
    const double      first  = prop.size_in_mm / 3. + Emboss::get_align_y_offset_in_mm(prop.align.second, count, font, prop);
    MeshSlicingParams params;
    params.trafo = Eigen::AngleAxisd(PI / 2., Vec3d::UnitX()); // across the letters
    auto outlines = [&](float at) {
        Polygons found;
        for (const indexed_triangle_set &piece : pieces) append(found, slice_mesh(piece, at, params));
        return union_ex(found);
    };
    Emboss::TextLines lines;
    for (unsigned i = 0; i < count; ++i) {
        const float y        = float(first - i * height);
        ExPolygons  outline  = outlines(y);
        if (outline.empty()) outline = outlines(0.f); // a line beyond the edge of the object
        if (outline.empty()) throw Failed();
        const std::vector<Linef> sides = to_linesf(outline);
        const auto               tree  = AABBTreeLines::build_aabb_tree_over_indexed_lines(sides);
        size_t                   side  = 0;
        Vec2d                    point = Vec2d::Zero();
        AABBTreeLines::squared_distance_to_indexed_lines(sides, tree, Vec2d(0., 0.), side, point);
        const ExPolygonsIndices all(outline);
        const ExPolygonsIndex   index = all.cvt(static_cast<uint32_t>(side));
        const ExPolygon        &shape = outline[index.expolygons_index];
        lines.push_back({index.is_contour() ? shape.contour : shape.holes[index.hole_index()], PolygonPoint{index.point_index, point.cast<coord_t>()}, y});
    }
    return lines;
}

// Every letter where it is on the way around the object, facing it.
indexed_triangle_set around(const EmbossShape &shape, const FontProp &prop, const Emboss::FontFile &font, const Meshes &pieces, double front, double back, double &covered)
{
    std::vector<BoundingBoxes> boxes(1);
    for (const ExPolygonsWithId &letter : shape.shapes_with_ids) {
        boxes.back().push_back(letter.expoly.empty() ? BoundingBox() : get_extents(letter.expoly));
        if (letter.id == Emboss::ENTER_UNICODE) boxes.emplace_back();
    }
    const Emboss::TextLines lines = lines_around(pieces, font, prop, unsigned(boxes.size()));
    indexed_triangle_set    result;
    size_t                  next = 0;
    for (size_t l = 0; l < lines.size(); ++l) {
        const PolygonPoints       places = Emboss::sample_slice(lines[l], boxes[l], shape.scale);
        const std::vector<double> angles = Emboss::calculate_angles(int32_t(scaled<double>(ACROSS)), places, lines[l].polygon);
        for (size_t i = 0; i < boxes[l].size(); ++i, ++next) {
            if (!boxes[l][i].defined) continue;
            const Vec2d at   = unscale(places[i].point);
            Transform3d turn = Transform3d::Identity();
            turn.translate(Vec3d(at.x(), 0., -at.y()));
            turn.rotate(Eigen::AngleAxisd(angles[i] + PI / 2., Vec3d::UnitY()));
            ExPolygons letter = shape.shapes_with_ids[next].expoly;
            for (ExPolygon &part : letter) part.translate(Point(-boxes[l][i].center().x(), 0));
            indexed_triangle_set made;
            if (shape.projection.use_surface) made = along_surface(letter, shape.scale, turn, pieces, front, back, covered);
            else {
                made = prism(letter, shape.scale, back, front);
                its_transform(made, turn);
                covered += area(letter) * shape.scale * shape.scale;
            }
            its_merge(result, made);
        }
    }
    return result;
}

// The last one stays open: a text is changed many times in a row. Its letters are not kept, they depend on the style.
Emboss::FontFileWithCache open_font(const std::string &path)
{
    static std::string                             last;
    static std::shared_ptr<const Emboss::FontFile> file;
    if (file == nullptr || last != path) {
        file = Emboss::create_font_file(path.c_str());
        last = path;
    }
    Emboss::FontFileWithCache font;
    if (file == nullptr || file->infos.empty()) return font;
    font.font_file = file;
    font.cache     = std::make_shared<Emboss::Glyphs>();
    return font;
}

double height_of_capitals(Emboss::FontFileWithCache font) // of letters of 10 mm
{
    const FontProp plain(10.f);
    font.cache                = std::make_shared<Emboss::Glyphs>();
    const BoundingBox capital = get_extents(Emboss::text2shapes(font, "H", plain).expolygons);
    const double      height  = capital.defined ? double(capital.size().y()) * Emboss::get_text_shape_scale(plain, *font.font_file) : 0.;
    return height > 0.1 ? height : 7.;
}

// Written another way: "Arial Black" and "arial-black".
bool same_name(const std::string &name, const std::string &other)
{
    auto plain = [](std::string text) {
        text.erase(std::remove_if(text.begin(), text.end(), [](unsigned char c) { return c < 128 && !std::isalnum(c); }), text.end());
        return boost::to_lower_copy(text);
    };
    return !name.empty() && plain(name) == plain(other);
}

Vec3d lengths(const Transform3d &world) { return {world.linear().col(0).norm(), world.linear().col(1).norm(), world.linear().col(2).norm()}; }

const char *wrap_name(const EmbossShape &shape, const std::optional<TextConfiguration> &text)
{
    const bool letters = text && text->style.prop.per_glyph;
    return shape.projection.use_surface ? (letters ? "around" : "surface") : (letters ? "letters" : "flat");
}

double middle(const EmbossShape &shape)
{
    const BoundingBox box = get_extents(shape.shapes_with_ids);
    return 0.5 * double(box.min.x() + box.max.x()) * shape.scale;
}

double natural_width(const EmbossShape &shape)
{
    const BoundingBox box = get_extents(shape.shapes_with_ids);
    return box.defined ? double(box.size().x()) * shape.scale : 0.;
}
} // namespace

// As it was made: a project file moves the middle of the mesh.
Transform3d place_of(const ModelVolume &volume)
{
    const auto &moved = volume.emboss_shape->fix_3mf_tr;
    return moved ? Transform3d(volume.get_matrix() * moved->inverse()) : volume.get_matrix();
}

// A text or a drawing, before it meets an object.
struct Engine::Stamp
{
    EmbossShape                      shape;
    std::optional<TextConfiguration> text;
    Emboss::FontFileWithCache        font;
    std::string                      missing;    // letters that no font has
    double                           beside = 0; // how much of it found no surface: 1 for all
    bool                             flat   = false; // it is on one flat face

    ExPolygons outline() { return union_with_delta(shape, Emboss::UNION_DELTA, Emboss::UNION_MAX_ITERATIN); }

    // The solid parts of an object, but one, in the coordinates of the shape when it is there.
    static Meshes solids(const ModelObject *object, const ModelVolume *without, const Transform3d &place)
    {
        Meshes pieces;
        for (const ModelVolume *volume : object == nullptr ? ModelVolumePtrs() : object->volumes) {
            if (volume == without || !volume->is_model_part() || volume->mesh().empty()) continue;
            pieces.push_back(volume->mesh().its);
            its_transform(pieces.back(), Transform3d(place.inverse() * volume->get_matrix()), true);
        }
        return pieces;
    }

    // What it makes on them, or on nothing.
    TriangleMesh on(const ModelObject *object, const ModelVolume *without, const Transform3d &place, bool outside)
    {
        const Meshes pieces = solids(object, without, place);
        const double depth = shape.projection.depth, front = outside ? depth : SKIN, back = outside ? -SKIN : -depth;
        indexed_triangle_set made;
        double               covered = 0.;
        const ExPolygons     whole   = outline();
        const double         wanted  = area(whole) * shape.scale * shape.scale;
        flat                         = on_flat_face(whole, shape.scale, pieces);
        if (text && text->style.prop.per_glyph && !pieces.empty()) made = around(shape, text->style.prop, *font.font_file, pieces, front, back, covered);
        else {
            if (pieces.empty() || flat) covered = wanted;
            if (pieces.empty()) made = prism(whole, shape.scale, 0., depth);
            else if (shape.projection.use_surface)
                made = covered > 0. ? prism(whole, shape.scale, back, front) : along_surface(whole, shape.scale, Transform3d::Identity(), pieces, front, back, covered);
            else {
                const double more = covered > 0. ? SKIN : reach(whole, shape.scale, pieces, outside, covered);
                made              = prism(whole, shape.scale, outside ? -more : back, outside ? front : more);
            }
        }
        if (made.indices.empty()) throw Failed();
        beside = std::clamp(1. - covered / wanted, 0., 1.);
        return TriangleMesh(std::move(made));
    }
};

// By its path when the app gives one, or by the name of its file: a project does not say where to look. Empty: not here.
std::string Engine::font_path(const std::string &name) const
{
    if (name.empty()) return m_resources + "/fonts/" + DEFAULT_FONT;
    const std::string file = fs::path(name).filename().string();
    for (const std::string &folder : {m_data + "/fonts/", std::string("/system/fonts/"), m_resources + "/fonts/"})
        if (boost::system::error_code error; !file.empty() && fs::is_regular_file(folder + file, error)) return folder + file;
    return {};
}

// The one of a text: made here, or on a computer, which knows it by its name.
std::string Engine::font_path(const EmbossStyle &style) const
{
    if (style.type == EmbossStyle::Type::file_path)
        if (const std::string path = font_path(style.path); !path.empty()) return path;
    boost::system::error_code error;
    for (const std::string &folder : {m_data + "/fonts", m_resources + "/fonts"})
        for (fs::directory_iterator entry(folder, error), end; !error && entry != end; entry.increment(error))
            for (const std::string &name : {style.prop.face_name.value_or(""), style.name})
                if (same_name(name, entry->path().stem().string())) return entry->path().string();
    return {};
}

// Its letters, with the fonts that have those that the first one lacks.
Engine::Stamp Engine::stamp(TextConfiguration text, const std::string &font, const std::vector<std::string> &backup)
{
    Stamp stamp;
    stamp.font = open_font(font);
    if (!stamp.font.has_value()) throw UserError(tr("The selected font can't be used."));
    if (text.style.prop.collection_number.value_or(0) >= stamp.font.font_file->infos.size()) text.style.prop.collection_number.reset();

    std::optional<std::vector<Emboss::FontFileWithCache>> others; // opened when a letter needs them
    auto                                                  open = [&]() {
        if (others) return *others;
        others.emplace();
        for (const std::string &path : backup)
            if (path != font && fs::exists(path))
                if (Emboss::FontFileWithCache other(Emboss::create_font_file(path.c_str())); other.font_file != nullptr && !other.font_file->infos.empty()) others->push_back(other);
        return *others;
    };
    const std::wstring letters  = boost::nowide::widen(text.text);
    stamp.shape.shapes_with_ids = Emboss::text2vshapes_with_backup(stamp.font, letters, text.style.prop, [] { return false; }, open);
    stamp.shape.scale           = Emboss::get_text_shape_scale(text.style.prop, *stamp.font.font_file);
    std::wstring missing;
    bool         any = false;
    for (size_t i = 0; i < stamp.shape.shapes_with_ids.size(); ++i) {
        any |= !stamp.shape.shapes_with_ids[i].expoly.empty();
        if (stamp.shape.shapes_with_ids[i].expoly.empty() && !std::iswspace(wint_t(letters[i])) && missing.find(letters[i]) == std::wstring::npos) missing += letters[i];
    }
    if (!any) throw UserError(tr("The selected font can't be used."));
    stamp.missing = boost::nowide::narrow(missing);
    stamp.text    = std::move(text);
    return stamp;
}

// The outlines of a drawing: finer when it will be large.
Engine::Stamp Engine::stamp(EmbossShape::SvgFile file, double scale)
{
    Stamp            stamp;
    const NSVGimage *image = init_image(file);
    if (image == nullptr) throw UserError(tr("Loading of a model file failed."));
    const double tolerance      = 0.1 / SCALING_FACTOR / std::max(scale, 1e-3);
    stamp.shape.shapes_with_ids = create_shape_with_ids(*image, NSVGLineParams(tolerance * tolerance));
    if (!(natural_width(stamp.shape) > 0.)) throw UserError("empty-drawing");
    stamp.shape.svg_file = std::move(file);
    return stamp;
}

// The one a part was made with. Nothing when its font or its file is not here.
std::optional<Engine::Stamp> Engine::stamp_of(const ModelVolume &volume)
{
    if (!volume.emboss_shape) return std::nullopt;
    std::optional<Stamp> made;
    try {
        if (volume.is_text()) {
            const std::string font = font_path(volume.text_configuration->style);
            if (font.empty()) return std::nullopt;
            made = stamp(*volume.text_configuration, font, backup_fonts());
        } else {
            const auto &file = volume.emboss_shape->svg_file;
            if (!file || file->file_data == nullptr) return std::nullopt;
            made = stamp(*file, lengths(volume.get_matrix()).x());
        }
    } catch (const UserError &) {
        return std::nullopt;
    }
    made->shape.projection = volume.emboss_shape->projection;
    return made;
}

// How much of it the nozzle cannot draw: 1 for all. wide: how many times larger than its outlines it is.
double Engine::too_thin(const Stamp &made, double wide) const
{
    const auto  *nozzles = m_presets->printers.get_edited_preset().config.option<ConfigOptionFloats>("nozzle_diameter");
    const double line    = 0.85 * nozzles->values.front() / (made.shape.scale * wide);
    ExPolygons   all;
    for (const ExPolygonsWithId &one : made.shape.shapes_with_ids) append(all, one.expoly);
    all                = union_ex(all);
    const double whole = area(all);
    return whole > 0. && line > 0. ? std::clamp(1. - area(opening_ex(all, float(line / 2.))) / whole, 0., 1.) : 0.;
}

std::vector<std::string> Engine::backup_fonts() const
{
    std::vector<std::string> paths = {font_path(std::string())};
    for (const char *name : BACKUP_FONTS) paths.push_back(std::string("/system/fonts/") + name);
    return paths;
}

// {text, font, style} or {svg: path, name} or neither to keep the drawing it has; size: height of capitals, or width of the drawing;
// depth; {instance, point, normal, angle, type, wrap, extruder}: on an object, without a point in front of the user, or none for an
// object of its own; volume: the one it replaces. All on the plate and in mm.
void Engine::emboss(const json &a)
{
    auto given = [&](const char *key) { return a.contains(key) && !a[key].is_null(); };
    ModelVolume   *old      = given("volume") ? volume_by_id(a["volume"].get<size_t>()) : nullptr;
    ModelInstance *instance = given("instance") ? instance_by_id(a["instance"].get<size_t>()) : nullptr;
    ModelObject   *object   = instance != nullptr ? instance->get_object() : old != nullptr ? old->get_object() : nullptr;
    const ModelVolume *like = old;
    if (old != nullptr && old->get_object() != object) old = nullptr; // written there too
    if (object != nullptr && instance == nullptr) instance = object->instances.front();
    const bool   alone = object == nullptr || (old != nullptr && object->volumes.size() == 1);
    const double size = a.at("size"), depth = a.at("depth");
    if (!(size >= 0.5 && size <= 1000.) || !(depth >= 0.05 && depth <= 200.)) throw UserError(tr("Value is out of range."));

    const Transform3d there = alone ? Transform3d::Identity() : instance->get_matrix();
    // Mirrored or stretched on a computer: it stays so.
    double stretch = 1., mirror = 1.;
    if (old != nullptr && old->emboss_shape) {
        const Transform3d world = there * place_of(*old);
        stretch                 = lengths(world).x() / lengths(world).y();
        mirror                  = world.linear().determinant() < 0. ? -1. : 1.;
    }
    double      wide = 1.;
    Stamp       made;
    std::string name = a.value("name", std::string());
    if (given("text")) {
        TextConfiguration text;
        text.text = boost::replace_all_copy(a["text"].get<std::string>(), "\r", "");
        boost::trim(text.text);
        if (text.text.empty()) throw UserError(tr("The text is empty."));
        const std::string               wanted = a.value("font", std::string()), path = fs::exists(wanted) ? wanted : font_path(wanted);
        const Emboss::FontFileWithCache font   = open_font(path);
        if (!font.has_value()) throw UserError(tr("The selected font can't be used."));
        const json  style = a.value("style", json::object());
        const auto  em    = float(font.font_file->infos.front().unit_per_em);
        FontProp   &prop  = text.style.prop;
        prop.size_in_mm   = float(10. * size / height_of_capitals(font));
        if (const float bold = style.value("bold", 0.f); bold != 0.f) prop.boldness = std::clamp(bold, -5.f, 5.f) * em; // mm on each side
        if (const float skew = style.value("skew", 0.f); skew != 0.f) prop.skew = std::clamp(skew, -1.f, 1.f);
        if (const float gap = style.value("gap", 0.f); gap != 0.f) prop.char_gap = int(std::round(std::clamp(gap, -1.f, 5.f) * em)); // of the size of the font
        if (const float gap = style.value("lineGap", 0.f); gap != 0.f) prop.line_gap = int(std::round(std::clamp(gap, -1.f, 5.f) * em));
        const std::string align = style.value("align", std::string("center"));
        prop.align.first  = align == "left" ? FontProp::HorizontalAlign::left : align == "right" ? FontProp::HorizontalAlign::right : FontProp::HorizontalAlign::center;
        const std::string wrap = a.value("wrap", std::string("surface"));
        prop.per_glyph    = !alone && (wrap == "around" || wrap == "letters");
        text.style.type   = EmbossStyle::Type::file_path;
        text.style.path   = fs::path(path).filename().string();
        text.style.name   = fs::path(path).stem().string();
        prop.face_name    = text.style.name;
        name              = boost::replace_all_copy(text.text, "\n", " ");
        made              = stamp(std::move(text), path, a.contains("backup") ? a["backup"].get<std::vector<std::string>>() : backup_fonts());
    } else {
        EmbossShape::SvgFile file;
        if (given("svg")) {
            file.path      = name; // the project does not say where the file was
            file.file_data = read_from_disk(a["svg"].get<std::string>());
        } else if (like != nullptr && like->is_svg() && like->emboss_shape->svg_file) {
            file       = *like->emboss_shape->svg_file;
            file.image = nullptr;
            if (name.empty()) name = like->name;
        }
        if (file.file_data == nullptr) throw UserError("no-drawing");
        const double natural = natural_width(stamp(file, 1.).shape);
        wide                 = size / natural / stretch;
        made                 = stamp(std::move(file), wide);
        name                 = fs::path(name).stem().string();
    }
    made.shape.projection.depth       = depth;
    made.shape.projection.use_surface = !alone && (!a.contains("wrap") || a["wrap"] == "surface" || a["wrap"] == "around");

    // Aligned another way, its lines move, and not the whole text.
    double aside = 0.;
    if (made.text && old != nullptr && old->text_configuration && !given("point"))
        if (const auto &align = old->text_configuration->style.prop.align.first; align != made.text->style.prop.align.first) {
            TextConfiguration before       = *made.text;
            before.style.prop.align.first = align;
            aside                          = middle(stamp(std::move(before), font_path(made.text->style), backup_fonts()).shape) - middle(made.shape);
        }

    const ModelVolumeType type = alone ? ModelVolumeType::MODEL_PART : volume_type(a.value("type", std::string("part")));
    Transform3d           place = Transform3d::Identity();
    if (!alone) {
        Pick at;
        if (given("point")) {
            at.hit    = to_vec3(a["point"]);
            at.normal = to_vec3(a.at("normal"));
        } else if (old != nullptr) {
            const Transform3d world = there * (old->emboss_shape ? place_of(*old) : old->get_matrix());
            at.hit    = world.translation();
            at.normal = world.linear().col(2);
            // Aside is along the surface, by small steps.
            constexpr int STEPS = 24;
            Vec3d         step  = world.linear().col(0).normalized() * (aside / STEPS);
            for (int i = 0; i < STEPS && step.norm() > 1e-6; ++i) {
                if (!view.nearest(instance->id().id, old->id().id, at.hit + step, at)) break;
                step -= at.normal * step.dot(at.normal);
                step *= std::abs(aside) / STEPS / std::max(1e-9, step.norm());
            }
        } else {
            // With room for a word: the first letter is not alone for long.
            const BoundingBox drawn = get_extents(made.shape.shapes_with_ids);
            const double      room  = std::max(0.45 * drawn.size().cast<double>().norm() * made.shape.scale * wide, made.text ? 2. * size : 0.);
            if (!view.front(instance->id().id, room, at)) throw UserError(tr("There is no valid surface for text projection."));
        }
        place = there.inverse() * Emboss::create_transformation_onto_surface(at.hit, at.normal.normalized()) *
                Geometry::rotation_transform(Vec3d(0., 0., radians(a.value("angle", 0.))));
    } else if (old != nullptr)
        place = old->emboss_shape ? place_of(*old) : old->get_matrix();
    if (alone && old != nullptr) { // the way it stands, without its size
        const Vec3d by = lengths(place);
        place.linear() = place.linear() * Vec3d(1. / by.x(), 1. / by.y(), 1. / by.z()).asDiagonal();
        if (place.linear().determinant() < 0.) place.linear().col(0) *= -1.;
        place.translate(Vec3d(aside, 0., 0.));
    }
    place.linear() = place.linear() * Vec3d(wide * stretch * mirror, wide, 1.).asDiagonal();

    TriangleMesh mesh;
    auto        &follow = made.shape.projection.use_surface;
    try {
        mesh = made.on(alone ? nullptr : object, old, place, type == ModelVolumeType::MODEL_PART);
    } catch (const Failed &) {
        if (!follow && !(made.text && made.text->style.prop.per_glyph)) throw UserError(tr("There is no valid surface for text projection."));
        follow = false;
        if (made.text) made.text->style.prop.per_glyph = false;
        mesh   = made.on(object, old, place, type == ModelVolumeType::MODEL_PART);
        m_note = "emboss-flat";
    }

    const bool   had_room = alone && old != nullptr && !crowded(*object->instances.front());
    ModelVolume *volume   = old;
    if (volume == nullptr) {
        if (object == nullptr) {
            leave_file();
            object       = m_model.add_object();
            object->config.set("extruder", given("extruder") ? std::max(1, a["extruder"].get<int>()) : 1);
        }
        volume = object->add_volume(std::move(mesh), type, false);
    } else {
        give_mesh(*volume, std::move(mesh));
        volume->set_type(type);
    }
    if (alone) object->name = name;
    volume->name = name;
    volume->set_transformation(Geometry::Transformation(place));
    volume->source                         = {};
    volume->source.is_from_builtin_objects = true;
    const double thin                      = too_thin(made, wide);
    volume->text_configuration             = made.text;
    volume->emboss_shape                   = std::move(made.shape);
    if (type == ModelVolumeType::NEGATIVE_VOLUME) volume->config.erase("extruder");
    else if (given("extruder") && !alone) volume->config.set("extruder", a["extruder"].get<int>());
    else if (!volume->config.has("extruder") && !alone) volume->config.set("extruder", 0);
    m_emboss_missing = made.missing;
    m_emboss_beside  = made.beside;
    m_emboss_flat    = made.flat;
    m_emboss_thin    = thin;
    m_added_volume   = volume->id().id;
    object->sort_volumes(true);
    if (object->instances.empty()) return place_new({object});
    settle(*object);
    // Longer than it was, it makes way for the others.
    if (had_room && crowded(*object->instances.front())) make_room({object->instances.front()});
}

// How it was made, in the terms of the method above.
json Engine::embossed(const json &a)
{
    const ModelVolume *volume = volume_by_id(a.at("volume").get<size_t>());
    if (!volume->emboss_shape) throw UserError(tr("Invalid value"));
    const EmbossShape &shape  = *volume->emboss_shape;
    const ModelObject *object = volume->get_object();
    ModelInstance     *shown  = instance_showing(*volume, a);
    const Transform3d  world  = shown->get_matrix() * place_of(*volume);
    const Vec3d        by     = lengths(world);
    json state = {{"volume", volume->id().id},
                  {"instance", shown->id().id},
                  {"alone", object->volumes.size() == 1},
                  {"name", volume->name},
                  {"type", volume_type(volume->type())},
                  {"extruder", volume->extruder_id()},
                  {"depth", shape.projection.depth * by.z()},
                  {"wrap", wrap_name(shape, volume->text_configuration)},
                  {"point", to_json(Vec3d(world.translation()))},
                  {"normal", to_json(Vec3d(world.linear().col(2).normalized()))},
                  {"angle", degrees(Emboss::calc_up(world).value_or(0.f))}};
    if (volume->is_text()) {
        const EmbossStyle &style = volume->text_configuration->style;
        const FontProp    &prop  = style.prop;
        const std::string  path  = font_path(style);
        double             em = 2048., capitals = 7.;
        if (!path.empty())
            if (const Emboss::FontFileWithCache font = open_font(path); font.has_value()) {
                em       = font.font_file->infos.front().unit_per_em;
                capitals = height_of_capitals(font);
            }
        state["text"]     = volume->text_configuration->text;
        state["size"]     = prop.size_in_mm * capitals / 10. * by.y();
        state["font"]     = path == font_path(std::string()) ? std::string() : path;
        state["fontName"] = prop.face_name.value_or(style.name);
        state["fontHere"] = !path.empty();
        state["style"]    = {{"bold", prop.boldness.value_or(0.f) / em},
                             {"skew", prop.skew.value_or(0.f)},
                             {"gap", prop.char_gap.value_or(0) / em},
                             {"lineGap", prop.line_gap.value_or(0) / em},
                             {"align", prop.align.first == FontProp::HorizontalAlign::left ? "left" : prop.align.first == FontProp::HorizontalAlign::right ? "right" : "center"}};
    } else {
        const BoundingBoxf3 box  = volume->mesh().bounding_box();
        const auto         &file = shape.svg_file;
        const bool          here = file && file->file_data != nullptr;
        double              wide = box.size().x();
        if (!shape.shapes_with_ids.empty()) wide = natural_width(shape);
        else if (here) wide = natural_width(stamp(*file, by.x()).shape);
        state["size"]     = wide * by.x();
        state["fileHere"] = here;
        if (file && !file->path.empty()) state["file"] = fs::path(file->path).filename().string();
    }
    return state;
}

// One that follows a surface does it again where it was moved. When it cannot, it stays as it is.
void Engine::follow_surface(ModelVolume &volume)
{
    if (!volume.emboss_shape || volume.get_object()->volumes.size() == 1) return;
    const bool letters = volume.is_text() && volume.text_configuration->style.prop.per_glyph;
    if (!volume.emboss_shape->projection.use_surface && !letters) return;
    std::optional<Stamp> made = stamp_of(volume);
    if (!made) return;
    const Transform3d place = place_of(volume);
    TriangleMesh      mesh;
    try {
        mesh = made->on(volume.get_object(), &volume, place, volume.is_model_part());
    } catch (const Failed &) {
        return;
    }
    give_mesh(volume, std::move(mesh));
    volume.set_transformation(Geometry::Transformation(place));
    m_emboss_missing          = made->missing;
    m_emboss_beside           = made->beside;
    m_emboss_flat             = made->flat;
    m_emboss_thin             = too_thin(*made, lengths(place).y());
    volume.text_configuration = made->text;
    volume.emboss_shape       = std::move(made->shape);
    m_added_volume            = volume.id().id;
}

// {volume, instance, point, normal}: to another place of its object, turned the same way from the vertical. Also when what it was made
// with is not here.
void Engine::place_stamp(const json &a)
{
    ModelVolume *volume = volume_by_id(a.at("volume").get<size_t>());
    if (!volume->emboss_shape) throw UserError(tr("Invalid value"));
    const Transform3d there = instance_showing(*volume, a)->get_matrix(), was = there * place_of(*volume);
    const Transform3d onto  = Emboss::create_transformation_onto_surface(to_vec3(a.at("point")), to_vec3(a.at("normal")).normalized());
    const Transform3d from  = Emboss::create_transformation_onto_surface(was.translation(), was.linear().col(2).normalized());
    volume->set_transformation(Geometry::Transformation(there.inverse() * onto * from.inverse() * there * volume->get_matrix()));
    m_added_volume = volume->id().id;
    follow_surface(*volume);
    settle(*volume->get_object());
}

// Drawings have a file each in the project, and the writer wants to know its name.
void name_drawings(Model &model)
{
    std::set<std::string> taken;
    for (ModelObject *object : model.objects)
        for (ModelVolume *volume : object->volumes) {
            if (!volume->is_svg() || !volume->emboss_shape->svg_file || volume->emboss_shape->svg_file->file_data == nullptr) continue;
            EmbossShape::SvgFile &file = *volume->emboss_shape->svg_file;
            std::string           stem = fs::path(file.path.empty() ? file.path_in_3mf : file.path).stem().string();
            for (char &c : stem)
                if (static_cast<unsigned char>(c) < 32 || std::strchr("<>:\"/\\|?*&'%", c) != nullptr) c = '_';
            if (stem.empty()) stem = "drawing";
            std::string name = stem;
            for (int i = 2; !taken.insert(name).second; ++i) name = stem + "_" + std::to_string(i);
            file.path_in_3mf = "3D/" + name + ".svg";
        }
}

void Engine::register_emboss()
{
    // The scene, and how the text or the drawing is now.
    auto telling = [this](Method put) {
        return [this, put = std::move(put)](const json &a) {
            m_emboss_missing.clear();
            m_emboss_beside = m_emboss_thin = 0.;
            m_emboss_flat                   = false;
            json reply = put(a), made = {{"volume", reply["volume"]}};
            if (a.contains("instance") && !a["instance"].is_null()) made["instance"] = a["instance"];
            reply["emboss"]            = embossed(made);
            reply["emboss"]["missing"] = m_emboss_missing;
            reply["emboss"]["beside"]  = m_emboss_beside;
            reply["emboss"]["thin"]    = m_emboss_thin;
            reply["emboss"]["flat"]    = m_emboss_flat;
            return reply;
        };
    };
    m_methods["emboss"]       = telling(edit("Text", [this](const json &a) { emboss(a); }));
    m_methods["emboss.place"] = telling(edit("Move", [this](const json &a) { place_stamp(a); }));
    m_methods["emboss.of"]    = [this](const json &a) {
        const ModelVolume   *volume = volume_by_id(a.at("volume").get<size_t>());
        json                 state  = embossed(a);
        std::optional<Stamp> made   = stamp_of(*volume);
        state["flat"]               = made && on_flat_face(made->outline(), made->shape.scale, Stamp::solids(volume->get_object(), volume, place_of(*volume)));
        return state;
    };
    // Those that come with the app, and those the user added, in this folder.
    m_methods["emboss.fonts"] = [this](const json &) {
        json fonts = {{"shipped", json::array()}, {"own", json::array()}, {"folder", m_data + "/fonts"}};
        for (const auto &[whose, folder] : {std::pair("shipped", m_resources + "/fonts"), std::pair("own", m_data + "/fonts")}) {
            boost::system::error_code error;
            std::vector<std::string>  paths;
            for (fs::directory_iterator entry(folder, error), end; !error && entry != end; entry.increment(error))
                if (const std::string kind = boost::to_lower_copy(entry->path().extension().string()); kind == ".ttf" || kind == ".otf" || kind == ".ttc") paths.push_back(entry->path().string());
            std::sort(paths.begin(), paths.end());
            fonts[whose] = paths;
        }
        return fonts;
    };
}
} // namespace sc
