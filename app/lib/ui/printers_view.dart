import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../printer/centauri2.dart';
import '../printer/link.dart';
import '../state/printers.dart';
import '../state/studio.dart';
import 'widgets.dart';

/// The printers of the user on the local network.
class PrintersPage extends StatelessWidget {
  const PrintersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final list = studio.savedPrinters;
    return Scaffold(
      appBar: AppBar(title: const Text('Mes imprimantes')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => openPage<void>(context, const AddPrinterPage()),
        icon: const Icon(Icons.add),
        label: const Text('Ajouter'),
      ),
      body: SafeArea(
        child: list.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text('Ajoutez votre imprimante pour lancer et suivre vos impressions depuis le téléphone.', textAlign: TextAlign.center),
                ),
              )
            : ListView(
                children: [
                  for (final (i, p) in list.indexed)
                    ListTile(
                      leading: const Icon(Icons.print_outlined),
                      title: Text(p.name),
                      subtitle: Text('${p.kind.label} · ${p.host}'),
                      onTap: () => openPage<void>(context, MonitorPage(printer: p)),
                      trailing: PopupMenuButton<String>(
                        onSelected: (choice) async {
                          if (choice == 'edit') {
                            await openPage<void>(context, AddPrinterPage(index: i));
                          } else if (await confirm(context, 'Oublier « ${p.name} » ?', yes: 'Oublier') ?? false) {
                            await studio.savePrinters([...list]..removeAt(i));
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'edit', child: Text('Modifier')),
                          PopupMenuItem(value: 'delete', child: Text('Oublier')),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class AddPrinterPage extends StatefulWidget {
  const AddPrinterPage({super.key, this.index});

  /// The printer to change, or none to add one.
  final int? index;

  @override
  State<AddPrinterPage> createState() => _AddPrinterPageState();
}

class _AddPrinterPageState extends State<AddPrinterPage> {
  late final Studio _studio = context.readStudio;
  late final SavedPrinter? _old = widget.index == null ? null : _studio.savedPrinters[widget.index!];
  late PrinterKind _kind = _old?.kind ?? PrinterKind.centauri2;
  late final _name = TextEditingController(text: _old?.name);
  late final _host = TextEditingController(text: _old?.host);
  late final _code = TextEditingController(text: _old?.code);
  String? _serial;
  List<({String host, String serial, String name})> _found = const [];
  bool _searching = false, _testing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_old == null) _search();
  }

  @override
  void dispose() {
    _name.dispose();
    _host.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() => _searching = true);
    final found = await Centauri2.search();
    if (mounted) {
      setState(() {
        _searching = false;
        _found = found;
      });
    }
  }

  Future<void> _save() async {
    final host = _host.text.trim().replaceFirst(RegExp('^https?://'), '').replaceAll('/', '');
    if (host.isEmpty) return setState(() => _error = 'Indiquez l’adresse de l’imprimante.');
    final printer = SavedPrinter(
      kind: _kind,
      name: _name.text.trim().isEmpty ? _kind.label.split(' /').first.split(' (').first : _name.text.trim(),
      host: host,
      code: _code.text.trim(),
      serial: _serial,
    );
    setState(() {
      _testing = true;
      _error = null;
    });
    final link = printer.connect();
    try {
      await link.status();
    } on PrinterException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
      final keep = await confirm(context, '${e.message}\n\nL’enregistrer quand même ?', title: 'Imprimante injoignable', yes: 'Enregistrer', no: 'Corriger');
      if (keep != true) return;
    } finally {
      unawaited(link.close());
      if (mounted) setState(() => _testing = false);
    }
    final list = _studio.savedPrinters;
    if (widget.index == null) {
      list.add(printer);
    } else {
      list[widget.index!] = printer;
    }
    await _studio.savePrinters(list);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.index == null ? 'Ajouter une imprimante' : 'Modifier l’imprimante')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<PrinterKind>(
            showSelectedIcon: false,
            segments: [
              for (final kind in PrinterKind.values)
                ButtonSegment(
                  value: kind,
                  label: Text(kind.label, textAlign: TextAlign.center),
                ),
            ],
            selected: {_kind},
            onSelectionChanged: (value) => setState(() => _kind = value.first),
          ),
          const SizedBox(height: 16),
          if (_kind == PrinterKind.centauri2) ...[
            const Text('Sur l’écran de l’imprimante, ouvrez Réglages puis Réseau et activez le mode « LAN uniquement ». Notez le code d’accès.'),
            const SizedBox(height: 12),
            for (final p in _found)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.wifi),
                title: Text(p.name),
                subtitle: Text(p.host),
                trailing: _serial == p.serial ? const Icon(Icons.check) : null,
                onTap: () => setState(() {
                  _host.text = p.host;
                  _serial = p.serial;
                  if (_name.text.isEmpty) _name.text = p.name;
                }),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _searching ? null : _search,
                icon: _searching ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh),
                label: Text(_searching ? 'Recherche sur le Wi-Fi…' : (_found.isEmpty ? 'Aucune trouvée, chercher à nouveau' : 'Chercher à nouveau')),
              ),
            ),
            const SizedBox(height: 8),
          ],
          TextField(
            controller: _host,
            keyboardType: TextInputType.url,
            autocorrect: false,
            onChanged: (_) => _serial = null,
            decoration: const InputDecoration(labelText: 'Adresse', hintText: '192.168.1.42'),
          ),
          const SizedBox(height: 12),
          if (_kind == PrinterKind.centauri2) ...[
            TextField(
              controller: _code,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Code d’accès', hintText: '123456'),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Nom'),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: TextStyle(color: context.colors.error)),
            ),
          const SizedBox(height: 20),
          FilledButton(onPressed: _testing ? null : _save, child: Text(_testing ? 'Connexion…' : 'Enregistrer')),
        ],
      ),
    ),
  );
}

/// Follows a print, with its controls.
class MonitorPage extends StatefulWidget {
  const MonitorPage({super.key, required this.printer});

  final SavedPrinter printer;

  @override
  State<MonitorPage> createState() => _MonitorPageState();
}

class _MonitorPageState extends State<MonitorPage> with WidgetsBindingObserver {
  late final PrinterLink _link = widget.printer.connect();
  PrinterStatus? _status;
  String? _error;
  Timer? _timer;
  bool _asking = false, _acting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The printer has few connections: do not keep one from the background.
    if (state == AppLifecycleState.paused) {
      _timer?.cancel();
      unawaited(_link.close());
    } else if (state == AppLifecycleState.resumed && !(_timer?.isActive ?? false)) {
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    unawaited(_link.close());
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_asking) return;
    _asking = true;
    try {
      final status = await _link.status();
      if (mounted) {
        setState(() {
          _status = status;
          _error = null;
        });
      }
    } on PrinterException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      _asking = false;
    }
  }

  Future<void> _act(Future<void> Function() action) async {
    setState(() => _acting = true);
    try {
      await action();
      await _refresh();
    } on PrinterException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    final active = s?.state == PrinterState.printing || s?.state == PrinterState.paused;
    Widget temperature(IconData icon, String name, double? now, double? target) => Expanded(
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon),
        title: Text(now == null ? '–' : '${formatNumber(now, 0)} °C${target != null && target > 0 ? ' / ${formatNumber(target, 0)}' : ''}'),
        subtitle: Text(name),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(widget.printer.name)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(
                  children: [
                    Icon(Icons.wifi_off, color: context.colors.error),
                    const SizedBox(width: 12),
                    Expanded(child: Text(_error!)),
                  ],
                ),
              ),
            if (s == null && _error == null)
              const Center(
                child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()),
              ),
            if (s != null) ...[
              Center(
                child: SizedBox.square(
                  dimension: 190,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CircularProgressIndicator(
                        value: active ? (s.progress ?? 0) / 100 : 0,
                        strokeWidth: 12,
                        strokeCap: StrokeCap.round,
                        backgroundColor: context.colors.surfaceContainerHigh,
                      ),
                      Center(
                        child: Text(
                          active ? '${(s.progress ?? 0).floor()} %' : _name(s.state),
                          style: active ? context.texts.displaySmall : context.texts.titleLarge,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              if (s.file != null && active) Text(s.file!, textAlign: TextAlign.center, style: context.texts.titleMedium),
              if (active)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    [
                      if (s.state == PrinterState.paused) 'en pause',
                      if (s.layer != null) 'couche ${s.layer}${s.totalLayers != null ? ' sur ${s.totalLayers}' : ''}',
                      if (s.remaining != null) 'encore ${formatDuration(s.remaining!)}',
                    ].join(' · '),
                    textAlign: TextAlign.center,
                  ),
                ),
              const SizedBox(height: 18),
              Row(
                children: [
                  temperature(Icons.local_fire_department_outlined, 'buse', s.nozzle, s.nozzleTarget),
                  temperature(Icons.grid_on, 'plateau', s.bed, s.bedTarget),
                ],
              ),
              const SizedBox(height: 18),
              if (active)
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _acting ? null : () => _act(s.state == PrinterState.paused ? _link.resume : _link.pause),
                        icon: Icon(s.state == PrinterState.paused ? Icons.play_arrow : Icons.pause),
                        label: Text(s.state == PrinterState.paused ? 'Reprendre' : 'Pause'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(foregroundColor: context.colors.error, minimumSize: const Size(0, 48)),
                        onPressed: _acting
                            ? null
                            : () async {
                                final sure = await confirm(
                                  context,
                                  'L’impression en cours sera perdue.',
                                  title: 'Arrêter l’impression ?',
                                  yes: 'Arrêter',
                                  no: 'Continuer',
                                );
                                if (sure ?? false) await _act(_link.stop);
                              },
                        icon: const Icon(Icons.stop),
                        label: const Text('Arrêter'),
                      ),
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }

  static String _name(PrinterState state) => switch (state) {
    PrinterState.idle => 'Prête',
    PrinterState.printing => 'Imprime',
    PrinterState.paused => 'En pause',
    PrinterState.busy => 'Occupée',
    PrinterState.error => 'Erreur',
  };
}

/// Sends the G-code of the plate to a printer.
class PrintSheet extends StatefulWidget {
  const PrintSheet({super.key});

  @override
  State<PrintSheet> createState() => _PrintSheetState();
}

class _PrintSheetState extends State<PrintSheet> {
  late final Studio _studio = context.readStudio;
  late final List<SavedPrinter> _printers = [
    for (final p in _studio.savedPrinters)
      if (p.suits(_studio.presets.printerModel)) p,
  ];
  int _printer = 0;
  bool _level = true, _empty = false;
  late final Map<int, int> _trays = {for (final (i, f) in _studio.result!.filaments.indexed) f.slot: i % 4};
  double? _progress;
  String? _error;

  Future<void> _send({required bool start}) async {
    setState(() {
      _progress = 0;
      _error = null;
    });
    final printer = _printers[_printer];
    final link = printer.connect();
    try {
      await sendToPrinter(
        link,
        File(_studio.result!.path),
        printerFileName(_studio.result!.name),
        start: start,
        levelBed: _level,
        trays: _trays.length > 1 ? _trays : const {},
        progress: (part) {
          if (mounted) setState(() => _progress = part);
        },
      );
      if (!mounted) return;
      _studio.notify(start ? 'Impression lancée.' : 'Fichier envoyé à l’imprimante.');
      final navigator = Navigator.of(context);
      final studio = _studio;
      navigator.pop();
      if (start) {
        unawaited(
          navigator.push<void>(
            MaterialPageRoute(
              builder: (_) => StudioScope(
                studio: studio,
                child: MonitorPage(printer: printer),
              ),
            ),
          ),
        );
      }
    } on PrinterException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _progress = null;
        });
      }
    } finally {
      unawaited(link.close());
    }
  }

  @override
  Widget build(BuildContext context) {
    final model = _studio.presets.shortPrinter;
    if (_printers.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Aucune imprimante enregistrée ne correspond à « $model », pour laquelle ce plateau est découpé.'),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                Navigator.pop(context);
                openPage<void>(context, const AddPrinterPage());
              },
              child: const Text('Ajouter une imprimante'),
            ),
          ],
        ),
      );
    }
    final colors = _studio.presets.filaments;
    final sending = _progress != null;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      children: [
        RadioGroup<int>(
          groupValue: _printer,
          onChanged: (value) => setState(() => _printer = value ?? 0),
          child: Column(
            children: [
              for (final (i, p) in _printers.indexed)
                RadioListTile<int>(contentPadding: EdgeInsets.zero, value: i, title: Text(p.name), subtitle: Text(p.host)),
            ],
          ),
        ),
        if (_trays.length > 1) ...[
          const Text('Emplacement de chaque filament dans le chargeur'),
          for (final slot in _trays.keys)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  FilamentDot(color: colors[slot].color, label: '${slot + 1}'),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SegmentedButton<int>(
                      showSelectedIcon: false,
                      segments: [for (var tray = 0; tray < 4; tray++) ButtonSegment(value: tray, label: Text('${tray + 1}'))],
                      selected: {_trays[slot]!},
                      onSelectionChanged: (value) => setState(() => _trays[slot] = value.first),
                    ),
                  ),
                ],
              ),
            ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Mesurer le plateau avant'),
          value: _level,
          onChanged: sending ? null : (value) => setState(() => _level = value),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Le plateau de l’imprimante est vide'),
          value: _empty,
          onChanged: sending ? null : (value) => setState(() => _empty = value ?? false),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!, style: TextStyle(color: context.colors.error)),
          ),
        if (sending)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              children: [
                LinearProgressIndicator(value: _progress, minHeight: 8, borderRadius: BorderRadius.circular(4)),
                const SizedBox(height: 8),
                Text('Envoi… ${(_progress! * 100).round()} %'),
              ],
            ),
          )
        else ...[
          FilledButton.icon(onPressed: _empty ? () => _send(start: true) : null, icon: const Icon(Icons.play_arrow), label: const Text('Envoyer et imprimer')),
          TextButton(onPressed: () => _send(start: false), child: const Text('Envoyer sans lancer')),
        ],
      ],
    );
  }
}
