import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../state/intake.dart';
import '../state/settings.dart';
import '../state/studio.dart';
import 'filaments_view.dart';
import 'place_panels.dart';
import 'shape_sheets.dart';
import 'shapes.dart';
import 'widgets.dart';

/// How each role is shown, and what it does.
extension RoleLook on Role {
  IconData get icon => switch (this) {
    Role.part => Icons.widgets_outlined,
    Role.negative => Icons.remove_circle_outline,
    Role.modifier => Icons.tune,
    Role.blocker => Icons.block,
    Role.enforcer => Icons.foundation,
  };

  String get label => switch (this) {
    Role.part => 'Matière',
    Role.negative => 'Trou',
    Role.modifier => 'Zone de réglages',
    Role.blocker => 'Sans support',
    Role.enforcer => 'Avec supports',
  };

  String get help => switch (this) {
    Role.part => 'S’ajoute à l’objet, avec son propre filament si vous voulez.',
    Role.negative => 'Cette forme est retirée de l’objet.',
    Role.modifier => 'D’autres parois, un autre remplissage… seulement dans cette forme.',
    Role.blocker => 'Rien ne sera soutenu dans cette forme.',
    Role.enforcer => 'Ce qui dépasse dans cette forme sera soutenu.',
  };

  /// Changes how the object is printed where it is, so has settings of its own.
  bool get hasSettings => this == Role.part || this == Role.modifier;
}

/// The settings of one object, part or range.
class OwnSettings extends StatelessWidget {
  const OwnSettings({super.key, required this.title, required this.create});

  final String title;
  final SettingsModel Function(Studio) create;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(child: SettingsHost(create: create)),
  );
}

/// The parts of the selected object, and what can be done with the one in hand.
class PartBar extends StatelessWidget {
  const PartBar({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final part = studio.part, object = part == null ? null : studio.scene.objectWith(part.id);
    if (part == null || object == null) return const SizedBox.shrink();
    final last = part.role == Role.part && object.solids.length == 1;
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
        Padding(
          padding: const EdgeInsets.only(top: 4, right: 4),
          child: Row(
            children: [
              if (studio.presets.filaments.length > 1 && part.role.hasSettings) _PartFilament(part: part, object: object),
              Expanded(
                child: _PartChips(object: object, part: part),
              ),
              IconButton(
                tooltip: last ? 'La seule matière de l’objet ne peut pas être supprimée' : 'Supprimer la partie',
                icon: const Icon(Icons.delete_outline),
                onPressed: last ? null : () => studio.edit('delete', studio.target),
              ),
              IconButton(tooltip: 'Revenir à l’objet', icon: const Icon(Icons.close), onPressed: () => studio.select(studio.selection)),
            ],
          ),
        ),
        switch (studio.tool) {
          Tool.move => const MovePanel(),
          Tool.rotate => const RotatePanel(),
          Tool.scale => const ScalePanel(),
          _ => Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text(
              '${part.role.label} · ${part.size.map((v) => formatNumber(v)).join(' × ')} mm',
              style: TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant),
            ),
          ),
        },
        ToolRow(
          tools: [
            tool(Tool.move, Icons.open_with, 'Déplacer'),
            tool(Tool.rotate, Icons.rotate_90_degrees_cw_outlined, 'Tourner'),
            tool(Tool.scale, Icons.aspect_ratio, 'Échelle'),
            ToolButton(
              icon: part.role.icon,
              label: 'Rôle',
              onTap: () => openSheet<void>(context, RoleSheet(part: part, last: last)),
            ),
            if (part.role.hasSettings)
              ToolButton(
                icon: Icons.tune,
                label: 'Réglages',
                onTap: () => openPage<void>(context, OwnSettings(title: part.name, create: (s) => SettingsModel.volume(s, part.id))),
              ),
          ],
          more: ToolButton(
            icon: Icons.more_horiz,
            label: 'Plus',
            onTap: () => openSheet<void>(context, _MorePart(part: part, object: object)),
          ),
        ),
      ],
    );
  }
}

class _PartChips extends StatefulWidget {
  const _PartChips({required this.object, required this.part});

  final SceneObject object;
  final SceneVolume part;

  @override
  State<_PartChips> createState() => _PartChipsState();
}

class _PartChipsState extends State<_PartChips> {
  final _chosen = GlobalKey();

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(_PartChips old) {
    super.didUpdateWidget(old);
    if (old.part.id != widget.part.id) _reveal();
  }

  /// The part may have been chosen on the plate, or be new.
  void _reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_chosen.currentContext case final chip?) unawaited(Scrollable.ensureVisible(chip, alignment: .5, duration: const Duration(milliseconds: 200)));
  });

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    return FadedRow(
      child: Row(
        spacing: 8,
        children: [
          const SizedBox(width: 2),
          for (final part in widget.object.volumes)
            ChoiceChip(
              key: part.id == widget.part.id ? _chosen : null,
              avatar: Icon(part.role.icon, size: 18),
              label: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Text(part.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              showCheckmark: false,
              selected: part.id == widget.part.id,
              onSelected: (_) => studio.selectPart(part.id),
            ),
          ActionChip(
            avatar: const Icon(Icons.add, size: 18),
            label: const Text('Ajouter'),
            onPressed: () => openSheet<void>(context, AddPartSheet(object: widget.object.id), height: .8),
          ),
        ],
      ),
    );
  }
}

/// The filament of a part: that of its object, or its own.
class _PartFilament extends StatelessWidget {
  const _PartFilament({required this.part, required this.object});

  final SceneVolume part;
  final SceneObject object;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final slots = studio.presets.filaments;
    final own = part.filament, shown = own == 0 ? object.extruder : own;
    Color color(int n) => slots.elementAtOrNull(n - 1)?.color ?? Colors.grey;
    PopupMenuItem<int> item(int n, String text) => PopupMenuItem(
      value: n,
      child: Row(
        children: [
          FilamentDot(color: color(n == 0 ? object.extruder : n), label: n == 0 ? '' : '$n'),
          const SizedBox(width: 12),
          Flexible(child: Text(text)),
        ],
      ),
    );
    return PopupMenuButton<int>(
      tooltip: 'Filament de la partie',
      initialValue: own,
      onSelected: (n) => studio.edit('extruder', {'volume': part.id, 'extruder': n}),
      itemBuilder: (_) => [item(0, 'Comme l’objet'), for (final (i, f) in slots.indexed) item(i + 1, f.label.replaceFirst('Elegoo ', ''))],
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: FilamentDot(color: color(shown), label: own == 0 ? '' : '$own', size: 32),
      ),
    );
  }
}

/// A shape to add to an object, and what for.
class AddPartSheet extends StatefulWidget {
  const AddPartSheet({super.key, required this.object});

  final int object;

  @override
  State<AddPartSheet> createState() => _AddPartSheetState();
}

class _AddPartSheetState extends State<AddPartSheet> {
  Role _role = Role.negative;

  /// "Trou", then "Trou 2".
  static String _named(SceneObject object, String name) {
    final taken = {for (final v in object.volumes) v.name};
    var next = name;
    for (var i = 2; taken.contains(next); i++) {
      next = '$name $i';
    }
    return next;
  }

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final object = studio.scene.objects.where((o) => o.id == widget.object).firstOrNull;
    if (object == null) return const SizedBox.shrink();
    return ListView(
      shrinkWrap: true,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: Text('Ajouter à ${object.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: context.texts.titleLarge),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            children: [
              for (final role in const [Role.negative, Role.part, Role.modifier, Role.blocker, Role.enforcer])
                ChoiceChip(
                  avatar: Icon(role.icon, size: 18),
                  label: Text(role.label),
                  showCheckmark: false,
                  selected: _role == role,
                  onSelected: (_) => setState(() => _role = role),
                ),
            ],
          ),
        ),
        PanelText(_role.help),
        const SizedBox(height: 8),
        ShapeGrid(
          onShape: (shape, name) {
            Navigator.pop(context);
            unawaited(studio.addPart(object, _role, _named(object, _role == Role.part ? name : _role.label), shape: shape));
          },
        ),
        ListTile(
          leading: const Icon(Icons.file_open_outlined),
          title: const Text('La forme d’un fichier'),
          subtitle: const Text(modelFormats),
          onTap: () {
            Navigator.pop(context);
            unawaited(studio.addPartFile(object, _role));
          },
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

/// What a part is for.
class RoleSheet extends StatelessWidget {
  const RoleSheet({super.key, required this.part, required this.last});

  final SceneVolume part;

  /// The only solid one: it has to stay so.
  final bool last;

  @override
  Widget build(BuildContext context) => ListView(
    shrinkWrap: true,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Text('Rôle de ${part.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: context.texts.titleLarge),
      ),
      for (final role in Role.values)
        ListTile(
          leading: Icon(role.icon),
          title: Text(role.label),
          subtitle: Text(role.help),
          trailing: role == part.role ? Icon(Icons.check, color: context.colors.primary) : null,
          enabled: !last || role == Role.part,
          onTap: () {
            Navigator.pop(context);
            if (role != part.role) unawaited(context.readStudio.edit('volume.type', {'volume': part.id, 'type': role.name}));
          },
        ),
      if (last) const PanelText('C’est la seule matière de l’objet : elle le reste.'),
      const SizedBox(height: 12),
    ],
  );
}

class _MorePart extends StatelessWidget {
  const _MorePart({required this.part, required this.object});

  final SceneVolume part;
  final SceneObject object;

  @override
  Widget build(BuildContext context) {
    final studio = context.readStudio;
    final solid = part.role == Role.part, others = object.solids.where((v) => v.id != part.id).toList();
    final target = {'volume': part.id};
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
    return ListView(
      shrinkWrap: true,
      children: [
        ListTile(
          leading: const Icon(Icons.edit_outlined),
          title: const Text('Renommer'),
          onTap: () async {
            final name = await askText(context, 'Nom de la partie', initial: part.name, action: 'Renommer');
            if (!context.mounted) return;
            Navigator.pop(context);
            if (name != null && name.trim().isNotEmpty) await studio.edit('rename', {...target, 'name': name.trim()});
          },
        ),
        if (solid && others.isNotEmpty)
          ListTile(
            leading: const Icon(Icons.join_full),
            title: const Text('Combiner avec une autre partie'),
            subtitle: const Text('Réunir, soustraire, ou garder ce qu’elles ont en commun'),
            onTap: () {
              Navigator.pop(context);
              unawaited(
                openSheet<void>(
                  context,
                  CombineSheet(first: (id: part.id, name: part.name), others: [for (final v in others) (id: v.id, name: v.name)]),
                  height: .8,
                ),
              );
            },
          ),
        action(Icons.swap_horiz, 'Remplacer par un fichier', 'Même place, mêmes réglages', () => studio.replacePart(part.id)),
        if (solid)
          action(Icons.account_tree_outlined, 'Séparer en parties', 'Pour les morceaux qui ne se touchent pas', () => studio.edit('split.parts', target)),
        action(Icons.blur_on, 'Lisser', 'Arrondit les facettes, avec quatre fois plus de triangles', () => studio.edit('smooth', target)),
        ListTile(
          leading: const Icon(Icons.compress),
          title: const Text('Alléger'),
          subtitle: Text(countTriangles(part.triangles)),
          onTap: () {
            Navigator.pop(context);
            unawaited(openSheet<void>(context, SimplifySheet(target: target, triangles: part.triangles)));
          },
        ),
        if (part.openEdges > 0) action(Icons.build_outlined, 'Réparer', '${part.openEdges} bords ouverts', () => studio.edit('repair', target)),
        const SizedBox(height: 12),
      ],
    );
  }
}
