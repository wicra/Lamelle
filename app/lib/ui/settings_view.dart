import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../state/settings.dart';
import '../state/studio.dart';
import 'theme.dart';
import 'widgets.dart';

/// Every setting of a preset, arranged as in the desktop application.
class SettingsView extends StatefulWidget {
  const SettingsView({super.key, required this.model, this.header});

  /// Owned by this view from now on.
  final SettingsModel model;
  final Widget? header;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  SettingsModel get model => widget.model;
  Studio get studio => model.studio;

  int _page = 0;
  String _search = '';
  bool _onlyModified = false;
  String? _preset;

  @override
  void initState() {
    super.initState();
    model.load();
    studio.addListener(_studioChanged);
  }

  /// Another profile chosen elsewhere brings other values.
  void _studioChanged() {
    final preset =
        '${studio.presets.printer}|${studio.presets.print}|${studio.presets.filaments.map((f) => f.preset).join('|')}|'
        '${studio.presets.printDirty}|${studio.presets.printerDirty}';
    final changed = _preset != null && _preset != preset;
    _preset = preset; // before reloading, which tells the studio, which calls this again
    if (changed) model.reload();
  }

  @override
  void dispose() {
    studio.removeListener(_studioChanged);
    model.dispose();
    super.dispose();
  }

  Future<bool?> _ask(String question) => confirm(context, question);

  bool _shown(OptionLine line) {
    final keys = line.keys.where((k) => model.definitions.containsKey(k) && !model.config!.hidden.contains(k));
    if (keys.isEmpty) return false;
    if (_onlyModified) return keys.any(model.modified);
    if (_search.isNotEmpty) {
      return keys.any((k) {
        final d = model.definitions[k]!;
        return _plain('${line.label} ${d.label} $k').contains(_plain(_search));
      });
    }
    // What was modified is never out of sight.
    return keys.any((k) => model.definitions[k]!.level <= studio.level || model.modified(k));
  }

  static String _plain(String text) {
    const from = 'àâäçéèêëîïôöùûüÿ', to = 'aaaceeeeiioouuuy';
    return String.fromCharCodes([for (final c in text.toLowerCase().runes) from.runes.contains(c) ? to.codeUnitAt(from.indexOf(String.fromCharCode(c))) : c]);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([model, studio]),
    builder: (context, _) {
      if (model.config == null) {
        return const Center(
          child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()),
        );
      }
      final everywhere = _search.isNotEmpty || _onlyModified;
      final pages = [
        for (final page in model.pages)
          if (page.groups.any((g) => g.lines.any(_shown))) page,
      ];
      final page = pages.isEmpty ? 0 : _page.clamp(0, pages.length - 1);
      final shown = everywhere || pages.isEmpty ? pages : [pages[page]];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?widget.header,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (value) => setState(() => _search = value.trim()),
                    decoration: const InputDecoration(hintText: 'Chercher un réglage', prefixIcon: Icon(Icons.search, size: 20)),
                  ),
                ),
                IconButton(
                  tooltip: 'Seulement ce qui est modifié',
                  isSelected: _onlyModified,
                  onPressed: () => setState(() => _onlyModified = !_onlyModified),
                  icon: const Icon(Icons.edit_note),
                  selectedIcon: Icon(Icons.edit_note, color: context.colors.primary),
                ),
                PopupMenuButton<int>(
                  tooltip: 'Niveau de détail',
                  icon: const Icon(Icons.tune),
                  initialValue: studio.level,
                  onSelected: (level) => studio.setPref('level', level),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 0, child: Text('Essentiel')),
                    PopupMenuItem(value: 1, child: Text('Avancé')),
                    PopupMenuItem(value: 2, child: Text('Expert')),
                  ],
                ),
              ],
            ),
          ),
          if (!everywhere && pages.length > 1)
            SizedBox(
              height: 46,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final (i, p) in pages.indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ChoiceChip(label: Text(p.title), selected: i == page, showCheckmark: false, onSelected: (_) => setState(() => _page = i)),
                    ),
                ],
              ),
            ),
          Expanded(
            child: ListView(
              key: ValueKey((page, everywhere)),
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(_onlyModified ? 'Rien n’a été modifié.' : 'Aucun réglage ne correspond.', textAlign: TextAlign.center),
                  ),
                for (final p in shown)
                  for (final group in p.groups)
                    if (group.lines.any(_shown)) ...[
                      SectionTitle(everywhere && group.title != p.title ? '${p.title} › ${group.title}' : group.title),
                      for (final line in group.lines)
                        if (_shown(line)) _LineView(key: ValueKey(line.keys.first), model: model, line: line, ask: _ask),
                    ],
              ],
            ),
          ),
        ],
      );
    },
  );
}

class _LineView extends StatelessWidget {
  const _LineView({super.key, required this.model, required this.line, required this.ask});

  final SettingsModel model;
  final OptionLine line;
  final Ask ask;

  @override
  Widget build(BuildContext context) {
    final keys = [
      for (final key in line.keys)
        if (model.definitions.containsKey(key) && !model.config!.hidden.contains(key)) key,
    ];
    final first = model.definitions[keys.first]!;
    final title = line.label.isNotEmpty ? line.label : (first.label.isEmpty ? first.key : first.label);
    final modified = keys.where(model.modified).toList();
    final enabled = keys.any((k) => !model.config!.disabled.contains(k));
    final wide = keys.length == 1 && (first.multiline || first.type == 'string');

    final label = InkWell(
      onTap: () => _explain(context, title, keys),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 14.5,
            color: !enabled
                ? context.colors.onSurface.withValues(alpha: .4)
                : modified.isNotEmpty
                ? context.colors.primary
                : context.colors.onSurface,
          ),
        ),
      ),
    );
    final reset = modified.isEmpty
        ? const SizedBox(width: 12)
        : IconButton(
            tooltip: 'Revenir à la valeur enregistrée',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.undo, size: 19),
            onPressed: () async {
              for (final key in modified) {
                await model.set(key, null, ask);
              }
            },
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
      child: keys.length == 1
          ? wide
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(child: label),
                          reset,
                        ],
                      ),
                      Padding(padding: const EdgeInsets.only(right: 12, bottom: 6), child: _editor(context, keys.first, null)),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(child: label),
                      const SizedBox(width: 12),
                      _editor(context, keys.first, 132),
                      reset,
                    ],
                  )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: label),
                    reset,
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 12, bottom: 6),
                  child: Row(
                    children: [
                      for (final (i, key) in keys.indexed) ...[
                        if (i > 0) const SizedBox(width: 8),
                        Expanded(child: _editor(context, key, null, label: model.definitions[key]!.label)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _editor(BuildContext context, String key, double? width, {String? label}) {
    final definition = model.definitions[key]!;
    final value = model.text(key);
    final enabled = !model.config!.disabled.contains(key);
    void set(Object value) => model.set(key, value, ask);
    if (definition.type == 'bool') {
      final control = Switch(value: value == '1', onChanged: enabled ? (on) => set(on) : null);
      return label == null
          ? control
          : Row(
              children: [
                Flexible(child: Text(label)),
                control,
              ],
            );
    }
    if (definition.choices.isNotEmpty && definition.type == 'enum') {
      return SizedBox(
        width: width == null ? null : 176,
        child: _Choice(label: label, value: value, choices: definition.choices, onChanged: enabled ? set : null),
      );
    }
    if (definition.multiline) {
      return OutlinedButton(
        onPressed: () async {
          final text = await askText(context, definition.label, initial: value.replaceAll(r'\n', '\n'), lines: 6);
          if (text != null && text != value) set(text);
        },
        child: Text(
          value.trim().isEmpty ? 'Vide' : value.trim().split(RegExp(r'\n|\\n')).first,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
        ),
      );
    }
    final number = const ['float', 'int', 'percent'].contains(definition.type);
    return NumberField(
      value: definition.type == 'percent' ? value.replaceFirst('%', '') : value,
      onChanged: set,
      label: label,
      unit: definition.unit,
      enabled: enabled,
      width: width,
      free: !number,
    );
  }

  void _explain(BuildContext context, String title, List<String> keys) => openSheet<void>(
    context,
    ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        Text(title, style: context.texts.titleLarge),
        if (line.help.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(line.help)),
        for (final key in keys) ...[
          const SizedBox(height: 14),
          if (keys.length > 1) Text(model.definitions[key]!.label, style: context.texts.titleSmall),
          Text(model.definitions[key]!.help.isEmpty ? 'Pas d’explication pour ce réglage.' : model.definitions[key]!.help),
          const SizedBox(height: 6),
          Text(
            key,
            style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: context.colors.onSurfaceVariant),
          ),
        ],
      ],
    ),
  );
}

class _Choice extends StatelessWidget {
  const _Choice({required this.value, required this.choices, required this.onChanged, this.label});

  final String value;
  final String? label;
  final List<({String value, String label})> choices;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final current = choices.where((c) => c.value == value).firstOrNull?.label ?? value;
    return PopupMenuButton<String>(
      enabled: onChanged != null,
      initialValue: value,
      onSelected: onChanged,
      tooltip: '',
      itemBuilder: (_) => [for (final c in choices) PopupMenuItem(value: c.value, child: Text(c.label))],
      child: InputDecorator(
        decoration: InputDecoration(labelText: label, enabled: onChanged != null, contentPadding: const EdgeInsets.fromLTRB(12, 9, 6, 9)),
        child: Row(
          children: [
            Expanded(
              child: Text(
                current,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: onChanged == null ? Theme.of(context).disabledColor : null),
              ),
            ),
            const Icon(Icons.arrow_drop_down, size: 20),
          ],
        ),
      ),
    );
  }
}

/// Header with the choice of the print profile, and what to do with the changes.
class PrintProfileHeader extends StatelessWidget {
  const PrintProfileHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final presets = context.studio.presets;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: const Icon(Icons.layers_outlined),
          title: Text(presets.printLabel, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(presets.printDirty ? 'Profil modifié' : 'Profil d’impression'),
          trailing: const Icon(Icons.expand_more),
          onTap: () => openSheet<void>(context, const PrintProfiles()),
        ),
        if (presets.printDirty) const DirtyActions(type: 'print'),
      ],
    );
  }
}

/// Save or give up the changes of a profile.
class DirtyActions extends StatelessWidget {
  const DirtyActions({super.key, required this.type});

  final String type;

  @override
  Widget build(BuildContext context) {
    final studio = context.readStudio;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => studio.discardPreset(type),
              child: const Text('Annuler les modifs', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton.tonal(
              style: compactButton(context),
              onPressed: () async {
                final name = await askText(context, 'Nom du profil', initial: 'Mon profil');
                if (name != null && name.trim().isNotEmpty) await studio.savePreset(type, name.trim());
              },
              child: const Text('Enregistrer sous…', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
      ),
    );
  }
}

class PrintProfiles extends StatelessWidget {
  const PrintProfiles({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final presets = studio.presets;
    return ListView(
      shrinkWrap: true,
      children: [
        for (final p in presets.prints)
          ListTile(
            title: Text(p.label),
            subtitle: Text('Couches de ${formatNumber(p.layerHeight, 2)} mm${p.user ? ' · à vous' : ''}'),
            leading: Icon(
              p.name == presets.print ? Icons.radio_button_checked : Icons.radio_button_off,
              color: p.name == presets.print ? context.colors.primary : null,
            ),
            trailing: p.user
                ? IconButton(
                    tooltip: 'Supprimer',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      if (await confirm(context, 'Supprimer le profil « ${p.label} » ?', yes: 'Supprimer') ?? false) {
                        await studio.deletePreset('print', p.name);
                      }
                    },
                  )
                : null,
            onTap: () {
              studio.choosePrint(p.name);
              Navigator.pop(context);
            },
          ),
      ],
    );
  }
}
