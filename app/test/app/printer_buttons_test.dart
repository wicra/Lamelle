import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/printers.dart';
import 'package:slicer_mobile/ui/print_sheet.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import '../fake_centauri.dart';
import '../fake_home_assistant.dart';
import '../fake_klipper.dart';
import '../support.dart';

/// Those that one seldom touches: each does what it says, once the user agreed.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // the stand-in is a real server
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  const workshop = SavedPrinter(kind: PrinterKind.centauri2, name: 'Atelier', host: '127.0.0.1', code: 'secret', serial: 'SN1');

  Finder page() => find.byType(Scrollable).hitTestable().last;

  testWidgets('heat, fans, moves, spools, upkeep and emergency', (tester) async {
    final printer = await FakeCentauri.atHome();
    if (printer == null) return;
    final phone = await Phone.ready(tester, folder);
    await phone.studio.savePrinters([workshop]);
    await phone.tap(Icons.more_vert);
    await phone.tap('Mes imprimantes');
    await phone.tap('Atelier');
    await phone.until(() => find.text('Prête').evaluate().isNotEmpty);
    await phone.tap('Contrôle');

    // Another plastic, then off.
    await phone.tap(find.text('Plateau').hitTestable());
    await phone.tap(find.descendant(of: find.byType(BottomSheet), matching: find.textContaining('ABS')));
    await phone.tap(find.textContaining('Chauffer à'));
    await phone.until(() => (printer.heat['heater_bed'] ?? 0) > 80);
    await phone.until(() => find.text('Tout éteindre').evaluate().isNotEmpty);
    await phone.tap(find.text('Plateau').hitTestable());
    await phone.tap('Éteindre');
    await phone.until(() => printer.heat['heater_bed'] == 0);

    // A fan follows the finger, and stays where it was put.
    await phone.scrollTo('Ventilation', within: page());
    final slider = find.descendant(of: find.widgetWithText(SlideField, 'Pièce'), matching: find.byType(Slider));
    await phone.show(slider);
    await phone.tapAt(tester.getCenter(slider));
    await phone.until(() => printer.asked(1030).isNotEmpty);
    expect(printer.fans['fan'], inInclusiveRange(115, 140));
    await phone.until(() => tester.widget<Slider>(slider).value.round() == 50);

    // As far as it is asked.
    await phone.scrollTo('Prise d’origine', within: page());
    await phone.tap('Prise d’origine');
    await phone.tap('Il est vide');
    await phone.until(() => printer.homed == 'xyz');
    await phone.scrollTo('1 mm', within: page());
    await phone.tap('1 mm');
    await phone.scrollTo(find.byTooltip('Vers le fond'), within: page(), by: -80);
    await phone.tap(find.byTooltip('Vers la gauche'));
    await phone.until(() => printer.asked(1027).isNotEmpty);
    expect(printer.at['x'], 127);

    // What a place holds, what is left of it, and out of the nozzle.
    await phone.scrollTo('A2', within: page());
    await phone.tap('A2');
    await phone.tap('Noter le reste');
    await phone.tap('500 g');
    await phone.tap('Enregistrer');
    await phone.show(find.textContaining('Reste environ 500'));
    await phone.tap('Corriger');
    await phone.tap('Ne plus compter');
    expect(find.text('Quantité non notée'), findsOneWidget);
    await phone.tap('Retirer de la buse');
    await phone.until(() => printer.asked(2002).isNotEmpty);
    expect(printer.trays[1]['status'], 1);
    await phone.scrollTo('A2', within: page());
    await phone.tap('A2');
    await phone.show(find.widgetWithText(ChoiceChip, 'PLA'));
    await phone.tap(find.widgetWithText(ChoiceChip, 'PLA').first);
    final colors = find.descendant(of: find.byType(BottomSheet), matching: find.byType(DotButton));
    await phone.show(colors.at(1));
    await phone.tap(colors.at(1));
    await phone.show(find.text('Enregistrer sur l’imprimante'));
    await phone.shoot('136-described');
    await phone.tap('Enregistrer sur l’imprimante');
    await phone.until(() => printer.asked(2003).isNotEmpty);
    expect(printer.trays[1]['filament_type'], 'PLA');
    expect(printer.trays[1]['filament_color'], isNot('#FFFFFF'));

    // Every spool to the nozzle, and why one does not come.
    printer.trays[0]['status'] = printer.trays[1]['status'] = 1;
    printer.jams.addAll({0: 1, 1: 2});
    printer.heat['extruder'] = 0;
    await phone.scrollTo('Tester toutes les bobines', within: page());
    await phone.tap('Tester toutes les bobines');
    await phone.until(() => find.text('en route vers la buse…').evaluate().isNotEmpty);
    expect(find.textContaining('Gardez cette page ouverte'), findsOneWidget);
    await phone.until(
      () => find.text('Tester de nouveau').evaluate().isNotEmpty && find.textContaining('tout n’est pas passé').evaluate().isNotEmpty,
      seconds: 90,
    );
    expect(find.textContaining('au deuxième essai'), findsOneWidget);
    expect(find.textContaining('n’arrive pas à la tête'), findsOneWidget);
    await phone.shoot('139-trial');
    await phone.until(() => printer.heat['extruder'] == 0);
    printer.wrong = [];
    await phone.until(() => find.text('Mesurer le plateau').evaluate().isNotEmpty || find.text('Prête').evaluate().isNotEmpty);

    await phone.scrollTo('Mesurer le plateau', within: page());
    await phone.tap('Mesurer le plateau');
    await phone.tap('Il est vide, commencer');
    await phone.until(() => printer.asked(1032).isNotEmpty);

    await phone.scrollTo('Arrêt d’urgence', within: page());
    await phone.tap('Arrêt d’urgence');
    await phone.shoot('137-emergency');
    await phone.tap('Annuler');
    expect(printer.asked(1007), isEmpty);
    await phone.tap('Arrêt d’urgence');
    await phone.tap('Tout couper');
    await phone.until(() => printer.asked(1007).isNotEmpty);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('all of it through Home Assistant', (tester) async {
    final home = FakeHomeAssistant()..modernize();
    await home.open();
    addTearDown(home.close);
    final phone = await Phone.ready(tester, folder);
    await phone.studio.savePrinters([
      SavedPrinter(kind: PrinterKind.homeAssistant, name: 'Salon', host: home.url, code: 'long', serial: 'entry1', longLived: true),
    ]);
    Iterable<Map<String, dynamic>> called(String service) =>
        home.calls.where((c) => c['service'] == service).map((c) => (c['service_data'] as Map).cast<String, dynamic>());
    bool pressed(String button) => called('press').any((data) => data['entity_id'] == FakeHomeAssistant.entity(button));

    await phone.tap(Icons.more_vert);
    await phone.tap('Mes imprimantes');
    await phone.tap('Salon');
    await phone.until(() => find.text('Prête').evaluate().isNotEmpty);
    await phone.tap('Contrôle');
    await phone.scrollTo(find.byTooltip('Prise d’origine'), within: page());
    await phone.tap(find.byTooltip('Prise d’origine'));
    await phone.tap('Il est vide');
    await phone.until(() => pressed('button.home_all'));
    await phone.scrollTo(find.byTooltip('Vers la gauche'), within: page());
    await phone.tap(find.byTooltip('Vers la gauche'));
    await phone.until(() => called('move_axis').isNotEmpty);

    // Home Assistant counts the spools: what is told here is told there.
    await phone.scrollTo('A2', within: page());
    await phone.tap('A2');
    await phone.tap('Noter le reste');
    expect(find.textContaining('Home Assistant décompte'), findsOneWidget);
    await phone.tap('500 g');
    await phone.tap('Enregistrer');
    await phone.until(() => home.values['number.spool_remaining_a2'] == '500.0');
    await phone.show(find.textContaining('Reste environ 500'));
    await phone.shoot('140-counted');
    await phone.tap('Corriger');
    expect(find.text('Ne plus compter'), findsNothing);
    await phone.tap('Annuler');
    await phone.back();

    // It tries the spools by itself.
    await phone.scrollTo('Tester toutes les bobines', within: page());
    await phone.tap('Tester toutes les bobines');
    await phone.until(() => pressed('button.test_canvas'));
    home.change(
      {'sensor.canvas_test': 'running'},
      also: {
        'sensor.canvas_test': {'a1': 'ok', 'a2': 'loading', 'a3': 'empty', 'a4': 'waiting'},
      },
    );
    await phone.until(() => find.text('en route vers la buse…').evaluate().isNotEmpty);
    expect(find.textContaining('Gardez cette page ouverte'), findsNothing);
    home.change(
      {'sensor.canvas_test': 'passed'},
      also: {
        'sensor.canvas_test': {'a1': 'ok', 'a2': 'ok', 'a3': 'empty', 'a4': 'ok'},
      },
    );
    await phone.until(() => find.textContaining('toutes les bobines sont passées').evaluate().isNotEmpty);
    await phone.shoot('141-trial-passed');

    await phone.tap('Fichiers');
    await phone.until(() => find.textContaining('vase').evaluate().isNotEmpty);
    await phone.tap(find.textContaining('vase').first);
    await phone.until(() => find.text('Vérifier les bobines avant').evaluate().isNotEmpty);
    await phone.show(find.text('Vérifier les bobines avant'));
    await phone.tap('Vérifier les bobines avant');
    await phone.shoot('142-again');
    await phone.back();
    await phone.tap('Historique');
    await phone.until(() => find.textContaining('30,2').evaluate().isNotEmpty);
    await phone.shoot('143-past');
    await phone.tap(find.textContaining('vase').first);
    expect(find.text('Retirer de l’historique'), findsNothing);
    await phone.tap('Enregistrer la vidéo');
    await phone.until(() => phone.device.shared.isNotEmpty);
    expect(phone.device.shared.last.$2, hasLength(5000));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('its files and its history', (tester) async {
    final printer = await FakeCentauri.atHome();
    if (printer == null) return;
    final phone = await Phone.ready(tester, folder);
    await phone.studio.savePrinters([workshop]);
    await phone.tap(Icons.more_vert);
    await phone.tap('Mes imprimantes');
    await phone.tap('Atelier');
    await phone.until(() => find.text('Prête').evaluate().isNotEmpty);

    // It does not answer: the app says so, and reads them once it does.
    printer.refusals[1044] = 1000;
    await phone.tap('Fichiers');
    await phone.until(() => find.textContaining('imprimante').evaluate().isNotEmpty);
    expect(find.textContaining('vase'), findsNothing);
    await phone.shoot('138-no-files');
    printer.refusals.clear();
    await tester.fling(page(), const Offset(0, 400), 1500);
    await phone.until(() => find.textContaining('vase').evaluate().isNotEmpty);

    await phone.tap(find.textContaining('vase').first);
    await phone.until(() => find.text('Supprimer de l’imprimante').evaluate().isNotEmpty);
    await phone.show(find.text('Supprimer de l’imprimante'));
    await phone.tap('Supprimer de l’imprimante');
    await phone.tap('Annuler');
    expect(printer.asked(1047), isEmpty);
    await phone.tap('Supprimer de l’imprimante');
    await phone.tap('Supprimer');
    await phone.until(() => find.textContaining('vase').evaluate().isEmpty && find.byType(BottomSheet).evaluate().isEmpty);
    expect(printer.files.any((f) => f['filename'] == 'vase.gcode'), isFalse);

    await phone.tap('Historique');
    await phone.until(() => find.textContaining('Terminée').evaluate().isNotEmpty);
    // Its file is gone.
    await phone.tap(find.textContaining('vase').first);
    expect(find.text('Son fichier n’est plus dans l’imprimante.'), findsOneWidget);
    await phone.tap('Enregistrer la vidéo');
    await phone.until(() => phone.device.shared.isNotEmpty);
    expect(phone.device.shared.last.$2.length, printer.video.length);
    await phone.back();
    await phone.tap(find.textContaining('cube').first);
    await phone.tap('Préparer la vidéo');
    await phone.until(() => printer.asked(1051).isNotEmpty && find.byType(BottomSheet).evaluate().isEmpty);
    await phone.tap(find.textContaining('cube').first);
    await phone.until(() => find.text('Partager la vidéo').evaluate().isNotEmpty);
    await phone.tap('Retirer de l’historique');
    await phone.until(() => find.textContaining('cube').evaluate().isEmpty);
    expect(printer.past.map((p) => p['task_name']), isNot(contains('cube.gcode')));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('several printers at a glance, and all their prints followed', (tester) async {
    final home = FakeHomeAssistant()..modernize();
    final neptune = FakeKlipper()
      ..state = 'printing'
      ..progress = .42
      ..file = 'a.gcode';
    await home.open();
    await neptune.open();
    addTearDown(home.close);
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio, device = phone.device;
    final salon = SavedPrinter(kind: PrinterKind.homeAssistant, name: 'Salon', host: home.url, code: 'long', serial: 'entry1', longLived: true);
    final klipper = SavedPrinter(kind: PrinterKind.klipper, name: 'Neptune', host: neptune.host);
    await studio.savePrinters([salon, klipper, const SavedPrinter(kind: PrinterKind.klipper, name: 'Garage', host: '127.0.0.1:1')]);
    await phone.tap(Icons.more_vert);
    await phone.tap('Mes imprimantes');
    await phone.until(
      () =>
          find.text('Prête').evaluate().isNotEmpty &&
          find.textContaining('42\u00A0%').evaluate().isNotEmpty &&
          find.text('Ne répond pas pour le moment').evaluate().isNotEmpty,
    );
    home.change({'sensor.current_status': 'printing', 'sensor.print_status': 'printing', 'sensor.percent_complete': '10'});
    await phone.until(() => find.textContaining('10\u00A0%').evaluate().isNotEmpty);

    // Both are followed, in one notification.
    await studio.followPrint(klipper);
    await studio.followPrint(salon);
    await phone.until(() => find.byIcon(Icons.notifications_active).evaluate().length == 2);
    await phone.until(() => device.followed.isNotEmpty && device.followed.last.contains('10\u00A0%') && device.followed.last.contains('42\u00A0%'));
    expect(device.followed.last, startsWith('2 impressions suivies · Neptune : '));
    expect(studio.prefs['followed'], [klipper.key, salon.key]);
    await phone.shoot('144-several-printers');

    // One ends: the user is told which, and the other goes on.
    neptune
      ..state = 'complete'
      ..progress = 1;
    await phone.until(() => device.alerts.isNotEmpty);
    expect(device.alerts.single, contains('Neptune : '));
    expect((studio.follow.follows(klipper), studio.follow.follows(salon)), (false, true));
    await phone.until(() => device.followed.last.startsWith('Salon · '));
    expect(studio.prefs['followed'], [salon.key]);

    // Its page, and back to all of them.
    await phone.tap('Salon');
    await phone.until(() => find.text('Contrôle').evaluate().isNotEmpty);
    await phone.back();
    await phone.until(() => find.textContaining('10\u00A0%').evaluate().isNotEmpty);
    await phone.tap(find.byType(PopupMenuButton<String>).first);
    await phone.tap('Oublier');
    await phone.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Oublier')));
    await phone.until(() => studio.savedPrinters.length == 2);
    expect(studio.follow.printers, isEmpty);
    await phone.stop();
    await neptune.close();
  }, skip: noEngine != false);

  testWidgets('one printer among two, and one that refuses', (tester) async {
    final printer = await FakeCentauri.atHome();
    if (printer == null) return;
    final phone = await Phone.ready(tester, folder);
    await phone.studio.savePrinters([
      workshop,
      const SavedPrinter(kind: PrinterKind.centauri2, name: 'Grenier', host: 'localhost', code: 'faux', serial: 'SN1'),
    ]);
    await phone.add('Cube');
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    await phone.tap('Découper');
    await phone.tap('Imprimer');
    await phone.until(() => find.text('A1').evaluate().isNotEmpty);
    await phone.shoot('139-two-printers');
    await phone.tap('Grenier');
    await phone.until(() => find.text('Réessayer').evaluate().isNotEmpty);
    expect(find.text('A1'), findsNothing);
    await phone.shoot('139-refused');
    await phone.tap('Réessayer');
    await phone.until(() => find.text('Réessayer').evaluate().isNotEmpty);
    await phone.tap('Atelier');
    await phone.until(() => find.text('A1').evaluate().isNotEmpty);
    expect(find.text('Réessayer'), findsNothing);
    // Refused at the last moment: nothing is lost, and one can send it again.
    printer.uploadError = 1;
    await phone.tap(find.byType(CheckboxListTile)); // the plate is empty
    await phone.show(find.text('Envoyer et imprimer'));
    await phone.tap('Envoyer et imprimer');
    await phone.until(() => find.byType(LinearProgressIndicator).evaluate().isEmpty && printer.pieces.isNotEmpty);
    expect(printer.asked(1020), isEmpty);
    await phone.shoot('139-not-sent');
    printer.uploadError = 0;
    await phone.until(() => find.text('Envoyer et imprimer').hitTestable().evaluate().isNotEmpty);
    await phone.tap('Envoyer et imprimer');
    await phone.until(() => printer.asked(1020).isNotEmpty);
    await phone.stop();
  }, skip: noEngine != false);
}
