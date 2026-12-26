import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/picture_page.dart';

import '../visit.dart';

/// The page of a picture and the pieces together, on every kind of screen.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  onEveryScreen('picture', () => folder, (phone, visit) async {
    final path = '${folder.path}/logo.png';
    await phone.tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder)
        ..drawColor(const Color(0xFFFFFFFF), BlendMode.src)
        ..drawCircle(const Offset(100, 100), 70, Paint()..color = const Color(0xFF1155CC))
        ..drawRect(const Rect.fromLTWH(180, 40, 90, 120), Paint()..color = const Color(0xFFDD3311));
      final image = await recorder.endRecording().toImage(300, 200);
      await File(path).writeAsBytes((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    });
    phone.device.picked = [(path: path, name: 'logo.png')];
    unawaited(phone.studio.pickPicture()); // until the page closes
    await phone.until(() => find.byType(PicturePage).evaluate().isNotEmpty);
    await phone.wait(900);
    await visit.pages('colours');
    await phone.scrollTo(
      'Lithophanie',
      within: find.descendant(of: find.byType(PicturePage), matching: find.byType(Scrollable)).first,
      by: -200,
    );
    await phone.tap('Lithophanie');
    await phone.wait(600);
    await visit.pages('light');
  });

  onEveryScreen('assembly', () => folder, (phone, visit) async {
    final studio = phone.studio;
    await phone.add('Cube');
    final cube = studio.scene.instances.single;
    await studio.edit('cut', {'instance': cube.id, 'axis': 2, 'at': cube.center[2]});
    await studio.select({});
    await studio.show(Stage.assembly);
    await visit.check('together');
    await studio.assembly.choose(studio.assembly.pieces.first.instance);
    await visit.check('piece');
    await phone.tap('Coller');
    await visit.check('join');
  });
}
