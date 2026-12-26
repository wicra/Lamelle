import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/preview_model.dart';
import '../state/studio.dart';
import 'export.dart';
import 'gcode_bar.dart';
import 'layer_sheet.dart';
import 'glass.dart';
import 'waste_sheet.dart';
import 'widgets.dart';

/// Two handles along the side: the layers that are shown.
class LayerSlider extends StatelessWidget {
  const LayerSlider({super.key, required this.model});

  final PreviewModel model;

  @override
  Widget build(BuildContext context) {
    final layers = model.info!.layers;
    final last = layers.length - 1;
    final codes = context.studio.scene.layerCodes;
    final below = !model.single && model.low > 0;
    final buttons = [
      _RoundButton(
        icon: Icons.keyboard_arrow_up,
        tooltip: 'Couche au-dessus',
        onTap: model.high < last ? () => model.setLayers(model.low, model.high + 1) : null,
      ),
      _RoundButton(
        icon: Icons.keyboard_arrow_down,
        tooltip: 'Couche en dessous',
        onTap: model.high > 0 ? () => model.setLayers(math.min(model.low, model.high - 1), model.high - 1) : null,
      ),
      _RoundButton(
        icon: model.single ? Icons.horizontal_rule : Icons.layers,
        tooltip: model.single ? 'Montrer les couches du dessous' : 'Montrer une seule couche',
        onTap: () => model.setSingle(!model.single),
      ),
      if (model.studio.result?.origin == null)
        _RoundButton(
          icon: Icons.more_time,
          tooltip: 'Pause ou changement à cette couche',
          onTap: () => openSheet<void>(context, LayerSheet(model: model), height: .6),
        ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        // The handles come first: on a low screen the buttons go two by two, then away.
        final room = box.maxHeight - (below ? 88 : 48) - _leastSlider;
        if (room < 0) return const SizedBox.shrink();
        final across = room >= buttons.length * _button + _leastSlider
            ? 1
            : room >= (buttons.length / 2).ceil() * _button
            ? 2
            : 0;
        return SizedBox(
          width: across == 2 ? _button * 2 : 76,
          child: Column(
            children: [
              _Tag('${formatNumber(layers[model.high], 2)} mm\n${model.high + 1}/${layers.length}'),
              Expanded(
                child: SizedBox(
                  width: 76,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final height = box.maxHeight - 32;
                      double y(int layer) => 16 + height * (1 - (last == 0 ? 1 : layer / last));
                      int layer(double y) => last == 0 ? 0 : ((1 - (y - 16) / height) * last).round().clamp(0, last);
                      return _Handles(
                        top: y(model.high),
                        bottom: model.single ? null : y(model.low),
                        marks: [for (final c in codes) y(model.layerAt(c.z))],
                        label: 'Couche ${model.high + 1} sur ${layers.length}',
                        onStep: (by) => model.setLayers(math.min(model.low, model.high + by), model.high + by),
                        onTop: (at) {
                          final to = layer(at);
                          if (to == model.high) return;
                          HapticFeedback.selectionClick();
                          model.setLayers(math.min(model.low, to), to);
                        },
                        onBottom: (at) => model.setLayers(math.min(layer(at), model.high), model.high),
                      );
                    },
                  ),
                ),
              ),
              if (below) _Tag('${formatNumber(layers[model.low], 2)} mm\n${model.low + 1}'),
              if (across > 0) ...[
                const SizedBox(height: 6),
                for (var i = 0; i < buttons.length; i += across) Row(mainAxisAlignment: MainAxisAlignment.center, children: [...buttons.skip(i).take(across)]),
              ],
            ],
          ),
        );
      },
    );
  }

  static const _button = 48.0, _leastSlider = 76.0;
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onTap,
    icon: Icon(icon, size: 22),
    style: IconButton.styleFrom(
      backgroundColor: context.colors.surface.withValues(alpha: .85),
      side: BlackGlass.of(context) ? BorderSide(color: context.colors.outlineVariant) : null,
      minimumSize: const Size(48, 48),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
  );
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Panel(
    radius: 9,
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 11.5, height: 1.25, fontFeatures: [FontFeature.tabularFigures()]),
    ),
  );
}

class _Handles extends StatefulWidget {
  const _Handles({
    required this.top,
    required this.bottom,
    required this.marks,
    required this.label,
    required this.onStep,
    required this.onTop,
    required this.onBottom,
  });

  final double top;
  final double? bottom;

  /// Where something was asked for.
  final List<double> marks;

  /// For those who cannot see the slider, and its steps.
  final String label;
  final ValueChanged<int> onStep;
  final ValueChanged<double> onTop, onBottom;

  @override
  State<_Handles> createState() => _HandlesState();
}

class _HandlesState extends State<_Handles> {
  bool _onBottom = false;

  @override
  Widget build(BuildContext context) {
    final bottom = widget.bottom;
    Widget handle(double at) => Positioned(
      top: at - 14,
      left: 24,
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: context.colors.primary,
          shape: BoxShape.circle,
          boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black38)],
        ),
        child: Icon(Icons.unfold_more, size: 18, color: context.colors.onPrimary),
      ),
    );
    return Semantics(
      slider: true,
      label: 'Couches affichées',
      value: widget.label,
      increasedValue: 'Couche suivante',
      decreasedValue: 'Couche précédente',
      onIncrease: () => widget.onStep(1),
      onDecrease: () => widget.onStep(-1),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragDown: (d) {
          final y = d.localPosition.dy;
          // When both handles are together, the side of the finger decides.
          _onBottom = bottom != null && ((y - bottom).abs() < (y - widget.top).abs() || (bottom - widget.top).abs() < 1 && y > bottom);
        },
        onVerticalDragUpdate: (d) => (_onBottom ? widget.onBottom : widget.onTop)(d.localPosition.dy),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              top: 16,
              bottom: 16,
              left: 35,
              child: Container(
                width: 6,
                decoration: BoxDecoration(color: context.colors.surfaceContainerHighest.withValues(alpha: .8), borderRadius: BorderRadius.circular(3)),
              ),
            ),
            if (bottom != null)
              Positioned(
                top: widget.top,
                left: 35,
                height: math.max(0, bottom - widget.top),
                child: Container(width: 6, color: context.colors.primary),
              ),
            const SizedBox.expand(),
            for (final at in widget.marks)
              Positioned(
                top: at - 5,
                left: 33,
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: context.colors.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: context.colors.onSurface, width: 2.5),
                  ),
                ),
              ),
            if (bottom != null) handle(bottom),
            handle(widget.top),
          ],
        ),
      ),
    );
  }
}

/// Result of the slicing, moves of the layer, and what comes next.
class PreviewBar extends StatelessWidget {
  const PreviewBar({super.key, required this.model, required this.onPrint});

  final PreviewModel model;
  final VoidCallback onPrint;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final result = studio.result;
    if (result == null) return const SizedBox.shrink(); // gone with the plate: what replaces this bar comes at once
    final move = model.move;
    final serious = result.warnings.where((w) => w.level >= 1).length;
    final unsupported = !studio.outdated && result.warnings.any((w) => w.remedy == 'supports');
    Widget figure(String value, String name) => Expanded(
      child: Column(
        children: [
          FitText(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
          FitText(name, style: TextStyle(fontSize: 11.5, color: context.colors.onSurfaceVariant)),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (unsupported) SupportAdvice(studio: studio) else if (studio.guide == null) const WasteAdvice(), // the guide says it
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => openSheet<void>(context, const ResultSheet()),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  figure(formatDuration(result.time), 'durée'),
                  figure(formatEnd(result.time), 'fin si lancée'),
                  figure('${formatNumber(result.grams)} g', 'matière'),
                  figure('${formatNumber(result.cost, 2)} €', 'coût'),
                  Badge(
                    isLabelVisible: serious > 0,
                    label: Text('$serious'),
                    child: Icon(Icons.info_outline, color: context.colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
          if (model.showLines && model.move != null && model.lines.isNotEmpty) _GcodeLines(model: model),
          Row(
            children: [
              IconButton(
                tooltip: model.playing ? 'Pause' : 'Rejouer la couche',
                onPressed: model.togglePlay,
                icon: Icon(model.playing ? Icons.pause : Icons.play_arrow),
              ),
              Expanded(
                child: Slider(
                  min: move?.first.toDouble() ?? 0,
                  max: math.max(move?.last.toDouble() ?? 1, (move?.first ?? 0) + 1.0),
                  value: (model.moveAt ?? move?.last ?? 1).toDouble().clamp(
                    move?.first.toDouble() ?? 0,
                    math.max(move?.last.toDouble() ?? 1, (move?.first ?? 0) + 1.0),
                  ),
                  onChanged: move == null ? null : (v) => model.setMove(v.round()),
                ),
              ),
              if (model.playing) TextButton(onPressed: () => model.setSpeed(model.speed == 8 ? 1 : model.speed * 2), child: Text('× ${model.speed}')),
              IconButton(
                tooltip: 'Lignes du G-code',
                isSelected: model.showLines,
                onPressed: model.toggleLines,
                icon: const Icon(Icons.code),
                selectedIcon: Icon(Icons.code, color: context.colors.primary),
              ),
              IconButton(
                tooltip: 'Couleurs',
                onPressed: () => openSheet<void>(context, LegendSheet(model: model), height: .5),
                icon: const Icon(Icons.palette_outlined),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              IconButton.filledTonal(
                tooltip: 'Partager le G-code',
                onPressed: () => exportFile(studio, 'gcode.save', 'gcode', result.name),
                icon: const Icon(Icons.ios_share),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: 'Enregistrer le G-code',
                onPressed: () => saveFile(studio, 'gcode.save', 'gcode', result.name),
                icon: const Icon(Icons.save_alt),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: studio.outdated
                    ? FilledButton.icon(onPressed: () => startSlicing(context), icon: const Icon(Icons.layers), label: const Text('Redécouper'))
                    : FilledButton.icon(onPressed: onPrint, icon: const Icon(Icons.print_outlined), label: const Text('Imprimer')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Parts of the model hang over nothing: offers the supports, then slices again.
class SupportAdvice extends StatelessWidget {
  const SupportAdvice({super.key, required this.studio});

  final Studio studio;

  @override
  Widget build(BuildContext context) => Advice(
    text: 'Des parties seraient imprimées dans le vide.',
    action: 'Ajouter des supports',
    onAction: () async {
      await studio.setPrint({'enable_support': true});
      await studio.slice();
    },
  );
}

class _GcodeLines extends StatelessWidget {
  const _GcodeLines({required this.model});

  final PreviewModel model;

  @override
  Widget build(BuildContext context) {
    final move = model.move!;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: context.colors.surfaceContainerLowest, borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, line) in model.lines.indexed)
            Text(
              '${model.firstLine + i}  $line',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 11.5,
                height: 1.4,
                fontWeight: model.firstLine + i == move.line ? FontWeight.w700 : null,
                color: model.firstLine + i == move.line ? context.colors.primary : context.colors.onSurfaceVariant,
              ),
            ),
          const SizedBox(height: 6),
          Text(
            '${move.role} · ${formatNumber(move.speed, 0)} mm/s · ${formatNumber(move.flow)} mm³/s · '
            '${formatNumber(move.width, 2)} × ${formatNumber(move.height, 2)} mm · ${formatNumber(move.temperature, 0)} °C · ventilateur ${formatNumber(move.fan, 0)} %',
            style: const TextStyle(fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// What the colours mean, and what is shown.
class LegendSheet extends StatelessWidget {
  const LegendSheet({super.key, required this.model});

  final PreviewModel model;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final info = model.info;
      if (info == null) return const SizedBox.shrink();
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final m in info.modes)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(label: Text(m.name), showCheckmark: false, selected: model.mode == m.id, onSelected: (_) => model.setMode(m.id)),
                  ),
              ],
            ),
          ),
          if (model.range.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Row(
                    children: [for (final step in model.range) Expanded(child: Container(height: 14, color: Color(step.color)))],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      for (final (i, step) in model.range.indexed)
                        Expanded(
                          child: Text(
                            i % 2 == 0 || model.range.length < 6 ? formatNumber(step.value, step.value.abs() < 10 ? 2 : 0) : '',
                            textAlign: TextAlign.center,
                            softWrap: false,
                            overflow: TextOverflow.visible,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          if (model.mode == 2)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Wrap(
                spacing: 12,
                children: [for (final (i, c) in info.colors.indexed) FilamentDot(color: c, label: '${i + 1}', size: 34)],
              ),
            ),
          for (final role in info.roles)
            CheckboxListTile(
              dense: true,
              value: !model.hiddenRoles.contains(role.id),
              onChanged: (_) => model.toggleRole(role.id),
              secondary: Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(color: model.mode == 1 ? role.color : context.colors.surfaceContainerHighest, borderRadius: BorderRadius.circular(4)),
              ),
              title: Text(role.name),
              subtitle: Text('${formatDuration(role.time)} · ${formatNumber(role.time.inMilliseconds / 10 / info.time)} % · ${formatNumber(role.grams, 2)} g'),
            ),
          const Divider(),
          for (final option in info.options)
            CheckboxListTile(
              dense: true,
              value: model.shownOptions.contains(option.id),
              onChanged: (_) => model.toggleOption(option.id),
              title: Text(option.name),
            ),
        ],
      );
    },
  );
}

/// Everything about the result: filaments and warnings.
class ResultSheet extends StatelessWidget {
  const ResultSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final result = studio.result;
    if (result == null) return const SizedBox.shrink();
    final slots = studio.printedWith, about = result.origin == null ? '' : describeOrigin(result.origin!);
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      children: [
        Text(result.name, style: context.texts.titleMedium),
        const SizedBox(height: 4),
        if (about.isNotEmpty) Text(about),
        Text(
          '${formatDuration(result.time)}, dont ${formatDuration(result.prepareTime)} de préparation · ${result.layers} couches · ${formatBytes(result.bytes)}'
          '${result.filamentChanges > 0 ? ' · ${result.filamentChanges} changements de filament' : ''}',
        ),
        for (final w in result.warnings)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  w.level >= 1 ? Icons.warning_amber_rounded : Icons.info_outline,
                  size: 20,
                  color: w.level >= 2 ? context.colors.error : context.colors.primary,
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(w.text)),
              ],
            ),
          ),
        const SizedBox(height: 12),
        for (final f in result.filaments)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: FilamentDot(color: slots.elementAtOrNull(f.slot)?.color ?? Colors.grey, label: '${f.slot + 1}'),
            title: Text('${formatNumber(f.grams, 2)} g · ${formatNumber(f.meters, 2)} m · ${formatNumber(f.cost, 2)} €'),
            subtitle: Text(
              [
                'objet ${formatNumber(f.model, 2)} g',
                if (f.support > 0) 'supports ${formatNumber(f.support, 2)} g',
                if (f.wasted > 0) 'purge ${formatNumber(f.wasted, 2)} g',
              ].join(' · '),
            ),
          ),
        const WasteAdvice(always: true, margin: EdgeInsets.only(top: 8)),
      ],
    );
  }
}
