import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../state/emboss.dart';
import '../state/studio.dart';
import 'widgets.dart';

/// A text or a drawing on the selected object. It changes on the plate as the user types.
class EmbossPanel extends StatefulWidget {
  const EmbossPanel({super.key});

  @override
  State<EmbossPanel> createState() => _EmbossPanelState();
}

class _EmbossPanelState extends State<EmbossPanel> with WidgetsBindingObserver {
  late final Studio _studio = context.readStudio;
  late final EmbossModel _model = _studio.emboss;
  final _text = TextEditingController();
  final _focus = FocusNode();

  /// Its letters are being chosen, rather than its size and its place.
  bool _style = false, _fresh = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focus.addListener(_changed);
    _model.addListener(_follow);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _follow();
      // Nothing to change yet: the first thing to do is to write.
      if (_model.volume == null) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _model.removeListener(_follow);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  /// The keyboard comes or goes.
  @override
  void didChangeMetrics() => setState(() {});

  /// Another text came in hand, or the user went back.
  void _follow() {
    final text = _model.draft.text;
    if (text != _text.text) {
      _text.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    if (_model.fresh && !_fresh) {
      _text.selection = TextSelection(baseOffset: 0, extentOffset: text.length);
      _focus.requestFocus();
    }
    _fresh = _model.fresh;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) {
      final draft = _model.draft, written = _model.volume != null;
      // With the keyboard, only what is typed is here: the plate shows the rest.
      final typing = _focus.hasFocus && View.of(context).viewInsets.bottom > 0;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!typing)
            ToolTitle(
              detail: draft.drawn ? 'Logo' : 'Texte, logo',
              actions: [
                if (written && !_model.alone) IconButton(tooltip: 'En ajouter un autre', icon: const Icon(Icons.add), onPressed: _another),
                if (written) IconButton(tooltip: 'Supprimer', icon: const Icon(Icons.delete_outline), onPressed: _model.remove),
              ],
            ),
          // The same field when what is around it goes: made anew, it would lose the keyboard that has just come.
          Padding(
            key: const ValueKey('words'),
            padding: EdgeInsets.fromLTRB(16, typing ? 10 : 0, 6, 4),
            child: Row(children: draft.drawn ? _drawing(draft) : _writing(draft, typing: typing)),
          ),
          if (!typing) ...draft.drawn || !_style ? _shape(draft) : _letters(draft),
          _hint(draft, typing: typing),
          const SizedBox(height: 10),
        ],
      );
    },
  );

  void _another() {
    _model.another();
    _focus.requestFocus();
  }

  // ---- What it says

  List<Widget> _writing(Inscription draft, {required bool typing}) => [
    Expanded(
      child: TextField(
        controller: _text,
        focusNode: _focus,
        onChanged: _model.write,
        minLines: 1,
        maxLines: 3,
        keyboardType: TextInputType.multiline,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'Votre texte'),
      ),
    ),
    const SizedBox(width: 4),
    IconButton(
      tooltip: 'Police et style',
      isSelected: _style,
      style: _style ? IconButton.styleFrom(backgroundColor: context.colors.primaryContainer) : null,
      icon: Text(
        'Aa',
        semanticsLabel: 'Police et style',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: _style ? context.colors.onPrimaryContainer : context.colors.onSurfaceVariant),
      ),
      onPressed: () {
        _focus.unfocus();
        setState(() => _style = !_style);
      },
    ),
    typing && !draft.empty
        ? IconButton(tooltip: 'Terminé', icon: const Icon(Icons.check), onPressed: _focus.unfocus)
        : IconButton(tooltip: 'Un logo ou une image', icon: const Icon(Icons.draw_outlined), onPressed: _pick),
  ];

  void _pick() {
    _focus.unfocus();
    unawaited(_model.pickDrawing());
  }

  List<Widget> _drawing(Inscription draft) => [
    Icon(Icons.draw_outlined, color: context.colors.onSurfaceVariant),
    const SizedBox(width: 12),
    Expanded(child: Text(draft.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
    TextButton(onPressed: _model.pickDrawing, child: const Text('Changer')),
    IconButton(
      tooltip: 'Écrire plutôt un texte',
      icon: const Icon(Icons.title),
      onPressed: () {
        _model.writeInstead();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focus.requestFocus();
        });
      },
    ),
  ];

  // ---- How large, how deep, which way

  Widget _slide(
    String label,
    String kind,
    double value,
    Inscription Function(double) next, {
    String? name,
    String unit = 'mm',
    double min = 0,
    required double max,
    double? least,
    double? most,
    int digits = 1,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
    child: SlideField(
      label: label,
      labelWidth: MediaQuery.textScalerOf(context).scale(76),
      name: name ?? label,
      unit: unit,
      value: value,
      min: min,
      max: math.max(max, min + 1),
      least: least,
      most: most,
      digits: digits,
      onChanged: (v) => _model.change(kind, next(v)),
    ),
  );

  List<Widget> _shape(Inscription draft) {
    final size = _studio.selectedInstances.firstOrNull?.size ?? const [0, 0, 0];
    final widest = size.reduce(math.max);
    return [
      _slide(
        draft.drawn ? 'Largeur' : 'Hauteur',
        'size',
        draft.size,
        (v) => draft.copyWith(size: v),
        name: draft.drawn ? 'Largeur du logo' : 'Hauteur des capitales',
        min: 1,
        max: _model.alone ? 200 : (widest * (draft.drawn ? 1.2 : .6)).clamp(10, 300),
        least: .5,
        most: 1000,
      ),
      _slide(
        draft.role == Role.part ? 'Épaisseur' : 'Profondeur',
        'depth',
        draft.depth,
        (v) => draft.copyWith(depth: v),
        min: .2,
        max: _model.alone ? 30 : 5,
        least: .05,
        most: 200,
      ),
      if (!_model.alone) ...[
        _slide('Rotation', 'angle', draft.angle, (v) => draft.copyWith(angle: v), unit: '°', min: -180, max: 180, digits: 0),
        FadedRow(
          child: Row(
            spacing: 6,
            children: [
              const SizedBox(width: 2),
              for (final (role, label) in const [(Role.part, 'Relief'), (Role.negative, 'Gravé'), (Role.modifier, 'À fleur')])
                ChoiceChip(label: Text(label), showCheckmark: false, selected: draft.role == role, onSelected: (_) => _model.setRole(role)),
              if (_studio.presets.filaments.length > 1 && draft.role != Role.negative)
                FilamentMenu(
                  tooltip: draft.drawn ? 'Filament du logo' : 'Filament du texte',
                  current: draft.extruder,
                  like: _studio.selectedObjects.firstOrNull?.extruder ?? 1,
                  onChosen: (n) => _model.change('filament', draft.copyWith(extruder: n)),
                )
              else
                const SizedBox(width: 6),
              if (_model.volume != null && !(_model.flat && draft.drape == Drape.surface))
                _DrapeMenu(
                  draft: draft,
                  onChosen: (drape) => _model.change('drape', draft.copyWith(drape: drape)),
                ),
            ],
          ),
        ),
      ],
    ];
  }

  // ---- Its letters

  static double _degrees(double skew) => math.atan(skew) * 180 / math.pi;
  static double _skew(double degrees) => math.tan(degrees * math.pi / 180);

  List<Widget> _letters(Inscription draft) => [
    _Fonts(model: _model),
    _slide('Gras', 'bold', draft.bold, (v) => draft.copyWith(bold: v), name: 'Épaisseur ajoutée aux traits', min: -.3, max: .7, least: -5, most: 5, digits: 2),
    _slide('Penché', 'skew', _degrees(draft.skew), (v) => draft.copyWith(skew: _skew(v)), unit: '°', min: -30, max: 30, least: -45, most: 45, digits: 0),
    _slide(
      'Espace',
      'gap',
      draft.gap * 100,
      (v) => draft.copyWith(gap: v / 100),
      name: 'Espace entre les lettres',
      unit: '%',
      min: -20,
      max: 100,
      most: 500,
      digits: 0,
    ),
    if (draft.severalLines) ...[
      _slide(
        'Interligne',
        'lineGap',
        draft.lineGap * 100,
        (v) => draft.copyWith(lineGap: v / 100),
        name: 'Espace entre les lignes',
        unit: '%',
        min: -60,
        max: 100,
        most: 500,
        digits: 0,
      ),
      Center(
        child: SegmentedButton<Side>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: Side.left, icon: Icon(Icons.format_align_left), tooltip: 'Aligné à gauche'),
            ButtonSegment(value: Side.center, icon: Icon(Icons.format_align_center), tooltip: 'Centré'),
            ButtonSegment(value: Side.right, icon: Icon(Icons.format_align_right), tooltip: 'Aligné à droite'),
          ],
          selected: {draft.side},
          onSelectionChanged: (v) => _model.change('side', draft.copyWith(side: v.first)),
        ),
      ),
    ],
  ];

  // ---- What to do now, or what is wrong

  Widget _hint(Inscription draft, {required bool typing}) {
    final it = draft.drawn ? 'Ce logo' : 'Ce texte';
    if (_model.problem case final problem?) return PanelText(problem, bad: true);
    if (_model.lost case final lost?) return PanelText(lost);
    if (_model.missing.isNotEmpty) return PanelText('Cette police n’a pas : ${_model.missing}', bad: true);
    if (_model.beside > .02) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
        child: Advice(text: '$it dépasse de l’objet.', action: 'Réduire', onAction: _model.shrink, margin: EdgeInsets.zero),
      );
    }
    if (_model.thin > .25) {
      return PanelText(
        draft.drawn
            ? 'Des traits sont plus fins que la buse : agrandissez ce logo.'
            : 'Des traits sont plus fins que la buse : agrandissez ce texte, ou mettez-le en gras.',
        bad: true,
      );
    }
    if (typing) return const SizedBox.shrink();
    if (_model.flattened) return const PanelText('Cette surface est trop irrégulière pour la suivre : posé à plat.');
    if (_model.volume == null) return const PanelText('Écrivez, ou choisissez un logo : il se pose sur la face que vous voyez.');
    if (_model.alone) return const PanelText('Faites-le glisser sur le plateau.');
    return const PanelText('Faites-le glisser, ou touchez l’endroit voulu.');
  }
}

class _DrapeMenu extends StatelessWidget {
  const _DrapeMenu({required this.draft, required this.onChosen});

  final Inscription draft;
  final ValueChanged<Drape> onChosen;

  @override
  Widget build(BuildContext context) => PopupMenuButton<Drape>(
    tooltip: 'Comment il se pose',
    initialValue: draft.drape,
    onSelected: onChosen,
    itemBuilder: (_) => [
      for (final drape in Drape.values)
        // Drawings are all of a piece. The last way only comes from the projects of a computer.
        if (drape == draft.drape || drape == Drape.flat || drape == Drape.surface || drape == Drape.around && !draft.drawn)
          PopupMenuItem(value: drape, child: Text(drape.label)),
    ],
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Text(draft.drape.label, semanticsLabel: 'Comment il se pose : ${draft.drape.label}'),
          const Icon(Icons.arrow_drop_down),
        ],
      ),
    ),
  );
}

/// The fonts, each with the text of the user.
class _Fonts extends StatelessWidget {
  const _Fonts({required this.model});

  final EmbossModel model;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors, draft = model.draft;
    final sample = draft.text.trim().split('\n').first;
    Widget card({required Widget child, required String name, required bool selected, required VoidCallback onTap}) => Semantics(
      button: true,
      selected: selected,
      label: name,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? colors.primaryContainer : colors.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minWidth: 72, maxWidth: 150, minHeight: 64),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                SizedBox(height: 32, child: Center(child: child)),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: selected ? colors.onPrimaryContainer : colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return FadedRow(
      child: Row(
        spacing: 8,
        children: [
          const SizedBox(width: 2),
          for (final font in model.fonts)
            card(
              name: font.name,
              selected: font.path == draft.font,
              onTap: () => model.change('font', draft.copyWith(font: font.path)),
              child: _Sample(
                text: sample.isEmpty ? 'Abc' : sample,
                file: font.file,
                color: font.path == draft.font ? colors.onPrimaryContainer : colors.onSurface,
              ),
            ),
          card(
            name: 'Ajouter une police',
            selected: false,
            onTap: model.addFont,
            child: Icon(Icons.add, color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// A few letters in the font of a file.
class _Sample extends StatelessWidget {
  const _Sample({required this.text, required this.file, required this.color});

  final String text, file;
  final Color color;

  /// A font stays known to the app once read.
  static final _read = <String, Future<void>>{};

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _read[file] ??= (FontLoader(file)..addFont(File(file).readAsBytes().then(ByteData.sublistView))).load(),
    builder: (context, read) => read.connectionState != ConnectionState.done
        ? const SizedBox(width: 40)
        : FitText(
            text,
            style: TextStyle(fontFamily: read.hasError ? null : file, fontSize: 20, height: 1.2, color: color),
          ),
  );
}
