import 'package:material_ui/material_ui.dart';

import '../printer/control.dart';
import '../printer/link.dart';
import '../state/printers.dart';
import '../state/session.dart';
import '../state/spools.dart';
import 'logo.dart';
import 'widgets.dart';

String stateName(PrinterState state) => switch (state) {
  PrinterState.idle => 'Prête',
  PrinterState.printing => 'Imprime',
  PrinterState.paused => 'En pause',
  PrinterState.busy => 'Occupée',
  PrinterState.error => 'Erreur',
};

/// "68 % · encore 1 h 12", or null when there is nothing to tell.
String? describePrint(PrinterStatus s) {
  if (!s.active) return null;
  return [
    if (s.state == PrinterState.paused) 'En pause',
    if (s.progress != null) '${s.progress!.floor()}\u00A0%',
    if (s.remaining != null && s.remaining! > Duration.zero && s.state == PrinterState.printing) 'encore ${formatDuration(s.remaining!)}',
  ].join(' · ');
}

/// Why nothing can be started now, or null when it waits for work.
String? whyBusy(PrinterStatus status) {
  if (status.state == PrinterState.idle) return null;
  final details = [
    if (status.progress != null && status.state == PrinterState.printing) '${status.progress!.floor()} %',
    if (status.remaining != null && status.state == PrinterState.printing) 'encore ${formatDuration(status.remaining!)}',
  ].join(', ');
  return 'L’imprimante est ${switch (status.state) {
    PrinterState.printing => 'en train d’imprimer',
    PrinterState.paused => 'en pause',
    PrinterState.error => 'en erreur',
    _ => 'occupée',
  }}${details.isEmpty ? '' : ' ($details)'}.';
}

Color? trayColor(Tray? tray) => tray?.rgb == null ? null : Color(0xFF000000 | tray!.rgb!);

/// The body of a page about a printer.
class PrinterList extends StatelessWidget {
  const PrinterList({super.key, required this.children, this.onRefresh});

  final List<Widget> children;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final list = ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
      physics: onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
      children: children,
    );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: onRefresh == null ? list : RefreshIndicator(onRefresh: onRefresh!, child: list),
      ),
    );
  }
}

/// A group of controls, under its name.
class ControlCard extends StatelessWidget {
  const ControlCard({super.key, required this.title, this.trailing, required this.children, this.padding = const EdgeInsets.fromLTRB(14, 12, 14, 14)});

  final String title;
  final Widget? trailing;
  final EdgeInsets padding;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(color: context.colors.surfaceContainer, borderRadius: BorderRadius.circular(18)),
    // The ink of what is touched is drawn on it.
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(title, style: context.texts.titleSmall!.copyWith(fontWeight: FontWeight.w700)),
                ),
                ?trailing,
              ],
            ),
          ),
          Padding(
            padding: padding,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ],
      ),
    ),
  );
}

/// What the printer cannot say, or says is wrong, above everything else.
class SessionTroubles extends StatelessWidget {
  const SessionTroubles({super.key, required this.session});

  final PrinterSession session;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (session.error != null) Advice(text: session.error!, lines: null),
      for (final problem in session.status?.problems ?? const <String>[]) Advice(text: problem, lines: null),
      if (session.status == null && session.error == null) const Waiting(),
    ],
  );
}

/// The temperatures. A touch on one changes it, when the printer lets it.
class HeatTiles extends StatelessWidget {
  const HeatTiles({super.key, required this.session, required this.onTap});

  final PrinterSession session;

  /// With true for the nozzle, false for the plate.
  final void Function(bool nozzle) onTap;

  @override
  Widget build(BuildContext context) {
    final s = session.status!;
    final free = session.link.ability<HeatControl>() != null && s.state != PrinterState.busy && s.state != PrinterState.error;
    return Row(
      children: [
        Expanded(
          child: _Heat(
            icon: Icons.local_fire_department_outlined,
            name: 'Buse',
            now: s.nozzle,
            target: s.nozzleTarget,
            onTap: free && s.nozzleTarget != null ? () => onTap(true) : null,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _Heat(icon: Icons.grid_on, name: 'Plateau', now: s.bed, target: s.bedTarget, onTap: free && s.bedTarget != null ? () => onTap(false) : null),
        ),
        if (s.chamber != null) ...[
          const SizedBox(width: 10),
          Expanded(
            child: _Heat(icon: Icons.sensor_window_outlined, name: 'Caisson', now: s.chamber),
          ),
        ],
      ],
    );
  }
}

class _Heat extends StatelessWidget {
  const _Heat({required this.icon, required this.name, required this.now, this.target, this.onTap});

  final IconData icon;
  final String name;
  final double? now, target;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final heating = (target ?? 0) > 0, quiet = context.colors.onSurfaceVariant;
    return Semantics(
      button: onTap != null,
      child: Material(
        color: context.colors.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 11, 10, 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 18, color: heating ? context.colors.primary : quiet),
                    const SizedBox(width: 6),
                    Expanded(
                      child: FitText(
                        name,
                        alignment: Alignment.centerLeft,
                        style: TextStyle(fontSize: 13, color: quiet),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                FitText(
                  now == null ? '–' : '${formatNumber(now!, 0)} °C',
                  alignment: Alignment.centerLeft,
                  style: context.texts.titleLarge!.copyWith(fontWeight: FontWeight.w700),
                ),
                FitText(
                  target == null ? 'mesurée' : (heating ? 'visée ${formatNumber(target!, 0)} °C' : 'sans chauffe'),
                  alignment: Alignment.centerLeft,
                  style: TextStyle(fontSize: 12.5, color: heating ? context.colors.primary : quiet),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "environ 320 g": nobody weighs a spool to the gram.
String formatSpool(double grams) => 'environ ${formatNumber(grams, 0)}\u00A0g';

/// Asks how much is left on a spool, and keeps it.
Future<void> askSpool(BuildContext context, SavedPrinter printer, int place, Tray? tray, [PrinterStatus? status]) async {
  final book = context.readStudio.spools, now = book.left(printer, place, tray, status);
  final grams = await showDialog<double>(
    context: context,
    builder: (context) => _SpoolDialog(place: place, now: now, counted: tray?.counted ?? false),
  );
  if (grams == null || !context.mounted) return;
  final studio = context.readStudio;
  try {
    await book.note(printer, place, tray, grams < 0 ? null : grams, status);
  } on PrinterException catch (e) {
    studio.notify(e.message, error: true);
  }
}

/// Answers the grams, or less than 0 to stop counting.
class _SpoolDialog extends StatefulWidget {
  const _SpoolDialog({required this.place, required this.now, required this.counted});

  final int place;

  /// Whether Home Assistant counts it, and not this phone.
  final bool counted;
  final double? now;

  @override
  State<_SpoolDialog> createState() => _SpoolDialogState();
}

class _SpoolDialogState extends State<_SpoolDialog> {
  late final _text = TextEditingController(text: widget.now == null ? '' : formatNumber(widget.now!, 0));

  double? get _grams => switch (double.tryParse(_text.text.trim().replaceFirst(',', '.'))) {
    final double grams when grams.isFinite && grams >= 0 && grams <= 20000 => grams,
    _ => null,
  };

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.place == onlySpool ? 'Que reste-t-il sur la bobine ?' : 'Que reste-t-il en ${placeName(widget.place)} ?'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _text,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Filament', suffixText: 'g'),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (_grams case final double grams) closePage(context, grams);
          },
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final grams in const [1000, 750, 500, 250])
              ActionChip(label: Text(grams == 1000 ? '1 kg, neuve' : '$grams g'), onPressed: () => setState(() => _text.text = '$grams')),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          'Pour le savoir, pesez la bobine et retirez le poids d’une bobine vide. '
          '${widget.counted ? 'Home Assistant décompte ensuite chaque impression, d’où qu’elle soit lancée.' : 'Chaque impression lancée d’ici est ensuite décomptée.'}',
        ),
      ],
    ),
    actions: [
      if (widget.now != null && !widget.counted) TextButton(onPressed: () => closePage(context, -1.0), child: const Text('Ne plus compter')),
      TextButton(onPressed: () => closePage(context), child: const Text('Annuler')),
      TextButton(onPressed: _grams == null ? null : () => closePage(context, _grams), child: const Text('Enregistrer')),
    ],
  );
}

/// What a print takes from a spool, beside what is on it.
class SpoolNeedLine extends StatelessWidget {
  const SpoolNeedLine({super.key, required this.need, required this.layers, this.next, this.onNote});

  final SpoolNeed need;

  /// Of the print.
  final int layers;

  /// The place the printer goes on with by itself when this one is empty.
  final int? next;

  /// Null while nothing can be changed.
  final VoidCallback? onNote;

  String get _text {
    final needed = '${formatNumber(need.grams, 0)}\u00A0g', left = need.left, end = need.end;
    final place = need.place == onlySpool ? 'Sur la bobine' : 'En ${placeName(need.place)}';
    if (left == null) return 'Il faut $needed${need.place == onlySpool ? '' : ' en ${placeName(need.place)}'}.';
    if (end == null) return '$place : ${formatSpool(left)}, il en faut $needed.';
    final when = [if (layers > 1) 'vers la couche ${end.layer} sur $layers', if (end.after != null) 'après ${formatDuration(end.after!)}'].join(', ');
    return '$place : ${formatSpool(left)}, et il en faut $needed. La bobine sera vide${when.isEmpty ? ' avant la fin' : ' $when'}. '
        '${need.place == onlySpool
            ? 'Préparez-en une autre.'
            : next == null
            ? 'L’imprimante attendra que vous la changiez.'
            : 'L’imprimante continuera avec ${placeName(next!)}.'}';
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(_text, style: TextStyle(fontSize: 13.5, color: need.short && next == null ? context.colors.error : context.colors.onSurfaceVariant)),
      ),
      TextButton(onPressed: onNote, child: Text(need.left == null ? 'Noter le reste' : 'Corriger')),
    ],
  );
}

/// A place of the filament changer, and what it holds.
class SpoolPlace extends StatelessWidget {
  const SpoolPlace({super.key, required this.index, required this.tray, this.selected = false, this.onTap, this.note, this.left});

  final int index;

  /// Null when the printer does not tell.
  final Tray? tray;
  final bool selected;
  final VoidCallback? onTap;
  final String? note;

  /// The grams on the spool; null when nobody told.
  final double? left;

  String get _held {
    final held = tray;
    if (held == null) return '';
    if (held.isEmpty) return 'vide';
    return held.type.isEmpty ? held.name : held.type;
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: onTap != null,
    selected: selected,
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: [
            FilamentDot(size: 40, label: 'A${index + 1}', selected: selected, color: trayColor(tray) ?? context.colors.surfaceContainerHigh),
            const SizedBox(height: 4),
            Text(
              _held,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.texts.bodySmall?.copyWith(fontWeight: selected ? FontWeight.w700 : null),
            ),
            if (left != null)
              FitText(
                '≈ ${formatNumber(left!, 0)} g',
                style: TextStyle(fontSize: 12, color: left! <= 0 ? context.colors.error : context.colors.onSurfaceVariant),
              ),
            if (note != null)
              FitText(
                note!,
                style: TextStyle(fontSize: 11.5, color: context.colors.primary, fontWeight: FontWeight.w600),
              ),
          ],
        ),
      ),
    ),
  );
}
