import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/state/waste.dart';
import 'package:slicer_mobile/ui/waste_sheet.dart';

import '../support.dart';
import '../visit.dart';

/// Two small cubes, each in its colour, sliced layer by layer.
Future<void> _twoColours(Phone phone) async {
  final studio = phone.studio;
  await phone.add('Cube');
  await studio.setFilaments([...studio.presets.filaments, studio.presets.filaments.first.copyWith(color: const Color(0xFFFFFFFF))]);
  await studio.select({});
  await phone.wait();
  await phone.add('Cube');
  for (final object in studio.scene.objects) {
    await studio.edit('scale', {
      'instances': [object.instances.single.id],
      'by': [.5, .5, .5],
    });
  }
  await studio.edit('extruder', {
    'objects': [studio.scene.objects.last.id],
    'extruder': 2,
  });
  await studio.select({});
  await studio.slice();
  await phone.wait();
}

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('says what goes to the bin between two colours, and how to throw away less', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await _twoColours(phone);
    expect(studio.stage, Stage.preview);
    final before = studio.result!;
    expect(before.filamentChanges, greaterThan(20));
    expect(find.textContaining('jetés entre les couleurs'), findsOneWidget);
    await phone.shoot('210-waste-told');

    // Closed: no more of it for this slicing, except in its details.
    await phone.tap(find.byTooltip('Fermer le conseil'));
    expect(find.textContaining('jetés entre les couleurs'), findsNothing);
    await phone.tap('matière');
    await phone.scrollTo('Jeter moins');
    await tester.tap(find.text('Jeter moins'));
    await phone.until(() => find.text('Un objet après l’autre').evaluate().isNotEmpty);
    await phone.until(() => find.byType(LinearProgressIndicator).evaluate().isEmpty);
    await phone.wait(600);
    await phone.shoot('211-waste-ways');
    expect(find.text('Purger un peu moins'), findsOneWidget);
    expect(identical(studio.result, before), isTrue, reason: 'nothing changes until one is chosen');

    await tester.tap(find.descendant(of: find.byType(WasteSheet), matching: find.text('Appliquer')).first);
    await phone.until(() => !studio.slicing && !identical(studio.result, before) && !studio.outdated);
    await phone.wait(600);
    expect(studio.result!.filamentChanges, lessThan(3));
    expect(studio.result!.wasted, lessThan(before.wasted / 5));
    expect(find.textContaining('jetés entre les couleurs'), findsNothing);
    await phone.shoot('212-waste-less');

    // One step to undo.
    await studio.undo();
    await studio.slice();
    await phone.wait();
    expect(studio.result!.filamentChanges, before.filamentChanges);
    await phone.stop();
  }, skip: noEngine != false);

  onEveryScreen('waste', () => folder, (phone, visit) async {
    await _twoColours(phone);
    await visit.check('told');
    await phone.tester.tap(find.text('Jeter moins').first);
    await phone.until(() => find.text('Un objet après l’autre').evaluate().isNotEmpty);
    await phone.until(() => find.byType(LinearProgressIndicator).evaluate().isEmpty);
    await phone.wait(600);
    await visit.pages('ways');
  });
}
