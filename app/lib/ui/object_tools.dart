import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../state/settings.dart';
import '../state/studio.dart';
import 'advisor_sheet.dart';
import 'cut_panel.dart';
import 'ears_panel.dart';
import 'export.dart';
import 'filaments_view.dart';
import 'heights_panel.dart';
import 'plates_sheet.dart';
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
      case _:
    }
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
              if (slots.length > 1) ...[_FilamentPicker(objects: objects), const SizedBox(width: 6)],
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
          Tool.move => const _MovePanel(),
          Tool.rotate => const _RotatePanel(),
          Tool.scale => const _ScalePanel(),
          Tool.flat => const _FlatPanel(),
          Tool.copy => const _CopyPanel(),
          Tool.text => const _TextPanel(),
          _ => const SizedBox.shrink(),
        },
        FadedRow(
          child: Row(
            children: [
              tool(Tool.move, Icons.open_with, 'Déplacer'),
              tool(Tool.rotate, Icons.rotate_90_degrees_cw_outlined, 'Tourner'),
              tool(Tool.scale, Icons.aspect_ratio, 'Échelle'),
              tool(Tool.flat, Icons.vertical_align_bottom, 'À plat'),
              tool(Tool.copy, Icons.copy_all_outlined, 'Copier'),
              ToolButton(icon: Icons.brush_outlined, label: 'Peindre', onTap: () => openSheet<void>(context, const PaintChoice())),
              tool(Tool.cut, Icons.content_cut, 'Couper'),
              tool(Tool.text, Icons.title, 'Texte'),
              ToolButton(
                icon: Icons.tune,
                label: 'Réglages',
                onTap: () => openPage<void>(context, ObjectPage(object: objects.first.id)),
              ),
              ToolButton(icon: Icons.more_horiz, label: 'Plus', onTap: () => openSheet<void>(context, const _MoreActions())),
            ],
          ),
        ),
      ],
    );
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

/// The filament of the selected objects, one touch away.
class _FilamentPicker extends StatelessWidget {
  const _FilamentPicker({required this.objects});

  final List<SceneObject> objects;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final slots = studio.presets.filaments;
    final current = objects.first.extruder;
    return PopupMenuButton<int>(
      tooltip: 'Filament de l’objet',
      initialValue: current,
      onSelected: (n) => studio.edit('extruder', {
        'objects': [for (final o in objects) o.id],
        'extruder': n,
      }),
      itemBuilder: (_) => [
        for (final (i, f) in slots.indexed)
          PopupMenuItem(
            value: i + 1,
            child: Row(
              children: [
                FilamentDot(color: f.color, label: '${i + 1}'),
                const SizedBox(width: 12),
                Flexible(child: Text(f.label.replaceFirst('Elegoo ', ''))),
              ],
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: FilamentDot(color: slots.elementAtOrNull(current - 1)?.color ?? Colors.grey, label: '$current', size: 32),
      ),
    );
  }
}

const _padding = EdgeInsets.fromLTRB(16, 6, 16, 6);

class _MovePanel extends StatelessWidget {
  const _MovePanel();

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final at = studio.selectedInstances.first;
    final position = [at.center[0], at.center[1], at.min[2]];
    void move(int axis, String text) {
      final delta = [0.0, 0.0, 0.0];
      delta[axis] = double.parse(text) - position[axis];
      studio.edit('move', {...studio.target, 'delta': delta});
    }

    return Padding(
      padding: _padding,
      child: Column(
        children: [
          Row(
            children: [
              for (final (i, name) in const ['X', 'Y', 'Hauteur'].indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: NumberField(label: name, unit: narrowUnit(context, 'mm'), value: fieldNumber(position[i]), onChanged: (v) => move(i, v)),
                ),
              ],
            ],
          ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              TextButton.icon(
                icon: const Icon(Icons.filter_center_focus, size: 18),
                label: const Text('Au centre'),
                onPressed: () {
                  final size = studio.presets.size;
                  studio.edit('move', {
                    ...studio.target,
                    'delta': [size[0] / 2 - position[0], size[1] / 2 - position[1], 0],
                  });
                },
              ),
              TextButton.icon(
                icon: const Icon(Icons.vertical_align_bottom, size: 18),
                label: const Text('Poser sur le plateau'),
                onPressed: () => studio.edit('drop', {...studio.target, 'auto': true}),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RotatePanel extends StatefulWidget {
  const _RotatePanel();

  @override
  State<_RotatePanel> createState() => _RotatePanelState();
}

class _RotatePanelState extends State<_RotatePanel> {
  int _axis = 2;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    void turn(double angle) => studio.edit('rotate', {
      ...studio.target,
      'axis': [for (var i = 0; i < 3; i++) i == _axis ? 1 : 0],
      'angle': angle,
    });
    return Padding(
      padding: _padding,
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 0, label: Text('X')),
                    ButtonSegment(value: 1, label: Text('Y')),
                    ButtonSegment(value: 2, label: Text('Z')),
                  ],
                  selected: {_axis},
                  onSelectionChanged: (value) => setState(() => _axis = value.first),
                ),
              ),
              const SizedBox(width: 10),
              NumberField(width: 104, label: 'Angle', unit: '°', value: '0', onChanged: (v) => turn(double.parse(v))),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              for (final angle in const [-90, -45, -15, 15, 45, 90])
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => turn(angle.toDouble()),
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12), child: Text('${angle > 0 ? '+' : '−'}${angle.abs()}°')),
                ),
              TextButton(onPressed: () => studio.edit('reset', studio.target), child: const Text('Origine')),
            ],
          ),
        ],
      ),
    );
  }
}

class _ScalePanel extends StatefulWidget {
  const _ScalePanel();

  @override
  State<_ScalePanel> createState() => _ScalePanelState();
}

class _ScalePanelState extends State<_ScalePanel> {
  bool _locked = true;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final instance = studio.selectedInstances.first;
    // Neither straight nor a quarter turned: one dimension alone would make it askew.
    final locked = _locked || !instance.square;
    void scale(double ratio, {int? only}) {
      if (!(ratio > 0)) return;
      studio.edit('scale', {
        ...studio.target,
        'by': [for (var i = 0; i < 3; i++) only == null || only == i ? ratio : 1],
      });
    }

    return Padding(
      padding: _padding,
      child: Column(
        children: [
          Row(
            children: [
              for (final (i, name) in const ['X', 'Y', 'Z'].indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: NumberField(
                    label: name,
                    unit: narrowUnit(context, 'mm'),
                    value: fieldNumber(instance.size[i]),
                    onChanged: (v) => scale(double.parse(v) / instance.size[i], only: locked ? null : i),
                  ),
                ),
              ],
              IconButton(
                tooltip: instance.square ? 'Garder les proportions' : 'Tourné : ses proportions sont gardées',
                isSelected: locked,
                icon: const Icon(Icons.link_off),
                selectedIcon: Icon(Icons.link, color: instance.square ? context.colors.primary : null),
                onPressed: instance.square ? () => setState(() => _locked = !_locked) : null,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              NumberField(
                width: 104,
                label: 'Taille',
                unit: '%',
                value: fieldNumber(instance.scale[0] * 100, 1),
                onChanged: (v) => scale(double.parse(v) / 100 / instance.scale[0]),
              ),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      TextButton(onPressed: () => studio.edit('fit', studio.target), child: const Text('Remplir')),
                      for (final (i, name) in const ['X', 'Y', 'Z'].indexed)
                        TextButton(onPressed: () => studio.edit('mirror', {...studio.target, 'axis': i}), child: Text('Miroir $name')),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FlatPanel extends StatelessWidget {
  const _FlatPanel();

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    return Padding(
      padding: _padding,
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
    return Padding(
      padding: _padding,
      child: Row(
        children: [
          IconButton.filledTonal(onPressed: _copies > 1 ? () => setState(() => _copies--) : null, icon: const Icon(Icons.remove)),
          SizedBox(
            width: 44,
            child: Text('$_copies', textAlign: TextAlign.center, style: context.texts.titleMedium),
          ),
          IconButton.filledTonal(onPressed: _copies < 50 ? () => setState(() => _copies++) : null, icon: const Icon(Icons.add)),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton.tonal(onPressed: () => studio.edit('duplicate', {...studio.targetObjects, 'copies': _copies}), child: const FitText('Copier')),
          ),
          TextButton(
            onPressed: () => studio.edit('fill', studio.targetObjects),
            child: const Text('Remplir le\nplateau', textAlign: TextAlign.center),
          ),
        ],
      ),
    );
  }
}

class _TextPanel extends StatefulWidget {
  const _TextPanel();

  @override
  State<_TextPanel> createState() => _TextPanelState();
}

class _TextPanelState extends State<_TextPanel> {
  late final Studio _studio = context.readStudio;
  late final _text = TextEditingController(text: _studio.draft.text);
  Timer? _typing;

  /// While the slider is held.
  double? _angle;

  @override
  void dispose() {
    _typing?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _typed(String text) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 350), () => _studio.write(_studio.draft.copyWith(text: text)));
  }

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final draft = studio.draft;
    final fonts = studio.fonts;
    final font = fonts.where((f) => f.$1 == draft.font).firstOrNull ?? fonts.first;
    final placed = draft.volume != null;
    return Padding(
      padding: _padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _text,
                  onChanged: _typed,
                  textInputAction: TextInputAction.done,
                  decoration: const InputDecoration(hintText: 'Votre texte'),
                ),
              ),
              const SizedBox(width: 6),
              PopupMenuButton<String>(
                tooltip: 'Police',
                onSelected: (path) => path == '+' ? studio.addFont() : studio.write(studio.draft.copyWith(font: path)),
                itemBuilder: (_) => [
                  for (final (path, name) in fonts) CheckedPopupMenuItem(value: path, checked: path == font.$1, child: Text(name)),
                  const PopupMenuDivider(),
                  const PopupMenuItem(value: '+', child: Text('Ajouter une police…')),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
                  child: Row(children: [Text(font.$2), const Icon(Icons.arrow_drop_down)]),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: NumberField(
                  label: 'Hauteur',
                  unit: 'mm',
                  value: fieldNumber(draft.size),
                  onChanged: (v) => studio.write(studio.draft.copyWith(size: double.parse(v).clamp(.5, 500))),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: NumberField(
                  label: draft.carve ? 'Profondeur' : 'Épaisseur',
                  unit: 'mm',
                  value: fieldNumber(draft.depth),
                  onChanged: (v) => studio.write(studio.draft.copyWith(depth: double.parse(v).clamp(.1, 100))),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              ChoiceChip(
                label: const Text('Relief'),
                showCheckmark: false,
                selected: !draft.carve,
                onSelected: (_) => studio.write(studio.draft.copyWith(carve: false)),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                label: const Text('Gravé'),
                showCheckmark: false,
                selected: draft.carve,
                onSelected: (_) => studio.write(studio.draft.copyWith(carve: true)),
              ),
              const SizedBox(width: 12),
              Icon(Icons.rotate_left, size: 20, color: context.colors.onSurfaceVariant),
              Expanded(
                child: Slider(
                  value: _angle ?? draft.angle,
                  min: -180,
                  max: 180,
                  divisions: 72,
                  semanticFormatterCallback: (v) => 'Rotation ${v.round()} degrés',
                  onChanged: (v) => setState(() => _angle = v),
                  onChangeEnd: (v) {
                    _angle = null;
                    unawaited(studio.write(studio.draft.copyWith(angle: v)));
                  },
                ),
              ),
              SizedBox(width: 44, child: Text('${(_angle ?? draft.angle).round()} °', textAlign: TextAlign.right)),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              placed ? 'Touchez un autre endroit pour déplacer le texte.' : 'Touchez l’objet là où écrire.',
              style: TextStyle(color: placed ? context.colors.onSurfaceVariant : context.colors.primary),
            ),
          ),
        ],
      ),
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
        Navigator.pop(context);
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
        Navigator.pop(context);
        unawaited(run());
      },
    );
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
            Navigator.pop(context);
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
        action(Icons.call_split, 'Séparer en objets', 'Pour les morceaux qui ne se touchent pas', () => studio.edit('split.objects', {'object': object.id})),
        action(Icons.account_tree_outlined, 'Séparer en parties', 'Un filament par partie', () => studio.edit('split.parts', {'object': object.id})),
        action(Icons.merge, 'Assembler', 'En un seul objet', () => studio.edit('merge', studio.targetObjects), enabled: objects.length > 1),
        if (object.instances.length > 1)
          action(
            Icons.copy_all_outlined,
            'Rendre les copies indépendantes',
            'Pour les régler chacune à part',
            () => studio.edit('separate', {'object': object.id}),
          ),
        action(
          Icons.compress,
          'Alléger',
          '${formatNumber(triangles / 1000, triangles < 10000 ? 1 : 0)} k triangles, en garder la moitié',
          () => studio.edit('simplify', {...studio.targetObjects, 'keep': .5}),
        ),
        action(
          Icons.build_outlined,
          'Réparer',
          holes == 0 ? 'Aucun trou trouvé' : '$holes bords ouverts',
          () => studio.edit('repair', studio.targetObjects),
          enabled: holes > 0,
        ),
        ListTile(
          leading: const Icon(Icons.ios_share),
          title: const Text('Exporter en STL'),
          onTap: () async {
            Navigator.pop(context);
            await exportFile(studio, 'export.stl', 'stl', object.name, studio.targetObjects);
          },
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

const _partTypes = {
  'part': (Icons.widgets_outlined, 'Partie'),
  'negative': (Icons.remove_circle_outline, 'Volume retiré'),
  'modifier': (Icons.tune, 'Zone de réglages'),
  'blocker': (Icons.block, 'Sans support'),
  'enforcer': (Icons.foundation, 'Avec support'),
};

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
              trailing: PopupMenuButton<(String, String)>(
                tooltip: 'Ajouter',
                icon: const Icon(Icons.add),
                onSelected: (choice) =>
                    studio.edit('shape.add', {'object': item.id, 'type': choice.$1, 'shape': choice.$2, 'size': 10, 'name': _partTypes[choice.$1]!.$2}),
                itemBuilder: (_) => [
                  for (final MapEntry(key: type, value: (icon, name)) in _partTypes.entries)
                    for (final (shape, label) in const [('cube', 'cube'), ('cylinder', 'cylindre')])
                      PopupMenuItem(
                        value: (type, shape),
                        child: ListTile(leading: Icon(icon), title: Text('$name ($label)'), contentPadding: EdgeInsets.zero),
                      ),
                ],
              ),
            ),
            for (final volume in item.volumes)
              ListTile(
                leading: Icon(_partTypes[volume.type]!.$1),
                title: Text(volume.name),
                subtitle: Text(
                  [
                    _partTypes[volume.type]!.$2,
                    if (studio.presets.filaments.length > 1 && volume.type == 'part') 'filament ${volume.extruder == 0 ? item.extruder : volume.extruder}',
                    if (volume.painted.isNotEmpty) 'peinte',
                    if (volume.config.keys.any((k) => k != 'extruder')) 'réglages à elle',
                  ].join(' · '),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openSheet<void>(context, _PartSheet(volume: volume.id)),
              ),
            const SectionTitle('Réglages de cet objet'),
            ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Changer pour cet objet seulement'),
              subtitle: Text(_describe(item.config)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openPage<void>(context, _OwnSettings(title: item.name, create: (s) => SettingsModel.object(s, item.id))),
            ),
            ListTile(
              leading: const Icon(Icons.layers_outlined),
              title: const Text('Changer entre deux hauteurs'),
              subtitle: Text(
                item.ranges.isEmpty ? 'Aucune tranche' : [for (final r in item.ranges) '${formatNumber(r.from, 2)} – ${formatNumber(r.to, 2)} mm'].join(', '),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                Navigator.pop(context);
                await studio.select({item.instances.first.id});
                await studio.setTool(Tool.heights);
              },
            ),
          ],
        ),
      ),
    );
  }

  static String _describe(Map<String, String> config) {
    final own = config.keys.where((k) => k != 'extruder').length;
    return own == 0 ? 'Comme le reste du plateau' : '$own réglage${own > 1 ? 's' : ''} modifié${own > 1 ? 's' : ''}';
  }
}

class _OwnSettings extends StatelessWidget {
  const _OwnSettings({required this.title, required this.create});

  final String title;
  final SettingsModel Function(Studio) create;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(child: SettingsHost(create: create)),
  );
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

class _PartSheet extends StatelessWidget {
  const _PartSheet({required this.volume});

  final int volume;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final part = studio.scene.objects.expand((o) => o.volumes).where((v) => v.id == volume).firstOrNull;
    if (part == null) return const SizedBox.shrink();
    void nudge(int axis, double by) => studio.edit('move', {
      'volume': volume,
      'delta': [for (var i = 0; i < 3; i++) i == axis ? by : 0],
    });
    return ListView(
      shrinkWrap: true,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(part.name, style: context.texts.titleMedium),
        ),
        if (part.type == 'part') ...[
          const SectionTitle('Filament'),
          _FilamentRow(selected: part.extruder, onChanged: (n) => studio.edit('extruder', {'volume': volume, 'extruder': n})),
        ],
        const SectionTitle('Rôle'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final MapEntry(key: type, value: (icon, name)) in _partTypes.entries)
                ChoiceChip(
                  avatar: Icon(icon, size: 18),
                  label: Text(name),
                  showCheckmark: false,
                  selected: part.type == type,
                  onSelected: (_) => studio.edit('volume.type', {'volume': volume, 'type': type}),
                ),
            ],
          ),
        ),
        if (part.type != 'part') ...[
          const SectionTitle('Position et taille'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                for (final (i, name) in const ['X', 'Y', 'Z'].indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(visualDensity: VisualDensity.compact, onPressed: () => nudge(i, -1), icon: const Icon(Icons.remove, size: 18)),
                        Text(name),
                        IconButton(visualDensity: VisualDensity.compact, onPressed: () => nudge(i, 1), icon: const Icon(Icons.add, size: 18)),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _PartScale(volume: volume),
          ),
        ],
        if (part.type == 'part' || part.type == 'modifier')
          ListTile(
            leading: const Icon(Icons.tune),
            title: const Text('Réglages de cette zone'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openPage<void>(context, _OwnSettings(title: part.name, create: (s) => SettingsModel.volume(s, volume))),
          ),
        ListTile(
          leading: const Icon(Icons.delete_outline),
          title: const Text('Supprimer'),
          onTap: () {
            Navigator.pop(context);
            studio.edit('delete', {'volume': volume});
          },
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

class _PartScale extends StatefulWidget {
  const _PartScale({required this.volume});

  final int volume;

  @override
  State<_PartScale> createState() => _PartScaleState();
}

class _PartScaleState extends State<_PartScale> {
  double _size = 1;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const Text('Taille'),
      Expanded(
        child: Slider(
          value: _size,
          min: .1,
          max: 10,
          label: '× ${formatNumber(_size)}',
          divisions: 99,
          onChanged: (v) => setState(() => _size = v),
          onChangeEnd: (v) => context.readStudio.edit('scale', {
            'volume': widget.volume,
            'by': [v, v, v],
          }),
        ),
      ),
    ],
  );
}
