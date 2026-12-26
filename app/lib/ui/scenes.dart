import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Small moving pictures of what the app does, laid with the strands of its logo.
enum Scene { hands, pieces, relief, text, pose, cut, colors, curves, follow, faults, looks }

/// Plays twice, then rests: a picture that never stops tires the eyes and the battery.
class SceneView extends StatefulWidget {
  const SceneView(this.scene, {super.key});

  final Scene scene;

  @override
  State<SceneView> createState() => _SceneViewState();
}

class _SceneViewState extends State<SceneView> with SingleTickerProviderStateMixin {
  late final _time = AnimationController(vsync: this, duration: const Duration(milliseconds: 4600), value: rest);

  /// The moment that tells the most.
  static const rest = .62;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _time.value = rest;
    } else if (!_time.isAnimating && !_played) {
      _played = true;
      _play();
    }
  }

  bool _played = false;

  Future<void> _play() async {
    try {
      await _time.animateTo(1).orCancel;
      await _time.forward(from: 0).orCancel;
      await _time.forward(from: 0).orCancel;
      await _time.animateTo(rest, duration: Duration.zero).orCancel;
      _time.value = 0;
      await _time.animateTo(rest).orCancel;
    } on TickerCanceled {
      // Out of sight.
    }
  }

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: ClipRect(
        child: CustomPaint(painter: ScenePainter(widget.scene, _time, DefaultTextStyle.of(context).style.fontFamily), child: const SizedBox.expand()),
      ),
    ),
  );
}

/// The three tones of a filament: what the light falls on, one side, the other.
typedef _Tones = (Color, Color, Color);

class ScenePainter extends CustomPainter {
  ScenePainter(this.scene, this.time, [this.font]) : super(repaint: time);

  final Scene scene;
  final Animation<double> time;
  final String? font;

  /// Drawn on this, then made as large as there is room.
  static const _w = 160.0, _h = 96.0;
  static const _night = Color(0xFF1B1E24), _shade = Color(0xFF2B2F38), _grey = Color(0xFF8A909C);
  static const _tones = (Color(0xFFFFCB8E), Color(0xFFF6741F), Color(0xFFBC4507));
  static const _teal = (Color(0xFFA6EBDD), Color(0xFF2FB5A0), Color(0xFF17786A)), _violet = (Color(0xFFD5CBFF), Color(0xFF8468F0), Color(0xFF5038B0));

  late Canvas _on;
  double get t => time.value;

  /// How far it is between two moments, softly.
  double _ease(double from, double to, [Curve curve = Curves.easeInOutCubic]) => curve.transform(((t - from) / (to - from)).clamp(0.0, 1.0));

  /// There between [a] and [b], away again between [c] and [d].
  double _stay(double a, double b, double c, double d) => _ease(a, b) * (1 - _ease(c, d));

  @override
  void paint(Canvas canvas, Size size) {
    _on = canvas;
    canvas.drawRect(Offset.zero & size, Paint()..color = _night);
    final scale = math.max(size.width / _w, size.height / _h);
    canvas
      ..translate((size.width - _w * scale) / 2, (size.height - _h * scale) / 2)
      ..scale(scale);
    switch (scene) {
      case Scene.hands:
        _hands();
      case Scene.pieces:
        _pieces();
      case Scene.relief:
        _relief();
      case Scene.text:
        _text();
      case Scene.pose:
        _pose();
      case Scene.cut:
        _cut();
      case Scene.colors:
        _colors();
      case Scene.curves:
        _curves();
      case Scene.follow:
        _follow();
      case Scene.faults:
        _faults();
      case Scene.looks:
        _looks();
    }
  }

  // ---- What they share

  /// From the plate to the picture, seen from a corner above.
  static Offset _iso(double x, double y, double z) => Offset(_w / 2 + (x - y) * .866, 58 + (x + y) * .5 - z);

  static List<Offset> _square(double half, {double turn = 0, Offset at = Offset.zero}) => [
    for (var i = 0; i < 4; i++) at + Offset(math.cos(turn + math.pi / 4 + i * math.pi / 2), math.sin(turn + math.pi / 4 + i * math.pi / 2)) * half * math.sqrt2,
  ];

  static List<Offset> _round(double radius, [Offset at = Offset.zero]) => [
    for (var i = 0; i < 28; i++) at + Offset(math.cos(i * math.pi / 14), math.sin(i * math.pi / 14)) * radius,
  ];

  /// What stands on this shape, laid strand over strand.
  void _stand(
    List<Offset> shape,
    double from,
    double to, {
    _Tones tones = _tones,
    _Tones Function(double z)? each,
    double layer = 3.2,
    Offset lift = Offset.zero,
  }) {
    if (to - from < .2) return;
    Offset at(Offset p, double z) => _iso(p.dx, p.dy, z) + lift;
    final count = math.max(1, ((to - from) / layer).round()), high = (to - from) / count;
    for (var k = 0; k < count; k++) {
      final z = from + (k + .5) * high;
      final (_, one, other) = each?.call(z) ?? tones;
      for (var i = 0; i < shape.length; i++) {
        final a = shape[i], b = shape[(i + 1) % shape.length], side = Offset(b.dy - a.dy, a.dx - b.dx), length = side.distance;
        // Only those that face the eye.
        if (length == 0 || (side.dx + side.dy) / length < .01) continue;
        final light = (side.dy / length).clamp(0.0, 1.0);
        _on.drawLine(at(a, z), at(b, z), _line(Color.lerp(other, one, light)!, high * .84));
      }
    }
    final (top, _, _) = each?.call(to) ?? tones;
    _on.drawPath(Path()..addPolygon([for (final p in shape) at(p, to)], true), Paint()..color = top);
  }

  static Paint _line(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void _plate([double half = 34]) {
    final edge = Path()..addPolygon([for (final p in _square(half)) _iso(p.dx, p.dy, 0)], true);
    _on.drawPath(edge, Paint()..color = _shade);
    for (var i = -2; i <= 2; i++) {
      final at = i * half / 3, line = _line(_night, .8);
      _on
        ..drawLine(_iso(at, -half, 0), _iso(at, half, 0), line)
        ..drawLine(_iso(-half, at, 0), _iso(half, at, 0), line);
    }
  }

  /// A finger, more or less there, and more or less down.
  void _finger(Offset at, {double seen = 1, double down = 1}) {
    if (seen <= 0) return;
    _on
      ..drawCircle(at, 7 + 5 * (1 - down) + 2, Paint()..color = Colors.white.withValues(alpha: .22 * seen))
      ..drawCircle(at, 6.4 - down, Paint()..color = Colors.white.withValues(alpha: .94 * seen));
  }

  void _done(Offset at, double shown) {
    if (shown <= 0) return;
    final size = Curves.easeOutBack.transform(shown);
    _on
      ..drawCircle(at, 9 * size, Paint()..color = const Color(0xFF3FBF7F))
      ..drawPath(
        Path()
          ..moveTo(at.dx - 4 * size, at.dy + .4 * size)
          ..lineTo(at.dx - 1 * size, at.dy + 3.4 * size)
          ..lineTo(at.dx + 4.4 * size, at.dy - 3 * size),
        _line(Colors.white, 2 * size),
      );
  }

  // ---- The scenes

  void _hands() {
    _plate();
    final slid = _stay(.06, .32, .84, .98), turned = _ease(.46, .8) * math.pi / 2;
    final at = Offset.lerp(const Offset(8, -10), const Offset(-10, 8), slid)!;
    if (_stay(.38, .46, .84, .92) case final ring when ring > 0) {
      final around = Path()..addPolygon([for (final p in _round(21, at)) _iso(p.dx, p.dy, 0)], true);
      _on.drawPath(around, _line(const Color(0xFF2B6FE0).withValues(alpha: ring), 2));
    }
    _stand(_square(10, turn: turned, at: at), 0, 20);
    _finger(_iso(at.dx, at.dy, 14), seen: _stay(0, .05, .33, .38), down: _stay(.02, .06, .32, .35));
    final angle = turned + .5;
    final hold = at + Offset(math.cos(angle), math.sin(angle)) * 21;
    _finger(_iso(hold.dx, hold.dy, 0), seen: _stay(.38, .44, .82, .88), down: _stay(.42, .47, .8, .84));
  }

  /// The logo of the Décider team, in the words of SVG: each letter as the line that is thickened, on a height of 100.
  static final _letters = [
    (
      9.6,
      _svg(
        'M44.08 -53.6 L39.88 -66.31 A5.99 0 32.31 -70.12 A5.99 0 28.49 -62.55 L33.41 -47.63 A5.2 1 28.48 -40.8 L10.79 -40.8 A5.99 0 4.8 -34.81 '
        'A5.99 0 10.79 -28.8 L35.21 -28.8 A5.99 1 41.2 -22.81 A5.99 1 35.21 -16.8 L14.79 -16.8 A5.99 0 8.8 -10.81 A5.99 0 14.79 -4.8 L35.2 -4.8 '
        'A18 0 53.2 -22.8 A16 0 52.39 -28.44 L44.08 -53.6',
      ),
    ),
    (
      10.4,
      _svg(
        'M65.6 -22.8 L100.8 -22.8 A17.6 0 67.81 -31.33 A17.6 0 92.53 -7.87 M82.2 -54.2 L89.2 -62.6 M144.06 -35.03 A17.6 0 113.8 -22.8 '
        'A17.6 0 144.06 -10.57 M157.96 -40.4 L157.96 -5.2 M157.96 -56.1 L157.96 -55.9 M206.16 -22.8 A17.6 1 170.96 -22.8 A17.6 1 206.16 -22.8 '
        'M206.16 -63.1 L206.16 -5.2 M219.16 -22.8 L254.36 -22.8 A17.6 0 221.37 -31.33 A17.6 0 246.09 -7.87',
      ),
    ),
    (
      9.2,
      _svg(
        'M278.78 -24.5 L278.78 2.59 A5.8 1 272.98 8.39 A5.8 1 267.17 2.59 L267.17 -22.17 A18.82 1 285.99 -40.99 L302.15 -40.99 '
        'A5.8 1 307.95 -35.18 A5.8 1 302.15 -29.38 L299.47 -29.38 A5.8 0 293.67 -23.57 A5.8 0 299.47 -17.76 L304.95 -17.76',
      ),
    ),
  ];

  /// "M x y", "L x y", and "A radius clockwise x y" for the arcs.
  static Path _svg(String words) {
    final path = Path(), all = words.split(' ');
    double number(int i) => double.parse(all[i]);
    for (var i = 0; i < all.length;) {
      final figure = all[i][0], first = double.parse(all[i].substring(1));
      switch (figure) {
        case 'M':
          path.moveTo(first, number(i + 1));
        case 'L':
          path.lineTo(first, number(i + 1));
        case _:
          path.arcToPoint(Offset(number(i + 2), number(i + 3)), radius: Radius.circular(first), clockwise: all[i + 1] == '1');
      }
      i += figure == 'A' ? 4 : 2;
    }
    return path;
  }

  /// Each letter takes its colour, then they slide on their plate.
  void _pieces() {
    const size = .4, colors = [Color(0xFF35D07A), Color(0xFFF5F5F2), Color(0xFFFF5A2B)];
    final apart = 1 - _stay(.42, .56, .9, .99), back = _stay(.4, .52, .92, .99);
    _on
      ..save()
      ..translate(80 - 156 * size, 60)
      ..scale(size);
    Offset away(int i) => Offset((i - 1) * 22 * apart, -14 * apart);
    // What holds them comes from below.
    if (back > 0) {
      for (final (width, path) in _letters) {
        _on.drawPath(path.shift(Offset(0, 46 * (1 - back) + 3)), _line(const Color(0xFF5B6472).withValues(alpha: back), width + 13));
      }
    }
    for (final (i, (width, path)) in _letters.indexed) {
      final from = .06 + i * .11, worn = _stay(from, from + .07, .92, .99), at = path.shift(away(i)), color = Color.lerp(_grey, colors[i], worn)!;
      _on
        ..drawPath(at.shift(const Offset(0, 4.5)), _line(Color.lerp(color, Colors.black, .42)!, width))
        ..drawPath(at, _line(color, width));
    }
    _on.restore();
    const spots = [Offset(29, 47), Offset(80, 47), Offset(133, 47)];
    for (final (i, spot) in spots.indexed) {
      final from = .02 + i * .11;
      _finger(spot, seen: _stay(from, from + .04, from + .08, from + .12), down: _stay(from + .02, from + .05, from + .07, from + .1));
    }
  }

  /// How high the picture stands at this place, from 0 to 1.
  static double _height(double x, double y) {
    double soft(double inside) => Curves.easeInOut.transform((inside / .09 + .5).clamp(0.0, 1.0));
    double mountain(double top, double side, double peak) => soft(y - peak - (x - top).abs() / side * (1 - peak));
    final sun = soft(.12 - Offset(x - .8, (y - .22) * .74).distance);
    return math.max(sun * .8, math.max(mountain(.3, .3, .36), mountain(.68, .32, .54) * .62));
  }

  void _relief() {
    const frame = Rect.fromLTWH(38, 17, 84, 62);
    final line = frame.left + frame.width * _stay(.12, .5, .88, .99);
    // The picture, flat and grey.
    _on
      ..save()
      ..clipRect(Rect.fromLTRB(line, 0, _w, _h))
      ..drawRRect(RRect.fromRectAndRadius(frame, const Radius.circular(5)), Paint()..color = const Color(0xFF5B6472))
      ..clipRRect(RRect.fromRectAndRadius(frame, const Radius.circular(5)))
      ..drawCircle(const Offset(105, 31), 7, Paint()..color = const Color(0xFFD9DEE6))
      ..drawPath(Path()..addPolygon(const [Offset(38, 79), Offset(63, 40), Offset(88, 79)], true), Paint()..color = const Color(0xFFB4BBC6))
      ..drawPath(Path()..addPolygon(const [Offset(72, 79), Offset(95, 51), Offset(122, 79)], true), Paint()..color = const Color(0xFF8F98A6))
      ..restore();
    if (line <= frame.left + .5) return;
    // The same, laid in strands that rise.
    _on
      ..save()
      ..clipRect(Rect.fromLTRB(0, 0, line, _h));
    const rows = 17;
    for (var r = 0; r < rows; r++) {
      final y = r / (rows - 1), path = Path();
      for (var i = 0; i <= 42; i++) {
        final x = i / 42, at = Offset(frame.left + x * frame.width, frame.top + 6 + y * (frame.height - 6) - 7.5 * _height(x, y));
        i == 0 ? path.moveTo(at.dx, at.dy) : path.lineTo(at.dx, at.dy);
      }
      final under = Path.from(path)
        ..lineTo(frame.right, frame.bottom + 4)
        ..lineTo(frame.left, frame.bottom + 4)
        ..close();
      _on
        ..drawPath(under, Paint()..color = _night)
        ..drawPath(path, _line(Color.lerp(_tones.$3, r.isEven ? _tones.$1 : _tones.$2, .35 + .65 * y)!, 2.5));
    }
    _on.restore();
    if (_stay(.12, .15, .47, .52) case final seen when seen > 0) {
      _on.drawLine(Offset(line, 10), Offset(line, 86), _line(Colors.white.withValues(alpha: seen), 1.6));
    }
  }

  void _text() {
    const half = 21.0, high = 25.0;
    _plate(36);
    _stand([const Offset(-half - 7, -9), const Offset(half + 7, -9), const Offset(half + 7, 9), const Offset(-half - 7, 9)], 0, high);
    const word = 'Léa';
    final shown = (_ease(.1, .42, Curves.linear) * word.length).ceil() - (_ease(.9, .98, Curves.linear) * word.length).ceil();
    // On the long side, as if it were in front of the eye.
    final corner = _iso(-half - 7, 9, high);
    _on
      ..save()
      ..transform(
        (Matrix4.identity()
              ..setEntry(0, 0, .866)
              ..setEntry(1, 0, .5)
              ..setEntry(0, 3, corner.dx)
              ..setEntry(1, 3, corner.dy))
            .storage,
      );
    final words = TextPainter(
      text: TextSpan(
        text: word.substring(0, shown.clamp(0, word.length)),
        style: TextStyle(fontFamily: font, fontSize: 24, height: 1, fontWeight: FontWeight.w700, color: Colors.white),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final whole = TextPainter(
      text: TextSpan(
        text: word,
        style: TextStyle(fontFamily: font, fontSize: 24, height: 1, fontWeight: FontWeight.w700),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final at = Offset((56 - whole.width) / 2, 0);
    // It stands out of the side.
    for (var i = 4; i >= 0; i--) {
      final deep = Offset(-.35 * i.toDouble() + .7, .45 * i.toDouble() - .8);
      final text = i == 0
          ? words
          : (TextPainter(
              text: TextSpan(
                text: words.plainText,
                style: words.text!.style!.copyWith(color: const Color(0xFF7A2C04)),
              ),
              textDirection: TextDirection.ltr,
            )..layout());
      text.paint(_on, at + deep);
    }
    if ((t * 9).floor().isEven && t < .55) {
      final x = at.dx + words.width + 1.5;
      _on.drawLine(Offset(x, 3), Offset(x, 21), _line(Colors.white, 1.4));
    }
    _on.restore();
  }

  void _pose() {
    const ground = 82.0;
    _on.drawLine(const Offset(30, ground + 2), const Offset(130, ground + 2), _line(_shade, 4));
    final turned = _ease(.36, .6) * (1 - _ease(.97, 1)), lost = 1 - _ease(.3, .38);
    // What had to hold it up.
    if (lost > 0 && turned == 0) {
      for (var i = 0; i < 9; i++) {
        final x = 48 + i * 8.0;
        if (x > 68 && x < 92) continue;
        _on.drawLine(Offset(x, 38 + (1 - lost) * 40), Offset(x, ground - 1), _line(_grey.withValues(alpha: .8 * lost), 2));
      }
    }
    _on
      ..save()
      ..translate(80, 50 - 8 * math.sin(turned * math.pi))
      ..rotate(turned * math.pi);
    for (var k = 0; k < 14; k++) {
      final y = -30 + 2.2 + k * 4.4, half = k < 4 ? 37.0 : 11.0;
      _on.drawLine(Offset(-half, y), Offset(half, y), _line(k.isEven ? _tones.$2 : _tones.$3, 3.9));
    }
    _on.restore();
    _done(const Offset(122, 24), _stay(.62, .72, .92, .97));
  }

  void _cut() {
    _plate();
    final apart = _stay(.3, .52, .82, .96), plane = _stay(.04, .16, .3, .4);
    const middle = 23.0;
    final low = _square(12), away = Offset(21 * apart, -2 * apart), back = Offset(-21 * apart, 2 * apart);
    _stand(low, 0, middle, lift: back);
    for (final x in [-5.0, 5.0]) {
      if (apart > .05) _stand(_round(2.4, Offset(x, 0)), middle, middle + 5, tones: _teal, layer: 2.5, lift: back);
    }
    _stand(low, middle * (1 - apart), middle * (1 - apart) + 22, lift: away);
    if (plane > 0) {
      final x = 40 - 14 * plane;
      final sheet = Path()..addPolygon([for (final p in _square(x)) _iso(p.dx, p.dy, middle)], true);
      _on
        ..drawPath(sheet, Paint()..color = Colors.white.withValues(alpha: .28 * plane))
        ..drawPath(sheet, _line(Colors.white.withValues(alpha: .8 * plane), 1.2));
    }
  }

  void _colors() {
    _plate();
    const high = 42.0;
    final painted = _stay(.1, .6, .9, .99) * high;
    _stand(
      _round(14),
      0,
      high,
      each: (z) => z > painted
          ? _tones
          : z < 14
          ? _teal
          : z < 28
          ? _tones
          : _violet,
    );
    final sway = math.sin(t * math.pi * 14) * 9;
    _finger(_iso(10, 10, painted) + Offset(sway, 0), seen: _stay(.05, .1, .6, .66), down: 1);
  }

  void _curves() {
    const ground = 80.0, radius = 46.0, count = 15;
    _on.drawLine(const Offset(24, ground + 2), const Offset(136, ground + 2), _line(_shade, 4));
    final fine = _stay(.22, .55, .9, .99);
    double edge(int k) {
      final even = k / count, soft = math.sin(k / count * math.pi / 2);
      return radius * (even + (soft - even) * fine);
    }

    for (var k = 0; k < count; k++) {
      final low = edge(k), high = edge(k + 1), half = math.sqrt(math.max(0, radius * radius - low * low)), thick = (high - low) * .84;
      if (half < thick) continue;
      _on.drawLine(
        Offset(80 - half + thick / 2, ground - (low + high) / 2),
        Offset(80 + half - thick / 2, ground - (low + high) / 2),
        _line(Color.lerp(_tones.$3, _tones.$1, k / count)!, thick),
      );
    }
    _done(const Offset(134, 24), _stay(.56, .64, .9, .96));
  }

  void _follow() {
    const phone = Rect.fromLTWH(55, 7, 50, 82);
    final grown = _ease(.04, .86, Curves.linear) * (1 - _ease(.97, 1));
    _on
      ..drawRRect(RRect.fromRectAndRadius(phone, const Radius.circular(9)), Paint()..color = const Color(0xFF3A3F4A))
      ..drawRRect(RRect.fromRectAndRadius(phone.deflate(2.4), const Radius.circular(7)), Paint()..color = const Color(0xFF12141A));
    const layers = 11, ground = 62.0;
    final laid = grown * layers;
    double half(int k) => 13 - 4 * math.sin(k / layers * math.pi);
    for (var k = 0; k < layers && k < laid; k++) {
      final far = (laid - k).clamp(0.0, 1.0), right = k.isEven;
      final from = Offset(80 + (right ? -half(k) : half(k)), ground - k * 3.2), to = from + Offset((right ? 2 : -2) * half(k) * far, 0);
      _on.drawLine(from, to, _line(k.isEven ? _tones.$2 : _tones.$1, 2.8));
      if (laid - k < 1 || k == layers - 1) {
        _on.drawPath(
          Path()..addPolygon([
            to + const Offset(0, -2),
            to + const Offset(-4, -7),
            to + const Offset(-4, -13),
            to + const Offset(4, -13),
            to + const Offset(4, -7),
          ], true),
          Paint()..color = const Color(0xFFC9CFD9),
        );
      }
    }
    _on
      ..drawLine(const Offset(64, 73), const Offset(96, 73), _line(const Color(0xFF3A3F4A), 3))
      ..drawLine(const Offset(64, 73), Offset(64 + 32 * grown, 73), _line(_tones.$2, 3));
    // It says when it is done.
    if (_stay(.87, .91, .96, .99) case final told when told > 0) {
      for (final (i, r) in [16.0, 24.0].indexed) {
        for (final side in [0.0, math.pi]) {
          _on.drawArc(
            Rect.fromCircle(center: const Offset(80, 48), radius: 22 + r),
            side - .35,
            .7,
            false,
            _line(_tones.$1.withValues(alpha: told * (1 - i * .4)), 2.4),
          );
        }
      }
    }
  }

  void _faults() {
    const ground = 80.0;
    _on.drawLine(const Offset(24, ground + 2), const Offset(136, ground + 2), _line(_shade, 4));
    final clean = _stay(.38, .62, .92, .99);
    for (var i = 0; i < 9; i++) {
      // The strings go one by one, from the top.
      final left = 1 - ((clean * 9) - (8 - i)).clamp(0.0, 1.0);
      if (left == 0) continue;
      final y = 74.0 - i * 6, sag = 3 + (i * 37 % 5);
      _on.drawPath(
        Path()
          ..moveTo(56, y)
          ..quadraticBezierTo(80, y + sag, 104, y - 2 + (i * 17 % 4)),
        _line(_tones.$1.withValues(alpha: .75 * left), .9),
      );
    }
    for (final x in [48.0, 112.0]) {
      for (var k = 0; k < 14; k++) {
        final rough = (1 - clean) * ((k * 53 % 7) - 3) * .5, half = 9.0 - k * .32;
        _on.drawLine(Offset(x - half + rough, ground - 2 - k * 4), Offset(x + half + rough, ground - 2 - k * 4), _line(k.isEven ? _tones.$2 : _tones.$3, 3.6));
      }
    }
    _done(const Offset(80, 30), _stay(.64, .74, .92, .97));
  }

  void _looks() {
    const card = Rect.fromLTWH(44, 12, 72, 72);
    void screen(Color back, Color panel, Color words, Color button, {bool glass = false}) {
      _on.drawRRect(RRect.fromRectAndRadius(card, const Radius.circular(10)), Paint()..color = back);
      if (glass) {
        final light = Paint()
          ..shader = const RadialGradient(colors: [Color(0xCCF6741F), Color(0x00F6741F)])
              .createShader(Rect.fromCircle(center: const Offset(62, 34), radius: 32));
        _on.drawRRect(RRect.fromRectAndRadius(card, const Radius.circular(10)), light);
      }
      final low = RRect.fromRectAndRadius(const Rect.fromLTWH(50, 46, 60, 32), const Radius.circular(8));
      _on.drawRRect(low, Paint()..color = panel);
      if (glass) _on.drawRRect(low, _line(Colors.white.withValues(alpha: .45), .8));
      _on
        ..drawLine(const Offset(57, 54), const Offset(88, 54), _line(words, 3))
        ..drawLine(const Offset(57, 60), const Offset(78, 60), _line(words.withValues(alpha: .45), 2.4))
        ..drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(56, 66, 48, 8), const Radius.circular(4)), Paint()..color = button);
      for (var k = 0; k < 6; k++) {
        final half = 11.0 - k * 1.2;
        _on.drawLine(Offset(80 - half, 40 - k * 3.4), Offset(80 + half, 40 - k * 3.4), _line(k.isEven ? _tones.$2 : _tones.$1, 3));
      }
    }

    void swept(double far, VoidCallback draw) {
      if (far <= 0) return;
      final x = card.left - 30 + (card.width + 60) * far;
      _on
        ..save()
        ..clipPath(Path()..addPolygon([Offset.zero, Offset(x + 14, 0), Offset(x - 14, _h), const Offset(0, _h)], true));
      draw();
      _on.restore();
    }

    void light() => screen(const Color(0xFFF1F3F6), Colors.white, const Color(0xFF22252B), const Color(0xFFB34A00));
    light();
    swept(_ease(.18, .36), () => screen(const Color(0xFF14161B), const Color(0xFF23262E), Colors.white, _tones.$2));
    swept(_ease(.48, .62), () => screen(const Color(0xFF050608), const Color(0x33FFFFFF), Colors.white, const Color(0xFFE9ECF1), glass: true));
    swept(_ease(.88, 1), light);
  }

  @override
  bool shouldRepaint(ScenePainter old) => old.scene != scene || old.font != font;
}
