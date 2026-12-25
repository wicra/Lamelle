import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import 'studio.dart';

/// Which part of the G-code is shown, and how.
class PreviewModel extends ChangeNotifier {
  PreviewModel(this.studio) {
    studio.addListener(_studioChanged);
    _studioChanged();
  }

  final Studio studio;
  PreviewInfo? info;

  int low = 0, high = 0;

  /// Only the top layer.
  bool single = false;
  MoveDetails? move;
  int? moveAt;
  bool playing = false;
  int speed = 1;

  int mode = 1;
  List<({int color, double value})> range = const [];
  final hiddenRoles = <int>{}, shownOptions = <int>{};

  /// Lines of the G-code around the current move.
  List<String> lines = const [];
  int firstLine = 0;
  bool showLines = false;

  Timer? _timer;
  bool _asking = false, _again = false;

  void _studioChanged() {
    final next = studio.preview;
    if (identical(next, info)) return;
    // Sliced again with the same layers: the one looked at stays.
    final kept = info != null && next != null && info!.layers.length == next.layers.length ? (low, high) : null;
    info = next;
    _stop();
    move = null;
    moveAt = null;
    lines = const [];
    if (next == null) return notifyListeners();
    low = kept?.$1 ?? 0;
    high = kept?.$2 ?? math.max(0, next.layers.length - 1);
    single = false;
    hiddenRoles.clear();
    shownOptions.clear();
    // By filament when there are several, or when a file does not tell what its lines are for.
    final colors = studio.printedWith.length > 1 || (studio.result?.origin != null && next.roles.length < 2);
    unawaited(setMode(colors ? 2 : 1));
    _apply();
  }

  void _apply() {
    studio.view.showLayers(single ? high : low, high);
    unawaited(_describe());
    notifyListeners();
  }

  void setLayers(int from, int to) {
    final last = info!.layers.length - 1;
    high = to.clamp(0, last);
    low = from.clamp(0, high);
    moveAt = null;
    _stop();
    _apply();
  }

  /// The layer whose top is at this height, or the closest one.
  int layerAt(double z) {
    final layers = info!.layers;
    var best = 0;
    for (var i = 1; i < layers.length; i++) {
      if ((layers[i] - z).abs() < (layers[best] - z).abs()) best = i;
    }
    return best;
  }

  void setSingle(bool value) {
    single = value;
    moveAt = null;
    _apply();
  }

  void setMove(int value) {
    moveAt = value;
    studio.view.showMoves(value);
    unawaited(_describe());
    notifyListeners();
  }

  /// Asks where the nozzle is; when it is called faster than answered, only the last one counts.
  Future<void> _describe() async {
    if (_asking) {
      _again = true;
      return;
    }
    _asking = true;
    try {
      do {
        _again = false;
        final reply = await studio.engine.call('preview.move') as Json;
        move = MoveDetails(reply);
        if (showLines) {
          final from = math.max(1, move!.line - 3);
          final text = await studio.engine.call('preview.gcode', {'line': from, 'count': 8}) as Json;
          firstLine = text['first'] as int;
          lines = (text['lines'] as List).cast();
        }
      } while (_again);
    } on EngineException catch (e) {
      debugPrint('$e');
    }
    _asking = false;
    if (!_disposed) notifyListeners();
  }

  void toggleLines() {
    showLines = !showLines;
    notifyListeners();
    unawaited(_describe());
  }

  // ---- Playing the moves of the layer

  void togglePlay() {
    if (playing) {
      _stop();
      return notifyListeners();
    }
    final m = move;
    if (m == null) return;
    playing = true;
    var at = (moveAt == null || moveAt! >= m.last) ? m.first : moveAt!;
    _timer = Timer.periodic(const Duration(milliseconds: 40), (_) {
      final current = move;
      if (current == null) return;
      at += math.max(1, (current.last - current.first) ~/ 500) * speed;
      if (at >= current.last) {
        if (high < info!.layers.length - 1) {
          // Next layer, from its first move.
          high++;
          low = math.min(low, high);
          studio.view.showLayers(single ? high : low, high);
          move = null;
          moveAt = null;
          unawaited(
            _describe().then((_) {
              if (playing && move != null) at = move!.first;
            }),
          );
          notifyListeners();
          return;
        }
        setMove(current.last);
        _stop();
        return notifyListeners();
      }
      setMove(at);
    });
    notifyListeners();
  }

  void _stop() {
    _timer?.cancel();
    playing = false;
  }

  void setSpeed(int value) {
    speed = value;
    notifyListeners();
  }

  // ---- Colours

  Future<void> setMode(int value) async {
    mode = value;
    notifyListeners();
    final reply = await studio.engine.call('preview.mode', {'type': value}) as List;
    range = [for (final r in reply) (color: parseColor(r['color'] as String).toARGB32(), value: (r['value'] as num).toDouble())];
    if (!_disposed) notifyListeners();
  }

  void toggleRole(int id) {
    final visible = hiddenRoles.remove(id);
    if (!visible) hiddenRoles.add(id);
    unawaited(studio.engine.call('preview.toggle', {'option': false, 'id': id, 'visible': visible}));
    notifyListeners();
  }

  void toggleOption(int id) {
    final hidden = shownOptions.remove(id);
    if (!hidden) shownOptions.add(id);
    unawaited(studio.engine.call('preview.toggle', {'option': true, 'id': id, 'visible': !hidden}));
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _stop();
    studio.removeListener(_studioChanged);
    super.dispose();
  }
}
