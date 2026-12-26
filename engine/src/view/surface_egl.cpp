#include "surface.hpp"

#include <algorithm>
#include <cstring>
#include <stdexcept>
#include <vector>

#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <boost/log/trivial.hpp>
#include <glad/gles2.h>

namespace sc {
struct Surface::System
{
    EGLDisplay display = EGL_NO_DISPLAY;
    EGLConfig  config  = nullptr;
    EGLContext context = EGL_NO_CONTEXT;
    EGLSurface window = EGL_NO_SURFACE, small = EGL_NO_SURFACE;

    ~System()
    {
        if (display == EGL_NO_DISPLAY) return;
        eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        if (window != EGL_NO_SURFACE) eglDestroySurface(display, window);
        if (small != EGL_NO_SURFACE) eglDestroySurface(display, small);
        if (context != EGL_NO_CONTEXT) eglDestroyContext(display, context);
        eglReleaseThread();
    }
};

Surface::Surface() : m(std::make_unique<System>())
{
#ifndef __ANDROID__
    // No window system needed: works on servers and under tests.
    auto platform_display = reinterpret_cast<PFNEGLGETPLATFORMDISPLAYEXTPROC>(eglGetProcAddress("eglGetPlatformDisplayEXT"));
    if (platform_display != nullptr) m->display = platform_display(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, nullptr);
    if (m->display != EGL_NO_DISPLAY && !eglInitialize(m->display, nullptr, nullptr)) m->display = EGL_NO_DISPLAY;
#endif
    if (m->display == EGL_NO_DISPLAY) {
        m->display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
        if (m->display == EGL_NO_DISPLAY || !eglInitialize(m->display, nullptr, nullptr)) throw std::runtime_error("No EGL display");
    }
    eglBindAPI(EGL_OPENGL_ES_API);
#ifdef __ANDROID__
    const EGLint surfaces = EGL_WINDOW_BIT | EGL_PBUFFER_BIT;
#else
    const EGLint surfaces = EGL_PBUFFER_BIT;
#endif
    for (EGLint samples : {4, 2, 0}) {
        const EGLint wanted[] = {EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT, EGL_SURFACE_TYPE, surfaces, EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8,
                                 EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8, EGL_DEPTH_SIZE, 24, EGL_SAMPLES, samples, EGL_NONE};
        EGLint       count    = 0;
        if (eglChooseConfig(m->display, wanted, &m->config, 1, &count) && count > 0) break;
        m->config = nullptr;
    }
    if (m->config == nullptr) throw std::runtime_error("OpenGL ES 3 is not available");
    // The interface goes first when both want the GPU.
    const char          *known    = eglQueryString(m->display, EGL_EXTENSIONS);
    const bool           priority = known != nullptr && std::strstr(known, "EGL_IMG_context_priority") != nullptr;
    std::vector<EGLint>  wishes   = {EGL_CONTEXT_CLIENT_VERSION, 3};
    if (priority) wishes.insert(wishes.end(), {EGL_CONTEXT_PRIORITY_LEVEL_IMG, EGL_CONTEXT_PRIORITY_LOW_IMG});
    wishes.push_back(EGL_NONE);
    m->context = eglCreateContext(m->display, m->config, EGL_NO_CONTEXT, wishes.data());
    const EGLint size[]    = {EGL_WIDTH, 1, EGL_HEIGHT, 1, EGL_NONE};
    m->small               = eglCreatePbufferSurface(m->display, m->config, size);
    if (m->context == EGL_NO_CONTEXT || !eglMakeCurrent(m->display, m->small, m->small, m->context))
        throw std::runtime_error("Could not start OpenGL ES 3");
    if (gladLoaderLoadGLES2() == 0) throw std::runtime_error("Could not load OpenGL ES");
}

Surface::~Surface() = default;

bool Surface::attached() const { return m->window != EGL_NO_SURFACE; }

bool Surface::attach(const std::shared_ptr<void> &window, int width, int height)
{
    detach();
#ifdef __ANDROID__
    (void) width, (void) height; // EGL keeps the window by itself
    m->window = eglCreateWindowSurface(m->display, m->config, reinterpret_cast<EGLNativeWindowType>(window.get()), nullptr);
#else
    (void) window;
    const EGLint size[] = {EGL_WIDTH, std::max(1, width), EGL_HEIGHT, std::max(1, height), EGL_NONE};
    m->window           = eglCreatePbufferSurface(m->display, m->config, size);
#endif
    if (m->window == EGL_NO_SURFACE || !eglMakeCurrent(m->display, m->window, m->window, m->context)) {
        BOOST_LOG_TRIVIAL(error) << "View: could not use the window, EGL error " << eglGetError();
        detach();
        return false;
    }
    eglSwapInterval(m->display, 1);
    return true;
}

void Surface::detach()
{
    if (m->window == EGL_NO_SURFACE) return;
    eglMakeCurrent(m->display, m->small, m->small, m->context);
    eglDestroySurface(m->display, m->window);
    m->window = EGL_NO_SURFACE;
}

std::pair<int, int> Surface::bind()
{
    EGLint width = 0, height = 0;
    eglQuerySurface(m->display, m->window, EGL_WIDTH, &width);
    eglQuerySurface(m->display, m->window, EGL_HEIGHT, &height);
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    return {width, height};
}

bool Surface::show()
{
    if (eglSwapBuffers(m->display, m->window)) return true;
    BOOST_LOG_TRIVIAL(warning) << "View: the window is gone, EGL error " << eglGetError();
    detach();
    return false;
}
} // namespace sc
