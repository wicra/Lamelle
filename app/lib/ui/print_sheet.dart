import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../brand.dart';
import '../engine/models.dart';
import '../printer/link.dart';
import '../state/printers.dart';
import '../state/spools.dart';
import '../state/sending.dart';
import '../state/studio.dart';
import 'gcode_bar.dart';
import 'monitor_page.dart';
import 'printer_widgets.dart';
import 'printers_view.dart';
import 'widgets.dart';

/// What the user decides before a print starts.
class StartPlan {
  StartPlan(this.filaments, {required this.what, this.level = true, this.film = false, this.smooth = false, this.alert}) {
    read(const Changer());
  }

  /// Those of the G-code. None when the printer does not tell.
  final List<({int slot, String type, Color color})> filaments;

  /// The end of "ce …", about its filament: "plateau est découpé".
  final String what;

  /// What the changer holds. None without a changer, or when it does not tell.
  List<Tray> places = const [];

  /// Whether the printer goes on with a spool of the same filament when one ends.
  bool _refill = false;

  /// Place of each filament.
  Map<int, int> trays = const {};

  /// Place of the whole print, when its filaments are not known.
  int? tray;
  bool level, film, smooth, empty = false;

  /// Whether each filament is taken to the nozzle first.
  bool check = false;

  /// Whether the phone calls the user when the print ends or waits. Null where it cannot, see [StartedPrints.wantsAlert].
  bool? alert;

  void read(Changer changer) {
    places = changer.trays.every((t) => t.isEmpty) ? const [] : changer.trays;
    _refill = changer.refill ?? false;
    trays = places.isNotEmpty
        ? matchTrays({for (final f in filaments) f.slot: (type: f.type, rgb: f.color.toARGB32() & 0xFFFFFF)}, places)
        : {
            if (filaments.length > 1)
              for (final (i, f) in filaments.indexed) f.slot: i % 4,
          };
  }

  /// The place that takes over from this one when its spool ends, if any.
  int? next(int place) {
    if (!_refill || place < 0) return null;
    final own = places[place];
    final i = places.indexWhere((t) => t != own && !t.isEmpty && t.type == own.type && t.color.toUpperCase() == own.color.toUpperCase());
    return i < 0 || trays.containsValue(i) ? null : i;
  }

  /// The filament that no place holds, if so.
  String? get missing {
    for (final f in places.isEmpty ? const <Never>[] : filaments) {
      if (!trays.containsKey(f.slot)) return 'Aucun emplacement ne contient de ${f.type}. Changez la bobine, ou choisissez vous-même.';
    }
    return null;
  }

  PrintOptions get options => PrintOptions(levelBed: level, film: film, smoothPlate: smooth, checkTrays: check, trays: trays, tray: tray);
}

extension StartedPrints on Studio {
  /// A print just began.
  Future<void> started(SavedPrinter printer, StartPlan plan, PrintCourse? course) async {
    await setPref('level', plan.level);
    await setPref('film', plan.film);
    if (plan.alert case final alert?) await setPref('alert', alert);
    if (course != null) await spools.begin(printer, course, plan.places);
    if (plan.alert ?? false) await followPrint(printer);
  }

  /// What the user last chose; null on a phone that stops the apps nobody sees.
  bool? get wantsAlert => device.goesOn ? prefs['alert'] != false : null;

  /// Follows a print, and says so when the phone does not let it.
  Future<void> followPrint(SavedPrinter printer, [PrinterStatus? now]) async {
    final other = follow.printer;
    if (other != null && !follow.follows(printer)) {
      notify('Le téléphone suit une impression à la fois : vous ne serez plus prévenu pour ${other.name}.');
    }
    if (!await follow.begin(printer, now)) {
      notify('Les notifications de $appName sont coupées dans les réglages du téléphone : vous ne serez pas prévenu.', error: true);
    }
  }
}

/// The place of each filament, and how the print starts.
class StartForm extends StatelessWidget {
  const StartForm({super.key, required this.plan, required this.options, required this.onChanged, this.side = false, this.printer, this.course});

  final StartPlan plan;

  /// What the printer can be asked.
  final Set<PrintOption> options;

  /// Null while nothing can be changed.
  final VoidCallback? onChanged;

  /// Whether the side of the plate is asked too: it is known for what is sliced here.
  final bool side;

  /// Where it goes, and what it takes from the spools; null when that is not known.
  final SavedPrinter? printer;
  final PrintCourse? course;

  void _set(VoidCallback change) {
    change();
    onChanged!();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ..._places(context),
      ..._needs(context),
      if (side && options.contains(PrintOption.side)) ...[
        const SizedBox(height: 10),
        Text('Face du plateau', style: context.texts.titleSmall),
        const SizedBox(height: 8),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: false, label: FitText('Texturée')),
            ButtonSegment(value: true, label: FitText('Lisse')),
          ],
          selected: {plan.smooth},
          onSelectionChanged: onChanged == null ? null : (chosen) => _set(() => plan.smooth = chosen.single),
        ),
        const SizedBox(height: 6),
      ],
      if (options.contains(PrintOption.levelBed))
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Mesurer le plateau avant'),
          subtitle: plan.level ? null : const Text('À refaire si la première couche accroche mal, ou après avoir changé de plateau.'),
          value: plan.level,
          onChanged: onChanged == null ? null : (value) => _set(() => plan.level = value),
        ),
      if (options.contains(PrintOption.checkTrays) && plan.places.isNotEmpty)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Vérifier les bobines avant'),
          subtitle: plan.check
              ? const Text('Chaque filament va d’abord jusqu’à la buse, environ une minute chacun. S’il en manque un, rien n’est imprimé.')
              : null,
          value: plan.check,
          onChanged: onChanged == null ? null : (value) => _set(() => plan.check = value),
        ),
      if (options.contains(PrintOption.film))
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Filmer en accéléré'),
          subtitle: plan.film ? const Text('La vidéo sera dans l’historique de l’imprimante.') : null,
          value: plan.film,
          onChanged: onChanged == null ? null : (value) => _set(() => plan.film = value),
        ),
      if (plan.alert case final alert?)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Me prévenir'),
          subtitle: const Text('Quand l’impression se termine, ou s’arrête sans vous.'),
          value: alert,
          onChanged: onChanged == null ? null : (value) => _set(() => plan.alert = value),
        ),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Le plateau de l’imprimante est vide'),
        value: plan.empty,
        onChanged: onChanged == null ? null : (value) => _set(() => plan.empty = value ?? false),
      ),
    ],
  );

  /// Whether the spools are enough.
  List<Widget> _needs(BuildContext context) {
    final printer = this.printer, course = this.course;
    if (printer == null || course == null) return const [];
    final book = context.readStudio.spools;
    return [
      ListenableBuilder(
        listenable: book,
        builder: (context, _) => Column(
          children: [
            for (final need in book.needs(printer, course, plan.places))
              SpoolNeedLine(
                need: need,
                layers: course.layers,
                next: plan.next(need.place),
                onNote: onChanged == null ? null : () => askSpool(context, printer, need.place, trayAt(plan.places, need.place)),
              ),
          ],
        ),
      ),
    ];
  }

  /// Which place of the changer each filament comes from.
  List<Widget> _places(BuildContext context) {
    final places = plan.places, filaments = plan.filaments;
    if (filaments.isEmpty) return places.isEmpty ? const [] : _anyPlace(context);
    if (places.isEmpty && filaments.length < 2) return const [];
    return [
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(filaments.length > 1 ? 'Emplacement de chaque filament' : 'Emplacement du filament', style: context.texts.titleSmall),
      ),
      for (final f in filaments) ...[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              FilamentDot(color: f.color, label: '${f.slot + 1}'),
              const SizedBox(width: 6),
              Icon(Icons.arrow_forward, size: 18, color: context.colors.onSurfaceVariant),
              for (var i = 0; i < (places.isEmpty ? 4 : places.length); i++)
                Expanded(
                  child: SpoolPlace(
                    index: i,
                    tray: places.elementAtOrNull(i),
                    selected: plan.trays[f.slot] == i,
                    onTap: onChanged == null ? null : () => _set(() => plan.trays = {...plan.trays, f.slot: i}),
                  ),
                ),
            ],
          ),
        ),
        if (plan.trays[f.slot] case final int tray when places.isNotEmpty && !places[tray].suits(f.type))
          Text(
            places[tray].isEmpty
                ? 'L’emplacement A${tray + 1} est vide.'
                : 'L’emplacement A${tray + 1} contient du ${places[tray].type}, et ce ${plan.what} pour du ${f.type}.',
            style: TextStyle(color: context.colors.error),
          ),
      ],
    ];
  }

  /// One place for a file that does not say what it needs.
  List<Widget> _anyPlace(BuildContext context) => [
    Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text('Emplacement du filament', style: context.texts.titleSmall),
    ),
    Row(
      children: [
        for (final (i, tray) in plan.places.indexed)
          Expanded(
            child: SpoolPlace(
              index: i,
              tray: tray,
              selected: plan.tray == i,
              onTap: onChanged == null ? null : () => _set(() => plan.tray = plan.tray == i ? null : i),
            ),
          ),
      ],
    ),
    Text(
      plan.tray == null ? 'Sans choix, l’imprimante prend les bobines prévues dans le fichier.' : 'Tout le fichier sera imprimé avec cette bobine.',
      style: TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant),
    ),
  ];
}

/// Sends the G-code of the plate to a printer.
class PrintSheet extends StatefulWidget {
  const PrintSheet({super.key});

  @override
  State<PrintSheet> createState() => _PrintSheetState();
}

class _PrintSheetState extends State<PrintSheet> {
  late final Studio _studio = context.readStudio;

  /// Where the G-code comes from, if not from here.
  late final Origin? _origin = _studio.result!.origin;

  /// The printers it was made for. Those of other brands are not known here, nor what a file does not tell: the user has to be sure.
  late final List<SavedPrinter> _made = switch (_origin?.printer) {
    null => _studio.suitablePrinters,
    final model when model.startsWith('Elegoo ') => _studio.printersFor(model),
    _ => const [],
  };
  late final List<SavedPrinter> _printers = _made.isEmpty && _origin != null ? _studio.printersFor(null) : _made;
  late final String? _doubt = switch (_origin) {
    null => null,
    // Another printer than the one on the screen, but one of the user's.
    final origin when _made.isNotEmpty && origin.printer != _studio.presets.printerModel => null,
    final origin => originDoubt(origin, _studio.presets),
  };
  bool _agreed = false;

  /// The plate, as it is on the screen.
  Uint8List? _picture;
  int _printer = 0;

  /// What the chosen printer said.
  PrinterLink? _link;
  PrinterStatus? _status;

  late final _plan = StartPlan(
    [for (final f in _studio.result!.filaments) (slot: f.slot, type: _filament(f.slot).type, color: _filament(f.slot).color)],
    what: _origin == null ? 'plateau est découpé' : 'fichier est fait',
    level: _studio.prefs['level'] != false,
    film: _studio.prefs['film'] == true,
    smooth: _smooth,
    alert: _studio.wantsAlert,
  );

  /// Which side of the plate it was sliced for. Those of an opened file are told by their name.
  bool get _smooth {
    const smooth = 'Cool Plate';
    final presets = _studio.presets, bed = _origin?.bed;
    return bed == null ? presets.plate == smooth : bed.isNotEmpty && presets.plates.any((p) => p.value == smooth && p.label == bed);
  }

  bool _sending = false;
  double? _progress;
  String? _error;

  @override
  void initState() {
    super.initState();
    _studio.watch.hold();
    if (_printers.isEmpty) return;
    unawaited(_look());
    unawaited(_draw());
  }

  Future<void> _draw() async {
    try {
      final path = '${Directory.systemTemp.path}/print.png';
      // False: nothing was drawn, and the file is still the one of another print.
      if (await _studio.engine.call('view.snapshot', {'path': path, 'width': 320, 'height': 240}) != true) return;
      final picture = await File(path).readAsBytes();
      if (mounted) setState(() => _picture = picture);
    } catch (e) {
      // Only an ornament.
      debugPrint('No picture of the plate: $e');
    }
  }

  @override
  void dispose() {
    unawaited(_link?.close());
    _studio.watch.release();
    super.dispose();
  }

  /// Asks the printer what it does, and which filaments it holds.
  Future<void> _look() async {
    unawaited(_link?.close());
    final link = _printers[_printer].connect();
    setState(() {
      _link = link;
      _status = null;
      _plan.read(const Changer());
      _error = null;
    });
    try {
      final status = await link.status();
      final changer = await link.changer();
      if (!mounted || link != _link) return;
      setState(() {
        _status = status;
        _plan.read(changer);
      });
    } on PrinterException catch (e) {
      if (mounted && link == _link) setState(() => _error = e.message);
    }
  }

  FilamentSlot _filament(int slot) => _studio.printedWith.elementAtOrNull(slot) ?? const FilamentSlot.of(preset: '', color: Colors.grey);

  Future<void> _send({required bool start}) async {
    setState(() {
      _sending = true;
      _progress = 0;
      _error = null;
    });
    final printer = _printers[_printer];
    final course = _course;
    try {
      await _studio.send(
        printer,
        _link!,
        [(File(_studio.result!.path), course.file)],
        start: start ? _plan.options : null,
        alert: _plan.alert ?? false,
        progress: (_, part) {
          if (mounted) setState(() => _progress = part);
        },
      );
      if (start) unawaited(_studio.started(printer, _plan, course));
      if (!mounted) return;
      unawaited(_studio.setPref('lastPrinter', printer.key));
      unawaited(HapticFeedback.mediumImpact());
      _studio.notify(start ? 'Impression lancée.' : 'Fichier envoyé à l’imprimante.');
      final navigator = Navigator.of(context);
      final studio = _studio;
      closePage(context);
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

  /// What the print takes from the places that are chosen.
  PrintCourse get _course => PrintCourse.of(_studio.result!, printerFileName(_studio.result!.name), _plan.options);

  /// Why the print cannot start now, if so.
  String? get _obstacle {
    final status = _status;
    if (status == null) return '';
    if (whyBusy(status) case final String busy) return '$busy L’envoi sera possible quand elle aura fini.';
    return _plan.missing;
  }

  @override
  Widget build(BuildContext context) {
    if (_printers.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _origin != null
                  ? 'Aucune imprimante n’est enregistrée.'
                  : 'Aucune imprimante enregistrée ne correspond à « ${_studio.presets.shortPrinter} », pour laquelle ce plateau est découpé.',
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                closePage(context);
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
        _summary(),
        if (_printers.length == 1)
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: Text(_printers.first.name, style: context.texts.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
          )
        else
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
                Flexible(child: Text('Lecture de l’imprimante…')),
              ],
            ),
          ),
        if (_doubt != null) ...[
          const SizedBox(height: 12),
          Advice(text: _doubt, lines: null, margin: EdgeInsets.zero),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Il convient à cette imprimante'),
            value: _agreed,
            onChanged: _sending ? null : (value) => setState(() => _agreed = value ?? false),
          ),
        ],
        if (_status != null)
          StartForm(
            plan: _plan,
            options: _link!.options,
            printer: _printers[_printer],
            course: _plan.missing == null ? _course : null,
            onChanged: _sending ? null : () => setState(() {}),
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
            onPressed: _plan.empty && (_doubt == null || _agreed) && obstacle == null ? () => _send(start: true) : null,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Envoyer et imprimer'),
          ),
          TextButton(onPressed: _status?.state == PrinterState.idle ? () => _send(start: false) : null, child: const Text('Envoyer sans lancer')),
        ],
      ],
    );
  }

  /// What is about to be printed.
  Widget _summary() {
    final result = _studio.result!;
    return Row(
      children: [
        Container(
          width: 104,
          height: 78,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: context.colors.surfaceContainer, borderRadius: BorderRadius.circular(14)),
          child: _picture == null ? null : Image.memory(_picture!, fit: BoxFit.cover, excludeFromSemantics: true),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_studio.plates.several)
                Text(
                  _studio.plates.nameOf(_studio.scene.plate),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              Text(formatDuration(result.time), style: context.texts.titleLarge!.copyWith(fontWeight: FontWeight.w700)),
              Text('fin ${formatEnd(result.time)} si lancée maintenant'),
              Text('${formatNumber(result.grams)} g · ${result.layers} couches', style: TextStyle(color: context.colors.onSurfaceVariant)),
            ],
          ),
        ),
      ],
    );
  }
}
