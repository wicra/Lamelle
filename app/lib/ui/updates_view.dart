import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../brand.dart';
import '../state/updates.dart';
import '../update/source.dart';
import 'widgets.dart';

/// "3 janvier 2027"
String formatDate(DateTime date) {
  const months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
  final d = date.toLocal();
  return '${d.day == 1 ? '1er' : d.day} ${months[d.month - 1]} ${d.year}';
}

/// The version of the app: the next one and what it brings, and how the app keeps itself up to date.
class UpdatesPage extends StatefulWidget {
  const UpdatesPage({super.key});

  @override
  State<UpdatesPage> createState() => _UpdatesPageState();
}

class _UpdatesPageState extends State<UpdatesPage> {
  late final Updates _updates = context.readStudio.updates;
  late Future<String?> _notes = _presentNotes();

  /// Read from GitHub when they are not in the app: without a connection, nothing is said.
  Future<String?> _presentNotes() => _updates.notes().then<String?>((text) => text, onError: (_) => null);

  Future<void> _install({bool usual = false}) async {
    if (!usual && !await _updates.allowed()) {
      if (!mounted) return;
      final open = await confirm(
        context,
        'Android demande votre accord, une seule fois, pour qu’une app installe ses propres mises à jour. Dans la page qui s’ouvre, activez '
        '« Autoriser cette source ». Si l’app se ferme, rouvrez-la : elle reprendra ici.',
        title: 'Une autorisation à donner',
        yes: 'Ouvrir la page',
        no: 'Plus tard',
      );
      if (!(open ?? false) || !await _updates.allowed(ask: true)) return;
    }
    await _updates.install(usual: usual);
  }

  Future<void> _askKey() async {
    final key = await showDialog<String>(
      context: context,
      builder: (_) => _KeyDialog(present: _updates.key),
    );
    if (key == null) return;
    await _updates.setKey(key);
    if (mounted) {
      setState(() {
        _notes = _presentNotes();
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const FitText('Mises à jour', alignment: Alignment.centerLeft)),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: Listenable.merge([_updates, context.studio]),
        builder: (context, _) => ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(color: context.colors.surfaceContainer, borderRadius: BorderRadius.circular(18)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _updates.newer == null ? _upToDate() : _newer(_updates.newer!)),
              ),
            ),
            if (_updates.newer case final release?)
              ReleaseNotes(title: 'Ce que la version ${release.version} apporte', text: release.notes)
            else
              FutureBuilder(
                future: _notes,
                builder: (context, notes) => (notes.data ?? '').isEmpty
                    ? const SizedBox.shrink()
                    : ReleaseNotes(title: 'Ce que la version ${_updates.version} a apporté', text: notes.data!),
              ),
            const SectionTitle('Mises à jour de l’app'),
            RadioGroup<UpdateMode>(
              groupValue: _updates.mode,
              onChanged: (mode) => _updates.setMode(mode!),
              child: Column(
                children: [for (final mode in UpdateMode.values) RadioListTile<UpdateMode>(value: mode, title: Text(mode.label), subtitle: Text(mode.meaning))],
              ),
            ),
            if (_updates.locked || _updates.key.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.key_outlined),
                title: const Text('Jeton GitHub'),
                subtitle: Text(_updates.key.isEmpty ? 'Aucun' : 'Enregistré sur ce téléphone'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _askKey,
              ),
          ],
        ),
      ),
    ),
  );

  Widget _title(IconData icon, String title, String text) => Row(
    children: [
      Icon(icon, size: 30, color: context.colors.primary),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: context.texts.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
            Text(text, style: TextStyle(color: context.colors.onSurfaceVariant)),
          ],
        ),
      ),
    ],
  );

  /// What went wrong, and what can be done about it.
  List<Widget> _trouble() => [
    if (_updates.problem case final text?) ...[const SizedBox(height: 14), Text(text, style: TextStyle(color: context.colors.error))],
    if (_updates.locked) ...[
      const SizedBox(height: 14),
      FilledButton.tonalIcon(
        onPressed: _askKey,
        icon: const Icon(Icons.key_outlined),
        label: Text(_updates.key.isEmpty ? 'Ajouter un jeton GitHub' : 'Changer de jeton GitHub'),
      ),
    ],
  ];

  List<Widget> _upToDate() {
    final version = _updates.version, checked = _updates.checked;
    return [
      if (version.isEmpty)
        _title(Icons.construction, 'Version de développement', 'Les mises à jour concernent l’app publiée.')
      else if (_updates.locked)
        _title(Icons.lock_outline, 'Versions non accessibles', 'Version $version installée')
      else
        _title(
          Icons.verified_outlined,
          checked == null ? '$appName $version' : 'L’app est à jour',
          checked == null ? 'Les versions n’ont pas encore pu être lues.' : 'Version $version, vérifié ${_when(checked)}',
        ),
      ..._trouble(),
      if (version.isNotEmpty) ...[
        const SizedBox(height: 14),
        OutlinedButton(
          onPressed: _updates.checking ? null : () => _updates.check(asked: true),
          child: Text(_updates.checking ? 'Vérification…' : 'Vérifier maintenant'),
        ),
      ],
    ];
  }

  static String _when(DateTime date) {
    final now = DateTime.now(), hour = '${date.hour} h ${date.minute.toString().padLeft(2, '0')}';
    return DateUtils.isSameDay(now, date) ? 'à $hour' : 'le ${formatDate(date)}';
  }

  List<Widget> _newer(Release release) => [
    _title(Icons.system_update, '$appName ${release.version}', '${formatDate(release.date)} · ${formatBytes(release.size)} · vous avez la ${_updates.version}'),
    ..._trouble(),
    const SizedBox(height: 16),
    if (_updates.installing) ...[
      const LinearProgressIndicator(minHeight: 8, borderRadius: BorderRadius.all(Radius.circular(4))),
      const SizedBox(height: 10),
      const Text('Installation… L’app va se fermer : une notification permet de la rouvrir.', textAlign: TextAlign.center),
    ] else if (_updates.part case final part?) ...[
      LinearProgressIndicator(value: part, minHeight: 8, borderRadius: BorderRadius.circular(4)),
      Row(
        children: [
          Expanded(child: Text('${(part * 100).floor()} % de ${formatBytes(release.size)}')),
          TextButton(onPressed: _updates.stopDownload, child: const Text('Arrêter')),
        ],
      ),
    ] else if (_updates.ready) ...[
      FilledButton.icon(
        onPressed: _updates.obstacle == null ? _install : null,
        icon: const Icon(Icons.install_mobile),
        label: const Text('Installer maintenant'),
      ),
      const SizedBox(height: 8),
      Text(
        _updates.obstacle ?? 'L’app se ferme quelques secondes. Votre plateau et vos réglages restent en place.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant),
      ),
      if (_updates.refused && _updates.obstacle == null)
        TextButton(onPressed: () => _install(usual: true), child: const Text('Essayer avec l’installateur du téléphone')),
    ] else
      FilledButton.icon(
        onPressed: _updates.checking ? null : _updates.download,
        icon: const Icon(Icons.download),
        label: Text('Télécharger (${formatBytes(release.size)})'),
      ),
  ];
}

/// Where the key of a private repository is typed, and how to get one.
class _KeyDialog extends StatefulWidget {
  const _KeyDialog({required this.present});

  final String present;

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  late final _text = TextEditingController(text: widget.present);

  static final _page = Uri.parse('https://github.com/settings/personal-access-tokens/new?name=$appName&expires_in=365&contents=read');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Jeton GitHub'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Le dépôt de l’app est privé : GitHub ne montre ses versions qu’avec un jeton. Créez-en un pour le seul dépôt « $appName », avec le '
            'droit « Contents : Read-only », et collez-le ici. Il reste sur ce téléphone.',
          ),
          TextButton.icon(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () => context.readStudio.device.browse(_page),
            icon: const Icon(Icons.open_in_new, size: 18),
            label: const Text('Créer un jeton sur GitHub'),
          ),
          TextField(
            controller: _text,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: 'Jeton',
              suffixIcon: IconButton(
                tooltip: 'Coller',
                icon: const Icon(Icons.content_paste),
                onPressed: () async {
                  final copied = await Clipboard.getData(Clipboard.kTextPlain);
                  if (mounted && copied?.text != null) _text.text = copied!.text!.trim();
                },
              ),
            ),
            onSubmitted: (value) => Navigator.pop(context, value),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
      if (widget.present.isNotEmpty) TextButton(onPressed: () => Navigator.pop(context, ''), child: const Text('Retirer')),
      TextButton(onPressed: () => Navigator.pop(context, _text.text), child: const Text('Enregistrer')),
    ],
  );
}

/// What CHANGELOG.md says of a version: titles, lists, and some words in bold.
class ReleaseNotes extends StatelessWidget {
  const ReleaseNotes({super.key, required this.title, required this.text});

  final String title, text;

  static final _bold = RegExp(r'\*\*(.+?)\*\*'), _alone = RegExp(r'^(?:#+\s*(.+)|\*\*([^*]+)\*\*)$');

  static TextSpan _spans(String line) {
    final spans = <TextSpan>[];
    var at = 0;
    for (final match in _bold.allMatches(line)) {
      spans
        ..add(TextSpan(text: line.substring(at, match.start)))
        ..add(
          TextSpan(
            text: match[1],
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        );
      at = match.end;
    }
    return TextSpan(
      children: [
        ...spans,
        TextSpan(text: line.substring(at)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionTitle(title),
      for (final line in text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty))
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: switch (_alone.firstMatch(line)) {
            final heading? => Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(heading[1] ?? heading[2]!, style: context.texts.titleSmall!.copyWith(fontWeight: FontWeight.w700)),
            ),
            null when line.startsWith('- ') => Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 10),
                  child: Text('•', style: TextStyle(color: context.colors.primary)),
                ),
                Expanded(child: Text.rich(_spans(line.substring(2)))),
              ],
            ),
            null => Text.rich(_spans(line)),
          },
        ),
    ],
  );
}
