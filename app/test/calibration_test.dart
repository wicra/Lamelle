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
    expect(pressure.settings(pressure.at(14.7)), {'enable_pressure_advance': true, 'pressure_advance': .028});
    final retraction = Calibration.usual(Test.retraction);
    expect(retraction.settings(retraction.at(8.5)), {'filament_retraction_length': .8});
    expect(retraction.at(0), 0);
    expect(retraction.at(500), closeTo(2.1, 1e-9));
    final volumetric = Calibration.usual(Test.volumetric);
    expect(volumetric.settings(volumetric.at(20)), {'filament_max_volumetric_speed': 14.3});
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
    expect(made.settings(.015), {'filament_flow_ratio': .995});
  });

  test('numbers that cannot be printed are explained', () {
    expect(Calibration.usual(Test.temperature).copyWith(end: 230).problem, isNotNull);
    expect(Calibration.usual(Test.pressure).copyWith(end: 1).problem, contains('trop haut'));
    expect(Calibration.usual(Test.pressure).copyWith(step: 0).problem, isNotNull);
    expect(Calibration.usual(Test.retraction).copyWith(start: 3).problem, isNotNull);
    expect(Calibration.usual(Test.volumetric).copyWith(start: 0).problem, isNotNull);
    expect(Calibration.from(null), isNull);
    expect(Calibration.from({'kind': 'unknown'}), isNull);
  });
}
