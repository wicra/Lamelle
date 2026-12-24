// Just enough of the desktop GUI for upstream's ConfigManipulation.cpp to compile unchanged.
// That file holds the rules linking settings together (which fields are useful, which values are
// corrected). Dialogs become data: information is recorded, questions are answered by the app.
#pragma once
#include <cstdio>
#include <functional>
#include <set>
#include <string>
#include <vector>

#include <boost/any.hpp>

#include "libslic3r/I18N.hpp"
#include "libslic3r/Model.hpp"
#include "libslic3r/PresetBundle.hpp"
#include "libslic3r/PrintConfig.hpp"

enum { wxYES = 0x2, wxOK = 0x4, wxNO = 0x8, wxICON_WARNING = 0x100, wxID_OK = 5100, wxID_YES = 5103, wxID_NO = 5104 };

struct wxWindow {};

class wxString : public std::string
{
public:
    using std::string::string;
    wxString() = default;
    wxString(const std::string &s) : std::string(s) {}

    template<class... Args> static wxString Format(const std::string &format, const Args &...args)
    {
        char buffer[4096];
        std::snprintf(buffer, sizeof buffer, format.c_str(), arg(args)...);
        return wxString(std::string(buffer));
    }

private:
    static const char *arg(const std::string &s) { return s.c_str(); }
    template<class T, class = std::enable_if_t<!std::is_convertible_v<T, std::string>>> static T arg(const T &v) { return v; }
};

#define _(s) wxString(Slic3r::I18N::translate(s))
#define _L(s) wxString(Slic3r::I18N::translate(s))

namespace Slic3r::GUI {

struct QuestionPending
{
    std::string text;
};

// What happened while a rule ran. One per call, set by RulesScope.
struct Dialogs
{
    std::vector<std::string> messages;
    std::vector<bool>        answers; // given by the user, in the order the questions come up
    size_t                   used = 0;
};
Dialogs *&current_dialogs();

class MessageDialog
{
public:
    MessageDialog(wxWindow *, const wxString &message, const wxString & = "", long style = wxOK) : m_message(message), m_style(style) {}
    int ShowModal();

private:
    wxString m_message;
    long     m_style;
};

struct Plater : wxWindow
{
    DynamicPrintConfig *config();
};

struct App
{
    PresetBundle *preset_bundle = nullptr;
    Plater       *plater();
};
App &wxGetApp();

struct DevPrinterConfigUtil
{
    // Only some Bambu Lab machines have it.
    static bool support_wrapping_detection(const std::string &) { return false; }
};

} // namespace Slic3r::GUI
