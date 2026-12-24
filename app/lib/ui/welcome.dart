import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../brand.dart';
import '../engine/models.dart';
import 'widgets.dart';

/// Choice of the printer: the first screen, and later from the plate.
class PrinterChoice extends StatefulWidget {
  const PrinterChoice({super.key, required this.onChosen});

  final Future<void> Function(String preset) onChosen;

  @override
  State<PrinterChoice> createState() => _PrinterChoiceState();
}

class _PrinterChoiceState extends State<PrinterChoice> {
  bool _choosing = false;

  Future<void> _choose(PrinterModel model) async {
    // Most printers are sold with a 0.4 nozzle.
    final usual = model.variants.where((v) => v.nozzle == '0.4').firstOrNull ?? model.variants.first;
    var preset = usual.preset;
    if (model.variants.length > 1) {
      final picked = await openSheet<String>(
        context,
        ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('Diamètre de la buse', style: context.texts.titleMedium),
            ),
            for (final v in model.variants)
              ListTile(
                title: Text('${v.nozzle.replaceFirst('.', ',')} mm'),
                subtitle: v == usual ? const Text('La plus courante') : null,
                onTap: () => Navigator.pop(context, v.preset),
              ),
          ],
        ),
      );
      if (picked == null) return;
      preset = picked;
    }
    if (!mounted) return;
    setState(() => _choosing = true);
    await widget.onChosen(preset);
    if (mounted) setState(() => _choosing = false);
  }

  /// Recent printers first.
  static int _rank(PrinterModel p) {
    const order = ['Centauri 2', 'Centauri Carbon 2', 'Centauri', 'Neptune 4', 'Neptune 3', 'OrangeStorm'];
    final at = order.indexWhere(p.name.contains);
    return at < 0 ? order.length : at;
  }

  @override
  Widget build(BuildContext context) {
    final models = [...context.studio.printers]..sort((a, b) => _rank(a) != _rank(b) ? _rank(a) - _rank(b) : a.name.compareTo(b.name));
    if (_choosing) return const Center(child: CircularProgressIndicator());
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 210, mainAxisSpacing: 12, crossAxisSpacing: 12, mainAxisExtent: 172),
      itemCount: models.length,
      itemBuilder: (context, i) => Material(
        color: context.colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _choose(models[i]),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Expanded(
                  child: models[i].cover.isEmpty
                      ? const Icon(Icons.print_outlined, size: 56)
                      : Image.file(File(models[i].cover), cacheWidth: 360, errorBuilder: (_, _, _) => const Icon(Icons.print_outlined, size: 56)),
                ),
                const SizedBox(height: 8),
                Text(
                  models[i].name.replaceFirst('Elegoo ', ''),
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 4),
            child: Text(appName, style: context.texts.headlineMedium!.copyWith(fontWeight: FontWeight.w800)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Quelle est votre imprimante ?', style: context.texts.titleMedium!.copyWith(color: context.colors.onSurfaceVariant)),
          ),
          Expanded(child: PrinterChoice(onChosen: context.readStudio.choosePrinter)),
        ],
      ),
    ),
  );
}

class PrinterPage extends StatelessWidget {
  const PrinterPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Imprimante')),
    body: SafeArea(
      child: PrinterChoice(
        onChosen: (preset) async {
          final navigator = Navigator.of(context);
          await context.readStudio.choosePrinter(preset);
          navigator.pop();
        },
      ),
    ),
  );
}
