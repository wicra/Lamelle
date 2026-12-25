import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/settings.dart';
import 'filaments_view.dart';
import 'widgets.dart';

/// Other settings between two heights of the object: finer layers here, more infill there.
class HeightsPanel extends StatelessWidget {
  const HeightsPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final model = studio.heights;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final object = model.object;
        if (object == null) return const SizedBox.shrink();
        final own = model.chosen?.config ?? const <String, String>{};
        final layer = double.tryParse(own['layer_height'] ?? object.config['layer_height'] ?? '') ?? studio.presets.layerHeight;
        final words = SettingsModel.describe(model.definitions, own);
        Future<void> settings() async {
          final range = await model.keep();
          if (range == null || !context.mounted) return;
          await openPage<void>(
            context,
            Scaffold(
              appBar: AppBar(title: Text('${object.name}, de ${formatNumber(model.from, 2)} à ${formatNumber(model.to, 2)} mm')),
              body: SafeArea(child: SettingsHost(create: (s) => SettingsModel.range(s, object.id, range))),
            ),
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ToolTitle(detail: 'Réglages par hauteur'),
            FadedRow(
              child: Row(
                spacing: 8,
                children: [
                  const SizedBox(width: 2),
                  for (final (i, range) in object.ranges.indexed)
                    ChoiceChip(
                      label: Text('${formatNumber(range.from, 2)} – ${formatNumber(range.to, 2)} mm'),
                      showCheckmark: false,
                      selected: model.index == i,
                      onSelected: (_) => model.select(i),
                    ),
                  ChoiceChip(
                    avatar: const Icon(Icons.add, size: 18),
                    label: const Text('Nouvelle tranche'),
                    showCheckmark: false,
                    selected: model.index == null,
                    onSelected: (_) => model.select(null),
                  ),
                ],
              ),
            ),
            if (model.full)
              const PanelText('Toute la hauteur a déjà ses réglages. Raccourcissez une tranche pour en ajouter une autre.')
            else ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: RangeSlider(
                  values: RangeValues(model.from.clamp(0, model.top), model.to.clamp(0, model.top)),
                  max: model.top,
                  semanticFormatterCallback: (v) => '${formatNumber(v)} mm',
                  onChanged: (v) => model.slide((v.start * 10).roundToDouble() / 10, (v.end * 10).roundToDouble() / 10),
                  onChangeEnd: (_) => model.drop(),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: NumberField(
                        label: 'De',
                        unit: narrowUnit(context, 'mm'),
                        value: fieldNumber(model.from),
                        onChanged: (v) {
                          model.slide(double.parse(v).clamp(0, model.top), model.to);
                          unawaited(model.drop());
                        },
                      ),
                    ),
                    Expanded(
                      child: NumberField(
                        label: 'À',
                        unit: narrowUnit(context, 'mm'),
                        value: fieldNumber(model.to),
                        onChanged: (v) {
                          model.slide(model.from, double.parse(v).clamp(0, model.top));
                          unawaited(model.drop());
                        },
                      ),
                    ),
                    Expanded(
                      child: NumberField(
                        label: 'Couches',
                        unit: narrowUnit(context, 'mm'),
                        value: fieldNumber(layer),
                        onChanged: (v) => model.set('layer_height', v),
                      ),
                    ),
                  ],
                ),
              ),
              if (words.isNotEmpty) PanelText(words) else const PanelText('Changez les couches, ou d’autres réglages, seulement entre ces deux hauteurs.'),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(icon: const Icon(Icons.tune, size: 18), label: const FitText('Autres réglages'), onPressed: settings),
                      ),
                    ),
                    if (model.index != null)
                      TextButton.icon(icon: const Icon(Icons.delete_outline, size: 18), label: const Text('Enlever'), onPressed: model.remove),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
