import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/studio.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('paints supports, then the parts and settings of an object', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.tap('Ajouter');
    await phone.tap('Sphère');
    await phone.tap('Peindre');
    await phone.shoot('21-paint-choice');
    await phone.tap('Couleurs');
    await phone.tap(find.byTooltip('Ajouter un filament'));
    expect(studio.presets.filaments, hasLength(2));
    await phone.tap('Pinceau');
    await phone.drag(phone.at(122, 128, 17), phone.at(134, 128, 17));
    await phone.shoot('22-paint-color');
    await phone.tap('Terminé');
    expect(studio.painting, isNull);
    expect(studio.scene.objects.single.volumes.single.painted, {'color'});
    expect(studio.scene.tower, isTrue);
    await phone.shoot('23-painted');

    await phone.tap('Peindre');
    await phone.tap('Supports');
    await phone.tap('Peindre à 45°');
    await phone.tap('Terminé');
    expect(studio.scene.objects.single.volumes.single.painted, {'color', 'support'});

    await phone.scrollTo('Réglages', within: find.byType(Scrollable).last, by: 60);
    await phone.tap('Réglages');
    await phone.shoot('24-object');
    await phone.tap(find.byTooltip('Ajouter'));
    await phone.shoot('25-add-part');
    await phone.tap('Zone de réglages (cube)');
    expect(studio.scene.objects.single.volumes, hasLength(2));
    await phone.tap(find.text('Zone de réglages').first);
    await phone.shoot('26-part');
    await phone.scrollTo('Réglages de cette zone');
    await phone.tap('Réglages de cette zone');
    await phone.tap('Solidité');
    await phone.type('Nombre de parois', '5');
    expect(studio.scene.objects.single.volumes.last.config['wall_loops'], '5');
    await phone.shoot('27-part-settings');
    expect(studio.tool, Tool.none);
    await phone.stop();
  }, skip: noEngine != false);
}
