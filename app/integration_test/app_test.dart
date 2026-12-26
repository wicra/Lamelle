import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/main.dart' as app;
import 'package:slicer_mobile/platform.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/plate_view.dart';

/// On a real or emulated phone: what the tests of `test/` cannot see, which is the Android side.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('slices on the phone', (tester) async {
    late Studio studio;
    await tester.pumpWidget(app.SlicerApp(start: () async => studio = await app.startStudio(PhoneDevice())));
    Future<void> until(bool Function() ready, String what) async {
      final end = DateTime.now().add(const Duration(minutes: 3));
      while (!ready()) {
        if (DateTime.now().isAfter(end)) fail('Waited too long for: $what');
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 600));
    }

    Future<void> tap(String text) async {
      await tester.tap(find.text(text).hitTestable().first);
      await tester.pump(const Duration(milliseconds: 600));
      await until(() => !studio.busy && !studio.slicing, 'the action "$text"');
    }

    await until(() => find.text('Quelle est votre imprimante ?').evaluate().isNotEmpty, 'the first screen');
    await tap('Centauri 2');
    await tap('0,4 mm');
    await until(() => find.byType(Texture).evaluate().isNotEmpty, 'the texture of the plate');
    await tap('Plus tard');
    await tap('Formes');
    await tap('Cylindre');

    // Two fingers, then one.
    final plate = tester.getCenter(find.byType(PlateView));
    final left = await tester.startGesture(plate - const Offset(40, 0)), right = await tester.startGesture(plate + const Offset(40, 0));
    for (var i = 0; i < 10; i++) {
      await left.moveBy(const Offset(-4, 0));
      await right.moveBy(const Offset(4, 0));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await left.up();
    await right.up();
    await tester.dragFrom(plate + const Offset(120, -160), const Offset(-90, 30));
    await tester.pump(const Duration(seconds: 1));

    await studio.select({});
    await tester.pump(const Duration(seconds: 1));
    final drawn = await studio.engine.call('view.speed') as Map;
    debugPrint('Drawn by ${drawn['gpu']}');
    expect(drawn['pictures'], isPositive);
    final watch = Stopwatch()..start();
    await tap('Découper');
    debugPrint('Sliced in ${watch.elapsedMilliseconds} ms');
    expect(studio.result, isNotNull);
    expect(studio.result!.layers, 100);
    final gcode = await File(studio.result!.path).readAsString();
    expect(gcode, allOf(contains('Centauri 2'), contains('; filament used [g]')));
    await tester.pump(const Duration(seconds: 4));

    // As if the user left, then a new start.
    await studio.remember();
    expect(File('${studio.folders.data}/current.3mf').existsSync(), isTrue);
  });
}
