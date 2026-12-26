import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../state/guide.dart';
import '../state/studio.dart';
import 'plate_view.dart';
import 'widgets.dart';

enum _Hint {
  drag('Glissez la pièce pour la déplacer.'),
  look('Deux doigts pour approcher et tourner autour.'),

  /// What the guide speaks of: its card has the words.
  touch('');

  const _Hint(this.words);

  final String words;
}

/// A finger that shows on the plate what fingers can do there, the first time. It leaves at the first touch and does not come back.
class GestureHint extends StatefulWidget {
  const GestureHint({super.key});

  static Iterable<String> get all => [_Hint.drag.name, _Hint.look.name];

  @override
  State<GestureHint> createState() => _GestureHintState();
}

class _GestureHintState extends State<GestureHint> with SingleTickerProviderStateMixin {
  /// Twice the gesture, and that is all.
  late final _time = AnimationController(vsync: this, duration: const Duration(milliseconds: 5200))..addStatusListener(_ended);
  _Hint? _shown, _next;
  Timer? _soon;

  _Hint? _wanted(Studio studio) {
    if (studio.stage != Stage.prepare || studio.slicing || studio.busy || studio.painting != null || studio.scene.isEmpty) return null;
    if (studio.guide case final guide?) return guide.step.spot == Spot.piece ? _Hint.touch : null;
    final knows = studio.discovery.knows;
    if (studio.selection.length == 1 && studio.part == null && studio.tool == Tool.none && !knows(_Hint.drag.name)) return _Hint.drag;
    if (studio.selection.isEmpty && knows(_Hint.drag.name) && !knows(_Hint.look.name)) return _Hint.look;
    return null;
  }

  void _follow(_Hint? wanted) {
    if (wanted == _next) return;
    _next = wanted;
    _soon?.cancel();
    if (_shown != null && _shown != wanted) _hide();
    // Once what just came is in its place.
    if (wanted != null) _soon = Timer(const Duration(milliseconds: 900), _show);
  }

  void _show() {
    if (!mounted || _next == null || !(ModalRoute.of(context)?.isCurrent ?? true)) return _again();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_touched);
    setState(() => _shown = _next);
    unawaited(_time.forward(from: 0));
  }

  /// Another page is over the plate: later.
  void _again() {
    if (mounted && _next != null) _soon = Timer(const Duration(milliseconds: 900), _show);
  }

  void _touched(PointerEvent event) {
    if (event is PointerDownEvent) _learn();
  }

  void _ended(AnimationStatus status) {
    if (status == AnimationStatus.completed) _learn();
  }

  void _learn() {
    final shown = _shown;
    if (shown == null) return;
    _hide();
    if (shown != _Hint.touch) unawaited(context.readStudio.discovery.learn(shown.name));
  }

  void _hide() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_touched);
    _time.stop();
    _shown = null;
    if (mounted) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _soon?.cancel();
    if (_shown != null) GestureBinding.instance.pointerRouter.removeGlobalRoute(_touched);
    _time.dispose();
    super.dispose();
  }

  /// The middle of what is selected, on the screen.
  Offset? _middle(Studio studio, Size size) {
    final instance = _shown == _Hint.touch ? studio.guide?.pointed : studio.selectedInstances.firstOrNull;
    if (instance == null) return size.center(Offset.zero);
    final [x, y, z] = [for (var i = 0; i < 3; i++) (instance.min[i] + instance.max[i]) / 2];
    final at = studio.view.project(x, y, z);
    if (at == null) return null;
    final scale = PlateView.scaleOf(size, MediaQuery.devicePixelRatioOf(context));
    return Offset(at.$1 / scale, at.$2 / scale);
  }

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    _follow(_wanted(studio));
    final shown = _shown;
    if (shown == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) => AnimatedBuilder(
          animation: _time,
          builder: (context, _) {
            final at = _middle(studio, box.biggest);
            if (at == null) return const SizedBox.shrink();
            // Those who asked for fewer animations only read it.
            final still = MediaQuery.disableAnimationsOf(context);
            final seen = Curves.easeOut.transform(math.min(1, math.min(_time.value, 1 - _time.value) * 14));
            return Opacity(
              opacity: seen,
              child: Stack(
                children: [
                  if (!still) Positioned.fill(child: CustomPaint(painter: _Fingers(shown, at, (_time.value * 2) % 1, context.colors.primary))),
                  if (shown.words.isNotEmpty)
                    Positioned(
                      left: 24,
                      right: 24,
                      top: (at.dy + 112).clamp(90, math.max(90, box.maxHeight - 90)), // under the handles
                      child: Center(
                        child: Panel(
                          radius: 14,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                          child: Text(
                            shown.words,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Fingers extends CustomPainter {
  const _Fingers(this.hint, this.at, this.t, this.color);

  final _Hint hint;
  final Offset at;
  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    double between(double from, double to) => Curves.easeInOut.transform(((t - from) / (to - from)).clamp(0.0, 1.0));
    final seen = between(0, .12) * (1 - between(.82, .95)), down = between(.1, .2) * (1 - between(.76, .84)), gone = between(.22, .74);
    switch (hint) {
      case _Hint.drag:
        _finger(canvas, at, at + Offset(74 * gone, -18 * gone), seen, down);
      case _Hint.touch:
        // Beside it: a letter is smaller than a finger.
        final beside = at + const Offset(12, 16);
        _finger(canvas, beside, beside, seen, down);
      case _Hint.look:
        final apart = 24 + 44 * gone;
        for (final side in [-1.0, 1.0]) {
          Offset spot(double far) => at + Offset(side * far * .8, -side * far * .6);
          _finger(canvas, spot(24), spot(apart), seen, down);
        }
    }
  }

  /// The way it went, then the tip of the finger.
  void _finger(Canvas canvas, Offset from, Offset to, double seen, double down) {
    if (seen <= 0) return;
    if ((to - from).distance > 1) {
      canvas.drawLine(
        from,
        to,
        Paint()
          ..shader = LinearGradient(
            colors: [
              color.withValues(alpha: 0),
              color.withValues(alpha: .75 * seen),
            ],
          ).createShader(Rect.fromPoints(from, to).inflate(1))
          ..strokeWidth = 9
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas
      ..drawCircle(to, 27 - 8 * down, Paint()..color = color.withValues(alpha: .22 * seen))
      ..drawCircle(to, 15 - 2 * down, Paint()..color = Colors.white.withValues(alpha: .96 * seen))
      ..drawCircle(
        to,
        15 - 2 * down,
        Paint()
          ..color = color.withValues(alpha: seen)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4,
      );
  }

  @override
  bool shouldRepaint(_Fingers old) => old.t != t || old.at != at || old.hint != hint;
}
