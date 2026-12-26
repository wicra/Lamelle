import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../state/guide.dart';
import 'widgets.dart';

/// Where the guide is, what it says, and a button that does it. Above the tools, which stay as they are.
class GuideCard extends StatelessWidget {
  const GuideCard({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio, guide = studio.guide;
    if (guide == null) return const SizedBox.shrink();
    final step = guide.step, count = guide.steps.length, colors = context.colors;
    final still = MediaQuery.disableAnimationsOf(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 10, 10, 0),
      padding: const EdgeInsets.fromLTRB(14, 0, 4, 8),
      decoration: BoxDecoration(color: colors.primaryContainer, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  label: 'Étape ${guide.at + 1} sur $count',
                  child: Row(
                    children: [
                      for (var i = 0; i < count; i++)
                        Expanded(
                          child: AnimatedContainer(
                            duration: Duration(milliseconds: still ? 0 : 300),
                            height: 4,
                            margin: const EdgeInsets.only(right: 4),
                            decoration: BoxDecoration(
                              color: colors.onPrimaryContainer.withValues(alpha: i <= guide.at ? 1 : .22),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Quitter le guide',
                onPressed: guide.close,
                icon: Icon(Icons.close, size: 18, color: colors.onPrimaryContainer),
              ),
            ],
          ),
          AnimatedSwitcher(
            duration: Duration(milliseconds: still ? 0 : 220),
            layoutBuilder: (now, _) => now ?? const SizedBox.shrink(),
            child: Row(
              key: ValueKey(guide.at),
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          step.title,
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: colors.onPrimaryContainer),
                        ),
                        const SizedBox(height: 2),
                        Text(step.words, style: TextStyle(fontSize: 13, height: 1.3, color: colors.onPrimaryContainer)),
                      ],
                    ),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: colors.onPrimaryContainer),
                  onPressed: guide.acting || studio.busy ? null : guide.act,
                  child: Text(step.action, style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A ring that beats around what the guide speaks of: a few times, then it stays.
class Beacon extends StatefulWidget {
  const Beacon({super.key, required this.spot, required this.child, required this.radius, this.gap = -1});

  final Spot spot;

  /// That of the corners of the child, and the room left around it.
  final double radius, gap;
  final Widget child;

  @override
  State<Beacon> createState() => _BeaconState();
}

class _BeaconState extends State<Beacon> with SingleTickerProviderStateMixin {
  static const _beats = 6;
  late final _time = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100 * _beats),
  );
  bool _on = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final on = context.studio.guide?.step.spot == widget.spot;
    if (on == _on) return;
    _on = on;
    if (!on) {
      _time.stop();
    } else if (MediaQuery.disableAnimationsOf(context)) {
      _time.value = 1;
    } else {
      _time.forward(from: 0).ignore();
    }
  }

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CustomPaint(foregroundPainter: _on ? _Ring(_time, _beats, widget.radius, widget.gap, context.colors.primary) : null, child: widget.child);
}

class _Ring extends CustomPainter {
  _Ring(this.time, this.beats, this.radius, this.gap, this.color) : super(repaint: time);

  final Animation<double> time;
  final int beats;
  final double radius, gap;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final beat = time.isCompleted ? 0.0 : time.value * beats % 1, box = Offset.zero & size;
    void ring(double out, double seen, double width) => canvas.drawRRect(
      RRect.fromRectAndRadius(box.inflate(out), Radius.circular(radius + out)),
      Paint()
        ..color = color.withValues(alpha: seen)
        ..style = PaintingStyle.stroke
        ..strokeWidth = width,
    );
    ring(gap, 1, 2.5);
    if (beat > 0) ring(gap + 9 * Curves.easeOut.transform(beat), .55 * math.pow(1 - beat, 1.5), 3);
  }

  @override
  bool shouldRepaint(_Ring old) => old.color != color || old.radius != radius;
}
