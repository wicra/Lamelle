import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../printer/control.dart';
import '../printer/link.dart';
import 'printers.dart';
import 'studio.dart';

/// The place of a printer that has no filament changer.
const onlySpool = -1;

/// What a place holds. Null when the printer does not tell, or has no changer.
Tray? trayAt(List<Tray> trays, int place) => place == onlySpool ? null : trays.elementAtOrNull(place);

/// How a print uses what the spools hold, from its first layer to its last.
class PrintCourse {
  const PrintCourse({required this.file, required this.layers, required this.uses, this.times = const []});

  /// What was sliced here, or opened: known step by step.
  factory PrintCourse.of(SliceResult result, String file, PrintOptions options) {
    final uses = <int, List<double>>{};
    for (final f in result.filaments) {
      final place = options.trays[f.slot] ?? options.tray ?? onlySpool, more = f.course.isEmpty ? [f.grams] : f.course;
      final before = uses[place];
      uses[place] = before == null || before.length != more.length ? more : [for (final (i, grams) in before.indexed) grams + more[i]];
    }
    return PrintCourse(file: file, layers: math.max(1, result.layers), uses: uses, times: result.course);
  }

  /// A file of the printer, that only tells how much it takes in all from each place: as if each layer took as much. Null when it does
  /// not say from where.
  static PrintCourse? ofFile(String file, Map<int, double> grams, {int? layers, Duration? time}) => grams.values.every((g) => g <= 0)
      ? null
      : PrintCourse(
          file: file,
          layers: math.max(1, layers ?? 1),
          uses: {
            for (final MapEntry(key: place, :value) in grams.entries)
              if (value > 0) place: [value],
          },
          times: [if (time != null) time.inSeconds.toDouble()],
        );

  PrintCourse.fromJson(Json j)
    : file = j['file'] as String,
      layers = j['layers'] as int,
      uses = {for (final MapEntry(:key, :value) in (j['uses'] as Json).entries) int.parse(key): _numbers(value)},
      times = _numbers(j['times']);

  static List<double> _numbers(dynamic list) => [for (final v in list as List) (v as num).toDouble()];

  Json toJson() => {
    'file': file,
    'layers': layers,
    'uses': {for (final MapEntry(:key, :value) in uses.entries) '$key': value},
    'times': times,
  };

  final String file;
  final int layers;

  /// For each place of the changer, the grams used once each step is over. The layers are shared evenly between the steps.
  final Map<int, List<double>> uses;

  /// The seconds each of these steps ends at.
  final List<double> times;

  double total(int place) => uses[place]?.last ?? 0;

  /// The grams used when this many layers are done.
  double usedAt(int place, int layer) => switch (uses[place]) {
    final List<double> course => _at(course, (layer / layers).clamp(0.0, 1.0) * course.length),
    null => 0,
  };

  static double _at(List<double> course, double step) {
    final i = step.floor(), before = i == 0 ? 0.0 : course[i - 1];
    return i >= course.length ? before : before + (course[i] - before) * (step - i);
  }

  /// Where a spool with this many grams ends. Null when it is enough.
  ({int layer, Duration? after})? endOf(int place, double grams) {
    final course = uses[place] ?? const <double>[], i = course.indexWhere((used) => used > grams);
    if (i < 0) return null;
    final before = i == 0 ? 0.0 : course[i - 1], step = i + (math.max(grams, before) - before) / (course[i] - before);
    return (
      layer: math.max(1, (step / course.length * layers).floor()),
      after: times.length == course.length ? Duration(seconds: _at(times, step).round()) : null,
    );
  }
}

/// What a print takes from a place, and what is there.
class SpoolNeed {
  const SpoolNeed({required this.place, required this.grams, this.left, this.end});

  final int place;
  final double grams;

  /// Null when the user did not tell.
  final double? left;

  /// Where the spool ends, when it is not enough.
  final ({int layer, Duration? after})? end;

  bool get short => end != null;
}

/// What is left on the spools of the printers: what the user told, less what was printed from here since.
///
/// The whole print is counted when it starts, as nobody may be there to see it end. It is given back when it is stopped from here.
class SpoolBook extends ChangeNotifier {
  SpoolBook(this._studio);

  final Studio _studio;

  static const _notes = 'spools', _running = 'running';

  /// The same printer may be known twice, by its address and by Home Assistant: they share all this when there can be no doubt.
  List<String> _keys(SavedPrinter printer) {
    final direct = _studio.savedPrinters.where((p) => p.kind == PrinterKind.centauri2).toList();
    final relayed = _studio.savedPrinters.where((p) => p.kind == PrinterKind.homeAssistant).toList();
    final same = printer.kind != PrinterKind.klipper && direct.length == 1 && relayed.length == 1;
    return [printer.key, if (same) printer.kind == PrinterKind.centauri2 ? relayed.single.key : direct.single.key];
  }

  Json? _read(String what, SavedPrinter printer) {
    final all = _studio.prefs[what];
    if (all is! Map) return null;
    return _keys(printer).map((key) => all[key]).whereType<Map>().firstOrNull?.cast();
  }

  Future<void> _write(String what, SavedPrinter printer, Json? value) async {
    final all = {...?(_studio.prefs[what] as Map?)?.cast<String, dynamic>()};
    for (final key in _keys(printer)) {
      value == null ? all.remove(key) : all[key] = value;
    }
    await _studio.setPref(what, all);
    notifyListeners();
  }

  /// A spool is known by its place, its type and its colour: with others, it is another one.
  static String _identity(Tray? tray) => tray == null ? '' : '${tray.type} ${tray.color}'.toUpperCase();

  double? _noted(SavedPrinter printer, int place, Tray? tray) => switch (_read(_notes, printer)?['$place']) {
    {'grams': final num grams, 'what': final String what} when !(tray?.isEmpty ?? false) && what == _identity(tray) => grams.toDouble(),
    _ => null,
  };

  /// The print on its way, when it was started from here.
  PrintCourse? running(SavedPrinter printer, PrinterStatus? status) {
    final json = _read(_running, printer);
    if (json == null || status == null || !status.active || status.file?.split('/').last != json['file']) return null;
    return PrintCourse.fromJson(json);
  }

  /// What the print on its way still takes from a place. Null: there is none, or it was not started from here.
  double? toCome(SavedPrinter printer, int place, PrinterStatus? status) {
    final course = running(printer, status);
    return course == null ? null : course.total(place) - course.usedAt(place, status!.layer ?? 0);
  }

  /// What the user just told of a spool that is counted elsewhere, until that place says it too.
  final _told = <String, ({double? was, double grams})>{};

  double? _counted(SavedPrinter printer, int place, Tray tray, PrinterStatus? status) {
    final told = _told['${printer.key} $place'];
    final grams = told != null && told.was == tray.grams ? told.grams : tray.grams;
    // It takes a print off once it is over.
    return grams == null ? null : math.max(0, grams - (running(printer, status)?.usedAt(place, status!.layer ?? 0) ?? 0));
  }

  /// What is on a spool now. Null when nobody knows.
  double? left(SavedPrinter printer, int place, Tray? tray, [PrinterStatus? status]) {
    if (tray != null && tray.counted) return _counted(printer, place, tray, status);
    final noted = _noted(printer, place, tray);
    if (noted == null) return null;
    final rest = toCome(printer, place, status);
    // Once a print took more than there was, another spool was put there.
    return rest == null ? (noted > 0 ? noted : null) : math.max(0, noted + rest);
  }

  /// What the user tells about a spool: how much is on it now, or null to stop counting.
  Future<void> note(SavedPrinter printer, int place, Tray? tray, double? grams, [PrinterStatus? status]) async {
    if (tray != null && tray.counted && grams != null) return _tell(printer, place, tray, grams, status);
    await _write(_notes, printer, {
      ...?_read(_notes, printer),
      '$place': grams == null ? null : {'grams': grams - (toCome(printer, place, status) ?? 0), 'what': _identity(tray)},
    });
  }

  /// To the place that counts it.
  Future<void> _tell(SavedPrinter printer, int place, Tray tray, double grams, PrinterStatus? status) async {
    final whole = grams + (running(printer, status)?.usedAt(place, status!.layer ?? 0) ?? 0), link = printer.connect();
    try {
      await link.status(); // it then knows what it can do
      await link.ability<SpoolScale>()?.setGrams(place, whole);
    } finally {
      await link.close();
    }
    _told['${printer.key} $place'] = (was: tray.grams, grams: whole);
    notifyListeners();
  }

  /// What this print takes from each place, beside what is there.
  List<SpoolNeed> needs(SavedPrinter printer, PrintCourse course, List<Tray> trays) => [
    for (final place in course.uses.keys)
      () {
        final there = left(printer, place, trayAt(trays, place));
        return SpoolNeed(place: place, grams: course.total(place), left: there, end: there == null ? null : course.endOf(place, there));
      }(),
  ];

  /// A print starts.
  Future<void> begin(SavedPrinter printer, PrintCourse course, List<Tray> trays) async {
    final notes = {...?_read(_notes, printer)};
    for (final place in course.uses.keys) {
      if (trayAt(trays, place)?.counted ?? false) continue;
      final there = left(printer, place, trayAt(trays, place));
      notes['$place'] = there == null ? null : {'grams': there - course.total(place), 'what': _identity(trayAt(trays, place))};
    }
    await _write(_notes, printer, notes);
    await _write(_running, printer, course.toJson());
  }

  /// It was stopped from here, when the printer told this.
  Future<void> stopped(SavedPrinter printer, PrinterStatus? status) async {
    final course = running(printer, status);
    if (course == null) return;
    final notes = {...?_read(_notes, printer)};
    for (final place in course.uses.keys) {
      if (notes['$place'] case {'grams': final num grams, 'what': final String what}) {
        notes['$place'] = {'grams': math.max(0, grams + toCome(printer, place, status)!), 'what': what};
      }
    }
    await _write(_notes, printer, notes);
    await _write(_running, printer, null);
  }
}

/// "A4", or the only one.
String placeName(int place) => place == onlySpool ? 'la bobine' : 'A${place + 1}';
