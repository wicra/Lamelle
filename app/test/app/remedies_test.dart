import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/engine/engine.dart';
import 'package:slicer_mobile/engine/models.dart';
import 'package:slicer_mobile/state/calibration.dart';
import 'package:slicer_mobile/state/remedies.dart';
import 'package:slicer_mobile/ui/calibration_view.dart';
import 'package:slicer_mobile/ui/remedies_page.dart';

import '../support.dart';
import '../visit.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('every remedy changes real settings, step by step, and stops where it is wise', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    Future<ConfigValues> now(String type) async => ConfigValues(await studio.engine.call('config', {'type': type}) as Json);
    for (final printer in ['Elegoo Centauri 2 0.4 nozzle', 'Elegoo Neptune 4 Pro 0.4 nozzle', 'Elegoo Neptune 4 Max 0.8 nozzle']) {
      await studio.engine.call('printer.select', {'preset': printer});
      for (final fault in Fault.values) {
        final remedies = remediesFor(fault);
        expect(remedies, isNotEmpty);
        for (final remedy in remedies.where((r) => r.type != null)) {
          final about = '$printer, ${fault.name}, ${remedy.title}';
          var steps = 0;
          for (; steps < 40; steps++) {
            final change = remedy.change(await now(remedy.type!));
            if (change.isEmpty) break;
            expect(await studio.setProfile(remedy.type!, valuesOf(change)), isTrue, reason: about);
            final after = await now(remedy.type!);
            for (final MapEntry(:key, :value) in change.entries) {
              final text = after.text(key).replaceFirst('%', '');
              if (value.to case final double to) {
                expect(double.parse(text), closeTo(to, .001), reason: '$about: $key');
              } else {
                expect(text, value.to, reason: '$about: $key');
              }
            }
          }
          expect(steps, lessThan(40), reason: '$about never stops');
        }
        await studio.engine.call('printer.select', {'preset': printer}); // back to the settings of the profiles
      }
    }
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('from what is wrong to what to change', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    Future<String> value(String type, String key) async => ConfigValues(await studio.engine.call('config', {'type': type}) as Json).text(key);
    await phone.add('Cube');
    await studio.select({});
    await phone.wait();
    await phone.tap(find.byTooltip('Menu'));
    await phone.scrollTo('Impression ratée');
    await phone.tap('Impression ratée');
    await phone.shoot('220-faults');
    await phone.tap(Fault.loose.title);
    await phone.wait(400);
    await phone.shoot('221-loose');
    expect(await value('print', 'brim_type'), isNot('outer_only'));
    await phone.tap(find.text('Appliquer').first);
    await phone.wait(400);
    expect(await value('print', 'brim_type'), 'outer_only');
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    await phone.shoot('222-brim-added');

    await phone.back();
    await phone.tap(Fault.strings.title);
    await phone.wait(400);
    expect(find.textContaining('De 210 à 205 °C'), findsOneWidget);
    await phone.tap(find.text('Appliquer').first);
    await phone.wait(400);
    expect(await value('filament', 'nozzle_temperature'), '205');
    await phone.tap(find.text('Tester').first);
    await phone.wait(400);
    expect(tester.widget<CalibrationTestPage>(find.byType(CalibrationTestPage)).test, Test.retraction);
    await phone.stop();
  }, skip: noEngine != false);

  onEveryScreen('faults', () => folder, (phone, visit) async {
    await phone.tap(find.byTooltip('Menu'));
    await phone.scrollTo('Impression ratée');
    await phone.tap('Impression ratée');
    await phone.until(() => find.byType(FaultsPage).evaluate().isNotEmpty);
    await visit.pages('list');
    await phone.scrollTo(
      Fault.weak.title,
      within: find.descendant(of: find.byType(FaultsPage), matching: find.byType(Scrollable)).first,
    );
    await phone.tap(Fault.weak.title);
    await phone.wait(500);
    await visit.pages('weak');
  });
}
