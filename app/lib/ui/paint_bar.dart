import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state/studio.dart';
import 'theme.dart';
import 'widgets.dart';

/// Tools of the painting in progress. Shown at the bottom of the plate.
class PaintBar extends StatefulWidget {
  const PaintBar({super.key, required this.kind});

  final PaintKind kind;

  @override
  State<PaintBar> createState() => _PaintBarState();
}

class _PaintBarState extends State<PaintBar> {
  static const _tools = [
    ('circle', Icons.brush_outlined, 'Pinceau'),
    ('sphere', Icons.circle_outlined, 'Boule'),
    ('smart', Icons.auto_fix_high, 'Face'),
    ('fill', Icons.format_color_fill, 'Remplir'),
    ('height', Icons.height, 'Hauteur'),
    ('triangle', Icons.change_history, 'Triangle'),
  ];

  late final Studio _studio = context.readStudio;
  late String _tool = widget.kind == PaintKind.color ? 'smart' : 'circle';
  late int _state = widget.kind == PaintKind.color ? (_studio.presets.filaments.length > 1 ? 2 : 1) : 1;
  double _radius = 3, _height = 2, _angle = 30, _overhang = 45;

  @override
  void initState() {
    super.initState();
    _send();
  }

  void _send() => unawaited(_studio.engine.call('paint.tool', {'tool': _tool, 'state': _state, 'radius': _radius, 'height': _height, 'angle': _angle}));

  void _set(VoidCallback change) {
    setState(change);
    _send();
  }

  Widget _slider(String label, String name, double value, double min, double max, String unit, ValueChanged<double> changed) => SlideField(
    label: label,
    labelWidth: MediaQuery.textScalerOf(context).scale(62),
    name: name,
    unit: unit,
    value: value,
    min: min,
    max: max,
    digits: unit == '°' ? 0 : 1,
    onChanged: (v) => _set(() => changed(v)),
  );

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final colors = studio.presets.filaments;
    final title = switch (widget.kind) {
      PaintKind.color => 'Couleurs',
      PaintKind.support => 'Supports',
      PaintKind.seam => 'Couture',
      PaintKind.fuzzy => 'Surface rugueuse',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) =>
                      box.maxWidth < 50 ? const SizedBox.shrink() : FitText(title, alignment: Alignment.centerLeft, style: context.texts.titleMedium),
                ),
              ),
              IconButton(tooltip: 'Annuler', onPressed: studio.paintUndo ? () => studio.paint('undo') : null, icon: const Icon(Icons.undo)),
              IconButton(tooltip: 'Rétablir', onPressed: studio.paintRedo ? () => studio.paint('redo') : null, icon: const Icon(Icons.redo)),
              IconButton(tooltip: 'Tout effacer', onPressed: () => studio.paint('clear'), icon: const Icon(Icons.layers_clear_outlined)),
              const SizedBox(width: 6),
              FilledButton(style: compactButton(context), onPressed: () => studio.endPainting(), child: const Text('Terminé')),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 6,
              children: [
                if (widget.kind == PaintKind.color) ...[
                  for (final (i, f) in colors.indexed)
                    DotButton(
                      name: 'Filament ${i + 1}, ${f.label}',
                      color: f.color,
                      label: '${i + 1}',
                      selected: _state == i + 1,
                      onTap: () => _set(() => _state = i + 1),
                    ),
                  if (colors.length < 16)
                    IconButton.filledTonal(
                      tooltip: 'Ajouter un filament',
                      icon: const Icon(Icons.add),
                      onPressed: () async {
                        await studio.addFilament();
                        _set(() => _state = studio.presets.filaments.length);
                      },
                    ),
                ] else ...[
                  ChoiceChip(
                    label: Text(switch (widget.kind) {
                      PaintKind.support => 'Avec support',
                      PaintKind.seam => 'Couture ici',
                      _ => 'Rugueux',
                    }),
                    selected: _state == 1,
                    onSelected: (_) => _set(() => _state = 1),
                  ),
                  if (widget.kind != PaintKind.fuzzy)
                    ChoiceChip(
                      label: Text(widget.kind == PaintKind.support ? 'Sans support' : 'Pas de couture'),
                      selected: _state == 2,
                      onSelected: (_) => _set(() => _state = 2),
                    ),
                ],
                ChoiceChip(label: const Text('Gomme'), selected: _state == 0, onSelected: (_) => _set(() => _state = 0)),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (id, icon, name) in _tools)
                  ToolButton(icon: icon, label: name, width: 58, selected: _tool == id, onTap: () => _set(() => _tool = id)),
              ],
            ),
          ),
          if (_tool == 'circle' || _tool == 'sphere') _slider('Taille', 'Rayon de l’outil', _radius, .4, 20, 'mm', (v) => _radius = v),
          if (_tool == 'height') _slider('Hauteur', 'Hauteur de la bande', _height, .1, 20, 'mm', (v) => _height = v),
          if (_tool == 'smart') _slider('Angle', 'Angle entre les facettes', _angle, 0, 90, '°', (v) => _angle = v),
          if (widget.kind == PaintKind.support)
            Row(
              children: [
                SizedBox(
                  width: MediaQuery.textScalerOf(context).scale(62),
                  child: const FitText('Surplomb', alignment: Alignment.centerLeft),
                ),
                Expanded(
                  child: Semantics(
                    label: 'Pente des surplombs à peindre',
                    child: Slider(
                      value: _overhang,
                      max: 89,
                      semanticFormatterCallback: (v) => '${v.round()} °',
                      onChanged: (v) => setState(() => _overhang = v),
                    ),
                  ),
                ),
                TextButton(onPressed: () => studio.paint('overhangs', {'angle': _overhang, 'state': _state}), child: Text('Peindre à ${_overhang.round()}°')),
              ],
            ),
        ],
      ),
    );
  }
}
