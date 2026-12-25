import 'package:material_ui/material_ui.dart';

import '../state/intake.dart';
import 'projects_view.dart';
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
          subtitle: const Text(modelFormats),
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

  static const _all = [('cube', 'Cube'), ('cylinder', 'Cylindre'), ('sphere', 'Sphère'), ('cone', 'Cône'), ('pyramid', 'Pyramide'), ('torus', 'Anneau')];

  @override
  Widget build(BuildContext context) {
    final studio = context.readStudio;
    return GridView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 140,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        mainAxisExtent: 68 + MediaQuery.textScalerOf(context).scale(20),
      ),
      children: [
        for (final (id, name) in _all)
          Material(
            color: context.colors.surfaceContainer,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                Navigator.pop(context);
                studio.addShape(id, name);
              },
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CustomPaint(size: const Size(40, 38), painter: _ShapePainter(id, context.colors.primary, context.colors.onSurface)),
                  const SizedBox(height: 6),
                  Text(name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// The shapes as they are on the plate: no icon font has them.
class _ShapePainter extends CustomPainter {
  const _ShapePainter(this.shape, this.color, this.edge);

  final String shape;
  final Color color, edge;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    Paint fill(double light) => Paint()..color = Color.lerp(color, light < 0 ? Colors.black : Colors.white, light.abs())!;
    void face(List<Offset> points, double light) =>
        canvas.drawPath(Path()..addPolygon([for (final p in points) Offset(p.dx * w, p.dy * h)], true), fill(light));
    Rect oval(double left, double top, double right, double bottom) => Rect.fromLTRB(left * w, top * h, right * w, bottom * h);
    switch (shape) {
      case 'cube':
        face(const [Offset(.5, 0), Offset(.92, .24), Offset(.5, .48), Offset(.08, .24)], .25);
        face(const [Offset(.08, .24), Offset(.5, .48), Offset(.5, 1), Offset(.08, .76)], -.08);
        face(const [Offset(.92, .24), Offset(.5, .48), Offset(.5, 1), Offset(.92, .76)], -.3);
      case 'cylinder':
        canvas
          ..drawOval(oval(.14, .7, .86, 1), fill(-.2))
          ..drawRect(oval(.14, .15, .86, .85), fill(-.2))
          ..drawRect(oval(.14, .15, .42, .85), fill(-.05))
          ..drawOval(oval(.14, 0, .86, .3), fill(.25));
      case 'sphere':
        canvas
          ..drawCircle(Offset(w / 2, h / 2), h * .48, fill(-.2))
          ..drawCircle(Offset(w * .46, h * .45), h * .38, fill(-.02))
          ..drawCircle(Offset(w * .4, h * .36), h * .17, fill(.3));
      case 'cone':
        canvas.drawOval(oval(.1, .7, .9, 1), fill(-.2));
        face(const [Offset(.5, 0), Offset(.9, .85), Offset(.1, .85)], -.2);
        face(const [Offset(.5, 0), Offset(.46, .97), Offset(.1, .85)], .05);
      case 'pyramid':
        face(const [Offset(.5, 0), Offset(.44, 1), Offset(.04, .72)], .1);
        face(const [Offset(.5, 0), Offset(.96, .72), Offset(.44, 1)], -.25);
      case 'torus':
        canvas
          ..drawOval(oval(.02, .2, .98, .86), fill(-.12))
          ..drawOval(oval(.06, .2, .94, .72), fill(.08))
          ..drawOval(oval(.3, .36, .7, .6), Paint()..color = Color.lerp(color, Colors.black, .72)!);
    }
  }

  @override
  bool shouldRepaint(_ShapePainter old) => old.color != color || old.shape != shape;
}
