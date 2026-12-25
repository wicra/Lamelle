#pragma once
#include "engine.hpp"
#include "libslic3r/Format/bbs_3mf.hpp"

namespace sc {
json                    option_value(const ConfigOption &option);
void                    assign_option(DynamicPrintConfig &config, const std::string &key, const json &value, int index = -1);
std::string             tr(const std::string &english);
// presets.cpp
bool                    of_part(const std::string &key);
bool                    of_object(const std::string &key);
// transform.cpp
bool                    square_to_plate(const Matrix3d &world);
// How much each axis of a shape was stretched. That of the core is wrong for a shape that was mirrored, then turned.
inline Vec3d own_scale(const Matrix3d &matrix) { return matrix.colwise().norm(); }
bool                    round_on_plate(const TriangleMesh &mesh, const Matrix3d &world);
void                    to_bed(ModelObject &object);
// parts.cpp
const char             *volume_type(ModelVolumeType type);
ModelVolumeType         volume_type(const std::string &name);
const char             *file_unit(const ModelObject &object); // mm, inch or meter
void                    remove_part(ModelObject &object, const ModelVolume *volume);
void                    give_mesh(ModelVolume &volume, TriangleMesh mesh, bool same_triangles = false);
// emboss.cpp
void                    name_drawings(Model &model); // before they are written in a project
Transform3d             place_of(const ModelVolume &volume); // of a text or a drawing
// profiles.cpp
std::string             checked_name(std::string name); // for a file
// preview.cpp
bool                    write_png(const ThumbnailData &image, const std::string &path);
// plates.cpp (the app was once called Strate: the name of a key must never change)
constexpr char          BESIDE_KEY[] = "StratePlates"; // in a project: [object, copy, plate] of what lies beside its plate
constexpr int           PLATE_PICTURE = 512; // pixels
json                    file_plates(const std::string &path, const std::string &folder);
std::vector<Model>      split_plates(const Model &model, const PlateDataPtrs &plates, const DynamicPrintConfig &config);
DynamicPrintConfig      plate_settings(const PlateData &plate);
bool                    of_plate(const std::string &key);
inline json             to_json(const Vec3d &v) { return {v.x(), v.y(), v.z()}; }
inline Vec3d            to_vec3(const json &v) { return {v.at(0).get<double>(), v.at(1).get<double>(), v.at(2).get<double>()}; }
inline double           degrees(double r) { return r * 180. / PI; }
inline double           radians(double d) { return d * PI / 180.; }
} // namespace sc
