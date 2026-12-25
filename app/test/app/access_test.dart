import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support.dart';

/// Can everyone read it, touch it, and hear what it says?
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  Future<void> visit(WidgetTester tester, String theme, {double text = 1}) async {
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final spoken = tester.ensureSemantics();
    final phone = await Phone.ready(tester, folder, prefs: {'theme': theme});
    final studio = phone.studio;
    final faults = <String>[];
    // With [fields], colours are left to the test of the theme: that of Flutter misreads the few pixels of a unit. So it does on glass,
    // whose many shades it takes for the text.
    Future<void> check(String screen, {bool fields = false}) async {
      await phone.wait(400);
      await phone.shoot('90-$theme-${text > 1 ? 'large-' : ''}$screen');
      for (final guideline in [androidTapTargetGuideline, labeledTapTargetGuideline, if (!fields && theme != 'glass') textContrastGuideline]) {
        final verdict = await guideline.evaluate(tester);
        if (!verdict.passed) faults.add('== $screen\n${verdict.reason}');
      }
    }

    await check('empty');
    await phone.tap('Formes');
    await check('shapes');
    await phone.tap('Cylindre');
    await check('selected', fields: true);
    await phone.tap('Échelle');
    await check('scale', fields: true);
    await phone.scrollTo('Peindre', within: find.byType(Scrollable).last, by: 60);
    await phone.tap('Peindre');
    await check('paint-choice');
    await phone.back();
    await phone.scrollTo('Plus', within: find.byType(Scrollable).last, by: 60);
    await phone.tap('Plus');
    await check('more');
    await phone.back();
    await studio.select({});
    await check('plate');
    await phone.tap(find.byTooltip('Objets'));
    await check('objects');
    await phone.back();
    await phone.tap(Icons.more_vert);
    await check('menu');
    await phone.back();
    await phone.tap('Centauri 2');
    await check('printer');
    await phone.back();
    await phone.tap('PLA');
    await check('filament');
    await phone.back();
    await phone.tap('Réglages');
    await check('quick');
    await phone.tap('Qualité');
    await check('settings', fields: true);
    await phone.back();
    await phone.tap('Découper');
    await check('preview', fields: true);
    await phone.tap(find.byTooltip('Pause ou changement à cette couche'));
    await check('layer', fields: true);
    await phone.back();
    await phone.tap(find.byTooltip('Couleurs'));
    await check('legend');
    await phone.back();
    await phone.tap('durée');
    await check('result');
    await phone.back();
    expect(faults.join('\n'), isEmpty);
    spoken.dispose();
    await phone.stop();
  }

  testWidgets('light', (tester) => visit(tester, 'light'), skip: noEngine != false);
  testWidgets('dark', (tester) => visit(tester, 'dark'), skip: noEngine != false);
  testWidgets('glass', (tester) => visit(tester, 'glass'), skip: noEngine != false);
  testWidgets('light, with the largest text', (tester) => visit(tester, 'light', text: 1.6), skip: noEngine != false);
}
