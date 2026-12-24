import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('moves, turns, resizes, copies and cuts an object', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.tap('Ajouter');
    await phone.tap('Cube');
    List<double> center() => studio.scene.instances.first.center;
    expect(center(), [128, 128, 10]);

    // With the finger: the object follows it.
    await phone.drag(phone.at(128, 128, 20), phone.at(158, 118, 20));
    expect(center()[0], closeTo(158, 1.5));
    expect(center()[1], closeTo(118, 1.5));
    await phone.tap(Icons.undo);
    expect(center(), [128, 128, 10]);

    await phone.tap('Déplacer');
    await phone.type('X', '60');
    expect(center()[0], closeTo(60, .01));
    await phone.shoot('10-move');
    await phone.tap('Au centre');
    expect(center()[0], closeTo(128, .01));

    await phone.tap('Tourner');
    await phone.tap('+45°');
    expect(studio.scene.instances.first.size[0], closeTo(28.28, .01));
    await phone.shoot('11-rotate');
    await phone.tap('Origine');
    expect(studio.scene.instances.first.size[0], closeTo(20, .01));

    await phone.tap('Échelle');
    await phone.type('X', '40');
    expect(studio.scene.instances.first.size, everyElement(closeTo(40, .01)));
    await phone.tap(Icons.link);
    await phone.type('Z', '10');
    expect(studio.scene.instances.first.size[2], closeTo(10, .01));
    expect(studio.scene.instances.first.size[0], closeTo(40, .01));
    await phone.shoot('12-scale');

    await phone.tap('À plat');
    final box = studio.scene.instances.first;
    await phone.tapAt(phone.at(box.center[0], box.min[1], 5));
    expect(studio.scene.instances.first.size[2], closeTo(40, .01));
    await phone.shoot('13-flat');

    await phone.scrollTo('Copier', within: find.byType(Scrollable).last, by: 60);
    await phone.tap('Copier');
    await phone.tap(Icons.add);
    await phone.tap(find.widgetWithText(FilledButton, 'Copier'));
    expect(studio.scene.instances, hasLength(3));
    await phone.shoot('14-copies');

    await phone.scrollTo('Couper', within: find.byType(Scrollable).last, by: 60);
    await phone.tap('Couper');
    await phone.shoot('15-cut');
    await phone.tap(find.widgetWithText(FilledButton, 'Couper'));
    expect(studio.scene.objects.length, greaterThan(1));
    expect(studio.selection, isEmpty);
    await phone.shoot('16-cut-done');
    await phone.stop();
  }, skip: noEngine != false);
}
