import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../printer/control.dart';
import '../printer/link.dart';
import '../state/session.dart';
import 'printer_widgets.dart';
import 'widgets.dart';

/// The names of the parts of a print, as people know them: the slicer adds numbers, and Klipper puts all in capitals.
List<String> partNames(List<PrintPart> parts) {
  String plain(PrintPart part) {
    var name = part.id
        .replaceFirst(RegExp(r'_id_\d+_copy_\d+$', caseSensitive: false), '')
        .replaceFirst(RegExp(r'\.(stl|3mf|step|stp|obj|drc|amf|svg)$', caseSensitive: false), '')
        .replaceAll('_', ' ')
        .trim();
    if (name == name.toUpperCase()) name = name.toLowerCase();
    return name.isEmpty ? 'Pièce' : name[0].toUpperCase() + name.substring(1);
  }

  final names = parts.map(plain).toList(), seen = <String, int>{};
  return [
    for (final name in names)
      if (names.where((n) => n == name).length == 1) name else '$name ${seen[name] = (seen[name] ?? 0) + 1}',
  ];
}

/// Opens [PartsSheet], and tells how many parts were left out.
class PartsButton extends StatelessWidget {
  const PartsButton({super.key, required this.session});

  final PrinterSession session;

  @override
  Widget build(BuildContext context) {
    final parts = session.status!.parts, out = parts.where((p) => p.cancelled).length;
    return TextButton.icon(
      onPressed: () => openSheet<void>(context, PartsSheet(session: session), height: .85),
      icon: const Icon(Icons.layers_clear_outlined),
      label: Text(switch (out) {
        0 => 'Annuler une seule pièce',
        1 => '1 pièce annulée sur ${parts.length}',
        _ => '$out pièces annulées sur ${parts.length}',
      }),
    );
  }
}

/// The plate seen from above: a part that went wrong is left out, and the others go on.
class PartsSheet extends StatelessWidget {
  const PartsSheet({super.key, required this.session});

  final PrinterSession session;

  Future<void> _leaveOut(BuildContext context, PrintPart part, String name) async {
    final left = session.status?.parts.where((p) => !p.cancelled).length ?? 0;
    if (left <= 1) {
      final sure = await confirm(
        context,
        'C’est la dernière pièce : autant arrêter l’impression.',
        title: 'Arrêter l’impression ?',
        yes: 'Arrêter',
        no: 'Continuer',
      );
      if ((sure ?? false) && await session.stop(session.link.stop) && context.mounted) closePage(context);
      return;
    }
    final sure = await confirm(
      context,
      'L’imprimante la laisse comme elle est et finit les autres. Impossible de la reprendre ensuite.',
      title: 'Annuler « $name » ?',
      yes: 'Annuler la pièce',
      no: 'Continuer',
    );
    if (sure ?? false) await session.act(() => session.link.ability<PartControl>()!.leaveOut(part));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final status = session.status, parts = status?.parts ?? const <PrintPart>[], names = partNames(parts);
      final active = status?.active ?? false;
      void choose(int i) => _leaveOut(context, parts[i], names[i]);
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        children: [
          Text('Annuler une seule pièce', style: context.texts.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(
            active ? 'Une pièce s’est décollée ? Touchez-la : les autres continuent.' : 'L’impression est finie.',
            style: TextStyle(color: context.colors.onSurfaceVariant),
          ),
          SessionTroubles(session: session),
          if (parts.every((p) => p.outline.length > 2)) ...[
            const SizedBox(height: 14),
            _Plan(parts: parts, onTap: active && !session.acting ? choose : null),
            const SizedBox(height: 4),
            Text(
              'Vu de dessus, l’avant du plateau en bas',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: context.colors.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 8),
          for (final (i, part) in parts.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              enabled: !part.cancelled,
              leading: _Number(i + 1, part: part),
              title: Text(names[i], style: part.cancelled ? const TextStyle(decoration: TextDecoration.lineThrough) : null),
              subtitle: part.cancelled ? const Text('Annulée') : (part.current ? const Text('S’imprime en ce moment') : null),
              trailing: part.cancelled || !active
                  ? null
                  : TextButton(
                      onPressed: session.acting ? null : () => choose(i),
                      child: Text('Annuler', semanticsLabel: 'Annuler ${names[i]}'),
                    ),
            ),
        ],
      );
    },
  );
}

class _Number extends StatelessWidget {
  const _Number(this.number, {required this.part});

  final int number;
  final PrintPart part;

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: 16,
    backgroundColor: part.cancelled ? context.colors.surfaceContainerHighest : context.colors.primaryContainer,
    foregroundColor: part.cancelled ? context.colors.onSurfaceVariant : context.colors.onPrimaryContainer,
    child: FittedBox(
      child: Padding(padding: const EdgeInsets.all(4), child: Text('$number')),
    ),
  );
}

class _Plan extends StatelessWidget {
  const _Plan({required this.parts, required this.onTap});

  final List<PrintPart> parts;
  final void Function(int index)? onTap;

  @override
  Widget build(BuildContext context) {
    final points = parts.expand((p) => p.outline);
    final xs = points.map((p) => p.$1), ys = points.map((p) => p.$2);
    final frame = Rect.fromLTRB(xs.reduce(min), ys.reduce(min), xs.reduce(max), ys.reduce(max));
    return ExcludeSemantics(
      // The list below says the same, with words.
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .36),
        child: AspectRatio(
          aspectRatio: (frame.width / max(frame.height, 1)).clamp(.8, 2.2),
          child: LayoutBuilder(
            builder: (context, box) {
              final painter = _PlanPainter(parts, frame, box.biggest, context.colors, context.texts.titleMedium!, MediaQuery.textScalerOf(context));
              return GestureDetector(
                onTapUp: onTap == null
                    ? null
                    : (touch) {
                        if (painter.at(touch.localPosition) case final int i) onTap!(i);
                      },
                child: CustomPaint(painter: painter, size: box.biggest),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _PlanPainter extends CustomPainter {
  _PlanPainter(this.parts, Rect frame, Size size, this.colors, this.letters, this.scaler) {
    const margin = 14.0;
    final scale = min((size.width - 2 * margin) / max(frame.width, 1), (size.height - 2 * margin) / max(frame.height, 1));
    Offset place((double, double) p) => Offset(size.width / 2 + (p.$1 - frame.center.dx) * scale, size.height / 2 - (p.$2 - frame.center.dy) * scale);
    outlines = [for (final part in parts) Path()..addPolygon(part.outline.map(place).toList(), true)];
  }

  final List<PrintPart> parts;
  final ColorScheme colors;
  final TextStyle letters;
  final TextScaler scaler;
  late final List<Path> outlines;

  /// The part under the finger, or the nearest one: some are thinner than it.
  int? at(Offset touch) {
    int? best;
    var least = 24.0;
    for (final (i, outline) in outlines.indexed) {
      if (parts[i].cancelled) continue;
      if (outline.contains(touch)) return i;
      final box = outline.getBounds();
      final far = Offset(max(0, max(box.left - touch.dx, touch.dx - box.right)), max(0, max(box.top - touch.dy, touch.dy - box.bottom))).distance;
      if (far < least) (best, least) = (i, far);
    }
    return best;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14)), Paint()..color = colors.surfaceContainerHigh);
    for (final (i, outline) in outlines.indexed) {
      final part = parts[i], box = outline.getBounds();
      canvas
        ..drawPath(outline, Paint()..color = part.cancelled ? colors.surfaceContainerHighest : colors.primaryContainer)
        ..drawPath(
          outline,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = part.current && !part.cancelled ? 3 : 1.2
            ..color = part.cancelled ? colors.outlineVariant : colors.primary,
        );
      final number = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: letters.copyWith(
            fontWeight: FontWeight.w700,
            color: part.cancelled ? colors.onSurfaceVariant : colors.onPrimaryContainer,
            decoration: part.cancelled ? TextDecoration.lineThrough : null,
          ),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler.clamp(maxScaleFactor: 1.4),
      )..layout();
      // Above a part that it would hide.
      final fits = box.width > number.width + 4 && box.height > number.height;
      number
        ..paint(canvas, (fits ? box.center : box.topCenter - Offset(0, number.height / 2 + 2)) - number.size.center(Offset.zero))
        ..dispose();
    }
  }

  @override
  bool shouldRepaint(_PlanPainter old) => true;
}
