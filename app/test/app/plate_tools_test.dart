import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  Future<void> more(Phone phone, String action) async {
    await phone.scrollTo('Plus', within: find.byType(Scrollable).last, by: 60);
    await phone.tap('Plus');
    await phone.scrollTo(action);
    await phone.tap(action);
  }

  Finder dot(int filament) => find.byWidgetPredicate((w) => w is DotButton && w.name.startsWith('Filament $filament,'));

  testWidgets('other settings between two heights', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await more(phone, 'Réglages par hauteur');
    final model = studio.heights;
    expect((studio.tool, model.index, model.from, model.to), (Tool.heights, null, 0, 7));
    await phone.shoot('60-heights-new');

    // Nothing is kept until something changes.
    await phone.type('De', '5');
    await phone.type('À', '12');
    expect(studio.scene.objects.single.ranges, isEmpty);
    await phone.type('Couches', '0,12');
    expect([for (final r in studio.scene.objects.single.ranges) (r.from, r.to, r.config['layer_height'])], [(5, 12, '0.12')]);
    expect(find.textContaining('Hauteur de couche 0,12 mm'), findsOneWidget);
    await phone.type('Couches', '3');
    expect(find.textContaining('0.08 - 0.28 mm'), findsOneWidget);
    expect(studio.scene.objects.single.ranges.single.config['layer_height'], '0.12');

    await phone.tap('Autres réglages');
    expect(find.text('Cube, de 5 à 12 mm'), findsOneWidget);
    await phone.type('Nombre de parois', '5');
    await phone.shoot('61-heights-settings');
    // Supports are for the whole object.
    expect(find.text('Activer les supports'), findsNothing);
    await phone.back();
    expect(studio.scene.objects.single.ranges.single.config, containsPair('wall_loops', '5'));

    // A second one goes above, with the slider this time.
    await phone.tap('Nouvelle tranche');
    expect((model.index, model.from, model.to), (null, 12, 15));
    final slider = tester.getRect(find.byType(RangeSlider));
    double at(double z) => slider.left + 24 + (slider.width - 48) * z / 20;
    await phone.drag(Offset(at(15), slider.center.dy), Offset(at(18), slider.center.dy));
    expect(model.to, closeTo(18, .6));
    await phone.type('Couches', '0,28');
    expect(studio.scene.objects.single.ranges, hasLength(2));
    await phone.shoot('62-heights-two');
    await phone.tap('Enlever');
    expect(studio.scene.objects.single.ranges, hasLength(1));
    await phone.tap(Icons.undo);
    expect(studio.scene.objects.single.ranges, hasLength(2));

    await phone.tap(find.byTooltip('Fermer'));
    expect(studio.tool, Tool.none);
    await phone.tap(Icons.close);
    await phone.tap('Découper');
    // 5 mm of 0.2, 7 of 0.12, 6 of 0.28 and 2 of 0.2.
    expect(studio.result!.layers, inInclusiveRange(110, 122));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('ears hold the corners', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await more(phone, 'Oreilles de bordure');
    expect((studio.tool, studio.ears.size), (Tool.ears, 8));
    await phone.tap('À tous les angles');
    expect(studio.scene.objects.single.ears, 4);
    await studio.engine.call('view.frame', {'selection': true});
    await phone.shoot('63-ears');

    // The finger on one takes it away; on an edge, adds one.
    await phone.tapAt(phone.at(116, 116, 0));
    expect(studio.scene.objects.single.ears, 3);
    await phone.tapAt(phone.at(128, 118, 0));
    expect(studio.scene.objects.single.ears, 4);
    // Far away, nothing: the tool stays.
    await phone.tapAt(phone.at(150, 100, 0));
    expect((studio.scene.objects.single.ears, studio.tool), (4, Tool.ears));
    await phone.type('Taille', '12');
    expect(studio.scene.objects.single.ears, 4);
    await phone.shoot('64-ears-larger');
    await phone.tap('Tout enlever');
    expect(studio.scene.objects.single.ears, 0);
    await phone.tap(Icons.undo);

    // Another face on the plate: they are lost, and the user knows.
    await phone.tap(find.byTooltip('Fermer'));
    await studio.edit('rotate', {
      ...studio.target,
      'axis': [1, 0, 0],
      'angle': 90,
    });
    await phone.wait();
    expect(find.textContaining('ont été enlevées'), findsOneWidget);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('chooses what is purged between two filaments', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.tap(find.byTooltip('Ajouter un filament'));
    await studio.setFilaments([
      studio.presets.filaments[0].copyWith(color: const Color(0xFF000000)),
      studio.presets.filaments[1].copyWith(color: const Color(0xFFFFFFFF)),
    ]);
    await phone.wait();
    await phone.tap(dot(1));
    await phone.tap('Purge entre couleurs');
    var purge = (await studio.purge()).nozzles.single;
    expect((purge.changed, purge.multiplier), (false, 1));
    await phone.shoot('65-purge');
    expect(find.text('Automatique'), findsNothing);

    await phone.tap('${purge.volumes[0][1].round()}');
    await tester.enterText(find.byType(TextField).last, '150');
    await phone.tap('Choisir');
    await phone.tap(find.byType(Slider)); // its middle: 155 %
    purge = (await studio.purge()).nozzles.single;
    expect((purge.volumes[0][1], purge.byHand(0, 1), purge.byHand(1, 0), purge.multiplier), (150, true, false, 1.55));
    await phone.shoot('66-purge-by-hand');

    // Another colour for one of them: what was set for the other pairs stays.
    await phone.tap('Automatique');
    purge = (await studio.purge()).nozzles.single;
    expect(purge.changed, isFalse);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a filament goes, and the others keep their objects', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    for (var i = 0; i < 2; i++) {
      await phone.tap(find.byTooltip('Ajouter un filament'));
    }
    final colors = [for (final f in studio.presets.filaments) f.color];
    await phone.add('Cube');
    await studio.edit('extruder', {...studio.targetObjects, 'extruder': 3});
    await studio.select({});
    await phone.wait();

    // The second one is not used: nothing to ask.
    await phone.shoot('70-three-filaments');
    await phone.tap(dot(2));
    await phone.tap('Retirer ce filament');
    expect([for (final f in studio.presets.filaments) f.color], [colors[0], colors[2]]);
    expect(studio.scene.objects.single.extruder, 2);

    await phone.tap(find.byTooltip('Ajouter un filament'));
    await phone.tap(dot(2));
    await phone.tap('Retirer ce filament');
    expect(find.text('Imprimer avec quoi à la place ?'), findsOneWidget);
    await phone.shoot('71-remove-filament');
    await phone.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.byType(ListTile)).last);
    expect((studio.presets.filaments.length, studio.scene.objects.single.extruder), (2, 2));
    await phone.tap(Icons.undo);
    expect((studio.presets.filaments.length, studio.presets.filaments[1].color, studio.scene.objects.single.extruder), (3, colors[2], 2));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('prints objects one after the other, in the order of the user', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    List<String> names() => [for (final o in studio.scene.objects) o.name];
    await phone.add('Cube');
    await studio.select({});
    await phone.wait();
    await phone.add('Cylindre');
    await studio.edit('duplicate', {
      'objects': [studio.scene.objects.first.id],
      'copies': 1,
    });
    await phone.tap(find.byTooltip('Objets'));
    expect(names(), ['Cube', 'Cylindre']);
    expect(find.byIcon(Icons.drag_handle), findsNothing);
    await phone.tap('L’un après l’autre');
    expect(studio.presets.oneByOne, isTrue);
    expect(find.byIcon(Icons.drag_handle), findsNWidgets(2));
    await phone.shoot('67-order');
    await phone.drag(tester.getCenter(find.byIcon(Icons.drag_handle).last), tester.getCenter(find.byIcon(Icons.drag_handle).first) - const Offset(0, 40));
    expect(names(), ['Cylindre', 'Cube']);
    await phone.back();

    // The copies become objects of their own.
    await studio.select({studio.scene.objects.last.instances.first.id});
    await phone.wait();
    await more(phone, 'Rendre les copies indépendantes');
    expect(names(), ['Cylindre', 'Cube', 'Cube 2']);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('an object gives its settings to the others', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cylindre');
    await studio.select({});
    await phone.wait();
    await phone.add('Cube');
    await phone.scrollTo('Réglages', within: find.byType(Scrollable).last, by: 60);
    await phone.tap('Réglages');
    expect(find.text('Donner ces réglages aux autres'), findsNothing);
    await studio.edit('object.config', {'object': studio.scene.objects.last.id, 'key': 'wall_loops', 'value': 5});
    await phone.wait();
    await phone.scrollTo('Revenir aux réglages du plateau');
    await phone.shoot('70-give-settings');
    await phone.tap('Donner ces réglages aux autres');
    expect([for (final o in studio.scene.objects) o.config['wall_loops']], ['5', '5']);
    expect(find.text('Cylindre a maintenant ces réglages.'), findsOneWidget);
    await phone.tap('Revenir aux réglages du plateau');
    expect([for (final o in studio.scene.objects) o.config['wall_loops']], ['5', null]);
    expect(find.text('Donner ces réglages aux autres'), findsNothing);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('an object is only offered what it can have of its own', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await phone.scrollTo('Réglages', within: find.byType(Scrollable).last, by: 60);
    await phone.tap('Réglages');
    await phone.shoot('68-object');
    await phone.tap('Changer pour cet objet seulement');
    expect(find.text('Nombre de parois'), findsOneWidget);
    await phone.shoot('69-object-settings');
    // Those of its supports appear once it has some.
    await phone.tap(
      find.descendant(
        of: find.ancestor(of: find.text('Activer les supports'), matching: find.byType(Row)).first,
        matching: find.byType(Switch),
      ),
    );
    expect(studio.scene.objects.single.config, containsPair('enable_support', '1'));
    await phone.type('Chercher un réglage', 'angle de seuil');
    expect(find.text('Angle de seuil'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField).last).enabled, isTrue);
    // The skirt is for the whole plate.
    await phone.type('Chercher un réglage', 'boucles de la jupe');
    expect(find.text('Aucun réglage ne correspond.'), findsOneWidget);
    await phone.stop();
  }, skip: noEngine != false);
}
