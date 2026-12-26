import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import 'widgets.dart';

/// Everything on the plate, to find what is hidden, too small or outside, and what is printed first.
class ObjectsSheet extends StatelessWidget {
  const ObjectsSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final objects = studio.scene.objects;
    final count = studio.scene.instances.length;
    final oneByOne = studio.presets.oneByOne;
    // Otherwise the engine chooses the shortest way.
    final ordered = objects.length > 1 && (oneByOne || studio.presets.ordered);
    return CustomScrollView(
      shrinkWrap: true,
      slivers: [
        SliverList.list(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
              // The buttons go below the count where there is no room beside it.
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(count > 1 ? '$count objets' : '$count objet', style: context.texts.titleMedium),
                  Wrap(
                    alignment: WrapAlignment.end,
                    children: [
                      if (count > 1)
                        TextButton(
                          onPressed: () {
                            closePage(context);
                            studio.selectAll();
                          },
                          child: const Text('Tout sélectionner'),
                        ),
                      TextButton.icon(
                        onPressed: () {
                          closePage(context);
                          studio.edit('arrange', {'rotate': false});
                        },
                        icon: const Icon(Icons.grid_view, size: 18),
                        label: const Text('Disposer'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (count > 1)
              SwitchListTile(
                contentPadding: const EdgeInsets.only(left: 20, right: 12),
                title: const Text('L’un après l’autre'),
                subtitle: Text(
                  oneByOne && ordered ? 'Dans cet ordre, à changer en glissant les lignes' : 'Chaque objet est terminé avant de passer au suivant',
                ),
                value: oneByOne,
                onChanged: (on) => studio.setPrint({'print_sequence': on ? 'by object' : 'by layer'}),
              ),
          ],
        ),
        SliverReorderableList(
          itemCount: objects.length,
          onReorderItem: (from, to) => studio.edit('order', {'object': objects[from].id, 'to': to}),
          proxyDecorator: (child, _, _) =>
              Material(elevation: 6, color: Color.alphaBlend(context.colors.surfaceContainerHigh, context.colors.surface), child: child),
          itemBuilder: (context, i) => Material(
            key: ValueKey(objects[i].id),
            type: MaterialType.transparency,
            child: Column(
              children: [
                for (var copy = 0; copy < objects[i].instances.length; copy++)
                  _Line(
                    object: objects[i],
                    copy: copy,
                    last: count == 1,
                    handle: !ordered
                        ? null
                        : copy == 0
                        ? ReorderableDragStartListener(index: i, child: const _Handle())
                        : const SizedBox(width: 48),
                  ),
              ],
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }
}

class _Handle extends StatelessWidget {
  const _Handle();

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Changer l’ordre',
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Icon(Icons.drag_handle, color: context.colors.onSurfaceVariant),
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line({required this.object, required this.copy, required this.last, this.handle});

  final SceneObject object;
  final int copy;
  final bool last;
  final Widget? handle;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final slots = studio.presets.filaments;
    final instance = object.instances[copy];
    return ListTile(
      selected: studio.selection.contains(instance.id),
      selectedTileColor: context.colors.primaryContainer.withValues(alpha: .5),
      selectedColor: context.colors.onSurface,
      contentPadding: const EdgeInsets.only(left: 20, right: 4),
      leading: FilamentDot(
        color: instance.printable ? slots.elementAtOrNull(object.extruder - 1)?.color ?? Colors.grey : context.colors.surfaceContainerHighest,
        label: slots.length > 1 ? '${object.extruder}' : '',
      ),
      title: Text(
        object.instances.length > 1 ? '${object.name} (${copy + 1})' : object.name,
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
              if (last) closePage(context);
              studio.edit('delete', {
                'instances': [instance.id],
              });
            },
          ),
          ?handle,
        ],
      ),
      onTap: () {
        closePage(context);
        studio.select({instance.id});
      },
    );
  }
}
