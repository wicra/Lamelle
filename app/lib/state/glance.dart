import 'dart:async';

import 'package:flutter/foundation.dart';

import '../printer/link.dart';
import 'printers.dart';
import 'studio.dart';

/// What every printer of the user is doing, as long as their list is on the screen.
class PrintersGlance extends ChangeNotifier {
  PrintersGlance(this._studio, {this.pace = const Duration(seconds: 8)}) {
    _studio.watch.hold();
    wake();
  }

  final Studio _studio;
  final Duration pace;

  final _links = <String, PrinterLink>{}, _said = <String, PrinterStatus?>{}, _asking = <String>{}, _missed = <String>{};
  Timer? _timer;
  bool _disposed = false;

  /// Whether it answered, or failed to, at least once.
  bool heard(SavedPrinter printer) => _said.containsKey(printer.key);

  /// What it last said; null when it does not answer.
  PrinterStatus? of(SavedPrinter printer) => _said[printer.key];

  /// The list is on the screen again.
  void wake() {
    if (_disposed || _timer != null) return;
    _timer = Timer.periodic(pace, (_) => _round());
    _round();
  }

  /// Another page talks to them now: they accept few connections.
  void sleep() {
    _timer?.cancel();
    _timer = null;
    for (final link in _links.values) {
      unawaited(link.close());
    }
    _links.clear();
  }

  /// One that is slow, or off, does not keep the others waiting.
  void _round() => _studio.savedPrinters.forEach(_ask);

  Future<void> _ask(SavedPrinter printer) async {
    if (!_asking.add(printer.key)) return;
    final link = _links[printer.key] ??= printer.connect();
    PrinterStatus? news;
    try {
      news = await link.status();
    } on PrinterException {
      // Off, or out of reach.
    } finally {
      _asking.remove(printer.key);
    }
    if (_disposed || _links[printer.key] != link) return;
    if (news == null) {
      _links.remove(printer.key);
      unawaited(link.close());
      // One missed answer says nothing.
      if (_said[printer.key] != null && _missed.add(printer.key)) return;
    } else {
      _missed.remove(printer.key);
      _studio.watch.tell(printer, news);
      _studio.follow.hear(printer, news);
    }
    _said[printer.key] = news;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    sleep();
    _studio.watch.release();
    super.dispose();
  }
}
