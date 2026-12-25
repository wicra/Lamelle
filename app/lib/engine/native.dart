import 'dart:ffi';

import 'package:ffi/ffi.dart';

typedef Handle = Pointer<Void>;

/// The C functions of `engine/src/engine.h`.
class EngineLibrary {
  EngineLibrary(String path) : this._(DynamicLibrary.open(path));

  EngineLibrary._(DynamicLibrary lib)
    : unpack = lib.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Utf8>), int Function(Pointer<Utf8>, Pointer<Utf8>)>('sc_unpack'),
      create = lib.lookupFunction<Handle Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>), Handle Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>)>(
        'sc_create',
      ),
      destroy = lib.lookupFunction<Void Function(Handle), void Function(Handle)>('sc_destroy'),
      startupError = lib.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>('sc_startup_error'),
      call = lib.lookupFunction<Pointer<Utf8> Function(Handle, Pointer<Utf8>, Pointer<Utf8>), Pointer<Utf8> Function(Handle, Pointer<Utf8>, Pointer<Utf8>)>(
        'sc_call',
      ),
      free = lib.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('sc_free'),
      progress = lib.lookupFunction<Int32 Function(Handle, Pointer<Utf8>, Int32), int Function(Handle, Pointer<Utf8>, int)>('sc_progress'),
      cancel = lib.lookupFunction<Void Function(Handle), void Function(Handle)>('sc_cancel'),
      giveWay = lib.lookupFunction<Void Function(Handle), void Function(Handle)>('sc_give_way'),
      resize = lib.lookupFunction<Void Function(Handle, Int32, Int32), void Function(Handle, int, int)>('sc_view_resize'),
      read = lib.lookupFunction<Int32 Function(Handle, Int32, Int32, Pointer<Uint8>), int Function(Handle, int, int, Pointer<Uint8>)>('sc_view_read'),
      revision = lib.lookupFunction<Int64 Function(Handle), int Function(Handle)>('sc_view_revision'),
      gesture = lib.lookupFunction<Void Function(Handle, Int32, Double, Double, Double), void Function(Handle, int, double, double, double)>('sc_view_gesture'),
      pick = lib.lookupFunction<Int32 Function(Handle, Double, Double, Pointer<Double>), int Function(Handle, double, double, Pointer<Double>)>('sc_view_pick'),
      slide = lib
          .lookupFunction<
            Int32 Function(Handle, Int64, Int64, Double, Double, Double, Double, Pointer<Double>),
            int Function(Handle, int, int, double, double, double, double, Pointer<Double>)
          >('sc_view_slide'),
      unproject = lib
          .lookupFunction<Int32 Function(Handle, Double, Double, Double, Pointer<Double>), int Function(Handle, double, double, double, Pointer<Double>)>(
            'sc_view_unproject',
          ),
      project = lib
          .lookupFunction<Int32 Function(Handle, Double, Double, Double, Pointer<Double>), int Function(Handle, double, double, double, Pointer<Double>)>(
            'sc_view_project',
          ),
      drag = lib.lookupFunction<Void Function(Handle, Double, Double, Double), void Function(Handle, double, double, double)>('sc_view_drag'),
      handles = lib.lookupFunction<Void Function(Handle, Int32, Double), void Function(Handle, int, double)>('sc_view_handles'),
      hold = lib.lookupFunction<Int32 Function(Handle, Int32, Double, Double, Pointer<Double>), int Function(Handle, int, double, double, Pointer<Double>)>(
        'sc_view_hold',
      ),
      paint = lib.lookupFunction<Int32 Function(Handle, Int32, Double, Double), int Function(Handle, int, double, double)>('sc_view_paint'),
      layers = lib.lookupFunction<Void Function(Handle, Int32, Int32), void Function(Handle, int, int)>('sc_view_layers'),
      moves = lib.lookupFunction<Void Function(Handle, Int64), void Function(Handle, int)>('sc_view_moves');

  final int Function(Pointer<Utf8>, Pointer<Utf8>) unpack;
  final Handle Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>) create;
  final void Function(Handle) destroy;
  final Pointer<Utf8> Function() startupError;
  final Pointer<Utf8> Function(Handle, Pointer<Utf8>, Pointer<Utf8>) call;
  final void Function(Pointer<Utf8>) free;
  final int Function(Handle, Pointer<Utf8>, int) progress;
  final void Function(Handle) cancel, giveWay;
  final void Function(Handle, int, int) resize;
  final int Function(Handle, int, int, Pointer<Uint8>) read;
  final int Function(Handle) revision;
  final void Function(Handle, int, double, double, double) gesture;
  final int Function(Handle, double, double, Pointer<Double>) pick;
  final int Function(Handle, int, int, double, double, double, double, Pointer<Double>) slide;
  final int Function(Handle, double, double, double, Pointer<Double>) unproject;
  final int Function(Handle, double, double, double, Pointer<Double>) project;
  final void Function(Handle, double, double, double) drag;
  final void Function(Handle, int, double) handles;
  final int Function(Handle, int, double, double, Pointer<Double>) hold;
  final int Function(Handle, int, double, double) paint;
  final void Function(Handle, int, int) layers;
  final void Function(Handle, int) moves;
}
