import 'dart:async';

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import 'studio.dart';

/// The handles around the selection: a finger that takes one turns, moves or sizes what is selected.
///
/// The view shows it at once by itself. The engine only knows when the finger leaves.
class Handles {
  Handles(this._studio);

  final Studio _studio;

  /// What the finger does, while it holds one.
  final held = ValueNotifier<Held?>(null);

  Grip _shown = Grip.none;
  double _dp = 0;

  /// Those that go with the selection and the tool.
  Grip get grip {
    if (_studio.stage == Stage.assembly) return _studio.assembly.grip;
    if (_studio.stage != Stage.prepare || _studio.slicing || _studio.painting != null || _studio.selection.isEmpty) return Grip.none;
    // A text stays on the surface of its object: the finger slides it there.
    if (_studio.part?.stamp != null && _studio.tool == Tool.none) return Grip.none;
    return switch (_studio.tool) {
      Tool.none || Tool.rotate => Grip.turn,
      Tool.move => Grip.move,
      Tool.scale => Grip.size,
      _ => Grip.none,
    };
  }

  /// The user has not found them yet.
  bool get unknown => _studio.prefs['handles'] != true;

  /// To call again whenever [grip] may have changed. [dp]: pixels of the picture in a logical pixel.
  void show(double dp) {
    final now = grip;
    if (now == _shown && dp == _dp) return;
    _shown = now;
    _dp = dp;
    _studio.view.handles(now, dp);
  }

  /// A finger comes down at this pixel. Returns false when no handle is there.
  bool take(double x, double y) {
    if (_shown == Grip.none || _shown != grip) return false;
    held.value = _studio.view.hold(HoldPhase.take, x, y);
    return held.value != null;
  }

  /// Returns true when it just came to a rest: the finger should feel it.
  bool move(double x, double y) {
    final before = held.value;
    if (before == null) return false;
    final now = held.value = _studio.view.hold(HoldPhase.move, x, y);
    return now != null && now.rests && !now.nothing && now.value != before.value;
  }

  void cancel() {
    if (held.value == null) return;
    held.value = null;
    _studio.view.hold(HoldPhase.back, 0, 0);
  }

  Future<void> drop() async {
    final done = held.value;
    if (done == null || done.nothing) return cancel();
    held.value = null;
    _studio.view.hold(HoldPhase.leave, 0, 0);
    final target = _studio.stage == Stage.assembly ? const <String, dynamic>{} : _studio.target;
    final kept = await switch (done.grip) {
      Grip.turn when _studio.stage == Stage.assembly => _studio.assembly.turn(done.axis, done.value),
      Grip.move when _studio.stage == Stage.assembly => _studio.assembly.move([for (final a in done.axis) a * done.value]),
      Grip.turn => _studio.edit('rotate', {...target, 'axis': done.axis, 'angle': done.value}),
      Grip.move => _studio.edit('move', {
        ...target,
        'delta': [for (final a in done.axis) a * done.value],
      }),
      _ => _studio.edit('scale', {
        ...target,
        'by': [done.value, done.value, done.value],
      }),
    };
    // Refused: it goes back where it was. Unless another one is already held.
    if (!kept && held.value == null) _studio.view.hold(HoldPhase.back, 0, 0);
    if (unknown) await _studio.setPref('handles', true);
  }
}
