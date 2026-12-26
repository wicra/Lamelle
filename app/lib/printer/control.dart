import 'dart:io';
import 'dart:typed_data';

import 'link.dart';

// What only some printers can do, or only when reached some way. A link implements what it knows, and the app shows the
// controls of this alone.

abstract interface class HeatControl {
  /// The most that can be asked, in degrees.
  int get maxNozzle;
  int get maxBed;

  /// 0 turns off, null leaves as it is.
  Future<void> heat({int? nozzle, int? bed});
}

/// For the fans that [PrinterStatus.fans] tells.
abstract interface class FanControl {
  /// 0 to 100.
  Future<void> setFan(PrinterFan fan, int percent);
}

abstract interface class MotionControl {
  /// Whether the plate goes up and down, and not the head.
  bool get plateLifts;

  /// Finds where the axes are: nothing moves by hand before.
  Future<void> home();

  /// In millimetres. More than 0 along z takes the nozzle and the plate apart.
  Future<void> move(MotionAxis axis, double distance);
}

/// For the places that [Changer.trays] tells.
abstract interface class SpoolControl {
  /// Takes the filament of a place to the nozzle, or back.
  Future<void> load(int tray);
  Future<void> unload(int tray);

  /// See [Changer.refill].
  Future<void> setRefill(bool on);

  /// Tells what a place holds, when the printer could not read it on the spool: one of the [filaments], and its colour.
  Future<void> describe(int tray, String filament, String color);

  /// The names it knows, by type.
  Map<String, List<String>> get filaments;

  /// The colours of its own screen, such as "#2850DF".
  List<String> get colors;
}

/// What a printer measures by itself, to print better.
enum PrinterCheck { plate, vibration, heating, all }

abstract interface class CheckControl {
  Future<void> check(PrinterCheck what);
}

/// For the objects that [PrinterStatus.parts] tells.
abstract interface class PartControl {
  /// Leaves one out for the rest of the print. It cannot be undone.
  Future<void> leaveOut(PrintPart part);
}

abstract interface class EmergencyControl {
  /// Cuts everything at once.
  Future<void> stopAtOnce();
}

/// A file that a printer holds.
class PrinterFile {
  const PrinterFile({required this.name, this.time, this.grams, this.layers, this.bytes, this.filaments = const []});

  final String name;

  /// As the slicer told; null when not known.
  final Duration? time;
  final double? grams;
  final int? layers, bytes;

  /// The filaments of its G-code: number, type and colour such as "#2850DF". Empty when not known.
  final List<({int slot, String type, String color})> filaments;
}

abstract interface class FileControl {
  /// The newest first.
  Future<List<PrinterFile>> files();

  /// Null when it has none.
  Future<Uint8List?> picture(PrinterFile file);
  Future<void> delete(PrinterFile file);

  /// In bytes; null when not known.
  Future<int?> freeSpace();
}

enum PrintOutcome { done, stopped, running, unknown }

/// What became of the pictures taken during a print.
enum FilmState { none, pictures, ready, lost }

class PastPrint {
  const PastPrint({
    required this.id,
    required this.file,
    required this.outcome,
    this.spent,
    this.film = FilmState.none,
    this.filmPath = '',
    this.filmBytes = 0,
  });

  final String id, file;
  final PrintOutcome outcome;

  /// The clocks of printers are wrong, but not their durations.
  final Duration? spent;
  final FilmState film;

  /// Where the pictures or the video are on the printer, and how big the video is; 0 when not known.
  final String filmPath;
  final int filmBytes;
}

abstract interface class HistoryControl {
  /// The newest first.
  Future<List<PastPrint>> history();
  Future<void> forget(PastPrint print);

  /// Makes a video of the pictures. It takes a moment: see [PrinterStatus.activity], then [history].
  Future<void> makeFilm(PastPrint print);

  /// Copies the video to this phone.
  Future<void> fetchFilm(PastPrint print, File to, void Function(double? part) progress);
}
