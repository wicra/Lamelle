import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../state/settings.dart';
import '../state/guide.dart';
import '../state/studio.dart';
import 'advisor_sheet.dart';
import 'cut_panel.dart';
import 'ears_panel.dart';
import 'emboss_panel.dart';
import 'export.dart';
import 'guide_card.dart';
import 'heights_panel.dart';
import 'measure_panel.dart';
import 'parts_bar.dart';
import 'place_panels.dart';
import 'plates_sheet.dart';
import 'shape_sheets.dart';
import 'widgets.dart';

/// What can be done with the selection. Shown at the bottom of the plate.
class ObjectBar extends StatelessWidget {
  const ObjectBar({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final objects = studio.selectedObjects;
    if (objects.isEmpty) return const SizedBox.shrink();
    switch (studio.tool) {
      case Tool.cut:
        return const CutPanel();
      case Tool.heights:
        return const HeightsPanel();
      case Tool.ears:
        return const EarsPanel();
      case Tool.measure:
        return const MeasurePanel();
      case Tool.text:
        return const EmbossPanel();
      case _:
    }
    if (studio.part != null) return const PartBar();
    final count = studio.selection.length;
    final size = studio.selectedInstances.first.size;
    final slots = studio.presets.filaments;
    Widget tool(Tool tool, IconData icon, String label) => ToolButton(
      icon: icon,
      label: label,
      selected: studio.tool == tool,
      onTap: () {
        HapticFeedback.selectionClick();
        studio.setTool(studio.tool == tool ? Tool.none : tool);
      },
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const HintCard(margin: EdgeInsets.fromLTRB(10, 10, 10, 2)),
        Padding(
          padding: EdgeInsets.fromLTRB(slots.length > 1 ? 8 : 16, 6, 4, 0),
          child: Row(
            children: [
              if (slots.length > 1) ...[
                Beacon(
                  spot: Spot.dot,
                  radius: 24,
                  child: FilamentMenu(
                    tooltip: 'Filament de l’objet',
                    current: objects.first.extruder,
                    onChosen: (n) => studio.edit('extruder', {...studio.targetObjects, 'extruder': n}),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      count == 1 ? objects.first.name : '$count objets',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (count == 1)
                      Text(
                        '${size.map((v) => formatNumber(v)).join(' × ')} mm',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: context.colors.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              if (studio.scene.calibration == null) const _OptimizeButton(),
              IconButton(tooltip: 'Supprimer', icon: const Icon(Icons.delete_outline), onPressed: () => studio.edit('delete', studio.target)),
              IconButton(tooltip: 'Ne plus sélectionner', icon: const Icon(Icons.close), onPressed: () => studio.select({})),
            ],
          ),
        ),
        switch (studio.tool) {
          Tool.move => const MovePanel(),
          Tool.rotate => const RotatePanel(),
          Tool.scale => const ScalePanel(),
          Tool.flat => const _FlatPanel(),
          Tool.copy => const _CopyPanel(),
          _ => const SizedBox.shrink(),
        },
        ToolRow(
          tools: [
            tool(Tool.move, Icons.open_with, 'Déplacer'),
            tool(Tool.rotate, Icons.rotate_90_degrees_cw_outlined, 'Tourner'),
            tool(Tool.scale, Icons.aspect_ratio, 'Échelle'),
            tool(Tool.flat, Icons.vertical_align_bottom, 'À plat'),
            tool(Tool.copy, Icons.copy_all_outlined, 'Copier'),
            ToolButton(icon: Icons.brush_outlined, label: 'Peindre', onTap: () => openSheet<void>(context, const PaintChoice())),
            tool(Tool.cut, Icons.content_cut, 'Couper'),
            ToolButton(icon: Icons.category_outlined, label: 'Parties', onTap: () => openParts(context, objects.first)),
            tool(Tool.text, Icons.title, 'Texte, logo'),
            tool(Tool.measure, Icons.straighten, 'Mesurer'),
            ToolButton(
              icon: Icons.tune,
              label: 'Réglages',
              onTap: () => openPage<void>(context, ObjectPage(object: objects.first.id)),
            ),
          ],
          more: ToolButton(icon: Icons.more_horiz, label: 'Plus', onTap: () => openSheet<void>(context, const _MoreActions())),
        ),
      ],
    );
  }
}

/// The parts of an object. When it has only one, that is to add another.
void openParts(BuildContext context, SceneObject object) {
  if (object.volumes.length > 1) {
    context.readStudio.selectPart(object.volumes.last.id);
  } else {
    openSheet<void>(context, AddPartSheet(object: object.id), height: .8);
  }
}

/// The best way to print the selection. Only the icon when the name of the object needs the room.
class _OptimizeButton extends StatelessWidget {
  const _OptimizeButton();

  @override
  Widget build(BuildContext context) {
    final icon = Icon(Icons.auto_awesome, size: 20, color: context.colors.primary);
    final roomy = MediaQuery.sizeOf(context).width >= 390 && !isLowScreen(context) && MediaQuery.textScalerOf(context).scale(14) <= 16;
    return roomy
        ? TextButton.icon(
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
            onPressed: () => openAdvisor(context),
            icon: icon,
            label: const Text('Optimiser', style: TextStyle(fontWeight: FontWeight.w700)),
          )
        : IconButton(tooltip: 'Optimiser', onPressed: () => openAdvisor(context), icon: icon);
  }
}

class _FlatPanel extends StatelessWidget {
  const _FlatPanel();

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    return Padding(
      padding: panelPadding,
      child: Row(
        children: [
          const Expanded(child: Text('Touchez la face à poser sur le plateau.')),
          TextButton.icon(
            icon: const Icon(Icons.auto_fix_high, size: 18),
            label: const Text('Automatique'),
            onPressed: () => studio.edit('orient', studio.target),
          ),
        ],
      ),
    );
  }
}

class _CopyPanel extends StatefulWidget {
  const _CopyPanel();

  @override
  State<_CopyPanel> createState() => _CopyPanelState();
}

class _CopyPanelState extends State<_CopyPanel> {
  int _copies = 1;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final fill = TextButton(
      onPressed: () => studio.edit('fill', studio.targetObjects),
      child: const Text('Remplir le plateau', textAlign: TextAlign.center),
    );
    // The two words do not fit side by side on a small phone.
    final narrow = MediaQuery.sizeOf(context).width < 390;
    final count = Row(
      children: [
        IconButton.filledTonal(tooltip: 'Moins', onPressed: _copies > 1 ? () => setState(() => _copies--) : null, icon: const Icon(Icons.remove)),
        SizedBox(width: 44, child: FitText('$_copies', style: context.texts.titleMedium)),
        IconButton.filledTonal(tooltip: 'Plus', onPressed: _copies < 50 ? () => setState(() => _copies++) : null, icon: const Icon(Icons.add)),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton.tonal(onPressed: () => studio.edit('duplicate', {...studio.targetObjects, 'copies': _copies}), child: const FitText('Copier')),
        ),
        if (!narrow) SizedBox(width: 108, child: fill),
      ],
    );
    return Padding(
      padding: panelPadding,
      child: narrow ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [count, fill]) : count,
    );
  }
}

class PaintChoice extends StatelessWidget {
  const PaintChoice({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.readStudio;
    Widget choice(PaintKind kind, IconData icon, String title, String text) => ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(text),
      onTap: () {
        closePage(context);
        studio.startPainting(kind);
      },
    );
    return ListView(
      shrinkWrap: true,
      children: [
        choice(PaintKind.color, Icons.palette_outlined, 'Couleurs', 'Un filament par zone'),
        choice(PaintKind.support, Icons.foundation, 'Supports', 'Où en mettre, où les interdire'),
        choice(PaintKind.seam, Icons.linear_scale, 'Couture', 'Où commencent les boucles'),
        choice(PaintKind.fuzzy, Icons.grain, 'Surface rugueuse', 'Sur les zones choisies'),
        const SizedBox(height: 12),
      ],
    );
  }
}

class _MoreActions extends StatelessWidget {
  const _MoreActions();

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final objects = studio.selectedObjects;
    if (objects.isEmpty) return const SizedBox.shrink();
    final object = objects.first;
    final printable = studio.selectedInstances.every((i) => i.printable);
    Widget action(IconData icon, String title, String? text, Future<void> Function() run, {bool enabled = true}) => ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: text == null ? null : Text(text),
      enabled: enabled,
      onTap: () {
        closePage(context);
        unawaited(run());
      },
    );
    Widget sheet(IconData icon, String title, String text, Widget child) => ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(text),
      onTap: () {
        closePage(context);
        unawaited(openSheet<void>(context, child, height: .8));
      },
    );
    final alone = objects.length == 1;
    // Those that open a panel work on one object.
    Future<void> open(Tool tool) async {
      if (studio.selection.length > 1) await studio.select({object.instances.first.id});
      await studio.setTool(tool);
    }

    final triangles = objects.fold(0, (sum, o) => sum + o.triangles);
    final holes = objects.fold(0, (sum, o) => sum + o.openEdges);
    return ListView(
      shrinkWrap: true,
      children: [
        action(Icons.select_all, 'Tout sélectionner', null, studio.selectAll),
        action(
          printable ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          printable ? 'Ne pas imprimer' : 'Imprimer à nouveau',
          null,
          () => studio.edit('printable', {...studio.target, 'value': !printable}),
        ),
        ListTile(
          leading: const Icon(Icons.filter_none),
          title: Text(studio.plates.several ? 'Déplacer vers un autre plateau' : 'Déplacer vers un nouveau plateau'),
          subtitle: const Text('Pour une autre impression du même projet'),
          onTap: () async {
            final to = studio.plates.several ? await openSheet<int>(context, const PlateDestination(), height: .8) : -1;
            if (to == null || !context.mounted) return;
            closePage(context);
            await studio.plates.moveSelection(to < 0 ? null : to);
          },
        ),
        const SectionTitle('Impression'),
        action(Icons.auto_awesome_outlined, 'Orienter automatiquement', 'Le moins de supports et le plus d’appui', () => studio.edit('orient', studio.target)),
        action(
          Icons.radio_button_checked,
          'Oreilles de bordure',
          object.ears > 0 ? '${object.ears} sur cet objet' : 'Des disques qui tiennent les angles sur le plateau',
          () => open(Tool.ears),
        ),
        action(
          Icons.layers_outlined,
          'Réglages par hauteur',
          object.ranges.isEmpty
              ? 'D’autres couches ou un autre remplissage entre deux hauteurs'
              : '${object.ranges.length} tranche${object.ranges.length > 1 ? 's' : ''} sur cet objet',
          () => open(Tool.heights),
        ),
        action(
          Icons.height,
          object.variableLayers ? 'Couches régulières' : 'Couches variables',
          object.variableLayers ? 'Revenir à une hauteur unique' : 'Plus fines dans les courbes, plus épaisses ailleurs',
          () => studio.edit('layers.adaptive', {'object': object.id, if (object.variableLayers) 'off': true}),
        ),
        const SectionTitle('Forme'),
        if (objects.length == 2)
          ListTile(
            leading: const Icon(Icons.join_full),
            title: const Text('Combiner les deux objets'),
            subtitle: const Text('Réunir, soustraire, ou garder ce qu’ils ont en commun'),
            onTap: () {
              closePage(context);
              unawaited(
                openSheet<void>(
                  context,
                  CombineSheet(first: (id: object.id, name: object.name), others: [(id: objects.last.id, name: objects.last.name)], objects: true),
                  height: .8,
                ),
              );
            },
          ),
        if (objects.length > 1)
          action(Icons.merge, 'Assembler', 'En un seul objet, dont chacun reste une partie', () => studio.edit('merge', studio.targetObjects)),
        if (alone && object.volumes.any((v) => v.id != object.volumes.first.id && (v.role == Role.part || v.role == Role.negative)))
          action(Icons.join_full, 'Fusionner les parties', 'En une seule forme, trous creusés pour de bon', () => studio.edit('fuse', {'object': object.id})),
        if (alone) ...[
          action(Icons.call_split, 'Séparer en objets', 'Pour les morceaux qui ne se touchent pas', () => studio.edit('split.objects', {'object': object.id})),
          action(Icons.account_tree_outlined, 'Séparer en parties', 'Un filament par partie', () => studio.edit('split.parts', {'object': object.id})),
        ],
        if (object.instances.length > 1)
          action(
            Icons.copy_all_outlined,
            'Rendre les copies indépendantes',
            'Pour les régler chacune à part',
            () => studio.edit('separate', {'object': object.id}),
          ),
        action(Icons.blur_on, 'Lisser', 'Arrondit les facettes, avec quatre fois plus de triangles', () => studio.edit('smooth', studio.targetObjects)),
        sheet(Icons.compress, 'Alléger', countTriangles(triangles), SimplifySheet(target: studio.targetObjects, triangles: triangles)),
        if (holes > 0) action(Icons.build_outlined, 'Réparer', '$holes bords ouverts', () => studio.edit('repair', studio.targetObjects)),
        const SectionTitle('Fichier'),
        sheet(Icons.square_foot, 'Unité du fichier', 'Un objet minuscule ou géant a été fait en pouces ou en mètres', UnitSheet(objects: objects)),
        if (alone && object.volumes.length == 1)
          action(
            Icons.swap_horiz,
            'Remplacer par un autre fichier',
            'Une nouvelle version : place, réglages et peinture restent',
            () => studio.replacePart(object.volumes.first.id),
          ),
        ListTile(
          leading: const Icon(Icons.ios_share),
          title: const Text('Exporter en STL ou DRC'),
          onTap: () async {
            final home = Navigator.of(context).context;
            closePage(context);
            await exportMesh(home, object.name, studio.targetObjects);
          },
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

/// One object: its filament, its parts, and what it changes in the settings.
class ObjectPage extends StatelessWidget {
  const ObjectPage({super.key, required this.object});

  final int object;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final item = studio.scene.objects.where((o) => o.id == object).firstOrNull;
    if (item == null) return Scaffold(appBar: AppBar());
    return Scaffold(
      appBar: AppBar(
        title: Text(item.name),
        actions: [
          IconButton(
            tooltip: 'Renommer',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              final name = await askText(context, 'Nom de l’objet', initial: item.name, action: 'Renommer');
              if (name != null && name.trim().isNotEmpty) await studio.edit('rename', {'object': item.id, 'name': name.trim()});
            },
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          children: [
            const SectionTitle('Filament'),
            _FilamentRow(
              selected: item.extruder,
              onChanged: (n) => studio.edit('extruder', {
                'objects': [item.id],
                'extruder': n,
              }),
            ),
            SectionTitle(
              'Parties',
              trailing: IconButton(
                tooltip: 'Ajouter une partie',
                icon: const Icon(Icons.add),
                onPressed: () {
                  closePage(context);
                  unawaited(openSheet<void>(context, AddPartSheet(object: item.id), height: .8));
                },
              ),
            ),
            for (final volume in item.volumes)
              ListTile(
                leading: Icon(volume.role.icon),
                title: Text(volume.name),
                subtitle: Text(
                  [
                    volume.role.label,
                    if (studio.presets.filaments.length > 1 && volume.role == Role.part) 'filament ${volume.extruder == 0 ? item.extruder : volume.extruder}',
                    if (volume.painted.isNotEmpty) 'peinte',
                    if (volume.config.keys.any((k) => k != 'extruder')) 'réglages à elle',
                  ].join(' · '),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  closePage(context);
                  unawaited(studio.selectPart(volume.id));
                },
              ),
            const SectionTitle('Réglages de cet objet'),
            ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Changer pour cet objet seulement'),
              subtitle: Text(_describe(item.config)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openPage<void>(context, OwnSettings(title: item.name, create: (s) => SettingsModel.object(s, item.id))),
            ),
            if (_own(item.config) > 0) ...[
              if (studio.scene.objects.length > 1)
                ListTile(
                  leading: const Icon(Icons.format_paint_outlined),
                  title: const Text('Donner ces réglages aux autres'),
                  subtitle: const Text('À tous les objets du plateau, à la place des leurs'),
                  onTap: () async {
                    final others = [...studio.scene.objects.where((o) => o.id != item.id)];
                    if (!await studio.edit('object.settings', {
                      'from': item.id,
                      'objects': [for (final o in others) o.id],
                    })) {
                      return;
                    }
                    studio.notify(
                      others.length > 1 ? '${others.length} objets ont maintenant ces réglages.' : '${others.single.name} a maintenant ces réglages.',
                    );
                  },
                ),
              ListTile(
                leading: const Icon(Icons.settings_backup_restore),
                title: const Text('Revenir aux réglages du plateau'),
                onTap: () => studio.edit('object.settings', {
                  'objects': [item.id],
                }),
              ),
            ],
            ListTile(
              leading: const Icon(Icons.layers_outlined),
              title: const Text('Changer entre deux hauteurs'),
              subtitle: Text(
                item.ranges.isEmpty ? 'Aucune tranche' : [for (final r in item.ranges) '${formatNumber(r.from, 2)} – ${formatNumber(r.to, 2)} mm'].join(', '),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                closePage(context);
                await studio.select({item.instances.first.id});
                await studio.setTool(Tool.heights);
              },
            ),
          ],
        ),
      ),
    );
  }

  static int _own(Map<String, String> config) => config.keys.where((k) => k != 'extruder').length;

  static String _describe(Map<String, String> config) {
    final own = _own(config);
    return own == 0 ? 'Comme le reste du plateau' : '$own réglage${own > 1 ? 's' : ''} modifié${own > 1 ? 's' : ''}';
  }
}

class _FilamentRow extends StatelessWidget {
  const _FilamentRow({required this.selected, required this.onChanged});

  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
    child: Wrap(
      spacing: 4,
      children: [
        for (final (i, f) in context.studio.presets.filaments.indexed)
          DotButton(name: 'Filament ${i + 1}, ${f.label}', color: f.color, label: '${i + 1}', selected: selected == i + 1, onTap: () => onChanged(i + 1)),
      ],
    ),
  );
}
