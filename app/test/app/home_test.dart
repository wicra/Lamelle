import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/glass.dart';
import 'package:slicer_mobile/ui/profiles_view.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('an empty plate offers a way to start, and the last projects', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    expect(find.text('Que voulez-vous imprimer ?'), findsOneWidget);
    expect(find.text('Reprendre'), findsNothing);
    await phone.shoot('60-start');
    await phone.tap('Formes');
    await phone.shoot('61-shapes');
    await phone.tap('Sphère');
    expect(studio.scene.instances, hasLength(1));
    expect(await studio.saveProject('Boule'), true);
    await studio.newProject();
    await phone.wait();
    expect(find.text('Reprendre'), findsOneWidget);
    await phone.shoot('62-recent');
    await phone.tap('Boule');
    expect((studio.projectName, studio.scene.instances.length), ('Boule', 1));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('lists the objects, hides and removes them', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    for (final (id, name) in [('cube', 'Cube'), ('cone', 'Cône'), ('cylinder', 'Cylindre')]) {
      await studio.addShape(id, name);
    }
    await studio.select({});
    await phone.wait();
    await phone.tap(find.byTooltip('Objets'));
    expect(find.text('3 objets'), findsOneWidget);
    await phone.tap(find.byTooltip('Ne pas imprimer').first);
    expect(studio.scene.instances.where((i) => !i.printable), hasLength(1));
    await phone.shoot('63-objects');
    await phone.tap(find.byTooltip('Supprimer').last);
    expect(studio.scene.instances, hasLength(2));
    await phone.tap('Cône');
    expect(studio.selectedObjects.single.name, 'Cône');
    await phone.shoot('64-one-object');
    await phone.tap(find.byTooltip('Supprimer'));
    expect(studio.scene.instances, hasLength(1));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('opens a drawing of a CAD software, or says that it cannot', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    final broken = File('${folder.path}/broken.step')..writeAsStringSync('ISO-10303-21; nothing else');
    phone.device.picked = [(path: broken.path, name: 'Abîmé.step')];
    await phone.tap('Ouvrir un fichier');
    expect(find.byType(SnackBar), findsOneWidget);
    expect(studio.scene.isEmpty, true);
    phone.device.picked = [(path: '${Directory.current.path}/test/fixtures/peg.step', name: 'Équerre.STEP')];
    await phone.tap('Ouvrir un fichier');
    expect(studio.scene.objects.single.name, 'Équerre');
    expect([for (final part in studio.scene.objects.single.volumes) part.name], ['Plate', 'Peg']);
    await phone.shoot('62-step');
    await studio.select({});
    await phone.wait();
    await phone.tap('Découper');
    expect(studio.result!.layers, 100);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('opens the plates of a project of the desktop, or only one', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    phone.device.picked = [(path: '${Directory.current.path}/test/fixtures/three-plates.3mf', name: 'Établi.3mf')];
    Future<void> open() async {
      await tester.tap(find.text('Ouvrir un fichier'));
      await phone.until(() => find.text('Que faut-il ouvrir ?').evaluate().isNotEmpty);
      await phone.wait();
    }

    await open();
    await phone.shoot('63-plates');
    expect(find.textContaining('Établi.3mf contient 3 plateaux.'), findsOneWidget);
    // Closed without a choice: nothing happens.
    await tester.binding.handlePopRoute();
    await phone.wait();
    await phone.idle();
    expect(studio.scene.isEmpty, true);
    await open();
    await phone.tap('Plateau 2');
    expect([for (final o in studio.scene.objects) o.name], ['tshape']);
    await studio.newProject();
    await phone.wait();
    await open();
    await phone.tap('Ouvrir les 3 plateaux');
    expect([for (final p in studio.scene.plates) (p.name, p.objects)], [('Socle', 1), ('', 1), ('Écrou & vis', 1)]);
    expect(studio.scene.plate, 0);
    expect(studio.scene.instances.every((i) => i.inside), true);
    expect(studio.projectName, 'Établi');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('the first tab has what most prints need', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await studio.addShape('cube', 'Cube');
    await studio.select({});
    await phone.wait();
    await phone.shoot('65-home');
    await phone.tap('Réglages');
    await phone.shoot('66-quick');
    Future<String> value(String key) async => '${((await studio.engine.call('config', {'type': 'print'}) as Map)['values'] as Map)[key]}';
    final other = studio.presets.prints.firstWhere((p) => p.name != studio.presets.print);
    await phone.tap(find.text(other.shortLabel).first);
    expect(studio.presets.print, other.name);
    await phone.tap(find.byTooltip('Une paroi de plus'));
    await phone.tap('Supports');
    expect(await value('enable_support'), '1');
    await phone.scrollTo('Seulement là où je peins');
    await phone.tap('Droits');
    expect(await value('support_type'), 'normal(auto)');
    await phone.tap('Seulement là où je peins');
    expect(await value('support_type'), 'normal(manual)');
    await phone.shoot('67-quick-changed');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('the look follows the phone, or the choice of the user', (tester) async {
    final phone = await Phone.ready(tester, folder);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    Brightness shown() => Theme.of(tester.element(find.text('Que voulez-vous imprimer ?'))).brightness;
    for (final b in Brightness.values) {
      tester.platformDispatcher.platformBrightnessTestValue = b;
      await phone.until(() => shown() == b);
    }
    await phone.tap(Icons.more_vert);
    await phone.shoot('68-menu');
    await phone.tap('Apparence');
    await phone.tap('Sombre');
    await phone.wait();
    expect((shown(), phone.studio.theme), (Brightness.dark, ThemeChoice.dark));
    await phone.shoot('69-dark');
    expect(find.byType(Glass), findsNothing);
    await phone.tap('Verre noir');
    await phone.wait();
    expect((shown(), phone.studio.look, phone.studio.prefs['theme']), (Brightness.dark, ThemeChoice.glass, 'glass'));
    expect(find.byType(Glass), findsWidgets);
    await phone.shoot('69-glass');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('what is told can be read: over the settings, above the keyboard, and once back', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await phone.tap(Icons.close);
    final told = find.textContaining('Un message assez long').hitTestable();
    void tell() => studio.notify('Un message assez long pour rester à l’écran pendant que l’on cherche un réglage, puis que l’on revient.');
    tell();
    await phone.wait();
    final button = tester.getRect(find.text('Découper'));
    expect(tester.getRect(told).bottom, lessThan(button.top - 20), reason: 'the buttons can still be touched');
    await phone.tap('Réglages');
    expect(told, findsNothing, reason: 'it was about the plate');
    tell();
    await phone.wait();
    expect(told, findsOneWidget, reason: 'over the settings');
    await tester.tap(find.widgetWithText(TextField, 'Chercher'));
    await phone.wait(700);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.getRect(told).bottom, lessThan(phone.free));
    await phone.shoot('68-told-typing');
    await phone.back();
    await phone.wait(700);
    expect(tester.getRect(told).bottom, lessThan(button.top - 20));
    await phone.shoot('68-told-back');
    // On its side, there is less height than what was under it.
    tell();
    await phone.wait();
    await tester.binding.setSurfaceSize(const Size(860, 400));
    tester.view.physicalSize = const Size(1720, 800);
    await phone.wait(700);
    await phone.shoot('68-told-turned');
    expect(tester.getRect(find.byIcon(Icons.close)).right, lessThan(tester.getRect(find.text('Ajouter')).left), reason: 'beside the buttons');
    expect(told, findsOneWidget);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('back while the app is working closes one page, not two', (tester) async {
    final phone = await Phone.ready(tester, folder);
    await phone.tap(find.byTooltip('Réglages d’impression'));
    await phone.tap('Standard');
    expect(find.byType(PrintProfiles), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(PrintProfiles), matching: find.text('Fin')));
    await tester.binding.handlePopRoute();
    await phone.idle();
    await phone.wait();
    expect(find.byType(PrintProfiles), findsNothing);
    expect(find.text('Chercher'), findsOneWidget, reason: 'the settings stay');
    expect(phone.studio.presets.printLabel, '0.12mm Fine');
    await phone.stop();
  }, skip: noEngine != false);
}
