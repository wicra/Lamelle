import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/engine/models.dart';

import '../support.dart';

/// Every field of the app, touched and typed in as on a phone, whose keyboard takes nearly half of the screen.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;

  setUp(() => folder = Directory.systemTemp.createTempSync('typing'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('the text of an object', (tester) async {
    final phone = await Phone.ready(tester, folder);
    await phone.add('Cube');
    await phone.scrollTo('Texte, logo');
    await phone.tap('Texte, logo');
    await phone.write(find.widgetWithText(TextField, 'Votre texte'), 'Zoé', done: false);
    await phone.shoot('200-typing');
    expect(phone.studio.emboss.draft.text, 'Zoé');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('where an object is, how it is turned, and its size', (tester) async {
    final phone = await Phone.ready(tester, folder);
    await phone.add('Cube');
    await phone.tap('Déplacer');
    await phone.tap('Position exacte');
    await phone.shoot('201-move');
    await phone.type('X', '60');
    expect(phone.studio.held.center[0], closeTo(60, .01));
    await phone.type('Hauteur', '5');
    expect(phone.studio.held.min[2], closeTo(5, .01));
    await phone.tap('Tourner');
    await phone.type('Angle', '30');
    await phone.tap('Échelle');
    await phone.type('Taille', '150');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a colour and a purge, the phone on its side', (tester) async {
    final phone = await Phone.ready(tester, folder, size: const Size(740, 340));
    final studio = phone.studio;
    await phone.add('Cube');
    await phone.tap(Icons.close);
    await phone.tap('PLA');
    await phone.scrollTo(find.byTooltip('Autre couleur'));
    await phone.tap(find.byTooltip('Autre couleur'));
    await phone.write(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '#102030');
    await phone.shoot('202-colour');
    await phone.tap('Choisir');
    expect(formatColor(studio.presets.filaments.single.color), '#102030');
    await phone.stop();
  }, skip: noEngine != false);
}
