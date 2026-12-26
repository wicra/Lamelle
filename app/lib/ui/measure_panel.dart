import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../state/measure.dart';
import 'widgets.dart';

/// Lengths, diameters and angles of what is touched on the plate.
class MeasurePanel extends StatelessWidget {
  const MeasurePanel({super.key});

  /// Those of the marks on the plate.
  static const _colors = [Color(0xFFFA8C1A), Color(0xFF339EFF)];

  @override
  Widget build(BuildContext context) {
    final model = context.studio.measure;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final result = model.result, features = result?.features ?? const <Feature>[];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ToolTitle(
              detail: 'Mesurer',
              actions: [
                FilterChip(
                  label: const Text('Point libre', semanticsLabel: 'Point libre : exactement sous le doigt, sans chercher les angles et les arêtes'),
                  tooltip: 'Exactement sous le doigt, sans chercher les angles et les arêtes',
                  selected: model.free,
                  onSelected: model.setFree,
                ),
                const SizedBox(width: 4),
              ],
            ),
            if (features.isEmpty)
              const PanelText('Touchez un angle, une arête, un trou ou une face. Avec un second, vous aurez l’écart entre les deux.')
            else ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final (i, feature) in features.indexed)
                      InputChip(
                        avatar: CircleAvatar(backgroundColor: _colors[i]),
                        label: Text(_name(feature)),
                        deleteButtonTooltipMessage: 'Enlever',
                        onDeleted: () => model.remove(i),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: Wrap(
                  spacing: 28,
                  runSpacing: 8,
                  children: [for (final (value, name) in features.length == 1 ? _alone(features.first) : _between(result!)) _Value(value, name)],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: model.size == null
                            ? features.length == 1
                                  ? const Padding(padding: EdgeInsets.only(left: 8), child: Text('Touchez autre chose pour l’écart.'))
                                  : const SizedBox.shrink()
                            : TextButton.icon(
                                icon: const Icon(Icons.aspect_ratio, size: 18),
                                label: const FitText('Mettre à la taille'),
                                onPressed: () => _resize(context, model),
                              ),
                      ),
                    ),
                    TextButton(onPressed: model.clear, child: const Text('Recommencer')),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 4),
          ],
        );
      },
    );
  }

  static String _mm(double v) => '${formatNumber(v, 2)} mm';
  static String _degrees(double v) => '${formatNumber(v)}°';

  static String _name(Feature f) => switch (f.kind) {
    FeatureKind.corner => 'Angle',
    FeatureKind.point => 'Point',
    FeatureKind.edge => 'Arête',
    FeatureKind.circle => 'Cercle',
    FeatureKind.wall => f.hollow ? 'Trou' : 'Cylindre',
    FeatureKind.ball => f.hollow ? 'Creux' : 'Boule',
    FeatureKind.face => 'Face',
  };

  static List<(String, String)> _alone(Feature f) => [
    if (f.length case final v?) (_mm(v), 'longueur'),
    if (f.diameter case final v?) ...[(_mm(v), 'diamètre'), (_mm(v / 2), 'rayon')],
    if (f.area case final v?) ...[(v < 10000 ? '${formatNumber(v)} mm²' : '${formatNumber(v / 100)} cm²', 'surface'), (_degrees(f.slope!), 'pente')],
    if (f.kind == FeatureKind.corner || f.kind == FeatureKind.point) (_mm(f.point![2]), 'au-dessus du plateau'),
  ];

  static List<(String, String)> _between(Measured m) => [
    if (m.axes case final v?) (_mm(v), 'entre les axes'),
    if (m.distance case final v? when m.axes == null || (v - m.axes!).abs() > .005) (_mm(v), m.axes == null ? 'écart' : 'entre les centres'),
    if (m.perpendicular case final v?) (_mm(v), 'à la perpendiculaire'),
    if (m.angle case final v?) (_degrees(v), 'angle'),
    // Only when it goes askew: along one side of the plate, they say nothing more.
    if (m.delta case final d? when d.where((v) => v > .005).length > 1) (d.map((v) => formatNumber(v, 2)).join(' · '), 'en X · Y · Z'),
    if (m.distance == null && m.angle == null) ('0 mm', 'écart'),
  ];

  Future<void> _resize(BuildContext context, MeasureModel model) async {
    final now = model.size!;
    final text = await showDialog<double>(
      context: context,
      builder: (_) => _WantedSize(now: now),
    );
    if (text != null && (text - now).abs() > 1e-3) await model.resize(text);
  }
}

class _Value extends StatelessWidget {
  const _Value(this.value, this.name);

  final String value, name;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
        Text(name, style: TextStyle(fontSize: 12.5, color: context.colors.onSurfaceVariant)),
      ],
    ),
  );
}

/// What the measure should be: the object follows.
class _WantedSize extends StatefulWidget {
  const _WantedSize({required this.now});

  final double now;

  @override
  State<_WantedSize> createState() => _WantedSizeState();
}

class _WantedSizeState extends State<_WantedSize> {
  late final _text = TextEditingController(text: formatNumber(widget.now, 2));

  @override
  void initState() {
    super.initState();
    _text
      ..selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length)
      ..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  double? get _wanted {
    final value = double.tryParse(_text.text.trim().replaceFirst(',', '.'));
    return value != null && value > 0 && value < 10000 ? value : null;
  }

  @override
  Widget build(BuildContext context) {
    final wanted = _wanted, percent = wanted == null ? null : wanted / widget.now * 100;
    return AlertDialog(
      title: const Text('Mettre à la taille'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Combien cette mesure doit-elle faire ? Tout l’objet suit, dans les mêmes proportions.'),
          const SizedBox(height: 14),
          TextField(
            controller: _text,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(suffixText: 'mm', helperText: percent == null ? ' ' : 'L’objet sera à ${formatNumber(percent)} % de sa taille.'),
            onSubmitted: (_) => closePage(context, _wanted),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => closePage(context), child: const Text('Annuler')),
        TextButton(onPressed: wanted == null ? null : () => closePage(context, wanted), child: const Text('Appliquer')),
      ],
    );
  }
}
