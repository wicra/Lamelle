import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/state/calibration.dart';

void main() {
  test('usual numbers can be printed', () {
    for (final test in Test.values) {
      for (final material in ['PLA', 'PETG', 'ABS', 'PA-CF', 'TPU', '']) {
        expect(Calibration.usual(test, material: material).problem, isNull, reason: '$test $material');
      }
    }
    expect(Calibration.usual(Test.temperature, material: 'PETG').choices, [250, 245, 240, 235, 230]);
  });

  test('the height gives the value', () {
    final pressure = Calibration.usual(Test.pressure);
    expect(pressure.height, 51);
    expect(pressure.settings(pressure.read([14.7]))['filament'], {'enable_pressure_advance': true, 'pressure_advance': .028});
    final retraction = Calibration.usual(Test.retraction);
    expect(retraction.settings(retraction.read([8.5]))['filament'], {'filament_retraction_length': .8});
    expect(retraction.at(0), 0);
    expect(retraction.at(500), closeTo(2.1, 1e-9));
    final volumetric = Calibration.usual(Test.volumetric);
    expect(volumetric.settings(volumetric.read([20]))['filament'], {'filament_max_volumetric_speed': 14.3});
  });

  test('tiles change the flow of the filament', () {
    final made = Calibration.from({
      'kind': 'flow',
      'slot': 1,
      'fine': true,
      'flow': .98,
      'modifiers': [-.01, 0, .015],
    })!;
    expect((made.slot, made.fine), (1, true));
    expect(made.choices, [-.01, 0, .015]);
    expect(made.settings([.015])['filament'], {'filament_flow_ratio': .995});
  });

  test('lines are read from the value written next to them', () {
    final lines = Calibration.usual(Test.pressure, way: Way.line);
    expect(lines.measures, ['Valeur lue']);
    expect(lines.settings(lines.read([.0365]))['filament'], {'enable_pressure_advance': true, 'pressure_advance': .036});
    final pattern = Calibration.usual(Test.pressure, way: Way.pattern);
    expect(pattern.read([.9]), [closeTo(.08, 1e-9)]);
    expect(Calibration.from({'kind': 'pressure', 'end': .08, 'step': .005, 'way': 'pattern'})!.way, Way.pattern);
    expect(Calibration.from({'kind': 'pressure', 'end': .1, 'step': .002})!.way, Way.tower); // made by a former version
  });

  test('vibrations are read on both faces', () {
    final test = Calibration.usual(Test.frequency, choices: const CalibrationChoices(shapers: ['Default', 'ZV', 'MZV'])).copyWith(start: 20, end: 80);
    expect(test.shaper, 'MZV');
    expect(test.settings(test.read([30, 45]))['printer'], {
      'input_shaping_emit': true,
      'input_shaping_type': 'MZV',
      'input_shaping_freq_x': 50,
      'input_shaping_freq_y': 65,
    });
    expect(test.rangeY(40, 100).read([30, 45]), [50, 85]);
    expect(test.rangeY(40, 100).copyWith(tower: Tower.fast).endY, 100);
    expect(test.rangeY(40, 100).rangeY(null, null).request['endY'], 80);
    final damping = Calibration.usual(Test.damping).copyWith(x: 50, y: 65);
    expect(damping.shaper, 'Default');
    final printer = damping.settings(damping.read([15, 30]))['printer']!;
    expect([printer['input_shaping_freq_y'], printer['input_shaping_damp_x'], printer['input_shaping_damp_y']], [65, .1, .2]);
  });

  test('speeds with ripples are avoided', () {
    final test = Calibration.usual(Test.vfa);
    expect(test.height, 85);
    // From 80 to 109 mm/s: floors 4 to 6.
    expect(test.read([21, 34]), [70, 110]);
    expect(test.read([34, 21]), [70, 110]);
    expect(test.read([0, 85]), [40, 200]);
    expect(test.settings([70, 110])['printer'], {'resonance_avoidance': true, 'min_resonance_avoidance_speed': 70, 'max_resonance_avoidance_speed': 110});
  });

  test('corners are given to the print, within the limits of the printer', () {
    final test = Calibration.usual(Test.cornering);
    final made = test.settings(test.read([30]));
    expect(made['print']!['outer_wall_jerk'], 8);
    expect(made['printer'], {'machine_max_jerk_x': 8, 'machine_max_jerk_y': 8});
    const marlin = CalibrationChoices(deviation: true, cornerStart: 0, cornerEnd: .25, cornerMost: .25);
    final deviation = Calibration.usual(Test.cornering, choices: marlin);
    expect(deviation.unit, 'mm');
    expect(deviation.settings(deviation.read([30]))['print'], {'default_junction_deviation': .125});
    expect(deviation.copyWith(end: 1).problem, contains('0,3 mm'));
  });

  test('numbers that cannot be printed are explained', () {
    expect(Calibration.usual(Test.temperature).copyWith(end: 230).problem, isNotNull);
    expect(Calibration.usual(Test.pressure).copyWith(end: 1).problem, contains('trop haut'));
    expect(Calibration.usual(Test.pressure).copyWith(step: 0).problem, isNotNull);
    expect(Calibration.usual(Test.retraction).copyWith(start: 3).problem, isNotNull);
    expect(Calibration.usual(Test.volumetric).copyWith(start: 0).problem, isNotNull);
    expect(Calibration.usual(Test.frequency).copyWith(end: 600).problem, isNotNull);
    expect(Calibration.usual(Test.frequency).rangeY(50, 40).problem, isNotNull);
    expect(Calibration.usual(Test.damping).copyWith(x: 0).problem, isNotNull);
    expect(Calibration.usual(Test.damping).copyWith(end: 2).problem, isNotNull);
    expect(Calibration.usual(Test.cornering).copyWith(end: 200).problem, isNotNull);
    expect(Calibration.usual(Test.vfa).copyWith(start: 5).problem, isNotNull);
    expect(Calibration.usual(Test.vfa).copyWith(step: 1).problem, contains('trop haut'));
    expect(Calibration.from(null), isNull);
    expect(Calibration.from({'kind': 'unknown'}), isNull);
  });
}
