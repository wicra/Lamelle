#include "gui_shim.hpp"

namespace Slic3r::GUI {

Dialogs *&current_dialogs()
{
    static thread_local Dialogs *dialogs = nullptr;
    return dialogs;
}

int MessageDialog::ShowModal()
{
    Dialogs *dialogs = current_dialogs();
    if (m_style & wxNO) {
        if (dialogs == nullptr) return wxID_YES;
        if (dialogs->used >= dialogs->answers.size()) throw QuestionPending{m_message};
        return dialogs->answers[dialogs->used++] ? wxID_YES : wxID_NO;
    }
    if (dialogs != nullptr) dialogs->messages.push_back(m_message);
    return wxID_OK;
}

App &wxGetApp()
{
    static App app;
    return app;
}

Plater *App::plater()
{
    static Plater plater;
    return &plater;
}

DynamicPrintConfig *Plater::config()
{
    PresetBundle *bundle = wxGetApp().preset_bundle;
    return bundle == nullptr ? nullptr : &bundle->prints.get_edited_preset().config;
}

} // namespace Slic3r::GUI
