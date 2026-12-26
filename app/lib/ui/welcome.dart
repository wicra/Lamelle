import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../brand.dart';
import '../engine/models.dart';
import 'logo.dart';
import 'profiles_view.dart';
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
        Builder(
          builder: (context) => ListView(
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
                  onTap: () => closePage(context, v.preset),
                ),
            ],
          ),
        ),
      );
      if (picked == null) return;
      preset = picked;
    }
    await _take(preset);
  }

  Future<void> _take(String preset) async {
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
    final studio = context.studio;
    final models = [...studio.printers]..sort((a, b) => _rank(a) != _rank(b) ? _rank(a) - _rank(b) : a.name.compareTo(b.name));
    // The profiles the user made come first.
    final own = studio.firstRun ? const <OwnPrinter>[] : studio.presets.ownPrinters;
    if (_choosing) return const Waiting();
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 210, mainAxisSpacing: 12, crossAxisSpacing: 12, mainAxisExtent: 172),
      itemCount: own.length + models.length,
      itemBuilder: (context, i) {
        if (i >= own.length) {
          final model = models[i - own.length];
          return _PrinterCard(cover: model.cover, name: model.name.replaceFirst('Elegoo ', ''), onTap: () => _choose(model));
        }
        final p = own[i];
        return _PrinterCard(
          cover: models.where((m) => m.name == p.model).firstOrNull?.cover ?? '',
          name: p.preset,
          detail: '${p.model.replaceFirst('Elegoo ', '')} · ${p.nozzle.replaceFirst('.', ',')}',
          onTap: () => _take(p.preset),
        );
      },
    );
  }
}

class _PrinterCard extends StatelessWidget {
  const _PrinterCard({required this.cover, required this.name, this.detail, required this.onTap});

  final String cover, name;
  final String? detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: context.colors.surfaceContainerLow,
    borderRadius: BorderRadius.circular(16),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Expanded(
              child: cover.isEmpty
                  ? const Icon(Icons.print_outlined, size: 56)
                  : Image.file(File(cover), cacheWidth: 360, errorBuilder: (_, _, _) => const Icon(Icons.print_outlined, size: 56)),
            ),
            const SizedBox(height: 8),
            Text(
              name,
              maxLines: detail == null ? 2 : 1,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (detail != null)
              Text(
                detail!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant),
              ),
          ],
        ),
      ),
    ),
  );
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
            child: Row(
              children: [
                const Logo(size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(appName, style: context.texts.headlineMedium!.copyWith(fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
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
    appBar: AppBar(title: const FitText('Imprimante', alignment: Alignment.centerLeft)),
    body: SafeArea(
      child: PrinterChoice(
        onChosen: (preset) async {
          if (await changePrinter(context, preset) && context.mounted) closePage(context);
        },
      ),
    ),
  );
}
