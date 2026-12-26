import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../brand.dart';
import '../state/intake.dart';
import '../state/studio.dart';
import 'add_sheet.dart';
import 'projects_view.dart';
import 'updates_view.dart';
import 'widgets.dart';

/// What an empty plate offers.
class StartCard extends StatelessWidget {
  const StartCard({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final recent = studio.savedProjects.take(8).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ListenableBuilder(
          listenable: studio.updates,
          builder: (context, _) => studio.updates.ready
              ? Advice(
                  kind: AdviceKind.idea,
                  text: '$appName ${studio.updates.newer!.version} est prête.',
                  action: 'Installer',
                  onAction: () => openPage<void>(context, const UpdatesPage()),
                )
              : const SizedBox.shrink(),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 4, 6, 12),
          child: Text('Que voulez-vous imprimer ?', style: context.texts.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
        ),
        FilledButton.icon(
          onPressed: studio.busy ? null : studio.pickFiles,
          icon: const Icon(Icons.file_open_outlined),
          label: const FitText('Ouvrir un fichier'),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 10),
          child: Text(
            '$modelFormats, G-code',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: context.colors.onSurfaceVariant),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
                onPressed: () => openSheet<void>(context, const ShapesSheet()),
                icon: const Icon(Icons.category_outlined, size: 20),
                label: const FitText('Formes'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
                onPressed: studio.busy ? null : studio.pickPicture,
                icon: const Icon(Icons.image_outlined, size: 20),
                label: const FitText('Image'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
                onPressed: () => openPage<void>(context, const ProjectsPage()),
                icon: const Icon(Icons.folder_open, size: 20),
                label: const FitText('Projets'),
              ),
            ),
          ],
        ),
        if (recent.isNotEmpty && !isLowScreen(context)) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(6, 14, 6, 8),
            child: Text('Reprendre', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          SizedBox(
            height: 112,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: recent.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) => _Recent(project: recent[i]),
            ),
          ),
        ],
      ],
    );
  }
}

class _Recent extends StatelessWidget {
  const _Recent({required this.project});

  final SavedProject project;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 124,
    child: Material(
      color: context.colors.surfaceContainer,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          final studio = context.readStudio;
          if (await mayReplace(context, project)) await studio.openProject(project.path, project.name);
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: ProjectPicture(project: project)),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              child: Text(
                project.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The plate of a project, as it was when saved.
class ProjectPicture extends StatelessWidget {
  const ProjectPicture({super.key, required this.project});

  final SavedProject project;

  static final _nothing = Uri.parse('data:,').data!.contentAsBytes();

  @override
  Widget build(BuildContext context) {
    final image = File(project.path.replaceFirst(RegExp(r'\.3mf$'), '.png'));
    // Read each time: a project saved again has a new picture under the same name.
    return Image(
      image: ResizeImage(MemoryImage(image.existsSync() ? image.readAsBytesSync() : _nothing), width: 460),
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => Icon(Icons.view_in_ar, size: 40, color: context.colors.onSurfaceVariant),
    );
  }
}
