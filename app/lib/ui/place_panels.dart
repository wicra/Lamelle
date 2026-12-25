import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import 'widgets.dart';

const panelPadding = EdgeInsets.fromLTRB(16, 6, 16, 6);

/// Where the selection is. A part is placed from the corner of its object, as holes are on a drawing.
class MovePanel extends StatelessWidget {
  const MovePanel({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final held = studio.held, part = studio.part;
    final frame = part == null ? null : studio.scene.objectWith(part.id)!.around(part);
    final position = [for (var i = 0; i < 3; i++) (i == 2 ? held.min[i] : held.center[i]) - (frame?.min[i] ?? 0)];
    void move(List<double> delta) => studio.edit('move', {...studio.target, 'delta': delta});
    Widget button(IconData icon, String label, VoidCallback onPressed) => TextButton.icon(icon: Icon(icon, size: 18), label: Text(label), onPressed: onPressed);
    return Padding(
      padding: panelPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              for (final (i, name) in const ['X', 'Y', 'Hauteur'].indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: NumberField(
                    label: name,
                    unit: narrowUnit(context, 'mm'),
                    value: fieldNumber(position[i]),
                    onChanged: (v) => move([for (var k = 0; k < 3; k++) k == i ? double.parse(v) - position[k] : 0]),
                  ),
                ),
              ],
            ],
          ),
          if (frame == null)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                button(Icons.filter_center_focus, 'Au centre', () {
                  final size = studio.presets.size;
                  move([size[0] / 2 - position[0], size[1] / 2 - position[1], 0]);
                }),
                button(Icons.vertical_align_bottom, 'Poser sur le plateau', () => studio.edit('drop', {...studio.target, 'auto': true})),
              ],
            )
          else ...[
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                button(Icons.filter_center_focus, 'Au milieu', () => move([for (var i = 0; i < 3; i++) (frame.min[i] + frame.max[i]) / 2 - held.center[i]])),
                button(Icons.vertical_align_top, 'Dessus', () => move([0, 0, frame.max[2] - held.min[2]])),
                button(Icons.vertical_align_bottom, 'En bas', () => move([0, 0, frame.min[2] - held.min[2]])),
              ],
            ),
            Text('Depuis le coin avant gauche de l’objet.', style: TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant)),
          ],
        ],
      ),
    );
  }
}

class RotatePanel extends StatefulWidget {
  const RotatePanel({super.key});

  @override
  State<RotatePanel> createState() => _RotatePanelState();
}

class _RotatePanelState extends State<RotatePanel> {
  int _axis = 2;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    void turn(double angle) => studio.edit('rotate', {
      ...studio.target,
      'axis': [for (var i = 0; i < 3; i++) i == _axis ? 1 : 0],
      'angle': angle,
    });
    return Padding(
      padding: panelPadding,
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 0, label: Text('X')),
                    ButtonSegment(value: 1, label: Text('Y')),
                    ButtonSegment(value: 2, label: Text('Z')),
                  ],
                  selected: {_axis},
                  onSelectionChanged: (value) => setState(() => _axis = value.first),
                ),
              ),
              const SizedBox(width: 10),
              NumberField(width: 104, label: 'Angle', unit: '°', value: '0', onChanged: (v) => turn(double.parse(v))),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              for (final angle in const [-90, -45, -15, 15, 45, 90])
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => turn(angle.toDouble()),
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12), child: Text('${angle > 0 ? '+' : '−'}${angle.abs()}°')),
                ),
              TextButton(onPressed: () => studio.edit('reset', studio.target), child: const Text('Origine')),
            ],
          ),
        ],
      ),
    );
  }
}

class ScalePanel extends StatefulWidget {
  const ScalePanel({super.key});

  @override
  State<ScalePanel> createState() => _ScalePanelState();
}

class _ScalePanelState extends State<ScalePanel> {
  bool _locked = true;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final held = studio.held, part = studio.part;
    // Neither straight nor a quarter turned: one dimension alone would make it askew.
    final locked = _locked || !held.square;
    // Along these axes, or all of them.
    void scale(double ratio, [Set<int> axes = const {0, 1, 2}]) {
      if (!(ratio > 0)) return;
      studio.edit('scale', {
        ...studio.target,
        'by': [for (var i = 0; i < 3; i++) axes.contains(i) ? ratio : 1],
      });
    }

    Widget size(String name, int axis, Set<int> axes) => Expanded(
      child: NumberField(
        label: name,
        unit: narrowUnit(context, 'mm'),
        value: fieldNumber(held.size[axis]),
        onChanged: (v) => scale(double.parse(v) / held.size[axis], axes),
      ),
    );

    return Padding(
      padding: panelPadding,
      child: Column(
        children: [
          Row(
            children: [
              if (held.round) ...[
                size('Diamètre', 0, const {0, 1}),
                const SizedBox(width: 8),
                size('Hauteur', 2, const {2}),
              ] else ...[
                for (final (i, name) in const ['X', 'Y', 'Z'].indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  size(name, i, locked ? const {0, 1, 2} : {i}),
                ],
                IconButton(
                  tooltip: held.square ? 'Garder les proportions' : 'Tourné : ses proportions sont gardées',
                  isSelected: locked,
                  icon: const Icon(Icons.link_off),
                  selectedIcon: Icon(Icons.link, color: held.square ? context.colors.primary : null),
                  onPressed: held.square ? () => setState(() => _locked = !_locked) : null,
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              NumberField(
                width: 104,
                label: 'Taille',
                unit: '%',
                value: fieldNumber(held.scale[0] * 100, 1),
                onChanged: (v) => scale(double.parse(v) / 100 / held.scale[0]),
              ),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      if (part == null) TextButton(onPressed: () => studio.edit('fit', studio.target), child: const Text('Remplir')),
                      if (part?.role == Role.negative) TextButton(onPressed: () => studio.edit('pierce', studio.target), child: const Text('Traverser')),
                      for (final (i, name) in const ['X', 'Y', 'Z'].indexed)
                        TextButton(onPressed: () => studio.edit('mirror', {...studio.target, 'axis': i}), child: Text('Miroir $name')),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
