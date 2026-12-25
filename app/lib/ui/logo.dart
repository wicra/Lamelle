import 'package:flutter/widgets.dart';

/// The S of Strate, laid layer by layer: the one on top is still hot. The same as `ic_logo.xml` of Android and `docs/logo.svg`.
class Logo extends StatelessWidget {
  const Logo({super.key, this.size = 56});

  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: const _LogoPainter());
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter();

  static const _layers = [0xFFFFCB8E, 0xFFFFAD62, 0xFFFF8F42, 0xFFF6741F, 0xFFDE5A0E, 0xFFBC4507];

  @override
  void paint(Canvas canvas, Size size) {
    // The canvas of an Android icon is 108 wide, of which 72 are seen.
    canvas
      ..scale(size.width / 72)
      ..translate(-18, -18);
    const tile = Rect.fromLTWH(18, 18, 72, 72);
    canvas.drawRRect(RRect.fromRectAndRadius(tile, const Radius.circular(18)), Paint()..color = const Color(0xFF1B1E24));
    const end = Radius.circular(6.5), outside = Radius.circular(15.75), inside = Radius.circular(2.75);
    final letter = Path()
      ..moveTo(46.2, 29)
      ..lineTo(71.5, 29)
      ..arcToPoint(const Offset(71.5, 42), radius: end)
      ..lineTo(46.2, 42)
      ..arcToPoint(const Offset(46.2, 47.5), radius: inside, clockwise: false)
      ..lineTo(61.8, 47.5)
      ..arcToPoint(const Offset(61.8, 79), radius: outside)
      ..lineTo(36.5, 79)
      ..arcToPoint(const Offset(36.5, 66), radius: end)
      ..lineTo(61.8, 66)
      ..arcToPoint(const Offset(61.8, 60.5), radius: inside, clockwise: false)
      ..lineTo(46.2, 60.5)
      ..arcToPoint(const Offset(46.2, 29), radius: outside)
      ..close();
    canvas.clipPath(letter);
    for (final (i, color) in _layers.indexed) {
      canvas.drawRect(Rect.fromLTRB(18, 26.25 + i * 9.25, 90, 90), Paint()..color = Color(color));
    }
  }

  @override
  bool shouldRepaint(_LogoPainter old) => false;
}
