import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../state/studio.dart';
import 'export.dart';
import 'logo.dart';
import 'theme.dart';
import 'widgets.dart';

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
          title: Text(profileName(presets.printLabel), style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text([if (presets.layerHeight > 0) 'Couches de ${formatNumber(presets.layerHeight, 2)} mm', if (presets.printDirty) 'modifié'].join(' · ')),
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
  const DirtyActions({super.key, required this.type, this.slot = 0});

  final String type;
  final int slot;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final own = studio.presets.own(type, slot: slot);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, own == null ? 16 : 6, 8),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => studio.discardPreset(type),
              child: Text(own == null ? 'Annuler les modifs' : 'Annuler', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton.tonal(
              style: compactButton(context),
              onPressed: () => own == null ? saveAs(context, type) : studio.savePreset(type, own),
              child: Text(own == null ? 'Enregistrer sous…' : 'Enregistrer', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          if (own != null)
            IconButton(tooltip: 'Enregistrer sous un autre nom', onPressed: () => saveAs(context, type), icon: const Icon(Icons.save_as_outlined)),
        ],
      ),
    );
  }
}

/// Keeps the changes in a profile of the user, under a name to give. False when they changed their mind.
Future<bool> saveAs(BuildContext context, String type) async {
  final studio = context.readStudio;
  final name = (await askText(context, 'Nom du profil', initial: 'Mon profil'))?.trim();
  if (name == null || name.isEmpty) return false;
  final taken = (await studio.ownProfiles()).any((p) => p.type == type && p.name == name);
  if (taken && context.mounted) {
    if (await confirm(context, 'Un de vos profils porte déjà ce nom. Le remplacer ?', yes: 'Remplacer', no: 'Annuler') != true) return false;
  }
  await studio.savePreset(type, name);
  return true;
}

/// Asks what to do with the changes of a profile about to be left. Null: the user stays.
Future<Changes?> leaveChanges(BuildContext context, String type) async {
  final studio = context.readStudio;
  final presets = studio.presets;
  final filament = presets.filaments.where((f) => f.dirty).firstOrNull;
  final name = switch (type) {
    'print' => presets.printDirty ? profileName(presets.printLabel) : null,
    'printer' => presets.printerDirty ? presets.shortPrinter : null,
    _ => filament?.label,
  };
  if (name == null) return Changes.dropped;
  final changed = await studio.changedSettings(type);
  if (!context.mounted) return null;
  final own = presets.own(type, slot: filament == null ? 0 : presets.filaments.indexOf(filament));
  final print = type == 'print';
  final answer = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(print ? 'Garder vos réglages ?' : 'Enregistrer vos réglages ?'),
      scrollable: true,
      content: Text(
        'Vous avez changé « $name » : ${changed.take(6).join(', ')}'
        '${changed.length > 6 ? ' et ${changed.length - 6} autres réglages' : ''}.',
      ),
      actions: [
        TextButton(onPressed: () => closePage(context, false), child: const Text('Abandonner')),
        TextButton(onPressed: () => closePage(context, true), child: Text(print ? 'Garder' : 'Enregistrer')),
      ],
    ),
  );
  if (answer != true) return answer == null ? null : Changes.dropped;
  if (print) return Changes.kept;
  if (own != null) {
    await studio.savePreset(type, own);
  } else if (!context.mounted || !await saveAs(context, type)) {
    return null;
  }
  return Changes.dropped;
}

/// Another print profile, with or without what was changed in this one.
Future<bool> changePrint(BuildContext context, String preset) async {
  final studio = context.readStudio;
  if (studio.presets.print == preset) return true;
  final changes = await leaveChanges(context, 'print');
  if (changes == null) return false;
  await studio.choosePrint(preset, changes: changes);
  return true;
}

/// Another printer. The changes of the print settings can follow, not those of the machine or of the filament.
Future<bool> changePrinter(BuildContext context, String preset) async {
  final studio = context.readStudio;
  for (final type in ['printer', 'filament']) {
    if (!context.mounted || await leaveChanges(context, type) == null) return false;
  }
  if (!context.mounted) return false;
  final changes = await leaveChanges(context, 'print');
  if (changes == null) return false;
  await studio.choosePrinter(preset, changes: changes);
  return true;
}

class PrintProfiles extends StatelessWidget {
  const PrintProfiles({super.key});

  @override
  Widget build(BuildContext context) {
    final presets = context.studio.presets;
    return ListView(
      shrinkWrap: true,
      children: [
        for (final p in presets.prints)
          ListTile(
            title: Text(p.shortLabel),
            subtitle: Text('Couches de ${formatNumber(p.layerHeight, 2)} mm${p.user ? ' · à vous' : ''}'),
            leading: Icon(
              p.name == presets.print ? Icons.radio_button_checked : Icons.radio_button_off,
              color: p.name == presets.print ? context.colors.primary : null,
            ),
            onTap: () async {
              if (await changePrint(context, p.name) && context.mounted) closePage(context);
            },
          ),
        ListTile(
          leading: const Icon(Icons.bookmarks_outlined),
          title: const Text('Mes profils'),
          subtitle: const Text('Renommer, partager, reprendre ceux du PC'),
          onTap: () {
            closePage(context);
            openPage<void>(context, const ProfilesPage());
          },
        ),
      ],
    );
  }
}

/// The profiles the user made or brought from the desktop, for all their printers.
class ProfilesPage extends StatefulWidget {
  const ProfilesPage({super.key});

  @override
  State<ProfilesPage> createState() => _ProfilesPageState();
}

class _ProfilesPageState extends State<ProfilesPage> {
  late final Studio _studio = context.readStudio;
  List<OwnProfile>? _profiles;

  @override
  void initState() {
    super.initState();
    _load();
    _studio.addListener(_load);
  }

  @override
  void dispose() {
    _studio.removeListener(_load);
    super.dispose();
  }

  Presets? _seen;

  Future<void> _load() async {
    if (identical(_seen, _studio.presets)) return;
    _seen = _studio.presets;
    final next = await _studio.ownProfiles();
    if (mounted) setState(() => _profiles = next);
  }

  Future<void> _import() async {
    final files = await _studio.run(_studio.device.pickModels);
    if (files != null && files.isNotEmpty) await _studio.intake.importProfiles(files);
  }

  Future<void> _use(OwnProfile p) async {
    switch (p.type) {
      case 'printer':
        await changePrinter(context, p.name);
      case 'print':
        await changePrint(context, p.name);
      default:
        final slots = _studio.presets.filaments;
        final slot = slots.length == 1 ? 0 : await _whichFilament(slots);
        if (slot == null || !mounted || await leaveChanges(context, 'filament') == null) return;
        await _studio.setFilaments([..._studio.presets.filaments]..[slot] = slots[slot].copyWith(preset: p.name));
    }
  }

  Future<int?> _whichFilament(List<FilamentSlot> slots) => openSheet<int>(
    context,
    Builder(
      builder: (context) => ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('À la place de quel filament ?', style: context.texts.titleMedium),
          ),
          for (final (i, f) in slots.indexed)
            ListTile(
              leading: FilamentDot(color: f.color, label: '${i + 1}'),
              title: Text(f.label),
              onTap: () => closePage(context, i),
            ),
        ],
      ),
    ),
  );

  Future<void> _rename(OwnProfile p) async {
    final name = (await askText(context, 'Nom du profil', initial: p.name, action: 'Renommer'))?.trim();
    if (name != null && name.isNotEmpty && name != p.name) await _studio.renamePreset(p.type, p.name, name);
  }

  Future<void> _delete(OwnProfile p) async {
    if (await confirm(context, 'Supprimer le profil « ${p.name} » ?', yes: 'Supprimer') ?? false) await _studio.deletePreset(p.type, p.name);
  }

  void _actions(OwnProfile p) {
    ListTile action(BuildContext context, IconData icon, String text, Future<void> Function(OwnProfile) run) => ListTile(
      leading: Icon(icon),
      title: Text(text),
      onTap: () {
        closePage(context);
        run(p);
      },
    );
    openSheet<void>(
      context,
      Builder(
        builder: (context) => ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 12),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(p.name, style: context.texts.titleLarge),
            ),
            if (!p.used && p.fits) action(context, Icons.check, 'Utiliser', _use),
            action(context, Icons.edit_outlined, 'Renommer', _rename),
            action(
              context,
              Icons.ios_share,
              'Partager',
              (p) => exportFile(_studio, 'profiles.export', 'json', p.name, {
                'profiles': [
                  {'type': p.type, 'name': p.name},
                ],
              }),
            ),
            action(context, Icons.delete_outline, 'Supprimer', _delete),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profiles = _profiles;
    final quiet = TextStyle(color: context.colors.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(
        title: const FitText('Mes profils', alignment: Alignment.centerLeft),
        actions: [
          if (profiles?.isNotEmpty ?? false)
            PopupMenuButton<String>(
              tooltip: 'Tous les profils',
              onSelected: (choice) =>
                  choice == 'share' ? exportFile(_studio, 'profiles.export', 'zip', 'Mes profils') : saveFile(_studio, 'profiles.export', 'zip', 'Mes profils'),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'share', child: Text('Tout partager')),
                PopupMenuItem(value: 'save', child: Text('Tout enregistrer dans un fichier')),
              ],
            ),
        ],
      ),
      body: SafeArea(
        child: profiles == null
            ? const Waiting()
            : ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  for (final (type, title) in const [('printer', 'Imprimantes'), ('print', 'Impression'), ('filament', 'Filaments')])
                    if (profiles.any((p) => p.type == type)) ...[
                      SectionTitle(title),
                      for (final p in profiles)
                        if (p.type == type)
                          ListTile(
                            title: Text(p.name),
                            subtitle: Text(
                              [
                                if (p.used) 'utilisé' else if (!p.fits) 'pour une autre imprimante',
                                if (p.parent.isNotEmpty) 'à partir de ${p.parent}',
                              ].join(' · '),
                            ),
                            trailing: p.used ? Icon(Icons.check, color: context.colors.primary) : const Icon(Icons.more_horiz),
                            onTap: () => _actions(p),
                          ),
                    ],
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (profiles.isEmpty) ...[
                          Text('Aucun profil à vous pour le moment', style: context.texts.titleMedium),
                          const SizedBox(height: 6),
                          Text('Changez un réglage puis « Enregistrer sous… » : le profil se retrouvera ici.', style: quiet),
                          const SizedBox(height: 18),
                        ],
                        Text('Reprendre les profils du PC', style: context.texts.titleMedium),
                        const SizedBox(height: 6),
                        Text(
                          'Dans ElegooSlicer : Fichier › Exporter › Exporter l’ensemble des préréglages. Envoyez le fichier sur le téléphone, puis ouvrez-le ici. '
                          'Dans l’autre sens, partagez les vôtres et ouvrez-les sur le PC avec Fichier › Importer › Importer des Configs.',
                          style: quiet,
                        ),
                        const SizedBox(height: 14),
                        FilledButton.tonalIcon(onPressed: _import, icon: const Icon(Icons.file_open_outlined), label: const Text('Importer des profils')),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
