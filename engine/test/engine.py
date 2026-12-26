"""Drives the engine through its C API, the way the app does."""
import ctypes
import json
import pathlib
import struct
import zlib


class EngineError(Exception):
    pass


class Engine:
    def __init__(self, library, resources, data, temp):
        lib = self.lib = ctypes.CDLL(str(library))
        lib.sc_create.restype = ctypes.c_void_p
        lib.sc_create.argtypes = [ctypes.c_char_p] * 3
        lib.sc_startup_error.restype = ctypes.c_char_p
        lib.sc_destroy.argtypes = [ctypes.c_void_p]
        lib.sc_call.restype = ctypes.c_void_p
        lib.sc_call.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p]
        lib.sc_free.argtypes = [ctypes.c_void_p]
        lib.sc_progress.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
        lib.sc_cancel.argtypes = [ctypes.c_void_p]
        lib.sc_give_way.argtypes = [ctypes.c_void_p]
        d, p, i = ctypes.c_double, ctypes.c_void_p, ctypes.c_int
        lib.sc_view_resize.argtypes = [p, i, i]
        lib.sc_view_pause.argtypes = [p, i]
        lib.sc_view_read.argtypes = [p, i, i, ctypes.c_char_p]
        lib.sc_view_revision.argtypes = [p]
        lib.sc_view_revision.restype = ctypes.c_int64
        lib.sc_view_gesture.argtypes = [p, i, d, d, d]
        lib.sc_view_pick.argtypes = [p, d, d, ctypes.POINTER(d)]
        lib.sc_view_project.argtypes = [p, d, d, d, ctypes.POINTER(d)]
        lib.sc_view_unproject.argtypes = [p, d, d, d, ctypes.POINTER(d)]
        lib.sc_view_drag.argtypes = [p, d, d, d]
        lib.sc_view_slide.argtypes = [p, ctypes.c_int64, ctypes.c_int64, d, d, d, d, ctypes.POINTER(d)]
        lib.sc_view_paint.argtypes = [p, i, d, d]
        lib.sc_view_handles.argtypes = [p, i, d]
        lib.sc_view_grip.argtypes = [p, d, d]
        lib.sc_view_hold.argtypes = [p, i, d, d, ctypes.POINTER(d)]
        lib.sc_view_window.argtypes = [p, p, i, i]
        lib.sc_view_layers.argtypes = [p, i, i]
        lib.sc_view_moves.argtypes = [p, ctypes.c_int64]
        for folder in (data, temp):
            pathlib.Path(folder).mkdir(parents=True, exist_ok=True)
        self.handle = lib.sc_create(str(resources).encode(), str(data).encode(), str(temp).encode())
        if not self.handle:
            raise EngineError(lib.sc_startup_error().decode())

    def close(self):
        if self.handle:
            self.lib.sc_destroy(self.handle)
            self.handle = None

    def __call__(self, method, **arguments):
        memory = self.lib.sc_call(self.handle, method.encode(), json.dumps(arguments).encode())
        reply = json.loads(ctypes.string_at(memory).decode())
        self.lib.sc_free(memory)
        if "error" in reply:
            raise EngineError(reply["error"])
        return reply["ok"]

    def progress(self):
        text = ctypes.create_string_buffer(256)
        return self.lib.sc_progress(self.handle, text, 256), text.value.decode()

    def cancel(self):
        self.lib.sc_cancel(self.handle)

    def give_way(self):
        self.lib.sc_give_way(self.handle)

    # ---- view
    def picture(self, width=900, height=1200, file=None):
        pixels = ctypes.create_string_buffer(width * height * 4)
        if not self.lib.sc_view_read(self.handle, width, height, pixels):
            raise EngineError("the view could not be drawn")
        if file:
            write_png(file, width, height, pixels.raw)
        return pixels.raw

    def pause(self, on):
        self.lib.sc_view_pause(self.handle, int(on))

    def pick(self, x, y):
        out = (ctypes.c_double * 10)()
        return self._hit(self.lib.sc_view_pick(self.handle, x, y, out), out)

    def slide(self, instance, part, start=(0, 0), end=(0, 0)):
        """A finger that took it at a pixel, and is at another one."""
        out = (ctypes.c_double * 10)()
        return self._hit(self.lib.sc_view_slide(self.handle, instance, part, *start, *end, out), out)

    @staticmethod
    def _hit(found, out):
        if not found:
            return None
        return {"object": int(out[0]), "instance": int(out[1]), "volume": int(out[2]), "facet": int(out[3]), "hit": out[4:7], "normal": out[7:10]}

    def project(self, x, y, z):
        out = (ctypes.c_double * 2)()
        return tuple(out) if self.lib.sc_view_project(self.handle, x, y, z, out) else None

    def unproject(self, x, y, z=0.0):
        out = (ctypes.c_double * 2)()
        return tuple(out) if self.lib.sc_view_unproject(self.handle, x, y, z, out) else None

    def paint(self, phase, x, y):
        return bool(self.lib.sc_view_paint(self.handle, phase, x, y))

    def handles(self, kind, dp=2.0):
        self.lib.sc_view_handles(self.handle, ["", "turn", "move", "size"].index(kind), dp)

    def grip(self, x, y):
        return self.lib.sc_view_grip(self.handle, x, y)

    def hold(self, phase, x=0, y=0):
        out = (ctypes.c_double * 6)()
        found = self.lib.sc_view_hold(self.handle, phase, x, y, out)
        return {"handle": found, "axis": out[0:3], "value": out[3], "rests": out[4] == 1, "flat": out[5] == 1} if found else None

    def drag(self, x, y, z=0.0):
        self.lib.sc_view_drag(self.handle, x, y, z)

    def layers(self, first, last):
        self.lib.sc_view_layers(self.handle, first, last)

    def moves(self, last):
        self.lib.sc_view_moves(self.handle, last)


def write_png(file, width, height, rgba):
    rows = b"".join(b"\0" + rgba[y * width * 4:(y + 1) * width * 4] for y in range(height))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    pathlib.Path(file).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
                                   + chunk(b"IDAT", zlib.compress(rows, 6)) + chunk(b"IEND", b""))
