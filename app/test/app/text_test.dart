import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/engine/engine.dart';
import 'package:slicer_mobile/engine/models.dart';
import 'package:slicer_mobile/state/studio.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  List<String> parts(Phone phone) => [for (final v in phone.studio.scene.objects.last.volumes) '${v.role.name} ${v.name}'];

  /// Letter by letter, with the keyboard on the screen: it stays there until the user says it is written.
  Future<void> write(Phone phone, String text, {bool done = true}) async {
    final field = find.widgetWithText(TextField, 'Votre texte');
    for (var i = 1; i <= text.runes.length; i++) {
      await phone.tester.enterText(field, String.fromCharCodes(text.runes.take(i)));
      await phone.wait(60);
      expect(phone.tester.testTextInput.isVisible, isTrue);
    }
    await phone.idle();
    if (done) await phone.tap(find.byTooltip('Terminé'));
  }

  /// Where the text in hand is on the plate.
  Future<List<double>> middle(Phone phone) async {
    final of = await phone.studio.engine.call('emboss.of', {'volume': phone.studio.emboss.volume}) as Json;
    return (of['point'] as List).cast<num>().map((v) => v.toDouble()).toList();
  }

  Future<void> open(Phone phone) async {
    await phone.scrollTo('Texte, logo');
    await phone.tap('Texte, logo');
  }

  testWidgets('a text follows the keyboard and the finger', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio, text = studio.emboss;
    await phone.add('Cube');
    await open(phone);
    // The keyboard comes at once, and leaves the plate its room.
    expect(tester.testTextInput.isVisible, isTrue);
    await phone.wait();
    expect(find.text('Relief'), findsNothing);
    await write(phone, 'Zoé', done: false);
    expect(parts(phone), ['part Cube', 'part Zoé']);
    expect(text.draft.size, 4); // to the size of the object
    expect(text.beside, 0);
    await phone.shoot('98-text-typing');
    await phone.tap(find.byTooltip('Terminé'));
    expect(tester.testTextInput.isVisible, isFalse);
    await phone.wait(600);
    await phone.shoot('99-text');

    // All that was typed is one step back.
    await phone.tap(Icons.undo);
    expect(parts(phone), ['part Cube']);
    expect(find.widgetWithText(TextField, 'Zoé'), findsNothing);
    await phone.tap(Icons.redo);
    expect(parts(phone), ['part Cube', 'part Zoé']);
    expect(text.volume, studio.scene.objects.single.volumes.last.id);
    expect(find.widgetWithText(TextField, 'Zoé'), findsOneWidget);

    // Touched there, it goes there. Then it slides with the finger, along the surface.
    await phone.tapAt(phone.at(128, 128, 20));
    expect(studio.scene.instances.single.max[2], closeTo(21, .02));
    final before = await middle(phone);
    expect(before[2], closeTo(20, .01));
    final from = phone.at(before[0], before[1], 21);
    await phone.drag(from, from + phone.at(before[0] - 3, before[1] + 2, 21) - phone.at(before[0], before[1], 21));
    final after = await middle(phone);
    expect(after[0] - before[0], closeTo(-3, .25));
    expect(after[1] - before[1], closeTo(2, .25));
    expect(after[2], closeTo(20, .01));
    expect(parts(phone), ['part Cube', 'part Zoé']);

    await phone.tap('Gravé');
    expect(parts(phone), ['part Cube', 'negative Zoé']);
    expect(studio.scene.instances.single.max[2], closeTo(20, .01));
    await phone.shoot('100-text-carved');
    await phone.tap(Icons.undo);
    expect(parts(phone), ['part Cube', 'part Zoé']);
    expect(find.widgetWithText(ChoiceChip, 'Relief'), findsOneWidget);
    expect(text.draft.role, Role.part);

    // Too long for the cube: smaller in one touch.
    await write(phone, 'Zoé et Léa');
    await phone.type('Hauteur', '8');
    expect(text.beside, greaterThan(.1));
    await phone.shoot('101-text-beside');
    await phone.tap('Réduire');
    expect(text.beside, lessThan(.02));
    expect(text.draft.size, inExclusiveRange(1, 8));

    // Another one, then back to the first.
    await phone.tap(find.byTooltip('En ajouter un autre'));
    await write(phone, 'OK');
    expect(parts(phone), ['part Cube', 'part Zoé et Léa', 'part OK']);
    await phone.tapAt(phone.at(after[0], after[1], 21));
    expect(text.draft.text, 'Zoé et Léa');
    await phone.tap(find.byTooltip('Supprimer'));
    expect(parts(phone), ['part Cube', 'part OK']);
    expect(find.widgetWithText(TextField, 'Votre texte'), findsOneWidget);
    expect(studio.tool, Tool.text);
    await phone.tap(find.byTooltip('Fermer'));
    expect(studio.tool, Tool.none);

    // A touch on a text of the selected object opens it.
    final ok = studio.scene.objects.single.volumes.last;
    await phone.tapAt(phone.at(ok.center[0], ok.center[1], ok.center[2]));
    expect(studio.tool, Tool.text);
    expect(text.draft.text, 'OK');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('the letters, and another colour', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio, text = studio.emboss;
    await phone.add('Cube');
    await phone.tap('Échelle');
    await phone.type('X', '60');
    await open(phone);
    await write(phone, 'Atelier\nde Zoé');
    await phone.tap(find.byTooltip('Police et style'));
    await phone.until(() => find.text('Ronde').evaluate().isNotEmpty);
    await phone.shoot('102-text-fonts');
    await phone.tap('Ronde');
    expect(text.draft.font, endsWith('Fredoka-SemiBold.ttf'));
    final wide = studio.scene.objects.single.volumes.last.size;
    await phone.type('Gras', '0,3');
    await phone.type('Espace', '30');
    await phone.type('Interligne', '20');
    await phone.type('Penché', '12');
    final wider = studio.scene.objects.single.volumes.last.size;
    expect(wider[0] + wider[1], greaterThan((wide[0] + wide[1]) * 1.1));
    await phone.tap(Icons.format_align_left);
    expect(text.problem, isNull);
    await phone.shoot('103-text-style');

    // A file that is not a font is refused, and one that is becomes that of the text.
    final wrong = File('${folder.path}/lettres.txt')..writeAsStringSync('no');
    phone.device.picked = [(path: wrong.path, name: 'lettres.txt')];
    await phone.scrollTo('Ajouter une police', within: find.byType(Scrollable).at(find.byType(Scrollable).evaluate().length - 1));
    await phone.tap('Ajouter une police');
    expect(find.byType(SnackBar), findsOneWidget);
    final own = File(text.fonts[1].file).copySync('${folder.path}/Ma police.ttf');
    phone.device.picked = [(path: own.path, name: 'Ma police.ttf')];
    await phone.tap('Ajouter une police');
    expect(text.draft.font, endsWith('/fonts/Ma police.ttf'));
    expect(find.text('Ma police'), findsOneWidget);
    await phone.tap(find.byTooltip('Police et style'));

    // Level with the object, it needs another colour.
    await phone.tap('À fleur');
    expect(parts(phone), ['part Cube', 'part Atelier de Zoé']);
    await phone.tap('Ajouter');
    expect(studio.presets.filaments.length, 2);
    await phone.tap('À fleur');
    expect(parts(phone), ['part Cube', 'modifier Atelier de Zoé']);
    expect(studio.scene.objects.single.volumes.last.filament, 2);
    await phone.shoot('104-text-level');
    // A letter that no font has.
    await write(phone, 'OK \u{13000}');
    expect(find.textContaining('Cette police n’a pas'), findsOneWidget);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a logo, and a text by itself', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio, text = studio.emboss;
    await phone.add('Cube');
    await open(phone);
    final wrong = File('${folder.path}/notes.txt')..writeAsStringSync('no');
    phone.device.picked = [(path: wrong.path, name: 'notes.txt')];
    await phone.tap(find.byTooltip('Un logo ou une image'));
    expect(find.textContaining('choisissez une image, ou un dessin SVG'), findsOneWidget);
    final logo = File('${folder.path}/étoile.svg')
      ..writeAsStringSync(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><path d="M50 5 61 39 97 39 68 60 79 95 50 73 21 95 32 60 3 39 39 39Z"/></svg>',
      );
    phone.device.picked = [(path: logo.path, name: 'étoile.svg')];
    await phone.tap(find.byTooltip('Un logo ou une image'));
    expect(parts(phone), ['part Cube', 'part étoile']);
    expect(find.text('étoile.svg'), findsOneWidget);
    expect(text.draft.size, 10); // half of the cube
    await phone.type('Largeur', '14');
    expect(studio.scene.objects.single.volumes.last.stamp, Stamp.drawing);
    await phone.shoot('105-logo');
    // Another drawing at the same place, and back.
    final empty = File('${folder.path}/vide.svg')..writeAsStringSync('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"/>');
    phone.device.picked = [(path: empty.path, name: 'vide.svg')];
    await phone.tap('Changer');
    expect(find.textContaining('Ce dessin est vide'), findsOneWidget);
    expect(parts(phone), ['part Cube', 'part étoile']);
    // Written there instead.
    await phone.tap(find.byTooltip('Écrire plutôt un texte'));
    await write(phone, 'OK');
    expect(parts(phone), ['part Cube', 'part OK']);
    await phone.tap(find.byTooltip('Fermer'));

    // By itself: selected at once, its first word ready to be replaced.
    await studio.select({});
    await phone.wait();
    await phone.tap('Ajouter');
    await phone.tap('Un texte ou un logo');
    expect(studio.scene.objects.map((o) => o.name), ['Cube', 'Texte']);
    expect(studio.tool, Tool.text);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(find.text('Relief'), findsNothing);
    final field = tester.widget<TextField>(find.widgetWithText(TextField, 'Texte')).controller!;
    expect(field.selection.textInside(field.text), 'Texte');
    await write(phone, 'Chambre');
    expect(studio.scene.objects.map((o) => o.name), ['Cube', 'Chambre']);
    await phone.shoot('106-text-alone');
    // The finger moves it on the plate, like any object.
    final it = studio.scene.objects.last.instances.single;
    final on = phone.at(it.center[0], it.center[1], it.max[2]);
    final under = studio.view.pick(on.dx * 2, on.dy * 2);
    if (under?.instance == it.id) {
      await phone.drag(on, on + const Offset(-40, 0));
      expect(studio.scene.instance(it.id)!.center[0], isNot(closeTo(it.center[0], 1)));
    }
    expect(text.draft.text, 'Chambre');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('as a part of its object', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await open(phone);
    await write(phone, 'OK');
    await phone.tapAt(phone.at(128, 128, 20));
    await phone.tap(find.byTooltip('Fermer'));
    await phone.scrollTo('Parties');
    await phone.tap('Parties');
    expect(studio.part!.name, 'OK');
    // The finger keeps it on the surface.
    final from = phone.at(studio.part!.center[0], studio.part!.center[1], 21);
    await phone.drag(from, from + (phone.at(131, 131, 21) - phone.at(128, 128, 21)));
    expect(studio.part!.name, 'OK');
    expect(studio.part!.center[0], closeTo(131, .3));
    expect(studio.part!.center[1], closeTo(131, .3));
    expect(studio.part!.max[2], closeTo(21, .02));
    await phone.shoot('107-text-part');
    await phone.tap('Modifier');
    expect(studio.tool, Tool.text);
    expect(studio.emboss.draft.text, 'OK');
    expect(find.widgetWithText(TextField, 'OK'), findsOneWidget);
    await phone.stop();
  }, skip: noEngine != false);
}
