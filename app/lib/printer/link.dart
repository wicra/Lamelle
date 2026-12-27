import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'control.dart' show ChangerTrial;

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
    this.codes = const [],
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
    this.parts = const [],
  });

  final PrinterState state;

  /// What it does at this very moment, when that says more than [state].
  final String? activity;

  /// What is wrong and what to do about it, for the user.
  final List<String> problems;

  /// The same by their numbers, for the printers that give some.
  final List<int> codes;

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

  /// The objects of the print, for those that can leave one out. In the order of the file.
  final List<PrintPart> parts;

  /// A print is on its way, even if it waits.
  bool get active => state == PrinterState.printing || state == PrinterState.paused;
}

/// One of the objects of a print.
class PrintPart {
  const PrintPart({required this.id, this.outline = const [], this.cancelled = false, this.current = false});

  /// How the printer calls it.
  final String id;

  /// Seen from above, in millimetres on the plate; empty when not known.
  final List<(double, double)> outline;

  /// Left out for the rest of the print, or being printed now.
  final bool cancelled, current;
}

/// What a place of the filament changer holds, as the printer tells it. All is empty when nothing is there.
class Tray {
  const Tray({this.name = '', this.type = '', this.color = '', this.counted = false, this.grams});

  final String name, type;

  /// Whether what is left of it is counted elsewhere than in this phone, and how much that is once the user told it.
  final bool counted;
  final double? grams;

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
  const Changer({this.trays = const [], this.loaded, this.refill, this.trial});

  final List<Tray> trays;

  /// The place whose filament is in the nozzle.
  final int? loaded;

  /// Whether it goes on with another spool of the same filament when one ends. Null when it does not tell.
  final bool? refill;

  /// How its last trial went, when it is not this phone that leads it.
  final ChangerTrial? trial;
}

/// What can be asked of a print, besides the place of its filaments.
enum PrintOption { levelBed, film, side, checkTrays }

/// How a print starts.
class PrintOptions {
  const PrintOptions({this.levelBed = true, this.film = false, this.smoothPlate = false, this.checkTrays = false, this.trays = const {}, this.tray});

  /// Whether the plate is measured before.
  final bool levelBed;

  /// Whether pictures are taken for a video.
  final bool film;

  /// Which side of the plate is up: the smooth one, or the textured one.
  final bool smoothPlate;

  /// Whether each filament is first taken to the nozzle, and the print left out when one does not come.
  final bool checkTrays;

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
  /// How long it may take to answer.
  Duration get timeout;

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

/// The network failed: nobody refused anything.
class NetworkCut extends PrinterException {
  const NetworkCut(super.message);
}

/// Does again what the network cut: a phone that changes antennas is back within seconds. Only for what does no harm twice: a
/// question, or a file from its beginning, never an order to print.
Future<T> insist<T>(Future<T> Function() ask, {required Duration timeout, void Function(double? part)? progress}) async {
  for (final wait in [timeout ~/ 4, timeout ~/ 2, timeout * 2]) {
    try {
      return await ask();
    } on NetworkCut {
      progress?.call(0);
      await Future<void>.delayed(wait);
    }
  }
  return ask();
}

/// Gives [file] to a request. A network that falls silent does not say so: when nothing has left for [patience], it is over.
Future<void> pour(File file, HttpClientRequest into, {required Duration patience, required void Function(double part) progress}) async {
  // Said at once: a connection that is already dead tells it while the file is being looked at.
  into.done.ignore();
  final size = await file.length();
  var sent = 0;
  await pourBytes(
    file.openRead().map((piece) {
      sent += piece.length;
      progress(sent / size);
      return piece;
    }),
    into,
    patience: patience,
  );
}

/// The same with what is already there.
Future<void> pourBytes(Stream<List<int>> bytes, HttpClientRequest into, {required Duration patience}) async {
  final silence = Completer<void>();
  Timer? watch;
  void moving() {
    watch?.cancel();
    watch = Timer(patience, () {
      silence.completeError(TimeoutException('Nothing leaves any more.', patience));
      into.abort();
    });
  }

  moving();
  into.done.ignore();
  try {
    await Future.any([
      silence.future,
      into.addStream(
        bytes.map((piece) {
          moving();
          return piece;
        }),
      ),
    ]);
  } finally {
    watch?.cancel();
  }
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
  void checkIdle(PrinterStatus status) {
    if (status.state != PrinterState.idle) throw const PrinterException('L’imprimante est occupée. Rien n’a été lancé.');
  }

  checkIdle(await link.status());
  await link.upload(file, name, progress);
  if (start == null) return;
  // The file is there: a cut now would waste all of it.
  checkIdle(await insist(link.status, timeout: link.timeout));
  try {
    await link.start(name, start);
  } on NetworkCut {
    // Only the answer may be lost. Asking again could print twice: what it does tells.
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(link.timeout ~/ 4);
      try {
        if ((await link.status()).state != PrinterState.idle) return;
      } on NetworkCut {
        // Not back yet.
      }
    }
    throw const PrinterException(
      'Le réseau a coupé au moment du lancement. Le fichier est dans l’imprimante : si elle ne commence pas, lancez-le depuis « Fichiers ».',
    );
  }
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
