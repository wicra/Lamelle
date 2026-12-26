import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../state/assembly.dart';
import 'widgets.dart';

/// The pieces of the project together: how far apart, and what to do with the one that is chosen.
class AssemblyBar extends StatelessWidget {
  const AssemblyBar({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio, model = studio.assembly;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final pieces = model.pieces, chosen = model.chosen, several = studio.plates.several;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          chosen?.name ?? 'Vue assemblée',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          chosen == null
                              ? pieces.length == 1
                                    ? 'Une seule pièce'
                                    : '${pieces.length} pièces'
                              : several
                              ? 'Imprimée sur le plateau ${chosen.plate + 1}'
                              : 'Sa place ici ne change pas le plateau',
                          style: TextStyle(fontSize: 12.5, color: context.colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  if (model.canUndo && !model.joining) IconButton(tooltip: 'Annuler', onPressed: model.undo, icon: const Icon(Icons.undo)),
                  if (model.joining)
                    TextButton(onPressed: model.join, child: const Text('Arrêter'))
                  else if (chosen != null)
                    IconButton(tooltip: 'Ne plus la choisir', onPressed: () => model.choose(null), icon: const Icon(Icons.close)),
                ],
              ),
            ),
            if (!model.known && pieces.length > 1)
              const PanelText('Rien ne dit comment ces pièces vont ensemble : elles sont là comme sur les plateaux. Touchez-en une pour la mettre à sa place.'),
            if (model.joining)
              PanelText(
                model.faced
                    ? 'Touchez maintenant la face qui la recevra, sur une autre pièce.'
                    : 'Touchez la face à coller. Écartez les pièces si elle est cachée.',
              ),
            if (chosen == null || model.joining)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                child: Row(
                  children: [
                    const Text('Écarter'),
                    Expanded(
                      child: Slider(
                        value: model.apart,
                        min: 1,
                        max: AssemblyModel.farthest,
                        semanticFormatterCallback: (v) => '${((v - 1) * 100).round()} %',
                        onChanged: (v) => unawaited(model.spread(v)),
                      ),
                    ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
                child: Row(
                  children: [
                    for (final (grip, icon, name) in const [(Grip.move, Icons.open_with, 'Déplacer'), (Grip.turn, Icons.threed_rotation, 'Tourner')])
                      Expanded(
                        child: ToolButton(icon: icon, label: name, selected: model.grip == grip, onTap: () => unawaited(model.take(grip))),
                      ),
                    Expanded(
                      child: ToolButton(icon: Icons.join_full, label: 'Coller', onTap: () => unawaited(model.join())),
                    ),
                    Expanded(
                      child: ToolButton(icon: Icons.visibility_off_outlined, label: 'Cacher', onTap: () => unawaited(model.hide(chosen.instance))),
                    ),
                    Expanded(
                      child: ToolButton(icon: Icons.grid_on, label: 'Plateau', onTap: () => unawaited(model.toPlate())),
                    ),
                  ],
                ),
              ),
            SizedBox(
              height: 52,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                children: [
                  if (model.hidden.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        avatar: const Icon(Icons.visibility_outlined, size: 18),
                        label: Text('Tout montrer (${model.hidden.length})'),
                        onPressed: () => unawaited(model.showAll()),
                      ),
                    ),
                  for (final piece in pieces)
                    if (!model.hidden.contains(piece.instance))
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 200),
                            child: Text(piece.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          ),
                          selected: piece.instance == chosen?.instance,
                          onSelected: (_) => unawaited(model.choose(piece.instance)),
                        ),
                      ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
