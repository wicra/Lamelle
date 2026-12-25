import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import 'widgets.dart';

/// Which plates of a project of the desktop to open.
class PlateChoice extends StatelessWidget {
  const PlateChoice({super.key, required this.name, required this.plates});

  final String name;
  final List<FilePlate> plates;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Flexible(child: _choice(context)),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: FilledButton(onPressed: () => Navigator.pop(context, -1), child: Text('Ouvrir les ${plates.length} plateaux')),
      ),
    ],
  );

  Widget _choice(BuildContext context) => CustomScrollView(
    shrinkWrap: true,
    slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Que faut-il ouvrir ?', style: context.texts.titleLarge),
              Text('$name contient ${plates.length} plateaux. Touchez-en un pour n’ouvrir que lui.', style: TextStyle(color: context.colors.onSurfaceVariant)),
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
                            Text(
                              p.gcode != null ? 'G-code, déjà découpé' : '${p.objects} objet${p.objects > 1 ? 's' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5, color: context.colors.onSurfaceVariant),
                            ),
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
    ],
  );
}

/// Which files of an archive to put on the plates: all of them, unless the user takes some away.
class ModelsChoice extends StatefulWidget {
  const ModelsChoice({super.key, required this.name, required this.models});

  final String name;
  final List<ArchiveFile> models;

  @override
  State<ModelsChoice> createState() => _ModelsChoiceState();
}

class _ModelsChoiceState extends State<ModelsChoice> {
  late var _chosen = {...widget.models};

  @override
  Widget build(BuildContext context) {
    final all = _chosen.length == widget.models.length, only = widget.models.every((m) => m.kind == 'model');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(only ? 'Quels modèles ajouter ?' : 'Que faut-il ouvrir ?', style: context.texts.titleLarge),
                    Text(
                      '${widget.name} contient ${widget.models.length} ${only ? 'modèles' : 'fichiers'}.',
                      style: TextStyle(color: context.colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              TextButton(onPressed: () => setState(() => _chosen = all ? {} : {...widget.models}), child: Text(all ? 'Aucun' : 'Tous')),
            ],
          ),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final model in widget.models)
                CheckboxListTile(
                  value: _chosen.contains(model),
                  title: Text(model.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(formatBytes(model.bytes)),
                  onChanged: (on) => setState(() => on! ? _chosen.add(model) : _chosen.remove(model)),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: FilledButton(
            onPressed: _chosen.isEmpty ? null : () => Navigator.pop(context, [...widget.models.where(_chosen.contains)]),
            child: Text(all ? 'Tout ajouter' : 'Ajouter (${_chosen.length})'),
          ),
        ),
      ],
    );
  }
}
