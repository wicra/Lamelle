import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/engine/engine.dart';
import 'package:slicer_mobile/engine/models.dart';
import 'package:slicer_mobile/state/calibration.dart';
import 'package:slicer_mobile/state/remedies.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/calibration_view.dart';
import 'package:slicer_mobile/ui/filaments_view.dart';
import 'package:slicer_mobile/ui/printers_view.dart';
import 'package:slicer_mobile/ui/purge_page.dart';
import 'package:slicer_mobile/ui/remedies_page.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import '../support.dart';

/// The choices that are rarely made: each must do what it says.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  Future<ConfigValues> config(Studio studio, String type, [int slot = 0]) async =>
      ConfigValues(await studio.engine.call('config', {'type': type, if (type == 'filament') 'slot': slot}) as Json);

  /// Moves the only slider of [within] to a part of its length.
  Future<void> slideTo(Phone phone, Finder slider, double part) async {
    final box = phone.tester.getRect(slider);
    await phone.drag(box.center, Offset(box.left + box.width * part, box.center.dy));
    await phone.idle();
  }

  testWidgets('a setting is explained, put back, and written on several lines', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.tap(find.byTooltip('Réglages d’impression'));
    await phone.tap(find.byTooltip('Niveau de détail'));
    await phone.tap('Simple');
    expect(studio.level, 0);
    await phone.tap(find.byTooltip('Niveau de détail'));
    await phone.tap('Expert');
    expect(studio.level, 2);

    await phone.tap('Solidité');
    await phone.tap('Nombre de parois');
    expect(find.text('wall_loops'), findsOneWidget);
    await phone.shoot('300-explained');
    await phone.back();
    await phone.type('Nombre de parois', '5');
    expect(studio.presets.printDirty, isTrue);
    await phone.tap(find.byTooltip('Revenir à la valeur enregistrée'));
    expect(studio.presets.printDirty, isFalse);

    await phone.write(find.byType(TextField).first, 'post-traitement');
    if (find.text('Vide').evaluate().isEmpty) await phone.write(find.byType(TextField).first, 'notes');
    await phone.tap(find.text('Vide').first);
    await phone.write(find.byType(TextField).last, 'une ligne\nune autre', done: false);
    await phone.shoot('301-lines');
    await phone.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextButton)).last);
    expect(find.text('une ligne'), findsOneWidget);
    expect(studio.presets.printDirty, isTrue);
    await phone.tap('Annuler les modifs');
    expect(studio.presets.printDirty, isFalse);
    expect(find.text('une ligne'), findsNothing);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('the settings most used', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await studio.select({});
    await phone.wait();
    await phone.tap(find.byTooltip('Réglages d’impression'));
    final infill = find.byWidgetPredicate((w) => w is Slider && w.divisions == 20);
    await phone.show(infill);
    await slideTo(phone, infill, .5);
    final percent = double.parse((await config(studio, 'print')).text('sparse_infill_density').replaceFirst('%', ''));
    expect(percent, inInclusiveRange(40, 60));
    await phone.scrollTo('Supports');
    await phone.tap('Supports');
    await phone.scrollTo('Seulement là où je peins');
    final only = find.descendant(
      of: find.ancestor(of: find.text('Seulement là où je peins'), matching: find.byType(Row)).first,
      matching: find.byType(Switch),
    );
    await phone.tap(only);
    expect((await config(studio, 'print')).text('support_type'), contains('manual'));
    await phone.tap(only);
    expect((await config(studio, 'print')).text('support_type'), contains('auto'));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('what to try, for each filament and in its own page', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    // Another profile: two filaments of the same one share its settings, as on the desktop.
    final first = studio.presets.filaments.single;
    await studio.setFilaments([first, first.copyWith(preset: 'Elegoo PETG @EC2')]);
    double heat(ConfigValues of) => double.parse(of.text('nozzle_temperature'));
    final before = heat(await config(studio, 'filament', 1));
    openPage<void>(tester.element(find.byTooltip('Menu')), const RemediesPage(fault: Fault.strings)).ignore();
    await phone.until(() => find.byType(ChoiceChip).evaluate().length == 2);
    await phone.tap(find.byType(ChoiceChip).last);
    await phone.tap(find.text('Appliquer').first);
    expect(studio.presets.filaments.map((f) => f.dirty), [false, true]);
    expect(heat(await config(studio, 'filament', 1)), before - 5);
    await phone.shoot('302-second-filament');
    // Going to the other one does not lose, without a word, what was just changed.
    await phone.tap(find.byType(ChoiceChip).first);
    expect(find.byType(AlertDialog), findsOneWidget);
    await phone.back();
    expect(heat(await config(studio, 'filament', 1)), before - 5);
    await phone.back();

    // Each page that a remedy sends to.
    final seen = <Place>{};
    for (final fault in Fault.values) {
      for (final remedy in remediesFor(fault)) {
        final place = remedy.place;
        if (place == null || !seen.add(place)) continue;
        openPage<void>(tester.element(find.byTooltip('Menu')), RemediesPage(fault: fault)).ignore();
        await phone.wait(500);
        await phone.scrollTo(
          remedy.title,
          within: find.descendant(of: find.byType(RemediesPage), matching: find.byType(Scrollable)).first,
        );
        final card = find.ancestor(of: find.text(remedy.title), matching: find.byType(Container)).first;
        final button = find.descendant(of: card, matching: find.byType(FilledButton));
        await phone.show(button);
        await phone.tap(button);
        await phone.wait(500);
        switch (place) {
          case Place.purge:
            expect(find.byType(PurgePage), findsOneWidget);
          case Place.control || Place.printer:
            expect(find.byType(PrintersPage), findsOneWidget); // none is linked yet
          case Place.compare:
            expect(find.byType(RemediesPage), findsNothing);
            expect(find.byType(BottomSheet), findsOneWidget);
        }
        while (find.byType(RemediesPage, skipOffstage: false).evaluate().isNotEmpty || find.byType(BottomSheet).evaluate().isNotEmpty) {
          await phone.back();
          await phone.idle();
        }
      }
    }
    expect(seen, Place.values.toSet());
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('the purge between two filaments, by hand', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await studio.addFilament();
    openPage<void>(tester.element(find.byTooltip('Menu')), const PurgePage()).ignore();
    await phone.until(() => find.text('Dans le remplissage').evaluate().isNotEmpty);
    await phone.tap('Dans le remplissage');
    expect((await config(studio, 'print')).text('flush_into_infill'), '1');
    final cell = find.bySemanticsLabel(RegExp('^Du filament 1 au filament 2'));
    await phone.show(cell);
    await phone.tap(cell);
    await phone.write(find.byType(TextField).last, '123');
    expect(find.text('123'), findsOneWidget);
    await phone.tap(find.text('123'));
    await phone.shoot('303-purge');
    await phone.tap('Automatique');
    expect(find.text('123'), findsNothing);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('one shape out of several parts, and fewer triangles', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    Future<void> part(String shape) async {
      await studio.addPart(studio.scene.objects.single, Role.part, shape, shape: shape);
      await phone.idle();
    }

    for (final shape in ['cylinder', 'sphere']) {
      await part(shape);
    }
    expect(studio.scene.objects.single.solids, hasLength(3));
    await studio.selectPart(studio.scene.objects.single.solids.first.id);
    await phone.wait();
    await phone.tap('Plus');
    await phone.tap('Combiner avec une autre partie');
    final others = find.descendant(of: find.byType(BottomSheet), matching: find.byType(ChoiceChip));
    expect(others, findsNWidgets(2));
    await phone.tap(others.last);
    final second = studio.scene.objects.single.solids.last.name;
    await phone.tap(Icons.join_inner);
    expect(find.textContaining('Il ne restera que'), findsOneWidget);
    await phone.tap('Garder aussi « $second »');
    await phone.shoot('304-combine-several');
    await phone.tap(find.widgetWithText(FilledButton, 'Combiner'));
    expect(studio.scene.objects.single.solids, hasLength(3)); // the second is kept

    await studio.selectPart(studio.scene.objects.single.solids.last.id);
    await phone.wait();
    final before = studio.part!.triangles;
    await phone.tap('Plus');
    await phone.scrollTo('Alléger');
    await phone.tap('Alléger');
    await phone.tap(find.widgetWithText(FilledButton, 'Alléger'));
    expect(studio.part!.triangles, lessThan(before));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('everything at once from the list, and what is left out of the print', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await studio.select({});
    await phone.wait();
    await phone.add('Cylindre');
    await studio.select({});
    await phone.wait();
    await phone.tap(find.byTooltip('Objets'));
    await phone.tap('Tout sélectionner');
    expect(studio.selection, hasLength(2));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a brush for a rough surface, and the slopes that need a support', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Sphère');
    Future<void> brush() async {
      await phone.scrollTo('Peindre', within: find.byType(Scrollable).last, by: 60);
      await phone.tap('Peindre');
    }

    await brush();
    await phone.tap('Surface rugueuse');
    expect(find.text('Rugueux'), findsOneWidget);
    await phone.shoot('305-rough');
    await phone.drag(phone.at(122, 128, 17), phone.at(134, 128, 17));
    await phone.tap('Terminé');
    await brush();
    await phone.tap('Supports');
    await phone.tap('Sans support');
    await phone.tap('Avec support');
    await slideTo(phone, find.bySemanticsLabel('Pente des surplombs à peindre'), .5);
    await phone.tap(find.textContaining('Peindre à'));
    expect(studio.scene.objects.single.volumes.single.painted, isNotEmpty);
    await phone.tap('Terminé');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('the choices of the test prints', (tester) async {
    final phone = await Phone.ready(tester, folder);
    Future<void> open(Test test) async {
      openPage<void>(tester.element(find.byTooltip('Menu')), CalibrationTestPage(test: test)).ignore();
      await phone.until(() => find.text('Créer l’objet').evaluate().isNotEmpty);
    }

    await open(Test.flow);
    await phone.tap('Réglage fin');
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
    await phone.back();

    await open(Test.pressure);
    await phone.type('Par mm', '0,005');
    await phone.type('À', '0');
    final create = find.widgetWithText(FilledButton, 'Créer l’objet');
    expect(tester.widget<FilledButton>(create).onPressed, isNull);
    await phone.shoot('306-calibration-refused');
    await phone.back();

    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('the colours at hand', (tester) async {
    final phone = await Phone.ready(tester, folder);
    openPage<void>(tester.element(find.byTooltip('Menu')), const FilamentSettingsPage(slot: 0)).ignore();
    await phone.idle();
    await phone.back();
    await phone.tap('PLA');
    await phone.tap(find.bySemanticsLabel(RegExp('^Bleu')));
    expect(formatColor(phone.studio.presets.filaments.single.color), Studio.swatches[3]);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('the app is left and found again', (tester) async {
    final phone = await Phone.ready(tester, folder);
    await phone.add('Cube');
    await phone.studio.select({});
    await phone.wait();
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await Future<void>.delayed(const Duration(milliseconds: 300)); // nothing is drawn meanwhile
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await phone.wait();
    await phone.tap('Découper');
    expect(phone.studio.result, isNotNull);
    await phone.stop();
  }, skip: noEngine != false);
}
