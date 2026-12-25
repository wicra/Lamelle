import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/update/source.dart';

import '../fake_github.dart';
import '../support.dart';

/// As CHANGELOG.md is written.
const _notes = '''
**Se met à jour toute seule**
- Les nouvelles versions arrivent en Wi-Fi, et s'installent quand le téléphone ne sert pas.
- Menu › À propos › **Mises à jour** : ce qui change, et comment vous voulez être prévenu.

**Plus d'outils sur les objets**
- Percer, fusionner, ajouter une forme à la place exacte, en millimètres.
- Fichiers en pouces reconnus ; remplacer une pièce en gardant sa place et ses réglages.

**Corrigé**
- Une pièce tournée changeait de forme quand on n'en changeait qu'une dimension.
''';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // the stand-in is a real server
  late Directory folder;
  late FakeGitHub github;
  setUp(() async {
    folder = Directory.systemTemp.createTempSync('slicer');
    github = FakeGitHub();
    await github.start();
    github.notes = _notes;
  });
  tearDown(() async {
    await github.stop();
    folder.deleteSync(recursive: true);
  });

  Future<Phone> open(WidgetTester tester, {bool paid = false}) async {
    final phone = await Phone.ready(tester, folder);
    phone.device.paid = paid;
    final updates = phone.studio.updates;
    updates
      ..version = '0.10.0'
      ..source = (() => GitHubReleases(api: github.address, token: updates.key));
    return phone;
  }

  testWidgets('a new version arrives by itself, and is installed with a plate in place', (tester) async {
    final phone = await open(tester);
    final studio = phone.studio;
    await studio.updates.begin();
    await phone.wait(600);
    expect(find.text('Lamelle 0.11.0 est prête.'), findsOneWidget); // on the card of the empty plate
    expect(find.byType(SnackBar), findsNothing);
    await phone.shoot('150-update-ready');
    await phone.add('Cube');
    await phone.tap(find.byTooltip('Ne plus sélectionner'));

    await phone.tap(find.byTooltip('Menu'));
    await phone.shoot('151-update-menu');
    await phone.tap('Installer la version 0.11.0');
    expect(find.text('Ce que la version 0.11.0 apporte'), findsOneWidget);
    await phone.shoot('152-update-page');

    // The phone wants the agreement of the user first.
    await phone.tap('Installer maintenant');
    expect(find.text('Une autorisation à donner'), findsOneWidget);
    await phone.shoot('153-update-permission');
    phone.device.installer = (_) async {
      await Future<void>.delayed(const Duration(seconds: 2));
      return 'failed';
    };
    await tester.tap(find.text('Ouvrir la page'));
    await phone.until(() => studio.updates.installing);
    await phone.shoot('154-update-installing');
    await phone.until(() => !studio.updates.installing);
    expect(File('${folder.path}/data/current.3mf').existsSync(), isTrue);
    expect(find.text('L’installation n’a pas abouti.'), findsOneWidget);
    await phone.shoot('155-update-refused');
    await phone.tap('Essayer avec l’installateur du téléphone');
    expect(phone.device.installed.map((i) => i.$2), [false, true]);
    await phone.until(() => !studio.updates.installing);

    // Never while the phone works for the user.
    studio.sending = true;
    await studio.setPref('test', 1);
    await phone.wait();
    final button = find.ancestor(of: find.text('Installer maintenant'), matching: find.byWidgetPredicate((w) => w is FilledButton));
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    expect(find.textContaining('dès que l’envoi'), findsOneWidget);
    studio.sending = false;
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('on mobile data, and with a private repository', (tester) async {
    github.token = 'github_pat_secret';
    final phone = await open(tester, paid: true);
    final studio = phone.studio;
    await studio.updates.begin();
    await phone.wait();
    expect(find.byType(SnackBar), findsNothing);

    await phone.tap(find.byTooltip('Menu'));
    await phone.scrollTo('À propos', within: find.byType(Scrollable).last, by: 60);
    await phone.tap('À propos');
    expect(find.text('Un jeton GitHub est nécessaire'), findsOneWidget);
    await phone.shoot('156-about');
    await phone.tap('Mises à jour');
    await phone.shoot('157-update-locked');
    expect(find.textContaining('dépôt privé'), findsOneWidget);
    await phone.tap('Vérifier maintenant');
    await phone.tap('Ajouter un jeton GitHub');
    await phone.shoot('158-update-key');
    await phone.tap('Créer un jeton sur GitHub');
    expect(phone.device.browsed.single.host, 'github.com');
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'github_pat_secret');
    await phone.tap('Enregistrer');
    await phone.until(() => studio.updates.newer != null);
    expect(find.text('Enregistré sur ce téléphone', skipOffstage: false), findsOneWidget);

    github.slow = true;
    await tester.tap(find.textContaining('Télécharger ('));
    await phone.until(() => (studio.updates.part ?? 0) > .3);
    await phone.shoot('159-update-download');
    await tester.tap(find.text('Arrêter'));
    await phone.until(() => !studio.updates.downloading);
    github.slow = false;
    await phone.tap(find.textContaining('Télécharger ('));
    await phone.until(() => studio.updates.ready);
    expect(github.ranges.last, startsWith('bytes='));

    await phone.scrollTo('Jamais');
    await phone.tap('Me prévenir');
    await phone.shoot('160-update-choice');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('after the update, the app says what is new', (tester) async {
    final phone = await open(tester);
    final studio = phone.studio;
    studio.prefs['updates'] = {'version': '0.9.0'};
    github.version = '0.10.0';
    await studio.updates.begin();
    await phone.wait(600);
    await phone.shoot('161-updated');
    expect(find.text('Lamelle 0.10.0 est installée.'), findsOneWidget);
    await phone.tap('Nouveautés');
    await phone.until(() => find.text('Ce que la version 0.10.0 a apporté').evaluate().isNotEmpty);
    expect(find.text('L’app est à jour'), findsOneWidget);
    await phone.shoot('162-up-to-date');
    await phone.stop();
  }, skip: noEngine != false);
}
