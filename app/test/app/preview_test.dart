import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/preview_view.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('walks through the layers and exports the G-code', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    phone.device.picked = [(path: '${Directory.current.parent.path}/test/fixtures/tshape.stl', name: 'Pièce en T.stl')];
    await phone.tap('Ajouter');
    await phone.tap('Un fichier du téléphone');
    expect(studio.projectName, 'Pièce en T');
    await phone.tap(Icons.close);
    await phone.tap('Découper');
    expect(studio.stage, Stage.preview);
    LayerSlider slider() => tester.widget(find.byType(LayerSlider));
    final layers = studio.result!.layers;
    await phone.shoot('50-preview');

    final side = tester.getRect(find.byType(LayerSlider));
    await phone.drag(side.topCenter + const Offset(0, 62), side.center + const Offset(0, -20));
    expect(slider().model.high, inInclusiveRange(layers ~/ 3, layers * 3 ~/ 4));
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
    await phone.tap('Aperçu');
    expect(find.text('Redécouper'), findsOneWidget);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('says why it cannot slice, and stops on demand', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.tap('Ajouter');
    await phone.tap('Cube');
    await studio.edit('move', {
      'delta': [130, 0, 0],
    });
    await phone.tap(Icons.close);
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
      'factor': [8, 8, 8],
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
