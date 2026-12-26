import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../state/settings.dart';
import '../state/studio.dart';
import 'profiles_view.dart';
import 'purge_page.dart';
import 'settings_view.dart';
import 'widgets.dart';

/// One filament of the plate: its colour, its profile, its settings.
class FilamentSheet extends StatelessWidget {
  const FilamentSheet({super.key, required this.slot});

  final int slot;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final slots = studio.presets.filaments;
    if (slot >= slots.length) return const SizedBox.shrink();
    final filament = slots[slot];
    void replace(FilamentSlot next) => studio.setFilaments([...slots]..[slot] = next);
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        ListTile(
          leading: FilamentDot(color: filament.color, label: '${slot + 1}', size: 36),
          title: Text(filament.label, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(filament.dirty ? '${filament.type} · modifié' : filament.type),
          trailing: const Icon(Icons.expand_more),
          onTap: () async {
            final name = await openPage<String>(context, FilamentPresets(current: filament.preset));
            if (name == null || !context.mounted) return;
            if (filament.dirty && await leaveChanges(context, 'filament') == null) return;
            replace(filament.copyWith(preset: name));
          },
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Wrap(
            children: [
              for (final (i, hex) in Studio.swatches.indexed)
                DotButton(
                  name: const ['Blanc', 'Noir', 'Rouge', 'Bleu', 'Vert', 'Jaune', 'Orange', 'Violet', 'Marron', 'Gris'][i],
                  color: parseColor(hex),
                  selected: formatColor(filament.color) == hex,
                  onTap: () => replace(filament.copyWith(color: parseColor(hex))),
                ),
              IconButton.filledTonal(
                tooltip: 'Autre couleur',
                icon: const Icon(Icons.colorize, size: 20),
                onPressed: () async {
                  final color = await showDialog<Color>(
                    context: context,
                    builder: (_) => _ColorDialog(initial: filament.color),
                  );
                  if (color != null) replace(filament.copyWith(color: color));
                },
              ),
            ],
          ),
        ),
        ListTile(
          leading: const Icon(Icons.tune),
          title: const Text('Températures, débit, ventilation…'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            // The engine keeps the changes of one filament at a time, as the desktop does.
            if (!filament.dirty && await leaveChanges(context, 'filament') == null) return;
            if (context.mounted) await openPage<void>(context, FilamentSettingsPage(slot: slot));
          },
        ),
        if (slots.length > 1) ...[
          ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('Purge entre couleurs'),
            subtitle: const Text('Ce que l’imprimante jette à chaque changement'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openPage<void>(context, const PurgePage()),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Retirer ce filament'),
            onTap: () async {
              final instead = await _instead(context);
              if (instead == null || !context.mounted) return;
              closePage(context);
              await studio.edit('filament.remove', {'slot': slot, 'instead': instead});
            },
          ),
        ],
      ],
    );
  }

  /// What prints the objects that had this filament. Null: the user gave up.
  Future<int?> _instead(BuildContext context) async {
    final studio = context.readStudio, slots = studio.presets.filaments;
    final others = [for (var i = 0; i < slots.length; i++) i]..remove(slot);
    if (others.length == 1 || !studio.scene.filamentsInUse.contains(slot + 1)) return others.first;
    return showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Imprimer avec quoi à la place ?'),
        children: [
          for (final i in others)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: FilamentDot(color: slots[i].color, label: '${i + 1}', size: 32),
              title: Text(slots[i].label),
              onTap: () => closePage(context, i),
            ),
        ],
      ),
    );
  }
}

class FilamentSettingsPage extends StatelessWidget {
  const FilamentSettingsPage({super.key, required this.slot});

  final int slot;

  @override
  Widget build(BuildContext context) {
    final filament = context.studio.presets.filaments.elementAtOrNull(slot);
    return Scaffold(
      appBar: AppBar(title: Text(filament?.label ?? '')),
      body: SafeArea(
        child: SettingsHost(
          create: (studio) => SettingsModel(studio, 'filament', slot: slot),
          header: filament?.dirty ?? false ? DirtyActions(type: 'filament', slot: slot) : null,
        ),
      ),
    );
  }
}

/// Creates the settings model once, whatever rebuilds around it.
class SettingsHost extends StatefulWidget {
  const SettingsHost({super.key, required this.create, this.header});

  final SettingsModel Function(Studio studio) create;
  final Widget? header;

  @override
  State<SettingsHost> createState() => _SettingsHostState();
}

class _SettingsHostState extends State<SettingsHost> {
  late final _model = widget.create(context.readStudio);

  @override
  Widget build(BuildContext context) => SettingsView(model: _model, header: widget.header);
}

/// The catalogue of filaments that suit the printer.
class FilamentPresets extends StatefulWidget {
  const FilamentPresets({super.key, required this.current});

  final String current;

  @override
  State<FilamentPresets> createState() => _FilamentPresetsState();
}

class _FilamentPresetsState extends State<FilamentPresets> {
  String _search = '', _type = '';

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final all = studio.presets.filamentPresets;
    final types = {for (final p in all) p.type}.toList()..sort();
    const common = ['PLA', 'PETG', 'ABS', 'ASA', 'TPU'];
    types.sort((a, b) => (common.contains(a) ? common.indexOf(a) : 99).compareTo(common.contains(b) ? common.indexOf(b) : 99));
    final words = _search.toLowerCase().split(' ');
    final shown = [
      for (final p in all)
        if ((_type.isEmpty || p.type == _type) && words.every((w) => '${p.label} ${p.vendor} ${p.type}'.toLowerCase().contains(w))) p,
    ];
    int rank(PresetItem p) => p.user ? 0 : (p.vendor.toLowerCase() == 'elegoo' ? 1 : (p.vendor == 'Generic' ? 2 : 3));
    shown.sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    return Scaffold(
      appBar: AppBar(title: const FitText('Filament', alignment: Alignment.centerLeft)),
      body: SafeArea(
        // The search goes up with the list: the keyboard leaves little room on a phone held sideways.
        child: CustomScrollView(
          slivers: [
            SliverList.list(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: TextField(
                    onChanged: (value) => setState(() => _search = value.trim()),
                    decoration: const InputDecoration(hintText: 'Marque ou matière', prefixIcon: Icon(Icons.search, size: 20)),
                  ),
                ),
                SizedBox(
                  height: 46,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      for (final type in ['', ...types])
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: ChoiceChip(
                            label: Text(type.isEmpty ? 'Tout' : type),
                            showCheckmark: false,
                            selected: _type == type,
                            onSelected: (_) => setState(() => _type = type),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            SliverList.builder(
              itemCount: shown.length,
              itemBuilder: (context, i) {
                final p = shown[i];
                return ListTile(
                  selected: p.name == widget.current,
                  title: Text(p.label),
                  subtitle: Text(p.user ? 'À vous · ${p.type}' : '${p.vendor} · ${p.type}'),
                  trailing: p.name == widget.current ? const Icon(Icons.check) : null,
                  onTap: () => closePage(context, p.name),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorDialog extends StatefulWidget {
  const _ColorDialog({required this.initial});

  final Color initial;

  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  late var _color = HSVColor.fromColor(widget.initial);

  @override
  Widget build(BuildContext context) {
    Widget slider(double value, double max, List<Color> colors, ValueChanged<double> changed) => Stack(
      alignment: Alignment.center,
      children: [
        Container(
          height: 14,
          margin: const EdgeInsets.symmetric(horizontal: 24),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            gradient: LinearGradient(colors: colors),
          ),
        ),
        SliderTheme(
          data: const SliderThemeData(trackHeight: 0, thumbColor: Colors.white),
          child: Slider(value: value, max: max, onChanged: (v) => setState(() => changed(v))),
        ),
      ],
    );
    return AlertDialog(
      title: const Text('Couleur du filament'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              FilamentDot(color: _color.toColor(), size: 52),
              const SizedBox(width: 16),
              Expanded(
                child: NumberField(
                  value: formatColor(_color.toColor()),
                  free: true,
                  onChanged: (text) => setState(() => _color = HSVColor.fromColor(parseColor(text))),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          slider(_color.hue, 360, [for (var h = 0.0; h <= 360; h += 60) HSVColor.fromAHSV(1, h, 1, 1).toColor()], (v) => _color = _color.withHue(v)),
          slider(_color.saturation, 1, [_color.withSaturation(0).toColor(), _color.withSaturation(1).toColor()], (v) => _color = _color.withSaturation(v)),
          slider(_color.value, 1, [Colors.black, _color.withValue(1).toColor()], (v) => _color = _color.withValue(v)),
        ],
      ),
      actions: [
        TextButton(onPressed: () => closePage(context), child: const Text('Annuler')),
        TextButton(onPressed: () => closePage(context, _color.toColor()), child: const Text('Choisir')),
      ],
    );
  }
}
