import 'dart:io';
import 'dart:typed_data';

import 'link.dart';

// What only some printers can do, or only when reached some way. A link implements what it knows, and the app shows the
// controls of this alone: see [Abilities].

/// For a link whose abilities depend on what answers at the other end. They are known once it told its status.
abstract interface class Depending {
  /// Whether it can really do what the interface [T] says.
  bool can<T>();
}

extension Abilities on PrinterLink {
  /// This link as a [T], or null when it cannot do that.
  T? ability<T>() {
    final Object me = this;
    return me is T && !(me is Depending && !me.can<T>()) ? me as T : null;
  }
}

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

  /// Tells what a place holds, when the printer could not read it on the spool: one of the [spoolNames], and its colour.
  Future<void> describe(int tray, String filament, String color);
}

/// For the places whose filament is counted elsewhere than in this phone: see [Tray.counted].
abstract interface class SpoolScale {
  /// How many grams are on the spool now.
  Future<void> setGrams(int tray, double grams);
}

/// How far the trial of a place is, or how it ended.
enum TrayTrial {
  waiting,
  loading,
  good,
  secondTry,
  empty,

  /// Another place left the printer stuck before.
  skipped,

  /// It never came to the head.
  notFed,

  /// It came, and the head did not take it.
  notTaken,

  /// It does not come back out of the head.
  notOut,

  /// Something else, that the printer tells.
  fault,
  silent;

  bool get passed => this == good || this == secondTry;
  bool get failed => !passed && !const {waiting, loading, empty}.contains(this);
}

/// The trial of a filament changer: each place that holds something is taken to the nozzle, one after the other.
class ChangerTrial {
  const ChangerTrial({required this.trays, required this.running});

  final Map<int, TrayTrial> trays;
  final bool running;

  bool get passed => !running && trays.values.any((t) => t.passed) && !trays.values.any((t) => t.failed);
}

/// Tries the filament changer by itself, whatever becomes of the phone. [Changer.trial] tells how it goes.
abstract interface class TrialControl {
  Future<void> tryChanger();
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
  const PrinterFile({required this.name, this.time, this.grams, this.layers, this.bytes, this.filaments = const [], this.weights = const [], this.picture});

  final String name;

  /// As the slicer told; null when not known.
  final Duration? time;
  final double? grams;
  final int? layers, bytes;

  /// The filaments of its G-code: number, type and colour such as "#2850DF". Empty when not known.
  final List<({int slot, String type, String color})> filaments;

  /// The grams of each of its [filaments]; empty when not known.
  final List<double> weights;

  /// Where its picture is, when it is not asked by name.
  final String? picture;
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
    this.uses = const [],
    this.picture,
  });

  final String id, file;
  final PrintOutcome outcome;

  /// The clocks of printers are wrong, but not their durations.
  final Duration? spent;
  final FilmState film;

  /// Where the pictures or the video are on the printer, and how big the video is; 0 when not known.
  final String filmPath;
  final int filmBytes;

  /// The grams it took, by place of the changer (null when not known), with the colour such as "#2850DF". Empty when not known.
  final List<({int? place, double grams, String color})> uses;

  /// Where its picture is, as for a [PrinterFile].
  final String? picture;
}

abstract interface class HistoryControl {
  /// The newest first.
  Future<List<PastPrint>> history();

  /// Whether it can [forget].
  bool get forgets;
  Future<void> forget(PastPrint print);

  /// Makes a video of the pictures. It takes a moment: see [PrinterStatus.activity], then [history].
  Future<void> makeFilm(PastPrint print);

  /// Copies the video to this phone.
  Future<void> fetchFilm(PastPrint print, File to, void Function(double? part) progress);
}
