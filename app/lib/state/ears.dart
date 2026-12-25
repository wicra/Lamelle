import 'dart:async';

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import 'studio.dart';

/// The little discs that hold an object on the plate, put one by one with the finger or all at once.
class EarsModel extends ChangeNotifier {
  EarsModel(this.studio);

  final Studio studio;

  int? _instance;
  bool get open => _instance != null;

  /// Diameter, in mm.
  double size = 8, min = 3, max = 30;
  bool _sized = false;

  /// Starts with this object, or follows it.
  void begin(SceneInstance instance) {
    if (_instance == instance.id) return;
    _instance = instance.id;
    unawaited(_open(instance.id));
  }

  Future<void> _open(int instance) => studio.run(() async {
    if (!_sized) {
      final sizes = await studio.engine.call('ears') as Json;
      size = (sizes['size'] as num).toDouble();
      min = (sizes['min'] as num).toDouble();
      max = (sizes['max'] as num).toDouble();
      _sized = true;
    }
    if (_instance == instance) await studio.engine.call('view.ears', {'instance': instance});
    notifyListeners();
  });

  void end() {
    if (!open) return;
    _instance = null;
    unawaited(studio.engine.call('view.ears'));
  }

  /// The finger on the plate, in pixels. False when nothing was there.
  Future<bool> touch(double x, double y) async {
    if (!open) return false;
    final reply = await studio.run(() => studio.engine.call('ears.touch', {'instance': _instance, 'x': x, 'y': y, 'size': size}));
    if (reply is! Json || reply['changed'] != true) return false;
    await studio.adoptScene(reply);
    return true;
  }

  Future<void> automatic() => studio.edit('ears.auto', {'instance': _instance, 'size': size});

  Future<void> clear() => studio.edit('ears.clear', {'object': studio.scene.objectOf(_instance!)!.id});

  /// While the slider moves.
  void slide(double value) {
    size = value.clamp(min, max);
    notifyListeners();
  }

  /// Those already there follow.
  Future<void> resize(double value) async {
    slide(value);
    final object = studio.scene.objectOf(_instance!)!;
    if (object.ears > 0) await studio.edit('ears.size', {'object': object.id, 'size': size});
  }
}
