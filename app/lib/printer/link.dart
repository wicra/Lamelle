import 'dart:io';
import 'dart:typed_data';

enum PrinterState { idle, printing, paused, busy, error }

/// The four paces of the Centauri 2, from 0.
enum PrintSpeed {
  silent('Silencieux'),
  balanced('Équilibré'),
  sport('Sport'),
  ludicrous('Extrême');

  const PrintSpeed(this.label);

  final String label;
}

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
    this.light,
    this.speed,
    this.camera = false,
  });

  final PrinterState state;

  /// 0 to 100.
  final double? progress;
  final String? file;
  final int? layer, totalLayers;
  final Duration? remaining;
  final double? nozzle, nozzleTarget, bed, bedTarget;

  /// Null where the printer has none, or does not let it be changed.
  final bool? light;
  final PrintSpeed? speed;
  final bool camera;

  /// A print is on its way, even if it waits.
  bool get active => state == PrinterState.printing || state == PrinterState.paused;
}

/// What a place of the filament changer holds, as the printer tells it. All is empty when nothing is there.
class Tray {
  const Tray({this.name = '', this.type = '', this.color = ''});

  final String name, type;

  /// Such as "#2850DF".
  final String color;

  bool get isEmpty => name.isEmpty && type.isEmpty && color.isEmpty;

  /// 0xRRGGBB, or none when the printer did not say.
  int? get rgb {
    final hex = color.replaceFirst('#', '');
    return hex.length < 6 ? null : int.tryParse(hex.substring(0, 6), radix: 16);
  }

  /// Whether a filament of this type can come from it: "PLA" suits "PLA", "PLA+" and "PLA-CF" do not suit each other.
  bool suits(String wanted) => !isEmpty && (type.isEmpty || wanted.isEmpty || type.toUpperCase() == wanted.toUpperCase());
}

/// Chooses a tray for each filament of a print: the same type, then the closest colour, and not twice the same if possible.
/// A filament that no tray suits has none.
Map<int, int> matchTrays(Map<int, ({String type, int rgb})> filaments, List<Tray> trays) {
  int distance(int a, int b) => [16, 8, 0].fold(0, (sum, shift) => sum + (((a >> shift) & 255) - ((b >> shift) & 255)).abs());
  final pairs = [
    for (final MapEntry(key: slot, value: filament) in filaments.entries)
      for (final (i, tray) in trays.indexed)
        if (tray.suits(filament.type)) (slot: slot, tray: i, far: tray.rgb == null ? 1000 : distance(tray.rgb!, filament.rgb)),
  ]..sort((a, b) => a.far != b.far ? a.far - b.far : a.tray - b.tray);
  final chosen = <int, int>{};
  for (final p in pairs) {
    if (!chosen.containsKey(p.slot) && !chosen.containsValue(p.tray)) chosen[p.slot] = p.tray;
  }
  for (final p in pairs) {
    chosen.putIfAbsent(p.slot, () => p.tray);
  }
  return chosen;
}

/// Message for the user.
class PrinterException implements Exception {
  const PrinterException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Port for a printer. A brand, or a way to reach it, is added by implementing it.
abstract interface class PrinterLink {
  Future<PrinterStatus> status();

  /// What the filament changer holds, in order; empty without a changer.
  Future<List<Tray>> trays();

  /// [progress] receives the part already sent, or null once only the printer knows.
  Future<void> upload(File file, String name, void Function(double? part) progress);

  /// [trays]: tray of the filament changer for each filament of the G-code, when there is one.
  Future<void> start(String name, {required bool levelBed, Map<int, int> trays = const {}});
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();

  /// Only when [PrinterStatus] tells the present value.
  Future<void> setLight(bool on);
  Future<void> setSpeed(PrintSpeed speed);

  /// JPEG pictures, as long as someone listens.
  Stream<Uint8List> camera();
  Future<void> close();
}

/// Sends a file and starts it, only on a printer that waits for work: nothing tells what a transfer does to a running print.
Future<void> sendToPrinter(
  PrinterLink link,
  File file,
  String name, {
  required bool start,
  required bool levelBed,
  Map<int, int> trays = const {},
  required void Function(double? part) progress,
}) async {
  Future<void> checkIdle() async {
    final status = await link.status();
    if (status.state != PrinterState.idle) throw const PrinterException('L’imprimante est occupée. Rien n’a été lancé.');
  }

  await checkIdle();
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
