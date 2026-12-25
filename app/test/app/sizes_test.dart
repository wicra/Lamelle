import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/studio.dart';

import '../support.dart';

/// Anything that does not fit is an error of Flutter, hence of the test.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  Future<void> visit(WidgetTester tester, String name, Size size, double text) async {
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final phone = await Phone.ready(tester, folder, size: size);
    final studio = phone.studio;
    // The line of the filaments slides when it is too long.
    final add = find.byTooltip('Ajouter un filament');
    if (add.hitTestable().evaluate().isEmpty) await tester.drag(find.textContaining('mm · '), const Offset(-250, 0));
    await phone.wait(400);
    await phone.tap(add);
    await phone.shoot('70-$name-empty');
    await phone.tap('Formes');
    await phone.shoot('70-$name-add');
    await phone.scrollTo('Cube');
    await phone.tap('Cube');
    for (final tool in ['Déplacer', 'Tourner', 'Échelle', 'À plat', 'Copier', 'Couper']) {
      await phone.scrollTo(tool, by: 60);
      await phone.tap(tool);
    }
    await phone.shoot('71-$name-cut');
    await phone.scrollTo('Tenons', by: 60);
    await phone.tap('Tenons');
    await phone.idle();
    await phone.shoot('71-$name-cut-pins');
    await phone.scrollTo(find.byTooltip('Fermer'), by: -60);
    await phone.tap(find.byTooltip('Fermer'));
    await phone.scrollTo('Peindre', by: -60);
    await phone.tap('Peindre');
    await phone.tap('Couleurs');
    await phone.shoot('72-$name-paint');
    await phone.tap('Terminé');
    await studio.select({});
    await phone.wait();
    expect(studio.tool, Tool.none);
    await phone.shoot('73-$name-plate');
    if (size.width < 1000) {
      await phone.tap('Réglages');
      await phone.shoot('74-$name-settings');
      await phone.back();
    } else {
      expect(find.text('Essentiel'), findsOneWidget); // always beside the plate
    }
    await phone.tap('Découper');
    await phone.shoot('75-$name-preview');
    await phone.tap(find.byTooltip('Couleurs'));
    await phone.back();
    await phone.tap('durée');
    await phone.back();
    await phone.tap('Imprimer');
    await phone.back();
    await phone.back();
    expect(find.text('Aperçu'), findsOneWidget); // nothing changed
    await phone.stop();
  }

  testWidgets('small phone with large text', (tester) => visit(tester, 'small', const Size(320, 600), 1.3), skip: noEngine != false);
  testWidgets('tablet', (tester) => visit(tester, 'tablet', const Size(1280, 800), 1), skip: noEngine != false);
  testWidgets('phone on its side', (tester) => visit(tester, 'wide', const Size(800, 360), 1), skip: noEngine != false);
}
