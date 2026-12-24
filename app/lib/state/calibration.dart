import 'dart:math' as math;

import '../engine/engine.dart';

/// A test print, in the order they are worth doing: each one relies on the result of those before.
enum Test {
  temperature('Température', 'Tour de température', '°C'),
  flow('Débit', 'Débit', ''),
  pressure('Avance de pression', 'Avance de pression', ''),
  retraction('Rétraction', 'Tour de rétraction', 'mm'),
  volumetric('Débit maximal', 'Débit maximal', 'mm³/s');

  const Test(this.title, this.object, this.unit);
  final String title, object, unit;
}

/// One test with its numbers, and how to read the printed object. Same rules as the engine (calibration.cpp).
class Calibration {
  const Calibration(this.test, {this.slot = 0, this.start = 0, this.end = 0, this.step = 0, this.fine = false, this.flow = 1, this.modifiers = const []});

  static Calibration? from(Json? json) {
    final test = Test.values.asNameMap()[json?['kind']];
    if (json == null || test == null) return null;
    double number(String key, [double other = 0]) => (json[key] as num?)?.toDouble() ?? other;
    return Calibration(
      test,
      slot: json['slot'] as int? ?? 0,
      start: number('start'),
      end: number('end'),
      step: number('step'),
      fine: json['fine'] == true,
      flow: number('flow', 1),
      modifiers: [for (final m in json['modifiers'] as List? ?? const []) (m as num).toDouble()],
    );
  }

  /// Usual numbers, those of the desktop.
  factory Calibration.usual(Test test, {int slot = 0, String material = 'PLA'}) => switch (test) {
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
    Test.pressure => Calibration(test, slot: slot, end: .1, step: .002),
    Test.retraction => Calibration(test, slot: slot, end: 2, step: .1),
    Test.volumetric => Calibration(test, slot: slot, start: 5, end: 20, step: .5),
  };

  final Test test;
  final int slot;
  final double start, end, step;

  /// Flow: smaller differences between the tiles.
  final bool fine;

  /// Flow: the one of the filament when the tiles were made, and what each tile changes.
  final double flow;
  final List<double> modifiers;

  Calibration copyWith({double? start, double? end, double? step, bool? fine}) => Calibration(
    test,
    slot: slot,
    start: start ?? this.start,
    end: end ?? this.end,
    step: step ?? this.step,
    fine: fine ?? this.fine,
    flow: flow,
    modifiers: modifiers,
  );

  Json get request => {
    'kind': test.name,
    'slot': slot,
    'name': test.object,
    if (test == Test.flow) 'fine': fine else ...{'start': start, 'end': end, 'step': step},
  };

  /// Height of the object, in mm.
  double get height => switch (test) {
    Test.temperature => ((start - end) / 5 + 1) * 10,
    Test.flow => 2,
    Test.pressure => ((end - start) / step - 1e-4).ceilToDouble() + 1,
    Test.retraction => 1.4 + (end - start) / step,
    Test.volumetric => (end - start + 1) / step,
  };

  /// Why the object cannot be made, or null.
  String? get problem {
    if (test == Test.flow) return null;
    if (test == Test.temperature) {
      if (start > 350 || end < 170) return 'Restez entre 170 et 350 °C.';
      return start < end + 5 ? 'La tour commence par la température la plus haute.' : null;
    }
    if (start < 0 || (test == Test.volumetric && start <= 0)) return 'La première valeur est trop basse.';
    if (step <= 0 || (test == Test.pressure && step < .001)) return 'Le pas est trop petit.';
    if (end < start + step) return 'La dernière valeur doit être plus grande que la première.';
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

  /// The setting that a height measured on the object stands for.
  double at(double z) {
    final h = z.clamp(0.0, height);
    return switch (test) {
      Test.pressure => start + h.floor() * step,
      Test.retraction => start + math.max(0.0, h - .4).floor() * step,
      // What still worked, with a margin.
      Test.volumetric => (start + h * step) * .95,
      Test.temperature || Test.flow => 0,
    };
  }

  /// Settings of the filament for the chosen or measured [value].
  Json settings(double value) => switch (test) {
    Test.temperature => {'nozzle_temperature': value.round(), 'nozzle_temperature_initial_layer': value.round()},
    Test.flow => {'filament_flow_ratio': _round(flow + value, 4)},
    Test.pressure => {'enable_pressure_advance': true, 'pressure_advance': _round(value, 4)},
    Test.retraction => {'filament_retraction_length': _round(value, 2)},
    Test.volumetric => {'filament_max_volumetric_speed': _round(value, 1)},
  };

  static double _round(double v, int digits) => double.parse(v.toStringAsFixed(digits));
}
