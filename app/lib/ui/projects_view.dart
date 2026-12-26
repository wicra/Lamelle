import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'export.dart';
import '../state/studio.dart';
import 'start_card.dart';
import 'widgets.dart';

/// Projects kept in the app.
class ProjectsPage extends StatefulWidget {
  const ProjectsPage({super.key});

  @override
  State<ProjectsPage> createState() => _ProjectsPageState();
}

class _ProjectsPageState extends State<ProjectsPage> {
  late final Studio _studio = context.readStudio;
  List<SavedProject> _projects = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() => _projects = _studio.savedProjects;

  Future<void> _open(SavedProject project) async {
    if (!await mayReplace(context, project) || !mounted) return;
    Navigator.pop(context);
    await _studio.openProject(project.path, project.name);
  }

  static String _date(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const FitText('Projets', alignment: Alignment.centerLeft)),
    body: SafeArea(
      child: _projects.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text('Les plateaux que vous enregistrez se retrouvent ici.', textAlign: TextAlign.center),
              ),
            )
          : GridView.builder(
              padding: const EdgeInsets.all(16),
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 230,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                mainAxisExtent: 128 + MediaQuery.textScalerOf(context).scale(84),
              ),
              itemCount: _projects.length,
              itemBuilder: (context, i) {
                final p = _projects[i];
                final image = File(p.path.replaceFirst(RegExp(r'\.3mf$'), '.png'));
                return Material(
                  color: context.colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => _open(p),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: SizedBox.expand(child: ProjectPicture(project: p)),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.name,
                                      maxLines: 2, // the end tells apart the versions of one thing
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.w600),
                                    ),
                                    Text('${_date(p.date)} · ${formatBytes(p.bytes)}', style: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant)),
                                  ],
                                ),
                              ),
                              PopupMenuButton<String>(
                                onSelected: (choice) async {
                                  if (choice == 'share') {
                                    await _studio.run(() => _studio.device.share(p.path, '${p.name}.3mf'));
                                  } else if (await confirm(context, 'Supprimer « ${p.name} » ?', yes: 'Supprimer') ?? false) {
                                    await File(p.path).delete();
                                    if (image.existsSync()) await image.delete();
                                    if (mounted) setState(_load);
                                  }
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(value: 'share', child: Text('Partager')),
                                  PopupMenuItem(value: 'delete', child: Text('Supprimer')),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                    ),
                  ),
                );
              },
            ),
    ),
  );
}

/// Whether the user agrees that this project takes the place of the present one.
Future<bool> mayReplace(BuildContext context, SavedProject project) async {
  final studio = context.readStudio;
  if (studio.scene.isBlank || studio.projectName == project.name) return true;
  return await confirm(context, 'Le projet actuel sera remplacé.', title: 'Ouvrir « ${project.name} » ?', yes: 'Ouvrir', no: 'Annuler') ?? false;
}

/// Name to give, then saves.
Future<void> askAndSave(BuildContext context) async {
  final studio = context.readStudio;
  final name = await askText(context, 'Nom du projet', initial: studio.projectName);
  if (name == null || name.trim().isEmpty) return;
  final exists = File('${studio.projects.path}/${name.trim()}.3mf').existsSync();
  if (exists && name.trim() != studio.projectName && context.mounted) {
    if (await confirm(context, 'Un projet porte déjà ce nom. Le remplacer ?', yes: 'Remplacer', no: 'Annuler') != true) return;
  }
  await studio.saveProject(name);
}

Future<void> shareProject(Studio studio) => exportFile(studio, 'project.save', '3mf', studio.projectName.isEmpty ? 'plateau' : studio.projectName);
