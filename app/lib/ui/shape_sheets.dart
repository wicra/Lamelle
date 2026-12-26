import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import 'widgets.dart';

String countTriangles(int count) => count < 1000 ? '$count triangles' : '${formatNumber(count / 1000, count < 10000 ? 1 : 0)} k triangles';

/// An object or a part, to choose.
typedef Shape = ({int id, String name});

enum _Operation {
  union('Réunir', Icons.join_full),
  difference('Soustraire', Icons.join_left),
  intersection('Commun', Icons.join_inner);

  const _Operation(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// One shape out of two: objects of the plate, or parts of one of them.
class CombineSheet extends StatefulWidget {
  const CombineSheet({super.key, required this.first, required this.others, this.objects = false});

  final Shape first;
  final List<Shape> others;
  final bool objects;

  @override
  State<CombineSheet> createState() => _CombineSheetState();
}

class _CombineSheetState extends State<CombineSheet> {
  _Operation _operation = _Operation.difference;
  late Shape _other = widget.others.first;
  bool _swapped = false, _keep = false;

  @override
  Widget build(BuildContext context) {
    final (first, second) = _swapped ? (_other, widget.first) : (widget.first, _other);
    final keep = _keep && _operation != _Operation.union;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      children: [
        Text('Combiner', style: context.texts.titleLarge),
        if (widget.others.length > 1) ...[
          const SizedBox(height: 12),
          Text('${widget.first.name}, avec :'),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final other in widget.others)
                ChoiceChip(label: Text(other.name), showCheckmark: false, selected: other.id == _other.id, onSelected: (_) => setState(() => _other = other)),
            ],
          ),
        ],
        const SizedBox(height: 14),
        SegmentedButton<_Operation>(
          showSelectedIcon: false,
          segments: [for (final o in _Operation.values) ButtonSegment(value: o, icon: Icon(o.icon), label: FitText(o.label))],
          selected: {_operation},
          onSelectionChanged: (value) => setState(() => _operation = value.first),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Text(switch (_operation) {
                _Operation.union => '« ${first.name} » et « ${second.name} » ne feront plus qu’une seule forme.',
                _Operation.difference => '« ${second.name} » sera creusé dans « ${first.name} ».',
                _Operation.intersection => 'Il ne restera que ce que « ${first.name} » et « ${second.name} » ont en commun.',
              }),
            ),
            if (_operation == _Operation.difference)
              IconButton(tooltip: 'Inverser', onPressed: () => setState(() => _swapped = !_swapped), icon: const Icon(Icons.swap_vert)),
          ],
        ),
        if (_operation != _Operation.union)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Garder aussi « ${second.name} »'),
            value: _keep,
            onChanged: (on) => setState(() => _keep = on),
          ),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: () {
            final studio = context.readStudio;
            Navigator.pop(context);
            studio.edit('boolean', {
              'operation': _operation.name,
              'keep': keep,
              if (widget.objects) 'objects': [first.id, second.id] else ...{'volume': first.id, 'with': second.id},
            });
          },
          child: const Text('Combiner'),
        ),
      ],
    );
  }
}

/// What the numbers of a file were: they do not say it themselves.
class UnitSheet extends StatelessWidget {
  const UnitSheet({super.key, required this.objects});

  final List<SceneObject> objects;

  static const _units = {'mm': (1.0, 'Millimètres'), 'inch': (25.4, 'Pouces'), 'meter': (1000.0, 'Mètres')};

  @override
  Widget build(BuildContext context) {
    final object = objects.first, now = _units[object.unit]!.$1, size = object.instances.first.size;
    return ListView(
      shrinkWrap: true,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 2),
          child: Text('Unité du fichier', style: context.texts.titleLarge),
        ),
        const PanelText('Si l’objet est beaucoup trop petit ou trop grand, son fichier a sans doute été fait dans une autre unité.'),
        const SizedBox(height: 6),
        for (final MapEntry(key: unit, value: (factor, name)) in _units.entries)
          ListTile(
            title: Text(name),
            subtitle: Text('${size.map((v) => formatNumber(v * factor / now, 2)).join(' × ')} mm'),
            trailing: unit == object.unit ? Icon(Icons.check, color: context.colors.primary) : null,
            onTap: () {
              final studio = context.readStudio;
              Navigator.pop(context);
              if (unit == object.unit) return;
              studio.edit('units', {
                'objects': [for (final o in objects) o.id],
                'unit': unit,
              });
            },
          ),
        const SizedBox(height: 12),
      ],
    );
  }
}

/// Fewer triangles for the same shape.
class SimplifySheet extends StatefulWidget {
  const SimplifySheet({super.key, required this.target, required this.triangles});

  /// The objects or the part.
  final Map<String, Object?> target;
  final int triangles;

  @override
  State<SimplifySheet> createState() => _SimplifySheetState();
}

class _SimplifySheetState extends State<SimplifySheet> {
  double _keep = 50;

  @override
  Widget build(BuildContext context) => ListView(
    shrinkWrap: true,
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
    children: [
      Text('Alléger', style: context.texts.titleLarge),
      const SizedBox(height: 6),
      const Text('Moins de triangles : la découpe va plus vite. Les petits détails s’effacent en premier.'),
      const SizedBox(height: 10),
      SlideField(name: 'Triangles gardés', unit: '%', value: _keep, min: 5, max: 95, onChanged: (v) => setState(() => _keep = v.roundToDouble())),
      Text('${countTriangles(widget.triangles)}, puis ${countTriangles((widget.triangles * _keep / 100).round())}', textAlign: TextAlign.center),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: () {
          final studio = context.readStudio;
          Navigator.pop(context);
          studio.edit('simplify', {...widget.target, 'keep': _keep / 100});
        },
        child: const Text('Alléger'),
      ),
    ],
  );
}
