#pragma once
#include "engine.hpp"

namespace sc {
json                    option_value(const ConfigOption &option);
void                    assign_option(DynamicPrintConfig &config, const std::string &key, const json &value, int index = -1);
std::string             tr(const std::string &english);
inline json             to_json(const Vec3d &v) { return {v.x(), v.y(), v.z()}; }
inline Vec3d            to_vec3(const json &v) { return {v.at(0).get<double>(), v.at(1).get<double>(), v.at(2).get<double>()}; }
inline double           degrees(double r) { return r * 180. / PI; }
inline double           radians(double d) { return d * PI / 180.; }
} // namespace sc
