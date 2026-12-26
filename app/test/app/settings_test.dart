import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/settings.dart';
import 'package:slicer_mobile/ui/filaments_view.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('changes, finds, saves and resets settings', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.tap(find.byTooltip('Réglages d’impression'));
    await phone.shoot('30-settings');
    await phone.type('Chercher', 'remplissage');
    await phone.shoot('31-search');
    await tester.enterText(find.byType(TextField).first, '');
    await phone.wait();
    await phone.tap('Solidité');
    await phone.shoot('32-strength');
    await phone.type('Nombre de parois', '4');
    expect(studio.presets.printDirty, isTrue);
    await phone.shoot('33-modified');

    // The engine asks before it changes other settings along.
    await phone.type('Chercher', 'vase');
    await tester.tap(find.byType(Switch).hitTestable().first);
    await phone.wait(800);
    await phone.shoot('34-question');
    expect(find.byType(AlertDialog), findsOneWidget);
    await phone.tap('Oui');
    await phone.tap(find.byTooltip('Seulement ce qui est modifié'));
    await phone.shoot('35-only-modified');
    await phone.tap('Enregistrer sous…');
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Vase rapide');
    await phone.tap('Enregistrer');
    expect((studio.presets.print, studio.presets.printDirty), ('Vase rapide', false));
    await phone.tap('Vase rapide');
    await phone.shoot('36-profiles');
    expect(find.text('Couches de 0,2 mm · à vous'), findsOneWidget);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('filaments: colour, profile and temperatures', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.tap('PLA');
    await phone.shoot('37-filament');
    await phone.tap(find.byTooltip('Autre couleur'));
    await phone.shoot('38-colour');
    await phone.tap('Annuler');
    await phone.tap(Icons.expand_more);
    await phone.shoot('39-catalogue');
    await phone.tap(find.widgetWithText(ChoiceChip, 'PETG'));
    await phone.type('Marque ou matière', 'elegoo');
    await phone.tap(find.widgetWithText(ListTile, 'Elegoo PETG').hitTestable());
    expect(studio.presets.filaments.single.type, 'PETG');
    await phone.tap('Températures, débit, ventilation…');
    await phone.shoot('40-filament-settings');

    // What the machine decides until something is typed, and again once it is emptied.
    final model = SettingsModel(studio, 'filament', slot: 0);
    Future<String> retraction() async {
      await model.load();
      return model.text('filament_retraction_length');
    }

    await phone.tap('Forçage des réglages');
    expect(await retraction(), 'nil');
    expect(find.textContaining('nil'), findsNothing);
    expect(find.text('Auto').hitTestable(), findsWidgets);
    await phone.type('Longueur', '0,9');
    expect(await retraction(), '0.9');
    await phone.type('Longueur', '');
    expect(await retraction(), 'nil');
    await phone.shoot('40-filament-auto');
    model.dispose();
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('on a small phone, the tab in use stays in sight after the keyboard', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final phone = await Phone.ready(tester, folder, size: const Size(320, 480));
    openPage<void>(tester.element(find.byTooltip('Menu')), const FilamentSettingsPage(slot: 0)).ignore();
    await phone.idle();
    final tabs = find.ancestor(of: find.widgetWithText(ChoiceChip, 'Filament'), matching: find.byType(Scrollable)).first;
    final last = find.widgetWithText(ChoiceChip, 'Forçage des réglages');
    await phone.scrollTo('Forçage des réglages', within: tabs, by: 80);
    await phone.tap(last);
    final before = tester.getRect(last);
    expect(before.right, lessThanOrEqualTo(320));
    await phone.write(find.byType(TextField).last, '1');
    final after = tester.getRect(last);
    expect((after.left, after.right), (before.left, before.right));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('wide screens keep the settings beside the plate', (tester) async {
    final phone = await Phone.ready(tester, folder, size: const Size(1180, 800), prefs: {'theme': 'dark'});
    await phone.add('Cône');
    await phone.shoot('41-tablet');
    expect(find.text('Chercher'), findsOneWidget);
    await phone.tap(Icons.close);
    await phone.tap('Découper');
    await phone.shoot('42-tablet-preview');
    await phone.stop();
  }, skip: noEngine != false);
}
