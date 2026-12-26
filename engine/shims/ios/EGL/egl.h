// The iPhone has OpenGL ES without EGL. glad only asks for this function in a loader that nobody calls there: see surface_ios.mm.
#pragma once
#include <stddef.h>

typedef void (*__eglMustCastToProperFunctionPointerType)(void);
static inline __eglMustCastToProperFunctionPointerType eglGetProcAddress(const char *name) { (void) name; return NULL; }
