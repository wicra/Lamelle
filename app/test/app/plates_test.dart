import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/plates_sheet.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  Finder inSheet(Finder finder) => find.descendant(of: find.byType(PlatesSheet), matching: finder);

  testWidgets('a project on several plates, sliced in one go', (tester) async {
    var phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    List<int> counts() => [for (final p in studio.scene.plates) p.objects];
    await phone.add('Cube');
    expect(find.byType(PlateSwitch), findsNothing);

    // A second plate for what comes next.
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    await phone.tap('Ajouter');
    await phone.scrollTo('Un autre plateau');
    await phone.shoot('60-add-plate');
    await phone.tap('Un autre plateau');
    expect(studio.scene.plate, 1);
    expect(counts(), [1, 0]);
    expect(find.text(' 2/2'), findsOneWidget);
    await phone.add('Cylindre');
    await phone.shoot('61-second-plate');

    // The object goes to a third one, and the notice leads there.
    await phone.scrollTo('Plus', by: 60);
    await phone.tap('Plus');
    await phone.tap('Déplacer vers un autre plateau');
    await phone.shoot('62-destination');
    await phone.tap('Un nouveau plateau');
    expect(studio.scene.plate, 1);
    expect(counts(), [1, 0, 1]);
    expect(find.text('Objet déplacé : Plateau 3.'), findsOneWidget);
    await phone.shoot('63-moved');
    await phone.tap('Voir');
    expect(studio.scene.plate, 2);
    expect(studio.scene.objects.single.name, 'Cylindre');
    await phone.tap(find.byTooltip('Plateau précédent'));
    expect(studio.scene.plate, 1);

    // All of them.
    await phone.tap(find.byTooltip('Tous les plateaux'));
    await phone.until(() => tester.widgetList(inSheet(find.byType(Image))).length == 2);
    await phone.shoot('64-plates');
    await phone.tap(find.byTooltip('Actions sur Plateau 2'));
    await phone.shoot('65-plate-menu');
    await phone.tap('Supprimer');
    expect(counts(), [1, 1]);
    expect(find.text('Annuler'), findsNothing); // it was empty
    await phone.tap(find.byTooltip('Actions sur Plateau 2'));
    await phone.tap('Renommer');
    await tester.enterText(find.byType(TextField), 'Socle & pied');
    await phone.tap('Enregistrer');
    expect(inSheet(find.text('Socle & pied')), findsOneWidget);
    await phone.tap(find.byTooltip('Actions sur Socle & pied'));
    await phone.tap('Placer avant');
    expect([for (final p in studio.scene.plates) p.name], ['Socle & pied', '']);
    await phone.tap(find.byTooltip('Actions sur Socle & pied'));
    await phone.tap('Supprimer');
    expect(counts(), [1]);
    await phone.shoot('66-plate-deleted');
    await phone.tap('Annuler');
    expect(counts(), [1, 1]);
    await phone.tap(find.byTooltip('Actions sur Socle & pied'));
    await phone.tap('Dupliquer');
    expect(counts(), [1, 1, 1]);

    // Everything is sliced, and this plate comes back.
    final here = studio.scene.plate;
    await tester.tap(find.text('Tout découper'));
    await phone.until(() => studio.slicing && studio.series?.at == 2, seconds: 60);
    await phone.shoot('67-slicing-all');
    await phone.idle();
    expect(studio.scene.plate, here);
    expect([for (final p in studio.scene.plates) p.sliced!.fresh], [true, true, true]);
    expect(find.text('Tout découper'), findsNothing);
    await phone.wait(500);
    await phone.shoot('68-all-sliced');
    await phone.back();
    expect(studio.stage, Stage.prepare);

    // The layers of each, without slicing again.
    await phone.tap('Aperçu');
    final layers = studio.preview!.layers.length, name = studio.result!.name;
    expect(find.text('Imprimer'), findsOneWidget);
    await phone.shoot('69-preview-plate');
    await phone.tap(find.byTooltip('Plateau suivant'));
    expect(studio.stage, Stage.preview);
    expect(studio.preview!.layers.length, layers);
    expect(studio.result!.name, isNot(name));
    // Changed: its slicing is old, the others stay.
    await phone.back();
    await phone.tapAt(phone.at(128, 128, 20));
    await phone.tap('Échelle');
    await phone.type('X', '30');
    expect([for (final p in studio.scene.plates) p.sliced!.fresh].where((fresh) => !fresh), hasLength(1));
    expect(studio.outdated, isTrue);
    await phone.tap(find.byTooltip('Annuler'));
    expect(studio.outdated, isFalse);
    await phone.tap(find.byTooltip('Rétablir'));

    // Kept for the next start, with the plate that was shown.
    final shown = studio.scene.plate;
    await phone.stop();
    phone = await Phone.start(tester, folder);
    expect(phone.studio.scene.plate, shown);
    expect([for (final p in phone.studio.scene.plates) p.name], ['Socle & pied', '', '']);
    expect([for (final p in phone.studio.scene.plates) p.objects], [1, 1, 1]);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a plate has its own settings', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await studio.addFilament();
    await phone.wait();
    await phone.add('Cube');
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    await studio.plates.duplicate(0);
    await phone.wait();
    final bed = studio.presets.plate;
    await phone.tap(find.byTooltip('Tous les plateaux'));
    await phone.tap(find.byTooltip('Actions sur Plateau 2'));
    await phone.tap('Réglages du plateau');
    await phone.tap('Objet par objet');
    await phone.tap(find.widgetWithText(ChoiceChip, studio.presets.plates.last.label));
    expect(studio.presets.oneByOne, isTrue);
    expect(studio.presets.plate, studio.presets.plates.last.value);
    final settings = find.descendant(of: find.byType(PlateSettings), matching: find.byType(Scrollable)).first;
    await phone.scrollTo('Choisir celui de la première couche', within: settings);
    await phone.tap('Choisir celui de la première couche');
    expect(studio.scene.shown!.firstLayerOrder, [1, 2]);
    Finder dot(String label) => find.descendant(of: find.byType(PlateSettings), matching: find.widgetWithText(FilamentDot, label));
    await phone.drag(tester.getCenter(dot('1')), tester.getCenter(dot('2')) + const Offset(30, 0));
    expect(studio.scene.shown!.firstLayerOrder, [2, 1]);
    await phone.scrollTo('Choisir celui des autres couches', within: settings);
    await phone.tap('Choisir celui des autres couches');
    await phone.type('à la couche', '20');
    expect(studio.scene.shown!.otherLayersOrder.single.to, 20);
    await phone.shoot('70-plate-settings');
    await phone.tap(find.byTooltip('Retirer ces couches'));
    expect(studio.scene.shown!.otherLayersOrder, isEmpty);
    await phone.back();
    await phone.shoot('71-own-settings');
    await phone.tap(find.byTooltip('Actions sur Plateau 1'));
    await phone.tap('Verrouiller');
    expect(inSheet(find.byIcon(Icons.lock_outline)), findsOneWidget);
    await phone.back();

    // The settings say it, and the other plate does not follow.
    await phone.tap('Réglages');
    await phone.scrollTo(
      'Autres',
      within: find.ancestor(of: find.widgetWithText(ChoiceChip, 'Qualité'), matching: find.byType(Scrollable)).first,
    );
    await phone.tap('Autres');
    await phone.scrollTo(find.textContaining('Pour ce plateau'));
    await phone.shoot('72-setting-of-plate');
    await phone.back();
    await phone.tap(find.byTooltip('Plateau précédent'));
    expect(studio.presets.oneByOne, isFalse);
    expect(studio.presets.plate, bed);

    // Its objects stay where they are.
    await studio.edit('arrange');
    await phone.wait();
    expect(find.text('Ce plateau est verrouillé : ses objets restent où ils sont.'), findsOneWidget);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('what does not fit goes on the next plate', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await phone.tap('Échelle');
    await phone.type('X', '100');
    await phone.tap('Copier');
    for (var i = 1; i < 5; i++) {
      await phone.tap(Icons.add);
    }
    await phone.tap(find.widgetWithText(FilledButton, 'Copier'));
    expect([for (final p in studio.scene.plates) p.objects], [4, 2]);
    expect(find.textContaining('Tout ne tenait pas sur ce plateau'), findsOneWidget);
    await phone.shoot('73-spilled');
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    await phone.tap(Icons.more_vert);
    await phone.shoot('74-menu');
    await phone.tap('Nouveau projet');
    expect(find.text('Tous les plateaux seront vidés.'), findsOneWidget);
    await phone.tap('Vider');
    expect([for (final p in studio.scene.plates) p.objects], [0]);
    expect(find.byType(PlateSwitch), findsNothing);
    await phone.stop();
  }, skip: noEngine != false);
}
