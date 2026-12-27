import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../engine/models.dart';
import '../printer/control.dart';
import '../printer/link.dart';
import '../state/session.dart';
import '../state/spools.dart';
import '../state/studio.dart';
import 'print_sheet.dart';
import 'printer_widgets.dart';
import 'widgets.dart';

String _short(String name) => name.replaceFirst(RegExp(r'\.gcode$', caseSensitive: false), '');

/// What a printer holds: its files, and what it printed.
class PrinterFilesView extends StatefulWidget {
  const PrinterFilesView({super.key, required this.session});

  final PrinterSession session;

  @override
  State<PrinterFilesView> createState() => _PrinterFilesViewState();
}

class _PrinterFilesViewState extends State<PrinterFilesView> with AutomaticKeepAliveClientMixin {
  late final PrinterSession _session = widget.session;
  late final _control = _session.link.ability<FileControl>()!;
  late final _pictures = _Pictures(_control);
  HistoryControl? get _memory => _session.link.ability<HistoryControl>();

  bool _past = false, _loading = false, _busy = false;
  List<PrinterFile>? _files;
  List<PastPrint>? _prints;
  int? _free;
  String? _error;

  /// Asked for once, when this is first shown.
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _session.addListener(_follow);
    unawaited(_load());
  }

  @override
  void dispose() {
    _session.removeListener(_follow);
    super.dispose();
  }

  /// Once a print or a video is over, there is something new.
  void _follow() {
    final busy = _session.status?.state != PrinterState.idle;
    if (_busy && !busy) unawaited(_load());
    _busy = busy;
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final files = await _control.files();
      final free = await _control.freeSpace();
      final prints = await _memory?.history();
      if (!mounted) return;
      _files = files;
      _free = free;
      _prints = prints;
      _error = null;
    } on PrinterException catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _open(PrinterFile file) async {
    final tabs = DefaultTabController.of(context);
    final outcome = await openSheet<_Outcome>(context, _FileSheet(session: _session, control: _control, file: file, pictures: _pictures), height: .88);
    if (!mounted) return;
    if (outcome == _Outcome.started) tabs.animateTo(0);
    if (outcome == _Outcome.deleted) await _load();
  }

  Future<void> _recall(PastPrint print) async {
    final file = _files?.where((f) => f.name == print.file).firstOrNull;
    final outcome = await openSheet<_Outcome>(context, _PastSheet(session: _session, control: _memory!, print: print, again: file != null));
    if (!mounted) return;
    if (outcome == _Outcome.again) return _open(file!);
    if (outcome == _Outcome.deleted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final quiet = TextStyle(color: context.colors.onSurfaceVariant);
    final list = _past ? _prints : _files;
    Widget note(String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
      child: Text(text, textAlign: TextAlign.center, style: quiet),
    );
    return PrinterList(
      onRefresh: _load,
      children: [
        if (_memory != null) ...[
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: FitText('Fichiers')),
              ButtonSegment(value: true, label: FitText('Historique')),
            ],
            selected: {_past},
            onSelectionChanged: (chosen) => setState(() => _past = chosen.single),
          ),
          const SizedBox(height: 6),
        ],
        Row(
          children: [
            Expanded(
              child: Text(
                [
                  if (list != null && !_past) '${list.length} fichier${list.length > 1 ? 's' : ''}',
                  if (list != null && _past) '${list.length} impression${list.length > 1 ? 's' : ''}',
                  if (_free != null && !_past) '${formatBytes(_free!)} libres',
                ].join(' · '),
                style: quiet,
              ),
            ),
            if (_loading)
              const SizedBox.square(
                dimension: 48,
                child: Padding(padding: EdgeInsets.all(14), child: CircularProgressIndicator(strokeWidth: 2.5)),
              )
            else
              IconButton(tooltip: 'Actualiser', onPressed: _load, icon: const Icon(Icons.refresh)),
          ],
        ),
        if (_error != null) Advice(text: _error!, lines: null),
        if (list != null && list.isEmpty) note(_past ? 'Rien n’a encore été imprimé.' : 'Aucun fichier dans l’imprimante.'),
        if (_past)
          for (final print in _prints ?? const <PastPrint>[]) _PastTile(key: ValueKey(print.id), print: print, onTap: () => _recall(print))
        else
          for (final file in _files ?? const <PrinterFile>[]) _FileTile(key: ValueKey(file.name), file: file, pictures: _pictures, onTap: () => _open(file)),
      ],
    );
  }
}

/// How a sheet ended, when something changed.
enum _Outcome { started, deleted, again }

/// The pictures of the files, asked one at a time: the printer has other things to do.
class _Pictures {
  _Pictures(this._control);

  final FileControl _control;
  final _known = <String, Uint8List?>{};
  Future<void> _last = Future.value();

  /// [wanted] tells whether it is still on the screen once its turn comes.
  Future<Uint8List?> of(PrinterFile file, bool Function() wanted) {
    if (_known.containsKey(file.name)) return Future.value(_known[file.name]);
    final mine = _last.then((_) async {
      if (!wanted() || _known.containsKey(file.name)) return _known[file.name];
      try {
        return _known[file.name] = await _control.picture(file);
      } on PrinterException {
        return null; // asked again the next time
      }
    });
    _last = mine;
    return mine;
  }
}

class _FilePicture extends StatefulWidget {
  const _FilePicture({required this.file, required this.pictures, required this.size});

  final PrinterFile file;
  final _Pictures pictures;
  final double size;

  @override
  State<_FilePicture> createState() => _FilePictureState();
}

class _FilePictureState extends State<_FilePicture> {
  Uint8List? _picture;

  @override
  void initState() {
    super.initState();
    widget.pictures.of(widget.file, () => mounted).then((picture) {
      if (mounted && picture != null) setState(() => _picture = picture);
    });
  }

  @override
  Widget build(BuildContext context) {
    final nothing = Icon(Icons.layers_outlined, color: context.colors.onSurfaceVariant, size: widget.size * .45);
    return Container(
      width: widget.size,
      height: widget.size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: context.colors.surfaceContainer, borderRadius: BorderRadius.circular(widget.size / 4.5)),
      child: _picture == null
          ? nothing
          : Image.memory(_picture!, fit: BoxFit.cover, gaplessPlayback: true, excludeFromSemantics: true, errorBuilder: (_, _, _) => nothing),
    );
  }
}

class _FileTile extends StatelessWidget {
  const _FileTile({super.key, required this.file, required this.pictures, required this.onTap});

  final PrinterFile file;
  final _Pictures pictures;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final about = [if (file.time != null) formatDuration(file.time!), if (file.grams != null) '${formatNumber(file.grams!)} g'].join(' · ');
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      leading: _FilePicture(file: file, pictures: pictures, size: 56),
      title: Text(_short(file.name), maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: about.isEmpty ? null : Text(about),
      trailing: file.filaments.isEmpty
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final f in file.filaments.take(4))
                  Padding(
                    padding: const EdgeInsets.only(left: 3),
                    child: FilamentDot(size: 14, color: parseColor(f.color)),
                  ),
              ],
            ),
      onTap: onTap,
    );
  }
}

/// A file of the printer: prints it, or deletes it.
class _FileSheet extends StatefulWidget {
  const _FileSheet({required this.session, required this.control, required this.file, required this.pictures});

  final PrinterSession session;
  final FileControl control;
  final PrinterFile file;
  final _Pictures pictures;

  @override
  State<_FileSheet> createState() => _FileSheetState();
}

class _FileSheetState extends State<_FileSheet> {
  late final Studio _studio = context.readStudio;
  late final _plan = StartPlan(
    [for (final f in widget.file.filaments) (slot: f.slot, type: f.type, color: parseColor(f.color))],
    what: 'fichier est fait',
    level: _studio.prefs['level'] != false,
    film: _studio.prefs['film'] == true,
    alert: _studio.wantsAlert,
  )..read(widget.session.changer);

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_feed);
  }

  @override
  void dispose() {
    widget.session.removeListener(_feed);
    super.dispose();
  }

  /// What the changer holds may only be known now.
  void _feed() {
    if (_plan.places.isEmpty && widget.session.changer.trays.isNotEmpty) _plan.read(widget.session.changer);
  }

  /// What it takes from a spool, when the file and the choices tell which one.
  PrintCourse? get _course {
    final file = widget.file, grams = <int, double>{};
    final only = _plan.places.isEmpty ? onlySpool : _plan.tray ?? (_plan.trays.length == 1 ? _plan.trays.values.single : null);
    if (only != null) {
      grams[only] = file.grams ?? 0;
    } else if (file.weights.length == file.filaments.length) {
      for (final (i, f) in file.filaments.indexed) {
        if (_plan.trays[f.slot] case final int place) grams[place] = (grams[place] ?? 0) + file.weights[i];
      }
    }
    return PrintCourse.ofFile(file.name, grams, layers: file.layers, time: file.time);
  }

  Future<void> _print() async {
    final session = widget.session, link = session.link;
    final done = await session.act(() async {
      final status = await link.status();
      if (whyBusy(status) case final String busy) throw PrinterException('$busy Rien n’a été lancé.');
      await link.start(widget.file.name, _plan.options);
    });
    if (!done) return;
    unawaited(_studio.started(session.printer, _plan, _course));
    _studio.notify('Impression lancée.');
    if (mounted) closePage(context, _Outcome.started);
  }

  Future<void> _delete() async {
    final sure = await confirm(
      context,
      'Le fichier sera effacé de l’imprimante.',
      title: 'Supprimer « ${_short(widget.file.name)} » ?',
      yes: 'Supprimer',
      no: 'Annuler',
    );
    if (sure != true) return;
    if (await widget.session.act(() => widget.control.delete(widget.file)) && mounted) closePage(context, _Outcome.deleted);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final file = widget.file, session = widget.session, status = session.status, free = !session.acting;
      final obstacle = status == null ? null : whyBusy(status) ?? _plan.missing;
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        children: [
          Row(
            children: [
              _FilePicture(file: file, pictures: widget.pictures, size: 96),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _short(file.name),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.titleMedium!.copyWith(fontWeight: FontWeight.w700),
                    ),
                    if (file.time != null) Text('${formatDuration(file.time!)}, fin ${formatEnd(file.time!)}'),
                    Text(
                      [
                        if (file.grams != null) '${formatNumber(file.grams!)} g',
                        if (file.layers != null) '${file.layers} couches',
                        if (file.bytes != null) formatBytes(file.bytes!),
                      ].join(' · '),
                      style: TextStyle(color: context.colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          StartForm(
            plan: _plan,
            options: session.link.options,
            side: true,
            printer: session.printer,
            course: _course,
            onChanged: free ? () => setState(() {}) : null,
          ),
          if (obstacle != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(obstacle, style: TextStyle(color: context.colors.onSurfaceVariant)),
            ),
          FilledButton.icon(
            onPressed: free && status != null && obstacle == null && _plan.empty ? _print : null,
            icon: session.acting ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.play_arrow),
            label: const Text('Imprimer'),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: context.colors.error),
            onPressed: free ? _delete : null,
            icon: const Icon(Icons.delete_outline),
            label: const Text('Supprimer de l’imprimante'),
          ),
        ],
      );
    },
  );
}

// ---- History

String _outcomeName(PrintOutcome outcome) => switch (outcome) {
  PrintOutcome.done => 'Terminée',
  PrintOutcome.stopped => 'Arrêtée avant la fin',
  PrintOutcome.running => 'En cours',
  PrintOutcome.unknown => 'Fin inconnue',
};

class _PastTile extends StatelessWidget {
  const _PastTile({super.key, required this.print, required this.onTap});

  final PastPrint print;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
    leading: switch (print.outcome) {
      PrintOutcome.done => Icon(Icons.check_circle_outline, color: context.colors.tertiary),
      PrintOutcome.stopped => Icon(Icons.highlight_off, color: context.colors.error),
      PrintOutcome.running => Icon(Icons.play_circle_outline, color: context.colors.primary),
      PrintOutcome.unknown => const Icon(Icons.help_outline),
    },
    title: Text(_short(print.file), maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: _PastWords(print: print),
    trailing: print.film == FilmState.pictures || print.film == FilmState.ready ? const Icon(Icons.movie_outlined, semanticLabel: 'Avec une vidéo') : null,
    onTap: onTap,
  );
}

/// How it ended, and what it took from each spool.
class _PastWords extends StatelessWidget {
  const _PastWords({required this.print});

  final PastPrint print;

  @override
  Widget build(BuildContext context) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 10,
    children: [
      Text([_outcomeName(print.outcome), if (print.spent != null) formatDuration(print.spent!)].join(' · ')),
      for (final use in print.uses)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilamentDot(size: 12, color: use.color.isEmpty ? context.colors.surfaceContainerHigh : parseColor(use.color)),
            const SizedBox(width: 4),
            Text('${use.place == null ? '' : '${placeName(use.place!)} '}${formatNumber(use.grams)}\u00A0g'),
          ],
        ),
    ],
  );
}

/// A print of the past: again, its video, or out of the list.
class _PastSheet extends StatefulWidget {
  const _PastSheet({required this.session, required this.control, required this.print, required this.again});

  final PrinterSession session;
  final HistoryControl control;
  final PastPrint print;

  /// Whether the printer still has its file.
  final bool again;

  @override
  State<_PastSheet> createState() => _PastSheetState();
}

class _PastSheetState extends State<_PastSheet> {
  late final Studio _studio = context.readStudio;

  /// Whether the video is on its way, and how much of it is there.
  bool _fetching = false;
  double? _part;

  Future<void> _film({required bool share}) async {
    setState(() {
      _fetching = true;
      _part = null;
    });
    final path = '${_studio.folders.cache}/film.mp4', name = '${_short(widget.print.file)}.mp4';
    try {
      await widget.control.fetchFilm(widget.print, File(path), (part) {
        if (mounted) setState(() => _part = part);
      });
      if (!mounted) return;
      if (share) {
        await _studio.run(() => _studio.device.share(path, name));
      } else if (await _studio.run(() => _studio.device.saveCopy(path, name)) ?? false) {
        _studio.notify('Vidéo enregistrée.');
      }
    } on PrinterException catch (e) {
      _studio.notify(e.message, error: true);
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  Future<void> _make() async {
    if (!await widget.session.act(() => widget.control.makeFilm(widget.print))) return;
    _studio.notify('L’imprimante prépare la vidéo. Elle sera bientôt dans l’historique.');
    if (mounted) closePage(context, _Outcome.deleted);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final print = widget.print, free = !widget.session.acting && !_fetching;
      final idle = widget.session.status?.state == PrinterState.idle;
      Widget line(IconData icon, String text, VoidCallback? onTap, {String? about}) =>
          ListTile(leading: Icon(icon), title: Text(text), subtitle: about == null ? null : Text(about), enabled: free && onTap != null, onTap: onTap);
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 14),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _short(print.file),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: context.texts.titleMedium!.copyWith(fontWeight: FontWeight.w700),
                ),
                DefaultTextStyle.merge(
                  style: TextStyle(color: context.colors.onSurfaceVariant),
                  child: _PastWords(print: print),
                ),
              ],
            ),
          ),
          line(
            Icons.replay,
            'Imprimer de nouveau',
            widget.again ? () => closePage(context, _Outcome.again) : null,
            about: widget.again ? null : 'Son fichier n’est plus dans l’imprimante.',
          ),
          if (print.film == FilmState.pictures)
            line(Icons.movie_creation_outlined, 'Préparer la vidéo', idle ? _make : null, about: idle ? null : 'Possible quand l’imprimante est prête.'),
          if (print.film == FilmState.ready) ...[
            line(Icons.ios_share, 'Partager la vidéo', idle ? () => _film(share: true) : null, about: idle ? null : 'Possible quand l’imprimante est prête.'),
            line(Icons.download, 'Enregistrer la vidéo', idle ? () => _film(share: false) : null),
          ],
          if (_fetching)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
              child: LinearProgressIndicator(value: _part, minHeight: 7, borderRadius: BorderRadius.circular(4)),
            ),
          if (print.outcome != PrintOutcome.running && widget.control.forgets)
            line(Icons.playlist_remove, 'Retirer de l’historique', () async {
              if (await widget.session.act(() => widget.control.forget(print)) && context.mounted) closePage(context, _Outcome.deleted);
            }),
        ],
      );
    },
  );
}
