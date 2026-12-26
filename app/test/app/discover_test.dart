import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/advisor_sheet.dart';
import 'package:slicer_mobile/ui/discover.dart';
import 'package:slicer_mobile/ui/printer_sheet.dart';
import 'package:slicer_mobile/ui/remedies_page.dart';
import 'package:slicer_mobile/ui/scenes.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('each idea starts the thing itself', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.shoot('201-start');
    expect(find.text('Découvrir'), findsOneWidget);
    expect(find.byType(IdeaCard).hitTestable(), findsWidgets);
    await phone.tap('Tout voir');
    await phone.wait(1200);
    await phone.shoot('202-discover');

    Future<void> start(Scene idea) async {
      if (find.byType(DiscoverPage).evaluate().isEmpty) {
        await phone.tap(find.byTooltip('Menu'));
        await phone.tap('Découvrir');
      }
      await phone.scrollTo(
        ideas[idea]!.$1,
        within: find.descendant(of: find.byType(DiscoverPage), matching: find.byType(Scrollable)).first,
      );
      await phone.tap(ideas[idea]!.$1);
      await phone.idle();
      expect(studio.discovery.knows(idea.name), isTrue);
    }

    await start(Scene.cut);
    expect((studio.tool, studio.scene.objects.single.name, studio.selection.length), (Tool.cut, 'Benchy', 1));
    await phone.shoot('203-cut');
    // What is on the plate is used from now on.
    await start(Scene.curves);
    expect((studio.tool, studio.scene.objects.length), (Tool.heights, 1));
    await start(Scene.text);
    expect((studio.tool, studio.scene.objects.length), (Tool.text, 1));
    await phone.shoot('204-text');
    await start(Scene.colors);
    expect((studio.painting, studio.presets.filaments.length), (PaintKind.color, 2));
    await phone.shoot('205-colors');
    await studio.endPainting();
    await phone.idle();
    await start(Scene.pose);
    expect(find.byType(AdvisorSheet), findsOneWidget);
    await phone.back();
    await start(Scene.follow);
    expect(find.byType(LinkOffer), findsOneWidget);
    await phone.back();
    await start(Scene.faults);
    expect(find.byType(FaultsPage), findsOneWidget);
    await phone.back();
    await start(Scene.looks);
    expect(find.text('Apparence'), findsWidgets);
    await phone.back();
    // The guide has a plate of its own: the piece that was there stays as it is.
    await start(Scene.pieces);
    expect(studio.guide?.at, 0);
    expect([for (final p in studio.scene.plates) p.objects], [1, 4]);
    await studio.newProject();
    await phone.idle();
    expect(studio.guide, isNull);

    // What was tried goes to the end, and says so.
    await studio.newProject();
    await phone.idle();
    await phone.shoot('206-tried');
    expect(tester.widget<IdeaCard>(find.byType(IdeaCard).first).idea, Scene.hands);
    expect(tester.widgetList<IdeaCard>(find.byType(IdeaCard)).elementAt(1).idea, Scene.relief);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a finger shows the gestures once, and leaves at the first touch', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    const drag = 'Glissez la pièce pour la déplacer.', look = 'Deux doigts pour approcher et tourner autour.';
    await phone.add('Cube');
    await phone.until(() => find.text(drag).evaluate().isNotEmpty, seconds: 10);
    await phone.wait(900);
    await phone.shoot('207-finger');
    // Nothing is in the way: the same touch does what it is for.
    await phone.tap(find.byTooltip('Ne plus sélectionner'));
    expect(studio.selection, isEmpty);
    expect(studio.discovery.knows('drag'), isTrue);
    expect(find.text(drag), findsNothing);
    await phone.until(() => find.text(look).evaluate().isNotEmpty, seconds: 10);
    await phone.wait(900);
    await phone.shoot('208-fingers');
    await phone.until(() => find.text(look).evaluate().isEmpty, seconds: 15);
    expect(studio.discovery.knows('look'), isTrue);
    await studio.selectAll();
    await phone.wait(2000);
    expect(find.text(drag), findsNothing);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('with projects, they come first and a dot tells there is more', (tester) async {
    var phone = await Phone.ready(tester, folder);
    await phone.add('Cube');
    await phone.studio.saveProject('Boîte');
    await phone.studio.newProject();
    await phone.idle();
    await phone.wait(400);
    expect(find.text('Reprendre'), findsOneWidget);
    await phone.shoot('209-shelf');
    await phone.tap('Découvrir');
    expect(phone.studio.discovery.knows('ideas'), isTrue);
    expect(find.byType(IdeaCard), findsWidgets);
    await phone.tap('Reprendre');
    expect(find.byType(IdeaCard), findsNothing);
    await phone.stop();
  }, skip: noEngine != false);
}
