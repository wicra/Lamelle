import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../state/printers.dart';
import '../state/remedies.dart';
import '../state/studio.dart';
import 'advisor_sheet.dart';
import 'calibration_view.dart';
import 'monitor_page.dart';
import 'printers_view.dart';
import 'profiles_view.dart';
import 'purge_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// What went wrong? Each fault with its drawing, then what to do about it.
class FaultsPage extends StatelessWidget {
  const FaultsPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const FitText('Impression ratée', alignment: Alignment.centerLeft)),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 20),
        children: [
          const PanelText('Touchez ce qui ressemble le plus à votre pièce. L’app dit quoi essayer, en commençant par ce qui marche le plus souvent.'),
          for (final fault in Fault.values)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              leading: FaultDrawing(fault),
              title: Text(fault.title),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openPage<void>(context, RemediesPage(fault: fault)),
            ),
        ],
      ),
    ),
  );
}

/// What to do about one fault, one thing at a time.
class RemediesPage extends StatefulWidget {
  const RemediesPage({super.key, required this.fault});

  final Fault fault;

  @override
  State<RemediesPage> createState() => _RemediesPageState();
}

class _RemediesPageState extends State<RemediesPage> {
  late final Studio _studio = context.readStudio;
  late final List<Remedy> _remedies = remediesFor(widget.fault);

  /// The settings now, by profile.
  Map<String, ConfigValues> _now = const {};
  final _done = <Remedy>{};

  /// The filament it is about. Another one with changes that are not saved comes first: the engine only keeps those of one.
  late int _slot = math.max(0, _studio.presets.filaments.indexWhere((f) => f.dirty));

  @override
  void initState() {
    super.initState();
    unawaited(Future.microtask(_load));
  }

  bool get _ofFilament => _remedies.any((r) => r.type == 'filament' || r.test != null);

  Future<void> _load() async {
    final now = await _studio.run(
      () async => {
        for (final type in ['print', 'filament'])
          type: ConfigValues(await _studio.engine.call('config', {'type': type, if (type == 'filament') 'slot': _slot}) as Json),
      },
    );
    if (mounted && now != null) setState(() => _now = now);
  }

  Future<void> _choose(int slot) async {
    if (slot == _slot || await leaveChanges(context, 'filament') == null) return;
    if (!mounted) return;
    setState(() {
      _slot = slot;
      _done.removeWhere((r) => r.type == 'filament');
    });
    await _load();
  }

  Future<void> _apply(Remedy remedy, Map<String, Turn> change) async {
    unawaited(HapticFeedback.mediumImpact());
    if (!await _studio.setProfile(remedy.type!, valuesOf(change), slot: _slot)) return;
    _done.add(remedy);
    await _load();
  }

  Future<void> _go(Place place) async {
    switch (place) {
      case Place.purge:
        await openPage<void>(context, const PurgePage());
      case Place.compare:
        if (_studio.scene.isEmpty) return _studio.notify('Ouvrez d’abord la pièce à comparer.');
        final navigator = Navigator.of(context)..popUntil((route) => route.isFirst);
        await _studio.show(Stage.prepare);
        if (navigator.mounted) await openAdvisor(navigator.context);
      case Place.control || Place.printer:
        final printer = _studio.linkedPrinter;
        await openPage<void>(context, printer == null ? const PrintersPage() : MonitorPage(printer: printer));
    }
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final filaments = context.studio.presets.filaments;
    var number = 0;
    return Scaffold(
      appBar: AppBar(title: const FitText('Quoi essayer', alignment: Alignment.centerLeft)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            Row(
              children: [
                FaultDrawing(widget.fault, size: 72),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(widget.fault.title, style: context.texts.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text('Un essai à la fois, dans cet ordre : vous saurez ce qui a marché.', style: TextStyle(color: context.colors.onSurfaceVariant)),
            if (_ofFilament && filaments.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final (i, f) in filaments.indexed)
                      ChoiceChip(
                        avatar: FilamentDot(color: f.color, label: '${i + 1}', size: 22),
                        label: Text(f.label.replaceFirst('Elegoo ', '')),
                        showCheckmark: false,
                        selected: i == _slot,
                        onSelected: (_) => _choose(i),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            for (final remedy in _remedies)
              if (_card(remedy, number + 1) case final Widget card) ...[if (++number > 0) card, const SizedBox(height: 10)],
            if (_done.isNotEmpty)
              const Advice(
                kind: AdviceKind.note,
                lines: null,
                text: 'Découpez à nouveau pour essayer. Pour garder ces réglages dans vos prochains projets, enregistrez le profil.',
              ),
          ],
        ),
      ),
    );
  }

  Widget? _card(Remedy remedy, int number) {
    final colors = context.colors, done = _done.contains(remedy);
    final now = remedy.type == null ? null : _now[remedy.type];
    if (remedy.type != null && now == null) return null;
    final change = now == null ? const <String, Turn>{} : remedy.change(now);
    // Already so, or as far as it is wise to go.
    if (remedy.type != null && change.isEmpty && !done) return null;
    final first = change.values.where((t) => t.unit.isNotEmpty && t.from is double).firstOrNull;
    final figures = first == null ? '' : 'De ${formatNumber(first.from as double, 2)} à ${formatNumber(first.to as double, 2)} ${first.unit}';
    final (String label, VoidCallback onTap)? action = switch (remedy) {
      Remedy(type: String _) => change.isEmpty ? null : (done ? 'Encore' : 'Appliquer', () => _apply(remedy, change)),
      Remedy(:final test?) => ('Tester', () => openPage<void>(context, CalibrationTestPage(test: test))),
      Remedy(:final place?) => (place == Place.compare ? 'Comparer' : 'Ouvrir', () => _go(place)),
      _ => null,
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: done ? colors.primary : colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (done)
                Icon(Icons.check_circle, size: 24, color: colors.primary, semanticLabel: 'Fait')
              else
                CircleAvatar(
                  radius: 12,
                  backgroundColor: colors.surfaceContainerHighest,
                  child: Text(
                    '$number',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: colors.onSurface),
                  ),
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(remedy.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(remedy.why, style: TextStyle(fontSize: 13.5, height: 1.35, color: colors.onSurfaceVariant)),
          if (action != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(figures, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 10),
                FilledButton.tonal(style: compactButton(context), onPressed: action.$2, child: Text(action.$1)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// A small print seen from the side, with what is wrong in colour.
class FaultDrawing extends StatelessWidget {
  const FaultDrawing(this.fault, {super.key, this.size = 48});

  final Fault fault;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: context.colors.surfaceContainerHigh, borderRadius: BorderRadius.circular(size * .22)),
      child: CustomPaint(painter: _FaultPainter(fault, context.colors.onSurfaceVariant, context.colors.primary)),
    ),
  );
}

class _FaultPainter extends CustomPainter {
  const _FaultPainter(this.fault, this.ink, this.flaw);

  final Fault fault;
  final Color ink, flaw;

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on 48 by 48.
    canvas.scale(size.width / 48);
    final line = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    final mark = Paint()
      ..color = flaw
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    final fill = Paint()..color = flaw;
    void layer(double y, [double from = 14, double to = 34, Paint? paint]) => canvas.drawLine(Offset(from, y), Offset(to, y), paint ?? line);
    void bed() => canvas.drawLine(const Offset(7, 39), const Offset(41, 39), line..strokeWidth = 1.6);
    void curve(List<double> p, [Paint? paint]) => canvas.drawPath(
      Path()
        ..moveTo(p[0], p[1])
        ..cubicTo(p[2], p[3], p[4], p[5], p[6], p[7]),
      paint ?? mark,
    );

    switch (fault) {
      case Fault.loose:
        for (final y in [14.0, 19.0, 24.0]) {
          layer(y);
        }
        curve([13, 28, 19, 33, 29, 33, 35, 28]);
        curve([11, 32, 18, 38, 30, 38, 37, 32]);
        bed();
      case Fault.strings:
        for (final y in [14.0, 19.0, 24.0, 29.0, 34.0]) {
          layer(y, 9, 15);
          layer(y, 33, 39);
        }
        mark.strokeWidth = 1.3;
        curve([16, 15, 21, 20, 27, 20, 32, 15]);
        curve([16, 23, 22, 27, 26, 21, 32, 25]);
        curve([16, 31, 20, 33, 28, 35, 32, 30]);
        bed();
      case Fault.gaps:
        for (final (i, y) in [12.0, 17.0, 22.0, 27.0, 32.0].indexed) {
          final gap = const [30.0, 20.0, 0.0, 24.0, 17.0][i];
          if (gap == 0) {
            layer(y, 14, 34, mark..strokeWidth = 1.2);
          } else {
            layer(y, 14, gap - 3);
            layer(y, gap + 3, 34);
          }
        }
        bed();
      case Fault.shift:
        for (final y in [24.0, 29.0, 34.0]) {
          layer(y, 11, 29);
        }
        for (final y in [9.0, 14.0, 19.0]) {
          layer(y, 19, 37, mark);
        }
        bed();
      case Fault.colours:
        for (final y in [11.0, 16.0, 21.0]) {
          layer(y, 14, 34, mark);
        }
        for (final y in [26.0, 31.0, 36.0]) {
          layer(y);
        }
        for (final (x, y) in [(18.0, 28.5), (27.0, 28.5), (23.0, 33.5)]) {
          canvas.drawCircle(Offset(x, y), 1.8, fill);
        }
      case Fault.supports:
        for (final y in [10.0, 15.0, 20.0]) {
          layer(y, 11, 37);
        }
        for (final x in [15.0, 21.0, 27.0, 33.0]) {
          canvas.drawLine(Offset(x, 25), Offset(x, 37), mark);
        }
        bed();
      case Fault.overhang:
        for (final (i, y) in [10.0, 15.0, 20.0].indexed) {
          layer(y, 10, 38 - i * 2);
        }
        for (final y in [25.0, 30.0, 35.0]) {
          layer(y, 10, 20);
        }
        curve([22, 24, 25, 30, 27, 23, 30, 27]);
        curve([28, 26, 31, 32, 33, 23, 36, 26]);
      case Fault.top:
        for (final y in [22.0, 27.0, 32.0]) {
          layer(y);
        }
        curve([14, 16, 17, 10, 19, 20, 24, 15]);
        curve([24, 15, 28, 10, 30, 20, 34, 15]);
        bed();
      case Fault.foot:
        for (final y in [12.0, 17.0, 22.0, 27.0]) {
          layer(y, 16, 32);
        }
        layer(34, 11, 37, mark..strokeWidth = 5);
        bed();
      case Fault.corners:
        canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(13, 13, 35, 35), const Radius.circular(1)), line);
        for (final at in const [Offset(13, 13), Offset(35, 13), Offset(13, 35), Offset(35, 35)]) {
          canvas.drawCircle(at, 3.4, fill);
        }
      case Fault.ripples:
        canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(11, 11, 37, 37), const Radius.circular(3)), line);
        for (final (i, x) in [17.0, 22.0, 27.0].indexed) {
          canvas.drawLine(Offset(x, 16), Offset(x, 32), mark..strokeWidth = 2.6 - i * .7);
        }
      case Fault.weak:
        for (final y in [10.0, 15.0]) {
          canvas.drawLine(Offset(15, y - 2), Offset(35, y + 3), line);
        }
        canvas.drawPath(
          Path()
            ..moveTo(13, 24)
            ..lineTo(18, 21)
            ..lineTo(22, 26)
            ..lineTo(27, 22)
            ..lineTo(31, 27)
            ..lineTo(35, 24),
          mark,
        );
        for (final y in [31.0, 36.0]) {
          layer(y);
        }
      case Fault.tight:
        canvas.drawPath(
          Path()
            ..moveTo(9, 22)
            ..lineTo(9, 38)
            ..lineTo(39, 38)
            ..lineTo(39, 22)
            ..moveTo(17, 22)
            ..lineTo(17, 31)
            ..lineTo(31, 31)
            ..lineTo(31, 22)
            ..moveTo(9, 22)
            ..lineTo(17, 22)
            ..moveTo(31, 22)
            ..lineTo(39, 22),
          line..strokeWidth = 2,
        );
        canvas.drawRect(const Rect.fromLTRB(15, 8, 33, 19), mark);
      case Fault.stopped:
        for (final y in [29.0, 34.0]) {
          layer(y);
        }
        for (final y in [14.0, 19.0, 24.0]) {
          for (var x = 15.0; x < 34; x += 6) {
            canvas.drawLine(Offset(x, y), Offset(x + 1.5, y), mark..strokeWidth = 2);
          }
        }
        bed();
    }
  }

  @override
  bool shouldRepaint(_FaultPainter old) => old.fault != fault || old.ink != ink || old.flaw != flaw;
}
