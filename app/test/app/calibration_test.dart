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
      await phone.tap('Calibrer');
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
    await phone.type('Hauteur', '14,7');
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
    await phone.back();

    // The same test, drawn on the plate.
    await open('. Avance de pression');
    await phone.tap('Motif');
    expect(find.text('Pour l’objet déjà créé : tour, de 0 à 0,1.'), findsOneWidget);
    await phone.shoot('98-pressure-pattern');
    await phone.tap('Créer l’objet');
    await phone.until(() => phone.studio.scene.calibration?['way'] == 'pattern');
    await phone.idle();
    await phone.tap('Découper');
    await phone.until(() => phone.studio.result != null);
    await phone.idle();
    await phone.shoot('99-pattern-sliced');
    await phone.back();
    await phone.tap('Résultat');
    await phone.type('Valeur lue', '0,041');
    await phone.tap(find.textContaining('sur 0,04'));
    await phone.idle();
    expect(await setting('pressure_advance'), '0.04');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('tuning a filament does not lose the changes of another one', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await studio.addFilament();
    await studio.setFilaments([studio.presets.filaments.first, studio.presets.filaments.last.copyWith(preset: 'Elegoo PETG @EC2')]);
    await studio.engine.call('config.set', {
      'type': 'filament',
      'slot': 0,
      'values': {
        'nozzle_temperature': ['222'],
      },
    });
    await studio.refreshPresets();
    await phone.wait();
    await phone.tap(find.byTooltip('Menu'));
    await phone.tap('Calibrer');
    await phone.tap(find.textContaining('. Rétraction'));
    await phone.tap('Elegoo PETG');
    await phone.tap('Créer l’objet');
    await phone.until(() => studio.scene.calibration != null);
    await phone.idle();
    await phone.tap('Résultat');
    await phone.type('Hauteur', '6');
    final apply = find.textContaining('Régler Elegoo PETG sur 0,5');
    await phone.tap(apply);
    expect(find.text('Enregistrer vos réglages ?'), findsOneWidget);
    await phone.tapAt(const Offset(200, 40)); // stays
    expect([for (final f in studio.presets.filaments) f.dirty], [true, false]);
    await phone.tap(apply);
    await phone.tap('Abandonner');
    expect([for (final f in studio.presets.filaments) f.dirty], [false, true]);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('the printer is tuned with test prints', (tester) async {
    final phone = await Phone.ready(tester, folder);
    Future<ConfigValues> settings(String type) async => ConfigValues(await phone.studio.engine.call('config', {'type': type}) as Json);
    Future<void> open(String test) async {
      await phone.tap(find.byTooltip('Menu'));
      await phone.tap('Calibrer');
      await phone.scrollTo(find.text(test));
      await phone.shoot('100-calibration-printer');
      await phone.tap(test);
      await phone.idle();
    }

    Future<void> make(String kind) async {
      await phone.scrollTo(find.text('Créer l’objet'));
      await phone.tap('Créer l’objet');
      await phone.until(() => phone.studio.scene.calibration?['kind'] == kind);
      await phone.idle();
    }

    await open('Vibrations');
    await phone.tap('Autres fréquences en Y');
    await phone.type('Y à', '80');
    await phone.shoot('101-frequency');
    await make('frequency');
    expect(
      [
        for (final key in ['shaper', 'end', 'endY']) phone.studio.scene.calibration![key],
      ],
      ['MZV', 110, 80],
    );
    await phone.shoot('102-frequency-tower');
    await phone.tap('Découper');
    await phone.until(() => phone.studio.result != null);
    await phone.idle();
    await phone.back();
    await phone.tap('Résultat');
    await phone.scrollTo(find.text('En X'));
    await phone.type('En X', '30');
    await phone.type('En Y', '30');
    await phone.scrollTo(find.textContaining('sur X 62,5 Hz, Y 47,5 Hz'));
    await phone.shoot('103-frequency-result');
    await phone.tap(find.textContaining('sur X 62,5 Hz, Y 47,5 Hz'));
    await phone.idle();
    final printer = await settings('printer');
    expect(
      [
        for (final key in ['input_shaping_emit', 'input_shaping_type', 'input_shaping_freq_x', 'input_shaping_freq_y']) printer.text(key),
      ],
      ['1', 'MZV', '62.5', '47.5'],
    );

    // It goes on from there.
    await open('Amortissement');
    expect(find.text('62,5'), findsOneWidget);
    expect(find.text('47,5'), findsOneWidget);
    await phone.shoot('104-damping');
    await make('damping');
    expect(
      [
        for (final key in ['x', 'y']) phone.studio.scene.calibration![key],
      ],
      [62.5, 47.5],
    );

    await open('Angles');
    await phone.type('À', '30');
    expect(find.textContaining('risquent de se décaler'), findsOneWidget);
    await phone.tap('Tour en dents');
    await phone.shoot('105-cornering');
    await make('cornering');
    await phone.tap('Résultat');
    await phone.scrollTo(find.text('Hauteur'));
    await phone.type('Hauteur', '40');
    await phone.scrollTo(find.textContaining('sur 12,6 mm/s'));
    await phone.tap(find.textContaining('sur 12,6 mm/s'));
    await phone.idle();
    expect((await settings('print')).text('outer_wall_jerk'), '12.6');
    expect((await settings('printer')).text('machine_max_jerk_x'), '12.6');

    await open('Fines rides (VFA)');
    await phone.shoot('106-vfa');
    await make('vfa');
    await phone.tap('Résultat');
    await phone.scrollTo(find.text('Début'));
    await phone.type('Début', '21');
    await phone.type('Fin', '34');
    await phone.scrollTo(find.textContaining('Éviter de 70 à 110 mm/s'));
    await phone.shoot('107-vfa-result');
    await phone.tap(find.textContaining('Éviter de 70 à 110 mm/s'));
    await phone.idle();
    expect((await settings('printer')).text('max_resonance_avoidance_speed'), '110');
    await phone.stop();
  }, skip: noEngine != false);
}
