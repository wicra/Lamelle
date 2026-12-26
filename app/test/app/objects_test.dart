import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/cut.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import '../support.dart';

/// The button, not the tool.
final _cut = find.ancestor(of: find.text('Couper'), matching: find.bySubtype<FilledButton>());

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('moves, turns, resizes, copies and cuts an object', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    List<double> center() => studio.scene.instances.first.center;
    expect(center(), [128, 128, 10]);

    // With the finger: the object follows it.
    await phone.drag(phone.at(128, 128, 20), phone.at(158, 118, 20));
    expect(center()[0], closeTo(158, 1.5));
    expect(center()[1], closeTo(118, 1.5));
    await phone.tap(Icons.undo);
    expect(center(), [128, 128, 10]);

    // The arrows are on the object: the numbers are there for who wants them.
    await phone.tap('Déplacer');
    expect(find.byType(NumberField), findsNothing);
    expect(find.text('Poser sur le plateau'), findsNothing);
    await phone.shoot('09-arrows');
    await phone.tap('Position exacte');
    await phone.type('Hauteur', '5');
    expect(center()[2], closeTo(15, .01));
    await phone.shoot('10-lifted');
    await phone.tap('Poser sur le plateau');
    expect(center()[2], closeTo(10, .01));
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
    await phone.tap(_cut);
    expect(studio.scene.objects.length, greaterThan(1));
    expect(studio.selection, isEmpty);
    await phone.shoot('16-cut-done');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('cuts with pins, dowels and dovetails', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    final cut = studio.cut;
    List<String> parts() => [
      for (final o in studio.scene.objects) ([for (final v in o.volumes) v.role.name]..sort()).join(' '),
    ]..sort();
    Future<void> open() async {
      if (studio.selection.isEmpty) await studio.select({studio.scene.instances.first.id});
      await studio.engine.call('view.frame', {'selection': true});
      await phone.wait(500);
      await phone.scrollTo('Couper', within: find.byType(Scrollable).last, by: 60);
      await phone.tap('Couper');
    }

    await phone.add('Cube');
    await open();
    expect((cut.min, cut.max, cut.at), (0, 20, 10));

    // Pins find their place and their size by themselves.
    await phone.tap('Tenons');
    await phone.idle();
    expect((cut.points.length, cut.size, cut.depth, cut.ready), (2, 7, 8, true));
    await phone.shoot('17-cut-pins');
    await phone.type('Diamètre', '4');
    expect((cut.points.length, cut.size, cut.depth), (2, 4, 8));
    await phone.type('Diamètre', '30');
    expect((cut.points.length, cut.ready), (0, false));
    expect(find.textContaining('Pas assez de matière'), findsOneWidget);
    await phone.type('Diamètre', '4');

    // The finger adds one in a free corner, then takes it away by its top.
    final corner = (cut.points[0][0], cut.points[1][1]);
    await phone.tapAt(phone.at(corner.$1, corner.$2, 10));
    expect((cut.points.length, cut.count), (3, 3));
    await phone.tapAt(phone.at(corner.$1, corner.$2, 18));
    expect((cut.points.length, cut.count), (2, 2));
    // Beside the object, nothing happens.
    await phone.tapAt(phone.at(144, 112, 0));
    expect((cut.points.length, studio.tool), (2, Tool.cut));
    expect(find.byType(SnackBar), findsNothing);
    await phone.tap(_cut);
    expect(parts(), ['negative negative part', 'part part part']);
    expect((studio.tool, studio.selection.length), (Tool.none, 0));
    await phone.shoot('18-cut-pins-done');
    await studio.undo();

    await open();
    await phone.tap('Largeur');
    await phone.scrollTo('Chevilles', by: 60);
    await phone.tap('Chevilles');
    await phone.idle();
    expect((cut.axis, cut.flat, cut.points.length), (0, false, 2));
    await phone.tap(find.byTooltip('Une fixation de plus'));
    await phone.idle();
    expect(cut.points.length, 3);
    await phone.tap(_cut);
    expect(studio.scene.objects.fold(0, (n, o) => n + o.instances.length), 5);
    await studio.undo();

    await open();
    expect(cut.joint, Joint.dowel); // as left by the user
    await phone.scrollTo('Queue d’aronde', by: 60);
    await phone.tap('Queue d’aronde');
    await phone.idle();
    expect((cut.width, cut.height), (6, 2.5));
    await phone.shoot('19-cut-dovetail');
    // The object changes under the tool.
    await studio.edit('scale', {
      ...studio.target,
      'by': [2, 2, 2],
    });
    await phone.idle();
    expect((cut.max, cut.width), (40, 12));
    await phone.tap(_cut);
    expect(parts(), ['part', 'part']);
    await phone.stop();
  }, skip: noEngine != false);
}
