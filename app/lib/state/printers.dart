import 'dart:async';

import '../printer/centauri2.dart';
import '../printer/home_assistant.dart';
import '../printer/link.dart';
import '../printer/moonraker.dart';
import 'studio.dart';

enum PrinterKind {
  centauri2('Centauri 2 / Carbon 2'),
  homeAssistant('Home Assistant'),
  klipper('Klipper (Neptune 4…)');

  const PrinterKind(this.label);

  final String label;
}

/// A printer of the user, as remembered by the app.
class SavedPrinter {
  const SavedPrinter({required this.kind, required this.name, required this.host, this.code = '', this.serial, this.longLived = false});

  SavedPrinter.fromJson(Map<String, dynamic> j)
    : kind = PrinterKind.values.byName(j['kind'] as String),
      name = j['name'] as String,
      host = j['host'] as String,
      code = j['code'] as String? ?? '',
      serial = j['serial'] as String?,
      longLived = j['longLived'] == true;

  final PrinterKind kind;

  /// [host] is the whole address of Home Assistant, and [code] its token, for a printer reached through it.
  final String name, host, code;

  /// Number of the printer: its own, or the one Home Assistant gave it.
  final String? serial;

  /// Whether [code] is a token made by the user, and not by a sign-in.
  final bool longLived;

  Map<String, dynamic> toJson() => {'kind': kind.name, 'name': name, 'host': host, 'code': code, 'serial': ?serial, if (longLived) 'longLived': true};

  SavedPrinter renamed(String name) => SavedPrinter(kind: kind, name: name, host: host, code: code, serial: serial, longLived: longLived);

  /// Where it is, for the user.
  String get place => kind == PrinterKind.homeAssistant ? Uri.parse(host).host : host;

  HomeAssistant get server => HomeAssistant(Uri.parse(host), HomeAssistantAccess(token: code, longLived: longLived));

  PrinterLink connect() {
    final parts = host.split(':');
    return switch (kind) {
      PrinterKind.centauri2 => Centauri2(host: host, accessCode: code.isEmpty ? '123456' : code, serial: serial),
      PrinterKind.homeAssistant => HomeAssistantPrinter(server: server, entry: serial!),
      PrinterKind.klipper => Moonraker(host: parts.first, port: int.tryParse(parts.elementAtOrNull(1) ?? '') ?? 7125),
    };
  }

  /// G-code only suits the printer it was made for.
  bool suits(String model) => switch (kind) {
    PrinterKind.centauri2 || PrinterKind.homeAssistant => RegExp(r'Centauri( Carbon)? 2').hasMatch(model),
    PrinterKind.klipper => !model.contains('Centauri'),
  };
}

extension PrintersOfStudio on Studio {
  List<SavedPrinter> get savedPrinters => [for (final p in printerData) SavedPrinter.fromJson(p)];

  /// Keeps this list. A session of Home Assistant that no printer uses any more is ended there too.
  Future<void> savePrinters(List<SavedPrinter> list) async {
    final kept = {for (final p in list) p.code};
    final left = savedPrinters.where((p) => p.kind == PrinterKind.homeAssistant && !kept.contains(p.code)).toList();
    await writePrinters([for (final p in list) p.toJson()]);
    for (final p in left) {
      unawaited(p.server.signOut());
    }
  }
}
