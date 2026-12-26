import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Three strands of filament, laid side by side in one go, write the l of Lamelle. The same drawing as `docs/logo.svg` and the icon of Android.
class Logo extends StatelessWidget {
  const Logo({super.key, this.size = 56});

  final double size;

  /// The colour of each strand and its shape, in the words of SVG.
  static const strands = [
    (
      0xFFBC4507,
      'M108,69.29 L108,64.97 C93.95,66.44 79.91,67.92 65.86,69.39 C63.18,69.68 60.5,69.96 57.82,70.24 C56.73,70.35 55.63,70.47 54.53,70.59 '
          'C52.9,70.76 51.49,71.09 50.05,70.16 C48.78,69.34 48.01,67.87 48.13,66.36 C48.2,65.42 48.58,64.19 48.8,63.24 C49.19,61.54 49.59,59.83 '
          '49.98,58.13 C50.79,54.61 51.6,51.09 52.42,47.58 C52.86,45.65 53.31,43.73 53.75,41.8 C53.88,41.26 54,40.71 54.13,40.16 C54.24,39.66 '
          '54.32,39.15 54.55,38.69 C55.74,36.39 59.21,36.87 59.71,39.45 C59.94,40.62 59.23,41.71 58.74,42.72 C58.28,43.66 57.79,44.58 57.27,45.49 '
          'C56.09,47.55 54.75,49.5 53.28,51.37 L51.32,59.88 C55.81,55.6 59.63,50.6 62.39,45.04 C63.02,43.76 63.75,42.46 63.98,41.03 C64.93,34.96 '
          '58.12,30.7 53.07,34.09 C51.77,34.97 50.79,36.27 50.3,37.76 C50.11,38.34 50,38.93 49.86,39.52 C49.61,40.62 49.36,41.72 49.1,42.82 '
          'C48.47,45.57 47.83,48.31 47.2,51.06 C46.48,54.2 45.75,57.33 45.03,60.46 C44.79,61.51 44.55,62.55 44.31,63.59 C44.13,64.36 43.93,65.12 '
          '43.85,65.91 C43.59,68.64 44.76,71.36 46.85,73.13 C48.28,74.34 50.11,75.05 51.99,75.1 C52.99,75.12 53.99,74.97 54.98,74.86 C56.69,74.68 '
          '58.39,74.5 60.1,74.32 C66.43,73.66 72.77,72.99 79.1,72.33 C88.74,71.31 98.37,70.3 108,69.29 Z M31.55,72.62 C31.15,71.19 30.89,69.74 '
          '30.77,68.26 C21.04,72.55 10.58,74.84 0,75.66 L0,79.97 C10.81,79.18 21.58,76.9 31.55,72.62 Z',
    ),
    (
      0xFFF6741F,
      'M108,75.02 L108,70.7 C98.29,71.72 88.59,72.74 78.88,73.76 C72.31,74.45 65.73,75.14 59.15,75.83 C57.69,75.99 56.23,76.14 54.76,76.29 '
          'C54.03,76.37 53.29,76.47 52.55,76.5 C50.66,76.56 48.77,76.06 47.16,75.07 C45.83,74.26 44.7,73.13 43.88,71.81 C42.68,69.87 42.2,67.55 '
          '42.51,65.3 C42.66,64.29 42.94,63.29 43.17,62.29 C43.56,60.59 43.96,58.88 44.35,57.18 C45.33,52.95 46.3,48.71 47.28,44.48 C47.64,42.94 '
          '47.99,41.4 48.35,39.86 C48.54,39.02 48.7,38.16 48.96,37.34 C49.59,35.39 50.95,33.71 52.72,32.67 C58.82,29.08 66.5,34.22 65.36,41.26 '
          'C65.1,42.84 64.34,44.27 63.63,45.68 C60.46,52 56.04,57.58 50.77,62.28 C50.56,63.17 50.36,64.06 50.15,64.94 C49.87,66.18 49.52,67.13 '
          '50.37,68.19 C57.36,62.79 63.15,55.95 67.23,48.1 C68.24,46.15 69.26,44.13 69.6,41.94 C71.2,31.72 60.63,23.99 51.38,28.5 C48.38,29.97 '
          '46.01,32.65 44.94,35.82 C44.49,37.14 44.24,38.53 43.93,39.89 C43.38,42.25 42.84,44.61 42.29,46.98 C41.42,50.77 40.54,54.56 39.67,58.35 '
          'C39.39,59.56 39.11,60.77 38.83,61.98 C38.58,63.06 38.3,64.13 38.19,65.24 C37.72,70.04 39.76,74.86 43.58,77.82 C46.13,79.79 49.26,80.84 '
          '52.49,80.8 C53.64,80.78 54.8,80.61 55.94,80.49 C57.65,80.31 59.36,80.13 61.06,79.95 C65.81,79.45 70.56,78.96 75.31,78.46 C86.21,77.31 '
          '97.1,76.17 108,75.02 Z M33.85,77.83 C33.1,76.6 32.48,75.3 31.99,73.95 C21.84,78.26 10.97,80.57 0,81.37 L0,85.68 C11.59,84.89 23.15,82.43 '
          '33.85,77.83 Z',
    ),
    (
      0xFFFFCB8E,
      'M108,80.75 L108,76.43 C97.03,77.58 86.06,78.73 75.09,79.89 C70.47,80.37 65.84,80.86 61.21,81.35 C59.5,81.53 57.8,81.71 56.09,81.88 '
          'C54.84,82.02 53.59,82.19 52.33,82.2 C48.62,82.22 44.97,80.88 42.15,78.46 C39.22,75.93 37.28,72.34 36.82,68.49 C36.49,65.64 37.06,63.42 '
          '37.69,60.68 C38.06,59.08 38.43,57.49 38.8,55.9 C39.75,51.77 40.7,47.65 41.65,43.53 C42.03,41.88 42.41,40.23 42.79,38.58 C43.07,37.38 '
          '43.31,36.17 43.74,35.01 C44.99,31.65 47.53,28.84 50.76,27.25 C58.36,23.51 67.54,27.27 70.36,35.29 C71.1,37.37 71.33,39.63 71.04,41.82 '
          'C70.7,44.3 69.61,46.53 68.48,48.73 C64.4,56.66 58.56,63.48 51.59,69.01 C52.15,69.17 52.7,69.07 53.26,69.01 C53.75,68.96 54.23,68.91 '
          '54.72,68.86 C56.11,68.71 57.49,68.56 58.88,68.42 C64.16,63.46 68.69,57.65 72.03,51.22 C73.8,47.81 75.29,44.64 75.44,40.75 C76,26.72 '
          '61.44,17.26 48.86,23.39 C44.57,25.48 41.17,29.31 39.6,33.82 C39,35.54 38.67,37.33 38.26,39.1 C37.69,41.57 37.12,44.04 36.55,46.52 '
          'C35.71,50.15 34.87,53.77 34.04,57.4 C33.76,58.61 33.48,59.82 33.2,61.03 C32.92,62.23 32.64,63.42 32.52,64.65 C31.9,70.98 34.29,77.13 '
          '39,81.41 C42.69,84.77 47.61,86.56 52.59,86.5 C53.67,86.49 54.74,86.35 55.81,86.24 C57.03,86.11 58.25,85.98 59.46,85.85 C63.61,85.42 '
          '67.75,84.98 71.89,84.55 C83.93,83.28 95.96,82.02 108,80.75 Z M37.58,82.42 C36.48,81.39 35.5,80.25 34.63,79.02 C23.65,83.74 11.89,86.24 '
          '0,87.09 L0,91.4 C12.89,90.57 25.79,87.75 37.58,82.42 Z',
    ),
  ];

  static const CustomPainter painter = _LogoPainter();

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: painter);
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter();

  static const night = Color(0xFF1B1E24), _tile = Rect.fromLTWH(18, 18, 72, 72);
  static final _strands = [for (final (color, shape) in Logo.strands) (Paint()..color = Color(color), _path(shape))];

  /// Only what the logo needs of SVG: M, L, C and Z, each with its letter.
  static Path _path(String shape) {
    final path = Path();
    for (final step in RegExp('([MLCZ])([^MLCZ]*)').allMatches(shape)) {
      final n = [for (final number in RegExp(r'-?[\d.]+').allMatches(step[2]!)) double.parse(number[0]!)];
      switch (step[1]) {
        case 'M':
          path.moveTo(n[0], n[1]);
        case 'L':
          path.lineTo(n[0], n[1]);
        case 'C':
          path.cubicTo(n[0], n[1], n[2], n[3], n[4], n[5]);
        default:
          path.close();
      }
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    drawTile(canvas, size);
    drawStrands(canvas);
  }

  /// The canvas of an Android icon is 108 wide, of which 72 are seen.
  static void drawTile(Canvas canvas, Size size) => canvas
    ..scale(size.width / 72)
    ..translate(-18, -18)
    ..clipRRect(RRect.fromRectAndRadius(_tile, const Radius.circular(18)))
    ..drawRect(_tile, Paint()..color = night);

  static void drawStrands(Canvas canvas) {
    for (final (paint, path) in _strands) {
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_LogoPainter old) => false;
}

/// The logo while it is being laid, like filament. Without a [value] the strands come in, stay a moment, then leave, for as long as it shows.
/// With one, they are laid as far as that: 0 for nothing yet, 1 for the whole letter.
class LivingLogo extends StatefulWidget {
  const LivingLogo({super.key, this.size = 56, this.value}) : opening = false;

  /// Takes over from what Android draws while it opens the app (`ic_logo_laid.xml`): the same place, the same size, once the letter is whole.
  /// The iPhone draws nothing before: there it begins with the first strand.
  const LivingLogo.opening({super.key}) : size = 192, value = null, opening = true;

  final bool opening;
  final double size;
  final double? value;

  @override
  State<LivingLogo> createState() => _LivingLogoState();
}

class _LivingLogoState extends State<LivingLogo> with TickerProviderStateMixin {
  /// A turn when there is no value; else how far the strands are, which follows the value smoothly.
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
    value: widget.opening && defaultTargetPlatform != TargetPlatform.iOS ? .5 : 0,
  );
  late final _laid = AnimationController(vsync: this, value: widget.value ?? 0);
  bool _still = false;

  void _move() {
    final value = widget.value;
    if (value != null) {
      _turn.stop();
      _still ? _laid.value = value : _laid.animateTo(value, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    } else if (_still) {
      _turn.stop();
    } else if (!_turn.isAnimating) {
      _turn.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // People who asked their phone for fewer animations.
    _still = MediaQuery.disableAnimationsOf(context);
    _move();
  }

  @override
  void didUpdateWidget(LivingLogo old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _move();
  }

  @override
  void dispose() {
    _turn.dispose();
    _laid.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final turning = widget.value == null;
    final logo = _still && turning
        ? Logo(size: widget.size)
        : RepaintBoundary(
            child: CustomPaint(
              size: Size.square(widget.size),
              painter: LaidLogo(turning ? _turn : _laid, turning: turning),
            ),
          );
    return widget.opening ? ClipOval(child: logo) : logo;
  }
}

/// The strands from one point of their way to another.
class LaidLogo extends CustomPainter {
  LaidLogo(this.time, {required this.turning}) : super(repaint: time);

  final Animation<double> time;

  /// Whether [time] is a turn of the endless animation, or how far the strands are.
  final bool turning;

  static const _wide = 4.3, _apart = 5.7, _under = 1.7;

  /// The way of the strand in the middle, as Bézier curves: in from the left, up, around the top, down, around the foot, and out.
  static const _way = [
    Offset(-2, 83.65),
    ...[Offset(26.739, 82.144), Offset(55.177, 70.105), Offset(66.684, 44.261)],
    ...[Offset(69.805, 37.251), Offset(64.674, 29.35), Offset(57, 29.35)],
    ...[Offset(52.064, 29.35), Offset(47.782, 32.756), Offset(46.672, 37.566)],
    ...[Offset(44.641, 46.361), Offset(42.611, 55.156), Offset(40.58, 63.951)],
    ...[Offset(38.726, 71.98), Offset(45.332, 79.446), Offset(53.527, 78.584)],
    ...[Offset(73.018, 76.536), Offset(92.509, 74.487), Offset(112, 72.439)],
  ];

  /// Points of the way for each curve, and the one from which the strands go over themselves.
  static const _steps = 40, _over = 88;

  /// Where the strands come into the tile and leave it.
  static const _in = .07, _out = .93;

  /// Each point of the way with the direction to its side, and how far along it is, from 0 to 1.
  static final ({List<Offset> points, List<Offset> sides, List<double> far}) _line = () {
    final points = <Offset>[], sides = <Offset>[], far = <double>[0];
    for (var i = 0; i < _way.length - 1; i += 3) {
      final [a, b, c, d] = _way.sublist(i, i + 4);
      for (var k = 0; k < _steps + (i == _way.length - 4 ? 1 : 0); k++) {
        final t = k / _steps, u = 1 - t;
        final speed = (b - a) * (3 * u * u) + (c - b) * (6 * u * t) + (d - c) * (3 * t * t);
        points.add(a * (u * u * u) + b * (3 * u * u * t) + c * (3 * u * t * t) + d * (t * t * t));
        sides.add(Offset(-speed.dy, speed.dx) / speed.distance);
      }
    }
    for (var i = 1; i < points.length; i++) {
      far.add(far.last + (points[i] - points[i - 1]).distance);
    }
    return (points: points, sides: sides, far: [for (final f in far) f / far.last]);
  }();

  /// The way beside the middle one, from one point to another, among those [first] to [last]; null when nothing of it is there.
  static Path? _part(double aside, double from, double to, int first, int last) {
    final (:points, :sides, :far) = _line;
    final start = math.max(from, far[first]), end = math.min(to, far[last]);
    if (end - start < 1e-4) return null;
    Offset at(int i) => points[i] + sides[i] * aside;
    Offset between(double f) {
      final i = far.indexWhere((x) => x >= f, first), before = math.max(i - 1, first);
      return i == before ? at(i) : Offset.lerp(at(before), at(i), (f - far[before]) / (far[i] - far[before]))!;
    }

    final path = Path()..moveTo(between(start).dx, between(start).dy);
    for (var i = first; i <= last; i++) {
      if (far[i] > start && far[i] < end) path.lineTo(at(i).dx, at(i).dy);
    }
    return path..lineTo(between(end).dx, between(end).dy);
  }

  static double _ease(double t, double from, double to) => Curves.easeInOutCubic.transform(((t - from) / (to - from)).clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    _LogoPainter.drawTile(canvas, size);
    // The letter to come.
    canvas.saveLayer(null, Paint()..color = const Color(0x2EFFFFFF));
    _LogoPainter.drawStrands(canvas);
    canvas.restore();
    final t = time.value;
    (double, double) reach(int strand) {
      final late = strand * .035;
      final (tail, head) = turning ? (_ease(t, .56 + late, .93 + late), _ease(t, late, .44 + late)) : (0.0, t);
      return (_in + (_out - _in) * tail - (tail == 0 ? _in : 0), _in + (_out - _in) * head + (head == 1 ? 1 - _out : 0));
    }

    final last = _line.points.length - 1;
    for (final (first, end) in [(0, _over), (_over, last)]) {
      final parts = [
        for (final (i, (color, _)) in Logo.strands.indexed)
          if (reach(i) case (final from, final to)) (Color(color), _part((i - 1) * _apart, from, to, first, end)),
      ];
      void draw(double width, StrokeCap cap, {Color? as}) {
        for (final (color, path) in parts) {
          if (path != null) canvas.drawPath(path, _stroke(as ?? color, width, cap));
        }
      }

      // What is laid now passes over what was laid before.
      if (first > 0) draw(_wide + 2 * _under, StrokeCap.butt, as: _LogoPainter.night);
      draw(_wide, StrokeCap.round);
    }
  }

  static Paint _stroke(Color color, double width, StrokeCap cap) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = cap;

  @override
  bool shouldRepaint(LaidLogo old) => old.time != time || old.turning != turning;
}

/// What fills a place until its content comes. Nothing for the first moment, so that a short wait does not blink.
class Waiting extends StatelessWidget {
  const Waiting({super.key, this.text, this.size = 64});

  final String? text;
  final double size;

  @override
  Widget build(BuildContext context) => Center(
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 450),
      curve: const Interval(.45, 1),
      builder: (_, shown, child) => Opacity(opacity: shown, child: child),
      child: Semantics(
        label: text == null ? 'Chargement' : null,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LivingLogo(size: size),
              if (text != null) ...[const SizedBox(height: 18), Text(text!, textAlign: TextAlign.center)],
            ],
          ),
        ),
      ),
    ),
  );
}
