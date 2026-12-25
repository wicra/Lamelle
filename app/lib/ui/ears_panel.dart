import 'package:material_ui/material_ui.dart';

import 'widgets.dart';

/// Discs under the corners of the object, that keep it on the plate and break off by hand.
class EarsPanel extends StatelessWidget {
  const EarsPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final model = studio.ears;
    final count = studio.selectedObjects.firstOrNull?.ears ?? 0;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToolTitle(detail: count == 0 ? 'Oreilles de bordure' : '$count oreille${count > 1 ? 's' : ''} de bordure'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SlideField(
              label: 'Taille',
              name: 'Diamètre des oreilles',
              unit: 'mm',
              value: model.size,
              min: model.min,
              max: model.max,
              onChanged: model.slide,
              onDone: model.resize,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: studio.busy ? null : model.automatic,
                    icon: const Icon(Icons.auto_fix_high, size: 18),
                    label: const FitText('À tous les angles'),
                  ),
                ),
                if (count > 0) TextButton(onPressed: studio.busy ? null : model.clear, child: const Text('Tout enlever')),
              ],
            ),
          ),
          PanelText(
            count == 0
                ? 'Touchez le bord de l’objet pour poser une oreille : elle tient l’angle sur le plateau, et se détache à la main.'
                : 'Touchez le bord de l’objet pour en ajouter, ou une oreille pour l’enlever.',
          ),
          const SizedBox(height: 10),
        ],
      ),
    );
  }
}
