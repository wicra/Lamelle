import 'package:material_ui/material_ui.dart';

import '../state/studio.dart';
import 'glass.dart';
import 'theme.dart';
import 'widgets.dart';

/// What the app can look like, each drawn small. The one touched is put on at once: the plate behind shows it.
class LookSheet extends StatelessWidget {
  const LookSheet({super.key});

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Apparence', style: context.texts.titleLarge),
        const SizedBox(height: 14),
        for (var i = 0; i < ThemeChoice.values.length; i += 2) ...[
          if (i > 0) const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _Choice(ThemeChoice.values[i])),
              const SizedBox(width: 12),
              Expanded(child: _Choice(ThemeChoice.values[i + 1])),
            ],
          ),
        ],
      ],
    ),
  );
}

class _Choice extends StatelessWidget {
  const _Choice(this.look);

  final ThemeChoice look;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio, chosen = studio.theme == look;
    return Semantics(
      button: true,
      selected: chosen,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => studio.setTheme(look),
        child: Column(
          children: [
            AspectRatio(
              aspectRatio: 1.25,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: chosen ? context.colors.primary : context.colors.outlineVariant, width: chosen ? 2.4 : 1),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: CustomPaint(painter: _Miniature(look)),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                look.label,
                textAlign: TextAlign.center,
                style: TextStyle(fontWeight: chosen ? FontWeight.w700 : FontWeight.w500, color: chosen ? context.colors.primary : null),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The plate with a cube on it, a panel and its button.
class _Miniature extends CustomPainter {
  const _Miniature(this.look);

  final ThemeChoice look;

  @override
  void paint(Canvas canvas, Size size) {
    if (look != ThemeChoice.system) return _draw(canvas, size, look);
    // By day and by night.
    _draw(canvas, size, ThemeChoice.light);
    canvas.clipPath(
      Path()
        ..moveTo(size.width * .66, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width, size.height)
        ..lineTo(size.width * .34, size.height)
        ..close(),
    );
    _draw(canvas, size, ThemeChoice.dark);
  }

  static void _draw(Canvas canvas, Size size, ThemeChoice look) {
    final (sky, ground, plate, line, panel, ink) = switch (look) {
      ThemeChoice.light => (0xFFF8FAFC, 0xFFDCE1E8, 0xFFC4C7CC, 0x33000000, 0xFFFFFFFF, 0xFF8D95A1),
      ThemeChoice.glass => (0xFF24272C, 0xFF050607, 0xFF16181B, 0x4DFFFFFF, 0x8C0B0C0E, 0xFFB9C0CB),
      _ => (0xFF2B303A, 0xFF14171C, 0xFF3A3D43, 0x40FFFFFF, 0xFF1B1E24, 0xFF7C8592),
    };
    final glass = look == ThemeChoice.glass, area = Offset.zero & size, unit = size.height / 100, middle = size.width / 2;
    Offset at(double x, double y, [double z = 0]) => Offset(middle + (x - y) * .82 * unit, (47 + (x + y) * .42 - z) * unit);
    Path face(List<Offset> corners) => Path()..addPolygon(corners, true);
    canvas.drawRect(
      area,
      Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(sky), Color(ground)]).createShader(area),
    );
    canvas.drawPath(face([at(-40, -40), at(40, -40), at(40, 40), at(-40, 40)]), Paint()..color = Color(plate));
    final thin = Paint()
      ..color = Color(line)
      ..strokeWidth = .5 * unit;
    for (var i = -40.0; i <= 40; i += 16) {
      canvas
        ..drawLine(at(i, -40), at(i, 40), thin)
        ..drawLine(at(-40, i), at(40, i), thin);
    }
    const s = 14.0;
    canvas
      ..drawPath(face([at(-s, s), at(s, s), at(s, s, 26), at(-s, s, 26)]), Paint()..color = const Color(0xFFD9651C))
      ..drawPath(face([at(s, -s), at(s, s), at(s, s, 26), at(s, -s, 26)]), Paint()..color = const Color(0xFFAE4B10))
      ..drawPath(face([at(-s, -s, 26), at(s, -s, 26), at(s, s, 26), at(-s, s, 26)]), Paint()..color = const Color(0xFFFF9A52));

    void slab(Rect box, double round) {
      final shape = RRect.fromRectAndRadius(box, Radius.circular(round * unit));
      canvas.drawRRect(shape, Paint()..color = Color(panel));
      if (!glass) return;
      canvas.drawRRect(
        shape.deflate(.4 * unit),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .9 * unit
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xB3FFFFFF), Color(0x40FFFFFF), Color(0x80FFFFFF)],
          ).createShader(box),
      );
    }

    void bar(double left, double top, double right, double bottom) => canvas.drawRRect(
      RRect.fromLTRBR(left * unit, top * unit, right * unit, bottom * unit, Radius.circular((bottom - top) / 2 * unit)),
      Paint()..color = Color(ink),
    );

    final width = size.width / unit;
    slab(Rect.fromLTRB(5 * unit, 6 * unit, 44 * unit, 19 * unit), 5);
    bar(9, 11, 32, 14);
    slab(Rect.fromLTRB(5 * unit, 71 * unit, size.width - 5 * unit, 95 * unit), 7);
    bar(11, 78, 34, 81);
    bar(11, 85, 26, 88);
    final button = Rect.fromLTRB((width - 51) * unit, 75.5 * unit, (width - 10) * unit, 90.5 * unit);
    canvas.drawRRect(
      RRect.fromRectAndRadius(button, Radius.circular(4.5 * unit)),
      glass
          ? (Paint()
              ..shader = const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: PolishedSteel.colors,
                stops: PolishedSteel.stops,
              ).createShader(button))
          : (Paint()..color = appTheme(look).colorScheme.primary),
    );
  }

  @override
  bool shouldRepaint(_Miniature old) => old.look != look;
}
