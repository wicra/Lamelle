import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/cut.dart';
import '../state/studio.dart';
import 'widgets.dart';

/// Cutting an object: where, and how the pieces go together again.
class CutPanel extends StatefulWidget {
  const CutPanel({super.key});

  @override
  State<CutPanel> createState() => _CutPanelState();
}

class _CutPanelState extends State<CutPanel> {
  bool _tilting = false;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final cut = studio.cut;
    return ListenableBuilder(
      listenable: cut,
      builder: (context, _) {
        if (!cut.open) return const SizedBox.shrink();
        final tilted = cut.tiltX != 0 || cut.tiltY != 0;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      studio.selectedObjects.firstOrNull?.name ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Incliner la coupe',
                    isSelected: _tilting || tilted,
                    icon: const Icon(Icons.architecture),
                    selectedIcon: Icon(Icons.architecture, color: context.colors.primary),
                    onPressed: () {
                      setState(() => _tilting = !(_tilting || tilted));
                      if (!_tilting) cut.movePlane(tiltX: 0, tiltY: 0);
                    },
                  ),
                  const SizedBox(width: 4),
                  // Here rather than at the bottom: always in sight, even when the choices have to scroll.
                  FilledButton(
                    onPressed: cut.ready && !studio.busy
                        ? () {
                            unawaited(HapticFeedback.mediumImpact());
                            unawaited(cut.cut());
                          }
                        : null,
                    child: const Text('Couper'),
                  ),
                  IconButton(tooltip: 'Fermer', icon: const Icon(Icons.close), onPressed: () => studio.setTool(Tool.none)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 2, label: FitText('Hauteur')),
                      ButtonSegment(value: 0, label: FitText('Largeur')),
                      ButtonSegment(value: 1, label: FitText('Profondeur')),
                    ],
                    selected: {cut.axis},
                    onSelectionChanged: (value) => cut.setAxis(value.first),
                  ),
                  _Slide(
                    name: 'Position de la coupe',
                    unit: 'mm',
                    value: cut.at - cut.min,
                    max: cut.max - cut.min,
                    onChanged: (v) => cut.movePlane(at: cut.min + v),
                  ),
                  if (_tilting || tilted) ...[
                    _Slide(
                      name: 'Pente 1',
                      unit: '°',
                      value: cut.tiltX,
                      min: -80,
                      max: 80,
                      onChanged: (v) => cut.movePlane(tiltX: v),
                    ),
                    _Slide(
                      name: 'Pente 2',
                      unit: '°',
                      value: cut.tiltY,
                      min: -80,
                      max: 80,
                      onChanged: (v) => cut.movePlane(tiltY: v),
                    ),
                  ],
                ],
              ),
            ),
            FadedRow(
              child: Row(
                spacing: 8,
                children: [
                  const SizedBox(width: 2),
                  Text('Fixation', style: TextStyle(color: context.colors.onSurfaceVariant)),
                  for (final joint in Joint.values)
                    ChoiceChip(label: Text(joint.label), showCheckmark: false, selected: cut.joint == joint, onSelected: (_) => cut.setJoint(joint)),
                ],
              ),
            ),
            if (cut.joint.pins) _Pins(cut: cut),
            if (cut.joint == Joint.dovetail) _Dovetail(cut: cut),
            FadedRow(
              child: Row(
                spacing: 8,
                children: [
                  const SizedBox(width: 2),
                  if (cut.joint == Joint.none) ...[
                    FilterChip(
                      label: Text('Garder ${cut.sides.$1}'),
                      selected: cut.lower,
                      onSelected: (v) => cut.setPieces(lower: v, upper: v ? null : true),
                    ),
                    FilterChip(
                      label: Text('Garder ${cut.sides.$2}'),
                      selected: cut.upper,
                      onSelected: (v) => cut.setPieces(upper: v, lower: v ? null : true),
                    ),
                    FilterChip(
                      label: const Text('En un seul objet'),
                      selected: cut.together,
                      onSelected: (v) => cut.setPieces(together: v),
                    ),
                  ],
                  if (!cut.together)
                    FilterChip(
                      label: const Text('Poser sur la coupe'),
                      selected: cut.flat,
                      onSelected: (v) => cut.setPieces(flat: v),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
          ],
        );
      },
    );
  }
}

class _Pins extends StatelessWidget {
  const _Pins({required this.cut});

  final CutModel cut;

  @override
  Widget build(BuildContext context) {
    final words = switch (cut.joint) {
      Joint.dowel => 'Imprimées à part, elles entrent dans les deux moitiés.',
      Joint.snap => 'Ils se clipsent dans l’autre moitié.',
      _ => 'Imprimés avec une moitié, ils entrent dans l’autre.',
    };
    final (text, bad) = cut.problem != null
        ? (cut.problem!, true)
        : cut.points.isEmpty
        ? ('Pas assez de matière ici pour cette taille. Réduisez-la, ou déplacez la coupe.', true)
        : cut.crowded
        ? ('Une fixation sort de la pièce : réduisez la taille, ou touchez-la pour l’enlever.', true)
        : ('$words Touchez la coupe pour en ajouter ou en enlever.', false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const SizedBox(width: 10),
            _Stepper(
              value: cut.count,
              max: 20,
              name: 'fixation',
              onChanged: (v) => cut.setPins(count: v),
            ),
            if (cut.joint != Joint.snap)
              Expanded(
                child: FadedRow(
                  child: Row(
                    spacing: 6,
                    children: [
                      for (final shape in PinShape.values)
                        ChoiceChip(
                          label: Text(shape.label),
                          showCheckmark: false,
                          selected: cut.shape == shape,
                          onSelected: (_) => cut.setPins(shape: shape),
                        ),
                      FilterChip(
                        label: const Text('Conique'),
                        selected: cut.tapered,
                        onSelected: (v) => cut.setPins(tapered: v),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            spacing: 8,
            children: [
              Expanded(
                child: NumberField(
                  label: 'Diamètre',
                  unit: 'mm',
                  value: fieldNumber(cut.size),
                  onChanged: (v) => cut.setPins(size: double.parse(v)),
                ),
              ),
              Expanded(
                child: NumberField(
                  label: 'Longueur',
                  unit: 'mm',
                  value: fieldNumber(cut.depth),
                  onChanged: (v) => cut.setPins(depth: double.parse(v)),
                ),
              ),
              Expanded(
                child: NumberField(label: 'Jeu', unit: narrowUnit(context, 'mm'), value: fieldNumber(cut.gap), onChanged: (v) => cut.setGap(double.parse(v))),
              ),
            ],
          ),
        ),
        _Words(text, bad: bad),
      ],
    );
  }
}

class _Dovetail extends StatelessWidget {
  const _Dovetail({required this.cut});

  final CutModel cut;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          const SizedBox(width: 10),
          _Stepper(
            value: cut.grooves,
            max: 20,
            name: 'queue d’aronde',
            onChanged: (v) => cut.setGroove(grooves: v),
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: const Text('Dans l’autre sens'),
            selected: cut.turned,
            onSelected: (v) => cut.setGroove(turned: v),
          ),
        ],
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Row(
          spacing: 8,
          children: [
            Expanded(
              child: NumberField(
                label: 'Largeur',
                unit: 'mm',
                value: fieldNumber(cut.width),
                onChanged: (v) => cut.setGroove(width: double.parse(v)),
              ),
            ),
            Expanded(
              child: NumberField(
                label: 'Hauteur',
                unit: 'mm',
                value: fieldNumber(cut.height),
                onChanged: (v) => cut.setGroove(height: double.parse(v)),
              ),
            ),
            Expanded(
              child: NumberField(label: 'Jeu', unit: narrowUnit(context, 'mm'), value: fieldNumber(cut.gap), onChanged: (v) => cut.setGap(double.parse(v))),
            ),
          ],
        ),
      ),
      _Words(cut.problem ?? 'Les deux moitiés glissent l’une dans l’autre, et ne se séparent plus en tirant.', bad: cut.problem != null),
    ],
  );
}

class _Words extends StatelessWidget {
  const _Words(this.text, {required this.bad});

  final String text;
  final bool bad;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
    child: Text(text, style: TextStyle(fontSize: 13, height: 1.3, color: bad ? context.colors.error : context.colors.onSurfaceVariant)),
  );
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.value, required this.max, required this.name, required this.onChanged});

  final int value, max;
  final String name;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(tooltip: 'Une $name de moins', onPressed: value > 1 ? () => onChanged(value - 1) : null, icon: const Icon(Icons.remove)),
      ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 22),
        child: Text('$value', textAlign: TextAlign.center, style: context.texts.titleMedium),
      ),
      IconButton(tooltip: 'Une $name de plus', onPressed: value < max ? () => onChanged(value + 1) : null, icon: const Icon(Icons.add)),
    ],
  );
}

/// A slider with its exact value beside.
class _Slide extends StatelessWidget {
  const _Slide({required this.name, required this.unit, required this.value, this.min = 0, required this.max, required this.onChanged});

  final String name, unit;
  final double value, min, max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Semantics(
          label: name,
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            semanticFormatterCallback: (v) => '${formatNumber(v)} $unit',
            // A tenth is as precise as a finger.
            onChanged: (v) => onChanged((v * 10).roundToDouble() / 10),
          ),
        ),
      ),
      NumberField(width: 92, unit: unit, value: fieldNumber(value), onChanged: (v) => onChanged(double.parse(v).clamp(min, max))),
    ],
  );
}
