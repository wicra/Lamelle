import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/waste.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> openWaste(BuildContext context) => openSheet<void>(context, const WasteSheet(), height: .8);

/// Says how much goes to the bin between the colours. Nothing for a few crumbs, or once the plate has changed.
class WasteAdvice extends StatelessWidget {
  const WasteAdvice({super.key, this.always = false, this.margin = const EdgeInsets.only(bottom: 10)});

  /// Even for a little, and even when it was closed.
  final bool always;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio, result = studio.result;
    if (result == null || studio.outdated || result.origin != null || result.filamentChanges == 0) return const SizedBox.shrink();
    final wasted = result.wasted;
    if (always ? wasted < 2 : wasted < 5 || wasted < result.grams * .1 || identical(studio.quietWaste, result)) return const SizedBox.shrink();
    return Advice(
      text: '${formatNumber(wasted, wasted < 10 ? 1 : 0)} g jetés entre les couleurs.',
      kind: AdviceKind.idea,
      margin: margin,
      action: 'Jeter moins',
      onAction: () => openWaste(context),
      onClose: always ? null : () => studio.hushWaste(result),
    );
  }
}

/// The ways to throw away less, each one really sliced.
class WasteSheet extends StatefulWidget {
  const WasteSheet({super.key});

  @override
  State<WasteSheet> createState() => _WasteSheetState();
}

class _WasteSheetState extends State<WasteSheet> {
  late final _trials = WasteTrials(context.readStudio);

  @override
  void initState() {
    super.initState();
    // Not while the screen is being built.
    unawaited(Future.microtask(_trials.start));
  }

  @override
  void dispose() {
    unawaited(_trials.stop().then((_) => _trials.dispose()));
    super.dispose();
  }

  Future<void> _choose(LessWaste way) async {
    unawaited(HapticFeedback.mediumImpact());
    final studio = context.readStudio;
    if (!await _trials.apply(way) || !mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst); // whatever it was opened from speaks of the old slicing
    await studio.slice();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _trials,
    builder: (context, _) {
      final now = _trials.now;
      final grey = TextStyle(fontSize: 13, height: 1.35, color: context.colors.onSurfaceVariant);
      final useful = _trials.ways.where(_trials.saves).toList();
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        children: [
          Text('Jeter moins de filament', style: context.texts.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          if (now != null)
            Text(
              'À chaque changement de couleur, l’imprimante vide sa buse. Sur ce plateau : ${now.changes} changement${now.changes > 1 ? 's' : ''}, '
              '${formatNumber(now.wasted)} g jetés sur ${formatNumber(now.grams)} g.',
              style: grey.copyWith(fontSize: 14),
            ),
          const SizedBox(height: 14),
          if (_trials.problem case final String problem) Advice(text: problem),
          if (_trials.running)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('De vraies découpes, pour savoir ce que chaque façon économise', style: grey),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(value: _trials.progress, minHeight: 6, borderRadius: BorderRadius.circular(3)),
                  ],
                ),
              ),
            ),
          for (final way in useful)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _WayCard(way: way, now: now!, then: _trials.found[way]!, words: _trials.thick?.words ?? '', onChoose: () => _choose(way)),
            ),
          if (!_trials.running && _trials.problem == null)
            Advice(
              kind: AdviceKind.note,
              lines: null,
              text:
                  '${useful.isEmpty ? 'Rien de plus à gagner ici par les réglages. ' : ''}Plusieurs exemplaires imprimés ensemble partagent les mêmes changements : en imprimer quatre ne jette pas plus qu’un seul.',
            ),
        ],
      );
    },
  );
}

class _WayCard extends StatelessWidget {
  const _WayCard({required this.way, required this.now, required this.then, required this.words, required this.onChoose});

  final LessWaste way;
  final Waste now, then;

  /// Of the profile with thicker layers.
  final String words;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (icon, name, about) = switch (way) {
      LessWaste.infill => (
        Icons.grid_4x4,
        'Purger dans le remplissage',
        'La buse finit de se vider à l’intérieur des pièces. Invisible, sauf à travers un filament clair ou des parois très fines.',
      ),
      LessWaste.smaller => (
        Icons.opacity,
        'Purger un peu moins',
        '${(WasteTrials.kept * 100).round()} % de la purge actuelle, en partie dans le remplissage. L’ancienne couleur peut se voir : essayez d’abord sur une petite pièce.',
      ),
      LessWaste.thicker => (
        Icons.density_medium,
        words,
        'Moins de couches, donc ${then.changes} changements au lieu de ${now.changes}. Elles se voient un peu plus.',
      ),
      LessWaste.oneByOne => (
        Icons.view_week_outlined,
        'Un objet après l’autre',
        'Chacun est fini avant de commencer le suivant : ${then.changes} changement${then.changes > 1 ? 's' : ''} au lieu de ${now.changes}. Les objets s’écartent si besoin.',
      ),
    };
    final saved = now.wasted - then.wasted, time = then.time - now.time;
    Widget tag(String text, {required bool better}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(color: better ? colors.tertiaryContainer : colors.surfaceContainerHigh, borderRadius: BorderRadius.circular(9)),
      child: Text(
        text,
        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: better ? colors.onTertiaryContainer : colors.onSurfaceVariant),
      ),
    );
    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(about, style: TextStyle(fontSize: 13, height: 1.35, color: colors.onSurfaceVariant)),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      tag('${formatNumber(saved, saved < 10 ? 1 : 0)} g de moins à la poubelle', better: true),
                      if (time.inSeconds.abs() >= 60)
                        tag(
                          '${formatDuration(Duration(minutes: (time.inSeconds.abs() / 60).round()))} de ${time.isNegative ? 'moins' : 'plus'}',
                          better: time.isNegative,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.tonal(style: compactButton(context), onPressed: onChoose, child: const Text('Appliquer')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
