import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../state/studio.dart';
import 'add_sheet.dart';
import 'widgets.dart';

/// "PrusaSlicer 2.9.0, pour MK4, buse 0,4 mm": what is known of where a G-code comes from.
String describeOrigin(Origin origin) => [
  if (origin.producer.isNotEmpty) 'Fait avec ${origin.producer}',
  if (origin.printer.isNotEmpty) 'pour ${origin.shortPrinter}',
  if (origin.nozzle > 0) 'buse ${formatNumber(origin.nozzle, 2)} mm',
].join(', ');

/// Why a G-code may not suit the printer chosen in the app. Null: it was made for it.
String? originDoubt(Origin origin, Presets presets) {
  if (origin.printer.isEmpty) return 'Ce fichier ne dit pas pour quelle imprimante il est fait.';
  if (origin.printer != presets.printerModel) return 'Ce fichier est fait pour ${origin.shortPrinter}, pas pour ${presets.shortPrinter}.';
  final nozzle = double.tryParse(presets.nozzle);
  if (origin.nozzle > 0 && nozzle != null && (origin.nozzle - nozzle).abs() > .01) {
    return 'Ce fichier est fait pour une buse de ${formatNumber(origin.nozzle, 2)} mm, pas de ${formatNumber(nozzle, 2)} mm.';
  }
  return null;
}

/// Under a plate that holds a G-code: nothing to set nor to slice.
class GcodeBar extends StatelessWidget {
  const GcodeBar({super.key});

  Future<void> _remove(Studio studio) async {
    final plates = studio.plates, name = plates.nameOf(studio.scene.plate);
    if (await plates.delete(studio.scene.plate)) studio.notify('« $name » est retiré.', action: (label: 'Annuler', onTap: studio.undo));
  }

  @override
  Widget build(BuildContext context) {
    final studio = context.studio, result = studio.result, origin = result?.origin;
    final name = studio.scene.shown!.file!.name, quiet = context.colors.onSurfaceVariant;
    final about = origin == null ? '' : describeOrigin(origin);
    final doubt = origin == null ? null : originDoubt(origin, studio.presets);
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 10),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: context.colors.secondaryContainer, borderRadius: BorderRadius.circular(13)),
                  child: Icon(Icons.layers, color: context.colors.onSecondaryContainer),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.texts.titleMedium!.copyWith(fontWeight: FontWeight.w700),
                      ),
                      if (about.isNotEmpty)
                        Text(
                          about,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: quiet),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (result != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
              child: Wrap(
                spacing: 14,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('${formatDuration(result.time)} · ${formatNumber(result.grams)} g · ${result.layers} couches'),
                  for (final f in result.filaments) _Filament(slot: f.slot, filament: studio.printedWith.elementAtOrNull(f.slot)),
                ],
              ),
            ),
          if (doubt != null) Advice(text: doubt),
          Row(
            children: [
              ToolButton(icon: Icons.add, label: 'Ajouter', onTap: () => openSheet<void>(context, const AddSheet())),
              ToolButton(icon: Icons.delete_outline, label: 'Retirer', onTap: () => _remove(studio)),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12), minimumSize: const Size(0, 54)),
                  onPressed: studio.busy ? null : () => studio.show(Stage.preview),
                  child: const FitText('Aperçu'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Its colour and what it is, as told by the file.
class _Filament extends StatelessWidget {
  const _Filament({required this.slot, required this.filament});

  final int slot;
  final FilamentSlot? filament;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      FilamentDot(color: filament?.color ?? Colors.grey, label: '${slot + 1}', size: 22),
      if (filament != null && filament!.type.isNotEmpty) ...[const SizedBox(width: 6), Text(filament!.type)],
    ],
  );
}
