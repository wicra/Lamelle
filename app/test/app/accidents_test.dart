import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/printers.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/monitor_page.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import '../fake_klipper.dart';
import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // the stand-in is a real server
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));
  File data(String name) => File('${folder.path}/data/$name')..parent.createSync(recursive: true);

  testWidgets('a damaged plate is put aside and the app starts', (tester) async {
    data('current.3mf').writeAsStringSync('not a project');
    final phone = await Phone.ready(tester, folder);
    expect(phone.studio.scene.isEmpty, isTrue);
    expect(find.textContaining('sous le nom « Plateau récupéré »'), findsOneWidget);
    await phone.shoot('80-damaged');
    expect(data('projects/Plateau récupéré.3mf').readAsStringSync(), 'not a project');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a second damaged plate does not take the place of the first, nor do other damaged files stop the app', (tester) async {
    data('projects/Plateau récupéré.3mf')
      ..parent.createSync()
      ..writeAsStringSync('the first');
    data('current.3mf').writeAsStringSync('the second');
    data('printers.json').writeAsStringSync('[{"kind');
    final phone = await Phone.ready(
      tester,
      folder,
      prefs: {
        'session': {'printer': 'A printer that is gone'},
      },
    );
    expect(find.textContaining('sous le nom « Plateau récupéré 2 »'), findsOneWidget);
    expect(data('projects/Plateau récupéré.3mf').readAsStringSync(), 'the first');
    expect(data('projects/Plateau récupéré 2.3mf').readAsStringSync(), 'the second');
    expect(phone.studio.savedPrinters, isEmpty);
    await phone.add('Cube');
    expect(phone.studio.scene.objects, hasLength(1));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('one plate that cannot be sliced does not stop the others', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await studio.plates.duplicate(0);
    await studio.plates.duplicate(0);
    // The one in the middle goes through the ground.
    await studio.plates.bring(studio.scene.plates[1].id);
    await studio.edit('printable', {
      'instances': [studio.scene.objects.single.instances.single.id],
      'value': false,
    });
    await studio.sliceAll();
    await phone.wait();
    expect([for (final p in studio.scene.plates) p.sliced?.fresh ?? false], [true, false, true]);
    expect(find.textContaining('Plateau 2 : Rien ne s’imprimerait'), findsOneWidget);
    await phone.shoot('87-one-refused');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a printer that refuses an order, then is gone, then is back', (tester) async {
    final printer = FakeKlipper()
      ..state = 'printing'
      ..progress = .5;
    await printer.open();
    addTearDown(printer.close);
    final phone = await Phone.ready(tester, folder);
    openPage<void>(
      tester.element(find.byTooltip('Menu')),
      MonitorPage(
        printer: SavedPrinter(kind: PrinterKind.klipper, name: 'Neptune', host: printer.host),
      ),
    ).ignore();
    await phone.until(() => find.text('Pause').evaluate().isNotEmpty);
    printer.refuses = 'Shutdown due to MCU';
    await tester.tap(find.text('Pause'));
    await phone.until(() => find.textContaining('Shutdown due to MCU').evaluate().isNotEmpty);
    expect(printer.state, 'printing');
    expect(find.text('Pause'), findsOneWidget, reason: 'it can be asked again');
    printer.refuses = null;

    printer.silent = true;
    await phone.until(() => find.textContaining('n’a pas répondu').evaluate().isNotEmpty, seconds: 20);
    await phone.shoot('88-gone');
    printer.silent = false;
    await phone.until(() => find.textContaining('n’a pas répondu').evaluate().isEmpty, seconds: 20);
    await tester.tap(find.text('Pause'));
    await phone.until(() => printer.state == 'paused');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a plate that made the app crash is not opened again', (tester) async {
    data('current.3mf').writeAsStringSync('dangerous');
    final phone = await Phone.ready(tester, folder, prefs: {'opening': true});
    expect(data('projects/Plateau récupéré.3mf').existsSync(), isTrue);
    expect(phone.studio.prefs['opening'], isFalse);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('the screen has no size for a moment, as when Android makes it again', (tester) async {
    Future<void> lose() async {
      await tester.binding.setSurfaceSize(Size.zero);
      tester.view.physicalSize = Size.zero;
      await tester.pump(const Duration(milliseconds: 100));
      await tester.binding.setSurfaceSize(const Size(400, 860));
      tester.view.physicalSize = const Size(800, 1720);
      await tester.pump(const Duration(milliseconds: 100));
    }

    final phone = await Phone.start(tester, folder);
    await lose();
    await phone.tap('Centauri 2');
    await phone.tap('0,4 mm');
    await phone.until(() => find.text('Plus tard').hitTestable().evaluate().isNotEmpty);
    await phone.tap('Plus tard');
    await lose();
    await phone.tap('Formes');
    await lose();
    await phone.tap('Cube');
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    await phone.tap('Réglages');
    await lose();
    expect(find.text('Essentiel'), findsOneWidget); // still open
    await phone.back();
    await phone.tap('Découper');
    await lose();
    expect(phone.studio.result, isNotNull);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a file opened with the app before the first choice of a printer waits for it', (tester) async {
    data('app.json').writeAsStringSync('{"broken');
    final cube = (path: '${Directory.current.path}/test/fixtures/cube-30mm.stl', name: 'Boîte.stl');
    final phone = await Phone.start(tester, folder, given: cube);
    await phone.tap('Centauri 2');
    await phone.tap('0,4 mm');
    await phone.until(() => phone.studio.scene.objects.length == 1);
    expect(phone.studio.projectName, 'Boîte');

    // Then others, one of which is not a model.
    final text = data('notes.stl')..writeAsStringSync('hello');
    phone.device.given
      ..add((path: text.path, name: 'notes.stl'))
      ..add(cube);
    await phone.until(() => phone.studio.scene.objects.length == 2);
    expect(find.byType(SnackBar), findsOneWidget);
    await phone.shoot('81-not-a-model');
    expect(phone.studio.stage, Stage.prepare);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a large drawing tells where it is, and can be stopped', (tester) async {
    // Many solids in one file.
    final [head, rest] = File('test/fixtures/peg.step').readAsStringSync().split('DATA;\n');
    final [body, tail] = rest.split('ENDSEC;');
    final number = RegExp(r'#(\d+)'), drawing = data('Dessin.step'), text = StringBuffer('${head}DATA;\n');
    for (var copy = 0; copy < 500; copy++) {
      text.write(body.replaceAllMapped(number, (m) => '#${int.parse(m[1]!) + copy * 1000}'));
    }
    drawing.writeAsStringSync('${text}ENDSEC;$tail');

    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    phone.device.picked = [(path: drawing.path, name: 'Dessin.step')];
    await tester.tap(find.text('Ouvrir un fichier'));
    await phone.until(() => find.textContaining('Lecture de la pièce').evaluate().isNotEmpty);
    while (studio.percent <= 0) {
      await phone.wait(30);
    }
    await phone.shoot('120-reading');
    await tester.tap(find.text('Annuler'));
    await phone.idle();
    expect(studio.scene.isEmpty, true);
    expect(studio.reading, null);
    expect(find.byType(SnackBar), findsNothing, reason: 'the user knows, having asked for it');

    phone.device.picked = [(path: drawing.path, name: 'Dessin.step')];
    await phone.tap('Ouvrir un fichier');
    await phone.idle();
    expect(studio.scene.objects.single.name, 'Dessin');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('tells that it stopped by itself, once, with a report that names nothing', (tester) async {
    Map<String, Object?> stop(int minute, int reason, {bool seen = true}) => {
      'at': DateTime(2026, 12, 25, 10, minute).millisecondsSinceEpoch,
      'reason': reason,
      'seen': seen,
      'memory': 900,
      'text': 'Input dispatching timed out',
      'trace': '"main" prio=5 waiting\n  native: #00 pc 0012 /data/app/x/libslicer_engine.so (Slic3r::Print::process(int, bool)+12)\n  at android.os.MessageQueue.next(MessageQueue.java:1)',
    };
    // The phone tells the last one first. That one is only the user who left the app.
    final phone = await Phone.ready(tester, folder, stops: [stop(30, 10), stop(20, 6), stop(10, 3, seen: false)]);
    await phone.until(() => find.textContaining('L’app ne répondait plus la dernière fois').evaluate().isNotEmpty);
    await phone.shoot('121-stopped');
    await phone.tap('Signaler');
    await phone.until(() => find.textContaining('Téléphone :').evaluate().isNotEmpty);
    await phone.type('Que faisiez-vous ?', 'Je tournais une grande pièce');
    await phone.shoot('122-ticket');
    await phone.tap('Écrire le ticket');
    final page = phone.device.browsed.single, told = page.queryParameters;
    expect('$page', startsWith('https://github.com/wicra/Lamelle/issues/new?template=probleme.yml'));
    expect((told['title'], told['fait']), ('L’app ne répondait plus : Slic3r::Print::process', 'Je tournais une grande pièce'));
    expect(told['rapport'], contains('L’app ne répondait plus, 900 Mo\nSlic3r::Print::process\nandroid.os.MessageQueue.next'));
    expect(told['rapport'], isNot(contains('waiting')), reason: 'anyone can read it: only names of functions');
    await phone.add('Cube');
    expect(await phone.studio.troubles.look(), null, reason: 'said once');
    phone.studio.projectName = 'Cadeau secret';
    await phone.studio.troubles.share();
    final (name, bytes) = phone.device.shared.last;
    final report = utf8.decode(bytes);
    expect(name, 'rapport-lamelle.txt');
    for (final part in ['Téléphone :', 'Dessin :', 'Mémoire :', 'L’app ne répondait plus, 900 Mo', '"main" prio=5 waiting']) {
      expect(report, contains(part));
    }
    for (final private in ['secret', 'Cube', folder.path]) {
      expect(report, isNot(contains(private)));
    }
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('what nobody expected is told in plain words, and can be reported without naming anything', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    expect(await studio.edit('model.add', {'ready': '/sdcard/cadeau-secret.stl'}), false);
    await phone.until(() => find.textContaining('Quelque chose d’imprévu est arrivé').evaluate().isNotEmpty);
    await phone.shoot('123-unexpected');
    await phone.tap('Signaler');
    await phone.until(() => find.textContaining('Téléphone :').evaluate().isNotEmpty);
    await phone.type('Que faisiez-vous ?', 'J’ouvrais un modèle');
    await phone.tap('Écrire le ticket');
    final told = phone.device.browsed.single.queryParameters;
    expect(told['title'], 'J’ouvrais un modèle');
    expect(told['rapport'], contains('Imprévu : model.add : Unknown model: …'));
    expect(told['rapport'], isNot(contains('secret')));
    expect(studio.scene.objects.single.name, contains('Cube'), reason: 'the plate is as it was');
    // What the phone refuses comes from it in English.
    for (final (path, words) in [
      ('${folder.path}/nowhere.stl', 'Ce fichier n’est plus là.'),
      (folder.path, 'Le téléphone n’a pas laissé l’app lire ou écrire ce fichier.'),
    ]) {
      await tester.runAsync(() => studio.run(() => File(path).readAsBytes()));
      await phone.until(() => find.text(words).evaluate().isNotEmpty);
    }
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('gives memory back when the phone needs it, and loses nothing', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    await phone.tap('Découper');
    final made = studio.result!;
    tester.binding.handleMemoryPressure();
    await phone.wait(300);
    await phone.idle();
    expect(studio.result, same(made));
    await phone.tap(find.byTooltip('Enregistrer le G-code'));
    expect(phone.device.shared.last.$2.length, made.bytes);
    await phone.tap('Plateau');
    await studio.addShape('sphere', 'Boule');
    await studio.select({});
    await phone.wait();
    await phone.tap('Découper');
    expect(studio.result!.grams, greaterThan(made.grams));
    await phone.stop();
  }, skip: noEngine != false);
}
