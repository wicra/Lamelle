import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../brand.dart';
import '../state/updates.dart';
import 'logo.dart';
import 'report_sheet.dart';
import 'updates_view.dart';
import 'widgets.dart';

/// Flutter only knows the licences of the Dart packages: adds those of the engine.
void registerEngineLicenses() => LicenseRegistry.addLicense(() async* {
  const folder = 'assets/licenses';
  final index = jsonDecode(await rootBundle.loadString('$folder/index.json')) as Map<String, dynamic>;
  for (final MapEntry(key: component, value: texts) in index.entries) {
    for (final name in texts as List) {
      yield LicenseEntryWithLineBreaks([component], await rootBundle.loadString('$folder/$name.txt'));
    }
  }
});

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    return Scaffold(
      appBar: AppBar(title: const FitText('À propos', alignment: Alignment.centerLeft)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              children: [
                const Logo(size: 64),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(appName, style: context.texts.headlineSmall),
                      const Text('Version ${String.fromEnvironment('APP_VERSION', defaultValue: 'de développement')}'),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (studio.device.updates)
              ListenableBuilder(
                listenable: studio.updates,
                builder: (context, _) => ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: Icon(Icons.system_update, color: context.colors.primary),
                  title: const Text('Mises à jour'),
                  subtitle: Text(switch (studio.updates) {
                    Updates(newer: final release?, :final ready) => 'Version ${release.version} ${ready ? 'prête à installer' : 'disponible'}',
                    Updates(locked: true) => 'Un jeton GitHub est nécessaire',
                    Updates(checked: != null) => 'L’app est à jour',
                    _ => 'Vérifier, et choisir comment',
                  }),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openPage<void>(context, const UpdatesPage()),
                ),
              ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: Icon(Icons.healing, color: context.colors.primary),
              title: const Text('Signaler un problème'),
              subtitle: const Text('Lenteur, blocage, erreur : un ticket déjà rempli, qui décrit le téléphone, jamais vos fichiers'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openSheet<void>(context, const ReportSheet(), height: .85),
            ),
            const SizedBox(height: 12),
            const Text('Découpe vos modèles directement sur le téléphone, sans serveur ni compte.'),
            const SizedBox(height: 20),
            FutureBuilder(
              future: studio.engine.call('version'),
              builder: (context, reply) {
                final v = reply.data as Map<String, dynamic>? ?? const {};
                return Text('Moteur : ${v.isEmpty ? '…' : '${v['name'] ?? 'ElegooSlicer'} ${v['version'] ?? ''}'}');
              },
            ),
            const SizedBox(height: 12),
            const Text(
              'Le moteur est celui d’ElegooSlicer, logiciel libre issu d’OrcaSlicer, Bambu Studio, PrusaSlicer et Slic3r, sous licence AGPL-3.0. '
              'Cette application est publiée sous la même licence : son code source est disponible pour qui la reçoit.',
            ),
            const SizedBox(height: 12),
            const Text(
              'Application indépendante : elle n’est ni éditée ni approuvée par Elegoo. Les noms des imprimantes et des filaments appartiennent à leurs propriétaires.',
            ),
            const SizedBox(height: 20),
            OutlinedButton(
              onPressed: () => showLicensePage(context: context, applicationName: appName),
              child: const Text('Licences des composants'),
            ),
            if (kDebugMode) Padding(padding: const EdgeInsets.only(top: 20), child: Text('Données : ${studio.folders.data}')),
          ],
        ),
      ),
    );
  }
}
