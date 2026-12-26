import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/printer/link.dart';
import 'package:slicer_mobile/state/printers.dart';
import 'package:slicer_mobile/state/spools.dart';
import 'package:slicer_mobile/ui/monitor_page.dart';

import '../fake_centauri.dart';
import '../fake_home_assistant.dart';
import '../fake_klipper.dart';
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
    await phone.show(find.text('Me prévenir'));
    await phone.tap('Me prévenir');
    await phone.tap(find.byType(CheckboxListTile));
    printer.status = 1;
    await phone.tap(find.text('Envoyer et imprimer'));
    await phone.until(() => printer.commands.any((c) => c['method'] == 1020));
    expect(printer.pieces, isNotEmpty);
    expect(printer.commands.lastWhere((c) => c['method'] == 1020)['params'].toString(), contains('slot_map: [{t: 0, canvas_id: 0, tray_id: '));
    printer.status = 2;
    await phone.until(() => find.text('42 %').evaluate().isNotEmpty);
    await phone.shoot('64-monitor');
    expect(phone.device.followed, isEmpty, reason: 'the switch was off');
    phone.device.silent = true;
    await phone.tap(find.byTooltip('Me prévenir quand elle se termine ou s’arrête'));
    await phone.until(() => find.textContaining('sont coupées').evaluate().isNotEmpty);
    phone.device.silent = false;
    await phone.tap(find.byTooltip('Me prévenir quand elle se termine ou s’arrête'));
    expect(phone.device.followed, isNotEmpty);
    await phone.tap(find.byTooltip('Ne plus me prévenir'));
    expect(phone.device.followed, isEmpty);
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
    // An answer of the printer that comes once the app is closed: the print stays the one to follow when the app opens again.
    final followed = studio.savedPrinters.single;
    expect(studio.follow.follows(followed), isTrue);
    studio.follow.hear(followed, const PrinterStatus(state: PrinterState.error));
    expect(studio.follow.follows(followed), isTrue);
    expect(await studio.follow.begin(followed), isFalse);
  }, skip: noEngine != false);

  /// Anything that does not fit is an error of Flutter, hence of the test.
  Future<void> everywhere(WidgetTester tester, String name, Size size, double text, String theme) async {
    final printer = FakeCentauri();
    try {
      await printer.open(mqttPort: 1883, webPort: 80, searchPort: 52700, videoPort: 8080);
    } on SocketException catch (e) {
      return markTestSkipped('Needs the ports of a printer: $e');
    }
    addTearDown(printer.close);
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final phone = await Phone.ready(tester, folder, size: size, prefs: {'theme': theme});
    final studio = phone.studio;
    await studio.savePrinters([const SavedPrinter(kind: PrinterKind.centauri2, name: 'Atelier', host: '127.0.0.1', code: 'secret', serial: 'SN1')]);
    // Two things are wrong: the home screen says so too.
    printer
      ..status = 2
      ..detail = 2502
      ..wrong = [109, 2003];
    await phone.until(() => find.textContaining('plus de filament').evaluate().isNotEmpty);
    await phone.shoot('130-$name-home');
    await phone.tap(find.text('Centauri 2').first);
    await phone.until(() => find.textContaining('plus de filament').evaluate().length > 1);
    await phone.shoot('131-$name-sheet');
    await phone.tap('Suivre');
    await phone.until(() => find.textContaining('plus de filament').evaluate().isNotEmpty);
    await phone.shoot('132-$name-follow');

    /// To the end of the page, a screen at a time.
    Future<Finder> read(String page) async {
      // Not the field of a number, which scrolls too.
      final state = tester
          .stateList<ScrollableState>(find.byType(Scrollable).hitTestable())
          .lastWhere((s) => s.position.axis == Axis.vertical && s.position.viewportDimension > 100);
      for (var screen = 0; ; screen++) {
        await phone.shoot('133-$name-$page-$screen');
        if (state.position.pixels >= state.position.maxScrollExtent - 1) break;
        state.position.jumpTo((state.position.pixels + state.position.viewportDimension * .8).clamp(0, state.position.maxScrollExtent));
        await phone.wait(150);
      }
      return find.byElementPredicate((e) => e is StatefulElement && e.state == state);
    }

    printer
      ..status = 1
      ..detail = 0
      ..wrong = [];
    await phone.until(() => find.text('Prête').evaluate().isNotEmpty);
    await phone.tap('Contrôle');
    await phone.scrollTo('A4', within: await read('control'), by: -80);
    await phone.tap('A4');
    await read('spool');
    await phone.back();
    await phone.tap('Fichiers');
    await phone.until(() => find.textContaining('vase').evaluate().isNotEmpty);
    await phone.shoot('134-$name-files');
    await phone.tap(find.textContaining('vase').first);
    await phone.until(() => find.textContaining('Emplacement de chaque').evaluate().isNotEmpty);
    await read('file');
    expect(find.text('Supprimer de l’imprimante').hitTestable(), findsOne);
    await phone.back();
    await phone.tap('Historique');
    await phone.until(() => find.textContaining('Terminée').evaluate().isNotEmpty);
    await phone.shoot('135-$name-history');
    await phone.stop();
  }

  testWidgets('the pages of the printer fit a small phone', (t) => everywhere(t, 'small', const Size(320, 480), 1, 'light'), skip: noEngine != false);
  testWidgets('and large letters', (t) => everywhere(t, 'large', const Size(360, 740), 1.6, 'dark'), skip: noEngine != false);
  testWidgets('and a phone on its side', (t) => everywhere(t, 'wide', const Size(800, 360), 1, 'glass'), skip: noEngine != false);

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

    // Is there enough on the spool?
    final needed = studio.result!.grams.round();
    expect(find.text('Il faut $needed\u00A0g en A2.'), findsOne);
    await phone.tap('Noter le reste');
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Enregistrer')).enabled, isFalse);
    await phone.tap('1 kg, neuve');
    await phone.shoot('73-spool');
    await phone.tap('Enregistrer');
    expect(find.text('En A2 : environ 1000\u00A0g, il en faut $needed\u00A0g.'), findsOne);
    await phone.tap('Corriger');
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '2');
    await phone.wait();
    await phone.tap('Enregistrer');
    expect(find.textContaining('La bobine sera vide vers la couche '), findsOne);
    expect(find.textContaining('L’imprimante attendra que vous la changiez.'), findsOne);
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
    final layers = studio.result!.layers, device = phone.device;
    // The phone shows the file that leaves, so that it goes on while the user looks elsewhere.
    expect(device.followed.first, 'Centauri 2 · L’impression commence…');
    expect(device.followed, contains(allOf(startsWith('Centauri 2 · Envoi du fichier'), endsWith(' 100\u00A0%'))));
    expect(device.works.last, 'Impression lancée null');
    await phone.until(() => device.followed.last.contains('3\u00A0%'));

    // The phone calls the user, who is elsewhere, and brings them back.
    await phone.back();
    home.change({'sensor.print_status': 'paused'});
    await phone.until(() => device.alerts.isNotEmpty);
    expect(device.alerts.single, startsWith('Impression en pause\n'));
    device.touched.add(null);
    await phone.until(() => find.text('Suivi').evaluate().isNotEmpty);
    await phone.wait();
    device.touched.add(null);
    await phone.wait();
    expect(find.byType(MonitorPage, skipOffstage: false), findsOne, reason: 'it is already there');
    home.change({'sensor.print_status': 'printing'});
    await phone.until(() => find.text('Pause').evaluate().isNotEmpty);

    // The spool ends, and Home Assistant does not say it.
    home.change({
      'sensor.filename': '${home.calls.lastWhere((c) => c['service'] == 'start_print')['service_data']['filename']}',
      'sensor.total_layers': '$layers',
      'sensor.current_layer': '${layers ~/ 2}',
      'sensor.print_status': 'paused',
      'button.resume_print': 'unknown',
    });
    await phone.until(() => find.textContaining('Si cette pause ne vient pas de vous').evaluate().isNotEmpty);
    final printer = studio.savedPrinters.single, status = studio.watch.status!;
    final rest = studio.spools.toCome(printer, 1, status)!;
    expect(rest, inInclusiveRange(needed * .3, needed * .7));
    expect(find.textContaining('Il reste ${rest.round()}\u00A0g en A2 à imprimer.'), findsOne);
    await phone.shoot('75-paused');
    await phone.tap('Contrôle');
    await phone.until(() => find.text('A2').evaluate().isNotEmpty);
    await phone.tap('A2');
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '500');
    await phone.wait();
    await phone.tap('Enregistrer');
    expect(find.text('≈ 500 g'), findsOne);
    await phone.shoot('76-spools');
    await phone.tap('Suivi');
    // It goes on, and stops at once.
    await phone.show(find.text('Reprendre'));
    await tester.tap(find.text('Reprendre'));
    await phone.until(() => home.calls.any((c) => '${c['service_data']}'.contains(FakeHomeAssistant.entity('button.resume_print'))));
    home.change({'sensor.print_status': 'printing'});
    await phone.until(() => find.text('Pause').evaluate().isNotEmpty);
    await phone.wait(2500);
    home.change({'sensor.print_status': 'paused'});
    await phone.until(() => find.textContaining('remise en pause aussitôt').evaluate().isNotEmpty);
    await phone.shoot('77-relapse');
    // What a print that is stopped did not use stays on the spool.
    await phone.show(find.text('Arrêter'));
    await phone.tap('Arrêter');
    await tester.tap(find.widgetWithText(TextButton, 'Arrêter'));
    await phone.until(() => home.calls.any((c) => '${c['service_data']}'.contains(FakeHomeAssistant.entity('button.stop_print'))));
    home.change({'sensor.current_status': 'idle', 'sensor.print_status': 'idle'});
    await phone.until(() => find.text('Prête').evaluate().isNotEmpty);
    expect(device.followed, isEmpty);
    expect(device.alerts, hasLength(1), reason: 'the others happened before their eyes');
    expect((studio.follow.printer, studio.prefs['followed']), (null, null));
    // The phone stopped the app during a print that was followed: it follows it again, to its end.
    await studio.setPref('followed', printer.key);
    home.change({'sensor.current_status': 'printing', 'sensor.print_status': 'printing'});
    await phone.until(() => device.followed.isNotEmpty);
    expect(studio.follow.printer, isNotNull);
    home.change({'sensor.current_status': 'idle', 'sensor.print_status': 'idle'});
    await phone.until(() => find.text('Prête').evaluate().isNotEmpty);
    expect((studio.follow.printer, studio.prefs['followed']), (null, null));
    expect(device.followed, isEmpty);
    expect(studio.spools.left(printer, 1, const Tray(name: 'PLA Silk', type: 'PLA', color: '#FFFFFF')), closeTo(500, .1));
    expect(
      studio.spools.left(printer, 1, const Tray(name: 'PLA', type: 'PLA', color: '#101010')),
      isNull,
      reason: 'another spool',
    );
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

  testWidgets('prints on a printer without a changer', (tester) async {
    final printer = FakeKlipper();
    await printer.open();
    addTearDown(printer.close);
    final phone = await Phone.ready(
      tester,
      folder,
      prefs: {
        'session': {'printer': 'Elegoo Neptune 4 Pro 0.4 nozzle'},
      },
    );
    final studio = phone.studio, device = phone.device;
    final saved = SavedPrinter(kind: PrinterKind.klipper, name: 'Neptune', host: printer.host);
    await studio.savePrinters([saved]);
    await phone.wait();
    await phone.add('Cube');
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    await phone.tap('Découper');

    // Nothing is promised where the phone stops the app.
    device.iPhone = true;
    await phone.tap('Imprimer');
    await phone.until(() => find.text('Le plateau de l’imprimante est vide').evaluate().isNotEmpty);
    expect(find.text('Me prévenir'), findsNothing);
    await phone.back();
    device.iPhone = false;

    // The only spool has no name.
    final needed = studio.result!.grams.round();
    await phone.tap('Imprimer');
    await phone.until(() => find.text('Il faut $needed\u00A0g.').evaluate().isNotEmpty);
    expect(find.text('Emplacement du filament'), findsNothing);
    await phone.tap('Noter le reste');
    expect(find.text('Que reste-t-il sur la bobine ?'), findsOne);
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '2');
    await phone.wait();
    await phone.tap('Enregistrer');
    expect(find.textContaining('Préparez-en une autre.'), findsOne);
    await phone.shoot('79-one-spool');
    await phone.tap(find.byType(CheckboxListTile));
    await tester.tap(find.text('Envoyer et imprimer'));
    await phone.until(() => find.text('Pause').evaluate().isNotEmpty);
    expect(printer.received.single, greaterThan(1000));
    expect(device.works.last, 'Impression lancée null');
    expect(studio.spools.left(saved, onlySpool, null), isNull, reason: 'this print takes more than there was');

    // It waits, and the spool that was put there is noted during the print.
    printer
      ..state = 'paused'
      ..progress = .5
      ..layer = 50;
    await phone.until(() => find.textContaining('à imprimer.').evaluate().isNotEmpty);
    await phone.shoot('80-one-spool-paused');
    expect(find.text('Annuler une seule pièce'), findsNothing, reason: 'the printer told nothing of its parts');

    // One of the parts came off the plate: the others go on without it.
    List<List<double>> square(double x, double y, double size) => [
      [x, y], [x + size, y], [x + size, y + size], [x, y + size], [x, y], //
    ];
    printer
      ..state = 'printing'
      ..parts = {
        'CUBE_ID_0_COPY_0': square(60, 60, 20),
        'CUBE_ID_0_COPY_1': square(100, 60, 20),
        'PIED_GAUCHE.STL_ID_1_COPY_0': square(60, 100, 70),
        'VIS.STL_ID_2_COPY_0': square(150, 70, 4),
      }
      ..current = 'CUBE_ID_0_COPY_1';
    await phone.until(() => find.text('Annuler une seule pièce').evaluate().isNotEmpty);
    await phone.show(find.text('Annuler une seule pièce'));
    await phone.tap('Annuler une seule pièce');
    expect(find.text('Cube 2'), findsOne);
    expect(find.text('Pied gauche'), findsOne);
    expect(find.text('S’imprime en ce moment'), findsOne);
    await phone.shoot('81-parts');
    // On the plan, and not sure.
    final plan = find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_PlanPainter');
    final area = tester.getRect(plan);
    await tester.tapAt(area.center + Offset(0, -area.height * .2));
    await phone.wait();
    expect(find.text('Annuler « Pied gauche » ?'), findsOne);
    await phone.tap('Continuer');
    expect(printer.cancelled, isEmpty);
    // In the list.
    await phone.tap(find.text('Annuler').at(1));
    await tester.tap(find.text('Annuler la pièce'));
    await phone.until(() => find.text('Annulée').evaluate().isNotEmpty);
    expect(printer.cancelled, ['CUBE_ID_0_COPY_1']);
    await phone.shoot('82-part-cancelled');
    printer.cancelled.addAll(['CUBE_ID_0_COPY_0', 'VIS.STL_ID_2_COPY_0']);
    await phone.until(() => find.text('Annulée').evaluate().length == 3);
    await phone.tap(find.text('Annuler'));
    expect(find.textContaining('C’est la dernière pièce'), findsOne);
    await phone.tap('Continuer');
    await phone.back();
    expect(find.text('3 pièces annulées sur 4'), findsOne);
    printer.state = 'paused';
    await phone.until(() => find.textContaining('Il reste au plus').evaluate().isNotEmpty);
    await phone.tap('Contrôle');
    await phone.wait(500);
    expect(tester.takeException(), isNull);
    await phone.tap('Suivi');
    await phone.show(find.text('Arrêter'));
    await phone.tap('Arrêter');
    await tester.tap(find.widgetWithText(TextButton, 'Arrêter'));
    await phone.until(() => find.text('Prête').evaluate().isNotEmpty);
    expect(printer.calls, ['/server/files/upload', '/printer/print/start', '/printer/gcode/script', '/printer/print/cancel']);
    await phone.shoot('83-stopped');
    await phone.show(find.text('Trouver quoi faire'));
    await phone.tap('Trouver quoi faire');
    expect(find.text('Impression ratée'), findsOne);
    await phone.back();
    expect((device.followed.length, device.alerts.length, studio.follow.printer), (0, 0, null));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('sends every plate at once', (tester) async {
    final home = FakeHomeAssistant();
    await home.open();
    addTearDown(home.close);
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    // With a key of Home Assistant.
    await phone.tap(Icons.more_vert);
    await phone.tap('Mes imprimantes');
    await phone.tap('Ajouter');
    await phone.tap('Par Home Assistant');
    await phone.tap('Une clé');
    await phone.tap('Créer une clé');
    expect(find.text('Indiquez d’abord l’adresse de Home Assistant.'), findsOne);
    await phone.type('Adresse de Home Assistant', home.url);
    await tester.tap(find.text('Créer une clé'));
    await phone.until(() => phone.device.browsed.isNotEmpty);
    expect('${phone.device.browsed.single}', '${home.url}/profile/security');
    await phone.type('Clé de Home Assistant', 'coupée');
    await phone.type('Nom', 'Atelier');
    await phone.show(find.text('Se connecter'));
    await tester.tap(find.text('Se connecter'));
    await phone.until(() => find.textContaining('refuse cette clé').evaluate().isNotEmpty);
    await phone.shoot('81-key');
    await phone.type('Clé de Home Assistant', 'Bearer lo\nng');
    await phone.show(find.text('Se connecter'));
    await tester.tap(find.text('Se connecter'));
    await phone.until(() => studio.savedPrinters.isNotEmpty);
    expect((studio.savedPrinters.single.code, studio.savedPrinters.single.longLived), ('long', true));
    await phone.wait();
    await phone.back();
    // Two plates that would have the same name on the printer.
    await phone.add('Cube');
    await studio.plates.duplicate(0);
    await phone.wait();
    await phone.tap(find.byTooltip('Tous les plateaux'));
    expect(find.text('Tout envoyer à l’imprimante'), findsNothing);
    await tester.tap(find.text('Tout découper'));
    await phone.until(() => find.text('Tout envoyer à l’imprimante').evaluate().isNotEmpty, seconds: 60);
    await phone.wait();
    final here = studio.scene.plate;
    await phone.tap('Tout envoyer à l’imprimante');
    await phone.shoot('78-send-all');

    // Not while it prints.
    home.values['sensor.current_status'] = 'printing';
    await phone.tap('Tout envoyer');
    await phone.until(() => find.textContaining('L’imprimante est occupée').evaluate().isNotEmpty);
    expect(home.files, isEmpty);
    expect(phone.device.works.last, 'L’envoi à l’imprimante a échoué null');
    home.values['sensor.current_status'] = 'idle';
    await tester.tap(find.text('Réessayer'));
    await phone.until(() => find.textContaining('2 fichiers envoyés').evaluate().isNotEmpty);
    await phone.wait();
    expect({for (final f in home.files.values) f.name}, hasLength(2));
    expect(home.files.values.map((f) => f.size), everyElement(greaterThan(1000)));
    expect(home.calls.where((c) => '$c'.contains('start_print')), isEmpty);
    expect((studio.scene.plate, studio.sending), (here, false));
    expect(phone.device.works.last, '2 fichiers envoyés à l’imprimante null');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('shares the plate and tells who made what', (tester) async {
    final phone = await Phone.ready(tester, folder);
    await phone.add('Anneau');
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    for (final (action, format, end) in [
      ('Partager en 3MF', null, '.3mf'),
      ('Partager en STL ou DRC', 'STL', '.stl'),
      ('Partager en STL ou DRC', 'DRC', '.drc'),
    ]) {
      await phone.tap(Icons.more_vert);
      await phone.tap(action);
      if (format != null) await phone.tap(format);
      expect(phone.device.shared.last.$1, endsWith(end));
      expect(phone.device.shared.last.$2.length, greaterThan(1000));
    }
    final [_, stl, drc] = [for (final (_, content) in phone.device.shared) content.length];
    expect(drc, lessThan(stl / 4));
    await phone.tap(Icons.more_vert);
    await phone.tap('À propos');
    await phone.shoot('66-about');
    await phone.back();
    await phone.tap('Centauri 2');
    await phone.shoot('67-printer-sheet');
    await phone.stop();
  }, skip: noEngine != false);
}
