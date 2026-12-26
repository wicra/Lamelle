// The profiles of the user: brought from the desktop, taken back to it, renamed.
#include "archive.hpp"
#include "util.hpp"

#include <fstream>

#include <boost/algorithm/string.hpp>
#include <boost/filesystem.hpp>

#include "libslic3r/Utils.hpp"

namespace fs = boost::filesystem;

namespace sc {
namespace {
// The order to read them in, too: what is printed with a printer comes after it.
const std::vector<std::pair<const char *, const char *>> TYPES = {{"printer", "printer_settings_id"}, {"print", "print_settings_id"}, {"filament", "filament_settings_id"}};

struct Given
{
    size_t      type = 0;
    std::string name, parent, path;
};

// "Name", or ["Name"] in the profiles of filaments.
std::string first_text(const json &content, const char *key)
{
    const auto found = content.find(key);
    if (found == content.end()) return {};
    const json &value = found->is_array() && !found->empty() ? found->front() : *found;
    return value.is_string() ? value.get<std::string>() : std::string();
}

std::string read_file(const std::string &path)
{
    std::ifstream file(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>()};
}

const Preset *parent_of(PresetCollection &presets, const std::string &name) { return name.empty() ? nullptr : presets.find_preset2(name, true); }
} // namespace

// {files: [{path, name}], replace: also those that exist} -> {done, exists, failed: [{file, why: "unreadable" | "system" | "parent", parent}]}
// Reads what the desktop exports: single profiles, and archives of any number of them.
json Engine::import_profiles(const json &a)
{
    const fs::path folder = fs::path(m_temp) / "profiles";
    fs::remove_all(folder);
    fs::create_directories(folder);
    json               done = json::array(), exists = json::array(), failed = json::array();
    std::vector<Given> given;

    auto take = [&](const std::string &name, const std::string &text) {
        json content = json::parse(text, nullptr, false);
        Given profile;
        profile.type = TYPES.size();
        if (content.is_object())
            for (size_t i = 0; i < TYPES.size(); ++i)
                if (content.contains(TYPES[i].second)) profile.type = std::min(profile.type, i);
        if (profile.type < TYPES.size()) profile.name = first_text(content, "name");
        if (profile.name.empty()) {
            failed.push_back({{"file", name}, {"why", "unreadable"}});
            return;
        }
        profile.parent = first_text(content, "inherits");
        // Those shared by hand often lack it, and would be refused.
        if (!Semver::parse(first_text(content, "version"))) content["version"] = SLIC3R_VERSION;
        profile.path = (folder / (std::to_string(given.size()) + ".json")).string();
        std::ofstream(profile.path, std::ios::binary) << content.dump();
        given.push_back(std::move(profile));
    };
    for (const json &file : a.at("files")) {
        const std::string path = file.at("path"), name = file.value("name", fs::path(path).filename().string());
        if (Archive archive(path); archive) {
            size_t found = 0;
            for (const Archive::Entry &entry : archive.files()) {
                const std::string inside = Archive::name_of(entry);
                if (!boost::iends_with(inside, ".json") || inside == "bundle_structure.json" || inside == "bundle_metadata.json") continue;
                take(inside, entry.bytes < (64u << 20) ? archive.text(entry.index) : std::string());
                ++found;
            }
            if (found == 0) failed.push_back({{"file", name}, {"why", "unreadable"}});
        } else
            take(name, read_file(path));
    }
    std::stable_sort(given.begin(), given.end(), [](const Given &l, const Given &r) { return l.type < r.type; });

    const bool replace = a.value("replace", false);
    for (const Given &profile : given) {
        PresetCollection &presets = collection(TYPES[profile.type].first);
        const json        named   = {{"type", TYPES[profile.type].first}, {"name", profile.name}};
        const Preset     *before  = presets.find_preset(profile.name, false);
        if (before != nullptr && (before->is_system || before->is_default)) {
            failed.push_back({{"file", profile.name}, {"why", "system"}});
            continue;
        }
        if (before != nullptr && !replace) {
            exists.push_back(named);
            continue;
        }
        if (!profile.parent.empty() && parent_of(presets, profile.parent) == nullptr) {
            failed.push_back({{"file", profile.name}, {"why", "parent"}, {"parent", profile.parent}});
            continue;
        }
        const bool               used = presets.get_selected_preset_name() == profile.name;
        std::vector<std::string> files = {profile.path};
        m_presets->import_presets(files, [](const std::string &) { return 1; }, ForwardCompatibilitySubstitutionRule::Enable, m_app_config);
        if (files.empty()) failed.push_back({{"file", profile.name}, {"why", "unreadable"}});
        else {
            done.push_back(named);
            if (used) presets.select_preset_by_name(profile.name, true);
        }
    }
    fs::remove_all(folder);
    m_presets->update_compatible(PresetSelectCompatibleType::Never);
    // The profile of this printer may be one of them.
    after_printer_change();
    sync_view();
    return {{"done", done}, {"exists", exists}, {"failed", failed}, {"presets", presets_state()}};
}

// {path: .zip or .json, profiles?: [{type, name}], all of them otherwise} -> how many. As the desktop writes and reads them.
json Engine::export_profiles(const json &a)
{
    const std::string                                path = a.at("path");
    std::vector<std::pair<std::string, std::string>> files; // in the archive, on the disk
    for (const auto &[type, key] : TYPES)
        for (const Preset &preset : collection(type)) {
            if (!preset.is_user() || !fs::exists(preset.file)) continue;
            if (a.contains("profiles")) {
                const auto &asked = a["profiles"];
                if (std::none_of(asked.begin(), asked.end(), [&, t = std::string(type)](const json &p) { return p.at("type") == t && p.at("name") == preset.name; })) continue;
            }
            files.emplace_back(std::string(type) + "/" + fs::path(preset.file).filename().string(), preset.file);
        }
    if (files.empty()) throw std::runtime_error("No user preset");
    fs::remove(path);
    if (boost::iends_with(path, ".json")) {
        fs::copy_file(files.front().second, path);
        return 1;
    }
    mz_zip_archive zip;
    mz_zip_zero_struct(&zip);
    bool good = mz_zip_writer_init_file(&zip, path.c_str(), 0) != 0;
    for (size_t i = 0; good && i < files.size(); ++i)
        good = mz_zip_writer_add_file(&zip, files[i].first.c_str(), files[i].second.c_str(), nullptr, 0, MZ_DEFAULT_COMPRESSION) != 0;
    good = good && mz_zip_writer_finalize_archive(&zip) != 0;
    mz_zip_writer_end(&zip);
    if (!good) throw std::runtime_error("The archive could not be written: " + path);
    return files.size();
}

// The profiles of the user, for every printer: [{type, name, parent, used, fits}]
json Engine::user_profiles()
{
    json list = json::array();
    for (const auto &[type, key] : TYPES) {
        PresetCollection &presets = collection(type);
        for (const Preset &preset : presets) {
            if (!preset.is_user()) continue;
            const Preset *parent = parent_of(presets, preset.inherits());
            const auto   &slots  = m_presets->filament_presets;
            const bool    used   = presets.type() == Preset::TYPE_FILAMENT ? std::find(slots.begin(), slots.end(), preset.name) != slots.end() :
                                                                             presets.get_selected_preset_name() == preset.name;
            list.push_back({{"type", type}, {"name", preset.name}, {"parent", parent == nullptr ? std::string() : parent->alias.empty() ? parent->name : parent->alias},
                            {"used", used}, {"fits", presets.type() == Preset::TYPE_PRINTER || preset.is_compatible}});
        }
    }
    return list;
}

std::string checked_name(std::string name)
{
    boost::trim(name);
    if (name.empty() || name.find_first_of("<>[]:/\\|?*\"") != std::string::npos) throw UserError(tr("Name is invalid;") + " <>[]:/\\|?*\"");
    return name;
}

// Takes a profile away. A collection knows what is selected by its place in the list, which moves.
static void remove(PresetCollection &presets, const std::string &name)
{
    const std::string        used   = presets.get_selected_preset_name();
    const DynamicPrintConfig edited = presets.get_edited_preset().config;
    presets.delete_preset(name);
    presets.select_preset_by_name(used, true);
    presets.get_edited_preset().config = edited;
    presets.update_dirty();
}

Preset &Engine::own_profile(const std::string &type, const std::string &name)
{
    Preset *preset = collection(type).find_preset(name, false, true);
    if (preset == nullptr || !preset->is_user()) throw UserError(tr("Can't delete a system preset"));
    return *preset;
}

// What was used goes back to the profile it came from.
void Engine::delete_profile(const std::string &type, const std::string &name)
{
    PresetCollection &presets = collection(type);
    const Preset     &preset  = own_profile(type, name);
    for (const Preset &other : presets)
        if (other.inherits() == name) throw UserError(tr("The following presets inherit this preset.") + " " + other.name);
    const Preset *next = parent_of(presets, preset.inherits());
    if (next == nullptr && type == "printer")
        next = m_presets->printers.find_system_preset_by_model_and_variant(preset.config.opt_string("printer_model"), preset.config.opt_string("printer_variant"));
    const std::string follower = next == nullptr ? std::string() : next->name;
    if (presets.get_selected_preset_name() == name) {
        if (type == "printer" && !follower.empty()) select_printer(follower);
        else presets.select_preset_by_name(follower, true); // the first one, when there is none
    }
    if (type == "filament")
        for (std::string &slot : m_presets->filament_presets)
            if (slot == name) slot = follower.empty() ? presets.get_selected_preset_name() : follower;
    remove(presets, name);
    m_presets->update_compatible(PresetSelectCompatibleType::Always);
}

// {type, name, to}
void Engine::rename_profile(const std::string &type, const std::string &from, const std::string &to)
{
    PresetCollection &presets = collection(type);
    const Preset      before  = own_profile(type, from);
    if (from == to) return;
    if (presets.find_preset(to, false) != nullptr) throw UserError(boost::replace_all_copy(tr("The name \"%1%\" already exists."), "%1%", to));

    const char *key    = std::find_if(TYPES.begin(), TYPES.end(), [&](const auto &t) { return type == t.first; })->second;
    auto        renamed = [&](DynamicPrintConfig config) {
        if (type == "filament") config.option<ConfigOptionStrings>(key, true)->values = {to};
        else config.option<ConfigOptionString>(key, true)->value = to;
        return config;
    };
    auto save = [](PresetCollection &list, Preset &preset) {
        const Preset *parent = parent_of(list, preset.inherits());
        preset.save(parent == nullptr ? nullptr : const_cast<DynamicPrintConfig *>(&parent->config));
    };
    {
        Preset &made     = presets.load_preset(presets.path_from_name(to, parent_of(presets, before.inherits()) == nullptr), to, renamed(before.config), false);
        made.version     = before.version;
        made.base_id     = before.base_id;
        made.filament_id = before.filament_id;
        made.alias       = before.alias;
        made.is_visible  = true;
        save(presets, made);
    }
    if (presets.get_selected_preset_name() == from) { // with what was changed and not saved yet
        const DynamicPrintConfig edited = renamed(presets.get_edited_preset().config);
        presets.select_preset_by_name(to, true);
        presets.get_edited_preset().config = edited;
        presets.update_dirty();
    }
    remove(presets, from);

    // Those that name it.
    if (type == "filament") std::replace(m_presets->filament_presets.begin(), m_presets->filament_presets.end(), from, to);
    for (Preset &preset : presets)
        if (preset.is_user() && preset.inherits() == from) {
            preset.inherits() = to;
            save(presets, preset);
        }
    if (type == "printer")
        for (PresetCollection *others : {static_cast<PresetCollection *>(&m_presets->prints), static_cast<PresetCollection *>(&m_presets->filaments)})
            for (Preset &preset : *others) {
                auto *printers = preset.is_user() ? preset.config.option<ConfigOptionStrings>("compatible_printers") : nullptr;
                if (printers == nullptr || std::find(printers->values.begin(), printers->values.end(), from) == printers->values.end()) continue;
                std::replace(printers->values.begin(), printers->values.end(), from, to);
                save(*others, preset);
            }
    m_presets->update_compatible(PresetSelectCompatibleType::Never);
}

// What an archive holds that can be opened: {project, files: [{index, name, bytes, kind: "model" | "gcode" | "profile"}]}.
// A project of a slicer is an archive too, which web browsers sometimes rename to .zip.
json archive_files(const std::string &path)
{
    static const std::set<std::string> models = {".stl", ".oltp", ".3mf", ".obj", ".amf", ".svg", ".step", ".stp", ".drc"};
    Archive archive(path);
    if (!archive) throw UserError(tr("Error in zip archive"));
    json found   = json::array();
    bool project = false;
    for (const Archive::Entry &entry : archive.files()) {
        const std::string name = Archive::name_of(entry), extension = boost::to_lower_copy(fs::path(name).extension().string());
        const char       *kind = models.count(extension) != 0 ? "model" : extension == ".gcode" ? "gcode" : extension == ".json" ? "profile" : nullptr;
        if (kind != nullptr) found.push_back({{"index", entry.index}, {"name", name}, {"bytes", entry.bytes}, {"kind", kind}});
        project = project || entry.path == "[Content_Types].xml";
    }
    return {{"project", project}, {"files", found}};
}

// Puts some of them in a folder: [{path, name}]
json unpack_files(const std::string &path, const std::vector<unsigned> &indexes, const std::string &folder)
{
    Archive archive(path);
    if (!archive) throw UserError(tr("Error in zip archive"));
    json files = json::array();
    for (const Archive::Entry &entry : archive.files()) {
        if (std::find(indexes.begin(), indexes.end(), entry.index) == indexes.end()) continue;
        const std::string name  = Archive::name_of(entry);
        const fs::path    place = fs::path(folder) / std::to_string(entry.index); // two of them may have the same name
        fs::create_directories(place);
        if (!archive.extract(entry.index, (place / name).string())) throw UserError(tr("Error in zip archive") + ": " + name);
        files.push_back({{"path", (place / name).string()}, {"name", name}});
    }
    return files;
}

void Engine::register_profiles()
{
    m_methods["profiles"]      = [this](const json &) { return user_profiles(); };
    m_methods["profiles.import"] = [this](const json &a) { return import_profiles(a); };
    m_methods["profiles.export"] = [this](const json &a) { return export_profiles(a); };
    m_methods["preset.delete"] = [this](const json &a) {
        delete_profile(a.at("type"), a.at("name"));
        after_printer_change();
        sync_view();
        return presets_state();
    };
    m_methods["preset.rename"] = [this](const json &a) {
        rename_profile(a.at("type"), a.at("name"), checked_name(a.at("to")));
        after_printer_change();
        return presets_state();
    };
    m_methods["zip.list"]    = [](const json &a) { return archive_files(a.at("path")); };
    m_methods["zip.extract"] = [](const json &a) { return unpack_files(a.at("path"), a.at("files").get<std::vector<unsigned>>(), a.at("folder")); };
}
} // namespace sc
