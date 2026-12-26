// What the 3D view needs from the system: an OpenGL ES 3 context, and a window to draw into. With EGL on Android and in the tests
// (surface_egl.cpp), with EAGL on the iPhone (surface_ios.mm). Every method runs on the view's drawing thread.
#pragma once
#include <memory>
#include <utility>

namespace sc {
class Surface
{
public:
    // Throws when there is no OpenGL ES 3. From then on, its context is the one of this thread.
    Surface();
    ~Surface();
    Surface(const Surface &) = delete;
    Surface &operator=(const Surface &) = delete;

    // An ANativeWindow or an sc_window. Without a window system, a picture in memory of this size stands for it: only its speed
    // can be seen.
    bool attach(const std::shared_ptr<void> &window, int width, int height);
    void detach();
    bool attached() const;
    // What is drawn from now on goes there. The size of the window.
    std::pair<int, int> bind();
    // Shows what was drawn. False when the system took the window back: it will give another one.
    bool show();

private:
    struct System;
    std::unique_ptr<System> m;
};
} // namespace sc
