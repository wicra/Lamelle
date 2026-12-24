import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'export.dart';
import '../state/studio.dart';
import 'widgets.dart';

typedef _Project = ({String path, String name, DateTime date, int bytes});

/// Plates kept in the app.
class ProjectsPage extends StatefulWidget {
  const ProjectsPage({super.key});

  @override
  State<ProjectsPage> createState() => _ProjectsPageState();
}

class _ProjectsPageState extends State<ProjectsPage> {
  late final Studio _studio = context.readStudio;
  List<_Project> _projects = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final folder = _studio.projects;
    if (!folder.existsSync()) return;
    _projects = [
      for (final file in folder.listSync().whereType<File>())
        if (file.path.endsWith('.3mf') && !file.path.endsWith('.new.3mf'))
          (path: file.path, name: file.uri.pathSegments.last.replaceFirst(RegExp(r'\.3mf$'), ''), date: file.lastModifiedSync(), bytes: file.lengthSync()),
    ]..sort((a, b) => b.date.compareTo(a.date));
  }

  Future<void> _open(_Project project) async {
    if (!_studio.scene.isEmpty && _studio.projectName != project.name) {
      final sure = await confirm(context, 'Le plateau actuel sera remplacé.', title: 'Ouvrir « ${project.name} » ?', yes: 'Ouvrir', no: 'Annuler');
      if (sure != true) return;
    }
    if (!mounted) return;
    Navigator.pop(context);
    await _studio.openProject(project.path, project.name);
  }

  static String _date(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Projets')),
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
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 230,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                mainAxisExtent: 196,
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
                          child: SizedBox.expand(
                            child: Image(
                              // The date makes a saved again project show its new picture.
                              image: ResizeImage(MemoryImage(image.existsSync() ? image.readAsBytesSync() : _nothing), width: 460),
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) => const Icon(Icons.view_in_ar, size: 48),
                            ),
                          ),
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
                                      maxLines: 1,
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

  static final _nothing = Uri.parse('data:,').data!.contentAsBytes();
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
