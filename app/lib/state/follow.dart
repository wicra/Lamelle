import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;

import '../figures.dart';
import '../printer/link.dart';
import 'printers.dart';
import 'studio.dart';

/// What the user is told while they look elsewhere.
typedef PrintNews = ({String title, String text});

/// Finds, in what a printer says now and then, what is worth calling the user for.
class PrintAlarm {
  PrinterStatus? _last, _print;
  Set<String> _known = const {};
  bool _wanted = false;

  /// The print was seen, and it is now over.
  bool get over => _over;
  bool _over = false;

  /// Whether the print was ever seen: it may take minutes to begin.
  bool get begun => _print != null;

  /// The user themselves just asked it to wait, or to stop: nobody has to tell them.
  void expect() => _wanted = true;

  PrintNews? hear(PrinterStatus status) {
    final before = _last, print = _print;
    _last = status;
    if (status.state == PrinterState.error) {
      _over = true;
      return (title: 'L’imprimante est en erreur', text: _why(status) ?? 'Regardez son écran.');
    }
    if (!status.active) {
      // It may still draw back its filament, or cool down.
      if (print == null || status.state == PrinterState.busy) return null;
      _over = true;
      if (_wanted) return null;
      return _done(print)
          ? (title: 'Impression terminée', text: 'La pièce se décolle mieux quand le plateau a refroidi.')
          : (
              title: 'L’impression s’est arrêtée avant la fin',
              text: 'Elle en était à ${print.progress?.floor() ?? 0}\u00A0%. Regardez l’écran de l’imprimante.',
            );
    }
    final fresh = status.problems.toSet().difference(_known), wanted = _wanted;
    _known = status.problems.toSet();
    _print = status;
    if (status.state == PrinterState.printing) {
      _wanted = false;
    } else if (before?.state != PrinterState.paused) {
      if (wanted) return null;
      return (title: 'Impression en pause', text: _why(status) ?? 'Si elle ne vient pas de vous, c’est souvent une bobine vide ou un fil coincé.');
    }
    return fresh.isEmpty ? null : (title: 'L’imprimante a besoin de vous', text: fresh.join(' '));
  }

  static String? _why(PrinterStatus status) => status.problems.isEmpty ? null : status.problems.join(' ');

  /// It was near enough to its end the last time it was asked.
  static bool _done(PrinterStatus s) =>
      (s.progress ?? 0) >= 97 ||
      (s.remaining != null && s.remaining! < const Duration(minutes: 3) && (s.progress ?? 0) > 50) ||
      (s.layer != null && s.totalLayers != null && s.totalLayers! > 0 && s.layer! >= s.totalLayers!);
}

/// A print that is followed, and what was last said about it.
class _Followed {
  _Followed(this.printer);

  final SavedPrinter printer;
  final alarm = PrintAlarm();
  PrinterLink? link;

  /// When it last said something, and since when it is followed.
  DateTime heard = DateTime.now();
  final since = DateTime.now();

  /// In the notification.
  String text = 'L’impression commence…';
  int? percent;
  bool silent = false, asking = false;

  void hangUp() {
    final old = link;
    link = null;
    unawaited(old?.close());
  }
}

/// Follows prints until their end, app hidden or phone locked, behind a notification: the phone calls the user when one waits,
/// stops or ends. The screens that already talk to a printer tell what they hear: it accepts few connections.
class PrintFollow extends ChangeNotifier {
  PrintFollow(this._studio, {this.pace = const Duration(seconds: 45), this.silence = const Duration(hours: 1)});

  final Studio _studio;

  /// How often a printer is asked, when no screen does.
  final Duration pace;

  /// How long a printer may say nothing before the phone gives up.
  final Duration silence;

  /// By [SavedPrinter.key], the one chosen last at the end.
  final _all = <String, _Followed>{};

  /// Those that are followed.
  List<SavedPrinter> get printers => [for (final one in _all.values) one.printer];

  /// The printer whose page is on the screen.
  SavedPrinter? looking;

  Timer? _timer;
  bool _disposed = false;

  static const _patience = Duration(minutes: 20);

  bool follows(SavedPrinter other) => _all.containsKey(other.key);

  /// The file of a print to follow is on its way: [begin] comes next. False when the phone may not show it.
  Future<bool> prepare(SavedPrinter chosen, [PrinterStatus? now]) async {
    if (_disposed) return false;
    _all.remove(chosen.key)?.hangUp();
    final one = _all[chosen.key] = _Followed(chosen);
    if (now != null) _describe(one, now);
    notifyListeners();
    if (!await _show()) {
      await end(chosen);
      return false;
    }
    return true;
  }

  Future<void> sending(SavedPrinter to, int percent) async {
    if (_all[to.key] case final _Followed one) {
      one
        ..text = 'Envoi du fichier · $percent\u00A0%'
        ..percent = percent;
      await _show();
    }
  }

  /// Follows the print that starts now, or that is on its way. False when the phone may not show it.
  Future<bool> begin(SavedPrinter chosen, [PrinterStatus? now]) async {
    if (!await prepare(chosen, now) || _disposed) return false;
    _timer ??= Timer.periodic(pace, (_) => _all.values.toList().forEach(_ask));
    if (now != null) hear(chosen, now);
    await _keep();
    return true;
  }

  Future<void> end(SavedPrinter chosen) async {
    final one = _all.remove(chosen.key);
    if (one == null) return;
    one.hangUp();
    if (_all.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
    if (!_disposed) notifyListeners();
    await _keep(but: chosen);
    _all.isEmpty ? await _studio.device.unfollow() : await _show();
  }

  /// In the preferences: which ones were followed, for the case where the phone stops the app.
  static const _kept = 'followed';
  Set<String> get _before => switch (_studio.prefs[_kept]) {
    final String one => {one}, // the versions that followed one at a time
    final List<dynamic> several => {...several.whereType<String>()},
    _ => const {},
  };
  Future<void> _keep({SavedPrinter? but}) async {
    final all = {..._before.where((key) => _studio.savedPrinters.any((p) => p.key == key)), ..._all.keys}..remove(but?.key);
    await _studio.setPref(_kept, all.isEmpty ? null : all.toList());
  }

  /// The phone had stopped the app: asks the printers that were followed, but for the one that the plate asks already.
  Future<void> recall() async {
    for (final printer in _studio.savedPrinters) {
      if (follows(printer) || !_before.contains(printer.key) || printer.key == _studio.linkedPrinter?.key) continue;
      final link = printer.connect();
      try {
        hear(printer, await link.status());
      } on PrinterException {
        // Its page tells later.
      } finally {
        await link.close();
      }
    }
  }

  /// See [PrintAlarm.expect].
  void expect(SavedPrinter from) => _all[from.key]?.alarm.expect();

  /// What a screen just learnt.
  void hear(SavedPrinter from, PrinterStatus news) {
    if (_disposed) return;
    final one = _all[from.key];
    if (one == null) {
      // The phone had stopped the app; the print may still be on its way.
      if (_before.contains(from.key)) unawaited(news.active ? begin(from, news) : _keep(but: from));
      return;
    }
    one
      ..heard = DateTime.now()
      ..silent = false;
    final told = one.alarm.hear(news), late = !one.alarm.begun && one.heard.difference(one.since) > _patience;
    if (told != null) _call(one, told);
    if (one.alarm.over || late) {
      unawaited(end(from));
    } else {
      _describe(one, news);
      unawaited(_show());
    }
  }

  void _call(_Followed one, PrintNews news) {
    const away = {AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.detached};
    if (looking?.key == one.printer.key && !away.contains(WidgetsBinding.instance.lifecycleState)) return; // it is before their eyes
    unawaited(_studio.device.alert(news.title, '${one.printer.name} : ${news.text}', about: one.printer.key));
  }

  void _describe(_Followed one, PrinterStatus s) {
    final percent = s.active ? s.progress?.floor() : null;
    one
      ..percent = percent
      ..text = !s.active
          ? 'L’impression commence…'
          : [
              if (s.state == PrinterState.paused) 'En pause' else ?s.activity,
              if (percent != null) '$percent\u00A0%',
              if (s.state == PrinterState.printing && s.remaining != null) 'fin ${formatEnd(s.remaining!)}',
            ].join(' · ');
  }

  /// In the notification that stays. The phone lets the app sleep when this is not said now and then.
  Future<bool> _show() {
    String words(_Followed one) => one.silent ? 'Ne répond pas en ce moment. Dernière nouvelle : ${one.text}' : one.text;
    if (_all.values.singleOrNull case final _Followed one) return _studio.device.follow(one.printer.name, words(one), one.percent);
    // The bar is the one of the print that has the longest way to go.
    final known = [for (final one in _all.values) ?one.percent]..sort();
    return _studio.device.follow(
      '${_all.length} impressions suivies',
      [for (final one in _all.values) '${one.printer.name} : ${words(one)}'].join('\n'),
      known.firstOrNull,
    );
  }

  Future<void> _ask(_Followed one) async {
    if (one.asking) return;
    final quiet = DateTime.now().difference(one.heard);
    // A screen talks to it: one connection is enough.
    if (quiet < pace * .8) return one.hangUp();
    one.asking = true;
    bool still() => !_disposed && identical(_all[one.printer.key], one);
    try {
      final news = await (one.link ??= one.printer.connect()).status();
      if (still()) hear(one.printer, news);
    } catch (e) {
      if (e is! PrinterException) debugPrint('Print not followed: $e');
      one.hangUp();
      if (!still()) return;
      if (quiet > silence) {
        _call(one, (title: 'L’imprimante ne répond plus', text: 'Son impression n’est plus suivie.'));
        await end(one.printer);
      } else {
        one.silent = quiet > pace * 3;
        await _show();
      }
    } finally {
      one.asking = false;
      if (!still()) one.hangUp();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    for (final one in _all.values) {
      one.hangUp();
    }
    super.dispose();
  }
}
