import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../fake_github.dart';
import '../support.dart';

import 'package:slicer_mobile/update/source.dart';

/// Only through what a screen reader hears, with the same steps as integration_test/release.py and update.py on an emulated phone.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // the stand-in of GitHub is a real server
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('from the first screen to the G-code, then the next version', (tester) async {
    final spoken = tester.ensureSemantics();
    final phone = await Phone.start(tester, folder);
    bool heard(String text) => phone.heard().any((it) => it.$1.contains(text));

    await phone.until(() => heard('Quelle est votre imprimante'));
    await phone.tapHeard('Centauri 2', exact: true);
    await phone.tapHeard('0,4 mm');
    await phone.tapHeard('Plus tard');
    await phone.tapHeard('Formes');
    await phone.tapHeard('Cylindre');
    await phone.until(() => heard('20 × 20 × 20 mm'));

    // A word on it.
    await phone.scrollTo('Texte, logo');
    await phone.tapHeard('Texte, logo');
    await phone.until(() => heard('Police et style'));
    tester.testTextInput.enterText('Zoe');
    await phone.until(() => heard('Zoe') && heard('Terminé'));
    await phone.tapHeard('Terminé');
    await phone.until(() => heard('Relief'));
    await phone.tapHeard('Fermer');
    await phone.until(() => heard('Déplacer'));
    expect(phone.studio.scene.objects.single.volumes, hasLength(2));

    await phone.tapHeard('Ne plus sélectionner');
    await phone.tapHeard('Découper');
    await phone.until(() => heard('durée'));
    expect(phone.studio.result!.layers, 105); // 20 mm, and the word 1 mm above
    await phone.shoot('08-preview-back');
    expect(heard('Objets'), isFalse);
    await phone.tapHeard('Plateau', exact: true);
    await phone.until(() => heard('Objets'));

    final github = FakeGitHub()..version = '99.0.0';
    await github.start();
    final updates = phone.studio.updates;
    updates
      ..version = '0.10.0'
      ..source = (() => GitHubReleases(api: github.address, token: updates.key));
    await updates.check();
    await phone.until(() => updates.ready);
    await phone.tapHeard('Menu', exact: true);
    expect(heard('À propos'), isTrue);
    await phone.tapHeard('Installer la version 99.0.0');
    await phone.tapHeard('Installer maintenant');
    await phone.tapHeard('Ouvrir la page');
    await phone.until(() => phone.device.installed.isNotEmpty);
    await phone.stop();
    await github.stop();
    spoken.dispose();
  }, skip: noEngine != false);
}
