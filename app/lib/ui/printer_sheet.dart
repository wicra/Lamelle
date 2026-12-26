import 'package:material_ui/material_ui.dart';

import '../printer/link.dart';
import '../state/printers.dart';
import '../state/settings.dart';
import '../state/watch.dart';
import 'filaments_view.dart';
import 'monitor_page.dart';
import 'printer_widgets.dart';
import 'printers_view.dart';
import 'profiles_view.dart';
import 'theme.dart';
import 'welcome.dart';
import 'widgets.dart';

/// The printer of the plate, at the top of the screen, and what it is doing.
class PrinterChip extends StatelessWidget {
  const PrinterChip({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final presets = studio.presets;
    return ListenableBuilder(
      listenable: studio.watch,
      builder: (context, _) {
        final watch = studio.watch, status = watch.status;
        final live = status == null ? null : describePrint(status);
        final wrong = status?.problems.firstOrNull;
        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (wrong != null) ...[
                  Icon(Icons.error, size: 28, color: context.colors.error),
                  const SizedBox(width: 10),
                ] else if (live != null) ...[
                  SizedBox.square(
                    dimension: 28,
                    child: CircularProgressIndicator(
                      value: (status!.progress ?? 0) / 100,
                      strokeWidth: 4,
                      strokeCap: StrokeCap.round,
                      backgroundColor: context.colors.surfaceContainerHighest,
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              presets.shortPrinter,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          if (status != null && live == null && wrong == null) ...[
                            const SizedBox(width: 7),
                            Semantics(
                              label: stateName(status.state),
                              child: Icon(Icons.circle, size: 9, color: status.state == PrinterState.idle ? context.colors.tertiary : context.colors.primary),
                            ),
                          ],
                        ],
                      ),
                      Text(
                        wrong ?? live ?? ['buse ${presets.nozzle.replaceFirst('.', ',')}', if (presets.plateLabel.isNotEmpty) presets.plateLabel].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: wrong == null ? context.colors.onSurfaceVariant : context.colors.error),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.expand_more, size: 20),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The printer: what it does now, its profile, and its plate.
class PrinterSheet extends StatelessWidget {
  const PrinterSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final presets = studio.presets;
    void open(Widget page) {
      Navigator.pop(context);
      openPage<void>(context, page);
    }

    return ListView(
      shrinkWrap: true,
      children: [
        if (studio.linkedPrinter case final SavedPrinter printer)
          _LiveCard(
            key: ValueKey(printer.key),
            printer: printer,
            onFollow: () => open(MonitorPage(printer: printer)),
          )
        else if (studio.printerCanBeLinked)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Advice(
              kind: AdviceKind.note,
              lines: null,
              text: 'Reliez votre imprimante pour lancer et suivre vos impressions d’ici.',
              action: 'Relier',
              onAction: () => open(const AddPrinterPage()),
            ),
          ),
        ListTile(
          leading: const Icon(Icons.print_outlined),
          title: Text('${presets.shortPrinter}, buse ${presets.nozzle.replaceFirst('.', ',')} mm'),
          subtitle: Text('Volume ${presets.size.map((v) => formatNumber(v, 0)).join(' × ')} mm'),
          trailing: Text(
            'Changer',
            style: TextStyle(color: context.colors.primary, fontWeight: FontWeight.w600, fontSize: 14),
          ),
          onTap: () => open(const PrinterPage()),
        ),
        ListTile(
          leading: const Icon(Icons.precision_manufacturing_outlined),
          title: const Text('Réglages de la machine'),
          subtitle: presets.printerDirty ? const Text('Modifiés') : null,
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(const MachinePage()),
        ),
        if (studio.savedPrinters.isNotEmpty)
          ListTile(
            leading: const Icon(Icons.lan_outlined),
            title: const Text('Mes imprimantes'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => open(const PrintersPage()),
          ),
        if (presets.plates.isNotEmpty) ...[
          const SectionTitle('Plateau installé'),
          RadioGroup<String>(
            groupValue: presets.plate,
            onChanged: (value) {
              if (value != null) studio.choosePlate(value);
            },
            child: Column(
              children: [for (final p in presets.plates) RadioListTile<String>(value: p.value, title: Text(p.label))],
            ),
          ),
        ],
        const SizedBox(height: 12),
      ],
    );
  }
}

/// What the linked printer is doing, and the spools it holds.
class _LiveCard extends StatefulWidget {
  const _LiveCard({super.key, required this.printer, required this.onFollow});

  final SavedPrinter printer;
  final VoidCallback onFollow;

  @override
  State<_LiveCard> createState() => _LiveCardState();
}

class _LiveCardState extends State<_LiveCard> {
  late final PrinterWatch _watch = context.readStudio.watch;
  List<Tray> _trays = const [];

  @override
  void initState() {
    super.initState();
    _watch.trays().then((found) {
      if (mounted) setState(() => _trays = found);
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _watch,
    builder: (context, _) {
      final studio = context.readStudio;
      final status = _watch.status;
      final live = status == null ? null : describePrint(status);
      final full = _trays.where((t) => !t.isEmpty).toList();
      return Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
        decoration: BoxDecoration(color: context.colors.surfaceContainer, borderRadius: BorderRadius.circular(18)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.printer.name, style: context.texts.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(
                        live ?? (status == null ? 'Ne répond pas pour le moment' : stateName(status.state)),
                        style: TextStyle(color: context.colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(style: compactButton(context), onPressed: widget.onFollow, child: const Text('Suivre')),
              ],
            ),
            if (live != null) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: (status!.progress ?? 0) / 100, minHeight: 7, borderRadius: BorderRadius.circular(4)),
            ],
            for (final problem in status?.problems ?? const <String>[])
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Advice(text: problem, lines: null),
              ),
            if (full.isNotEmpty) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  for (final t in full)
                    Expanded(
                      child: Column(
                        children: [
                          FilamentDot(color: t.rgb == null ? context.colors.surfaceContainerHighest : Color(0xFF000000 | t.rgb!), size: 26),
                          const SizedBox(height: 4),
                          Text(
                            t.type.isEmpty ? t.name : t.type,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  TextButton(
                    onPressed: () async {
                      Navigator.pop(context);
                      if (await studio.useSpools(_trays)) studio.notify('Les bobines de l’imprimante sont reprises comme filaments.');
                    },
                    child: const Text('Utiliser ces\nbobines', textAlign: TextAlign.center),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
    },
  );
}

class MachinePage extends StatelessWidget {
  const MachinePage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const FitText('Réglages de la machine', alignment: Alignment.centerLeft)),
    body: SafeArea(
      child: SettingsHost(
        create: (s) => SettingsModel(s, 'printer'),
        header: context.studio.presets.printerDirty ? const DirtyActions(type: 'printer') : null,
      ),
    ),
  );
}

/// Shown once, after the first choice of a printer.
class LinkOffer extends StatelessWidget {
  const LinkOffer({super.key});

  @override
  Widget build(BuildContext context) {
    void add(PrinterKind kind) {
      Navigator.pop(context);
      openPage<void>(context, AddPrinterPage(kind: kind));
    }

    final direct = PrinterKind.values
        .where((k) => k != PrinterKind.homeAssistant)
        .firstWhere((k) => SavedPrinter(kind: k, name: '', host: '').suits(context.studio.presets.printerModel));
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      children: [
        Text('Relier votre ${context.studio.presets.shortPrinter} ?', style: context.texts.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text('Vous pourrez envoyer vos impressions et les suivre d’ici.', style: TextStyle(color: context.colors.onSurfaceVariant)),
        const SizedBox(height: 16),
        _Way(icon: Icons.wifi, title: 'En Wi-Fi', text: 'Le plus simple, à la maison.', onTap: () => add(direct)),
        if (direct == PrinterKind.centauri2) ...[
          const SizedBox(height: 10),
          _Way(
            icon: Icons.home_outlined,
            title: 'Par Home Assistant',
            text: 'De partout, si vous l’utilisez déjà.',
            onTap: () => add(PrinterKind.homeAssistant),
          ),
        ],
        const SizedBox(height: 8),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Plus tard')),
      ],
    );
  }
}

class _Way extends StatelessWidget {
  const _Way({required this.icon, required this.title, required this.text, required this.onTap});

  final IconData icon;
  final String title, text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: context.colors.surfaceContainer,
    borderRadius: BorderRadius.circular(16),
    clipBehavior: Clip.antiAlias,
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
      leading: Icon(icon, color: context.colors.primary),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(text),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    ),
  );
}
