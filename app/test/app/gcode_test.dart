import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/printers.dart';
import 'package:slicer_mobile/state/studio.dart';

import '../fake_home_assistant.dart';
import '../support.dart';

/// What Cura says of itself, and nothing about the printer nor the filament.
String unknownFile({int layers = 5, int lines = 40}) => [
  ';FLAVOR:Marlin',
  ';Generated with Cura_SteamEngine 5.9.0',
  'G28',
  'G90',
  'M83',
  for (var i = 0; i < layers; i++) ...[
    ';LAYER:$i',
    'G0 X100 Y100 Z${(.2 * (i + 1)).toStringAsFixed(2)} F9000',
    ';TYPE:WALL-OUTER',
    for (var n = 0; n < lines; n++) 'G1 X${n.isEven ? 120 : 100} Y${(100 + n * 20 / lines).toStringAsFixed(3)} E0.68 F1800',
  ],
  '',
].join('\n');

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // the stand-in is a real server
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  final fixtures = '${Directory.current.path}/test/fixtures';
  List<String> kept() => [
    for (final f in Directory('${folder.path}/data/gcode').listSync())
      if (f.path.endsWith('.gcode')) f.path,
  ];
  File write(String name, String text) => File('${folder.path}/$name')..writeAsStringSync(text);

  testWidgets('opens a G-code, shows its layers and sends it as it is', (tester) async {
    final home = FakeHomeAssistant();
    await home.open();
    addTearDown(home.close);
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await studio.savePrinters([SavedPrinter(kind: PrinterKind.homeAssistant, name: 'Atelier', host: home.url, code: 'refresh', serial: 'entry1')]);

    // Made here, as on the desktop.
    await phone.tap(find.byTooltip('Ajouter un filament'));
    await studio.addShape('cube', 'Cube');
    await studio.edit('object.config', {'object': studio.scene.objects.single.id, 'key': 'sparse_infill_filament_id', 'value': 2});
    await studio.select({});
    await phone.wait();
    await phone.tap('Découper');
    final made = studio.result!, layers = studio.preview!.layers;
    await phone.tap(find.byTooltip('Enregistrer le G-code'));
    final (_, bytes) = phone.device.shared.last;
    final file = File('${folder.path}/vase.gco')..writeAsBytesSync(bytes);
    await studio.newProject();
    await studio.setFilaments([studio.presets.filaments.first]);
    await phone.wait();

    phone.device.picked = [(path: file.path, name: 'vase.gco')];
    await phone.tap('Ouvrir un fichier');
    expect((studio.stage, studio.scene.plates.single.file!.name), (Stage.preview, 'vase.gcode'));
    final read = studio.result!;
    expect((read.layers, read.filamentChanges, read.bytes), (made.layers, made.filamentChanges, made.bytes));
    expect(read.grams, closeTo(made.grams, .02));
    expect(studio.preview!.layers, layers);
    expect((read.origin!.printer, read.origin!.nozzle), ('Elegoo Centauri 2', .4));
    expect(read.origin!.producer, startsWith('ElegooSlicer'));
    // Both colours are those of the file, though the project has only one filament.
    expect((studio.presets.filaments.length, studio.printedWith.length), (1, 2));
    expect(find.byTooltip('Pause ou changement à cette couche'), findsNothing);
    await phone.shoot('110-gcode-preview');
    await phone.tap(find.textContaining('durée'));
    expect(find.textContaining('Fait avec ElegooSlicer'), findsOneWidget);
    await phone.shoot('111-gcode-details');
    await phone.back();

    // The plate has nothing to set nor to slice.
    await phone.tap('Plateau');
    expect(find.text('Découper'), findsNothing);
    expect(find.textContaining('pour Centauri 2'), findsOneWidget);
    expect(find.textContaining('Ce fichier est fait pour'), findsNothing);
    await phone.shoot('112-gcode-plate');
    await phone.tap('Aperçu');
    await phone.tap('Imprimer');
    await phone.until(() => find.text('A4').evaluate().isNotEmpty);
    expect(find.text('Il convient à cette imprimante'), findsNothing);
    await phone.tap(find.widgetWithText(CheckboxListTile, 'Le plateau de l’imprimante est vide'));
    await phone.shoot('113-gcode-print');
    await phone.show(find.text('Envoyer et imprimer'));
    await tester.tap(find.text('Envoyer et imprimer'));
    await phone.until(() => home.calls.any((c) => c['service'] == 'start_print'));
    expect('${home.calls.last['service_data']}', contains('filename: vase.gcode'));
    expect('${home.calls.last['service_data']}', allOf(contains('{t: 0, tray: '), contains('{t: 1, tray: ')));
    await phone.back();
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('has a plate of its own, which is there again at the next start', (tester) async {
    var phone = await Phone.ready(tester, folder);
    var studio = phone.studio;
    phone.device.picked = [(path: '$fixtures/tour.gcode', name: 'tour.gcode')];
    await phone.tap('Ouvrir un fichier');
    expect((studio.scene.plates.length, studio.result!.layers), (1, 10));
    expect(kept(), hasLength(1));

    // Undone, and done again: its layers are on the screen without another reading.
    await phone.back();
    await phone.tap(find.byTooltip('Annuler'));
    expect((studio.scene.isBlank, studio.result), (true, null));
    await phone.tap(find.byTooltip('Rétablir'));
    expect(studio.result!.layers, 10);
    await phone.shoot('114-gcode-again');

    // What comes next goes beside it.
    await phone.tap('Ajouter');
    await phone.scrollTo('Cube');
    await phone.tap('Cube');
    expect(find.text('Placé sur un autre plateau : le précédent contient un G-code.'), findsOneWidget);
    expect([for (final p in studio.scene.plates) (p.objects, p.file?.name)], [(0, 'tour.gcode'), (1, null)]);
    await studio.select({});
    await phone.wait();
    await phone.tap(Icons.more_vert);
    await phone.tap('Plateaux');
    await phone.shoot('115-gcode-plates');
    await phone.tap(find.byTooltip('Actions sur tour.gcode'));
    expect(find.text('Réglages du plateau'), findsNothing);
    await phone.tap('Dupliquer');
    expect([for (final p in studio.scene.plates) p.file?.name], ['tour.gcode', 'tour.gcode', null]);
    await phone.stop();

    phone = await Phone.start(tester, folder);
    studio = phone.studio;
    expect([for (final p in studio.scene.plates) (p.objects, p.file?.name)], [(0, 'tour.gcode'), (0, 'tour.gcode'), (1, null)]);
    expect((studio.scene.plate, studio.result!.layers), (1, 10));
    expect(studio.scene.undo, isNull);
    expect(kept(), hasLength(1));
    await phone.wait(600);
    await phone.shoot('116-gcode-next-start');

    // Taken away: the file goes too, at the next start at the latest.
    await phone.tap('Retirer');
    expect(find.text('« tour.gcode » est retiré.'), findsOneWidget);
    await phone.tap('Annuler');
    expect(studio.scene.plates, hasLength(3));
    await phone.tap('Retirer');
    await studio.plates.delete(0);
    expect([for (final p in studio.scene.plates) (p.objects, p.file?.name)], [(1, null)]);
    await phone.stop();
    phone = await Phone.start(tester, folder);
    expect(phone.studio.scene.objects.single.name, 'Cube');
    expect(kept(), isEmpty);

    // Alone, then lost: the app says so and starts all the same.
    await phone.studio.newProject();
    await phone.wait();
    phone.device.picked = [(path: '$fixtures/tour.gcode', name: 'tour.gcode')];
    await phone.tap('Ouvrir un fichier');
    await phone.stop();
    for (final file in Directory('${folder.path}/data/gcode').listSync()) {
      file.deleteSync();
    }
    phone = await Phone.start(tester, folder);
    expect(phone.studio.scene.isBlank, isTrue);
    await phone.until(() => find.textContaining('n’a pas pu être rouvert').evaluate().isNotEmpty);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('asks before it prints what may be for another printer', (tester) async {
    final home = FakeHomeAssistant();
    await home.open();
    addTearDown(home.close);
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await studio.savePrinters([SavedPrinter(kind: PrinterKind.homeAssistant, name: 'Atelier', host: home.url, code: 'refresh', serial: 'entry1')]);
    final other = File('$fixtures/tour.gcode').readAsStringSync().replaceAll('Elegoo Centauri 2', 'Bambu Lab X1 Carbon');
    for (final (name, text, doubt) in [
      ('inconnu.gcode', unknownFile(), 'Ce fichier ne dit pas pour quelle imprimante il est fait.'),
      ('autre.gcode', other, 'Ce fichier est fait pour Bambu Lab X1 Carbon, pas pour Centauri 2.'),
      (
        'buse.gcode',
        other.replaceAll('Bambu Lab X1 Carbon', 'Elegoo Centauri 2').replaceAll('nozzle_diameter = 0.4', 'nozzle_diameter = 0.6'),
        'Ce fichier est fait pour une buse de 0,6 mm, pas de 0,4 mm.',
      ),
    ]) {
      await studio.newProject();
      phone.device.picked = [(path: write(name, text).path, name: name)];
      await phone.wait();
      await phone.tap('Ouvrir un fichier');
      await phone.tap('Plateau');
      expect(find.text(doubt), findsOneWidget);
      await phone.shoot('117-$name');
      await phone.tap('Aperçu');
      await phone.tap('Imprimer');
      await phone.until(() => find.text('A4').evaluate().isNotEmpty);
      expect(find.text(doubt), findsOneWidget);
      final send = find.widgetWithText(FilledButton, 'Envoyer et imprimer', skipOffstage: false);
      await phone.scrollTo('Le plateau de l’imprimante est vide');
      await phone.tap(find.widgetWithText(CheckboxListTile, 'Le plateau de l’imprimante est vide'));
      expect(tester.widget<FilledButton>(send).enabled, isFalse);
      await phone.show(find.text('Il convient à cette imprimante'));
      await phone.shoot('118-$name');
      await phone.tap(find.widgetWithText(CheckboxListTile, 'Il convient à cette imprimante'));
      expect(tester.widget<FilledButton>(send).enabled, isTrue);
      Navigator.of(tester.element(send)).pop();
      await phone.wait();
    }
    expect(home.calls.where((c) => c['service'] != null), isEmpty);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('opens those of an archive, and says why it cannot open others', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    List<(int, String?)> plates() => [for (final p in studio.scene.plates) (p.objects, p.file?.name)];

    // Two plates that were sliced, without their models.
    phone.device.picked = [(path: '$fixtures/deux-plateaux.gcode.3mf', name: 'Boite.gcode.3mf')];
    await phone.tap('Ouvrir un fichier');
    expect(find.text('G-code, déjà découpé'), findsNWidgets(2));
    await phone.shoot('119-gcode-choice');
    await phone.tap('Socle');
    expect(plates(), [(0, 'Boite.gcode')]);
    expect((studio.result!.layers, studio.result!.origin!.filaments.single.type), (5, 'PETG'));
    await studio.newProject();
    await phone.wait();
    await phone.tap('Ouvrir un fichier');
    await phone.tap('Ouvrir les 2 plateaux');
    expect(plates(), [(0, 'Boite plateau 1.gcode'), (0, 'Boite Socle.gcode')]);
    // Both are undone together.
    await phone.back();
    await phone.tap(find.byTooltip('Annuler'));
    expect(plates(), [(0, null)]);

    // A download with a model and a G-code.
    phone.device.picked = [(path: '$fixtures/modele-et-gcode.zip', name: 'Tour.zip')];
    await phone.tap('Ouvrir un fichier');
    expect(find.text('Que faut-il ouvrir ?'), findsOneWidget);
    await phone.shoot('120-gcode-archive');
    await phone.tap('Tout ajouter');
    expect(plates(), [(1, null), (0, 'tour.gcode')]);

    // Known by what is in it, whatever its name.
    await studio.newProject();
    phone.device.picked = [(path: '$fixtures/tour.gcode', name: 'Impression du salon')];
    await phone.wait();
    await phone.tap('Ouvrir un fichier');
    expect(plates(), [(0, 'Impression du salon.gcode')]);
    await studio.newProject();
    await phone.wait();
    for (final (name, text, said) in [
      ('binaire.bgcode', 'GCDE\u0001\u0000', 'format binaire de Prusa'),
      ('vide.gcode', 'G28\nM104 S200\nG1 X10 Y10\n', 'n’imprime rien'),
    ]) {
      phone.device.picked = [(path: write(name, text).path, name: name)];
      await phone.tap('Ouvrir un fichier');
      expect(find.textContaining(said), findsOneWidget);
      expect(studio.scene.isBlank, isTrue);
    }

    // Long to read, and stopped.
    final long = write('long.gcode', unknownFile(layers: 900, lines: 600));
    phone.device.picked = [(path: long.path, name: 'long.gcode')];
    await tester.tap(find.text('Ouvrir un fichier'));
    await phone.until(() => studio.reading != null && studio.percent > 0);
    expect(find.text('Lecture du G-code'), findsOneWidget);
    await phone.tap('Annuler');
    expect((studio.scene.isBlank, studio.stage, studio.slicing), (true, Stage.prepare, false));
    await phone.stop();
  }, skip: noEngine != false);
}
