import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/engine/models.dart';
import 'package:slicer_mobile/state/printers.dart';
import 'package:slicer_mobile/state/remedies.dart';
import 'package:slicer_mobile/ui/advisor_sheet.dart';
import 'package:slicer_mobile/ui/parts_bar.dart';
import 'package:slicer_mobile/ui/printers_view.dart';

import '../fake_centauri.dart';
import '../fake_home_assistant.dart';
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
    final printer = FakeCentauri();
    try {
      await printer.open(mqttPort: 1883, webPort: 80, searchPort: 52700, videoPort: 8080);
    } on SocketException catch (e) {
      markTestSkipped('Needs the ports of a printer: $e');
      return;
    }
    addTearDown(printer.close);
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
}
