import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../engine/models.dart';
import 'settings.dart';
import 'studio.dart';

/// Other settings between two heights of an object, shown on the plate while they are chosen.
class HeightsModel extends ChangeNotifier {
  HeightsModel(this.studio);

  final Studio studio;

  int? _object;
  bool get open => _object != null;
  SceneObject? get object => studio.scene.objects.where((o) => o.id == _object).firstOrNull;
  List<HeightRange> get ranges => object?.ranges ?? const [];
  double get top => object?.instances.firstOrNull?.size[2] ?? 0;

  /// The one chosen among those of the object, or null for a new one.
  int? index;
  HeightRange? get chosen => index == null ? null : ranges.elementAtOrNull(index!);

  /// In mm, from the bottom of the object.
  double from = 0, to = 0;

  /// Nothing is left for a new one.
  bool get full => from == to;

  /// To say what a range changes.
  Map<String, OptionDefinition> definitions = const {};

  /// Starts with this object, or follows it after it changed.
  void begin(SceneObject next) {
    final same = _object == next.id;
    _object = next.id;
    if (!same) unawaited(_load());
    if (!same || (index ?? 0) >= next.ranges.length) index = next.ranges.isEmpty ? null : 0;
    _follow();
  }

  Future<void> _load() async {
    definitions = await SettingsModel.definitionsOf(studio.engine, 'print');
    notifyListeners();
  }

  void end() {
    if (!open) return;
    _object = index = null;
    unawaited(studio.engine.call('view.band'));
  }

  void select(int? next) {
    index = next;
    _follow();
  }

  void _follow() {
    final range = chosen;
    final (low, high) = range == null ? _room() : (range.from, range.to);
    from = low;
    to = high;
    _show();
  }

  /// Where a new one would go: above the last one, or in the first gap.
  (double, double) _room() {
    final edges = [
      0.0,
      for (final r in ranges) ...[r.from, r.to],
      top,
    ];
    var best = (0.0, 0.0);
    for (var i = 0; i < edges.length; i += 2) {
      if (edges[i + 1] - edges[i] >= .5) best = (edges[i], edges[i + 1]);
    }
    final (low, high) = best;
    return (low, math.min(high, low + math.max(2, ((high - low) / 3).roundToDouble())));
  }

  void _show() {
    notifyListeners();
    unawaited(studio.engine.call('view.band', full ? const {} : {'object': _object, 'from': from, 'to': to}));
  }

  /// While the finger slides.
  void slide(double from, double to) {
    if (to - from < .2) return;
    this.from = from;
    this.to = to;
    _show();
  }

  /// The finger is up: a range that exists goes there.
  Future<void> drop() async {
    if (index != null) await _put();
  }

  Future<bool> _put() async {
    final middle = (from + to) / 2;
    final done = await studio.edit('range.put', {'object': _object, 'from': from, 'to': to, 'range': ?index});
    if (done && open) index = ranges.indexWhere((r) => r.from <= middle && middle <= r.to);
    _follow();
    return done;
  }

  /// The number of the range, made if it was only drawn.
  Future<int?> keep() async => index ?? (await _put() ? index : null);

  Future<void> set(String key, Object? value) async {
    final range = await keep();
    if (range != null) await studio.edit('object.config', {'object': _object, 'range': range, 'key': key, 'value': value});
  }

  Future<void> remove() async {
    final gone = index;
    if (gone == null) return;
    index = null;
    if (!await studio.edit('range.delete', {'object': _object, 'range': gone})) index = gone;
    _follow();
  }
}
