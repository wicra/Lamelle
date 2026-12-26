import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/advisor.dart';
import '../state/studio.dart';
import 'theme.dart';
import 'widgets.dart';

/// Opens the comparison of the best configurations for the selection, or for the whole plate.
Future<void> openAdvisor(BuildContext context) {
  final studio = context.readStudio;
  ScaffoldMessenger.of(context).clearSnackBars();
  if (studio.hint != null) studio.dropHint();
  unawaited(studio.setTool(Tool.none));
  return openSheet<void>(context, const AdvisorSheet(), height: .88);
}

/// What was said about the objects just added. Nothing when there is nothing to say.
class HintCard extends StatelessWidget {
  const HintCard({super.key, this.margin = const EdgeInsets.only(bottom: 10)});

  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final hint = context.studio.hint;
    if (hint == null) return const SizedBox.shrink();
    return Advice(
      text: hint.text,
      kind: AdviceKind.idea,
      margin: margin,
      action: 'Comparer',
      onAction: () => openAdvisor(context),
      onClose: context.readStudio.dropHint,
    );
  }
}

class AdvisorSheet extends StatefulWidget {
  const AdvisorSheet({super.key});

  @override
  State<AdvisorSheet> createState() => _AdvisorSheetState();
}

class _AdvisorSheetState extends State<AdvisorSheet> {
  late final Advisor _advisor = context.readStudio.advisor;

  @override
  void initState() {
    super.initState();
    // Not while the screen is being built.
    unawaited(Future.microtask(_advisor.start));
  }

  @override
  void dispose() {
    unawaited(_advisor.stop());
    super.dispose();
  }

  Future<void> _choose(Trial trial) async {
    unawaited(HapticFeedback.mediumImpact());
    final studio = context.readStudio, now = _advisor.now;
    final gains = now == null || identical(trial, now) ? const <Change>[] : changes(trial, now).where((c) => c.better).toList();
    if (!await _advisor.apply(trial) || !mounted) return;
    closePage(context);
    studio.notify(
      identical(trial, now) ? 'Les supports sont activés.' : 'Configuration appliquée${gains.isEmpty ? '' : ' : ${gains.map((c) => c.text).join(', ')}'}.',
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _advisor,
    builder: (context, _) {
      final studio = context.studio;
      final scope = _advisor.scope;
      final about = scope == null
          ? studio.scene.objects.length == 1
                ? studio.scene.objects.single.name
                : 'Tout le plateau'
          : scope.length == 1
          ? studio.scene.objects.where((o) => o.id == scope.single).firstOrNull?.name ?? ''
          : '${scope.length} objets';
      final now = _advisor.now;
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        children: [
          Text('Meilleure configuration', style: context.texts.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(
            about,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: context.colors.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          _Status(advisor: _advisor),
          const SizedBox(height: 14),
          if (_advisor.problem case final String problem) Advice(text: problem, lines: null),
          if (now != null) ...[_NowCard(trial: now, supportsMissing: _advisor.supportsMissing), const SizedBox(height: 14)],
          for (final MapEntry(key: goal, value: trial) in _advisor.proposals.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: trial == null
                  ? _WaitingCard(goal: goal)
                  : goal == Goal.best && _advisor.alreadyBest
                  ? _AlreadyBest(onSupports: _advisor.supportsMissing ? () => _choose(trial) : null)
                  : _TrialCard(goal: goal, trial: trial, now: now, onChoose: () => _choose(trial)),
            ),
          if (_advisor.others.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Autres postures essayées',
              style: TextStyle(color: context.colors.onSurfaceVariant, fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final trial in _advisor.others)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: _OtherCard(trial: trial, onChoose: () => _choose(trial)),
                    ),
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}

/// How far it is, with a way to stop there.
class _Status extends StatelessWidget {
  const _Status({required this.advisor});

  final Advisor advisor;

  @override
  Widget build(BuildContext context) {
    final grey = TextStyle(fontSize: 13, height: 1.35, color: context.colors.onSurfaceVariant);
    if (!advisor.running) {
      final count = advisor.sliced;
      if (advisor.stopped) {
        return Row(
          children: [
            Expanded(
              child: Text(count == 0 ? 'Comparaison arrêtée.' : 'Comparaison arrêtée après ${count == 1 ? 'une découpe' : '$count découpes'}.', style: grey),
            ),
            TextButton(onPressed: advisor.start, child: const Text('Recommencer')),
          ],
        );
      }
      if (count == 0) return const SizedBox.shrink();
      final took = advisor.took.inSeconds < 2 ? '' : ' en ${formatDuration(advisor.took)}';
      return Text(
        '${count == 1 ? 'Une vraie découpe' : '$count vraies découpes comparées'}$took. Chaque proposition s’applique d’un geste, et s’annule de même.',
        style: grey,
      );
    }
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(advisor.step.isEmpty ? 'Étude de la forme' : 'Découpe : ${advisor.step}', maxLines: 1, overflow: TextOverflow.ellipsis, style: grey),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: advisor.progress, minHeight: 6, borderRadius: BorderRadius.circular(3)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(onPressed: advisor.stop, child: const Text('Arrêter')),
        ],
      ),
    );
  }
}

/// How a trial compares to the plate as it is.
typedef Change = ({String text, bool better});

List<Change> changes(Trial trial, Trial now) {
  final list = <Change>[];
  if (now.supports > .3 || trial.supports > .3) {
    if (trial.supports < .05) {
      list.add((text: 'sans supports', better: true));
    } else if (now.supports < .05) {
      list.add((text: '${formatNumber(trial.supports)} g de supports', better: false));
    } else if ((trial.supports - now.supports).abs() > now.supports * .1) {
      final less = trial.supports < now.supports;
      list.add((text: '${formatNumber((trial.supports - now.supports).abs())} g de supports en ${less ? 'moins' : 'plus'}', better: less));
    }
  }
  final time = trial.time - now.time;
  if (time.inSeconds.abs() > now.time.inSeconds * .03 && time.inSeconds.abs() >= 45) {
    list.add((
      text: '${formatDuration(Duration(minutes: (time.inSeconds.abs() / 60).round()))} de ${time.isNegative ? 'moins' : 'plus'}',
      better: time.isNegative,
    ));
  }
  final grams = trial.grams - now.grams;
  if (grams.abs() > now.grams * .05 && grams.abs() >= .5) {
    list.add((text: '${formatNumber(grams.abs(), grams.abs() < 10 ? 1 : 0)} g de ${grams < 0 ? 'moins' : 'plus'}', better: grams < 0));
  }
  return list;
}

/// Time and material, then the supports in it.
class _Figures extends StatelessWidget {
  const _Figures(this.trial);

  final Trial trial;

  @override
  Widget build(BuildContext context) {
    Widget figure(IconData icon, String text, String name) => Semantics(
      label: name,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: context.colors.onSurfaceVariant),
          const SizedBox(width: 4),
          Flexible(
            child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
          ),
        ],
      ),
    );
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      children: [
        figure(Icons.schedule, formatDuration(trial.time), 'Durée'),
        figure(Icons.scale_outlined, '${formatNumber(trial.grams)} g', 'Matière'),
        if (trial.supports >= .05) figure(Icons.foundation, '${formatNumber(trial.supports)} g de supports', 'Supports'),
      ],
    );
  }
}

/// The object as it would be printed, its supports in green.
class _Picture extends StatelessWidget {
  const _Picture(this.path);

  final String path;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: ColoredBox(
      color: context.colors.surfaceContainerHigh,
      child: SizedBox(
        width: 104,
        height: 88,
        child: path.isEmpty ? null : Image.file(File(path), fit: BoxFit.contain, cacheWidth: 360, excludeFromSemantics: true, gaplessPlayback: true),
      ),
    ),
  );
}

class _NowCard extends StatelessWidget {
  const _NowCard({required this.trial, required this.supportsMissing});

  final Trial trial;
  final bool supportsMissing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      _Picture(trial.picture),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Configuration actuelle', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            _Figures(trial),
            if (supportsMissing) ...[
              const SizedBox(height: 6),
              Text(
                'Avec les supports dont elle a besoin, désactivés dans vos réglages.',
                style: TextStyle(fontSize: 12.5, height: 1.3, color: context.colors.error),
              ),
            ],
          ],
        ),
      ),
    ],
  );
}

class _AlreadyBest extends StatelessWidget {
  const _AlreadyBest({this.onSupports});

  /// Set when the only thing missing is the supports.
  final VoidCallback? onSupports;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: context.colors.tertiaryContainer, borderRadius: BorderRadius.circular(16)),
    child: Row(
      children: [
        Icon(Icons.verified_outlined, color: context.colors.onTertiaryContainer),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            onSupports == null
                ? 'Votre configuration est déjà la meilleure : aucune autre posture ne fait gagner assez.'
                : 'La posture est déjà la meilleure. Il ne manque que les supports.',
            style: TextStyle(color: context.colors.onTertiaryContainer, fontWeight: FontWeight.w600, height: 1.35),
          ),
        ),
        if (onSupports != null) TextButton(onPressed: onSupports, child: const Text('Activer')),
      ],
    ),
  );
}

/// A posture that is not recommended, but may show a better face.
class _OtherCard extends StatelessWidget {
  const _OtherCard({required this.trial, required this.onChoose});

  final Trial trial;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: Material(
      color: context.colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: context.colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onChoose,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Picture(trial.picture),
              const SizedBox(height: 7),
              Text(formatDuration(trial.time), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
              Text(
                trial.supports < .05 ? 'sans supports' : '${formatNumber(trial.supports)} g de supports',
                style: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _WaitingCard extends StatelessWidget {
  const _WaitingCard({required this.goal});

  final Goal goal;

  @override
  Widget build(BuildContext context) => Container(
    height: 56,
    padding: const EdgeInsets.symmetric(horizontal: 14),
    alignment: Alignment.centerLeft,
    decoration: BoxDecoration(
      border: Border.all(color: context.colors.outlineVariant),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            goal.label,
            style: TextStyle(color: context.colors.onSurfaceVariant, fontWeight: FontWeight.w600),
          ),
        ),
        SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: context.colors.outline)),
      ],
    ),
  );
}

class _TrialCard extends StatelessWidget {
  const _TrialCard({required this.goal, required this.trial, required this.now, required this.onChoose});

  final Goal goal;
  final Trial trial;
  final Trial? now;
  final VoidCallback onChoose;

  static const _icons = {
    Goal.best: Icons.auto_awesome,
    Goal.fewerSupports: Icons.foundation,
    Goal.fast: Icons.bolt,
    Goal.strong: Icons.shield_outlined,
    Goal.fine: Icons.blur_on,
  };

  @override
  Widget build(BuildContext context) {
    final best = goal == Goal.best;
    final colors = context.colors;
    final how = [trial.plan.words, trial.words].where((w) => w.isNotEmpty).join(' · ');
    final list = now == null ? const <Change>[] : changes(trial, now!);
    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: best ? colors.primary : colors.outlineVariant, width: best ? 1.6 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Picture(trial.picture),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(_icons[goal], size: 18, color: best ? colors.primary : colors.onSurfaceVariant),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(goal.label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
                          ),
                        ],
                      ),
                      if (how.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(how, style: TextStyle(fontSize: 13, height: 1.3, color: colors.onSurfaceVariant)),
                      ],
                      const SizedBox(height: 7),
                      _Figures(trial),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final change in list)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: change.better ? colors.tertiaryContainer : colors.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            change.text,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: change.better ? colors.onTertiaryContainer : colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                best
                    ? FilledButton(style: compactButton(context), onPressed: onChoose, child: const Text('Appliquer'))
                    : FilledButton.tonal(style: compactButton(context), onPressed: onChoose, child: const Text('Appliquer')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
