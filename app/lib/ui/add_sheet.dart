import 'package:material_ui/material_ui.dart';

import '../state/intake.dart';
import 'projects_view.dart';
import 'shapes.dart';
import 'widgets.dart';

/// What can be put on the plate.
class AddSheet extends StatelessWidget {
  const AddSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.readStudio;
    return ListView(
      shrinkWrap: true,
      children: [
        ListTile(
          leading: const Icon(Icons.file_open_outlined),
          title: const Text('Un fichier du téléphone'),
          subtitle: const Text('$modelFormats, G-code'),
          onTap: () {
            Navigator.pop(context);
            studio.pickFiles();
          },
        ),
        ListTile(
          leading: const Icon(Icons.folder_open),
          title: const Text('Un projet enregistré'),
          onTap: () {
            Navigator.pop(context);
            openPage<void>(context, const ProjectsPage());
          },
        ),
        ListTile(
          leading: const Icon(Icons.title),
          title: const Text('Un texte ou un logo'),
          subtitle: const Text('En volume, à imprimer seul'),
          onTap: () {
            Navigator.pop(context);
            studio.emboss.add();
          },
        ),
        ListTile(
          leading: const Icon(Icons.filter_none),
          title: const Text('Un autre plateau'),
          subtitle: const Text('Pour ce qui sera imprimé ensuite'),
          onTap: () {
            Navigator.pop(context);
            studio.plates.add();
          },
        ),
        const SectionTitle('Formes simples'),
        const _Shapes(),
      ],
    );
  }
}

class ShapesSheet extends StatelessWidget {
  const ShapesSheet({super.key});

  @override
  Widget build(BuildContext context) => ListView(shrinkWrap: true, children: const [SectionTitle('Formes simples'), _Shapes()]);
}

class _Shapes extends StatelessWidget {
  const _Shapes();

  @override
  Widget build(BuildContext context) => ShapeGrid(
    onShape: (shape, name) {
      final studio = context.readStudio;
      Navigator.pop(context);
      studio.addShape(shape, name);
    },
  );
}
