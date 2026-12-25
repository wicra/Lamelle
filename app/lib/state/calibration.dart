import 'dart:math' as math;

import '../engine/engine.dart';

/// A test print. Those of a filament are in the order they are worth doing: each one relies on the result of those before.
enum Test {
  temperature('Température', 'Tour de température', '°C'),
  flow('Débit', 'Débit', ''),
  pressure('Avance de pression', 'Avance de pression', ''),
  retraction('Rétraction', 'Tour de rétraction', 'mm'),
  volumetric('Débit maximal', 'Débit maximal', 'mm³/s'),
  frequency('Fréquence des vibrations', 'Test de fréquence', 'Hz', ofPrinter: true),
  damping('Amortissement des vibrations', 'Test d’amortissement', '', ofPrinter: true),
  cornering('Vitesse dans les angles', 'Test des angles', 'mm/s', ofPrinter: true),
  vfa('Fines rides (VFA)', 'Test de vitesse', 'mm/s', ofPrinter: true);

  const Test(this.title, this.object, this.unit, {this.ofPrinter = false});
  final String title, object, unit;

  /// Tunes the printer, or how it prints, rather than a filament.
  final bool ofPrinter;
}

/// How the pressure advance is tested.
enum Way {
  tower('Tour'),
  line('Lignes'),
  pattern('Motif');

  const Way(this.title);
  final String title;
}

/// The object printed to see vibrations.
enum Tower {
  ringing('Tour en V'),
  fast('Tour rapide'),
  corners('Tour en dents');

  const Tower(this.title);
  final String title;
}

/// What a test can do on the printer in use. Same as `calibration.choices` of the engine.
class CalibrationChoices {
  const CalibrationChoices({this.shapers = const ['Default'], this.deviation = false, this.cornerStart = 1, this.cornerEnd = 15, this.cornerMost = 20});

  factory CalibrationChoices.from(Json json) {
    final corners = json['corners'] as Json;
    double number(String key) => (corners[key] as num).toDouble();
    return CalibrationChoices(
      shapers: (json['shapers'] as List).cast(),
      deviation: corners['unit'] == 'mm',
      cornerStart: number('start'),
      cornerEnd: number('end'),
      cornerMost: number('most'),
    );
  }

  /// The filters its firmware knows.
  final List<String> shapers;

  /// Corners are given as a distance (recent Marlin) instead of a speed.
  final bool deviation;

  /// Usual numbers for corners, and those above which layers may shift.
  final double cornerStart, cornerEnd, cornerMost;
}

/// One test with its numbers, and how to read the printed object. Same rules as the engine (calibration.cpp).
class Calibration {
  const Calibration(
    this.test, {
    this.slot = 0,
    this.start = 0,
    this.end = 0,
    this.step = 0,
    this.fine = false,
    this.flow = 1,
    this.modifiers = const [],
    this.way = Way.tower,
    this.tower = Tower.ringing,
    this.shaper = '',
    this.startY,
    this.endY,
    this.x = 0,
    this.y = 0,
    this.deviation = false,
  });

  static Calibration? from(Json? json) {
    final test = Test.values.asNameMap()[json?['kind']];
    if (json == null || test == null) return null;
    double? read(String key) => (json[key] as num?)?.toDouble();
    double number(String key, [double other = 0]) => read(key) ?? other;
    final start = number('start'), end = number('end');
    final same = read('startY') == start && read('endY') == end;
    return Calibration(
      test,
      slot: json['slot'] as int? ?? 0,
      start: start,
      end: end,
      step: number('step'),
      fine: json['fine'] == true,
      flow: number('flow', 1),
      modifiers: [for (final m in json['modifiers'] as List? ?? const []) (m as num).toDouble()],
      way: Way.values.asNameMap()[json['way']] ?? Way.tower,
      tower: Tower.values.asNameMap()[json['model']] ?? Tower.ringing,
      shaper: json['shaper'] as String? ?? '',
      startY: same ? null : read('startY'),
      endY: same ? null : read('endY'),
      x: number('x'),
      y: number('y'),
      deviation: json['deviation'] == true,
    );
  }

  /// Usual numbers, those of the desktop.
  factory Calibration.usual(Test test, {int slot = 0, String material = 'PLA', Way way = Way.tower, CalibrationChoices choices = const CalibrationChoices()}) =>
      switch (test) {
        Test.temperature => () {
          final (start, end) = switch (material.toUpperCase()) {
            final m when m.startsWith('ABS') || m.startsWith('ASA') => (270.0, 230.0),
            final m when m.startsWith('PETG') => (250.0, 230.0),
            final m when m.startsWith('PCTG') => (280.0, 240.0),
            final m when m.startsWith('TPU') => (240.0, 210.0),
            final m when m.startsWith('PA') || m.startsWith('PET') => (320.0, 280.0),
            _ => (230.0, 190.0),
          };
          return Calibration(test, slot: slot, start: start, end: end, step: 5);
        }(),
        Test.flow => Calibration(test, slot: slot),
        Test.pressure when way == Way.pattern => Calibration(test, slot: slot, end: .08, step: .005, way: way),
        Test.pressure => Calibration(test, slot: slot, end: .1, step: .002, way: way),
        Test.retraction => Calibration(test, slot: slot, end: 2, step: .1),
        Test.volumetric => Calibration(test, slot: slot, start: 5, end: 20, step: .5),
        Test.frequency => Calibration(test, slot: slot, start: 15, end: 110, shaper: _shaper(choices)),
        Test.damping => Calibration(test, slot: slot, end: .4, x: 30, y: 30, shaper: _shaper(choices)),
        Test.cornering => Calibration(test, slot: slot, start: choices.cornerStart, end: choices.cornerEnd, deviation: choices.deviation),
        Test.vfa => Calibration(test, slot: slot, start: 40, end: 200, step: 10),
      };

  /// The one most printers use, when this one knows it.
  static String _shaper(CalibrationChoices choices) => choices.shapers.contains('MZV') ? 'MZV' : choices.shapers.first;

  final Test test;
  final int slot;
  final double start, end, step;

  /// Flow: smaller differences between the tiles.
  final bool fine;

  /// Flow: the one of the filament when the tiles were made, and what each tile changes.
  final double flow;
  final List<double> modifiers;

  final Way way;
  final Tower tower;

  /// Vibrations: the filter of the firmware.
  final String shaper;

  /// Frequency: another range for Y, or null.
  final double? startY, endY;

  /// Damping: the frequencies found before.
  final double x, y;

  /// Corners: a distance instead of a speed.
  final bool deviation;

  Calibration copyWith({double? start, double? end, double? step, bool? fine, Tower? tower, String? shaper, double? x, double? y}) =>
      _with(start: start, end: end, step: step, fine: fine, tower: tower, shaper: shaper, x: x, y: y, startY: startY, endY: endY);

  /// Frequency: a range of its own for Y, or the one of X with null.
  Calibration rangeY(double? start, double? end) => _with(startY: start, endY: end);

  Calibration _with({
    double? start,
    double? end,
    double? step,
    bool? fine,
    Tower? tower,
    String? shaper,
    double? x,
    double? y,
    required double? startY,
    required double? endY,
  }) => Calibration(
    test,
    slot: slot,
    start: start ?? this.start,
    end: end ?? this.end,
    step: step ?? this.step,
    fine: fine ?? this.fine,
    flow: flow,
    modifiers: modifiers,
    way: way,
    tower: tower ?? this.tower,
    shaper: shaper ?? this.shaper,
    startY: startY,
    endY: endY,
    x: x ?? this.x,
    y: y ?? this.y,
    deviation: deviation,
  );

  Json get request => {
    'kind': test.name,
    'slot': slot,
    'name': test.object,
    if (test == Test.flow) 'fine': fine else ...{'start': start, 'end': end},
    if (step > 0) 'step': step,
    if (test == Test.pressure) 'way': way.name,
    if (_whole) 'model': tower.name,
    if (test == Test.frequency || test == Test.damping) 'shaper': shaper,
    if (test == Test.frequency) ...{'startY': startY ?? start, 'endY': endY ?? end},
    if (test == Test.damping) ...{'x': x, 'y': y},
  };

  /// A tower printed as it is, whatever the numbers.
  bool get _whole => test == Test.frequency || test == Test.damping || test == Test.cornering;

  /// Lines on the plate, with the value written next to them.
  bool get drawn => test == Test.pressure && way != Way.tower;

  String get unit => test == Test.cornering && deviation ? 'mm' : test.unit;

  /// The towers to choose from.
  List<Tower> get towers => switch (test) {
    Test.cornering => Tower.values,
    Test.frequency || Test.damping => const [Tower.ringing, Tower.fast],
    _ => const [],
  };

  /// Height of the object, in mm.
  double get height => switch (test) {
    Test.temperature => ((start - end) / 5 + 1) * 10,
    Test.flow => 2,
    Test.pressure => drawn ? 1 : ((end - start) / step - 1e-4).ceilToDouble() + 1,
    Test.retraction => 1.4 + (end - start) / step,
    Test.volumetric => (end - start + 1) / step,
    Test.vfa => 5 * ((end - start) / step + 1),
    Test.frequency || Test.damping || Test.cornering => tower == Tower.corners ? 100 : 60,
  };

  /// Why the object cannot be made, or null.
  String? get problem {
    const reversed = 'La dernière valeur doit être plus grande que la première.';
    switch (test) {
      case Test.flow:
        return null;
      case Test.temperature:
        if (start > 350 || end < 170) return 'Restez entre 170 et 350 °C.';
        return start < end + 5 ? 'La tour commence par la température la plus haute.' : null;
      case Test.frequency:
        final (from, to) = (startY ?? start, endY ?? end);
        if (start <= 0 || from <= 0 || end > 500 || to > 500) return 'Restez entre 1 et 500 Hz.';
        return end <= start || to <= from ? reversed : null;
      case Test.damping:
        if (x <= 0 || y <= 0 || x > 500 || y > 500) return 'Donnez les fréquences trouvées avec le test précédent, entre 1 et 500 Hz.';
        if (start < 0 || end > 1) return 'L’amortissement va de 0 à 1.';
        return end <= start ? reversed : null;
      case Test.cornering:
        final most = deviation ? .3 : 100.0;
        if (start < 0 || end > most) return 'Restez entre 0 et ${most == .3 ? '0,3' : '100'} $unit.';
        return end <= start ? reversed : null;
      case Test.pressure || Test.retraction || Test.volumetric || Test.vfa:
        break;
    }
    if (start < 0 || (test == Test.volumetric && start <= 0)) return 'La première valeur est trop basse.';
    if (test == Test.vfa && start <= 10) return 'Commencez au-dessus de 10 mm/s.';
    if (step <= 0 || (test == Test.pressure && step < .001)) return 'Le pas est trop petit.';
    if (end < start + step) return reversed;
    if (drawn) return null; // what fits on the plate is known by the engine
    final most = switch (test) {
      Test.pressure => 60.0,
      Test.retraction => 80.4,
      _ => 250.0,
    };
    return height > most ? 'L’objet serait trop haut (${height.round()} mm pour ${most.floor()} mm) : augmentez le pas.' : null;
  }

  /// The values to choose from, for the tests read by looking at numbers on the object.
  List<double> get choices => switch (test) {
    Test.temperature => [for (var t = start; t >= end; t -= 5) t],
    Test.flow => modifiers,
    _ => const [],
  };

  /// What to measure on the object, when there is nothing to choose from.
  List<String> get measures => switch (test) {
    Test.temperature || Test.flow => const [],
    Test.pressure when drawn => const ['Valeur lue'],
    Test.frequency || Test.damping => const ['Hauteur en X', 'Hauteur en Y'],
    Test.vfa => const ['Rides à partir de', 'Jusqu’à'],
    _ => const ['Hauteur mesurée'],
  };

  /// What [measures] can be.
  (double, double) get limits => drawn ? (start, end) : (0, height);

  /// The settings that these measures stand for.
  List<double> read(List<double> measured) => switch (test) {
    Test.vfa => () {
      // The speeds just before and after the floors with ripples.
      final floors = [for (final z in measured) (z.clamp(0.0, height - .1) / 5).floor()]..sort();
      return [math.max(start, start + (floors.first - 1) * step), math.min(end, start + (floors.last + 1) * step)];
    }(),
    _ when drawn => [start + ((measured.single.clamp(start, end) - start) / step).round() * step],
    Test.frequency => [_along(measured[0], start, end), _along(measured[1], startY ?? start, endY ?? end)],
    Test.damping => [for (final z in measured) _along(z, start, end)],
    _ => [at(measured.single)],
  };

  /// Little by little from the bottom to the top.
  double _along(double z, double from, double to) => from + (to - from) * z.clamp(0.0, height) / height;

  /// The setting that a height measured on the object stands for.
  double at(double z) {
    final h = z.clamp(0.0, height);
    return switch (test) {
      Test.pressure => start + h.floor() * step,
      Test.retraction => start + math.max(0.0, h - .4).floor() * step,
      // What still worked, with a margin.
      Test.volumetric => (start + h * step) * .95,
      Test.vfa => start + (h / 5).floor() * step,
      Test.frequency || Test.damping || Test.cornering => _along(z, start, end),
      Test.temperature || Test.flow => 0,
    };
  }

  /// Settings of the filament, of the print or of the printer for the chosen or measured [values].
  Map<String, Json> settings(List<double> values) {
    final value = values.first;
    return switch (test) {
      Test.temperature => {
        'filament': {'nozzle_temperature': value.round(), 'nozzle_temperature_initial_layer': value.round()},
      },
      Test.flow => {
        'filament': {'filament_flow_ratio': _round(flow + value, 4)},
      },
      Test.pressure => {
        'filament': {'enable_pressure_advance': true, 'pressure_advance': _round(value, 4)},
      },
      Test.retraction => {
        'filament': {'filament_retraction_length': _round(value, 2)},
      },
      Test.volumetric => {
        'filament': {'filament_max_volumetric_speed': _round(value, 1)},
      },
      Test.frequency => {
        'printer': {
          'input_shaping_emit': true,
          'input_shaping_type': shaper,
          'input_shaping_freq_x': _round(value, 1),
          'input_shaping_freq_y': _round(values.last, 1),
        },
      },
      Test.damping => {
        'printer': {
          'input_shaping_emit': true,
          'input_shaping_type': shaper,
          'input_shaping_freq_x': _round(x, 1),
          'input_shaping_freq_y': _round(y, 1),
          'input_shaping_damp_x': _round(value, 3),
          'input_shaping_damp_y': _round(values.last, 3),
        },
      },
      Test.cornering when deviation => {
        'printer': {'machine_max_junction_deviation': _round(value, 3)},
        'print': {'default_junction_deviation': _round(value, 3)},
      },
      Test.cornering => {
        'printer': {'machine_max_jerk_x': _round(value, 1), 'machine_max_jerk_y': _round(value, 1)},
        'print': {
          for (final key in ['default_jerk', 'outer_wall_jerk', 'inner_wall_jerk', 'top_surface_jerk']) key: _round(value, 1),
        },
      },
      Test.vfa => {
        'printer': {'resonance_avoidance': true, 'min_resonance_avoidance_speed': _round(value, 1), 'max_resonance_avoidance_speed': _round(values.last, 1)},
      },
    };
  }

  static double _round(double v, int digits) => double.parse(v.toStringAsFixed(digits));
}
