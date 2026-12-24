import 'dart:io';

enum PrinterState { idle, printing, paused, busy, error }

class PrinterStatus {
  const PrinterStatus({
    required this.state,
    this.progress,
    this.file,
    this.layer,
    this.totalLayers,
    this.remaining,
    this.nozzle,
    this.nozzleTarget,
    this.bed,
    this.bedTarget,
  });

  final PrinterState state;

  /// 0 to 100.
  final double? progress;
  final String? file;
  final int? layer, totalLayers;
  final Duration? remaining;
  final double? nozzle, nozzleTarget, bed, bedTarget;
}

/// Message for the user.
class PrinterException implements Exception {
  const PrinterException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Port for a printer on the local network. A brand is added by implementing it.
abstract interface class PrinterLink {
  Future<PrinterStatus> status();
  Future<void> upload(File file, String name, void Function(double part) progress);

  /// [trays]: tray of the filament changer for each filament of the G-code, when there is one.
  Future<void> start(String name, {required bool levelBed, Map<int, int> trays = const {}});
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
  Future<void> close();
}

/// Sends a file and starts it, only on a printer that waits for work.
Future<void> sendToPrinter(
  PrinterLink link,
  File file,
  String name, {
  required bool start,
  required bool levelBed,
  Map<int, int> trays = const {},
  required void Function(double part) progress,
}) async {
  Future<void> checkIdle() async {
    final status = await link.status();
    if (status.state != PrinterState.idle) throw const PrinterException('L’imprimante est déjà occupée. Rien n’a été lancé.');
  }

  if (start) await checkIdle();
  await link.upload(file, name, progress);
  if (!start) return;
  await checkIdle();
  await link.start(name, levelBed: levelBed, trays: trays);
}

/// Printers choke on accents and spaces in file names.
String printerFileName(String name) {
  const from = 'àâäáãçéèêëîïíôöóõùûüúÿñ', to = 'aaaaaceeeeiiioooouuuuyn';
  var clean = name.toLowerCase().endsWith('.gcode') ? name.substring(0, name.length - 6) : name;
  clean = clean.split('').map((c) {
    final i = from.indexOf(c.toLowerCase());
    return i < 0 ? c : to[i];
  }).join();
  clean = clean.replaceAll(RegExp(r'[^\w.-]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
  if (clean.length > 60) clean = clean.substring(0, 60);
  return '${clean.isEmpty ? 'impression' : clean}.gcode';
}
