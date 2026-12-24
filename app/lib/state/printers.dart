import '../printer/centauri2.dart';
import '../printer/link.dart';
import '../printer/moonraker.dart';
import 'studio.dart';

enum PrinterKind {
  centauri2('Centauri 2 / Carbon 2'),
  klipper('Klipper (Neptune 4…)');

  const PrinterKind(this.label);

  final String label;
}

/// A printer of the user, as remembered by the app.
class SavedPrinter {
  const SavedPrinter({required this.kind, required this.name, required this.host, this.code = '', this.serial});

  SavedPrinter.fromJson(Map<String, dynamic> j)
    : kind = PrinterKind.values.byName(j['kind'] as String),
      name = j['name'] as String,
      host = j['host'] as String,
      code = j['code'] as String? ?? '',
      serial = j['serial'] as String?;

  final PrinterKind kind;
  final String name, host, code;
  final String? serial;

  Map<String, dynamic> toJson() => {'kind': kind.name, 'name': name, 'host': host, 'code': code, 'serial': ?serial};

  PrinterLink connect() {
    final parts = host.split(':');
    return switch (kind) {
      PrinterKind.centauri2 => Centauri2(host: host, accessCode: code.isEmpty ? '123456' : code, serial: serial),
      PrinterKind.klipper => Moonraker(host: parts.first, port: int.tryParse(parts.elementAtOrNull(1) ?? '') ?? 7125),
    };
  }

  /// G-code only suits the printer it was made for.
  bool suits(String model) => switch (kind) {
    PrinterKind.centauri2 => RegExp(r'Centauri( Carbon)? 2').hasMatch(model),
    PrinterKind.klipper => !model.contains('Centauri'),
  };
}

extension PrintersOfStudio on Studio {
  List<SavedPrinter> get savedPrinters => [for (final p in prefs['printers'] as List? ?? const []) SavedPrinter.fromJson((p as Map).cast())];
  Future<void> savePrinters(List<SavedPrinter> list) => setPref('printers', [for (final p in list) p.toJson()]);
}
