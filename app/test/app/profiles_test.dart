import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/engine/engine.dart';
import 'package:slicer_mobile/engine/models.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  Future<void> name(Phone phone, String text, String button) async {
    await phone.tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), text);
    await phone.tap(button);
  }

  testWidgets('the profiles of the desktop: brought, used, renamed, shared, deleted', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    Future<String> setting(String type, String key) async =>
        ConfigValues(await studio.engine.call('config', {'type': type, if (type == 'filament') 'slot': 0}) as Json).text(key);

    await phone.tap(find.byTooltip('Menu'));
    await phone.tap('Mes profils');
    await phone.shoot('110-no-profile');
    phone.device.picked = [(path: '${Directory.current.path}/test/fixtures/profils-du-pc.zip', name: 'profils-du-pc.zip')];
    await phone.tap('Importer des profils');
    expect(find.text('Parois solides'), findsOneWidget);
    expect(find.textContaining('« Autre marque » part de « 0.20mm Standard @Autre »'), findsOneWidget);
    await phone.shoot('111-profiles');

    await phone.tap('Parois solides');
    await phone.shoot('112-profile-actions');
    await phone.tap('Utiliser');
    expect((studio.presets.print, await setting('print', 'wall_loops')), ('Parois solides', '5'));
    await phone.tap('PLA atelier');
    await phone.tap('Utiliser');
    expect((studio.presets.filaments.single.label, await setting('filament', 'nozzle_temperature')), ('PLA atelier', '217'));
    // With two of them, it asks which one.
    await studio.addFilament();
    await studio.setFilaments([
      for (final (i, f) in studio.presets.filaments.indexed) f.copyWith(preset: ['Elegoo PLA @EC2', 'Elegoo PETG @EC2'][i]),
    ]);
    await phone.wait();
    await phone.tap('PLA atelier');
    await phone.tap('Utiliser');
    expect(find.text('À la place de quel filament ?'), findsOneWidget);
    await phone.tap(find.text('Elegoo PETG'));
    expect(find.text('À la place de quel filament ?'), findsNothing);
    expect([for (final f in studio.presets.filaments) f.label], ['Elegoo PLA', 'PLA atelier']);
    await studio.setFilaments([studio.presets.filaments.last]);
    await phone.wait();

    // Asks before it replaces those that exist.
    await phone.tap('Importer des profils');
    expect(find.text('Remplacer vos profils ?'), findsOneWidget);
    await phone.tap('Garder les miens');

    await phone.tap('Parois solides');
    await phone.tap('Renommer');
    await name(phone, 'Costaud', 'Renommer');
    expect(studio.presets.print, 'Costaud');
    await phone.tap('Costaud');
    await phone.tap('Partager');
    final (file, bytes) = phone.device.shared.single;
    final shared = jsonDecode(utf8.decode(bytes)) as Map;
    expect((file, shared['name'], shared['wall_loops']), ('Costaud.json', 'Costaud', '5'));

    await phone.tap(find.byTooltip('Tous les profils'));
    await phone.tap('Tout enregistrer dans un fichier');
    expect(phone.device.shared.last.$1, 'Mes profils.zip');

    await phone.tap('PLA atelier');
    await phone.tap('Supprimer');
    await phone.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Supprimer')));
    expect(find.text('PLA atelier'), findsNothing);
    expect(studio.presets.filaments.single.label, 'Elegoo PLA');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('changes are never lost without a question', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    Future<String> walls() async => ConfigValues(await studio.engine.call('config', {'type': 'print'}) as Json).text('wall_loops');
    Future<void> change(String type, Json values) async {
      await studio.engine.call('config.set', {'type': type, 'values': values});
      await studio.refreshPresets();
    }

    await phone.tap(find.byTooltip('Réglages d’impression'));
    await change('print', {'wall_loops': 6, 'enable_support': true});
    await phone.wait();
    await phone.tap('Soigné');
    await phone.shoot('113-keep');
    expect(find.textContaining('Vous avez changé « Standard » :'), findsOneWidget);
    // Beside the question: nothing happens.
    await phone.tapAt(const Offset(10, 60));
    expect(studio.presets.printLabel, '0.20mm Standard');
    await phone.tap('Soigné');
    await phone.tap('Garder');
    expect((studio.presets.printLabel, studio.presets.printDirty, await walls()), ('0.16mm Optimal', true, '6'));
    await phone.tap('Fin');
    await phone.tap('Abandonner');
    expect((studio.presets.printLabel, studio.presets.printDirty, await walls()), ('0.12mm Fine', false, '3'));

    // A profile of the user is saved again in one touch.
    await change('print', {'wall_loops': 4});
    await phone.wait();
    await phone.tap('Enregistrer sous…');
    await name(phone, 'Fin et solide', 'Enregistrer');
    await change('print', {'wall_loops': 5});
    await phone.wait();
    await phone.shoot('114-own-profile');
    await phone.tap('Enregistrer');
    expect((studio.presets.print, studio.presets.printDirty, await walls()), ('Fin et solide', false, '5'));
    // Another name that is taken.
    await change('print', {'wall_loops': 3});
    await phone.wait();
    await phone.tap(find.byTooltip('Enregistrer sous un autre nom'));
    await name(phone, 'Fin et solide', 'Enregistrer');
    expect(find.textContaining('porte déjà ce nom'), findsOneWidget);
    await phone.tap('Annuler');
    expect(studio.presets.printDirty, isTrue);
    await phone.back();

    // The engine only keeps the changes of one filament.
    await studio.addFilament();
    await studio.setFilaments([studio.presets.filaments.first, studio.presets.filaments.last.copyWith(preset: 'Elegoo PETG @EC2')]);
    await change('filament', {
      'nozzle_temperature': ['222'],
    });
    await phone.wait();
    await phone.tap('PETG');
    await phone.tap('Températures, débit, ventilation…');
    expect(find.text('Enregistrer vos réglages ?'), findsOneWidget);
    expect(find.textContaining('Température de la buse'), findsOneWidget);
    await phone.shoot('115-filament-changes');
    await phone.tap('Enregistrer');
    await name(phone, 'PLA chaud', 'Enregistrer');
    expect(studio.presets.filaments.first.label, 'PLA chaud');
    await phone.back();
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('own printers are offered with the others', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await studio.engine.call('config.set', {
      'type': 'printer',
      'values': {'machine_start_gcode': 'G28'},
    });
    await studio.savePreset('printer', 'Atelier');
    await phone.wait();
    await phone.tap('Centauri 2');
    await phone.tap('Changer');
    await phone.shoot('116-own-printer');
    await phone.scrollTo('Neptune 4 Pro');
    await phone.tap('Neptune 4 Pro');
    await phone.tap('0,4 mm');
    expect(studio.presets.printerModel, 'Elegoo Neptune 4 Pro');
    await phone.tap('Neptune 4 Pro');
    await phone.tap('Changer');
    await phone.tap('Atelier');
    expect((studio.presets.printer, studio.presets.printerModel), ('Atelier', 'Elegoo Centauri 2'));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('an archive of models: only those wanted', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    phone.device.picked = [(path: '${Directory.current.path}/test/fixtures/telechargement.zip', name: 'Boite.zip')];
    await phone.tap('Ouvrir un fichier');
    await phone.shoot('117-archive');
    await phone.tap('couvercle.stl');
    await phone.tap('Ajouter (1)');
    expect([for (final o in studio.scene.objects) o.name], ['cube']);

    // A project renamed by the web browser is still a project.
    await studio.saveProject('Boîte');
    final renamed = await File(studio.savedProjects.single.path).copy('${folder.path}/projet.zip');
    await studio.newProject();
    phone.device.given.add((path: renamed.path, name: 'projet.3mf.zip'));
    await phone.until(() => studio.scene.objects.isNotEmpty);
    expect((studio.scene.objects.single.name, studio.projectName), ('cube', 'projet'));

    // Without its name, or with another one: what it holds decides.
    await studio.newProject();
    for (final (file, name) in [('cube-30mm.stl', 'document'), ('telechargement.zip', 'piece.bin')]) {
      phone.device.given.add((path: '${Directory.current.path}/test/fixtures/$file', name: name));
    }
    await phone.until(() => find.text('Quels modèles ajouter ?').evaluate().isNotEmpty);
    await phone.tap('Tout ajouter');
    expect([for (final o in studio.scene.objects) o.name], ['document', 'cube', 'couvercle']);

    // What it cannot open is said.
    final other = await File('${folder.path}/facture.pdf').writeAsString('%PDF-1.7');
    phone.device.given.add((path: other.path, name: 'facture.pdf'));
    await phone.until(() => find.textContaining('« facture.pdf » : format inconnu').evaluate().isNotEmpty);
    await phone.stop();
  }, skip: noEngine != false);
}
