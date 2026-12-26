import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'native.dart';

typedef Json = Map<String, dynamic>;

/// A message meant for the user, already translated by the engine, or the code of one.
class EngineException implements Exception {
  const EngineException(this.message, {this.canceled = false, this.internal = false, this.detail});

  /// Something that should not have happened: the user is only told that it did.
  const EngineException.unexpected(String this.detail) : message = 'unexpected', canceled = false, internal = true;

  final String message;
  final bool canceled, internal;

  /// For who makes the app.
  final String? detail;

  @override
  String toString() => detail ?? message;
}

/// What a finger touches on the plate.
class Hit {
  const Hit(this.object, this.instance, this.volume, this.point, this.normal);

  final int object, instance, volume;
  final List<double> point, normal;
}

enum Gesture { orbit, pan, zoom }

/// What the handles around the selection are for.
enum Grip { none, turn, move, size }

/// What a finger does with a handle. [back]: it was for nothing.
enum HoldPhase { take, move, leave, back }

/// How far a finger brought the handle that it holds.
class Held {
  const Held(this.grip, this.axis, this.value, {this.rests = false, this.flat = false});

  final Grip grip;
  final List<double> axis;

  /// Degrees around the axis, millimetres along it, or how many times larger.
  final double value;

  /// It stopped there by itself; and there it lies flat, or is in the middle of the plate.
  final bool rests, flat;

  /// Nothing changed.
  bool get nothing => switch (grip) {
    Grip.turn => value.remainder(360).abs() < 1e-6,
    Grip.size => (value - 1).abs() < 1e-6,
    _ => value.abs() < 1e-6,
  };
}

/// Port of the slicing engine: computations go through [call], touch goes through [view].
abstract interface class SlicerEngine {
  Future<dynamic> call(String method, [Json arguments = const {}]);

  /// The postures of an object (`advice`), only to say something about it: any [call] made meanwhile comes first, and this
  /// one then answers null.
  Future<List<dynamic>?> glance(int object);

  /// Percent of the running slicing with the name of its step, or -1.
  ({int percent, String step}) progress();
  void cancel();
  EngineView get view;

  /// What should not have happened since the start, the last first, for a report.
  List<String> get surprises;
  Future<void> dispose();
}

/// The 3D view. Every function returns at once.
abstract interface class EngineView {
  /// Address of the native engine, for the platform code that owns the texture.
  int get address;
  int get revision;
  void resize(int width, int height);
  Uint8List? read(int width, int height);
  void gesture(Gesture kind, double a, double b, [double c = 0]);
  Hit? pick(double x, double y);

  /// Shows a text or a drawing moved along its object, by a finger that took it at a pixel and is at another one.
  /// Tells where it is then, or nothing where there is no object. Back to its place with part 0.
  Hit? slide(int instance, int part, (double, double) from, (double, double) to);

  /// Point of the horizontal plane at height [z] under a pixel.
  (double, double)? onPlane(double x, double y, [double z = 0]);
  (double, double)? project(double x, double y, double z);
  void drag(double dx, double dy, [double dz = 0]);

  /// The handles around the selection. [dp]: pixels of the picture in a logical pixel.
  void handles(Grip kind, double dp);

  /// A finger takes the handle at this pixel, brings it to another one, and leaves it. What is selected follows on the
  /// screen, until the engine is told. Nothing when there is no handle there, or not any more.
  Held? hold(HoldPhase phase, double x, double y);
  bool paint(int phase, double x, double y);
  void showLayers(int first, int last);
  void showMoves(int last);
}

/// The engine compiled from `engine/`, driven from a background isolate.
class NativeEngine implements SlicerEngine {
  NativeEngine._(this._isolate, this._requests, this._replies, String library, int address) : view = _NativeView(EngineLibrary(library), address);

  static Future<NativeEngine> start({required String library, required String resources, required String data, required String temp, String? unpack}) async {
    final replies = ReceivePort();
    final isolate = await Isolate.spawn(_serve, (replies.sendPort, library, resources, data, temp, unpack), debugName: 'engine');
    final stream = replies.asBroadcastStream();
    final first = await stream.first;
    if (first is String) {
      replies.close();
      isolate.kill();
      throw EngineException(first, internal: true);
    }
    final (SendPort port, int address) = first as (SendPort, int);
    return NativeEngine._(isolate, port, replies, library, address).._listen(stream);
  }

  static void _serve((SendPort, String, String, String, String, String?) setup) {
    final (replies, path, resources, data, temp, archive) = setup;
    final EngineLibrary lib;
    final Handle handle;
    try {
      lib = EngineLibrary(path);
      handle = using((arena) {
        Pointer<Utf8> c(String s) => s.toNativeUtf8(allocator: arena);
        if (archive != null && lib.unpack(c(archive), c(resources)) == 0) throw StateError('Could not unpack the printer profiles');
        final created = lib.create(c(resources), c(data), c(temp));
        if (created == nullptr) throw StateError(lib.startupError().toDartString());
        return created;
      });
    } catch (e) {
      replies.send('$e');
      return;
    }
    final requests = ReceivePort();
    requests.listen((message) {
      if (message == null) {
        lib.destroy(handle);
        replies.send(null);
        requests.close();
        return;
      }
      final (int id, String method, String arguments) = message as (int, String, String);
      Object? reply;
      try {
        reply = using((arena) {
          final memory = lib.call(handle, method.toNativeUtf8(allocator: arena), arguments.toNativeUtf8(allocator: arena));
          final text = memory.toDartString();
          lib.free(memory);
          return jsonDecode(text);
        });
      } catch (e) {
        reply = {'error': '$e', 'internal': true};
      }
      replies.send((id, reply));
    });
    replies.send((requests.sendPort, handle.address));
  }

  final Isolate _isolate;
  final SendPort _requests;
  final ReceivePort _replies;
  final _pending = <int, (String, Completer<dynamic>)>{};
  final _stopped = Completer<void>();
  int _next = 0;

  @override
  final EngineView view;

  @override
  final surprises = <String>[];

  void _listen(Stream<dynamic> stream) => stream.listen((message) {
    if (message == null) {
      _stopped.complete();
      return;
    }
    final (int id, dynamic reply) = message as (int, dynamic);
    final (method, completer) = _pending.remove(id)!;
    if (reply is Map && reply['internal'] == true) {
      final what = '$method : ${reply['error']}';
      debugPrint(what);
      surprises
        ..remove(what)
        ..insert(0, what);
      if (surprises.length > 5) surprises.removeLast();
      completer.completeError(EngineException.unexpected(what));
    } else if (reply is Map && reply.containsKey('error')) {
      completer.completeError(EngineException(reply['error'] as String, canceled: reply['canceled'] == true));
    } else {
      completer.complete((reply as Map)['ok']);
    }
  });

  int _glances = 0;

  @override
  Future<List<dynamic>?> glance(int object) async {
    _glances++;
    try {
      return await _post('advice', {'object': object, 'glance': true}) as List;
    } on EngineException catch (e) {
      if (e.canceled) return null;
      rethrow;
    } finally {
      _glances--;
    }
  }

  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) {
    if (_glances > 0) (view as _NativeView).giveWay();
    return _post(method, arguments);
  }

  Future<dynamic> _post(String method, Json arguments) {
    final id = _next++;
    final completer = Completer<dynamic>();
    _pending[id] = (method, completer);
    _requests.send((id, method, jsonEncode(arguments)));
    return completer.future;
  }

  @override
  ({int percent, String step}) progress() => (view as _NativeView).progress();

  @override
  void cancel() => (view as _NativeView).cancel();

  @override
  Future<void> dispose() async {
    _requests.send(null);
    await _stopped.future;
    _replies.close();
    _isolate.kill();
  }
}

class _NativeView implements EngineView {
  _NativeView(this._lib, this.address) : _handle = Pointer.fromAddress(address);

  final EngineLibrary _lib;
  final Handle _handle;
  final Pointer<Double> _out = calloc<Double>(10);
  final Pointer<Uint8> _text = calloc<Uint8>(256);

  @override
  final int address;

  ({int percent, String step}) progress() {
    final percent = _lib.progress(_handle, _text.cast(), 256);
    return (percent: percent, step: _text.cast<Utf8>().toDartString());
  }

  void cancel() => _lib.cancel(_handle);
  void giveWay() => _lib.giveWay(_handle);

  @override
  int get revision => _lib.revision(_handle);

  @override
  void resize(int width, int height) => _lib.resize(_handle, width, height);

  @override
  Uint8List? read(int width, int height) {
    final pixels = malloc<Uint8>(width * height * 4);
    try {
      return _lib.read(_handle, width, height, pixels) == 0 ? null : Uint8List.fromList(pixels.asTypedList(width * height * 4));
    } finally {
      malloc.free(pixels);
    }
  }

  @override
  void gesture(Gesture kind, double a, double b, [double c = 0]) => _lib.gesture(_handle, kind.index, a, b, c);

  Hit get _hit => Hit(_out[0].toInt(), _out[1].toInt(), _out[2].toInt(), [_out[4], _out[5], _out[6]], [_out[7], _out[8], _out[9]]);

  @override
  Hit? pick(double x, double y) => _lib.pick(_handle, x, y, _out) == 0 ? null : _hit;

  @override
  Hit? slide(int instance, int part, (double, double) from, (double, double) to) =>
      _lib.slide(_handle, instance, part, from.$1, from.$2, to.$1, to.$2, _out) == 0 ? null : _hit;

  @override
  (double, double)? onPlane(double x, double y, [double z = 0]) => _lib.unproject(_handle, x, y, z, _out) == 0 ? null : (_out[0], _out[1]);

  @override
  (double, double)? project(double x, double y, double z) => _lib.project(_handle, x, y, z, _out) == 0 ? null : (_out[0], _out[1]);

  @override
  void drag(double dx, double dy, [double dz = 0]) => _lib.drag(_handle, dx, dy, dz);

  @override
  void handles(Grip kind, double dp) => _lib.handles(_handle, kind.index, dp);

  @override
  Held? hold(HoldPhase phase, double x, double y) => switch (_lib.hold(_handle, phase.index, x, y, _out)) {
    0 => null,
    // As they are numbered in the engine: three to turn, two to move, one to size.
    final id => Held(
      id < 4
          ? Grip.turn
          : id < 10
          ? Grip.move
          : Grip.size,
      [_out[0], _out[1], _out[2]],
      _out[3],
      rests: _out[4] != 0,
      flat: _out[5] != 0,
    ),
  };

  @override
  bool paint(int phase, double x, double y) => _lib.paint(_handle, phase, x, y) != 0;

  @override
  void showLayers(int first, int last) => _lib.layers(_handle, first, last);

  @override
  void showMoves(int last) => _lib.moves(_handle, last);
}
