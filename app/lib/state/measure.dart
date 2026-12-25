import 'dart:async';

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import 'studio.dart';

/// Lengths, diameters and angles: of one thing that was touched, or between two.
class MeasureModel extends ChangeNotifier {
  MeasureModel(this.studio);

  final Studio studio;

  bool _open = false;

  /// As the engine named them, the first one first.
  List<Json> _touches = const [];
  double _density = 1;
  Measured? result;

  /// The very point under the finger, rather than the corner or the edge beside it.
  bool free = false;
  void setFree(bool on) {
    free = on;
    notifyListeners();
  }

  /// Starts, or measures again what changed meanwhile.
  void begin() {
    if (!_open) {
      _open = true;
      notifyListeners();
    } else if (_touches.isNotEmpty) {
      unawaited(studio.run(_measure));
    }
  }

  void end() {
    if (!_open) return;
    _open = false;
    if (_touches.isNotEmpty) unawaited(clear());
  }

  Future<void> _measure() async {
    final reply = await studio.engine.call('measure', {'touches': _touches, 'density': _density}) as Json?;
    _touches = (reply?['touches'] as List? ?? const []).cast();
    result = _touches.isEmpty ? null : Measured(reply!);
    notifyListeners();
  }

  /// The finger, in pixels of the view, which has [density] of them per point of the screen. False when nothing was there.
  /// The first thing touched stays when there are already two.
  Future<bool> touch(double x, double y, double density) async {
    final found = await studio.run(() async {
      final touch = await studio.engine.call('measure.touch', {'x': x, 'y': y, 'density': density, 'free': free}) as Json?;
      if (touch == null || !_open) return false;
      _density = density;
      _touches = [..._touches.take(1), touch];
      await _measure();
      return true;
    });
    return found ?? false;
  }

  Future<void> remove(int index) async {
    _touches = [..._touches]..removeAt(index);
    await studio.run(_measure);
  }

  Future<void> clear() async {
    _touches = const [];
    result = null;
    notifyListeners();
    await studio.engine.call('measure', {'touches': const <Json>[]});
  }

  /// The measure that says how large the object is. Nothing when there is none, or when it is between two objects.
  double? get size {
    final all = result?.features ?? const [];
    if (all.isEmpty || all.any((f) => f.instance != all.first.instance)) return null;
    final value = all.length == 1 ? all.first.length ?? all.first.diameter : result!.axes ?? result!.distance;
    return value != null && value > 1e-3 ? value : null;
  }

  /// Makes the whole object larger or smaller, so that this measure is right.
  Future<void> resize(double wanted) {
    final ratio = wanted / size!;
    return studio.edit('scale', {
      'instances': [result!.features.first.instance],
      'by': [ratio, ratio, ratio],
    });
  }
}
