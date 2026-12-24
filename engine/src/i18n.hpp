// Translations taken from ElegooSlicer's own gettext catalogs (resources/i18n/<lang>/ElegooSlicer.mo).
#pragma once
#include <string>

namespace sc {
// Loads a .mo catalog and installs it as libslic3r's translator. An empty path means English.
bool load_catalog(const std::string &mo_file);
std::string tr(const std::string &english);
} // namespace sc
