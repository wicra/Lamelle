import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/printers.dart';

import '../fake_centauri.dart';
import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('adds a printer, sends the G-code and follows the print', (tester) async {
    final printer = FakeCentauri();
    try {
      await printer.open(mqttPort: 1883, webPort: 80, searchPort: 52700);
    } on SocketException catch (e) {
      return markTestSkipped('Needs the ports of a printer: $e');
    }
    addTearDown(printer.close);
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.tap('Ajouter');
    await phone.tap('Cube');
    await phone.tap(Icons.close);
    await phone.tap(find.byTooltip('Ajouter un filament'));
    await studio.edit('object.config', {'object': studio.scene.objects.single.id, 'key': 'sparse_infill_filament_id', 'value': 2});
    await phone.tap('Découper');
    await phone.tap('Imprimer');
    await phone.shoot('60-no-printer');
    await phone.tap('Ajouter une imprimante');
    await phone.type('Adresse', '127.0.0.1');
    await phone.type('Code d’accès', 'faux');
    await phone.shoot('61-add-printer');
    await tester.tap(find.text('Enregistrer'));
    await phone.until(() => find.text('Connexion impossible').evaluate().isNotEmpty);
    await phone.shoot('62-refused');
    await phone.tap('Corriger');
    await phone.type('Code d’accès', 'secret');
    await phone.type('Nom', 'Atelier');
    await tester.tap(find.text('Enregistrer'));
    await phone.until(() => find.text('Imprimer').evaluate().isNotEmpty);
    expect(studio.savedPrinters.single.name, 'Atelier');

    await phone.tap('Imprimer');
    await phone.shoot('63-print');
    await phone.tap(find.byType(CheckboxListTile));
    printer.status = 1;
    await phone.tap(find.text('Envoyer et imprimer'));
    await phone.until(() => printer.commands.any((c) => c['method'] == 1020));
    expect(printer.pieces, isNotEmpty);
    expect(printer.commands.lastWhere((c) => c['method'] == 1020)['params'].toString(), contains('slot_map'));
    printer.status = 2;
    await phone.until(() => find.text('42 %').evaluate().isNotEmpty);
    await phone.shoot('64-monitor');
    await phone.tap('Pause');
    await phone.tap('Arrêter');
    await phone.shoot('65-stop');
    await phone.tap(find.widgetWithText(TextButton, 'Arrêter'));
    expect(printer.commands.map((c) => c['method']), containsAll([1021, 1022]));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('shares the plate and tells who made what', (tester) async {
    final phone = await Phone.ready(tester, folder);
    await phone.tap('Ajouter');
    await phone.tap('Anneau');
    await phone.tap(Icons.close);
    for (final (action, end) in [('Partager en 3MF', '.3mf'), ('Partager en STL', '.stl')]) {
      await phone.tap(Icons.more_vert);
      await phone.tap(action);
      expect(phone.device.shared.last.$1, endsWith(end));
      expect(phone.device.shared.last.$2.length, greaterThan(1000));
    }
    await phone.tap(Icons.more_vert);
    await phone.tap('À propos');
    await phone.shoot('66-about');
    await phone.back();
    await phone.tap('Centauri 2');
    await phone.shoot('67-printer-sheet');
    await phone.stop();
  }, skip: noEngine != false);
}
