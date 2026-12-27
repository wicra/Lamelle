import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/engine/models.dart';
import 'package:slicer_mobile/state/follow.dart';
import 'package:slicer_mobile/state/preview_model.dart';
import 'package:slicer_mobile/state/printers.dart';
import 'package:slicer_mobile/state/remedies.dart';
import 'package:slicer_mobile/ui/advisor_sheet.dart';
import 'package:slicer_mobile/ui/layer_sheet.dart';
import 'package:slicer_mobile/ui/monitor_page.dart';
import 'package:slicer_mobile/ui/parts_bar.dart';
import 'package:slicer_mobile/ui/preview_view.dart';
import 'package:slicer_mobile/ui/printers_view.dart';
import 'package:slicer_mobile/ui/purge_page.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import '../fake_centauri.dart';
import '../fake_home_assistant.dart';
import '../fake_klipper.dart';
import '../support.dart';

/// What the menus of the parts, of the projects and of the printers offer, one after the other.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // the stand-ins are real servers
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  Finder inSheet() => find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;

  testWidgets('a part, from its file to its end', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await studio.setFilaments([...studio.presets.filaments, studio.presets.filaments.first.copyWith(color: const Color(0xFFFFFFFF))]);
    await phone.add('Cube');
    Future<void> tool(String what) async {
      await phone.scrollTo(what, within: find.byType(Scrollable).hitTestable().last, by: 60);
      await phone.tap(what);
    }

    await tool('Parties');
    await phone.tap('Matière');
    await phone.scrollTo('La forme d’un fichier', within: inSheet());
    phone.device.picked = [(path: '${Directory.current.path}/test/fixtures/tshape.stl', name: 'patte.stl')];
    await phone.tap('La forme d’un fichier');
    await phone.idle();
    expect(studio.scene.objects.single.volumes.map((v) => v.name), ['Cube', 'patte']);
    expect(studio.part?.name, 'patte');

    await phone.tap(find.byTooltip('Filament de la partie'));
    await phone.tap(find.textContaining('2').hitTestable().last);
    await phone.idle();
    expect(studio.part?.extruder, 2);

    await tool('Rôle');
    await phone.tap(find.widgetWithText(ListTile, Role.modifier.label));
    await phone.idle();
    expect(studio.part?.role, Role.modifier);
    await tool('Rôle');
    await phone.tap(find.widgetWithText(ListTile, Role.part.label));
    await phone.idle();

    await tool('Plus');
    await phone.tap('Renommer');
    await phone.write(find.byType(TextField).last, 'Crochet', done: false);
    await phone.tap('Renommer');
    expect(studio.part?.name, 'Crochet');
    await tool('Plus');
    await phone.scrollTo('Alléger', within: inSheet());
    await phone.tap('Alléger');
    await phone.shoot('160-lighter');
    await phone.back();

    await phone.tap(find.byTooltip('Supprimer la partie'));
    expect(studio.scene.objects.single.volumes, hasLength(1));
    await studio.selectPart(studio.scene.objects.single.volumes.single.id);
    await phone.wait();
    expect(find.byTooltip('La seule matière de l’objet ne peut pas être supprimée'), findsOneWidget);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a project replaced, shared and deleted; the places a remedy leads to', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    Future<void> menu(String what) async {
      await phone.tap(find.byTooltip('Menu'));
      await phone.scrollTo(what);
      await phone.tap(what);
    }

    await phone.add('Cube');
    await studio.select({});
    await phone.wait();
    await studio.saveProject('Lampe');
    await studio.newProject();
    await phone.add('Cône');
    await studio.select({});
    await phone.wait();
    await menu('Enregistrer le projet');
    await phone.write(find.byType(TextField).last, 'Lampe', done: false);
    await phone.tap(find.widgetWithText(TextButton, 'Enregistrer'));
    expect(find.text('Un projet porte déjà ce nom. Le remplacer ?'), findsOneWidget);
    await phone.tap('Annuler');
    expect(studio.projectName, isNot('Lampe'));

    await menu('Projets');
    final more = find.byType(PopupMenuButton<String>).hitTestable();
    await phone.tap(more.last);
    await phone.tap('Partager');
    expect(phone.device.shared.last.$1, 'Lampe.3mf');
    await phone.tap(more.last);
    await phone.tap('Supprimer');
    await phone.tap(find.widgetWithText(TextButton, 'Supprimer'));
    expect(File('${studio.projects.path}/Lampe.3mf').existsSync(), isFalse);
    expect(find.text('Lampe'), findsNothing);
    await phone.back();

    // From what went wrong to where it is put right.
    await menu('Impression ratée');
    await phone.scrollTo(Fault.weak.title, within: find.byType(Scrollable).last);
    await phone.tap(Fault.weak.title);
    await phone.wait(400);
    await phone.scrollTo('Comparer', within: find.byType(Scrollable).last);
    await phone.tap(find.text('Comparer').hitTestable().first);
    await phone.idle();
    expect(find.byType(AdvisorSheet), findsOneWidget);
    await phone.shoot('161-compare');
    await phone.back();
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a printer found by itself, one of the two of Home Assistant, and a key that is pasted', (tester) async {
    final home = FakeHomeAssistant()..two = true;
    await home.open();
    addTearDown(home.close);
    final printer = await FakeCentauri.atHome();
    if (printer == null) return;
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.tap(find.byTooltip('Menu'));
    await phone.tap('Mes imprimantes');
    await phone.tap('Ajouter');
    await phone.until(() => find.byIcon(Icons.wifi).evaluate().isNotEmpty);
    await phone.tap(find.widgetWithIcon(ListTile, Icons.wifi));
    expect(find.byIcon(Icons.check), findsOneWidget);
    await phone.shoot('162-found');
    await phone.type('Code d’accès', 'secret');
    await phone.show(find.text('Enregistrer'));
    await tester.tap(find.text('Enregistrer'));
    await phone.until(() => find.byType(AddPrinterPage).evaluate().isEmpty);
    expect((studio.savedPrinters.single.name, studio.savedPrinters.single.serial), ('Atelier', 'SN1'));

    // Another one, through Home Assistant, with a key.
    await phone.tap('Ajouter');
    await phone.tap('Par Home Assistant');
    await phone.show(find.text('Une clé'));
    await phone.tap('Une clé');
    await phone.show(find.text('Créer une clé'));
    await phone.tap('Créer une clé');
    expect(find.textContaining('Indiquez d’abord l’adresse'), findsOneWidget);
    await phone.type('Adresse de Home Assistant', home.url);
    await phone.show(find.text('Créer une clé'));
    await tester.tap(find.text('Créer une clé'));
    await phone.until(() => phone.device.browsed.isNotEmpty);
    expect(phone.device.browsed.single.path, '/profile/security');
    await phone.until(() => find.text('Se connecter').evaluate().isNotEmpty);
    await phone.show(find.text('Se connecter'));
    await phone.tap('Se connecter');
    expect(find.text('Collez votre clé.'), findsOneWidget);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData' ? {'text': ' Bearer lo\nng '} : null,
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await phone.show(find.byTooltip('Coller'));
    await phone.tap(find.byTooltip('Coller'));
    await phone.show(find.text('Se connecter'));
    await tester.tap(find.text('Se connecter'));
    await phone.until(() => find.text('Quelle imprimante ?').evaluate().isNotEmpty);
    await phone.shoot('163-which');
    await tester.tap(find.text('Grenier'));
    await phone.until(() => find.byType(AddPrinterPage).evaluate().isEmpty);
    expect([for (final p in studio.savedPrinters) (p.name, p.serial)], [('Atelier', 'SN1'), ('Grenier', 'entry2')]);

    // Another name, then forgotten.
    final more = find.byType(PopupMenuButton<String>).hitTestable();
    await phone.tap(more.last);
    await phone.tap('Modifier');
    await phone.type('Nom', 'Cave');
    await phone.show(find.text('Enregistrer'));
    await phone.tap('Enregistrer');
    expect(studio.savedPrinters.last.name, 'Cave');
    await phone.tap(more.last);
    await phone.tap('Oublier');
    await phone.tap(find.widgetWithText(TextButton, 'Oublier'));
    expect(studio.savedPrinters.single.name, 'Atelier');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('two printers, several plates, and what waits before a layer', (tester) async {
    final first = FakeKlipper(), second = FakeKlipper();
    await first.open();
    await second.open();
    addTearDown(first.close);
    addTearDown(second.close);
    final phone = await Phone.ready(
      tester,
      folder,
      prefs: {
        'session': {'printer': 'Elegoo Neptune 4 Pro 0.4 nozzle'},
      },
    );
    final studio = phone.studio;
    await studio.savePrinters([
      for (final (name, printer) in [('Atelier', first), ('Grenier', second)]) SavedPrinter(kind: PrinterKind.klipper, name: name, host: printer.host),
    ]);
    await phone.add('Cube');
    await studio.select({});
    await phone.wait();
    await phone.tap('Découper');
    PreviewModel model() => tester.widget<LayerSlider>(find.byType(LayerSlider)).model;

    // Its own G-code before a layer that is typed.
    final open = find.byTooltip('Pause ou changement à cette couche');
    await phone.tap(open);
    await phone.write(find.descendant(of: find.byType(LayerSheet), matching: find.byType(TextField)), '12');
    expect(model().high, 11);
    expect(find.text('Avant la couche 12'), findsOne);
    await phone.write(find.descendant(of: find.byType(LayerSheet), matching: find.byType(TextField)), '0');
    expect(find.textContaining('Choisissez-en une plus haute'), findsOne);
    await phone.write(find.descendant(of: find.byType(LayerSheet), matching: find.byType(TextField)), '12');
    await phone.tap('Insérer du G-code');
    await phone.write(find.byType(TextField).last, 'M117 Bonjour', done: false);
    await phone.tap(find.widgetWithText(TextButton, 'Insérer'));
    expect(studio.scene.layerCodes.single.text, 'M117 Bonjour');
    await phone.until(() => find.byType(SnackBar).evaluate().isEmpty);
    await phone.tap(open);
    model().setLayers(0, 30);
    await phone.wait();
    await phone.shoot('164-layer');
    await phone.tap('M117 Bonjour');
    expect(model().high, 11);
    await phone.back();
    await phone.tap('Redécouper');
    expect(File(studio.result!.path).readAsLinesSync(), contains('M117 Bonjour'));

    // The moves of the last layer, faster and faster, until the end.
    model().setLayers(0, 9999);
    await phone.wait(400);
    await phone.tap(find.byTooltip('Rejouer la couche'));
    for (final speed in [1, 2, 4, 8]) {
      if (model().playing) expect(model().speed, speed);
      if (model().playing && speed < 8) await tester.tap(find.text('× $speed'));
      await tester.pump();
    }
    await phone.until(() => !model().playing);
    expect(model().moveAt, model().move!.last);

    // On the printer that is chosen, not the first one.
    await phone.tap('Imprimer');
    await phone.until(() => find.text('Le plateau de l’imprimante est vide').evaluate().isNotEmpty);
    first.silent = true;
    await phone.tap('Grenier');
    await phone.until(() => find.text('Le plateau de l’imprimante est vide').evaluate().isNotEmpty);
    await phone.shoot('165-two-printers');
    await phone.show(find.text('Envoyer sans lancer'));
    await tester.tap(find.text('Envoyer sans lancer'));
    await phone.until(() => second.received.isNotEmpty);
    expect(first.received, isEmpty);
    expect(second.state, 'standby');
    await phone.wait(400);

    // Every plate, to the same one: it comes first now.
    await phone.tap('Plateau');
    await studio.plates.duplicate(0);
    await phone.wait();
    await phone.tap(find.byTooltip('Tous les plateaux'));
    await tester.tap(find.text('Découper le reste'));
    await phone.until(() => find.text('Tout envoyer à l’imprimante').evaluate().isNotEmpty, seconds: 60);
    await phone.wait();
    await phone.tap('Tout envoyer à l’imprimante');
    first.silent = false;
    await phone.tap('Atelier');
    expect(find.textContaining('de l’imprimante « Atelier »'), findsOne);
    await phone.tap('Tout envoyer');
    await phone.until(() => first.received.length == 2);
    expect(second.received, hasLength(1));
    await phone.wait(400);

    // One plate, printed one object after the other: nothing can wait before a layer.
    await studio.plates.set(studio.scene.plate, 'print_sequence', 'by object');
    await phone.idle();
    await phone.until(() => find.text('Découper').evaluate().isNotEmpty || find.text('Redécouper').evaluate().isNotEmpty);
    await tester.tap(find.text(find.text('Découper').evaluate().isNotEmpty ? 'Découper' : 'Redécouper'));
    await phone.idle();
    await phone.tap(open);
    expect(find.textContaining('l’un après l’autre'), findsOne);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('what went wrong with one of the filaments, and where it is put right', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await studio.setFilaments([...studio.presets.filaments, studio.presets.filaments.first.copyWith(color: const Color(0xFFFFFFFF))]);
    await phone.wait();
    Future<void> fault(Fault what) async {
      await phone.tap(find.byTooltip('Menu'));
      await phone.scrollTo('Impression ratée');
      await phone.tap('Impression ratée');
      await phone.scrollTo(what.title, within: find.byType(Scrollable).last);
      await phone.tap(what.title);
      await phone.wait(400);
    }

    Future<void> go(String what, Type page) async {
      await phone.scrollTo(what, within: find.byType(Scrollable).last);
      await phone.tap(find.text('Ouvrir').hitTestable().first);
      await phone.idle();
      expect(find.byType(page), findsOne);
      await phone.back();
    }

    await fault(Fault.colours);
    await go('Purger davantage', PurgePage);
    await phone.back();
    await phone.back();
    await fault(Fault.ripples);
    await go('Refaire mesurer les vibrations', PrintersPage);
    await phone.back();
    await phone.back();

    // The change goes to the filament that is chosen.
    await fault(Fault.strings);
    final chips = find.byType(ChoiceChip);
    expect(chips, findsNWidgets(2));
    expect(tester.widgetList<ChoiceChip>(chips).map((c) => c.selected), [true, false]);
    await phone.tap(chips.last);
    expect(tester.widgetList<ChoiceChip>(chips).map((c) => c.selected), [false, true]);
    await phone.shoot('166-second-filament');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a printer that no longer answers while it is followed', (tester) async {
    final printer = FakeKlipper()
      ..state = 'printing'
      ..progress = .5
      ..file = 'a.gcode';
    await printer.open();
    final phone = await Phone.ready(tester, folder);
    final follow = PrintFollow(phone.studio, pace: const Duration(milliseconds: 250), silence: const Duration(seconds: 3));
    addTearDown(follow.dispose);
    final device = phone.device;
    await follow.begin(SavedPrinter(kind: PrinterKind.klipper, name: 'Neptune', host: printer.host));
    await phone.until(() => device.followed.lastOrNull?.contains('50\u00A0%') ?? false);
    expect(device.alerts, isEmpty);

    // Lost for a moment: the notification says it, and keeps what was known.
    await printer.close();
    await phone.until(() => device.followed.last.contains('Ne répond pas en ce moment. Dernière nouvelle : 50\u00A0%'));
    expect(follow.printers, isNotEmpty);
    expect(device.alerts, isEmpty);

    // For too long: the user is told, once.
    await phone.until(() => follow.printers.isEmpty);
    expect(device.alerts.single, startsWith('L’imprimante ne répond plus\nNeptune : '));
    await phone.wait(600);
    expect(device.alerts, hasLength(1));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('the app is left on the page of the printer, then found again', (tester) async {
    final klipper = FakeKlipper()
      ..state = 'printing'
      ..progress = .5;
    await klipper.open();
    addTearDown(klipper.close);
    final home = FakeHomeAssistant();
    await home.open();
    addTearDown(home.close);
    final near = await FakeCentauri.atHome();
    if (near == null) return;
    final phone = await Phone.ready(tester, folder);

    Future<void> leaveAndComeBack(SavedPrinter printer, void Function() news, String told) async {
      openPage<void>(tester.element(find.byTooltip('Menu')), MonitorPage(printer: printer)).ignore();
      await phone.until(() => find.textContaining('50').evaluate().isNotEmpty, seconds: 20);
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      news();
      for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await phone.until(() => find.textContaining(told).evaluate().isNotEmpty, seconds: 20);
      await phone.back();
    }

    await leaveAndComeBack(SavedPrinter(kind: PrinterKind.klipper, name: 'Neptune', host: klipper.host), () => klipper.progress = .75, '75');
    home.values.addAll({'sensor.current_status': 'printing', 'sensor.print_status': 'printing', 'sensor.percent_complete': '50'});
    await leaveAndComeBack(
      SavedPrinter(kind: PrinterKind.homeAssistant, name: 'De loin', host: home.url, code: 'long', serial: 'entry1', longLived: true),
      () => home.change({'sensor.percent_complete': '75'}),
      '75',
    );
    // This one gets tired of too many connections: none is kept meanwhile.
    near
      ..status = 2
      ..detail = 2075
      ..progress = 50;
    await leaveAndComeBack(
      const SavedPrinter(kind: PrinterKind.centauri2, name: 'Atelier', host: '127.0.0.1', code: 'secret', serial: 'SN1'),
      () => near.progress = 75,
      '75',
    );
    await phone.stop();
  }, skip: noEngine != false);
}
