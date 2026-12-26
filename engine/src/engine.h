/* C API of the on-device slicing engine. Loaded from Dart with dart:ffi.
 *
 * Threading: sc_call() is serialised by the engine and may take long, so call it from a background
 * isolate. "slice" releases the engine while it computes. sc_progress(), sc_cancel() and every
 * sc_view_*() function are cheap and safe from any thread. */
#ifndef SC_ENGINE_H
#define SC_ENGINE_H
#include <stdint.h>

#if defined(__GNUC__)
#define SC_API __attribute__((visibility("default"), used))
#else
#define SC_API
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct sc_engine sc_engine;

/* resources: extracted "resources" folder (profiles/, flush/, info/, i18n/). data: writable folder
 * for user presets. temp: writable cache folder. */
SC_API sc_engine *sc_create(const char *resources, const char *data, const char *temp);
SC_API void       sc_destroy(sc_engine *engine);
/* Extracts the zip of resources shipped with the app. Returns 0 when it failed. */
SC_API int sc_unpack(const char *zip, const char *folder);
/* Why sc_create() returned NULL. */
SC_API const char *sc_startup_error(void);

/* Runs a method. Arguments and result are UTF-8 JSON; the result is {"ok": ...} or
 * {"error": "message for the user"}. Release it with sc_free(). */
SC_API char *sc_call(sc_engine *engine, const char *method, const char *arguments);
SC_API void  sc_free(void *memory);

/* Slicing progress in percent, or -1 when idle. text receives the translated step name. */
SC_API int  sc_progress(sc_engine *engine, char *text, int capacity);
SC_API void sc_cancel(sc_engine *engine);
/* Before a call that would have to wait for a first look of the assistant ("advice" with "glance"): that one stops at once, and
   answers that it was canceled. Nothing else does. */
SC_API void sc_give_way(sc_engine *engine);

/* ---- 3D view ------------------------------------------------------------------------------- */
#ifdef __APPLE__
/* The window of the iPhone: [show] gets each picture, a CVPixelBufferRef that it retains to keep it, from the thread of the view. Its
   first row is at the bottom. [release] is called once, when nothing more will come. */
typedef struct sc_window {
    void (*show)(void *owner, void *picture);
    void (*release)(void *owner);
    void *owner;
} sc_window;
#endif
/* Attaches an ANativeWindow (Android) or an sc_window (iPhone). The view draws there from its own thread. NULL detaches,
   without waiting for a picture that is being drawn: the thread that calls is the one of the interface. */
SC_API int  sc_view_window(sc_engine *engine, void *native_window, int width, int height);
SC_API void sc_view_resize(sc_engine *engine, int width, int height);
/* Leaves the GPU alone until it is called again with 0, which the iPhone wants of an app that nobody sees. When it returns, nothing is
   being drawn any more. What needs a picture meanwhile waits. */
SC_API void sc_view_pause(sc_engine *engine, int on);
/* Draws the view and copies it as RGBA, first row on top. For platforms without a native window. */
SC_API int sc_view_read(sc_engine *engine, int width, int height, uint8_t *rgba);
/* Increases each time something visible changed. */
SC_API int64_t sc_view_revision(sc_engine *engine);

enum sc_gesture {
    SC_ORBIT = 0, /* a, b: finger move in pixels */
    SC_PAN = 1,   /* a, b: finger move in pixels */
    SC_ZOOM = 2   /* a: factor (>1 closer), b, c: focal point in pixels */
};
SC_API void sc_view_gesture(sc_engine *engine, int kind, double a, double b, double c);

/* What is under a pixel. Returns 1 and fills out[] = {object id, instance id, volume id, facet,
 * hit x, y, z (world, mm), normal x, y, z (world)} or 0. */
SC_API int sc_view_pick(sc_engine *engine, double x, double y, double *out);
/* Where the ray through a pixel meets the horizontal plane at height z. */
SC_API int sc_view_unproject(sc_engine *engine, double x, double y, double z, double *out_xy);
/* World point to pixel. */
SC_API int sc_view_project(sc_engine *engine, double x, double y, double z, double *out_xy);

/* Moves the selected instances on screen only (mm); commit with the "move" method. */
SC_API void sc_view_drag(sc_engine *engine, double dx, double dy, double dz);
/* Shows a text or a drawing, which is a part of an object, moved along the rest of that object by a finger: the pixel where it took
 * it, and the one where it is. Returns 1 and fills out[] as sc_view_pick() does for its new place, or 0 when there is nothing: it stays
 * where it was last. Commit with the "emboss.place" method, or put it back with part 0. */
SC_API int sc_view_slide(sc_engine *engine, int64_t instance, int64_t part, double from_x, double from_y, double x, double y, double *out);

/* The handles around what is selected. kind: 0 none, 1 to turn it, 2 to move it, 3 to size it. dp: pixels of the picture in one of
 * the units in which the app draws, which have the same size on all the phones. */
SC_API void sc_view_handles(sc_engine *engine, int kind, double dp);
/* Which one is at a pixel, 0 when there is none: 1 to 3 turn around X, Y and Z, 4 and 5 move along X and Y, 10 sizes. */
SC_API int sc_view_grip(sc_engine *engine, double x, double y);
/* A finger with a handle, on the screen only. phase: 0 takes the one at this pixel, 1 moves, 2 lets go, 3 puts everything back.
 * out: its axis[3], then the degrees around it, the mm along it or how many times larger, 1 when it rests there by itself, and 1 when
 * a face lies flat there. Returns the handle, or 0 when there is none any more. Commit with "rotate", "move" or "scale". */
SC_API int sc_view_hold(sc_engine *engine, int phase, double x, double y, double *out);

/* Painting with the finger, between "paint.begin" and "paint.end". phase: 0 down, 1 move, 2 up. */
SC_API int sc_view_paint(sc_engine *engine, int phase, double x, double y);

/* Preview: layers and move ranges are shown without going through sc_call(). */
SC_API void sc_view_layers(sc_engine *engine, int first, int last);
SC_API void sc_view_moves(sc_engine *engine, int64_t last_move);

#ifdef __cplusplus
}
#endif
#endif
