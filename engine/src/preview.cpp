// Layer preview: what the app needs to draw its sliders and legends.
#include "util.hpp"

#include <boost/nowide/fstream.hpp>

#include "libslic3r/ExtrusionEntity.hpp"
#include "libslic3r/miniz_extension.hpp"
#include "slic3r/GUI/LibVGCode/LibVGCodeWrapper.hpp"

namespace sc {
namespace {
std::string hex(const std::array<uint8_t, 3> &c)
{
    char text[8];
    std::snprintf(text, sizeof(text), "#%02X%02X%02X", c[0], c[1], c[2]);
    return text;
}

const char *option_name(int option)
{
    using libvgcode::EOptionType;
    switch (static_cast<EOptionType>(option)) {
    case EOptionType::Travels: return "Travel";
    case EOptionType::Wipes: return "Wipe";
    case EOptionType::Retractions: return "Retract";
    case EOptionType::Unretractions: return "Unretract";
    case EOptionType::Seams: return "Seams";
    case EOptionType::ToolChanges: return "Filament Changes";
    case EOptionType::ColorChanges: return "Color Change";
    case EOptionType::PausePrints: return "Pause";
    case EOptionType::CustomGCodes: return "Custom G-code";
    default: return "";
    }
}
} // namespace

bool write_png(const ThumbnailData &image, const std::string &path)
{
    if (!image.is_valid()) return false;
    size_t size = 0;
    void  *png  = tdefl_write_image_to_png_file_in_memory_ex(image.pixels.data(), int(image.width), int(image.height), 4, &size, MZ_DEFAULT_LEVEL, 1);
    if (png == nullptr) return false;
    boost::nowide::ofstream(path, std::ios::binary).write(static_cast<const char *>(png), std::streamsize(size));
    mz_free(png);
    return true;
}

void Engine::register_preview()
{
    m_methods["preview.show"] = [this](const json &a) {
        const bool on = a.at("on") && result_of(m_plate) != nullptr;
        if (on) show_layers();
        view.show_preview(on);
        return json(on);
    };
    m_methods["preview.info"] = [this](const json &) {
        const std::shared_ptr<SliceResult> result = result_of(m_plate);
        if (!result) return json(nullptr);
        show_layers();
        const View::PreviewInfo info  = view.preview_info();
        const auto             &used  = result->gcode.print_statistics.used_filaments_per_role;
        json                    roles = json::array(), options = json::array();
        for (size_t i = 0; i < info.roles.size(); ++i) {
            const auto   role = static_cast<libvgcode::EGCodeExtrusionRole>(info.roles[i]);
            const auto   slic = libvgcode::convert(role);
            const auto   fil  = used.find(slic);
            roles.push_back({{"id", info.roles[i]}, {"name", tr(ExtrusionEntity::role_to_string(slic))}, {"color", hex(view.role_color(info.roles[i]))},
                             {"time", info.role_times[i]}, {"meters", fil == used.end() ? 0. : fil->second.first}, {"grams", fil == used.end() ? 0. : fil->second.second}});
        }
        for (const uint8_t option : info.options)
            options.push_back({{"id", option}, {"name", tr(option_name(option))}});
        json modes = json::array();
        using libvgcode::EViewType;
        const std::pair<EViewType, const char *> known[] = {
            {EViewType::FeatureType, "Line Type"}, {EViewType::ColorPrint, "Filament"}, {EViewType::Speed, "Speed"}, {EViewType::ActualSpeed, "Actual Speed"},
            {EViewType::Height, "Layer Height"}, {EViewType::Width, "Line Width"}, {EViewType::VolumetricFlowRate, "Flow"}, {EViewType::LayerTimeLinear, "Layer Time"},
            {EViewType::FanSpeed, "Fan Speed"}, {EViewType::Temperature, "Temperature"}, {EViewType::Acceleration, "Acceleration"}, {EViewType::PressureAdvance, "Pressure Advance"}};
        for (const auto &[type, label] : known) modes.push_back({{"id", int(type)}, {"name", tr(label)}});
        return json({{"layers", info.layer_z}, {"layerTimes", info.layer_times}, {"roles", roles}, {"options", options}, {"modes", modes},
                     {"travelTime", info.travel_time}, {"time", info.total_time}, {"colors", result->colors}});
    };
    m_methods["preview.mode"] = [this](const json &a) {
        json legend = json::array();
        for (const auto &[value, color] : view.set_preview_mode(a.at("type")).range) legend.push_back({{"value", value}, {"color", hex(color)}});
        return legend;
    };
    m_methods["preview.toggle"] = [this](const json &a) {
        view.toggle_preview(a.value("option", false), a.at("id"), a.at("visible"));
        return json(true);
    };
    m_methods["preview.move"] = [this](const json &) {
        const View::MoveInfo m = view.move_info();
        return json({{"first", m.first}, {"last", m.last}, {"current", m.current}, {"x", m.x}, {"y", m.y}, {"z", m.z}, {"speed", m.speed},
                     {"flow", m.flow}, {"width", m.width}, {"height", m.height}, {"fan", m.fan}, {"temperature", m.temperature}, {"time", m.time},
                     {"role", tr(ExtrusionEntity::role_to_string(libvgcode::convert(static_cast<libvgcode::EGCodeExtrusionRole>(m.role))))},
                     {"line", m.gcode_line}});
    };
    // {line, count} -> lines of the G-code file, numbered from 1
    m_methods["preview.gcode"] = [this](const json &a) {
        show_layers();
        const std::shared_ptr<SliceResult> result = result_shown();
        const auto  &ends  = result->gcode.lines_ends;
        const size_t first = std::min<size_t>(std::max<int64_t>(a.value("line", int64_t(1)), 1), ends.size());
        const size_t last  = std::min(ends.size(), first + size_t(std::clamp(a.value("count", 50), 1, 2000)) - 1);
        json         lines = json::array();
        if (ends.empty()) return json({{"total", 0}, {"first", 0}, {"lines", lines}});
        const size_t begin = first < 2 ? 0 : ends[first - 2];
        std::string  text(ends[last - 1] - begin, 0);
        boost::nowide::ifstream file(result->gcode_path, std::ios::binary);
        file.seekg(std::streamoff(begin));
        file.read(text.data(), std::streamsize(text.size()));
        size_t from = 0;
        for (size_t i = first; i <= last; ++i) {
            const size_t to   = ends[i - 1] - begin;
            std::string  line = text.substr(from, to - from);
            while (!line.empty() && (line.back() == '\n' || line.back() == '\r')) line.pop_back();
            lines.push_back(line);
            from = to;
        }
        return json({{"total", ends.size()}, {"first", first}, {"lines", lines}});
    };

    // ---- camera and display
    // PNG of the plate: {path, width, height}
    m_methods["view.snapshot"] = [this](const json &a) {
        const int width = a.at("width"), height = a.at("height");
        if (shown().file) return json(write_png(view.layers_picture(shown().file->box, width, height), a.at("path")));
        const View::Shot shot = plate_shot();
        return json(write_png(view.thumbnail(width, height, &shot), a.at("path")));
    };
    // How fast the window is drawn, for who has to tell why it is not.
    m_methods["view.speed"] = [this](const json &) {
        const Speed speed = view.speed();
        return json({{"gpu", speed.gpu}, {"width", speed.width}, {"height", speed.height}, {"pictures", speed.pictures}, {"light", speed.light},
                     {"whole", speed.whole}, {"stopped", speed.stopped}, {"segments", speed.segments}, {"last", speed.last},
                     {"longest", speed.longest}, {"wholeLast", speed.whole_last}});
    };
    // Where the pictures are read instead of shown in a window: how many segments of the layers they have at most, 0 for all.
    m_methods["view.segments"] = [this](const json &a) {
        view.set_read_segments(a.at("most"));
        return json(true);
    };
    m_methods["view.look"] = [this](const json &a) {
        view.look(a.at("direction"));
        return json(true);
    };
    m_methods["view.frame"] = [this](const json &a) {
        view.frame(a.value("selection", false));
        return json(true);
    };
    m_methods["view.approach"] = [this](const json &a) {
        view.approach(a.value("again", false));
        return json(true);
    };
    m_methods["view.margins"] = [this](const json &a) {
        view.set_margins(a.value("left", 0.), a.value("top", 0.), a.value("right", 0.), a.value("bottom", 0.));
        return json(true);
    };
    m_methods["view.theme"] = [this](const json &a) {
        const std::string look = a.at("look");
        view.set_look(look == "light" ? Look::light : look == "glass" ? Look::glass : Look::dark);
        return json(true);
    };
    m_methods["view.select"] = [this](const json &a) {
        view.set_selection(a.at("instances").get<std::set<size_t>>(), a.contains("volume") && !a["volume"].is_null() ? a["volume"].get<size_t>() : 0);
        return json(true);
    };
}
} // namespace sc
