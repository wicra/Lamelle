import 'package:material_ui/material_ui.dart';

import 'widgets.dart';

/// Everything on the plate, to find what is hidden, too small or outside.
class ObjectsSheet extends StatelessWidget {
  const ObjectsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final objects = studio.scene.objects;
    final slots = studio.presets.filaments;
    final count = studio.scene.instances.length;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
          child: Row(
            children: [
              Expanded(child: Text(count > 1 ? '$count objets' : '$count objet', style: context.texts.titleMedium)),
              if (count > 1)
                TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    studio.selectAll();
                  },
                  child: const Text('Tout sélectionner'),
                ),
              TextButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  studio.edit('arrange', {'rotate': false});
                },
                icon: const Icon(Icons.grid_view, size: 18),
                label: const Text('Disposer'),
              ),
            ],
          ),
        ),
        for (final object in objects)
          for (final (i, instance) in object.instances.indexed)
            ListTile(
              selected: studio.selection.contains(instance.id),
              selectedTileColor: context.colors.primaryContainer.withValues(alpha: .5),
              selectedColor: context.colors.onSurface,
              contentPadding: const EdgeInsets.only(left: 20, right: 4),
              leading: FilamentDot(
                color: instance.printable ? slots.elementAtOrNull(object.extruder - 1)?.color ?? Colors.grey : context.colors.surfaceContainerHighest,
                label: slots.length > 1 ? '${object.extruder}' : '',
              ),
              title: Text(
                object.instances.length > 1 ? '${object.name} (${i + 1})' : object.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: instance.printable ? null : context.colors.onSurfaceVariant),
              ),
              subtitle: Text.rich(
                TextSpan(
                  text: '${instance.size.map((v) => formatNumber(v)).join(' × ')} mm',
                  children: [
                    if (!instance.printable) const TextSpan(text: ' · ne sera pas imprimé'),
                    if (instance.printable && !instance.inside)
                      TextSpan(
                        text: ' · dépasse du plateau',
                        style: TextStyle(color: context.colors.error),
                      ),
                  ],
                ),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: instance.printable ? 'Ne pas imprimer' : 'Imprimer à nouveau',
                    icon: Icon(instance.printable ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    onPressed: () => studio.edit('printable', {
                      'instances': [instance.id],
                      'value': !instance.printable,
                    }),
                  ),
                  IconButton(
                    tooltip: 'Supprimer',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () {
                      if (count == 1) Navigator.pop(context);
                      studio.edit('delete', {
                        'instances': [instance.id],
                      });
                    },
                  ),
                ],
              ),
              onTap: () {
                Navigator.pop(context);
                studio.select({instance.id});
              },
            ),
      ],
    );
  }
}
