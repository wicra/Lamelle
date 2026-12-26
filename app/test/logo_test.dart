import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/ui/logo.dart';

const _side = 288;

Future<ByteData> _pixels(CustomPainter painter) async {
  final recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder), Size.square(_side.toDouble()));
  final image = await recorder.endRecording().toImage(_side, _side);
  if (Platform.environment['LOGO'] case final String folder) {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$folder/${DateTime.now().microsecondsSinceEpoch}.png').writeAsBytesSync(png!.buffer.asUint8List());
  }
  return (await image.toByteData())!;
}

/// The share of the picture that is clearly not the same.
double _difference(ByteData a, ByteData b) {
  var count = 0;
  for (var i = 0; i < a.lengthInBytes; i += 4) {
    if ([0, 1, 2].any((c) => (a.getUint8(i + c) - b.getUint8(i + c)).abs() > 60)) count++;
  }
  return count / (_side * _side);
}

CustomPainter _laid(double value) => LaidLogo(AlwaysStoppedAnimation(value), turning: false);

void main() {
  testWidgets('once laid, the strands are the logo', (tester) async {
    await tester.runAsync(() async {
      final logo = await _pixels(Logo.painter), nothing = await _pixels(_laid(0)), half = await _pixels(_laid(.5)), whole = await _pixels(_laid(1));
      expect(_difference(logo, whole), lessThan(.002));
      expect(_difference(logo, nothing), greaterThan(.3));
      expect(_difference(logo, half), inExclusiveRange(.08, .25));
      if (Platform.environment['LOGO'] != null) {
        for (var i = 0; i < 24; i++) {
          await _pixels(LaidLogo(AlwaysStoppedAnimation(i / 24), turning: true));
        }
      }
    });
  });

  testWidgets('keeps still for those who want fewer animations', (tester) async {
    Future<void> show(Widget logo, {bool still = false}) => tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(child: logo),
        ),
      ),
    );
    await show(const LivingLogo());
    expect(tester.hasRunningAnimations, isTrue);
    await show(const LivingLogo(), still: true);
    expect(find.byType(Logo), findsOne);
    expect(tester.hasRunningAnimations, isFalse);
    // How far something is still shows, at once.
    await show(const LivingLogo(value: .2), still: true);
    await show(const LivingLogo(value: .7), still: true);
    expect(tester.hasRunningAnimations, isFalse);
    final painter = tester.widget<CustomPaint>(find.byType(CustomPaint)).painter! as LaidLogo;
    expect(painter.time.value, .7);
    // It goes there smoothly for the others.
    await show(const LivingLogo(value: .9));
    await tester.pumpAndSettle();
    expect((tester.widget<CustomPaint>(find.byType(CustomPaint)).painter! as LaidLogo).time.value, .9);
  });
}
