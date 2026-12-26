import 'dart:async';

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import 'advisor.dart';
import 'studio.dart';

/// What the printer throws away to go from one filament to the next, in a slicing.
typedef Waste = ({Duration time, double grams, double wasted, int changes});

Waste _waste(Json j) => (
  time: Duration(seconds: (j['time'] as num).round()),
  grams: (j['grams'] as num).toDouble(),
  wasted: [for (final f in j['filaments'] as List) FilamentUse(f as Json).wasted].fold(0, (sum, g) => sum + g),
  changes: j['filamentChanges'] as int? ?? 0,
);

extension WasteOfResult on SliceResult {
  double get wasted => filaments.fold(0, (sum, f) => sum + f.wasted);
}

/// The simple ways to throw away less.
enum LessWaste { oneByOne, infill, thicker, smaller }

/// Slices the plate again in every way that could throw away less filament, to say how much each one saves for real.
class WasteTrials extends ChangeNotifier {
  WasteTrials(this._studio);

  final Studio _studio;

  /// The share of the usual purge that [LessWaste.smaller] keeps.
  static const kept = .7;

  Waste? now;
  String? problem;

  /// What was sliced, among the ways that suit this plate.
  final Map<LessWaste, Waste> found = {};
  List<LessWaste> ways = const [];

  /// The one being sliced.
  LessWaste? trying;
  bool running = false, _stopped = false, _disposed = false;

  /// The purge already chosen, and whether the infill already takes some of it.
  double _purge = 1;
  bool _inside = false;

  double get progress => ways.isEmpty ? 0 : ((_done + _percent / 100) / ways.length).clamp(0, 1);
  int _done = 0;
  double _percent = 0;

  /// Worth telling: a few tenths of a gram at least.
  bool saves(LessWaste way) => switch ((now, found[way])) {
    (final Waste now, final Waste then) => now.wasted - then.wasted > (now.wasted * .02).clamp(.3, 5),
    _ => false,
  };

  /// Fewer layers, fewer changes.
  Profile? thick;

  /// What to change on the plate.
  Json plan(LessWaste way) => switch (way) {
    LessWaste.infill => {
      'values': {'flush_into_infill': true},
    },
    LessWaste.smaller => {
      'values': {'flush_into_infill': true},
      'purge': (_purge * kept * 20).round() / 20,
    },
    LessWaste.thicker => {'preset': ?thick!.preset, 'values': thick!.values},
    LessWaste.oneByOne => {'oneByOne': true},
  };

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// The plate must have been sliced: what it throws away now is already known.
  Future<void> start() async {
    final result = _studio.result;
    if (running || result == null) return;
    now = (time: result.time, grams: result.grams, wasted: result.wasted, changes: result.filamentChanges);
    running = true;
    _changed();
    final timer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      final percent = _studio.engine.progress().percent;
      if (percent >= 0) _percent = percent.toDouble();
      _changed();
    });
    try {
      final print = ConfigValues(await _studio.engine.call('config', {'type': 'print'}) as Json);
      final nozzles = (await _studio.engine.call('flush') as Json)['nozzles'] as List;
      _inside = print.text('flush_into_infill') == '1';
      _purge = nozzles.map((n) => ((n as Json)['multiplier'] as num).toDouble()).reduce((a, b) => a > b ? a : b);
      final scene = _studio.scene;
      final printed = scene.objects.where((o) => o.instances.any((i) => i.printable)).toList();
      thick = profileFor(Goal.fast, _studio.presets, print);
      ways = [
        // Of no use when every object has all the colours.
        if (printed.length > 1 && !_studio.presets.oneByOne && scene.layerCodes.isEmpty && printed.any((o) => _colors(o).length == 1)) LessWaste.oneByOne,
        if (!_inside) LessWaste.infill,
        if (thick != null) LessWaste.thicker,
        if (_purge > kept) LessWaste.smaller,
      ];
      for (final way in ways) {
        if (_stopped) break;
        trying = way;
        _percent = 0;
        _changed();
        try {
          found[way] = _waste(await _studio.engine.call('advice.try', {...plan(way), 'sameSupports': true}) as Json);
        } on EngineException catch (e) {
          if (!e.canceled) debugPrint('$way: $e'); // no room to print one by one, for instance
        }
        _done++;
      }
    } on EngineException catch (e) {
      if (!e.canceled) problem = Studio.words(e.message);
    } finally {
      timer.cancel();
      trying = null;
      running = false;
      _changed();
    }
  }

  static Set<int> _colors(SceneObject object) => {for (final part in object.solids) part.extruder};

  Future<void> stop() async {
    _stopped = true;
    while (running) {
      _studio.engine.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  /// Puts it on the plate, exactly as it was sliced, in one step to undo.
  Future<bool> apply(LessWaste way) async {
    await stop();
    return _studio.edit('advice.apply', plan(way));
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
