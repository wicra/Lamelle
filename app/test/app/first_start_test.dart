import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support.dart';

/// The whole app with the real engine.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  testWidgets('from the first start to the G-code', (tester) async {
    final phone = await Phone.start(tester, folder);
    await phone.shoot('01-welcome');
    await phone.tap('Centauri 2');
    await phone.tap('0,4 mm');
    await phone.until(() => find.text('Relier votre Centauri 2 ?').evaluate().isNotEmpty);
    await phone.shoot('01-link');
    await phone.tap('Plus tard');
    await phone.shoot('02-empty');
    await phone.tap('Formes');
    await phone.shoot('03-add');
    await phone.tap('Cube');
    await phone.shoot('04-selected');
    await phone.tap(Icons.close);
    await phone.shoot('05-prepare');
    await phone.tap('Découper');
    await phone.idle();
    await phone.shoot('06-preview');
    expect(phone.studio.result!.layers, 100);
    await phone.stop();
  }, skip: noEngine != false);
}
