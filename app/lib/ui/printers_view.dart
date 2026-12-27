import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../printer/centauri2.dart';
import '../printer/home_assistant.dart';
import '../printer/link.dart';
import '../state/glance.dart';
import '../state/printers.dart';
import '../state/studio.dart';
import 'monitor_page.dart';
import 'printer_widgets.dart';
import 'widgets.dart';

/// The printers of the user, and what each is doing.
class PrintersPage extends StatefulWidget {
  const PrintersPage({super.key});

  @override
  State<PrintersPage> createState() => _PrintersPageState();
}

class _PrintersPageState extends State<PrintersPage> with WidgetsBindingObserver {
  late final PrintersGlance _glance = PrintersGlance(context.readStudio);

  @override
  void initState() {
    super.initState();
    _glance;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _glance.sleep();
    if (state == AppLifecycleState.resumed && (ModalRoute.of(context)?.isCurrent ?? false)) _glance.wake();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _glance.dispose();
    super.dispose();
  }

  Future<void> _open(Widget page) async {
    _glance.sleep();
    await openPage<void>(context, page);
    if (mounted) _glance.wake();
  }

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final list = studio.savedPrinters;
    return Scaffold(
      appBar: AppBar(title: const FitText('Mes imprimantes', alignment: Alignment.centerLeft)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(const AddPrinterPage()),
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
            : ListenableBuilder(
                listenable: Listenable.merge([_glance, studio.follow]),
                builder: (context, _) => ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                  children: [
                    for (final (i, p) in list.indexed)
                      _PrinterCard(
                        printer: p,
                        status: _glance.of(p),
                        heard: _glance.heard(p),
                        followed: studio.follow.follows(p),
                        onOpen: () => _open(MonitorPage(printer: p)),
                        menu: PopupMenuButton<String>(
                          onSelected: (choice) async {
                            if (choice == 'edit') {
                              await _open(AddPrinterPage(index: i));
                            } else if (await confirm(context, 'Oublier « ${p.name} » ?', yes: 'Oublier') ?? false) {
                              await studio.follow.end(p);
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
      ),
    );
  }
}

class _PrinterCard extends StatelessWidget {
  const _PrinterCard({required this.printer, required this.status, required this.heard, required this.followed, required this.onOpen, required this.menu});

  final SavedPrinter printer;
  final PrinterStatus? status;
  final bool heard, followed;
  final VoidCallback onOpen;
  final Widget menu;

  @override
  Widget build(BuildContext context) {
    final s = status, live = s == null ? null : describePrint(s), wrong = s?.problems.firstOrNull, quiet = context.colors.onSurfaceVariant;
    final (color, text) = switch (s) {
      null when !heard => (quiet, 'Connexion…'),
      null => (quiet, 'Ne répond pas pour le moment'),
      _ when wrong != null || s.state == PrinterState.error => (context.colors.error, live ?? stateName(s.state)),
      _ when s.state == PrinterState.idle => (context.colors.tertiary, stateName(s.state)),
      _ => (context.colors.primary, live ?? stateName(s.state)),
    };
    return Card.filled(
      margin: const EdgeInsets.symmetric(vertical: 5),
      color: context.colors.surfaceContainer,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 4, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(printer.name, style: context.texts.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
                  ),
                  if (followed)
                    Tooltip(
                      message: 'Vous serez prévenu de la fin ou d’un arrêt',
                      child: Icon(Icons.notifications_active, size: 20, color: context.colors.primary),
                    ),
                  menu,
                ],
              ),
              Row(
                children: [
                  Icon(Icons.circle, size: 10, color: color),
                  const SizedBox(width: 8),
                  Expanded(child: Text(text)),
                  const SizedBox(width: 12),
                ],
              ),
              if (s != null && s.active)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 10, 12, 2),
                  child: LinearProgressIndicator(value: (s.progress ?? 0) / 100, minHeight: 6, borderRadius: BorderRadius.circular(3)),
                ),
              if (wrong != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 6, 12, 0),
                  child: Text(wrong, style: TextStyle(color: context.colors.error)),
                ),
              const SizedBox(height: 4),
              Text('${printer.kind.label} · ${printer.place}', style: TextStyle(fontSize: 12.5, color: quiet)),
            ],
          ),
        ),
      ),
    );
  }
}

class AddPrinterPage extends StatefulWidget {
  const AddPrinterPage({super.key, this.index, this.kind});

  /// The way already chosen to reach it.
  final PrinterKind? kind;

  /// The printer to change, or none to add one.
  final int? index;

  @override
  State<AddPrinterPage> createState() => _AddPrinterPageState();
}

class _AddPrinterPageState extends State<AddPrinterPage> {
  late final Studio _studio = context.readStudio;
  late final SavedPrinter? _old = widget.index == null ? null : _studio.savedPrinters[widget.index!];
  late PrinterKind _kind =
      _old?.kind ??
      widget.kind ??
      PrinterKind.values.firstWhere(
        (k) => SavedPrinter(kind: k, name: '', host: '').suits(_studio.presets.printerModel),
        orElse: () => PrinterKind.centauri2,
      );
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
    if (mounted) closePage(context);
  }

  /// Opens a session, then lets the user choose among the printers that Home Assistant knows.
  Future<void> _signIn() async {
    final old = _old?.kind == PrinterKind.homeAssistant ? _old : null;
    final name = _name.text.trim(), user = _user.text.trim();
    // Copied with what is around it in an example, or cut in several lines.
    final token = _code.text.trim().replaceFirst(RegExp('^Bearer ', caseSensitive: false), '').replaceAll(RegExp(r'\s'), '');
    final nothing = _byToken ? token.isEmpty : user.isEmpty && _password.text.isEmpty;
    // Only another name.
    if (old != null && nothing && _host.text.trim() == old.host) return _keep(old.renamed(name.isEmpty ? old.name : name));
    if (nothing) return setState(() => _error = _byToken ? 'Collez votre clé.' : 'Indiquez votre identifiant et votre mot de passe.');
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
                children: [for (final p in found) SimpleDialogOption(onPressed: () => closePage(context, p), child: Text(p.name))],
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
      final wrong = e is AccessRefused && _byToken;
      if (mounted) setState(() => _error = wrong ? 'Home Assistant refuse cette clé. Copiez-la en entier, ou créez-en une autre.' : e.message);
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
    appBar: AppBar(title: FitText(widget.index == null ? 'Ajouter une imprimante' : 'Modifier l’imprimante', alignment: Alignment.centerLeft)),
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

  Future<void> _paste() async {
    final copied = await Clipboard.getData(Clipboard.kTextPlain);
    if (mounted && (copied?.text?.trim().isNotEmpty ?? false)) setState(() => _code.text = copied!.text!.trim());
  }

  /// Where Home Assistant makes keys.
  Future<void> _makeKey() async {
    if (_host.text.trim().isEmpty) return setState(() => _error = 'Indiquez d’abord l’adresse de Home Assistant.');
    setState(() {
      _testing = true;
      _error = null;
    });
    try {
      final url = await HomeAssistant.find(_host.text);
      if (!await _studio.device.browse(url.replace(path: '/profile/security'))) throw const PrinterException('Aucun navigateur sur ce téléphone.');
    } on PrinterException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  List<Widget> _account() => [
    if (_old != null) ...[const Text('À remplir seulement pour vous reconnecter.'), const SizedBox(height: 12)],
    SegmentedButton<bool>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: false, icon: Icon(Icons.person_outline), label: FitText('Mon compte')),
        ButtonSegment(value: true, icon: Icon(Icons.key), label: FitText('Une clé')),
      ],
      selected: {_byToken},
      onSelectionChanged: (chosen) => setState(() {
        _byToken = chosen.single;
        _error = null;
      }),
    ),
    const SizedBox(height: 14),
    if (_byToken) ...[
      TextField(
        controller: _code,
        autocorrect: false,
        enableSuggestions: false,
        obscureText: true,
        decoration: InputDecoration(
          labelText: 'Clé de Home Assistant',
          suffixIcon: IconButton(tooltip: 'Coller', icon: const Icon(Icons.content_paste), onPressed: _paste),
        ),
      ),
      const SizedBox(height: 8),
      const Text(
        'Home Assistant l’appelle « jeton d’accès de longue durée ». Elle se crée tout en bas de la page qui s’ouvre : « Créer un jeton », puis copiez-la.',
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(onPressed: _testing ? null : _makeKey, icon: const Icon(Icons.open_in_new, size: 18), label: const Text('Créer une clé')),
      ),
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
    const SizedBox(height: 12),
  ];
}
