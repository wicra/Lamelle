import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../state/preview_model.dart';
import 'widgets.dart';

/// What happens just before the layer shown: a pause, another filament, some G-code.
class LayerSheet extends StatefulWidget {
  const LayerSheet({super.key, required this.model});

  final PreviewModel model;

  @override
  State<LayerSheet> createState() => _LayerSheetState();
}

class _LayerSheetState extends State<LayerSheet> {
  PreviewModel get model => widget.model;

  /// Objects printed one after the other have no common layers.
  bool _oneByOne = false;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    final config = ConfigValues(await context.readStudio.engine.call('config', {'type': 'print'}) as Json);
    if (mounted) setState(() => _oneByOne = config.text('print_sequence') == 'by object');
  }

  Future<void> _put(String? type, {double? z, int filament = 1, String text = ''}) async {
    final studio = context.readStudio;
    final done = await studio.setLayerCode(z ?? model.info!.layers[model.high], type, filament: filament, text: text);
    if (!done || type == null || !mounted) return;
    Navigator.pop(context);
    studio.notify(switch (type) {
      'pause' => 'L’imprimante s’arrêtera avant cette couche. Redécoupez pour l’appliquer.',
      'filament' => 'Le filament changera à cette couche. Redécoupez pour l’appliquer.',
      _ => 'G-code ajouté avant cette couche. Redécoupez pour l’appliquer.',
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final studio = context.studio;
      final info = model.info;
      if (info == null || info.layers.isEmpty) return const SizedBox.shrink();
      final layer = model.high, z = info.layers[layer];
      final codes = studio.scene.layerCodes;
      final here = codes.where((c) => (c.z - z).abs() < .01).firstOrNull;
      final slots = studio.presets.filaments;
      final single = studio.scene.usedFilaments.length < 2;
      // From the start of the print to the start of this layer.
      final before = (studio.result?.prepareTime ?? Duration.zero) + Duration(seconds: info.layerTimes.take(layer).fold(0.0, (sum, t) => sum + t).round());
      final possible = layer > 0 && !_oneByOne;
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Avant la couche ${layer + 1}', style: context.texts.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
                      Text(
                        'à ${formatNumber(z, 2)} mm, après ${formatDuration(before)} d’impression',
                        style: TextStyle(color: context.colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                NumberField(
                  width: 96,
                  label: 'Couche',
                  value: '${layer + 1}',
                  onChanged: (v) {
                    final to = double.parse(v).round() - 1;
                    model.setLayers(0, to);
                  },
                ),
              ],
            ),
          ),
          if (!possible)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Text(
                _oneByOne
                    ? 'Rien ne peut être ajouté ici quand les objets sont imprimés l’un après l’autre.'
                    : 'L’impression commence à cette couche. Choisissez-en une plus haute.',
              ),
            ),
          ListTile(
            enabled: possible,
            leading: const Icon(Icons.pause_circle_outline),
            title: const Text('Mettre en pause'),
            subtitle: const Text('Pour poser un écrou, un aimant, ou changer la bobine'),
            trailing: here?.type == 'pause' ? Icon(Icons.check, color: context.colors.primary) : null,
            onTap: () => _put('pause'),
          ),
          ListTile(
            enabled: possible && single && slots.length > 1,
            leading: const Icon(Icons.format_color_fill),
            title: const Text('Continuer avec un autre filament'),
            subtitle: Text(
              slots.length < 2
                  ? 'Ajoutez d’abord un deuxième filament au plateau'
                  : single
                  ? 'Le haut de l’objet change de couleur'
                  : 'Possible quand les objets n’utilisent qu’un filament',
            ),
          ),
          if (possible && single && slots.length > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(68, 0, 16, 8),
              child: Wrap(
                spacing: 4,
                children: [
                  for (final (i, f) in slots.indexed)
                    DotButton(
                      name: 'Filament ${i + 1}, ${f.label}',
                      color: f.color,
                      label: '${i + 1}',
                      selected: here?.type == 'filament' && here?.filament == i + 1,
                      onTap: () => _put('filament', filament: i + 1),
                    ),
                ],
              ),
            ),
          ListTile(
            enabled: possible,
            leading: const Icon(Icons.code),
            title: const Text('Insérer du G-code'),
            trailing: here?.type == 'code' ? Icon(Icons.check, color: context.colors.primary) : null,
            onTap: () async {
              final text = await askText(context, 'G-code avant cette couche', initial: here?.text ?? '', action: 'Insérer', lines: 4);
              if (text != null && text.trim().isNotEmpty) await _put('code', text: text.trim());
            },
          ),
          if (codes.isNotEmpty) ...[
            const SectionTitle('Déjà prévu'),
            for (final c in codes)
              ListTile(
                leading: switch (c.type) {
                  'pause' => const Icon(Icons.pause_circle_outline),
                  'filament' => FilamentDot(color: slots.elementAtOrNull(c.filament - 1)?.color ?? Colors.grey, label: '${c.filament}', size: 26),
                  _ => const Icon(Icons.code),
                },
                title: Text(switch (c.type) {
                  'pause' => 'Pause',
                  'filament' => 'Filament ${c.filament}',
                  _ => c.text.split('\n').first,
                }),
                subtitle: Text('avant la couche ${model.layerAt(c.z) + 1}, à ${formatNumber(c.z, 2)} mm'),
                trailing: IconButton(
                  tooltip: 'Retirer',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _put(null, z: c.z),
                ),
                onTap: () => model.setLayers(0, model.layerAt(c.z)),
              ),
          ],
        ],
      );
    },
  );
}
