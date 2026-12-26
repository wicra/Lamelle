import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/animation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/ui/scenes.dart';

import 'support.dart';

/// Each picture at several moments of its turn. SCREENSHOTS keeps them side by side.
void main() {
  setUpAll(Phone.loadFonts);

  testWidgets('the scenes draw themselves from one end to the other', (tester) async {
    const wide = 200.0, high = 120.0, moments = [0.0, .12, .25, .37, .5, .62, .75, .9];
    final recorder = ui.PictureRecorder(), canvas = ui.Canvas(recorder);
    for (final (row, scene) in Scene.values.indexed) {
      for (final (column, t) in moments.indexed) {
        canvas
          ..save()
          ..translate(column * (wide + 6), row * (high + 6))
          ..clipRect(const ui.Rect.fromLTWH(0, 0, wide, high));
        ScenePainter(scene, AlwaysStoppedAnimation(t), 'Roboto').paint(canvas, const ui.Size(wide, high));
        canvas.restore();
      }
    }
    final folder = Platform.environment['SCREENSHOTS'];
    if (folder == null) return;
    await tester.runAsync(() async {
      final image = await recorder.endRecording().toImage((moments.length * (wide + 6)).round(), (Scene.values.length * (high + 6)).round());
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$folder/200-scenes.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  });
}
