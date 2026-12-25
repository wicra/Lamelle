import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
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

/// Which plate of a project of the desktop to open.
class PlateChoice extends StatelessWidget {
  const PlateChoice({super.key, required this.name, required this.plates});

  final String name;
  final List<FilePlate> plates;

  @override
  Widget build(BuildContext context) => CustomScrollView(
    shrinkWrap: true,
    slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Quel plateau ouvrir ?', style: context.texts.titleLarge),
              Text('$name contient ${plates.length} plateaux.', style: TextStyle(color: context.colors.onSurfaceVariant)),
            ],
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 200, mainAxisSpacing: 10, crossAxisSpacing: 10, mainAxisExtent: 172),
          delegate: SliverChildListDelegate([
            for (final p in plates)
              Material(
                color: context.colors.surfaceContainer,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.pop(context, p.index),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: p.picture == null
                            ? Icon(Icons.view_in_ar, size: 48, color: context.colors.onSurfaceVariant)
                            // Read here: another file may have a picture under the same name later.
                            : Image.memory(
                                File(p.picture!).readAsBytesSync(),
                                cacheWidth: 400,
                                errorBuilder: (_, _, _) => const Icon(Icons.view_in_ar, size: 48),
                              ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.name.isEmpty ? 'Plateau ${p.index + 1}' : p.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            Text(p.objects > 1 ? '${p.objects} objets' : '1 objet', style: TextStyle(fontSize: 12.5, color: context.colors.onSurfaceVariant)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ]),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        sliver: SliverToBoxAdapter(
          child: TextButton(onPressed: () => Navigator.pop(context, -1), child: const Text('Tous les objets sur un seul plateau')),
        ),
      ),
    ],
  );
}
