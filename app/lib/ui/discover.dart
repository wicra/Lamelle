import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/printers.dart';
import '../state/studio.dart';
import 'advisor_sheet.dart';
import 'gesture_hint.dart';
import 'look_sheet.dart';
import 'monitor_page.dart';
import 'printer_sheet.dart';
import 'printers_view.dart';
import 'remedies_page.dart';
import 'scenes.dart';
import 'widgets.dart';

/// What the app can do, in a few words each.
const ideas = {
  Scene.hands: ('Tout au doigt', 'Glissez, tournez : la pièce suit.'),
  Scene.relief: ('Une photo en relief', 'Un logo, un dessin, un visage, à imprimer.'),
  Scene.text: ('Votre texte dessus', 'Un prénom, une étiquette, sur n’importe quelle pièce.'),
  Scene.pose: ('La meilleure pose', 'Moins de supports, moins de filament, trouvés pour vous.'),
  Scene.cut: ('Trop grand ? Coupez', 'En morceaux qui s’emboîtent.'),
  Scene.colors: ('Plusieurs couleurs', 'Peignez la pièce avec le doigt.'),
  Scene.curves: ('Des courbes lisses', 'Des couches fines, là où il en faut.'),
  Scene.follow: ('Suivre d’ici', 'L’avancement, la caméra, une alerte à la fin.'),
  Scene.faults: ('Impression ratée ?', 'Montrez le défaut, l’app dit quoi changer.'),
  Scene.looks: ('À votre goût', 'Clair, sombre ou verre noir.'),
};

/// Every idea; the one that is touched starts for real.
Future<void> openDiscover(BuildContext context) async {
  final home = Navigator.of(context).context;
  final chosen = await openPage<Scene>(context, const DiscoverPage());
  if (chosen != null && home.mounted) await tryIdea(home, chosen);
}

/// Not a lesson: the thing itself, on what is on the plate, or on an object that comes with the app.
Future<void> tryIdea(BuildContext context, Scene idea) async {
  final studio = context.readStudio;
  // The card that was touched leaves with the empty plate.
  final home = Navigator.of(context).context;
  await studio.discovery.learn(idea.name);

  Future<bool> object(Future<void> Function() add) async {
    await studio.show(Stage.prepare);
    final plate = studio.scene.shown;
    if (plate?.file != null || (plate?.locked ?? false) || studio.scene.calibration != null) {
      if (!await studio.plates.add()) return false;
    }
    if (studio.scene.isEmpty) {
      await add();
    } else if (studio.selection.isEmpty) {
      await studio.select({studio.scene.instances.first.id});
    }
    return studio.selection.isNotEmpty;
  }

  Future<void> boat() => studio.addReady('benchy', 'Benchy');

  switch (idea) {
    case Scene.hands:
      await studio.discovery.forget(GestureHint.all);
      if (await object(boat)) await studio.setTool(Tool.none);
    case Scene.relief:
      await studio.pickPicture();
    case Scene.text:
      if (await object(() => studio.addShape('cube', 'Cube'))) await studio.setTool(Tool.text);
    case Scene.pose:
      if (await object(boat) && home.mounted) await openAdvisor(home);
    case Scene.cut:
      if (await object(boat)) await studio.setTool(Tool.cut);
    case Scene.colors:
      if (!await object(boat)) return;
      if (studio.presets.filaments.length < 2) await studio.addFilament();
      await studio.startPainting(PaintKind.color);
    case Scene.curves:
      if (await object(() => studio.addShape('sphere', 'Sphère'))) await studio.setTool(Tool.heights);
    case Scene.follow when home.mounted:
      if (studio.linkedPrinter case final printer?) {
        await openPage<void>(home, MonitorPage(printer: printer));
      } else if (studio.printerCanBeLinked) {
        await openSheet<void>(home, const LinkOffer());
      } else {
        await openPage<void>(home, const PrintersPage());
      }
    case Scene.faults when home.mounted:
      await openPage<void>(home, const FaultsPage());
    case Scene.looks when home.mounted:
      await openSheet<void>(home, const LookSheet(), height: .8);
    case _:
  }
}

class DiscoverPage extends StatelessWidget {
  const DiscoverPage({super.key});

  @override
  Widget build(BuildContext context) {
    final letters = MediaQuery.textScalerOf(context);
    return Scaffold(
      appBar: AppBar(title: const FitText('Découvrir', alignment: Alignment.centerLeft)),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final columns = ((box.maxWidth - 20) / letters.scale(165)).floor().clamp(1, 4);
            final wide = (box.maxWidth - 32 - 12 * (columns - 1)) / columns;
            return CustomScrollView(
              slivers: [
                const SliverToBoxAdapter(child: PanelText('Touchez une carte : elle se lance pour de vrai, sur votre pièce ou sur un exemple.')),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  sliver: SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      mainAxisExtent: wide * .6 + letters.scale(76) + 24,
                    ),
                    itemCount: ideas.length,
                    itemBuilder: (context, i) {
                      final idea = ideas.keys.elementAt(i);
                      return IdeaCard(idea, onTap: () => Navigator.pop(context, idea));
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A moving picture with its name, and what it is for when there is room.
class IdeaCard extends StatelessWidget {
  const IdeaCard(this.idea, {super.key, required this.onTap, this.small = false});

  final Scene idea;
  final VoidCallback onTap;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final (name, words) = ideas[idea]!;
    final tried = context.studio.discovery.knows(idea.name);
    return Semantics(
      button: true,
      label: tried ? '$name. $words Déjà essayé' : '$name. $words',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: context.colors.surfaceContainer,
        borderRadius: BorderRadius.circular(small ? 14 : 18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    SceneView(idea),
                    if (tried) const Positioned(top: 7, right: 7, child: Icon(Icons.check_circle, size: 16, color: Color(0xFF3FBF7F))),
                  ],
                ),
              ),
              if (small)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                  child: FitText(
                    name,
                    alignment: Alignment.centerLeft,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                )
              else
                SizedBox(
                  height: MediaQuery.textScalerOf(context).scale(76) + 24,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FitText(
                          name,
                          alignment: Alignment.centerLeft,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 3),
                        Text(words, style: TextStyle(fontSize: 12.5, height: 1.25, color: context.colors.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The ideas side by side, for an empty plate: those not tried yet come first.
class IdeaRow extends StatelessWidget {
  const IdeaRow({super.key});

  @override
  Widget build(BuildContext context) {
    final known = context.studio.discovery;
    final sorted = [...ideas.keys.where((i) => !known.knows(i.name)), ...ideas.keys.where((i) => known.knows(i.name))];
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: sorted.length,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (context, i) => SizedBox(
        key: ValueKey(sorted[i]),
        width: 134,
        child: IdeaCard(sorted[i], small: true, onTap: () => unawaited(tryIdea(context, sorted[i]))),
      ),
    );
  }
}
