import 'dart:async';

import 'package:flutter/foundation.dart';

import '../printer/link.dart';
import 'printers.dart';
import 'studio.dart';

/// Follows the printer of the user while the plate is on the screen. It never complains: a printer that is off, or out of
/// reach, is simply not shown as connected.
class PrinterWatch extends ChangeNotifier {
  PrinterWatch(this._studio);

  final Studio _studio;

  /// The one followed, and what it last said; null as long as it does not answer.
  SavedPrinter? printer;
  PrinterStatus? status;

  PrinterLink? _link;
  Timer? _timer;
  int _holds = 1, _failures = 0;
  bool _asking = false, _disposed = false;

  /// The screens that talk to a printer themselves ask for silence: printers accept few connections.
  void hold() {
    _holds++;
    if (_holds == 1) _leave();
  }

  void release() {
    _holds--;
    // Not at once: a screen that is closing says it, when nothing may be drawn again.
    if (_holds == 0) scheduleMicrotask(follow);
  }

  /// Looks for the printer to follow: the one of this plate, and the last one used if there are several.
  void follow() {
    if (_disposed) return;
    final next = _studio.linkedPrinter;
    if (next?.key != printer?.key) {
      _leave();
      status = null;
      printer = next;
      _failures = 0;
      notifyListeners();
    }
    if (_holds == 0 && printer != null && !_asking) {
      _timer?.cancel();
      _timer = Timer(Duration.zero, _ask);
    }
  }

  /// The spools of the followed printer; none when it does not answer.
  Future<List<Tray>> trays() async {
    final asked = printer;
    if (asked == null || _holds > 0) return const [];
    try {
      return (await (_link ??= asked.connect()).changer()).trays;
    } on PrinterException {
      return const [];
    }
  }

  /// What another screen just learnt.
  void tell(SavedPrinter from, PrinterStatus? news) {
    if (_disposed || from.key != printer?.key) return;
    status = news;
    notifyListeners();
  }

  Future<void> _ask() async {
    final asked = printer;
    if (asked == null || _holds > 0 || _disposed) return;
    _asking = true;
    final link = _link ??= asked.connect();
    PrinterStatus? news;
    try {
      news = await link.status();
      _failures = 0;
    } on PrinterException {
      _failures++;
    } catch (e) {
      debugPrint('Printer not followed: $e');
      _failures++;
    }
    _asking = false;
    if (_disposed) return;
    if (link != _link) return follow();
    if (news != null) _studio.follow.hear(asked, news);
    // One missed answer says nothing.
    if (news != null || _failures > 1) {
      status = news;
      notifyListeners();
    }
    if (news == null) _leave();
    if (_holds > 0) return;
    _timer = Timer(
      Duration(
        seconds: news == null
            ? (_failures > 3 ? 60 : 8)
            : news.active
            ? 6
            : 20,
      ),
      _ask,
    );
  }

  void _leave() {
    _timer?.cancel();
    final link = _link;
    _link = null;
    unawaited(link?.close());
  }

  @override
  void dispose() {
    _disposed = true;
    _leave();
    super.dispose();
  }
}
