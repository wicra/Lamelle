import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../state/printers.dart';
import '../state/studio.dart';
import 'logo.dart';
import 'send_all.dart';
import 'widgets.dart';

Future<void> openPlates(BuildContext context) {
  ScaffoldMessenger.of(context).clearSnackBars();
  return openSheet<void>(context, const PlatesSheet(), height: .86);
}

/// Which plate is on the screen, and the way to the others.
class PlateSwitch extends StatelessWidget {
  const PlateSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio, plates = studio.plates, here = studio.scene.plate;
    final free = !studio.slicing && studio.painting == null;
    Widget step(int to, IconData icon, String name) =>
        IconButton(tooltip: name, onPressed: free && to >= 0 && to < plates.all.length ? () => plates.show(to) : null, icon: Icon(icon));
    final name = plates.all[here].name;
    return Panel(
      radius: 14,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          step(here - 1, Icons.chevron_left, 'Plateau précédent'),
          Flexible(
            child: Tooltip(
              message: 'Tous les plateaux',
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: free ? () => openPlates(context) : null,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          name.isEmpty ? 'Plateau' : name,
                          semanticsLabel: 'Tous les plateaux : ${name.isEmpty ? 'plateau' : name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(' ${here + 1}/${plates.all.length}', maxLines: 1, style: TextStyle(color: context.colors.onSurfaceVariant)),
                    ],
                  ),
                ),
              ),
            ),
          ),
          step(here + 1, Icons.chevron_right, 'Plateau suivant'),
        ],
      ),
    );
  }
}

/// Draws the plates each time they change.
mixin _Pictures<T extends StatefulWidget> on State<T> {
  late final Studio _studio = context.readStudio;
  Map<int, File?> _pictures = const {};
  Scene? _drawn;

  @override
  void initState() {
    super.initState();
    _studio.addListener(_look);
    unawaited(Future.microtask(_look));
  }

  @override
  void dispose() {
    _studio.removeListener(_look);
    super.dispose();
  }

  Future<void> _look() async {
    // Slicing changes nothing to how they look, and the engine has better to do.
    if (!mounted || _studio.slicing || identical(_studio.scene, _drawn)) return;
    final scene = _drawn = _studio.scene;
    try {
      final files = await _studio.plates.pictures();
      if (mounted && identical(scene, _drawn)) setState(() => _pictures = {for (final (i, plate) in scene.plates.indexed) plate.id: files.elementAtOrNull(i)});
    } on EngineException catch (e) {
      debugPrint('No picture of the plates: $e');
    }
  }
}

SliverGridDelegate _grid(BuildContext context) => SliverGridDelegateWithMaxCrossAxisExtent(
  maxCrossAxisExtent: 210,
  mainAxisSpacing: 10,
  crossAxisSpacing: 10,
  mainAxisExtent: 124 + MediaQuery.textScalerOf(context).scale(44),
);

/// Every plate of the project: go to one, arrange them, slice them all.
class PlatesSheet extends StatefulWidget {
  const PlatesSheet({super.key});

  @override
  State<PlatesSheet> createState() => _PlatesSheetState();
}

class _PlatesSheetState extends State<PlatesSheet> with _Pictures {
  /// The one just taken away, which can come back.
  String? _deleted;

  Future<void> _delete(int index) async {
    final plates = _studio.plates, name = plates.nameOf(index), empty = plates.all[index].isEmpty;
    if (await plates.delete(index) && mounted) setState(() => _deleted = empty ? null : name);
  }

  Future<void> _menu(int index, String choice) async {
    final plates = _studio.plates, plate = plates.all[index];
    setState(() => _deleted = null);
    switch (choice) {
      case 'rename':
        final name = await askText(context, 'Nom du plateau', initial: plate.name);
        if (name != null) await plates.rename(index, name);
      case 'settings':
        await openSheet<void>(context, PlateSettings(id: plate.id), height: .8);
      case 'duplicate':
        await plates.duplicate(index);
      case 'lock':
        await plates.lock(index, locked: !plate.locked);
      case 'before':
        await plates.order(index, index - 1);
      case 'after':
        await plates.order(index, index + 1);
      case 'delete':
        await _delete(index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final studio = context.studio, plates = studio.plates;
    final filled = plates.filled.toList(), waiting = plates.waiting.length;
    final time = filled.fold(Duration.zero, (sum, p) => sum + (p.sliced?.time ?? Duration.zero));
    final grams = filled.fold(0.0, (sum, p) => sum + (p.sliced?.grams ?? 0));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: CustomScrollView(
            shrinkWrap: true,
            slivers: [
              // The title goes up with the plates: the keyboard, when one is renamed, leaves little room.
              SliverList.list(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 8, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Plateaux', style: context.texts.titleLarge),
                              Text(
                                filled.isNotEmpty && waiting == 0
                                    ? '${formatDuration(time)} · ${formatNumber(grams, grams < 10 ? 1 : 0)} g en tout'
                                    : 'Un plateau par impression, tous dans le même projet.',
                                style: TextStyle(color: context.colors.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        if (plates.several)
                          TextButton.icon(
                            onPressed: studio.slicing ? null : plates.arrange,
                            icon: const Icon(Icons.grid_view, size: 18),
                            label: const Text('Tout répartir'),
                          ),
                      ],
                    ),
                  ),
                  if (_deleted case final String name)
                    Advice(
                      text: '« $name » est supprimé.',
                      kind: AdviceKind.note,
                      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      action: 'Annuler',
                      onAction: () async {
                        setState(() => _deleted = null);
                        await studio.undo();
                      },
                    ),
                ],
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
                sliver: SliverGrid.list(
                  gridDelegate: _grid(context),
                  children: [
                    for (final (i, plate) in plates.all.indexed)
                      _PlateCard(
                        key: ValueKey(plate.id),
                        index: i,
                        picture: _pictures[plate.id],
                        onTap: studio.slicing
                            ? null
                            : () {
                                closePage(context);
                                plates.show(i);
                              },
                        onMenu: studio.slicing ? null : (choice) => _menu(i, choice),
                      ),
                    if (!studio.slicing) _NewPlate(text: 'Ajouter un plateau', onTap: plates.add),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (studio.slicing)
          const SlicingProgress()
        else if (filled.length > 1 && waiting > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: FilledButton.icon(
              onPressed: studio.busy ? null : studio.sliceAll,
              icon: const Icon(Icons.layers),
              label: Text(waiting == filled.length ? 'Tout découper' : 'Découper le reste'),
            ),
          )
        else if (filled.length > 1 && studio.linkedPrinter != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: FilledButton.icon(
              onPressed: studio.busy
                  ? null
                  : () {
                      closePage(context);
                      openSheet<void>(context, const SendAllSheet());
                    },
              icon: const Icon(Icons.upload),
              label: const Text('Tout envoyer à l’imprimante'),
            ),
          ),
      ],
    );
  }
}

/// Where the selection goes: the number of a plate, or -1 for a new one.
class PlateDestination extends StatefulWidget {
  const PlateDestination({super.key});

  @override
  State<PlateDestination> createState() => _PlateDestinationState();
}

class _PlateDestinationState extends State<PlateDestination> with _Pictures {
  @override
  Widget build(BuildContext context) {
    final studio = context.studio, count = studio.selection.length;
    return CustomScrollView(
      shrinkWrap: true,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          sliver: SliverToBoxAdapter(child: Text(count > 1 ? 'Déplacer ces $count objets vers' : 'Déplacer cet objet vers', style: context.texts.titleLarge)),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
          sliver: SliverGrid.list(
            gridDelegate: _grid(context),
            children: [
              for (final (i, plate) in studio.plates.all.indexed)
                if (i != studio.scene.plate && plate.file == null) _PlateCard(index: i, picture: _pictures[plate.id], onTap: () => closePage(context, i)),
              _NewPlate(text: 'Un nouveau plateau', onTap: () => closePage(context, -1)),
            ],
          ),
        ),
      ],
    );
  }
}

class _PlateCard extends StatelessWidget {
  const _PlateCard({super.key, required this.index, required this.picture, required this.onTap, this.onMenu});

  final int index;
  final File? picture;
  final VoidCallback? onTap;
  final ValueChanged<String>? onMenu;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio, plates = studio.plates, plate = plates.all[index];
    final here = index == studio.scene.plate, working = here && studio.slicing;
    final quiet = context.colors.onSurfaceVariant;
    final fresh = plate.sliced?.fresh ?? false;
    final state = working
        ? 'Découpe : ${studio.percent} %'
        : plate.isEmpty
        ? 'Vide'
        : fresh
        ? '${formatDuration(plate.sliced!.time)} · ${formatNumber(plate.sliced!.grams, plate.sliced!.grams < 10 ? 1 : 0)} g'
        : '${plate.objects} objet${plate.objects > 1 ? 's' : ''}${plate.sliced != null ? ' · à redécouper' : ''}';
    PopupMenuItem<String> item(String value, IconData icon, String text) => PopupMenuItem(
      value: value,
      child: Row(
        children: [
          Icon(icon, size: 21),
          const SizedBox(width: 14),
          Flexible(child: Text(text)),
        ],
      ),
    );
    return Semantics(
      selected: here,
      child: Material(
        color: context.colors.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: here ? BorderSide(color: context.colors.primary, width: 2) : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: picture == null
                          ? Icon(Icons.crop_square, size: 40, color: context.colors.outlineVariant)
                          : Image.file(
                              picture!,
                              cacheWidth: 400,
                              gaplessPlayback: true,
                              excludeFromSemantics: true,
                              errorBuilder: (_, _, _) => Icon(Icons.view_in_ar, size: 40, color: quiet),
                            ),
                    ),
                  ),
                  if (working) LinearProgressIndicator(value: studio.percent / 100, minHeight: 3),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 10, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                plates.nameOf(index),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (plate.config.isNotEmpty) Icon(Icons.tune, size: 16, color: quiet, semanticLabel: 'a ses propres réglages'),
                            if (plate.locked)
                              Padding(
                                padding: const EdgeInsets.only(left: 4),
                                child: Icon(Icons.lock_outline, size: 16, color: quiet, semanticLabel: 'verrouillé'),
                              ),
                          ],
                        ),
                        Row(
                          children: [
                            if (fresh && !working)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: plate.file != null
                                    ? Icon(Icons.description_outlined, size: 14, color: quiet, semanticLabel: 'G-code')
                                    : Icon(Icons.check_circle, size: 14, color: context.colors.tertiary, semanticLabel: 'découpé'),
                              ),
                            Expanded(
                              child: Text(
                                state,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12.5, color: quiet),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (onMenu != null)
                Positioned(
                  top: 0,
                  right: 0,
                  child: PopupMenuButton<String>(
                    tooltip: 'Actions sur ${plates.nameOf(index)}',
                    onSelected: onMenu,
                    itemBuilder: (_) => [
                      item('rename', Icons.edit_outlined, 'Renommer'),
                      // A G-code is as it was made.
                      if (plate.file == null) item('settings', Icons.tune, 'Réglages du plateau'),
                      item('duplicate', Icons.copy_all_outlined, 'Dupliquer'),
                      if (plate.file == null) item('lock', plate.locked ? Icons.lock_open : Icons.lock_outline, plate.locked ? 'Déverrouiller' : 'Verrouiller'),
                      if (index > 0) item('before', Icons.arrow_back, 'Placer avant'),
                      if (index < plates.all.length - 1) item('after', Icons.arrow_forward, 'Placer après'),
                      if (plates.several || !plate.isEmpty) item('delete', Icons.delete_outline, plates.several ? 'Supprimer' : 'Vider'),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NewPlate extends StatelessWidget {
  const _NewPlate({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    style: OutlinedButton.styleFrom(
      side: BorderSide(color: context.colors.outlineVariant),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    onPressed: onTap,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.add, size: 28),
        const SizedBox(height: 6),
        Text(text, textAlign: TextAlign.center),
      ],
    ),
  );
}

/// How far the slicing is, and the way to stop it.
class SlicingProgress extends StatelessWidget {
  const SlicingProgress({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final step = studio.reading ?? (studio.step.isEmpty ? 'Préparation' : studio.step);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      child: Row(
        children: [
          LivingLogo(size: 52, value: studio.progress),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${(studio.progress * 100).floor()} %', style: context.texts.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
                Text(
                  switch (studio.series) {
                    (:final at, :final of) when of > 1 => '${studio.reading == null ? 'Plateau' : 'Fichier'} $at sur $of · $step',
                    _ => step,
                  },
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: context.colors.onSurfaceVariant),
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: studio.progress, minHeight: 6, borderRadius: BorderRadius.circular(3)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(onPressed: studio.cancelSlicing, child: const Text('Annuler')),
        ],
      ),
    );
  }
}

/// What a plate does not share with the others.
class PlateSettings extends StatelessWidget {
  const PlateSettings({super.key, required this.id});

  /// See [PlateInfo.id].
  final int id;

  /// As far as any print goes.
  static const _lastLayer = 9999;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio, plates = studio.plates;
    final index = plates.all.indexWhere((p) => p.id == id);
    if (index < 0) return const SizedBox.shrink();
    final plate = plates.all[index], filaments = studio.presets.filaments.length;
    Widget choice(String title, String key, List<(String, String)> values) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final (value, label) in [('', 'Comme le projet'), ...values])
                ChoiceChip(
                  label: Text(label),
                  showCheckmark: false,
                  selected: (plate.config[key] ?? '') == value,
                  onSelected: (_) => plates.set(index, key, value.isEmpty ? null : value),
                ),
            ],
          ),
        ],
      ),
    );
    final first = plate.firstLayerOrder, others = plate.otherLayersOrder;
    final usual = [for (var i = 1; i <= filaments; i++) i];
    void setOthers(List<LayerOrder> next) => plates.set(index, 'other_layers_print_sequence', [
      for (final o in next) {'from': o.from, 'to': math.max(o.from, o.to), 'order': o.order},
    ]);
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(plates.nameOf(index), style: context.texts.titleLarge),
              Text('Ces réglages ne valent que pour ce plateau.', style: TextStyle(color: context.colors.onSurfaceVariant)),
            ],
          ),
        ),
        choice('Surface posée sur l’imprimante', 'curr_bed_type', [for (final p in studio.presets.plates) (p.value, p.label)]),
        choice('Ordre d’impression', 'print_sequence', const [('by layer', 'Couche par couche'), ('by object', 'Objet par objet')]),
        choice('Mode vase', 'spiral_mode', const [('1', 'Oui'), ('0', 'Non')]),
        if (filaments > 1) ...[
          const SectionTitle('Ordre des filaments'),
          SwitchListTile(
            contentPadding: const EdgeInsets.only(left: 20, right: 12),
            title: const Text('Choisir celui de la première couche'),
            subtitle: const Text('Sinon, celui qui purge le moins'),
            value: first.isNotEmpty,
            onChanged: (on) => plates.set(index, 'first_layer_print_sequence', on ? usual : null),
          ),
          if (first.isNotEmpty) _FilamentOrder(order: first, onChanged: (order) => plates.set(index, 'first_layer_print_sequence', order)),
          for (final (i, o) in others.indexed) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: NumberField(
                      label: 'De la couche',
                      value: '${o.from}',
                      onChanged: (v) => setOthers([...others]..[i] = (from: math.max(2, double.parse(v).round()), to: o.to, order: o.order)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: NumberField(
                      label: 'à la couche',
                      value: '${o.to}',
                      onChanged: (v) => setOthers([...others]..[i] = (from: o.from, to: double.parse(v).round(), order: o.order)),
                    ),
                  ),
                  IconButton(tooltip: 'Retirer ces couches', onPressed: () => setOthers([...others]..removeAt(i)), icon: const Icon(Icons.delete_outline)),
                ],
              ),
            ),
            _FilamentOrder(order: o.order, onChanged: (order) => setOthers([...others]..[i] = (from: o.from, to: o.to, order: order))),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: others.isNotEmpty && others.last.to >= _lastLayer
                    ? null
                    : () => setOthers([...others, (from: others.isEmpty ? 2 : others.last.to + 1, to: _lastLayer, order: usual)]),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Choisir celui des autres couches'),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Filaments to drag in the order they are printed.
class _FilamentOrder extends StatelessWidget {
  const _FilamentOrder({required this.order, required this.onChanged});

  final List<int> order;
  final ValueChanged<List<int>> onChanged;

  @override
  Widget build(BuildContext context) {
    final slots = context.studio.presets.filaments;
    return SizedBox(
      height: 64,
      child: ReorderableListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        buildDefaultDragHandles: false,
        proxyDecorator: (child, _, _) => Material(type: MaterialType.transparency, child: child),
        itemCount: order.length,
        onReorderItem: (from, to) {
          final next = [...order];
          onChanged(next..insert(to, next.removeAt(from)));
        },
        itemBuilder: (context, i) => ReorderableDragStartListener(
          key: ValueKey(order[i]),
          index: i,
          child: Semantics(
            label: 'Filament ${order[i]}, ${i + 1} sur ${order.length}',
            excludeSemantics: true,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  FilamentDot(color: slots.elementAtOrNull(order[i] - 1)?.color ?? Colors.grey, label: '${order[i]}', size: 40),
                  if (i < order.length - 1)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Icon(Icons.chevron_right, size: 16, color: context.colors.onSurfaceVariant),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
