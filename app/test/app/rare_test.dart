import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/printers.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/projects_view.dart';

import '../fake_centauri.dart';
import '../support.dart';

/// What happens once in a while: it has to be as clear as the rest.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // the stand-in is a real server
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('a file that does not say what it needs, and a place without a spool', (tester) async {
    final printer = FakeCentauri();
    try {
      await printer.open(mqttPort: 1883, webPort: 80, searchPort: 52700, videoPort: 8080);
    } on SocketException catch (e) {
      markTestSkipped('Needs the ports of a printer: $e');
      return;
    }
    addTearDown(printer.close);
    final phone = await Phone.ready(tester, folder);
    await phone.studio.savePrinters([const SavedPrinter(kind: PrinterKind.centauri2, name: 'Atelier', host: '127.0.0.1', code: 'secret', serial: 'SN1')]);
    await phone.tap(Icons.more_vert);
    await phone.tap('Mes imprimantes');
    await phone.tap('Atelier');
    await phone.until(() => find.text('Prête').evaluate().isNotEmpty);
    await phone.tap('Fichiers');
    await phone.until(() => find.textContaining('piece 23').evaluate().isNotEmpty);
    await phone.tap(find.textContaining('piece 23').first);
    await phone.until(() => find.text('Emplacement du filament').evaluate().isNotEmpty);
    final unsaid = find.textContaining('prend les bobines prévues dans le fichier');
    expect(unsaid, findsOneWidget);
    await phone.show(find.text('A4'));
    await phone.tap('A4');
    expect(find.textContaining('avec cette bobine'), findsOneWidget);
    await phone.tap('A4'); // changed their mind
    expect(unsaid, findsOneWidget);
    await phone.tap('A4');
    await phone.shoot('143-any-place');
    await phone.show(find.byType(CheckboxListTile));
    await phone.tap(find.byType(CheckboxListTile));
    await phone.show(find.widgetWithText(FilledButton, 'Imprimer'));
    await phone.tap(find.widgetWithText(FilledButton, 'Imprimer'));
    await phone.until(() => printer.asked(1020).isNotEmpty);
    expect('${printer.asked(1020).single}', allOf(contains('piece 23.gcode'), contains('tray_id: 3')));

    // Back to the plate: a spool that ran out is told before it is sent.
    while (find.text('Ouvrir un fichier').hitTestable().evaluate().isEmpty) {
      await phone.back();
    }
    await phone.add('Cube');
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    await phone.tap('Découper');
    await phone.tap('Imprimer');
    await phone.until(() => find.text('A3').evaluate().isNotEmpty);
    await phone.tap('A3');
    expect(find.text('L’emplacement A3 est vide.'), findsOneWidget);
    await phone.shoot('144-empty-place');
    await phone.tap('A2');
    expect(find.textContaining('A2 contient du PETG'), findsOneWidget);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('every way to add something, and what fell beside the plate', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await studio.select({});
    await phone.wait();
    phone.device.picked = [(path: '${Directory.current.path}/test/fixtures/tour.gcode', name: 'tour.gcode')];
    await phone.tap('Ajouter');
    await phone.tap('Un fichier du téléphone');
    await phone.idle();
    expect([for (final p in studio.scene.plates) p.file?.name], [null, 'tour.gcode']);
    await studio.newProject();
    await phone.add('Cube');
    await studio.select({});
    await phone.wait();

    await phone.tap('Ajouter');
    await phone.tap('Un projet enregistré');
    expect(find.byType(ProjectsPage), findsOneWidget);
    await phone.back();

    await phone.tap('Ajouter');
    await phone.tap('Un texte ou un logo');
    await phone.idle();
    expect(studio.tool, Tool.text);
    await phone.write(find.byType(TextField).hitTestable().first, 'Léa');
    await phone.idle();
    await phone.shoot('145-text-alone');
    while (studio.tool == Tool.text) {
      await phone.back();
    }
    await studio.newProject();
    await phone.wait();

    // Two pieces pushed out: one touch brings them back.
    await phone.add('Cube');
    await studio.select({});
    await phone.add('Cône');
    await studio.selectAll();
    await studio.edit('move', {
      'delta': [400, 0, 0],
    });
    await studio.select({});
    await phone.wait();
    expect(find.text('2 objets dépassent du plateau.'), findsOneWidget);
    await phone.shoot('146-beside');
    await phone.tap('Replacer');
    await phone.idle();
    expect(find.textContaining('dépasse'), findsNothing);
    expect(studio.scene.instances.every((i) => i.inside), isTrue);
    await studio.undo();

    // Once it is locked, nothing there moves by itself.
    await studio.plates.lock(studio.scene.plate, locked: true);
    await phone.wait();
    expect(find.textContaining('dépassent du plateau'), findsOneWidget);
    expect(find.text('Replacer'), findsNothing);
    await phone.stop();
  }, skip: noEngine != false);
}
