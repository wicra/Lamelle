import 'dart:async';

import 'package:flutter/foundation.dart';

import '../printer/control.dart';
import '../printer/link.dart';
import 'printers.dart';
import 'studio.dart';
import 'trial.dart';

/// The talk with a printer while its page is open: what it says, every two seconds, and what it is asked to do.
class PrinterSession extends ChangeNotifier {
  PrinterSession(this._studio, this.printer) : link = printer.connect() {
    _studio.watch.hold();
    wake();
  }

  final Studio _studio;
  final SavedPrinter printer;
  final PrinterLink link;

  /// What it last said; null as long as it did not answer.
  PrinterStatus? status;
  Changer changer = const Changer();

  /// The trial of its changer that this phone leads.
  ChangerRun? _run;

  /// How the trial of its changer goes, or how the last one went.
  ChangerTrial? get trial => _run?.trial ?? changer.trial;

  /// Whether the trial needs this page to stay open.
  bool get trialNeedsPhone => link.ability<TrialControl>() == null;

  /// Takes each place of the changer to the nozzle, to know that they all feed before a print does.
  Future<void> tryChanger() async {
    if (link.ability<TrialControl>() case final TrialControl control) {
      _run = null;
      await act(control.tryChanger);
      return;
    }
    if (acting) return;
    acting = true;
    final run = _run = ChangerRun(link, () {
      if (!_disposed) notifyListeners();
    });
    try {
      await run.run();
    } finally {
      acting = false;
      _rounds = 0;
      if (!_disposed) unawaited(refresh());
    }
  }

  /// Why it does not answer any more.
  String? error;

  /// Something was asked, and it did not take it yet.
  bool acting = false;

  /// It went on, and stopped again at once: what stopped it is still there.
  bool relapsed = false;

  /// The user has just ended a print from here.
  bool stopped = false;

  /// The layer it was asked to go on from, then whether it did.
  int? _from;
  bool _went = false;

  Timer? _timer;
  Future<void>? _asking;
  int _rounds = 0;
  bool _disposed = false;

  /// Printers accept few connections: none is kept from the background.
  void sleep() {
    _timer?.cancel();
    _timer = null;
    unawaited(link.close());
  }

  void wake() {
    if (_timer != null || _disposed) return;
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => refresh());
    unawaited(refresh());
  }

  Future<void> refresh() => _asking ??= _ask().whenComplete(() => _asking = null);

  void _relapse(PrinterStatus news) {
    final from = _from, layer = news.layer ?? 0;
    if (from == null) return;
    if (news.state == PrinterState.printing && layer <= from + 1) {
      _went = true;
    } else if (_went || !news.active) {
      relapsed = news.state == PrinterState.paused && layer <= from + 1;
      _from = null;
      _went = false;
    }
  }

  /// Goes on with the print.
  Future<bool> resume() {
    relapsed = _went = false;
    _from = status?.layer ?? 0;
    return act(link.resume);
  }

  /// Waits: this time, because the user wants it.
  Future<bool> pause() {
    relapsed = _went = false;
    _from = null;
    _studio.follow.expect(printer);
    return act(link.pause);
  }

  /// Ends the print, one way or another: what it did not use is still on the spools.
  Future<bool> stop(Future<void> Function() how, {bool first = false}) async {
    final before = status;
    _studio.follow.expect(printer);
    if (!await act(how, first: first)) return false;
    stopped = before?.active ?? false;
    await _studio.spools.stopped(printer, before);
    return true;
  }

  Future<void> _ask() async {
    try {
      final news = await link.status();
      if (_disposed) return;
      status = news;
      error = null;
      if (news.active && !acting) stopped = false;
      _relapse(news);
      _studio.watch.tell(printer, news);
      _studio.follow.hear(printer, news);
    } on PrinterException catch (e) {
      if (_disposed) return;
      error = e.message;
    }
    notifyListeners();
    // What feeds it changes less often.
    if (error != null || (_rounds++ % 4 != 0 && !(changer.trial?.running ?? false))) return;
    try {
      changer = await link.changer();
    } on PrinterException {
      // Not a word about it: this printer has none.
    }
    if (!_disposed) notifyListeners();
  }

  /// Asks the printer for something, and tells the user when it refuses: false then. One thing at a time, unless it cannot
  /// wait: [first].
  Future<bool> act(Future<void> Function() action, {bool first = false}) async {
    if (acting && !first) return false;
    acting = true;
    notifyListeners();
    try {
      await action();
      // An answer already on its way tells how things were before.
      await _asking;
      _rounds = 0;
      await refresh();
      return true;
    } on PrinterException catch (e) {
      if (!_disposed) _studio.notify(e.message, error: true);
      return false;
    } finally {
      acting = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _run?.leave();
    sleep();
    _studio.watch.release();
    super.dispose();
  }
}
