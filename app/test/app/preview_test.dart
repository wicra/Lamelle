import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/plate_view.dart';
import 'package:slicer_mobile/ui/preview_view.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('walks through the layers and exports the G-code', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    phone.device.picked = [(path: '${Directory.current.path}/test/fixtures/tshape.stl', name: 'Pièce en T.stl')];
    await phone.tap('Ouvrir un fichier');
    expect(studio.projectName, 'Pièce en T');
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    await phone.tap('Découper');
    expect(studio.stage, Stage.preview);
    LayerSlider slider() => tester.widget(find.byType(LayerSlider));
    final layers = studio.result!.layers;
    await phone.shoot('50-preview');

    final side = tester.getRect(find.byType(LayerSlider));
    await phone.drag(side.topCenter + const Offset(0, 62), side.center + const Offset(0, -20));
    expect(slider().model.high, inInclusiveRange(layers ~/ 5, layers * 3 ~/ 4));
    await phone.tap(find.byTooltip('Couche en dessous'));
    await phone.tap(find.byTooltip('Montrer une seule couche'));
    await phone.tap(find.byTooltip('Lignes du G-code'));
    await phone.shoot('51-one-layer');
    await phone.drag(tester.getCenter(find.byType(Slider)) + const Offset(80, 0), tester.getCenter(find.byType(Slider)));
    expect(slider().model.moveAt, isNotNull);
    expect(slider().model.lines, isNotEmpty);
    final before = slider().model.moveAt!;
    await phone.tap(find.byTooltip('Rejouer la couche'));
    await phone.wait(600);
    await phone.tap(find.byTooltip('Pause'));
    expect(slider().model.moveAt, isNot(before));
    await phone.shoot('52-moves');

    await phone.tap(find.byTooltip('Couleurs'));
    await phone.shoot('53-legend');
    await phone.tap('Vitesse');
    expect(slider().model.range, isNotEmpty);
    await phone.shoot('54-speed');
    await phone.tapAt(const Offset(200, 60));
    await phone.tap('durée');
    await phone.shoot('55-result');
    await phone.tapAt(const Offset(200, 60));

    await phone.tap(find.byTooltip('Enregistrer le G-code'));
    final (name, bytes) = phone.device.shared.single;
    expect(name, endsWith('.gcode'));
    expect(String.fromCharCodes(bytes.take(200)), contains('ElegooSlicer'));

    await phone.back();
    expect(studio.stage, Stage.prepare);
    await studio.edit('rotate', {
      'axis': [1, 0, 0],
      'angle': 90,
    });
    await phone.wait();
    expect(find.text('Aperçu'), findsNothing);
    await studio.undo();
    await phone.tap('Découper');
    await phone.tap(find.byTooltip('Couche en dessous'));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('adds the supports that are missing, a pause and another filament', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    phone.device.picked = [(path: '${Directory.current.path}/test/fixtures/tshape.stl', name: 'T.stl')];
    await phone.tap('Ouvrir un fichier');
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    await phone.tap('Découper');
    await phone.shoot('56-unsupported');
    final grams = studio.result!.grams;
    await phone.tap('Ajouter des supports');
    await phone.idle();
    expect(studio.result!.grams, greaterThan(grams));
    expect(find.text('Ajouter des supports'), findsNothing);

    LayerSlider slider() => tester.widget(find.byType(LayerSlider));
    slider().model.setLayers(0, 60);
    await phone.tap(find.byTooltip('Pause ou changement à cette couche'));
    await phone.shoot('57-layer');
    await phone.tap('Mettre en pause');
    final code = studio.scene.layerCodes.single;
    expect((code.type, slider().model.layerAt(code.z)), ('pause', 60));
    expect(studio.outdated, true);
    await phone.shoot('58-pause');
    await phone.tap('Redécouper');
    await phone.idle();
    expect(slider().model.high, 60);
    // The layers are on the screen again, not the object: their walls are orange, and the filament blue.
    await phone.wait();
    final image = tester.widget<RawImage>(find.descendant(of: find.byType(PlateView), matching: find.byType(RawImage))).image!;
    final pixels = (await tester.runAsync(image.toByteData))!;
    var walls = 0;
    for (var i = 0; i < pixels.lengthInBytes; i += 4) {
      if (pixels.getUint8(i) > 200 && pixels.getUint8(i + 1).clamp(80, 150) == pixels.getUint8(i + 1) && pixels.getUint8(i + 2) < 90) walls++;
    }
    expect(walls, greaterThan(100));
    expect(File(studio.result!.path).readAsStringSync(), contains(';PAUSE_PRINT'));

    await phone.tap(find.byTooltip('Pause ou changement à cette couche'));
    await phone.tap(find.byTooltip('Retirer'));
    expect(studio.scene.layerCodes, isEmpty);
    Navigator.of(tester.element(find.text('Mettre en pause'))).pop();
    await studio.addFilament();
    await phone.wait();
    slider().model.setLayers(0, 40);
    await phone.tap(find.byTooltip('Pause ou changement à cette couche'));
    await phone.tap(find.byWidgetPredicate((w) => w is DotButton && w.label == '2'));
    expect(studio.scene.layerCodes.single.filament, 2);
    await phone.tap('Redécouper');
    await phone.idle();
    expect(studio.result!.filaments, hasLength(2));
    await phone.shoot('59-two-colours');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('asks before it mixes filaments of different temperatures', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await studio.addShape('cone', 'Cône');
    await studio.select({});
    await studio.setFilaments([studio.presets.filaments.first, studio.presets.filaments.first.copyWith(preset: 'Elegoo PETG @EC2')]);
    await studio.edit('extruder', {
      'objects': [studio.scene.objects.last.id],
      'extruder': 2,
    });
    await phone.wait();
    await tester.tap(find.text('Découper')); // which waits for an answer
    await phone.until(() => find.text('Les imprimer ensemble ?').evaluate().isNotEmpty);
    await phone.shoot('57-mixed');
    await phone.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Annuler')));
    await phone.idle();
    expect((studio.stage, studio.result), (Stage.prepare, null));
    expect(find.byType(SnackBar), findsNothing);

    await tester.tap(find.text('Découper')); // which waits for an answer
    await phone.until(() => find.text('Les imprimer ensemble ?').evaluate().isNotEmpty);
    await phone.tap('Imprimer quand même');
    await phone.until(() => studio.stage == Stage.preview && !studio.busy);
    expect(studio.result!.filaments.map((f) => f.slot), [0, 1]);

    // Once is enough.
    final before = studio.result;
    await phone.back();
    await studio.selectAll();
    await studio.edit('move', {
      'delta': [5, 0, 0],
    });
    await studio.select({});
    await phone.wait();
    await phone.tap('Découper');
    await phone.until(() => studio.stage == Stage.preview && !studio.busy);
    expect(identical(studio.result, before), isFalse);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('says why it cannot slice, and stops on demand', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await studio.edit('printable', {'value': false});
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    await phone.tap('Découper');
    expect((studio.stage, studio.result), (Stage.prepare, null));
    expect(find.textContaining('rien à imprimer'), findsOneWidget);
    await studio.undo();
    await studio.selectAll();
    await studio.edit('move', {
      'delta': [130, 0, 0],
    });
    await studio.select({}); // the message has a cross too
    await phone.wait();
    expect(find.text('Un objet dépasse du plateau.'), findsOneWidget);
    await tester.tap(find.text('Découper'));
    await phone.wait(1200);
    await phone.shoot('56-outside');
    expect(find.byType(SnackBar), findsOneWidget);
    expect((studio.stage, studio.result), (Stage.prepare, null));

    await studio.edit('move', {
      'delta': [-130, 0, 0],
    });
    await studio.edit('scale', {
      'by': [8, 8, 8],
    });
    await studio.engine.call('config.set', {
      'type': 'print',
      'values': {'layer_height': 0.08}, // long enough to be stopped on a fast computer
    });
    await tester.tap(find.text('Découper'));
    await phone.until(() => studio.slicing && studio.percent > 0);
    await phone.shoot('57-slicing');
    studio.cancelSlicing();
    await phone.idle();
    expect((studio.stage, studio.result, studio.slicing), (Stage.prepare, null, false));
    await phone.stop();
  }, skip: noEngine != false);
}
