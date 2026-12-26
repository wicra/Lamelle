import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../platform.dart';
import '../state/picture.dart';
import 'logo.dart';
import 'widgets.dart';

/// What to make of a picture, and what it will look like.
class PicturePage extends StatefulWidget {
  const PicturePage({super.key, required this.file});

  final PickedFile file;

  @override
  State<PicturePage> createState() => _PicturePageState();
}

class _PicturePageState extends State<PicturePage> {
  late final _model = PictureModel(context.readStudio, widget.file);
  var _adding = false;

  @override
  void initState() {
    super.initState();
    unawaited(_model.load());
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    setState(() => _adding = true);
    final done = await _model.add();
    if (!mounted) return;
    if (done) return closePage(context);
    setState(() => _adding = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.file.name, overflow: TextOverflow.ellipsis)),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: _model,
        builder: (context, _) {
          final m = _model;
          if (!m.ready) return m.wrong == null ? const Waiting(text: 'Lecture de l’image') : Center(child: PanelText(m.wrong!, bad: true));
          final size = MediaQuery.sizeOf(context), beside = size.width > size.height && size.width >= 600;
          final settings = _Settings(model: m);
          final button = Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton.icon(
              onPressed: _adding || m.wrong != null ? null : _add,
              icon: _adding ? const LivingLogo(size: 22) : const Icon(Icons.add),
              label: const Text('Poser sur le plateau'),
            ),
          );
          if (beside) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _Seen(model: m)),
                SizedBox(
                  width: (size.width * .5).clamp(320, 460),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: settings),
                      button,
                    ],
                  ),
                ),
              ],
            );
          }
          return LayoutBuilder(
            builder: (context, box) {
              // On a small phone, the keyboard leaves no place for the picture: first what is typed.
              final seen = math.min(size.height * .34, box.maxHeight - 240);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (seen > 70)
                    SizedBox(
                      height: seen,
                      child: _Seen(model: m),
                    ),
                  Expanded(key: const ValueKey('settings'), child: settings),
                  button,
                ],
              );
            },
          );
        },
      ),
    ),
  );
}

/// The piece from above, in the colours of its filaments; or in front of a light.
class _Seen extends StatelessWidget {
  const _Seen({required this.model});

  final PictureModel model;

  @override
  Widget build(BuildContext context) {
    final measures = model.measures, colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Column(
        children: [
          Expanded(
            child: Semantics(
              image: true,
              label: 'Aperçu de la pièce',
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: Color.lerp(colors.surfaceContainerHighest, Colors.grey, .35), borderRadius: BorderRadius.circular(16)),
                child: model.wrong != null
                    ? Center(
                        child: Text(
                          model.wrong!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: colors.onSurface),
                        ),
                      )
                    : RawImage(image: model.seen, fit: BoxFit.contain, filterQuality: FilterQuality.medium),
              ),
            ),
          ),
          const SizedBox(height: 6),
          FitText(measures.isEmpty ? ' ' : '${[for (final v in measures) formatNumber(v)].join(' × ')} mm', style: context.texts.labelLarge),
        ],
      ),
    );
  }
}

class _Settings extends StatelessWidget {
  const _Settings({required this.model});

  final PictureModel model;
  PictureModel get m => model;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.only(top: 4, bottom: 8),
    children: [
      FadedRow(
        child: Row(
          spacing: 6,
          children: [
            const SizedBox(width: 10),
            for (final (kind, label) in const [(PictureKind.colors, 'En couleurs'), (PictureKind.relief, 'En relief'), (PictureKind.light, 'Lithophanie')])
              ChoiceChip(label: Text(label), showCheckmark: false, selected: m.kind == kind, onSelected: (_) => m.setKind(kind)),
            const SizedBox(width: 10),
          ],
        ),
      ),
      PanelText(switch (m.kind) {
        PictureKind.colors when m.photo => 'Une photo dite par vos filaments : chaque teinte est donnée au plus proche, en couches fines.',
        PictureKind.colors => 'Chaque couleur du logo devient une couche de la pièce, dans le filament choisi.',
        PictureKind.relief => 'Une seule couleur : ce qui est clair ressort, ce qui est sombre reste en creux.',
        PictureKind.light => 'Fine là où c’est clair, épaisse là où c’est sombre : la photo apparaît devant une lampe ou une fenêtre. À imprimer en blanc.',
      }),
      const SizedBox(height: 6),
      _slide(context, 'Largeur', m.size, (v) => m.size = v, min: 10, max: 250, least: 2, most: 2000, digits: 0),
      if (m.thin > .02 && m.kind == PictureKind.colors)
        Advice(
          margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          lines: null,
          text: '${(m.thin * 100).ceil()} % du dessin est plus fin que la buse et ne s’imprimera pas. Agrandissez-le.',
        ),
      ...m.kind == PictureKind.colors ? _colors(context) : _thickness(context),
    ],
  );

  Widget _slide(
    BuildContext context,
    String label,
    double value,
    ValueChanged<double> set, {
    String? name,
    double min = 0,
    required double max,
    double? least,
    double? most,
    int digits = 1,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
    child: SlideField(
      label: label,
      labelWidth: MediaQuery.textScalerOf(context).scale(84),
      name: name ?? label,
      unit: 'mm',
      value: value,
      min: min,
      max: max,
      least: least,
      most: most,
      digits: digits,
      onChanged: (v) => m.change(() => set(v)),
    ),
  );

  Widget _switch(String title, String subtitle, bool value, ValueChanged<bool> set) =>
      SwitchListTile(title: Text(title), subtitle: Text(subtitle), value: value, onChanged: set);

  // ---- In colours

  List<Widget> _colors(BuildContext context) {
    final missing = m.missing, several = m.filaments.length > 1;
    return [
      SectionTitle(
        m.stacked ? 'Couleurs, de bas en haut' : 'Couleurs',
        trailing: m.photo
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Moins de couleurs',
                    icon: const Icon(Icons.remove),
                    onPressed: m.count > PictureModel.fewest ? () => m.setCount(m.count - 1) : null,
                  ),
                  Text('${m.count}', style: context.texts.titleMedium),
                  IconButton(
                    tooltip: 'Plus de couleurs',
                    icon: const Icon(Icons.add),
                    onPressed: m.count < PictureModel.most ? () => m.setCount(m.count + 1) : null,
                  ),
                ],
              ),
      ),
      if (m.photo && !several)
        Advice(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          lines: null,
          text: 'Il faut au moins deux filaments pour dire une photo en couleurs.',
          action: 'En ajouter',
          onAction: context.readStudio.addFilament,
        )
      else if (missing.isNotEmpty && m.filaments.length + missing.length <= 16)
        Advice(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          kind: AdviceKind.idea,
          lines: null,
          text: missing.length == 1
              ? 'Une couleur n’a pas de filament qui lui ressemble.'
              : '${missing.length} couleurs n’ont pas de filament qui leur ressemble.',
          action: missing.length == 1 ? 'L’ajouter' : 'Les ajouter',
          onAction: () => m.addFilaments(missing),
        ),
      ReorderableListView(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        onReorderItem: m.order,
        children: [
          for (final (i, ink) in m.inks.indexed)
            ListTile(
              key: ValueKey('${formatColor(ink.color)} $i'),
              contentPadding: const EdgeInsets.only(left: 16, right: 4),
              leading: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: ink.color,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: context.colors.outlineVariant),
                ),
              ),
              title: _InkMenu(model: m, index: i),
              trailing: ReorderableDragStartListener(
                index: i,
                child: const Padding(
                  padding: EdgeInsets.all(12),
                  child: Icon(Icons.drag_handle, semanticLabel: 'Déplacer'),
                ),
              ),
            ),
        ],
      ),
      _slide(context, 'Épaisseur', m.thick, (v) => m.thick = v, name: 'Épaisseur de chaque couleur', min: .2, max: 3, least: .1, most: 50, digits: 2),
      if (m.photo) _slide(context, 'Adoucir', m.smooth, (v) => m.smooth = v, max: 2, most: 10),
      _switch(
        'L’une sur l’autre',
        m.stacked ? 'Un seul changement de filament par couleur' : 'Toutes à la même hauteur : le filament change à chaque couche',
        m.stacked,
        (v) => m.change(() => m.stacked = v),
      ),
      _switch('C’est une photo', 'Ses teintes sont rapprochées de vos filaments', m.photo, m.setPhoto),
      const SectionTitle('Socle'),
      FadedRow(
        child: Row(
          spacing: 6,
          children: [
            const SizedBox(width: 10),
            for (final (footing, label) in const [(Footing.none, 'Sans'), (Footing.outline, 'Contour'), (Footing.plate, 'Plaque')])
              ChoiceChip(label: Text(label), showCheckmark: false, selected: m.footing == footing, onSelected: (_) => m.change(() => m.footing = footing)),
            if (m.footing != Footing.none && several)
              FilamentMenu(tooltip: 'Filament du socle', current: m.under, onChosen: (n) => m.change(() => m.under = n)),
            const SizedBox(width: 10),
          ],
        ),
      ),
      if (m.footing != Footing.none) ...[
        const SizedBox(height: 4),
        _slide(context, 'Épaisseur', m.base, (v) => m.base = v, name: 'Épaisseur du socle', min: .2, max: 5, least: .1, most: 50),
        _slide(context, 'Marge', m.margin, (v) => m.margin = v, max: 10, most: 100),
      ],
    ];
  }

  // ---- In thickness

  List<Widget> _thickness(BuildContext context) {
    final light = m.kind == PictureKind.light;
    return [
      const SectionTitle('Épaisseurs'),
      _slide(context, 'Mini', m.low, (v) => m.low = v, name: light ? 'Là où c’est le plus clair' : 'Le fond', min: .4, max: 5, least: .1, most: 50),
      _slide(
        context,
        'Maxi',
        m.high,
        (v) => m.high = v,
        name: light ? 'Là où c’est le plus sombre' : 'Ce qui ressort le plus',
        min: 1,
        max: light ? 6 : 15,
        least: .2,
        most: 200,
      ),
      _slide(context, 'Adoucir', m.smooth, (v) => m.smooth = v, max: 3, most: 20),
      _slide(context, 'Cadre', m.frame, (v) => m.frame = v, max: 10, most: 100),
      if (light)
        _switch('Debout', 'Bien plus fin que posée à plat, avec une bordure pour qu’elle tienne', m.stand, (v) => m.change(() => m.stand = v))
      else
        _switch('Inverser', 'Ce qui est sombre ressort', m.invert, (v) => m.change(() => m.invert = v)),
      if (m.filaments.length > 1)
        ListTile(
          title: const Text('Filament'),
          trailing: FilamentMenu(tooltip: 'Filament de la pièce', current: m.slot, onChosen: (n) => m.change(() => m.slot = n)),
        ),
    ];
  }
}

/// The filament of a colour, in words: touched, the others are offered.
class _InkMenu extends StatelessWidget {
  const _InkMenu({required this.model, required this.index});

  final PictureModel model;
  final int index;

  static const _own = -1;

  @override
  Widget build(BuildContext context) {
    final ink = model.inks[index], filaments = model.filaments;
    String name(int slot) => filaments[slot - 1].label.replaceFirst('Elegoo ', '');
    PopupMenuItem<int> item(int value, Widget dot, String text) => PopupMenuItem(
      value: value,
      child: Row(
        children: [
          SizedBox.square(dimension: 28, child: dot),
          const SizedBox(width: 12),
          Flexible(child: Text(text)),
        ],
      ),
    );
    final off = Icon(Icons.not_interested, size: 26, color: context.colors.onSurfaceVariant);
    return PopupMenuButton<int>(
      tooltip: 'Filament de la couleur ${index + 1}',
      initialValue: ink.slot,
      onSelected: (n) => n == _own ? unawaited(model.addFilaments([ink.color])) : model.setInk(index, n),
      itemBuilder: (_) => [
        item(0, off, 'Ne pas imprimer'),
        for (var n = 1; n <= filaments.length; n++) item(n, FilamentDot(color: filaments[n - 1].color, label: '$n'), name(n)),
        item(_own, const Icon(Icons.add), 'Un filament de cette couleur'),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 28,
              child: ink.slot == 0 ? off : FilamentDot(color: filaments[ink.slot - 1].color, label: '${ink.slot}'),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                ink.slot == 0 ? 'Pas imprimée' : name(ink.slot),
                semanticsLabel: 'Filament de la couleur ${index + 1} : ${ink.slot == 0 ? 'pas imprimée' : name(ink.slot)}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.arrow_drop_down),
          ],
        ),
      ),
    );
  }
}
