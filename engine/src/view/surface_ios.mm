#include "surface.hpp"

#include <algorithm>
#include <stdexcept>

#include <dlfcn.h>

#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <OpenGLES/EAGL.h>

#include <boost/log/trivial.hpp>
#include <glad/gles2.h>

#include "engine.h"

namespace sc {
// The layout Core Video and Metal share: the picture goes to Flutter without a copy.
constexpr GLenum BGRA = 0x80E1;

struct Surface::System
{
    EAGLContext               *context  = nil;
    CVOpenGLESTextureCacheRef  textures = nullptr;
    CVPixelBufferPoolRef       pictures = nullptr;
    std::shared_ptr<void>      window; // an sc_window
    int                        width = 0, height = 0;
    // Drawn with several samples for each dot, then joined in the picture that is shown.
    GLuint drawn = 0, color = 0, depth = 0, joined = 0;

    ~System()
    {
        release();
        if (textures != nullptr) CFRelease(textures);
        if (context != nil) [EAGLContext setCurrentContext:nil];
    }

    void release()
    {
        if (drawn != 0) {
            glDeleteFramebuffers(1, &drawn);
            glDeleteFramebuffers(1, &joined);
            glDeleteRenderbuffers(1, &color);
            glDeleteRenderbuffers(1, &depth);
        }
        drawn = color = depth = joined = 0;
        if (pictures != nullptr) CVPixelBufferPoolRelease(pictures);
        pictures = nullptr;
        if (textures != nullptr) CVOpenGLESTextureCacheFlush(textures, 0);
        window.reset();
    }
};

Surface::Surface() : m(std::make_unique<System>())
{
    m->context = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES3];
    if (m->context == nil || ![EAGLContext setCurrentContext:m->context]) throw std::runtime_error("Could not start OpenGL ES 3");
    static void *const library = dlopen("/System/Library/Frameworks/OpenGLES.framework/OpenGLES", RTLD_LAZY | RTLD_LOCAL);
    if (gladLoadGLES2([](const char *name) { return reinterpret_cast<GLADapiproc>(dlsym(library, name)); }) == 0)
        throw std::runtime_error("Could not load OpenGL ES");
    if (CVOpenGLESTextureCacheCreate(kCFAllocatorDefault, nullptr, m->context, nullptr, &m->textures) != kCVReturnSuccess)
        throw std::runtime_error("No pictures shared with OpenGL ES");
}

Surface::~Surface() = default;

bool Surface::attached() const { return m->window != nullptr; }

bool Surface::attach(const std::shared_ptr<void> &window, int width, int height)
{
    detach();
    m->width  = std::max(1, width);
    m->height = std::max(1, height);
    NSDictionary *const wanted = @{
        (NSString *) kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA),
        (NSString *) kCVPixelBufferWidthKey : @(m->width),
        (NSString *) kCVPixelBufferHeightKey : @(m->height),
        (NSString *) kCVPixelBufferIOSurfacePropertiesKey : @{},
        (NSString *) kCVPixelBufferOpenGLESCompatibilityKey : @YES,
        (NSString *) kCVPixelBufferMetalCompatibilityKey : @YES,
    };
    GLint samples = 0;
    glGetIntegerv(GL_MAX_SAMPLES, &samples);
    glGenFramebuffers(1, &m->drawn);
    glGenFramebuffers(1, &m->joined);
    glGenRenderbuffers(1, &m->color);
    glGenRenderbuffers(1, &m->depth);
    glBindRenderbuffer(GL_RENDERBUFFER, m->color);
    glRenderbufferStorageMultisample(GL_RENDERBUFFER, std::min(samples, 4), GL_RGBA8, m->width, m->height);
    glBindRenderbuffer(GL_RENDERBUFFER, m->depth);
    glRenderbufferStorageMultisample(GL_RENDERBUFFER, std::min(samples, 4), GL_DEPTH_COMPONENT24, m->width, m->height);
    glBindFramebuffer(GL_FRAMEBUFFER, m->drawn);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, m->color);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, m->depth);
    if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE ||
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nullptr, (__bridge CFDictionaryRef) wanted, &m->pictures) != kCVReturnSuccess) {
        BOOST_LOG_TRIVIAL(error) << "View: no window of " << m->width << " x " << m->height;
        m->release();
        return false;
    }
    m->window = window;
    return true;
}

void Surface::detach() { m->release(); }

std::pair<int, int> Surface::bind()
{
    glBindFramebuffer(GL_FRAMEBUFFER, m->drawn);
    return {m->width, m->height};
}

bool Surface::show()
{
    CVPixelBufferRef   picture = nullptr;
    CVOpenGLESTextureRef texture = nullptr;
    if (CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, m->pictures, &picture) != kCVReturnSuccess ||
        CVOpenGLESTextureCacheCreateTextureFromImage(kCFAllocatorDefault, m->textures, picture, nullptr, GL_TEXTURE_2D, GL_RGBA, m->width,
                                                     m->height, BGRA, GL_UNSIGNED_BYTE, 0, &texture) != kCVReturnSuccess) {
        BOOST_LOG_TRIVIAL(warning) << "View: no picture to draw into";
        if (picture != nullptr) CVPixelBufferRelease(picture);
        detach();
        return false;
    }
    glBindFramebuffer(GL_READ_FRAMEBUFFER, m->drawn);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, m->joined);
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, CVOpenGLESTextureGetName(texture), 0);
    glBlitFramebuffer(0, 0, m->width, m->height, 0, 0, m->width, m->height, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    const GLenum useless = GL_DEPTH_ATTACHMENT;
    glInvalidateFramebuffer(GL_READ_FRAMEBUFFER, 1, &useless);
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, 0, 0);
    glFinish(); // Metal does not wait for OpenGL
    CFRelease(texture);
    CVOpenGLESTextureCacheFlush(m->textures, 0);
    const auto *const window = static_cast<const sc_window *>(m->window.get());
    window->show(window->owner, picture);
    CVPixelBufferRelease(picture);
    return true;
}
} // namespace sc
