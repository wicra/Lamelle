import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/printers.dart';

import '../fake_centauri.dart';
import '../fake_home_assistant.dart';
import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // the stand-ins are real servers
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('adds a printer, sends the G-code and follows the print', (tester) async {
    final printer = FakeCentauri();
    try {
      await printer.open(mqttPort: 1883, webPort: 80, searchPort: 52700, videoPort: 8080);
    } on SocketException catch (e) {
      return markTestSkipped('Needs the ports of a printer: $e');
    }
    addTearDown(printer.close);
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    await phone.tap(find.byTooltip('Ajouter un filament'));
    await studio.edit('object.config', {'object': studio.scene.objects.single.id, 'key': 'sparse_infill_filament_id', 'value': 2});
    await phone.tap('Découper');
    await phone.tap('Imprimer');
    await phone.shoot('60-no-printer');
    await phone.tap('Ajouter une imprimante');
    await phone.shoot('61-add-printer');
    await phone.type('Adresse', '127.0.0.1');
    await phone.type('Code d’accès', 'faux');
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
    await phone.until(() => find.text('A1').evaluate().isNotEmpty);
    await phone.shoot('63-print');
    await phone.tap(find.byType(CheckboxListTile));
    printer.status = 1;
    await phone.tap(find.text('Envoyer et imprimer'));
    await phone.until(() => printer.commands.any((c) => c['method'] == 1020));
    expect(printer.pieces, isNotEmpty);
    expect(printer.commands.lastWhere((c) => c['method'] == 1020)['params'].toString(), contains('slot_map: [{t: 0, canvas_id: 0, tray_id: '));
    printer.status = 2;
    await phone.until(() => find.text('42 %').evaluate().isNotEmpty);
    await phone.shoot('64-monitor');
    await phone.tap('Pause');
    await phone.tap('Arrêter');
    await phone.shoot('65-stop');
    await phone.tap(find.widgetWithText(TextButton, 'Arrêter'));
    expect(printer.commands.map((c) => c['method']), containsAll([1021, 1022]));

    // What else the printer can do.
    printer.status = 2;
    await phone.until(() => find.text('Sport').evaluate().isNotEmpty);
    await phone.tap(find.byTooltip('Éteindre la lumière'));
    await phone.until(() => find.byTooltip('Allumer la lumière').evaluate().isNotEmpty);
    expect(printer.light, 0);
    await phone.show(find.text('Sport'));
    await phone.tap('Sport');
    expect(printer.speed, 2);
    await phone.scrollTo('Voir la caméra', by: -80);
    await phone.tap('Voir la caméra');
    await phone.until(() => find.bySemanticsLabel('Image de la caméra de l’imprimante').evaluate().isNotEmpty);
    await phone.shoot('66-camera');
    await phone.back();

    // Back to the plate: the printer is still followed.
    await phone.back();
    await phone.until(() => find.textContaining('42\u00A0%').evaluate().isNotEmpty);
    await phone.shoot('67-home-live');
    await phone.tap(find.textContaining('42\u00A0%'));
    await phone.until(() => find.textContaining('Utiliser ces').evaluate().isNotEmpty);
    await phone.shoot('68-live-card');
    await phone.tap(find.textContaining('Utiliser ces'));
    expect(studio.presets.filaments.length, greaterThan(1));
    expect(studio.presets.filaments.any((f) => f.type == 'PETG'), true);
    await phone.tap(find.textContaining('42\u00A0%'));
    await phone.tap('Suivre');
    await phone.until(() => find.text('42 %').evaluate().isNotEmpty);
    await phone.back();
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('drives the printer by hand, and prints what it already holds', (tester) async {
    final printer = FakeCentauri();
    try {
      await printer.open(mqttPort: 1883, webPort: 80, searchPort: 52700, videoPort: 8080);
    } on SocketException catch (e) {
      return markTestSkipped('Needs the ports of a printer: $e');
    }
    addTearDown(printer.close);
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await studio.savePrinters([const SavedPrinter(kind: PrinterKind.centauri2, name: 'Atelier', host: '127.0.0.1', code: 'secret', serial: 'SN1')]);
    await phone.tap(Icons.more_vert);
    await phone.tap('Mes imprimantes');
    await phone.tap('Atelier');
    await phone.until(() => find.text('Prête').evaluate().isNotEmpty);
    await phone.shoot('100-follow');

    // The heat.
    await phone.tap('Contrôle');
    await phone.shoot('101-control');
    await phone.tap(find.text('Buse').hitTestable());
    await phone.shoot('102-nozzle');
    await phone.tap(find.textContaining('Chauffer à'));
    await phone.until(() => printer.heat['extruder'] == 210);
    await phone.until(() => find.text('Tout éteindre').evaluate().isNotEmpty);
    await phone.tap('Tout éteindre');
    expect(printer.heat, {'extruder': 0, 'heater_bed': 0});
    await phone.tap(find.byTooltip('Buse à 250 °C, plateau à 70 °C'));
    expect(printer.heat, {'extruder': 250, 'heater_bed': 70});

    // Nothing moves before the user said that the plate is empty, nor before the printer knows where it is.
    Finder inside = find.byType(Scrollable).last;
    await phone.scrollTo('Prise d’origine', within: inside);
    expect(find.byTooltip('Vers la gauche'), findsNothing);
    await phone.tap('Prise d’origine');
    await phone.shoot('103-home');
    await phone.tap('Annuler');
    expect(printer.asked(1026), isEmpty);
    await phone.tap('Prise d’origine');
    await phone.tap('Il est vide');
    await phone.until(() => printer.homed == 'xyz');
    await phone.scrollTo(find.byTooltip('Vers le fond'), within: find.byType(Scrollable).last, by: -80);
    await phone.tap(find.byTooltip('Vers la gauche'));
    await phone.until(() => printer.asked(1027).isNotEmpty);
    expect(printer.at['x'], lessThan(128));
    await phone.shoot('104-moves');

    // The spools.
    inside = find.byType(Scrollable).last;
    await phone.scrollTo(find.text('Bobines'), within: inside);
    await phone.show(find.text('A4'));
    await phone.shoot('105-spools');
    await phone.tap('A4');
    await phone.shoot('106-spool');
    await phone.tap('Charger dans la buse');
    await phone.until(() => printer.asked(2001).isNotEmpty);
    expect((printer.asked(2001).single! as Map)['tray_id'], 3);

    // The upkeep, only when the user agrees.
    await phone.until(() => find.text('Entretien').evaluate().isNotEmpty || find.byType(BottomSheet).evaluate().isEmpty);
    await phone.scrollTo('Mesurer le plateau', within: find.byType(Scrollable).last);
    await phone.tap('Mesurer le plateau');
    await phone.shoot('107-upkeep');
    await phone.tap('Annuler');
    expect(printer.asked(1032), isEmpty);

    // While it prints, only what helps.
    printer.status = 2;
    await phone.until(() => find.textContaining('reviennent quand l’imprimante a fini').evaluate().isNotEmpty);
    expect(find.text('Déplacements'), findsNothing);
    expect(find.text('Entretien'), findsNothing);
    await phone.shoot('108-while-printing');
    printer.status = 1;

    // What it holds.
    await phone.tap('Fichiers');
    await phone.until(() => find.text('vase').evaluate().isNotEmpty || find.text('vase.gcode').evaluate().isNotEmpty);
    await phone.shoot('110-files');
    await phone.tap(find.textContaining('vase').first);
    await phone.until(() => find.text('Supprimer de l’imprimante').evaluate().isNotEmpty);
    await phone.shoot('111-file');
    await phone.show(find.byType(CheckboxListTile));
    await phone.tap(find.byType(CheckboxListTile));
    await phone.show(find.widgetWithText(FilledButton, 'Imprimer'));
    await phone.tap(find.widgetWithText(FilledButton, 'Imprimer'));
    await phone.until(() => printer.asked(1020).isNotEmpty);
    expect((printer.asked(1020).single! as Map)['filename'], 'vase.gcode');

    await phone.tap('Fichiers');
    await phone.tap('Historique');
    await phone.until(() => find.textContaining('Terminée').evaluate().isNotEmpty);
    await phone.shoot('112-history');
    await phone.tap(find.textContaining('vase').first);
    await phone.shoot('113-past');
    await phone.tap('Partager la vidéo');
    await phone.until(() => phone.device.shared.isNotEmpty);
    expect(phone.device.shared.last.$1, endsWith('.mp4'));
    expect(phone.device.shared.last.$2.length, printer.video.length);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('prints through Home Assistant', (tester) async {
    final home = FakeHomeAssistant();
    await home.open();
    addTearDown(home.close);
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.tap(Icons.more_vert);
    await phone.tap('Mes imprimantes');
    await phone.tap('Ajouter');
    await phone.tap('Par Home Assistant');
    await phone.shoot('68-home-assistant');
    await phone.type('Adresse de Home Assistant', home.url);
    await phone.type('Identifiant', 'moi');
    await phone.type('Mot de passe', 'faux');
    await phone.show(find.text('Se connecter'));
    await tester.tap(find.text('Se connecter'));
    await phone.until(() => find.textContaining('refusé').evaluate().isNotEmpty);
    await phone.shoot('69-refused');
    await phone.type('Mot de passe', 'secret');
    home.mfa = true;
    await phone.show(find.text('Se connecter'));
    await tester.tap(find.text('Se connecter'));
    await phone.until(() => find.textContaining('vérification').evaluate().isNotEmpty);
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '123456');
    await tester.tap(find.text('Valider'));
    await phone.until(() => studio.savedPrinters.isNotEmpty);
    await phone.shoot('70-printers');
    final saved = File('${folder.path}/data/printers.json').readAsStringSync();
    expect(saved, contains('refresh'));
    expect(saved, isNot(contains('secret')));
    expect(File('${folder.path}/data/app.json').readAsStringSync(), isNot(contains('refresh')));
    await phone.back();

    await phone.add('Cube');
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    await phone.tap('Découper');
    home.values.addAll({'sensor.current_status': 'printing', 'sensor.percent_complete': '68.0', 'sensor.ticks_remaining': '184.6'});
    await phone.tap('Imprimer');
    await phone.until(() => find.textContaining('en train d’imprimer').evaluate().isNotEmpty);
    await phone.tap(find.byType(CheckboxListTile));
    await phone.shoot('71-busy');
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Envoyer et imprimer')).enabled, isFalse);
    Navigator.of(tester.element(find.byType(CheckboxListTile))).pop();
    await phone.wait();
    home.values['sensor.current_status'] = 'idle';
    await phone.tap('Imprimer');
    await phone.until(() => find.text('A4').evaluate().isNotEmpty);
    await phone.tap('A4');
    await phone.shoot('72-other-type');
    expect(find.textContaining('contient du PETG'), findsOne);
    await phone.tap('A2');
    expect(find.textContaining('contient du'), findsNothing);
    await phone.tap(find.byType(CheckboxListTile));
    await phone.shoot('73-ready');
    await phone.show(find.text('Envoyer et imprimer'));
    await tester.tap(find.text('Envoyer et imprimer'));
    await phone.until(() => home.calls.any((c) => c['service'] == 'start_print'));
    expect('${home.calls.last['service_data']}', contains('tool_map: [{t: 0, tray: 1}]'));
    home.change({
      'sensor.current_status': 'printing',
      'sensor.print_status': 'printing',
      'sensor.percent_complete': '3.0',
      'sensor.current_layer': '4',
      'sensor.total_layers': '100',
    });
    await phone.until(() => find.text('3 %').evaluate().isNotEmpty);
    await phone.shoot('74-monitor');
    await phone.back();

    await phone.tap(Icons.more_vert);
    await phone.tap('Mes imprimantes');
    await phone.tap(Icons.more_vert);
    await phone.tap('Oublier');
    await phone.tap(find.widgetWithText(TextButton, 'Oublier'));
    await phone.until(() => home.revoked.isNotEmpty);
    expect(studio.savedPrinters, isEmpty);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('shares the plate and tells who made what', (tester) async {
    final phone = await Phone.ready(tester, folder);
    await phone.add('Anneau');
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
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
