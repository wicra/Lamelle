import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/engine/models.dart';
import 'package:slicer_mobile/state/studio.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  Matcher near(List<double> values) => pairwiseCompare<double, double>(values, (a, b) => (a - b).abs() < .02, 'about');
  Finder row() => find.byType(Scrollable).last;

  testWidgets('drills a hole at an exact place, then works from part to part', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    SceneObject object() => studio.scene.objects.single;
    List<String> parts() => [for (final v in object().volumes) '${v.role.name} ${v.name}'];
    await phone.add('Cube');

    // A cube alone has nothing to choose from: what to add comes at once.
    await phone.scrollTo('Parties', within: row(), by: 60);
    await phone.tap('Parties');
    expect(find.text('Ajouter à Cube'), findsOneWidget);
    await phone.shoot('170-add-part');
    await phone.tap('Cylindre');
    expect(parts(), ['part Cube', 'negative Trou']);
    expect((studio.part?.name, studio.tool), ('Trou', Tool.move));
    expect(studio.part!.size, near([5, 5, 22]));
    await phone.wait(400);
    await phone.shoot('171-hole');

    // From the corner of the object, as on a drawing.
    await phone.tap('Position exacte');
    await phone.type('X', '4,5');
    await phone.type('Y', '6');
    final box = object().around(studio.part!);
    expect([for (var i = 0; i < 2; i++) studio.part!.center[i] - box.min[i]], near([4.5, 6]));
    await phone.tap('Échelle');
    await phone.type('Diamètre', '4,2');
    expect(studio.part!.size, near([4.2, 4.2, 22]));
    await phone.shoot('172-hole-size');

    // Turned, it goes through again.
    await phone.tap('Tourner');
    await phone.tap('X');
    await phone.tap('+90°');
    await phone.tap('Échelle');
    expect(find.text('Diamètre'), findsNothing);
    await phone.tap('Traverser');
    expect(studio.part!.size, near([4.2, 22, 4.2]));
    await phone.tap('Déplacer');
    await phone.tap('Au milieu');
    expect(studio.part!.center, near(object().volumes.first.center));

    // The finger drags the part only, even behind the object.
    final before = studio.part!.center, cube = object().volumes.first.center;
    await studio.engine.call('view.look', {'direction': 'top'});
    await phone.wait(500);
    await phone.drag(phone.at(128, 128, 12), phone.at(143, 128, 12));
    expect(studio.part!.center[0] - before[0], closeTo(15, .7));
    expect(object().volumes.first.center, near(cube));

    // What sticks out of the cube is not a part of what is printed: another one is, on top.
    await phone.tap('Ajouter');
    await phone.tap('Matière');
    await phone.tap('Cylindre');
    expect(parts().toSet(), {'part Cube', 'part Cylindre', 'negative Trou'});
    expect(studio.part!.min[2], closeTo(20, .01));
    await phone.tap('En bas');
    expect(studio.part!.min[2], closeTo(0, .01));
    await phone.tap('Dessus');
    await phone.shoot('173-boss');

    // Touched on the plate or in the list, the same.
    await studio.engine.call('view.frame');
    await phone.wait(500);
    await phone.tapAt(phone.at(120, 120, 20));
    expect(studio.part!.name, 'Cube');
    await phone.tap('Cylindre');
    expect(studio.part!.name, 'Cylindre');
    await phone.back();
    expect((studio.tool, studio.part?.name), (Tool.none, 'Cylindre'));

    // One shape out of two.
    await phone.tap('Plus');
    await phone.shoot('174-part-more');
    await phone.tap('Combiner avec une autre partie');
    expect(find.text('« Cube » sera creusé dans « Cylindre ».'), findsOneWidget);
    await phone.shoot('175-combine');
    await phone.tap('Réunir');
    await phone.tap(find.widgetWithText(FilledButton, 'Combiner'));
    expect(parts().toSet(), {'part Cylindre', 'negative Trou'});
    expect(studio.part!.name, 'Cylindre');
    expect(studio.part!.size, near([20, 20, 30]));

    // The only matter left stays so.
    expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.delete_outline)).onPressed, isNull);
    await phone.tap('Rôle');
    await phone.shoot('176-role');
    await phone.back();

    // Back to the object, then its parts in one.
    await phone.tap(find.byTooltip('Revenir à l’objet'));
    expect((studio.part, studio.selection.length), (null, 1));
    await phone.tap('Plus');
    await phone.scrollTo('Fusionner les parties');
    await phone.tap('Fusionner les parties');
    expect(parts(), ['part Cube']);
    await phone.shoot('177-fused');

    // A new version of its file, where it was.
    final place = object().instances.single.center;
    phone.device.picked.add((path: File('test/fixtures/cube-30mm.stl').absolute.path, name: 'version-2.stl'));
    await phone.tap('Plus');
    await phone.scrollTo('Remplacer par un autre fichier');
    await phone.tap('Remplacer par un autre fichier');
    expect(object().name, 'version-2');
    expect(object().instances.single.size, near([30, 30, 30]));
    expect(object().instances.single.center.take(2).toList(), near(place.take(2).toList()));

    await phone.tap('Plus');
    await phone.scrollTo('Unité du fichier');
    await phone.tap('Unité du fichier');
    await phone.shoot('178-unit');
    await phone.tap('Pouces');
    expect(object().instances.single.size, near([762, 762, 762]));
    await phone.tap(Icons.undo);
    await phone.tap('Plus');
    await phone.scrollTo('Alléger');
    await phone.tap('Alléger');
    await phone.shoot('179-simplify');
    await phone.back();
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('measures with a finger, and gives an object the right size', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    final model = studio.measure;
    await phone.add('Cube');
    await phone.scrollTo('Mesurer', within: row(), by: 60);
    await phone.tap('Mesurer');
    expect(find.textContaining('Touchez un angle'), findsOneWidget);
    await phone.shoot('180-measure');
    await phone.tapAt(phone.at(128, 118, 20)); // the front edge of the top
    expect(find.text('Arête'), findsOneWidget);
    expect(find.text('20 mm'), findsOneWidget);
    await phone.shoot('181-edge');
    await phone.tapAt(phone.at(128, 118, 8));
    expect(find.text('Face'), findsOneWidget);
    expect(find.text('Arête'), findsOneWidget);
    // Another one takes the place of the second.
    await phone.tapAt(phone.at(138, 118, 0));
    expect(find.text('Angle'), findsOneWidget);
    expect(find.text('Face'), findsNothing);
    await phone.shoot('182-between');
    await phone.tap(find.byTooltip('Enlever').last);
    expect(find.text('Angle'), findsNothing);

    await phone.tap('Mettre à la taille');
    await tester.enterText(find.byType(TextField), '30');
    await phone.wait();
    expect(find.text('L’objet sera à 150 % de sa taille.'), findsOneWidget);
    await phone.shoot('183-resize');
    await phone.tap('Appliquer');
    expect(studio.scene.instances.single.size, near([30, 30, 30]));
    expect(find.text('30 mm'), findsOneWidget);

    // What was measured may go away.
    await phone.tap(Icons.undo);
    expect(find.text('20 mm'), findsOneWidget);
    await phone.tap('Recommencer');
    expect(model.result, isNull);
    await phone.tap('Point libre');
    await phone.tapAt(phone.at(130, 122, 20));
    expect(find.text('Point'), findsOneWidget);
    await phone.back();
    expect((studio.tool, model.result), (Tool.none, null));
    await phone.stop();
  }, skip: noEngine != false);
}
