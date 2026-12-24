#include "i18n.hpp"

#include <cstdint>
#include <cstring>
#include <fstream>
#include <iterator>
#include <memory>
#include <unordered_map>

#include "libslic3r/I18N.hpp"

namespace sc {
namespace {
using Catalog = std::unordered_map<std::string, std::string>;
// Replaced as a whole and never freed while in use: slicing threads translate concurrently.
std::shared_ptr<const Catalog> g_catalog = std::make_shared<Catalog>();

std::string translate(const char *s) { return tr(s); }
} // namespace

bool load_catalog(const std::string &mo_file)
{
    auto catalog = std::make_shared<Catalog>();
    bool ok      = mo_file.empty();
    if (!ok) {
        std::ifstream     in(mo_file, std::ios::binary);
        const std::string d((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
        auto              u32 = [&d](size_t at) {
            uint32_t v = 0;
            if (at + 4 <= d.size()) std::memcpy(&v, d.data() + at, 4);
            return v;
        };
        ok = d.size() > 28 && u32(0) == 0x950412deu;
        if (ok) {
            const uint32_t count = u32(8), originals = u32(12), translations = u32(16);
            auto           str   = [&](uint32_t table, uint32_t i) {
                const size_t len = u32(table + 8 * size_t(i)), at = u32(table + 8 * size_t(i) + 4);
                return at + len <= d.size() ? d.substr(at, len) : std::string();
            };
            catalog->reserve(count);
            for (uint32_t i = 0; i < count; ++i) {
                std::string id = str(originals, i), text = str(translations, i);
                // "context\4id" and "singular\0plural" entries: keep the plain id and the first form.
                if (const size_t p = id.find('\4'); p != std::string::npos) id.erase(0, p + 1);
                if (const size_t p = id.find('\0'); p != std::string::npos) id.resize(p);
                if (const size_t p = text.find('\0'); p != std::string::npos) text.resize(p);
                if (!id.empty() && !text.empty()) catalog->emplace(std::move(id), std::move(text));
            }
        }
    }
    std::atomic_store(&g_catalog, std::shared_ptr<const Catalog>(catalog));
    Slic3r::I18N::set_translate_callback(translate);
    return ok;
}

std::string tr(const std::string &english)
{
    const auto catalog = std::atomic_load(&g_catalog);
    const auto it      = catalog->find(english);
    return it == catalog->end() ? english : it->second;
}
} // namespace sc
