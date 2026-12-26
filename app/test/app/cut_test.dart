import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/cut.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import '../support.dart';

/// The button, not the tool.
final _cut = find.widgetWithText(FilledButton, 'Couper');

/// Every choice of a cut, with the finger, down to the pieces it makes.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('a cut on a slope, and what is kept', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio, cut = studio.cut;
    List<double> heights() => [for (final i in studio.scene.instances) (i.size[2] * 100).roundToDouble() / 100]..sort();
    Future<void> open() async {
      if (studio.selection.isEmpty) await studio.select({studio.scene.instances.first.id});
      await phone.scrollTo('Couper', within: find.byType(Scrollable).last, by: 60);
      await phone.tap('Couper');
    }

    Finder slope(String name) => find.byWidgetPredicate((w) => w is SlideField && w.name == name);

    await phone.add('Cube');
    await open();
    expect(slope('Pente 1'), findsNothing);
    await phone.tap(find.byTooltip('Incliner la coupe'));
    await phone.write(find.descendant(of: slope('Pente 1'), matching: find.byType(TextField)), '20');
    await phone.tapAt(tester.getCenter(find.descendant(of: slope('Pente 2'), matching: find.byType(Slider))).translate(20, 0));
    await phone.idle();
    expect((cut.tiltX, cut.problem), (20, null));
    expect(cut.tiltY, greaterThan(5));
    await phone.shoot('140-slope');
    // The same button lays it flat again.
    await phone.tap(find.byTooltip('Incliner la coupe'));
    expect((cut.tiltX, cut.tiltY), (0, 0));
    expect(slope('Pente 1'), findsNothing);

    // One of the two at least.
    final slide = find.byWidgetPredicate((w) => w is SlideField && w.name == 'Position de la coupe');
    await phone.write(find.descendant(of: slide, matching: find.byType(TextField)), '5');
    await phone.tap('Garder le bas');
    expect((cut.lower, cut.upper), (false, true));
    await phone.scrollTo(
      'Garder le haut',
      within: find.ancestor(of: find.text('Garder le bas'), matching: find.byType(Scrollable)).first,
      by: 60,
    );
    await phone.tap('Garder le haut');
    expect((cut.lower, cut.upper), (true, false));
    await phone.tap(_cut);
    expect(heights(), [5]);
    await studio.undo();
    expect(heights(), [20]);

    // Both in one object, which stays as it was.
    await open();
    final row = find.ancestor(of: find.text('Garder le bas'), matching: find.byType(Scrollable)).first;
    expect((cut.lower, cut.upper), (true, true));
    await phone.scrollTo('En un seul objet', within: row, by: 60);
    await phone.tap('En un seul objet');
    expect(find.text('Poser sur la coupe'), findsNothing);
    await phone.tap(_cut);
    expect(studio.scene.objects.single.volumes.length, 2);
    expect(heights(), [20]);
    await studio.undo();

    // Or two objects, left as they are.
    await open();
    await phone.scrollTo(
      'Poser sur la coupe',
      within: find.ancestor(of: find.text('Garder le bas'), matching: find.byType(Scrollable)).first,
      by: 60,
    );
    await phone.tap('Poser sur la coupe');
    expect(cut.flat, isFalse);
    await phone.tap(_cut);
    expect(heights(), [10, 10]);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('the shapes of the pins and of the dovetails', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio, cut = studio.cut;
    await phone.add('Cube');
    await phone.scrollTo('Couper', within: find.byType(Scrollable).last, by: 60);
    await phone.tap('Couper');
    await phone.tap('Tenons');
    await phone.idle();
    final shapes = find.ancestor(of: find.text('Rond'), matching: find.byType(Scrollable)).first;
    for (final shape in PinShape.values.reversed) {
      if (find.text(shape.label).hitTestable().evaluate().isEmpty) await phone.show(find.text(shape.label));
      await phone.tap(shape.label);
      expect((cut.shape, cut.ready), (shape, true), reason: shape.label);
    }
    await phone.scrollTo('Conique', within: shapes, by: 60);
    await phone.tap('Conique');
    await phone.type('Longueur', '6');
    await phone.type('Jeu', '0,2');
    expect((cut.tapered, cut.depth, cut.gap, cut.ready), (true, 6, .2, true));
    await phone.shoot('141-cone');
    await phone.tap(_cut);
    expect(studio.scene.instances.length, 2);
    await studio.undo();

    await studio.select({studio.scene.instances.first.id});
    await phone.scrollTo('Couper', within: find.byType(Scrollable).last, by: 60);
    await phone.tap('Couper');
    await phone.show(find.text('Queue d’aronde'));
    await phone.tap('Queue d’aronde');
    await phone.idle();
    await phone.tap('Dans l’autre sens');
    await phone.idle();
    await phone.type('Largeur', '6');
    await phone.type('Hauteur', '3');
    expect((cut.turned, cut.width, cut.height, cut.problem), (true, 6, 3, null));
    await phone.tap(find.byTooltip('Une queue d’aronde de plus'));
    await phone.idle();
    expect(cut.grooves, 2);
    // Two of them do not fit in this cube: the app says so, and does not cut.
    if (cut.problem != null) {
      expect(tester.widget<FilledButton>(_cut).onPressed, isNull);
      await phone.tap(find.byTooltip('Une queue d’aronde de moins'));
      await phone.idle();
    }
    await phone.shoot('142-dovetail');
    await phone.tap(_cut);
    expect(studio.scene.instances.length, 2);
    await phone.stop();
  }, skip: noEngine != false);
}
