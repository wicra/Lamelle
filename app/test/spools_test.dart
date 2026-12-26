import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/state/spools.dart';

void main() {
  // 200 layers in 4 steps: much below, little above.
  const course = PrintCourse(
    file: 'pied.gcode',
    layers: 200,
    uses: {
      3: [60, 90, 110, 120],
      0: [0, 0, 0, 5],
    },
    times: [600, 1000, 1300, 1500],
  );

  test('a print is known layer by layer', () {
    expect(course.total(3), 120);
    expect(
      [
        for (final layer in [0, 25, 50, 150, 200, 900]) course.usedAt(3, layer),
      ],
      [0, 30, 60, 110, 120, 120],
    );
    expect(course.usedAt(1, 100), 0);
    final again = PrintCourse.fromJson(course.toJson());
    expect(again.toJson(), course.toJson());
  });

  test('tells where a spool ends', () {
    expect(course.endOf(3, 120), isNull);
    expect(course.endOf(3, 100), (layer: 125, after: const Duration(seconds: 1150)));
    expect(course.endOf(3, 30), (layer: 25, after: const Duration(seconds: 300)));
    expect(course.endOf(3, 0), (layer: 1, after: Duration.zero));
    expect(course.endOf(0, 1)?.layer, 160);
    expect(course.endOf(1, 0), isNull, reason: 'nothing comes from there');
  });

  test('a file of the printer only tells how much it takes', () {
    final file = PrintCourse.ofFile('vase.gcode', grams: 40, layers: 100, time: const Duration(hours: 2), place: 2)!;
    expect(file.usedAt(2, 25), 10);
    expect(file.endOf(2, 30), (layer: 75, after: const Duration(minutes: 90)));
    expect(PrintCourse.ofFile('vase.gcode', layers: 100, place: 2), isNull);
    expect(PrintCourse.ofFile('vase.gcode', grams: 40), isNull, reason: 'nobody knows from where');
  });
}
