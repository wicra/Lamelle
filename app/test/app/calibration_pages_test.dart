import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/engine/engine.dart';
import 'package:slicer_mobile/state/calibration.dart';
import 'package:slicer_mobile/ui/calibration_view.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import '../visit.dart';

/// Every test print, on every kind of screen.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  onEveryScreen('calibration', () => folder, (phone, visit) async {
    final studio = phone.studio;
    await phone.tap(find.byTooltip('Menu'));
    await phone.scrollTo('Calibrer', within: find.byType(Scrollable).hitTestable().last);
    await phone.tap('Calibrer');
    await visit.pages('list');
    await phone.back();
    await phone.idle();
    for (final test in Test.values) {
      await studio.setPref('calibrations', <String, Json>{}); // each starts from the plate
      await studio.startCalibration(Calibration.usual(test));
      await phone.idle();
      if (test == Test.temperature) await visit.check('banner');
      final context = phone.tester.element(find.byType(CalibrationBanner));
      openPage<void>(context, CalibrationTestPage(test: test));
      await phone.wait(600);
      await visit.pages(test.name);
      await phone.back();
      await studio.newProject();
      await phone.idle();
    }
  });
}
