import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/engine/engine.dart';
import 'package:slicer_mobile/engine/models.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('a filament is tuned with test prints', (tester) async {
    final phone = await Phone.ready(tester, folder);
    Future<dynamic> setting(String key) async => ConfigValues(await phone.studio.engine.call('config', {'type': 'filament', 'slot': 0}) as Json).text(key);
    Future<void> open(String test) async {
      await phone.tap(find.byTooltip('Menu'));
      await phone.tap('Calibrer un filament');
      await phone.shoot('90-calibration');
      await phone.tap(find.textContaining(test));
    }

    await open('. Température');
    expect(find.textContaining('Revenez ici'), findsOneWidget);
    await phone.shoot('91-temperature');
    await phone.tap('Créer l’objet');
    await phone.until(() => phone.studio.scene.calibration != null);
    expect(phone.studio.scene.instances.single.max[2], closeTo(90, .1));
    await phone.idle();
    await phone.shoot('92-tower');
    await phone.tap('Découper');
    await phone.until(() => phone.studio.result != null);
    await phone.idle();
    await phone.shoot('93-tower-sliced');
    await phone.back();

    // Printed. The result is read from the plate.
    await phone.tap('Résultat');
    await phone.tap('205 °C');
    await phone.shoot('94-temperature-result');
    await phone.tap(find.textContaining('sur 205 °C'));
    await phone.until(() => phone.studio.presets.filaments.first.dirty);
    expect(await setting('nozzle_temperature'), '205');
    expect(await setting('nozzle_temperature_initial_layer'), '205');

    await open('. Avance de pression');
    await phone.tap('Créer l’objet');
    await phone.until(() => phone.studio.scene.calibration?['kind'] == 'pressure');
    await phone.idle();
    await phone.tap('Résultat');
    await phone.type('Hauteur mesurée', '14,7');
    await phone.shoot('95-pressure-result');
    await phone.tap(find.textContaining('sur 0,028'));
    await phone.idle();
    expect(await setting('pressure_advance'), '0.028');
    expect(await setting('enable_pressure_advance'), '1');

    await open('. Débit');
    await phone.tap('Créer l’objet');
    await phone.until(() => phone.studio.scene.calibration?['kind'] == 'flow');
    await phone.idle();
    await phone.shoot('96-flow');
    await phone.tap('Résultat');
    await phone.shoot('97-flow-result');
    await phone.stop();
  }, skip: noEngine != false);
}
