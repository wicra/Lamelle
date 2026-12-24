import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../printer/centauri2.dart';
import '../printer/home_assistant.dart';
import '../printer/link.dart';
import '../state/printers.dart';
import '../state/studio.dart';
import 'widgets.dart';

/// The printers of the user.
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
                      subtitle: Text('${p.kind.label} · ${p.place}'),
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
  late final _code = TextEditingController(text: _old?.kind == PrinterKind.homeAssistant ? '' : _old?.code);
  final _user = TextEditingController(), _password = TextEditingController();
  late bool _byToken = _old?.longLived ?? false;
  String? _serial;
  List<({String host, String serial, String name})> _found = const [];
  bool _searching = false, _testing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_old == null) unawaited(_search());
  }

  @override
  void dispose() {
    _name.dispose();
    _host.dispose();
    _code.dispose();
    _user.dispose();
    _password.dispose();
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

  Future<void> _keep(SavedPrinter printer) async {
    final list = _studio.savedPrinters;
    if (widget.index == null) {
      list.add(printer);
    } else {
      list[widget.index!] = printer;
    }
    await _studio.savePrinters(list);
    if (mounted) Navigator.pop(context);
  }

  /// Opens a session, then lets the user choose among the printers that Home Assistant knows.
  Future<void> _signIn() async {
    final old = _old?.kind == PrinterKind.homeAssistant ? _old : null;
    final name = _name.text.trim(), user = _user.text.trim(), token = _code.text.trim();
    final nothing = _byToken ? token.isEmpty : user.isEmpty && _password.text.isEmpty;
    // Only another name.
    if (old != null && nothing && _host.text.trim() == old.host) return _keep(old.renamed(name.isEmpty ? old.name : name));
    if (nothing) return setState(() => _error = _byToken ? 'Collez votre jeton.' : 'Indiquez votre identifiant et votre mot de passe.');
    setState(() {
      _testing = true;
      _error = null;
    });
    HomeAssistant? server;
    try {
      final url = await HomeAssistant.find(_host.text);
      final access = _byToken
          ? HomeAssistantAccess(token: token, longLived: true)
          : await HomeAssistant.signIn(
              url,
              user,
              _password.text,
              () async => mounted ? askText(context, 'Code de vérification en deux étapes', action: 'Valider') : null,
            );
      server = HomeAssistant(url, access);
      final found = await server.printers();
      if (!mounted) return;
      if (found.isEmpty) {
        throw const PrinterException('Aucune imprimante Elegoo dans ce Home Assistant. Il lui faut l’intégration « Elegoo Printer », à installer avec HACS.');
      }
      final chosen = found.length == 1
          ? found.single
          : await showDialog<({String entry, String name})>(
              context: context,
              builder: (context) => SimpleDialog(
                title: const Text('Quelle imprimante ?'),
                children: [for (final p in found) SimpleDialogOption(onPressed: () => Navigator.pop(context, p), child: Text(p.name))],
              ),
            );
      if (chosen == null) throw const PrinterException('Choisissez une imprimante.');
      await _keep(
        SavedPrinter(
          kind: PrinterKind.homeAssistant,
          name: name.isEmpty ? chosen.name : name,
          host: '$url',
          code: access.token,
          serial: chosen.entry,
          longLived: access.longLived,
        ),
      );
      _studio.notify('« ${name.isEmpty ? chosen.name : name} » est reliée par Home Assistant.');
    } on PrinterException catch (e) {
      // A session that no printer uses is not left open.
      unawaited(server?.signOut());
      if (mounted) setState(() => _error = e.message);
    } finally {
      unawaited(server?.close());
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _save() async {
    if (_kind == PrinterKind.homeAssistant) return _signIn();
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
      final keep = await confirm(context, '${e.message}\n\nL’enregistrer quand même ?', title: 'Connexion impossible', yes: 'Enregistrer', no: 'Corriger');
      if (keep != true) return;
    } finally {
      unawaited(link.close());
      if (mounted) setState(() => _testing = false);
    }
    await _keep(printer);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.index == null ? 'Ajouter une imprimante' : 'Modifier l’imprimante')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // The way to reach a printer does not change afterwards.
          if (_old == null)
            RadioGroup<PrinterKind>(
              groupValue: _kind,
              onChanged: (value) => setState(() {
                _kind = value!;
                _error = null;
              }),
              child: Column(
                children: [
                  for (final (kind, title, text) in const [
                    (PrinterKind.centauri2, 'Centauri 2 ou Carbon 2, en Wi-Fi', 'Directement, sur le même réseau que le téléphone.'),
                    (PrinterKind.homeAssistant, 'Par Home Assistant', 'De partout, même hors de chez vous, avec l’intégration Elegoo.'),
                    (PrinterKind.klipper, 'Klipper', 'Neptune 4 et autres imprimantes avec Moonraker.'),
                  ])
                    RadioListTile<PrinterKind>(contentPadding: EdgeInsets.zero, value: kind, title: Text(title), subtitle: Text(text)),
                ],
              ),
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
            decoration: InputDecoration(
              labelText: _kind == PrinterKind.homeAssistant ? 'Adresse de Home Assistant' : 'Adresse',
              hintText: _kind == PrinterKind.homeAssistant ? 'https://maison.exemple.fr' : '192.168.1.42',
            ),
          ),
          const SizedBox(height: 12),
          if (_kind == PrinterKind.homeAssistant) ..._account(),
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
          FilledButton(
            onPressed: _testing ? null : _save,
            child: Text(_testing ? 'Connexion…' : (_kind == PrinterKind.homeAssistant && _old == null ? 'Se connecter' : 'Enregistrer')),
          ),
        ],
      ),
    ),
  );

  List<Widget> _account() => [
    if (_old != null) ...[const Text('À remplir seulement pour vous reconnecter.'), const SizedBox(height: 12)],
    if (_byToken) ...[
      TextField(
        controller: _code,
        autocorrect: false,
        obscureText: true,
        decoration: const InputDecoration(labelText: 'Jeton d’accès'),
      ),
      const SizedBox(height: 6),
      const Text('Dans Home Assistant : votre profil, onglet Sécurité, « Jetons d’accès de longue durée ».'),
    ] else
      AutofillGroup(
        child: Column(
          children: [
            TextField(
              controller: _user,
              autocorrect: false,
              autofillHints: const [AutofillHints.username],
              decoration: const InputDecoration(labelText: 'Identifiant'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              autocorrect: false,
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              decoration: const InputDecoration(
                labelText: 'Mot de passe',
                helperText: 'Envoyé seulement à votre Home Assistant, et jamais gardé.',
                helperMaxLines: 3,
              ),
            ),
          ],
        ),
      ),
    Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        onPressed: () => setState(() => _byToken = !_byToken),
        child: Text(_byToken ? 'Utiliser mon mot de passe' : 'Utiliser un jeton à la place'),
      ),
    ),
    const SizedBox(height: 4),
  ];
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
                    Icon(Icons.cloud_off, color: context.colors.error),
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

  /// What the chosen printer said.
  PrinterLink? _link;
  PrinterStatus? _status;
  List<Tray> _changer = const [];

  late final List<int> _slots = [for (final f in _studio.result!.filaments) f.slot];

  /// Tray of each filament.
  late Map<int, int> _trays = _usual;
  Map<int, int> get _usual => {
    if (_slots.length > 1)
      for (final (i, slot) in _slots.indexed) slot: i % 4,
  };

  bool _sending = false;
  double? _progress;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_printers.isNotEmpty) unawaited(_look());
  }

  @override
  void dispose() {
    unawaited(_link?.close());
    super.dispose();
  }

  /// Asks the printer what it does, and which filaments it holds.
  Future<void> _look() async {
    unawaited(_link?.close());
    final link = _printers[_printer].connect();
    setState(() {
      _link = link;
      _status = null;
      _changer = const [];
      _error = null;
    });
    try {
      final status = await link.status();
      final trays = await link.trays();
      if (!mounted || link != _link) return;
      setState(() {
        _status = status;
        _changer = trays.every((t) => t.isEmpty) ? const [] : trays;
        _trays = _changer.isEmpty
            ? _usual
            : matchTrays({for (final slot in _slots) slot: (type: _filament(slot).type, rgb: _filament(slot).color.toARGB32() & 0xFFFFFF)}, _changer);
      });
    } on PrinterException catch (e) {
      if (mounted && link == _link) setState(() => _error = e.message);
    }
  }

  FilamentSlot _filament(int slot) => _studio.presets.filaments[slot];

  Future<void> _send({required bool start}) async {
    setState(() {
      _sending = true;
      _progress = 0;
      _error = null;
    });
    final printer = _printers[_printer];
    try {
      await sendToPrinter(
        _link!,
        File(_studio.result!.path),
        printerFileName(_studio.result!.name),
        start: start,
        levelBed: _level,
        trays: _trays,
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
          _sending = false;
        });
      }
    }
  }

  /// Why the print cannot start now, if so.
  String? get _obstacle {
    final status = _status;
    if (status == null) return '';
    if (status.state != PrinterState.idle) {
      final details = [
        if (status.progress != null && status.state == PrinterState.printing) '${status.progress!.floor()} %',
        if (status.remaining != null && status.state == PrinterState.printing) 'encore ${formatDuration(status.remaining!)}',
      ].join(', ');
      return 'L’imprimante est ${switch (status.state) {
        PrinterState.printing => 'en train d’imprimer',
        PrinterState.paused => 'en pause',
        PrinterState.error => 'en erreur',
        _ => 'occupée',
      }}${details.isEmpty ? '' : ' ($details)'}. L’envoi sera possible quand elle aura fini.';
    }
    for (final slot in _changer.isEmpty ? const <int>[] : _slots) {
      if (!_trays.containsKey(slot)) return 'Aucun emplacement ne contient de ${_filament(slot).type}. Changez la bobine, ou choisissez vous-même.';
    }
    return null;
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
    final obstacle = _obstacle;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      children: [
        RadioGroup<int>(
          groupValue: _printer,
          onChanged: (value) {
            if (_sending || value == null || value == _printer) return;
            _printer = value;
            _look();
          },
          child: Column(
            children: [
              for (final (i, p) in _printers.indexed)
                RadioListTile<int>(
                  contentPadding: EdgeInsets.zero,
                  value: i,
                  title: Text(p.name),
                  subtitle: Text(p.kind == PrinterKind.homeAssistant ? 'par Home Assistant' : p.host),
                ),
            ],
          ),
        ),
        if (_status == null && _error == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 12),
                Text('Lecture de l’imprimante…'),
              ],
            ),
          ),
        if (_status != null) ..._changerPart(),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Mesurer le plateau avant'),
          value: _level,
          onChanged: _sending ? null : (value) => setState(() => _level = value),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Le plateau de l’imprimante est vide'),
          value: _empty,
          onChanged: _sending ? null : (value) => setState(() => _empty = value ?? false),
        ),
        if (_error ?? (obstacle?.isEmpty ?? true ? null : obstacle) case final String text)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(text, style: TextStyle(color: _error != null ? context.colors.error : context.colors.onSurfaceVariant)),
          ),
        if (_sending)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              children: [
                LinearProgressIndicator(value: _progress, minHeight: 8, borderRadius: BorderRadius.circular(4)),
                const SizedBox(height: 8),
                Text(_progress == null ? 'L’imprimante reçoit le fichier…' : 'Envoi… ${(_progress! * 100).round()} %'),
              ],
            ),
          )
        else if (_status == null && _error != null)
          FilledButton.icon(onPressed: _look, icon: const Icon(Icons.refresh), label: const Text('Réessayer'))
        else ...[
          FilledButton.icon(
            onPressed: _empty && obstacle == null ? () => _send(start: true) : null,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Envoyer et imprimer'),
          ),
          TextButton(onPressed: _status?.state == PrinterState.idle ? () => _send(start: false) : null, child: const Text('Envoyer sans lancer')),
        ],
      ],
    );
  }

  /// Which place of the changer each filament comes from.
  List<Widget> _changerPart() {
    if (_changer.isEmpty && _slots.length < 2) return const [];
    return [
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(_slots.length > 1 ? 'Emplacement de chaque filament' : 'Emplacement du filament', style: context.texts.titleSmall),
      ),
      for (final slot in _slots) ...[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              FilamentDot(color: _filament(slot).color, label: '${slot + 1}'),
              const SizedBox(width: 6),
              Icon(Icons.arrow_forward, size: 18, color: context.colors.onSurfaceVariant),
              for (var i = 0; i < (_changer.isEmpty ? 4 : _changer.length); i++) Expanded(child: _place(slot, i)),
            ],
          ),
        ),
        if (_trays[slot] case final int tray when _changer.isNotEmpty && !_changer[tray].suits(_filament(slot).type))
          Text(
            _changer[tray].isEmpty
                ? 'L’emplacement A${tray + 1} est vide.'
                : 'L’emplacement A${tray + 1} contient du ${_changer[tray].type}, et ce plateau est découpé pour du ${_filament(slot).type}.',
            style: TextStyle(color: context.colors.error),
          ),
      ],
    ];
  }

  Widget _place(int slot, int i) {
    final tray = i < _changer.length ? _changer[i] : null;
    final chosen = _trays[slot] == i;
    final empty = tray?.isEmpty ?? false;
    return Semantics(
      button: true,
      selected: chosen,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _sending ? null : () => setState(() => _trays = {..._trays, slot: i}),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              FilamentDot(
                size: 40,
                label: 'A${i + 1}',
                selected: chosen,
                color: tray?.rgb == null ? context.colors.surfaceContainerHigh : Color(0xFF000000 | tray!.rgb!),
              ),
              const SizedBox(height: 4),
              Text(
                tray == null ? '' : (empty ? 'vide' : (tray.type.isEmpty ? tray.name : tray.type)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.texts.bodySmall?.copyWith(fontWeight: chosen ? FontWeight.w700 : null),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
