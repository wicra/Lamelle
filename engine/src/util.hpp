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
// profiles.cpp
std::string             checked_name(std::string name); // for a file
// preview.cpp
bool                    write_png(const ThumbnailData &image, const std::string &path);
// plates.cpp
json                    file_plates(const std::string &path, const std::string &folder);
void                    keep_plate(Model &model, const PlateDataPtrs &plates, const DynamicPrintConfig &config, int index);
inline json             to_json(const Vec3d &v) { return {v.x(), v.y(), v.z()}; }
inline Vec3d            to_vec3(const json &v) { return {v.at(0).get<double>(), v.at(1).get<double>(), v.at(2).get<double>()}; }
inline double           degrees(double r) { return r * 180. / PI; }
inline double           radians(double d) { return d * PI / 180.; }
} // namespace sc
