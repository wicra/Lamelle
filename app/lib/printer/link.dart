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

/// What a printer blows with.
enum PrinterFan {
  part('Pièce'),
  side('Auxiliaire'),
  chamber('Caisson');

  const PrinterFan(this.label);

  final String label;
}

enum MotionAxis { x, y, z }

class PrinterStatus {
  const PrinterStatus({
    required this.state,
    this.activity,
    this.problems = const [],
    this.progress,
    this.file,
    this.layer,
    this.totalLayers,
    this.remaining,
    this.nozzle,
    this.nozzleTarget,
    this.bed,
    this.bedTarget,
    this.chamber,
    this.fans = const {},
    this.position = const {},
    this.homed,
    this.light,
    this.speed,
    this.camera = false,
    this.tellsWhy = true,
  });

  final PrinterState state;

  /// What it does at this very moment, when that says more than [state].
  final String? activity;

  /// What is wrong and what to do about it, for the user.
  final List<String> problems;

  /// Whether [problems] says why it stopped by itself. False where only its own screen does.
  final bool tellsWhy;

  /// 0 to 100.
  final double? progress;
  final String? file;
  final int? layer, totalLayers;
  final Duration? remaining;
  final double? nozzle, nozzleTarget, bed, bedTarget, chamber;

  /// 0 to 100, for those it has.
  final Map<PrinterFan, int> fans;

  /// In millimetres.
  final Map<MotionAxis, double> position;

  /// The axes that know where they are; null when it does not tell.
  final Set<MotionAxis>? homed;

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

/// What feeds the printer: the places of its filament changer, in order; none without a changer.
class Changer {
  const Changer({this.trays = const [], this.loaded, this.refill});

  final List<Tray> trays;

  /// The place whose filament is in the nozzle.
  final int? loaded;

  /// Whether it goes on with another spool of the same filament when one ends. Null when it does not tell.
  final bool? refill;
}

/// What can be asked of a print, besides the place of its filaments.
enum PrintOption { levelBed, film, side }

/// How a print starts.
class PrintOptions {
  const PrintOptions({this.levelBed = true, this.film = false, this.smoothPlate = false, this.trays = const {}, this.tray});

  /// Whether the plate is measured before.
  final bool levelBed;

  /// Whether pictures are taken for a video.
  final bool film;

  /// Which side of the plate is up: the smooth one, or the textured one.
  final bool smoothPlate;

  /// Place of the filament changer for each filament of the G-code.
  final Map<int, int> trays;

  /// One place for the whole print, when its filaments are not known. Without any of the two, the printer chooses.
  final int? tray;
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

  Future<Changer> changer();

  /// What it can be asked of a print.
  Set<PrintOption> get options;

  /// [progress] receives the part already sent, or null once only the printer knows.
  Future<void> upload(File file, String name, void Function(double? part) progress);

  /// Prints a file that the printer already has.
  Future<void> start(String name, PrintOptions options);

  /// These come back as soon as the printer did not refuse: it may need minutes, and [PrinterStatus.activity] tells them.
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

  /// None to only send it.
  PrintOptions? start,
  required void Function(double? part) progress,
}) async {
  Future<void> checkIdle() async {
    final status = await link.status();
    if (status.state != PrinterState.idle) throw const PrinterException('L’imprimante est occupée. Rien n’a été lancé.');
  }

  await checkIdle();
  await link.upload(file, name, progress);
  if (start == null) return;
  await checkIdle();
  await link.start(name, start);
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
