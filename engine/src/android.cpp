// Gives the surface of the Flutter texture to the 3D view. Called by EngineTexture.kt.
#include <android/native_window_jni.h>
#include <jni.h>

#include "engine.h"

extern "C" JNIEXPORT jboolean JNICALL Java_com_wicramachine_slicer_1mobile_EngineTexture_attach(JNIEnv *env, jclass, jlong engine, jobject surface,
                                                                                               jint width, jint height)
{
    ANativeWindow *window = surface == nullptr ? nullptr : ANativeWindow_fromSurface(env, surface);
    const int      done   = sc_view_window(reinterpret_cast<sc_engine *>(engine), window, width, height);
    if (window != nullptr) ANativeWindow_release(window); // EGL holds its own reference
    return done ? JNI_TRUE : JNI_FALSE;
}
