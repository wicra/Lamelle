import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/engine/models.dart' hide Scene;
import 'package:slicer_mobile/state/guide.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/state/waste.dart';
import 'package:slicer_mobile/ui/discover.dart';
import 'package:slicer_mobile/ui/guide_card.dart';
import 'package:slicer_mobile/ui/scenes.dart';

import '../support.dart';

/// The guide about pieces that each have their own colour.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  Future<void> open(Phone phone) async {
    await phone.tap(find.byTooltip('Menu'));
    await phone.tap('Découvrir');
    await phone.scrollTo(
      ideas[Scene.pieces]!.$1,
      within: find.descendant(of: find.byType(DiscoverPage), matching: find.byType(Scrollable)).first,
    );
    await phone.tap(ideas[Scene.pieces]!.$1);
    await phone.idle();
  }

  Finder inCard(String text) => find.descendant(of: find.byType(GuideCard), matching: find.textContaining(text));

  test('the filaments that are there serve first', () {
    FilamentSlot slot(String color, [String type = 'PLA']) => FilamentSlot.of(preset: 'p', color: parseColor(color), type: type);
    // A single one, white: it is the middle of the logo.
    var found = ColorGuide.spoolsFor([slot('#FFFFFF')]);
    expect(found.chosen, [2, 3, 1, 4]);
    expect(found.all, hasLength(4));
    // Four of them: they are what the user prints with.
    found = ColorGuide.spoolsFor([slot('#D9C09A'), slot('#FFFFFF'), slot('#212121'), slot('#7A4A2B')]);
    expect(found.all, hasLength(4));
    expect((found.chosen[0], found.chosen[2]), (3, 2));
    expect(found.chosen.toSet(), {1, 2, 3, 4});
    // Of a colour that the logo does not have, alone: it is left aside.
    found = ColorGuide.spoolsFor([slot('#1E88E5')]);
    expect(found.chosen, [2, 3, 4, 5]);
    // Another material does not go with the others.
    found = ColorGuide.spoolsFor([slot('#212121'), slot('#FFFFFF', 'PETG')]);
    expect(found.chosen, [1, 3, 4, 5]);
    expect(found.all.skip(2).map((f) => f.type), everyElement('PLA'));
  });

  testWidgets('step by step, all by hand', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await open(phone);
    expect(studio.scene.objects.map((o) => o.name), ['Contour', 'Lettre d', 'Lettres écide', 'Lettre r']);
    expect(studio.scene.objects.map((o) => o.extruder).toSet(), hasLength(4));
    expect(studio.presets.filaments, hasLength(5)); // the blue one that was there is of no use
    expect((studio.guide!.at, studio.selection.length), (0, 0));
    await phone.wait(1600); // a finger touches the letter
    await phone.shoot('230-guide-touch');

    final letter = studio.guide!.pointed!;
    await phone.tapAt(phone.at((letter.min[0] + letter.max[0]) / 2, letter.min[1] + 3, letter.max[2]));
    await phone.until(() => studio.guide!.at == 1);
    expect(studio.selection, {letter.id});
    await phone.shoot('231-guide-colour');
    final other = studio.scene.objects.last.extruder;
    await phone.tap(find.byTooltip('Filament de l’objet'));
    await phone.tap(find.byWidgetPredicate((w) => w is PopupMenuItem<int> && w.value == other).hitTestable());
    expect(studio.scene.objects[1].extruder, other);
    // The tools of the piece go away: the button that slices is under them.
    await phone.until(() => studio.guide!.at == 2 && studio.selection.isEmpty);
    await phone.shoot('232-guide-slice');
    await phone.tap('Découper');
    await phone.until(() => studio.guide!.at == 3, seconds: 60);

    // What it says is what was found.
    final before = studio.result!;
    expect(before.wasted, greaterThan(15));
    expect(inCard('jetés pour'), findsOneWidget);
    expect(find.text('Jeter moins'), findsOneWidget); // said once, not twice
    await phone.shoot('233-guide-waste');
    await phone.tap('Jeter moins');
    await phone.until(() => studio.guide!.at == 4, seconds: 60);
    final after = studio.result!;
    expect((after.filamentChanges, studio.presets.oneByOne), (3, true));
    expect(after.wasted, lessThan(before.wasted / 5));
    expect(inCard('au lieu de'), findsOneWidget);
    await phone.shoot('234-guide-saved');

    await phone.tap(find.byTooltip('Menu'));
    await phone.tap('Vue assemblée');
    await phone.until(() => studio.guide!.at == 5);
    expect((studio.assembly.known, studio.assembly.pieces.length), (true, 4));
    await phone.shoot('235-guide-end');
    await phone.tap('Terminer');
    expect(studio.guide, isNull);
    expect(find.byType(GuideCard).hitTestable(), findsNothing);
    expect(studio.discovery.knows(Scene.pieces.name), isTrue);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('its buttons do it all, on a plate of its own', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await open(phone);
    expect((studio.plates.all.length, studio.scene.plate), (2, 1));
    for (final (at, action) in ['Montrer', 'Montrer', 'Découper', 'Jeter moins', 'Assembler', 'Terminer'].indexed) {
      await phone.until(() => studio.guide?.at == at && !studio.guide!.acting && !studio.busy, seconds: 60);
      if (at == 2) await phone.until(() => studio.selection.isEmpty);
      await phone.tap(inCard(action).hitTestable().last);
    }
    await phone.until(() => studio.guide == null);
    expect((studio.stage, studio.assembly.apart), (Stage.assembly, 1));
    await phone.idle();
    await phone.back();
    // The cube is as it was, and still printed with the others.
    await studio.plates.show(0);
    await phone.idle();
    expect(studio.scene.objects.single.name, 'Cube');
    expect(studio.presets.oneByOne, isFalse);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('it goes away with what it speaks of, and never holds anyone', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await open(phone);
    await phone.tap(find.byTooltip('Quitter le guide'));
    expect(studio.guide, isNull);
    expect(studio.scene.objects, hasLength(4)); // the pieces stay
    // Again, and straight to the slicing.
    await open(phone);
    expect(studio.plates.all, hasLength(2));
    await phone.tap(find.widgetWithText(FilledButton, 'Découper'));
    await phone.until(() => studio.guide!.at == 3, seconds: 60);
    // A letter less: it no longer has anything to say.
    await phone.back();
    await studio.select({studio.scene.instances.last.id});
    await phone.wait();
    await phone.tap(find.byTooltip('Supprimer'));
    expect(studio.guide, isNull);
    await studio.undo();
    await phone.idle();
    expect((studio.guide, studio.scene.objects.length), (null, 4));
    // And with another plate.
    await studio.newProject();
    await open(phone);
    expect(studio.guide, isNotNull);
    await studio.plates.add();
    await phone.idle();
    expect(studio.guide, isNull);
    await phone.stop();
  }, skip: noEngine != false);
}
