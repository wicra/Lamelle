// Just enough of OpenCASCADE's type names for libslic3r's Format/STEP.hpp to compile
// when the engine is built without STEP support.
#pragma once
#include <memory>
#define Handle(T) std::shared_ptr<T>
using Standard_Boolean = bool;
struct TopoDS_Shape {};
struct TDocStd_Document {};
struct XCAFDoc_ShapeTool {};
struct XCAFApp_Application { static Handle(XCAFApp_Application) GetApplication() { return {}; } };
struct Message_ProgressScope {};
class Message_ProgressIndicator
{
public:
    virtual ~Message_ProgressIndicator() = default;
    virtual Standard_Boolean UserBreak() { return false; }
    virtual void Show(const Message_ProgressScope &, const Standard_Boolean) = 0;
    double GetPosition() const { return 0.; }
};
