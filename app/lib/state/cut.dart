import 'dart:async';

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import 'studio.dart';

/// What holds the pieces together once they are printed.
enum Joint {
  none('Aucune'),
  plug('Tenons'),
  dowel('Chevilles'),
  snap('Clips'),
  dovetail('Queue d’aronde');

  const Joint(this.label);

  final String label;

  /// Several small parts across the cut.
  bool get pins => this == plug || this == dowel || this == snap;
}

enum PinShape {
  circle('Rond'),
  square('Carré'),
  hexagon('Hexagone'),
  triangle('Triangle');

  const PinShape(this.label);

  final String label;
}

/// The cut being prepared on the selected object, shown on the plate while it changes.
class CutModel extends ChangeNotifier {
  CutModel(this.studio);

  final Studio studio;

  SceneInstance? _instance;
  bool get open => _instance != null;

  /// The direction the cut goes across: 0, 1 or 2, and where. In mm.
  int axis = 2;
  double at = 0, tiltX = 0, tiltY = 0;

  /// The pieces to keep, both in one object, and resting on the cut.
  bool upper = true, lower = true, together = false, flat = true;

  Joint joint = Joint.none;

  // Pins
  PinShape shape = PinShape.circle;
  bool tapered = false;
  double size = 5, depth = 5;
  int count = 2;

  /// On the plate. Those the engine placed, or those of the user.
  List<List<double>> points = const [];
  bool _byHand = false, _sized = false;

  /// The widest pin that fits there, in mm.
  double room = 0;

  /// Some do not fit any more.
  bool crowded = false;

  // Dovetail
  double width = 10, height = 4;
  int grooves = 1;
  bool turned = false;

  /// Between the pieces, so that they go together. In mm.
  double gap = .15;

  /// Why nothing can be shown.
  String? problem;

  double get min => _instance!.min[axis];
  double get max => _instance!.max[axis];

  /// What the pieces are called, the one that comes first on the axis first.
  (String, String) get sides => const [('la gauche', 'la droite'), ('l’avant', 'l’arrière'), ('le bas', 'le haut')][axis];

  bool get ready => problem == null && (!joint.pins || points.isNotEmpty) && (upper || lower);

  Json get _plane => {'instance': _instance!.id, 'axis': axis, 'at': at, 'tiltX': tiltX, 'tiltY': tiltY, if (joint == Joint.dovetail && turned) 'turn': 90};
  Json get _pins => {'type': joint.name, 'shape': shape.name, 'tapered': tapered, 'size': size, 'depth': depth, 'gap': gap, 'points': points};
  Json get _request => {
    ..._plane,
    if (joint.pins) 'connectors': _pins,
    if (joint == Joint.dovetail) 'groove': {'width': width, 'depth': height, 'gap': gap, 'count': grooves},
  };

  /// Starts with this object, or follows it after it changed.
  void begin(SceneInstance instance) {
    final before = _instance, same = before?.id == instance.id;
    if (!same || !listEquals(before!.min, instance.min) || !listEquals(before.max, instance.max)) _byHand = false;
    _instance = instance;
    if (!same) {
      // The kind of joint stays: a large object is often cut several times.
      _sized = false;
      tiltX = tiltY = 0;
      upper = lower = true;
      together = false;
      _go(2);
    }
    at = at.clamp(min, max);
    _refresh();
  }

  void end() {
    if (!open) return;
    _instance = null;
    unawaited(studio.engine.call('view.cut'));
  }

  void _go(int next) {
    axis = next;
    at = (min + max) / 2;
    // Pieces cut upright stay as they stand: they were already flat on the plate.
    flat = next == 2;
  }

  void setAxis(int next) => _change(() {
    _go(next);
    tiltX = tiltY = 0;
  }, moved: true);

  /// The cut goes elsewhere: the pins find their places again.
  void movePlane({double? at, double? tiltX, double? tiltY}) => _change(() {
    this.at = (at ?? this.at).clamp(min, max);
    this.tiltX = tiltX ?? this.tiltX;
    this.tiltY = tiltY ?? this.tiltY;
  }, moved: true);

  void setJoint(Joint next) => _change(() {
    if (next != joint) _sized = false;
    joint = next;
    if (next != Joint.none) together = false;
  }, moved: true);

  void setPins({PinShape? shape, bool? tapered, double? size, double? depth, int? count}) => _change(() {
    this.shape = shape ?? this.shape;
    this.tapered = tapered ?? this.tapered;
    if (size != null || depth != null) _sized = true;
    this.size = (size ?? this.size).clamp(.5, 50);
    this.depth = (depth ?? this.depth).clamp(.5, 50);
    if (count != null) this.count = count.clamp(1, 20);
  }, moved: count != null);

  void setGroove({double? width, double? height, int? grooves, bool? turned}) => _change(() {
    if (width != null || height != null) _sized = true;
    if (turned != null) _sized = false;
    this.width = (width ?? this.width).clamp(1, 200);
    this.height = (height ?? this.height).clamp(.5, 100);
    this.grooves = (grooves ?? this.grooves).clamp(1, 20);
    this.turned = turned ?? this.turned;
  });

  void setGap(double value) => _change(() => gap = value.clamp(0, 1));

  void setPieces({bool? upper, bool? lower, bool? together, bool? flat}) {
    this.upper = upper ?? this.upper;
    this.lower = lower ?? this.lower;
    this.together = together ?? this.together;
    this.flat = flat ?? this.flat;
    notifyListeners();
  }

  void _change(VoidCallback change, {bool moved = false}) {
    if (!open) return;
    change();
    if (moved) _byHand = false;
    _refresh();
  }

  // Only the last state matters: the engine is not asked again before it answered.
  bool _asking = false, _again = false;
  bool get busy => _asking;
  Future<void> _work = Future.value();

  void _refresh() {
    notifyListeners();
    _again = true;
    if (!_asking) _work = _ask();
  }

  Future<void> _ask() async {
    _asking = true;
    while (_again && open) {
      _again = false;
      // What is found is shown where it was looked for, even if the finger went further since.
      final plane = _plane, joint = this.joint;
      bool stale() => !open || this.joint != joint || _instance!.id != plane['instance'];
      try {
        if (joint == Joint.dovetail && !_sized) {
          final found = await studio.engine.call('cut.groove', plane) as Json;
          if (stale()) continue;
          if (!_sized) {
            width = (found['width'] as num).toDouble();
            height = (found['depth'] as num).toDouble();
          }
        }
        if (joint.pins && !_byHand) {
          final found = await studio.engine.call('cut.points', {...plane, 'connectors': _pins, 'count': count, 'fit': !_sized}) as Json;
          if (stale()) continue;
          if (!_byHand) _keep(found);
          if (!_sized) {
            size = (found['size'] as num).toDouble();
            depth = (found['depth'] as num).toDouble();
          }
        }
        final shown = await studio.engine.call('view.cut', {..._request, ...plane});
        if (stale()) continue;
        if (joint.pins && shown is Json) {
          room = (shown['room'] as num).toDouble();
          crowded = (shown['points'] as List).contains(false);
        }
        problem = null;
      } on EngineException catch (e) {
        problem = Studio.words(e.message);
      }
      notifyListeners();
    }
    _asking = false;
  }

  void _keep(Json found) => points = [
    for (final p in found['points'] as List) [for (final v in p as List) (v as num).toDouble()],
  ];

  /// The finger on the cut, in pixels: adds a pin there, or takes away the one it touches.
  Future<bool> touch(double x, double y) async {
    await _work;
    if (!open || !joint.pins) return false;
    final reply = await studio.run(() => studio.engine.call('cut.touch', {..._plane, 'connectors': _pins, 'x': x, 'y': y}));
    if (reply is! Json || !open) return false;
    if (reply['refused'] == true) studio.notify('Pas assez de matière ici pour ${joint == Joint.snap ? 'un clip' : 'une fixation'} de cette taille.');
    if (reply['changed'] != true) return false;
    _keep(reply);
    _byHand = true;
    count = points.isEmpty ? 1 : points.length;
    _refresh();
    return true;
  }

  Future<bool> cut() async {
    await _work;
    if (!open || !ready) return false;
    // Pins would be under the piece they stand on.
    final standing = joint == Joint.plug || joint == Joint.snap || joint == Joint.dovetail;
    final done = await studio.edit('cut', {
      ..._request,
      'keepUpper': upper,
      'keepLower': lower,
      'asParts': together,
      'placeUpper': flat,
      'placeLower': flat && axis != 2 && !standing,
    });
    if (!done) return false;
    await studio.setTool(Tool.none);
    await studio.select({});
    return true;
  }
}
