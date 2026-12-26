import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../brand.dart';
import '../state/intake.dart';
import '../state/studio.dart';
import 'add_sheet.dart';
import 'discover.dart';
import 'projects_view.dart';
import 'updates_view.dart';
import 'widgets.dart';

/// What an empty plate offers. On a small screen or in large letters, the filaments come before the ideas, which stay in the menu.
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
        if (!isLowScreen(context) && MediaQuery.sizeOf(context).height >= MediaQuery.textScalerOf(context).scale(560)) _Shelf(recent: recent),
      ],
    );
  }
}

/// What was made lately, or what could be: one row for both.
class _Shelf extends StatefulWidget {
  const _Shelf({required this.recent});

  final List<SavedProject> recent;

  @override
  State<_Shelf> createState() => _ShelfState();
}

class _ShelfState extends State<_Shelf> {
  late bool _ideas = widget.recent.isEmpty;

  /// Those who have projects are told once, by a dot, that there is something to see.
  static const _looked = 'ideas';

  @override
  Widget build(BuildContext context) {
    final studio = context.studio, recent = widget.recent;
    final ideas = _ideas || recent.isEmpty;
    Widget tab(String name, {required bool here, required VoidCallback onTap, bool dot = false}) => Semantics(
      selected: here,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: here ? null : onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          alignment: Alignment.centerLeft,
          child: Badge(
            isLabelVisible: dot,
            backgroundColor: context.colors.primary,
            child: Text(
              name,
              style: TextStyle(fontWeight: FontWeight.w600, color: here ? null : context.colors.onSurfaceVariant.withValues(alpha: .8)),
            ),
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            if (recent.isNotEmpty) ...[tab('Reprendre', here: !ideas, onTap: () => setState(() => _ideas = false)), const SizedBox(width: 10)],
            Flexible(
              child: tab(
                'Découvrir',
                here: ideas,
                dot: !ideas && !studio.discovery.knows(_looked),
                onTap: () {
                  setState(() => _ideas = true);
                  studio.discovery.learn(_looked);
                },
              ),
            ),
            const Spacer(),
            if (ideas) TextButton(onPressed: () => openDiscover(context), child: const Text('Tout voir')),
          ],
        ),
        SizedBox(
          height: 112,
          child: ideas
              ? const IdeaRow()
              : ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: recent.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, i) => _Recent(project: recent[i]),
                ),
        ),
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
