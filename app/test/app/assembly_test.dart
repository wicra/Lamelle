import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/engine/engine.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/plate_view.dart';

import '../support.dart';

/// The pieces of the project together, whatever the plate they are printed on.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('puts a cut piece together again, apart and piece by piece', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio, model = studio.assembly;
    await phone.add('Cube');
    // A single piece has nothing to put together.
    await phone.tap(find.byTooltip('Menu'));
    expect(tester.widget<PopupMenuItem<String>>(find.widgetWithText(PopupMenuItem<String>, 'Vue assemblée')).enabled, isFalse);
    await phone.back();

    final cube = studio.scene.instances.single;
    await studio.edit('cut', {'instance': cube.id, 'axis': 2, 'at': cube.center[2]});
    await studio.select({});
    await phone.wait();
    await phone.tap(find.byTooltip('Menu'));
    await phone.tap(find.text('Vue assemblée'));
    expect(studio.stage, Stage.assembly);
    expect(model.pieces.length, 2);
    expect(find.text('2 pièces'), findsOneWidget);
    expect(find.textContaining('Rien ne dit'), findsNothing);
    await phone.shoot('assembly');

    await tester.drag(find.byType(Slider), const Offset(120, 0));
    await phone.wait();
    expect(model.apart, greaterThan(1.3));
    await phone.shoot('assembly-apart');

    // Chosen, hidden, then all of them again.
    final first = model.pieces.first;
    await phone.tap(find.widgetWithText(ChoiceChip, first.name));
    expect(model.chosen?.instance, first.instance);
    await phone.tap(find.text('Cacher'));
    expect(model.hidden, {first.instance});
    expect(find.widgetWithText(ChoiceChip, first.name), findsNothing);
    await phone.tap(find.text('Tout montrer (1)'));
    expect(model.hidden, isEmpty);

    // Moved here, it stays where it is on the plate.
    final there = studio.scene.instance(first.instance)!.center;
    await phone.tap(find.widgetWithText(ChoiceChip, first.name));
    await phone.tap(find.text('Déplacer'));
    expect(model.apart, 1);
    expect(studio.handles.grip, Grip.move);
    await phone.shoot('assembly-move');
    expect(await model.move([0, 0, 12]), isTrue);
    await phone.wait();
    expect(studio.scene.instance(first.instance)!.center, there);
    expect(model.canUndo, isTrue);
    await phone.tap(find.byTooltip('Annuler'));
    expect(model.canUndo, isFalse);

    // Back to the plate, with this piece in hand.
    await phone.tap(find.text('Plateau').last);
    expect(studio.stage, Stage.prepare);
    expect(studio.selection, {first.instance});
    expect(tester.takeException(), isNull);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('brings the pieces of all plates together', (tester) async {
    final phone = await Phone.ready(tester, folder, size: const Size(360, 640));
    final studio = phone.studio, model = studio.assembly;
    await phone.add('Cube');
    await studio.edit('plate.add');
    await phone.wait();
    await phone.add('Cylindre');
    await studio.select({});
    await phone.wait();
    await phone.tap(find.byTooltip('Menu'));
    await phone.tap(find.text('Vue assemblée'));
    expect(model.pieces.map((p) => p.plate), [0, 1]);
    expect(find.textContaining('Rien ne dit'), findsOneWidget);
    await phone.shoot('assembly-plates');

    // A finger on a piece chooses it, one beside them leaves it.
    final picked = _onScreen(tester, studio, model.pieces.last.instance);
    await tester.tapAt(picked);
    await phone.wait();
    expect(model.chosen?.instance, model.pieces.last.instance);
    expect(find.text('Imprimée sur le plateau 2'), findsOneWidget);
    await phone.tap(find.text('Tourner'));
    expect(await model.turn([0, 0, 1], 90), isTrue);
    await phone.wait();
    expect(model.known, isTrue);

    // One face against another: the cylinder goes on the cube.
    await phone.tap(find.text('Coller'));
    expect(find.textContaining('Touchez la face à coller'), findsOneWidget);
    await tester.tapAt(_onScreen(tester, studio, model.pieces.last.instance, up: true));
    await phone.wait();
    expect(model.faced, isTrue);
    await phone.shoot('assembly-face');
    await tester.tapAt(_onScreen(tester, studio, model.pieces.first.instance, up: true));
    await phone.wait();
    expect(model.joining, isFalse);
    await phone.shoot('assembly-joined');

    // The back button goes back to the plate.
    await phone.back();
    expect(studio.stage, Stage.prepare);
    await phone.stop();
  }, skip: noEngine != false);
}

/// Where one sees a piece on the screen. [up]: the face that looks at the sky.
Offset _onScreen(WidgetTester tester, Studio studio, int instance, {bool up = false}) {
  final box = tester.getRect(find.byType(PlateView));
  final scale = tester.view.devicePixelRatio;
  for (var y = 80.0; y < box.height; y += 5) {
    for (var x = 60.0; x < box.width; x += 5) {
      final hit = studio.view.pick(x * scale, y * scale);
      if (hit?.instance == instance && (!up || hit!.normal[2] > .99)) return box.topLeft + Offset(x, y);
    }
  }
  throw TestFailure('The piece is not on the screen.');
}
