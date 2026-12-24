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

  testWidgets('writes on an object', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    List<String> parts() => [for (final v in studio.scene.objects.single.volumes) '${v.type} ${v.name}'];
    await phone.tap('Ajouter');
    await phone.tap('Cube');
    await phone.scrollTo('Texte');
    await phone.tap('Texte');
    await phone.type('Votre texte', 'Zoé');
    await phone.wait(500);
    expect(parts(), ['part Cube']);
    await phone.type('Hauteur', '5');
    await phone.shoot('98-text');

    await phone.tapAt(phone.at(128, 128, 20));
    await phone.until(() => parts().length == 2);
    expect(parts(), ['part Cube', 'part Zoé']);
    expect(studio.scene.instances.single.max[2], closeTo(21, .01));
    await phone.shoot('99-text-placed');

    // The same text follows each change.
    await phone.type('Votre texte', 'Léa');
    await phone.until(() => parts().contains('part Léa'));
    await phone.tap('Gravé');
    expect(parts(), ['part Cube', 'negative Léa']);
    expect(studio.scene.instances.single.max[2], closeTo(20, .01));
    await phone.tapAt(phone.at(128, 118, 10));
    await phone.shoot('100-text-carved');
    expect(parts(), ['part Cube', 'negative Léa']);

    // Undone: what is written there stays, and is not written twice.
    await phone.tap(Icons.undo);
    await phone.tap(Icons.undo);
    expect(parts(), ['part Cube', 'part Léa']);
    await phone.tap('Relief');
    expect(parts(), ['part Cube', 'part Léa']);

    // Left and taken again: the next touch adds another text.
    await phone.tap('Texte');
    expect(studio.tool, Tool.none);
    await phone.tap('Texte');
    expect(studio.draft.volume, isNull);
    await phone.tapAt(phone.at(134, 134, 20));
    expect(parts().length, 3);

    // A file that is not a font is refused.
    final wrong = File('${folder.path}/letters.ttf')..writeAsStringSync('no');
    phone.device.picked = [(path: wrong.path, name: 'letters.ttf')];
    await phone.tap(find.byTooltip('Police'));
    await phone.tap('Ajouter une police…');
    expect(find.byType(SnackBar), findsOneWidget);
    expect(parts().length, 3);
    await phone.stop();
  }, skip: noEngine != false);
}
