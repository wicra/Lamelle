// A G-code read again: one sliced here, or one that was opened, whatever program made it. Its layers, its time, its filaments.
#include "util.hpp"

#include <cfloat>
#include <charconv>
#include <string_view>

#include <boost/algorithm/string.hpp>
#include <boost/filesystem.hpp>
#include <boost/nowide/fstream.hpp>

#include "libslic3r/LocalesUtils.hpp"

namespace fs = boost::filesystem;

namespace sc {
namespace {
constexpr size_t BLOCK = 1 << 20, LONGEST_LINE = 16 << 20, MOST_SETTINGS = 5000;
constexpr int    MOST_TOOLS = 32; // more is a command of the printer, such as T255 or T1000
constexpr float  SAME_LAYER = 0.04f;
constexpr int    READER     = 1; // one more when more is found in a file, or better

/// A file, one block of whole lines after the other.
class Blocks
{
public:
    explicit Blocks(const std::string &path) : m_file(path, std::ios::binary), m_size(m_file ? double(fs::file_size(path)) : 0.)
    {
        if (!m_file) throw UserError("gcode-unreadable");
    }

    bool next(std::string &block)
    {
        block.swap(m_rest);
        m_rest.clear();
        while (true) {
            const size_t had = block.size();
            block.resize(had + BLOCK);
            m_file.read(block.data() + had, std::streamsize(BLOCK));
            block.resize(had + size_t(m_file.gcount()));
            m_read += block.size() - had;
            if (block.size() == had) return !block.empty(); // the end of the file
            const size_t end = block.rfind('\n');
            if (end == std::string::npos) {
                if (block.size() > LONGEST_LINE) throw UserError("gcode-unreadable");
                continue;
            }
            m_rest.assign(block, end + 1);
            block.resize(end + 1);
            return true;
        }
    }
    double part() const { return m_size > 0. ? double(m_read) / m_size : 1.; } // of the file, read so far

private:
    boost::nowide::ifstream m_file;
    std::string             m_rest;
    double                  m_size;
    uint64_t                m_read = 0;
};

// Without their ends.
template<class Action> void each_line(std::string_view block, Action &&action)
{
    for (size_t from = 0; from < block.size();) {
        const size_t to = std::min(block.find('\n', from), block.size());
        action(block.substr(from, to - from));
        from = to + 1;
    }
}

bool starts(std::string_view text, std::string_view with) { return text.substr(0, with.size()) == with; }

std::string_view trimmed(std::string_view text)
{
    const size_t from = text.find_first_not_of(" \t\r"), to = text.find_last_not_of(" \t\r");
    return from == std::string_view::npos ? std::string_view() : text.substr(from, to - from + 1);
}

/// What a file says besides its moves.
struct Facts
{
    std::vector<std::pair<std::string, std::string>> settings;
    std::string                                      producer;
    size_t                                           bambu = 0, others = 0; // comments written one way or the other
    bool                                             layers = false;        // they tell where the layers start
    int                                              tools  = 1;

    void read(std::string_view line)
    {
        if (line.size() < 2) return;
        if (line.front() == ';') comment(trimmed(line.substr(1)), line[1] == ' ');
        else if (line.front() == 'T') tool(line.substr(1));
        else if (starts(line, "M1020 S")) tool(line.substr(7));
    }

private:
    bool m_block = false, m_inside = false; // a part of the file that only has settings

    void tool(std::string_view number)
    {
        int        tool = 0;
        const auto end  = std::from_chars(number.data(), number.data() + number.size(), tool);
        if (end.ec == std::errc() && tool >= 0 && tool < MOST_TOOLS && trimmed(number.substr(size_t(end.ptr - number.data())).substr(0, 1)).find_first_not_of(';') == std::string_view::npos)
            tools = std::max(tools, tool + 1);
    }

    void comment(std::string_view text, bool spaced)
    {
        if (spaced ? starts(text, "FEATURE: ") || text == "CHANGE_LAYER" : starts(text, "TYPE:") || text == "LAYER_CHANGE") {
            ++(spaced ? bambu : others);
            layers = layers || text == "CHANGE_LAYER" || text == "LAYER_CHANGE";
            return;
        }
        if (text == "CONFIG_BLOCK_START") return enter(true);
        if (text == "CONFIG_BLOCK_END") return enter(false);
        if (producer.empty()) producer = maker(text);

        // key = value
        const size_t sign = text.find(" =");
        if (sign == std::string_view::npos || sign == 0 || (m_block && !m_inside) || settings.size() >= MOST_SETTINGS) return;
        const std::string_view key = text.substr(0, sign), value = trimmed(text.substr(sign + 2));
        if (boost::ends_with(key, "slicer_config") && (value == "begin" || value == "end")) return enter(value == "begin"); // PrusaSlicer, SuperSlicer
        if (key.find_first_not_of("abcdefghijklmnopqrstuvwxyz0123456789_") == std::string_view::npos) settings.emplace_back(key, value);
    }

    void enter(bool inside)
    {
        if (inside && !m_block) settings.clear(); // what was there before are only words
        m_block  = m_block || inside;
        m_inside = inside;
    }

    // "generated by OrcaSlicer 2.3.0 on 2025-…", "BambuStudio 02.00.01.50", "Generated with Cura_SteamEngine 5.9.0", "Sliced by ideaMaker 4.3.1, 2022-…"
    static std::string maker(std::string_view text)
    {
        std::string said(text.substr(0, 200));
        if (!starts(text, "BambuStudio ")) {
            size_t from = std::string::npos;
            for (const char *sign : {"generated by ", "generated with ", "sliced by "})
                if (const auto found = boost::ifind_first(said, sign)) from = std::min(from, size_t(found.end() - said.begin()));
            if (from == std::string::npos) return {};
            said.erase(0, from);
        }
        for (const char *end : {" on ", ", ", " Version"})
            if (const size_t to = said.find(end); to != std::string::npos) said.erase(to, std::string(end) == " Version" ? 8 : std::string::npos);
        boost::replace_all(said, "_SteamEngine", "");
        boost::replace_all(said, "BambuStudio", "Bambu Studio");
        boost::trim(said);
        return said.substr(0, 60);
    }
};

// The kinds of lines, as other slicers name them.
const char *known_role(std::string_view name)
{
    static const std::map<std::string_view, const char *> names = {
        // PrusaSlicer and SuperSlicer
        {"Perimeter", "Inner wall"}, {"Internal perimeter", "Inner wall"}, {"External perimeter", "Outer wall"}, {"Overhang perimeter", "Overhang wall"},
        {"Thin wall", "Outer wall"}, {"Internal infill", "Sparse infill"}, {"Solid infill", "Internal solid infill"}, {"Top solid infill", "Top surface"},
        {"Bridge infill", "Bridge"}, {"Internal bridge infill", "Internal Bridge"}, {"Gap fill", "Gap infill"}, {"Skirt/Brim", "Skirt"},
        {"Support material", "Support"}, {"Support material interface", "Support interface"}, {"Wipe tower", "Prime tower"}, {"Mixed", "Multiple"},
        // Cura and ideaMaker
        {"WALL-OUTER", "Outer wall"}, {"WALL-INNER", "Inner wall"}, {"SKIN", "Internal solid infill"}, {"SOLID-FILL", "Internal solid infill"},
        {"FILL", "Sparse infill"}, {"GAP-FILL", "Gap infill"}, {"BRIDGE", "Bridge"}, {"INTERNAL BRIDGE", "Internal Bridge"}, {"SKIRT", "Skirt"},
        {"SUPPORT", "Support"}, {"SUPPORT-INTERFACE", "Support interface"}, {"PRIME-TOWER", "Prime tower"}, {"RAFT", "Support"},
        // Simplify3D
        {"outer perimeter", "Outer wall"}, {"inner perimeter", "Inner wall"}, {"solid layer", "Internal solid infill"}, {"infill", "Sparse infill"},
        {"gap fill", "Gap infill"}, {"bridge", "Bridge"}, {"internal bridge", "Internal Bridge"}, {"skirt", "Skirt"}, {"support", "Support"},
        {"dense support", "Support interface"}, {"prime pillar", "Prime tower"}, {"raft", "Support"}};
    const auto found = names.find(name);
    return found == names.end() ? nullptr : found->second;
}

/// Gives the lines of a file to the processor of the desktop, in words that it knows. A line stays a line: they are counted.
struct Translator
{
    const Facts &facts;
    bool         simplify = boost::icontains(facts.producer, "Simplify3D");
    bool         layers   = facts.layers; // some were found

    void add(std::string_view line, std::string &to)
    {
        if (line.size() > 2 && line.front() == ';') {
            if (translated(trimmed(line.substr(1)), line[1] == ' ', to)) return;
        } else if (line.size() > 2 && line.front() == 'N' && line[1] >= '0' && line[1] <= '9') { // N12 G1 X5*88: numbered to be sent by cable
            line = line.substr(std::min(line.find_first_not_of("0123456789 ", 1), line.size()));
            if (line.find(';') == std::string_view::npos) line = line.substr(0, line.rfind('*'));
        }
        to += line;
    }

private:
    using Tag = GCodeProcessor::ETags;
    static void write(Tag tag, const char *value, std::string &to) { ((to += ';') += GCodeProcessor::reserved_tag(tag)) += value; }

    bool translated(std::string_view text, bool spaced, std::string &to)
    {
        std::string_view role;
        if (!spaced && starts(text, "TYPE:")) role = text.substr(5);
        else if (simplify && spaced) role = starts(text, "feature ") ? text.substr(8) : text;
        if (const char *name = role.empty() ? nullptr : known_role(role)) {
            write(Tag::Role, name, to);
            return true;
        }
        const bool starts_layer = !facts.layers && (spaced ? simplify && starts(text, "layer ") && text.size() > 6 && text[6] >= '0' && text[6] <= '9' : starts(text, "LAYER:"));
        if (starts_layer) write(Tag::Layer_Change, "", to);
        layers = layers || starts_layer;
        return starts_layer;
    }
};

// Nothing said where the layers start: each height where something is printed is one.
void find_layers(std::vector<GCodeProcessorResult::MoveVertex> &moves)
{
    unsigned layer  = 0;
    float    height = -FLT_MAX;
    for (auto &move : moves) {
        if (move.type == EMoveType::Extrude && std::abs(move.position.z() - height) > SAME_LAYER) {
            height = move.position.z();
            ++layer;
        }
        move.layer_id = layer;
    }
}

// The viewer expects each layer to have something, and them to follow each other. The first move is only where all starts.
void count_layers(std::vector<GCodeProcessorResult::MoveVertex> &moves)
{
    unsigned layer = 0;
    for (size_t i = 1, before = 0; i < moves.size(); ++i) {
        if (i > 1 && moves[i].layer_id != before) ++layer;
        before            = moves[i].layer_id;
        moves[i].layer_id = layer;
    }
}

BoundingBoxf3 printed_box(const std::vector<GCodeProcessorResult::MoveVertex> &moves)
{
    BoundingBoxf3 all, named;
    for (size_t i = 1; i < moves.size(); ++i) {
        const auto &move = moves[i];
        if (move.type != EMoveType::Extrude || move.extrusion_role == erCustom) continue;
        const Vec3d to = move.position.cast<double>();
        all.merge(to);
        if (move.extrusion_role != erNone) named.merge(to);
    }
    return named.defined ? named : all; // without what cleans the nozzle, when the file tells
}

const std::string &text_of(const DynamicPrintConfig &config, const char *key)
{
    static const std::string nothing;
    const auto              *option = config.option<ConfigOptionString>(key);
    return option == nullptr ? nothing : option->value;
}

std::string text_of(const DynamicPrintConfig &config, const char *key, size_t slot)
{
    const auto *option = config.option<ConfigOptionStrings>(key);
    return option == nullptr || slot >= option->values.size() ? std::string() : option->values[slot];
}

// What was found in a file is noted beside it. At the next start it is only read when its layers are shown.
void note_down(const SliceResult &result)
{
    const json notes = {{"reader", READER}, {"bytes", fs::file_size(result.gcode_path)}, {"summary", result.summary}, {"colors", result.colors},
                        {"box", {to_json(result.box.min), to_json(result.box.max)}}};
    boost::nowide::ofstream(result.gcode_path + ".json") << notes.dump(-1, ' ', false, json::error_handler_t::replace);
}

bool recall(SliceResult &result)
{
    try {
        json notes;
        boost::nowide::ifstream(result.gcode_path + ".json") >> notes;
        if (notes.at("reader") != READER || notes.at("bytes") != fs::file_size(result.gcode_path)) return false;
        const json &box = notes.at("box");
        result.box      = BoundingBoxf3(to_vec3(box.at(0)), to_vec3(box.at(1)));
        notes.at("colors").get_to(result.colors);
        result.summary = notes.at("summary");
        if (const std::string picture = result.gcode_path + ".png"; fs::exists(picture)) result.picture = picture;
        return true;
    } catch (const std::exception &) { // none yet, or half of it
        return false;
    }
}
} // namespace

Engine::GcodeFile Engine::read_gcode(const std::string &path, GCodeProcessorResult &gcode)
{
    struct Work // its progress, and what must be as before whatever happens
    {
        Engine               &engine;
        CNumericLocalesSetter numbers;
        explicit Work(Engine &engine) : engine(engine)
        {
            std::lock_guard<std::mutex> lock(engine.m_status_mutex);
            engine.m_stop    = false;
            engine.m_percent = 0;
            engine.m_status.clear();
        }
        ~Work()
        {
            engine.m_percent               = -1;
            GCodeProcessor::s_IsBBLPrinter = engine.m_presets->is_bbl_vendor();
        }
        void at(double part)
        {
            if (engine.m_stop) throw CanceledException();
            engine.m_percent = std::clamp(int(part * 100.), 0, 99);
        }
    } work(*this);

    std::string block;
    Facts       facts;
    for (Blocks blocks(path); blocks.next(block); work.at(blocks.part() * 0.1)) {
        if (starts(block, "GCDE") && blocks.part() * double(fs::file_size(path)) <= double(BLOCK)) throw UserError("gcode-binary"); // .bgcode
        each_line(block, [&](std::string_view line) { facts.read(line); });
    }

    GcodeFile file;
    file.producer = facts.producer;
    file.known    = std::any_of(facts.settings.begin(), facts.settings.end(), [](const auto &item) { return item.first == "filament_diameter" || item.first == "nozzle_diameter"; });
    const FullPrintConfig &usual = FullPrintConfig::defaults();
    if (file.known) {
        file.config.apply(usual);
        ConfigSubstitutionContext quietly(ForwardCompatibilitySubstitutionRule::EnableSilent);
        for (const auto &[key, value] : facts.settings)
            try {
                file.config.set_deserialize(key, value, quietly);
            } catch (const std::exception &) {} // of another program, or of a later version
        file.config.handle_legacy_composite();
    } else
        file.config = full_config(); // as if it was made for the printer in use
    for (const std::string &key : file.config.keys()) { // a list is never empty
        const auto *list = dynamic_cast<const ConfigOptionVectorBase *>(file.config.option(key));
        if (list != nullptr && list->empty() && usual.option(key) != nullptr) file.config.set_key_value(key, usual.option(key)->clone());
    }
    auto &diameters = file.config.option<ConfigOptionFloats>("filament_diameter", true)->values;
    diameters.resize(std::max(diameters.size(), size_t(facts.tools)), diameters.empty() ? 1.75 : diameters.front());
    for (double &diameter : diameters)
        if (!(diameter > 0.1)) diameter = 1.75;
    file.config.option<ConfigOptionInts>("filament_map", true)->values.assign(diameters.size(), 1);

    GCodeProcessor::s_IsBBLPrinter = facts.bambu > facts.others; // which comments it looks for
    PrintConfig config;
    config.apply(file.config, true);
    GCodeProcessor processor;
    processor.init_filament_maps_and_nozzle_type_when_import_only_gcode();
    processor.apply_config(config);
    processor.initialize(path);
    processor.initialize_result_moves();

    Translator          translator{facts};
    std::vector<size_t> ends;
    std::string         text;
    size_t              done = 0;
    for (Blocks blocks(path); blocks.next(block); work.at(0.1 + blocks.part() * 0.9)) {
        for (size_t i = 0; i < block.size(); ++i) { // would end the text or the line for the processor
            if (block[i] == '\n') ends.push_back(done + i + 1);
            else if (block[i] == 0 || (block[i] == '\r' && i + 1 < block.size() && block[i + 1] != '\n')) block[i] = ' ';
        }
        done += block.size();
        text.clear();
        text.reserve(block.size() + BLOCK / 16);
        each_line(block, [&](std::string_view line) {
            translator.add(line, text);
            text += '\n';
        });
        processor.process_buffer(text);
    }
    if (ends.empty() || ends.back() != done) ends.push_back(done); // the last line has no end
    processor.finalize(false);

    GCodeProcessorResult &read  = processor.result();
    auto                  moves = std::move(read.moves);
    if (std::none_of(moves.begin(), moves.end(), [](const auto &move) { return move.type == EMoveType::Extrude; })) throw UserError("gcode-empty");
    if (!translator.layers) find_layers(moves);
    count_layers(moves);
    read.moves.clear();
    gcode            = read; // copies, but the rest is small
    gcode.moves      = std::move(moves);
    gcode.lines_ends = std::move(ends);
    return file;
}

// All that the app tells about a file, its layers for the view, and its picture.
void Engine::find_out(const std::shared_ptr<SliceResult> &result)
{
    const GcodeFile file = read_gcode(result->gcode_path, result->gcode);
    result->box          = printed_box(result->gcode.moves);

    const DynamicPrintConfig &config    = file.config;
    json                      filaments = json::array();
    const size_t              count     = config.option<ConfigOptionFloats>("filament_diameter")->values.size();
    const auto                mine      = m_presets->project_config.option<ConfigOptionStrings>("filament_colour")->values;
    for (size_t slot = 0; slot < count; ++slot) {
        std::string color;
        for (const char *key : {"filament_colour", "extruder_colour"}) // the second one is of PrusaSlicer
            if (ColorRGBA ignored; file.known && color.empty() && decode_color(text_of(config, key, slot), ignored)) color = text_of(config, key, slot);
        if (color.empty()) color = mine[slot % mine.size()];
        result->colors.push_back(color);
        filaments.push_back({{"color", color}, {"type", file.known ? text_of(config, "filament_type", slot) : ""}, {"name", file.known ? text_of(config, "filament_settings_id", slot) : ""}});
    }
    const auto *bed           = file.known ? config.option("curr_bed_type") : nullptr;
    result->summary           = summarize(*result, config, json::array());
    result->summary["layers"] = 0;
    result->summary["file"]   = {{"producer", file.producer},
                                 {"printer", file.known ? text_of(config, "printer_model") : std::string()},
                                 {"nozzle", file.known ? config.opt_float("nozzle_diameter", 0u) : 0.},
                                 {"layerHeight", file.known ? config.opt_float("layer_height") : 0.},
                                 {"bed", bed == nullptr ? std::string() : tr(bed->serialize())},
                                 {"filaments", filaments}};
    if (m_stop) throw CanceledException(); // drawing it may be long too
    m_layers.reset();
    view.clear_preview();
    try {
        keep_layers(result);
        result->summary["layers"] = view.preview_info().layer_z.size();
        const std::string picture = result->gcode_path + ".png";
        if (write_png(view.layers_picture(result->box, PLATE_PICTURE, PLATE_PICTURE), picture)) result->picture = picture;
    } catch (const std::exception &) {} // nothing can be drawn now
    if (m_stop) throw CanceledException();
}

// {path, name, at?: a new plate, at this place among the others, own?: the file is now the engine's, and lasts when it closes}
// Without a place: on the plate shown when it is blank, else on a new one after it.
void Engine::open_gcode(const json &args)
{
    const std::string path = args.at("path");
    const bool        own  = args.value("own", false);
    if (args.contains("at") || !blank(m_plate)) {
        const size_t at = std::min(args.value("at", m_plate + 1), m_plates.size());
        add_plate(at);
        show_plate(at);
    }
    end_paint(true);
    set_overlay(nullptr);
    view.set_selection({});

    std::shared_ptr<SliceResult> result;
    for (const Plate &plate : m_plates) // the copy of a plate has the same one
        if (plate.file && plate.file->gcode_path == path) result = plate.file;
    if (!result) {
        result             = std::make_shared<SliceResult>();
        result->lasting    = own;
        result->gcode_path = own ? path : m_temp + "/sliced-" + std::to_string(++m_slices) + ".gcode";
        if (!own) fs::copy_file(path, result->gcode_path, fs::copy_option::overwrite_if_exists);
        if (!own || !recall(*result)) {
            find_out(result);
            if (own) note_down(*result);
        }
        result->summary["path"] = result->gcode_path;
        result->summary["name"] = args.value("name", fs::path(path).filename().string());
    }
    shown().file = result;
    touch(shown());
}

// What is new goes on the first plate that is still blank, or on one more.
void Engine::leave_file()
{
    if (!shown().file) return;
    m_note = "other-plate";
    for (size_t i = 0; i < m_plates.size(); ++i)
        if (blank(i)) return show_plate(i);
    add_plate(m_plates.size());
    show_plate(m_plates.size() - 1);
}

void Engine::register_gcode()
{
    m_methods["gcode.open"] = edit("G-code", [this](const json &a) { open_gcode(a); }, ONLY_PLATES);
}
} // namespace sc
