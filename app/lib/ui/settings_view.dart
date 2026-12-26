import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../state/settings.dart';
import '../state/studio.dart';
import 'logo.dart';
import 'quick_settings.dart';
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
  bool _onlyModified = false, _searching = false;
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
        '${studio.presets.printDirty}|${studio.presets.printerDirty}|${studio.scene.shown?.id}|${studio.scene.shown?.config}';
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
    final keys = line.keys.where((k) => _offered(model, k));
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
        return const Waiting();
      }
      final everywhere = _search.isNotEmpty || _onlyModified;
      final pages = [
        for (final (i, page) in model.pages.indexed)
          // The first page of an object repeats what is in the others.
          if (!(i == 0 && model.ofObject && everywhere) && page.groups.any((g) => g.lines.any(_shown))) page,
      ];
      // The first tab gathers what most prints need.
      final quick = QuickSettings.suits(model) ? 1 : 0;
      final tabs = [if (quick == 1) 'Essentiel', for (final p in pages) p.title];
      final page = tabs.isEmpty ? 0 : _page.clamp(0, tabs.length - 1);
      final shown = everywhere || pages.isEmpty
          ? pages
          : page < quick
          ? const <OptionPage>[]
          : [pages[page - quick]];
      return LayoutBuilder(
        builder: (context, box) {
          // With the keyboard, what is typed needs all that is left on a small phone.
          final keyboard = View.of(context).viewInsets.bottom > 0;
          final tight = box.maxHeight < (keyboard ? MediaQuery.textScalerOf(context).scale(210) : 210);
          // On its side, a phone has more width than height.
          final aside = isLowScreen(context);
          final tabBar = SizedBox(
            height: 46,
            child: ListView(
              // The tab in use stays in sight when the keyboard, which takes this line away, closes.
              key: const PageStorageKey('tabs'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final (i, title) in tabs.indexed)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(label: Text(title), selected: i == page, showCheckmark: false, onSelected: (_) => setState(() => _page = i)),
                  ),
              ],
            ),
          );
          final search = Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (on) => setState(() => _searching = on),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      onChanged: (value) => setState(() => _search = value.trim()),
                      decoration: const InputDecoration(hintText: 'Chercher', prefixIcon: Icon(Icons.search, size: 20)),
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
                      PopupMenuItem(value: 0, child: Text('Simple')),
                      PopupMenuItem(value: 1, child: Text('Avancé')),
                      PopupMenuItem(value: 2, child: Text('Expert')),
                    ],
                  ),
                ],
              ),
            ),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.header case final header?) Offstage(offstage: tight, child: header),
              Offstage(
                offstage: tight && !_searching,
                // The field keeps its place, and what is typed in it, when the phone is turned.
                child: Flex(
                  direction: aside ? Axis.horizontal : Axis.vertical,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(flex: aside ? 1 : 0, fit: aside ? FlexFit.tight : FlexFit.loose, child: search),
                    if (!everywhere && !tight && tabs.length > 1 && !(aside && _searching)) aside ? Expanded(child: tabBar) : tabBar,
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  key: ValueKey((page, everywhere)),
                  padding: const EdgeInsets.only(bottom: 24),
                  children: [
                    if (!everywhere && page < quick) QuickSettings(model: model, ask: _ask),
                    if (everywhere && shown.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(_onlyModified ? 'Rien n’a été modifié.' : 'Aucun réglage ne correspond.', textAlign: TextAlign.center),
                      ),
                    for (final p in shown)
                      for (final group in p.groups)
                        if (group.lines.any(_shown)) ...[
                          if (group.title.isNotEmpty) SectionTitle(everywhere && group.title != p.title ? '${p.title} › ${group.title}' : group.title),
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
    },
  );
}

bool _offered(SettingsModel model, String key) => model.definitions.containsKey(key) && !model.config!.hidden.contains(key) && model.offers(key);

class _LineView extends StatelessWidget {
  const _LineView({super.key, required this.model, required this.line, required this.ask});

  final SettingsModel model;
  final OptionLine line;
  final Ask ask;

  @override
  Widget build(BuildContext context) {
    final keys = [
      for (final key in line.keys)
        if (_offered(model, key)) key,
    ];
    final first = model.definitions[keys.first]!;
    final title = line.label.isNotEmpty ? line.label : (first.label.isEmpty ? first.key : first.label);
    final modified = keys.where(model.modified).toList();
    final enabled = keys.any((k) => !model.config!.disabled.contains(k));
    final wide = keys.length == 1 && (first.multiline || first.type == 'string');
    // A switch without a name turns the whole line on: it goes beside the title.
    bool nameless(String key) => model.definitions[key]!.type == 'bool' && model.definitions[key]!.label.isEmpty;
    final lead = keys.length > 1 ? keys.where(nameless).firstOrNull : null;
    final fields = [
      for (final key in keys)
        if (key != lead) _editor(context, key, null, label: model.definitions[key]!.label),
    ];

    final label = InkWell(
      onTap: () => _explain(context, title, keys),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Text.rich(
          TextSpan(
            text: title,
            children: [
              if (!model.ofObject && keys.any(model.config!.own.contains))
                TextSpan(
                  text: '\nPour ce plateau',
                  style: TextStyle(fontSize: 12.5, color: context.colors.onSurfaceVariant),
                ),
            ],
          ),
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
      padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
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
                    if (lead != null) _editor(context, lead, null, title: title),
                    reset,
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 12, bottom: 6),
                  child: MediaQuery.textScalerOf(context).scale(10) > 13
                      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: fields)
                      : Row(spacing: 8, children: [for (final field in fields) Expanded(child: field)]),
                ),
              ],
            ),
    );
  }

  /// For what the machine or the print decides.
  static const _unset = 'Auto';

  Widget _editor(BuildContext context, String key, double? width, {String? label, String? title}) {
    final definition = model.definitions[key]!;
    final value = model.text(key);
    final enabled = !model.config!.disabled.contains(key);
    void set(Object value) => model.set(key, value, ask);
    if (definition.nullable && (definition.type == 'bool' || definition.choices.isNotEmpty)) {
      const answers = [(value: '1', label: 'Oui'), (value: '0', label: 'Non')];
      final choices = [(value: 'nil', label: _unset), ...definition.type == 'bool' ? answers : definition.choices];
      return SizedBox(
        width: width,
        child: ChoiceField(label: label, value: value, choices: choices, onChanged: enabled ? set : null),
      );
    }
    if (definition.type == 'bool') {
      final control = Semantics(
        label: title ?? label ?? definition.label,
        child: Switch(value: value == '1', onChanged: enabled ? (on) => set(on) : null),
      );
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
        child: ChoiceField(label: label, value: value, choices: definition.choices, onChanged: enabled ? set : null),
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
    // "mm ou %" hides what is typed: the number tells which of them it is.
    final either = definition.unit.length > 1 && definition.unit.endsWith('%');
    final number = const ['float', 'int', 'percent'].contains(definition.type);
    return NumberField(
      value: definition.type == 'percent' ? value.replaceFirst('%', '') : value,
      onChanged: set,
      label: label,
      unit: !either
          ? definition.unit
          : value.endsWith('%')
          ? ''
          : definition.unit.split(' ').first,
      enabled: enabled,
      width: width,
      free: !number,
      unset: definition.nullable ? _unset : null,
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
        if (keys.any((k) => model.definitions[k]!.nullable))
          const Padding(padding: EdgeInsets.only(top: 12), child: Text('« $_unset » garde ce que disent la machine et les réglages d’impression.')),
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
