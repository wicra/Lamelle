import 'dart:async';

import '../printer/centauri2_words.dart';
import '../printer/control.dart';
import '../printer/link.dart';

/// Tries a filament changer from this phone, for a printer that cannot by itself: each place that holds something is taken to the
/// nozzle, and the last one back out. A place that fails is tried once more, which is often enough.
class ChangerRun {
  ChangerRun(this._link, this._told, {this.pace = const Duration(seconds: 2)});

  final PrinterLink _link;

  /// Something is new in [trial].
  final void Function() _told;

  /// How often the printer is asked.
  final Duration pace;

  final _trays = <int, TrayTrial>{};
  bool _running = false, _left = false;

  ChangerTrial get trial => ChangerTrial(trays: Map.of(_trays), running: _running);

  /// Nothing more is asked: the user went away. The place that is on its way arrives.
  void leave() => _left = true;

  /// How long a place may take, and how long the printer may rest before it is clear that nothing comes. In looks at it.
  static const _patience = 150, _settled = 10;

  Future<void> run() async {
    _running = true;
    final spools = _link.ability<SpoolControl>()!;
    var cold = false;
    try {
      final changer = await _link.changer();
      cold = ((await _link.status()).nozzleTarget ?? 0) == 0;
      for (final (i, tray) in changer.trays.indexed) {
        _note(i, tray.isEmpty ? TrayTrial.empty : TrayTrial.waiting);
      }
      // One that is there already would pass without moving.
      var there = changer.loaded;
      if (there != null) {
        final out = await _move(() => spools.unload(there!), null);
        if (out != TrayTrial.good) return _note(there, out);
      }
      there = null;
      for (final i in [..._trays.keys]) {
        if (_left || _trays[i] == TrayTrial.empty) continue;
        _note(i, TrayTrial.loading);
        var result = await _move(() => spools.load(i), i);
        if (const {TrayTrial.notFed, TrayTrial.notTaken, TrayTrial.notOut}.contains(result) && !_left && await _rests()) {
          if (await _move(() => spools.load(i), i) == TrayTrial.good) result = TrayTrial.secondTry;
        }
        _note(i, result);
        if (result.passed) there = i;
      }
      // As a finished print leaves it.
      if (there != null && !_left) {
        final out = await _move(() => spools.unload(there!), null);
        if (out != TrayTrial.good) _note(there, out);
      }
    } on PrinterException {
      // What was not tried says so.
    } finally {
      _trays.updateAll((_, trial) => trial == TrayTrial.waiting || trial == TrayTrial.loading ? TrayTrial.skipped : trial);
      _running = false;
      _told();
      if (cold) await _cool();
    }
  }

  void _note(int place, TrayTrial trial) {
    _trays[place] = trial;
    _told();
  }

  /// Sends an order, and waits for the place it should leave in the nozzle.
  Future<TrayTrial> _move(Future<void> Function() order, int? wanted) async {
    final before = (await _link.status()).codes;
    try {
      await order();
    } on NetworkCut {
      return TrayTrial.silent;
    } on PrinterException {
      final now = await _status();
      return trialOf([...?now?.codes.where((c) => !before.contains(c))]) ?? TrayTrial.fault;
    }
    var rest = 0, lost = 0;
    for (var i = 0; i < _patience; i++) {
      final now = await _status();
      if (now == null) {
        if (++lost > 15) break;
      } else {
        lost = 0;
        final wrong = now.codes.where((c) => !before.contains(c));
        if (trialOf(wrong) case final TrayTrial fault) return fault;
        if (now.state == PrinterState.idle) {
          if (await _loaded(wanted)) return TrayTrial.good;
          if (++rest > _settled) return wanted == null ? TrayTrial.notOut : TrayTrial.notFed;
        } else {
          rest = 0;
        }
      }
      await Future<void>.delayed(pace);
    }
    return TrayTrial.silent;
  }

  Future<bool> _loaded(int? wanted) async {
    try {
      return (await _link.changer()).loaded == wanted;
    } on PrinterException {
      return false;
    }
  }

  Future<PrinterStatus?> _status() async {
    try {
      return await _link.status();
    } on PrinterException {
      return null;
    }
  }

  Future<bool> _rests() async {
    for (var i = 0; i < _settled; i++) {
      if ((await _status())?.state == PrinterState.idle) return true;
      await Future<void>.delayed(pace);
    }
    return false;
  }

  /// The printer leaves its nozzle hot after a place that fails.
  Future<void> _cool() async {
    try {
      final now = await _link.status();
      if (now.state == PrinterState.idle && (now.nozzleTarget ?? 0) > 0) await _link.ability<HeatControl>()?.heat(nozzle: 0);
    } on PrinterException {
      // It cools by itself after a while.
    }
  }
}
