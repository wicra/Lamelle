import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/studio.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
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
}
