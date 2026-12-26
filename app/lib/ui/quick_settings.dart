import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/settings.dart';
import 'profiles_view.dart';
import 'widgets.dart';

/// The few settings that most prints need, before the hundreds of others.
class QuickSettings extends StatelessWidget {
  const QuickSettings({super.key, required this.model, required this.ask});

  final SettingsModel model;
  final Ask ask;

  static const _keys = {'sparse_infill_density', 'sparse_infill_pattern', 'wall_loops', 'enable_support', 'support_type', 'brim_type'};

  /// Whether this version of the engine has them all.
  static bool suits(SettingsModel model) => model.type == 'print' && !model.ofObject && _keys.every(model.definitions.containsKey);

  void _set(String key, Object value) => unawaited(model.set(key, value, ask));

  @override
  Widget build(BuildContext context) {
    final support = model.text('support_type'), supported = model.text('enable_support') == '1';
    final walls = int.tryParse(model.text('wall_loops')) ?? 2;
    final brim = model.text('brim_type');
    final brims = model.definitions['brim_type']!.choices;
    final patterns = model.definitions['sparse_infill_pattern']!.choices;
    final pattern = model.text('sparse_infill_pattern');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Qualité'),
        _Profiles(model: model),
        const SectionTitle('Solidité'),
        _Infill(
          key: ValueKey(model.config!.preset),
          percent: double.tryParse(model.text('sparse_infill_density').replaceFirst('%', '')) ?? 15,
          onChanged: (v) => _set('sparse_infill_density', '${v.round()}%'),
        ),
        _Line(
          title: 'Motif',
          child: SizedBox(
            width: 184,
            child: ChoiceField(value: pattern, choices: patterns, onChanged: (v) => _set('sparse_infill_pattern', v)),
          ),
        ),
        _Line(
          title: 'Parois',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton.filledTonal(
                tooltip: 'Une paroi de moins',
                onPressed: walls > 1 ? () => _set('wall_loops', '${walls - 1}') : null,
                icon: const Icon(Icons.remove),
              ),
              SizedBox(
                width: 44,
                child: Text('$walls', textAlign: TextAlign.center, style: context.texts.titleMedium),
              ),
              IconButton.filledTonal(tooltip: 'Une paroi de plus', onPressed: () => _set('wall_loops', '${walls + 1}'), icon: const Icon(Icons.add)),
            ],
          ),
        ),
        const SectionTitle('Tenue'),
        _Line(
          title: 'Supports',
          detail: 'Sous ce qui serait imprimé dans le vide',
          onTap: () => _set('enable_support', !supported),
          child: Semantics(
            label: 'Supports',
            child: Switch(value: supported, onChanged: (v) => _set('enable_support', v)),
          ),
        ),
        if (supported) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: true, label: Text('En arbre'), icon: Icon(Icons.park_outlined)),
                ButtonSegment(value: false, label: Text('Droits'), icon: Icon(Icons.view_week_outlined)),
              ],
              selected: {support.startsWith('tree')},
              onSelectionChanged: (v) => _set('support_type', '${v.first ? 'tree' : 'normal'}${support.contains('manual') ? '(manual)' : '(auto)'}'),
            ),
          ),
          _Line(
            title: 'Seulement là où je peins',
            onTap: () => _set('support_type', support.contains('manual') ? support.replaceFirst('manual', 'auto') : support.replaceFirst('auto', 'manual')),
            child: Semantics(
              label: 'Supports seulement là où je peins',
              child: Switch(
                value: support.contains('manual'),
                onChanged: (v) => _set('support_type', v ? support.replaceFirst('auto', 'manual') : support.replaceFirst('manual', 'auto')),
              ),
            ),
          ),
        ],
        _Line(
          title: 'Bordure',
          detail: 'Pour mieux coller au plateau',
          child: SizedBox(
            width: 184,
            child: ChoiceField(value: brim, choices: brims, onChanged: (v) => _set('brim_type', v)),
          ),
        ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.title, required this.child, this.detail, this.onTap});

  final String title;
  final String? detail;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title, style: const TextStyle(fontSize: 15)),
                  if (detail != null) Text(detail!, style: TextStyle(fontSize: 12.5, color: context.colors.onSurfaceVariant)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            child,
          ],
        ),
      ),
    ),
  );
}

/// The profiles as cards: the height of the layers tells the most.
class _Profiles extends StatelessWidget {
  const _Profiles({required this.model});

  final SettingsModel model;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final presets = studio.presets;
    final scale = MediaQuery.textScalerOf(context);
    return SizedBox(
      height: 34 + scale.scale(44),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: presets.prints.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final p = presets.prints[i];
          final chosen = p.name == presets.print;
          final ink = chosen ? context.colors.onPrimaryContainer : context.colors.onSurface;
          return Semantics(
            button: true,
            selected: chosen,
            child: Material(
              color: chosen ? context.colors.primaryContainer : context.colors.surfaceContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: chosen ? BorderSide(color: context.colors.primary, width: 1.6) : BorderSide.none,
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: chosen ? null : () => changePrint(context, p.name),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 96),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '${formatNumber(p.layerHeight, 2)} mm',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ink),
                        ),
                        const SizedBox(height: 2),
                        Text(p.shortLabel, style: TextStyle(fontSize: 13, color: chosen ? ink : context.colors.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Sends the value once the finger is lifted.
class _Infill extends StatefulWidget {
  const _Infill({super.key, required this.percent, required this.onChanged});

  final double percent;
  final ValueChanged<double> onChanged;

  @override
  State<_Infill> createState() => _InfillState();
}

class _InfillState extends State<_Infill> {
  double? _held;

  @override
  void didUpdateWidget(_Infill old) {
    super.didUpdateWidget(old);
    if (old.percent != widget.percent) _held = null;
  }

  @override
  Widget build(BuildContext context) {
    final value = (_held ?? widget.percent).clamp(0.0, 100.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Column(
        children: [
          Row(
            children: [
              const Expanded(child: Text('Remplissage', style: TextStyle(fontSize: 15))),
              Text('${value.round()} %', style: context.texts.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
            ],
          ),
          Slider(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 16),
            value: value,
            max: 100,
            divisions: 20,
            label: '${value.round()} %',
            semanticFormatterCallback: (v) => '${v.round()} % de remplissage',
            onChanged: (v) => setState(() => _held = v),
            onChangeEnd: widget.onChanged,
          ),
        ],
      ),
    );
  }
}

/// A choice in a list.
class ChoiceField extends StatelessWidget {
  const ChoiceField({super.key, required this.value, required this.choices, required this.onChanged, this.label});

  final String value;
  final String? label;
  final List<({String value, String label})> choices;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final current = choices.where((c) => c.value == value).firstOrNull?.label ?? value;
    return PopupMenuButton<String>(
      enabled: onChanged != null,
      initialValue: value,
      onSelected: onChanged,
      tooltip: '',
      itemBuilder: (_) => [for (final c in choices) PopupMenuItem(value: c.value, child: Text(c.label))],
      child: InputDecorator(
        decoration: InputDecoration(
          label: label == null ? null : FitText(label!, alignment: Alignment.centerLeft),
          enabled: onChanged != null,
          contentPadding: const EdgeInsets.fromLTRB(12, 14, 6, 14),
          constraints: const BoxConstraints(minHeight: 48),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                current,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: onChanged == null ? Theme.of(context).disabledColor : null),
              ),
            ),
            const Icon(Icons.arrow_drop_down, size: 20),
          ],
        ),
      ),
    );
  }
}
