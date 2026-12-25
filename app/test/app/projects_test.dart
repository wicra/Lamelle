import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('selects several objects and keeps the plate for the next start', (tester) async {
    var phone = await Phone.ready(tester, folder);
    for (final shape in ['Cube', 'Cylindre', 'Sphère']) {
      await phone.add(shape);
      await phone.tap(find.byTooltip('Ne plus sélectionner'));
    }
    await phone.tap(find.byTooltip('Objets'));
    await phone.tap('Disposer');
    expect(phone.studio.scene.instances.every((i) => i.inside), isTrue);
    final [a, b, ...] = phone.studio.scene.instances.toList();
    await phone.tapAt(phone.at(a.center[0], a.center[1], a.max[2]));
    expect(phone.studio.selection, {a.id});
    await tester.longPressAt(phone.at(b.center[0], b.center[1], b.max[2]));
    await phone.wait();
    expect(phone.studio.selection, {a.id, b.id});
    await phone.shoot('17-several');
    await phone.scrollTo('Plus', by: 60);
    await phone.tap('Plus');
    await phone.shoot('18-more');
    await phone.scrollTo('Assembler');
    await phone.tap('Assembler');
    expect(phone.studio.scene.objects, hasLength(2));
    await phone.back();
    await phone.tapAt(const Offset(390, 500));
    expect(phone.studio.selection, isEmpty);

    // Saved as a project, then a new start.
    await phone.tap(Icons.more_vert);
    await phone.shoot('19-menu');
    await phone.tap('Enregistrer le projet');
    await tester.enterText(find.byType(TextField), 'Mon essai');
    await phone.tap('Enregistrer');
    await phone.stop();

    phone = await Phone.start(tester, folder);
    expect(phone.studio.scene.objects.map((o) => o.name), ['Sphère', 'Cube']);
    expect(phone.studio.projectName, 'Mon essai');
    await phone.tap(Icons.more_vert);
    await phone.tap('Projets');
    await phone.shoot('20-projects');
    expect(find.text('Mon essai'), findsOneWidget);
    await phone.back();
    await phone.tap(Icons.more_vert);
    await phone.tap('Nouveau projet');
    await phone.tap('Vider');
    expect(phone.studio.scene.isEmpty, isTrue);
    await phone.tap(Icons.more_vert);
    await phone.tap('Projets');
    await phone.tap('Mon essai');
    expect(phone.studio.scene.objects, hasLength(2));
    await phone.stop();
  }, skip: noEngine != false);
}
