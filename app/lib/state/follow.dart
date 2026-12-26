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

/// Follows a print until its end, app hidden or phone locked, behind a notification: the phone calls the user when the print waits,
/// stops or ends. The screens that already talk to the printer tell what they hear: it accepts few connections.
class PrintFollow extends ChangeNotifier {
  PrintFollow(this._studio, {this.pace = const Duration(seconds: 45), this.silence = const Duration(hours: 1)});

  final Studio _studio;

  /// How often the printer is asked, when no screen does.
  final Duration pace;

  /// How long a printer may say nothing before the phone gives up.
  final Duration silence;

  /// The one followed; null for none.
  SavedPrinter? printer;

  /// The page of this printer is on the screen.
  bool looking = false;

  PrintAlarm _alarm = PrintAlarm();
  PrinterLink? _link;
  Timer? _timer;
  DateTime _heard = DateTime.now(), _since = DateTime.now();
  ({String text, int? percent})? _shown;
  bool _asking = false, _disposed = false;

  static const _patience = Duration(minutes: 20);

  bool follows(SavedPrinter other) => printer?.key == other.key;

  /// The file of a print to follow is on its way: [begin] comes next. False when the phone may not show it.
  Future<bool> prepare(SavedPrinter chosen, [PrinterStatus? now]) async {
    if (_disposed) return false;
    _leave();
    printer = chosen;
    _alarm = PrintAlarm();
    _heard = _since = DateTime.now();
    notifyListeners();
    if (!await _show(now)) {
      await end();
      return false;
    }
    return true;
  }

  Future<void> sending(int percent) async {
    if (printer case final SavedPrinter p) await _studio.device.follow(p.name, 'Envoi du fichier · $percent\u00A0%', percent);
  }

  /// Follows the print that starts now, or that is on its way. False when the phone may not show it.
  Future<bool> begin(SavedPrinter chosen, [PrinterStatus? now]) async {
    if (!await prepare(chosen, now) || _disposed) return false;
    _timer = Timer.periodic(pace, (_) => _ask());
    if (now != null) hear(chosen, now);
    await _studio.setPref(_kept, printer?.key);
    return true;
  }

  Future<void> end() async {
    if (printer == null) return;
    _leave();
    printer = null;
    notifyListeners();
    await _studio.setPref(_kept, null);
    await _studio.device.unfollow();
  }

  /// In the preferences: which one was followed, for the case where the phone stops the app.
  static const _kept = 'followed';

  /// See [PrintAlarm.expect].
  void expect(SavedPrinter from) {
    if (follows(from)) _alarm.expect();
  }

  /// What a screen just learnt.
  void hear(SavedPrinter from, PrinterStatus news) {
    if (_disposed) return;
    if (printer == null && _studio.prefs[_kept] == from.key) {
      // The phone had stopped the app; the print may still be on its way.
      unawaited(news.active ? begin(from, news) : _studio.setPref(_kept, null));
      return;
    }
    if (!follows(from)) return;
    _heard = DateTime.now();
    final told = _alarm.hear(news), late = !_alarm.begun && _heard.difference(_since) > _patience;
    if (told != null) _call(told);
    _alarm.over || late ? unawaited(end()) : unawaited(_show(news));
  }

  void _call(PrintNews news) {
    const away = {AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.detached};
    if (looking && !away.contains(WidgetsBinding.instance.lifecycleState)) return; // it is before their eyes
    unawaited(_studio.device.alert(news.title, '${printer!.name} : ${news.text}'));
  }

  /// In the notification that stays. The phone lets the app sleep when this is not said now and then.
  Future<bool> _show(PrinterStatus? s) {
    final percent = s != null && s.active ? s.progress?.floor() : null;
    final text = s == null || !s.active
        ? 'L’impression commence…'
        : [
            if (s.state == PrinterState.paused) 'En pause' else ?s.activity,
            if (percent != null) '$percent\u00A0%',
            if (s.state == PrinterState.printing && s.remaining != null) 'fin ${formatEnd(s.remaining!)}',
          ].join(' · ');
    _shown = (text: text, percent: percent);
    return _studio.device.follow(printer!.name, text, percent);
  }

  Future<void> _ask() async {
    final asked = printer;
    if (asked == null || _asking) return;
    final since = DateTime.now().difference(_heard);
    // A screen talks to it: one connection is enough.
    if (since < pace * .8) return _hangUp();
    _asking = true;
    try {
      final news = await (_link ??= asked.connect()).status();
      if (follows(asked)) hear(asked, news);
    } catch (e) {
      if (e is! PrinterException) debugPrint('Print not followed: $e');
      _hangUp();
      if (!follows(asked) || _disposed) return;
      if (since > silence) {
        _call((title: 'L’imprimante ne répond plus', text: 'Son impression n’est plus suivie.'));
        await end();
      } else if (since > pace * 3) {
        await _studio.device.follow(printer!.name, 'Ne répond pas en ce moment. Dernière nouvelle : ${_shown?.text}', _shown?.percent);
      } else {
        await _studio.device.follow(printer!.name, _shown?.text ?? '', _shown?.percent);
      }
    } finally {
      _asking = false;
    }
  }

  void _hangUp() {
    final link = _link;
    _link = null;
    unawaited(link?.close());
  }

  void _leave() {
    _timer?.cancel();
    _timer = null;
    _hangUp();
  }

  @override
  void dispose() {
    _disposed = true;
    _leave();
    super.dispose();
  }
}
