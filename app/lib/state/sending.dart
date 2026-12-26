import 'dart:async';
import 'dart:io';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../printer/link.dart';
import 'printers.dart';
import 'studio.dart';

/// G-code on its way to a printer. The phone shows how far it is, and so lets it go on while the user looks elsewhere.
extension Sending on Studio {
  /// [start] prints the last one. With [alert], the phone then follows this print: see `PrintFollow`.
  Future<void> send(
    SavedPrinter printer,
    PrinterLink link,
    List<(File file, String name)> files, {
    PrintOptions? start,
    bool alert = false,
    required void Function(int at, double? part) progress,
  }) async {
    sending = true;
    final free = follow.printer == null || follow.follows(printer);
    final followed = start != null && alert && free && await follow.prepare(printer);
    var told = -1;
    void tell(int at, double? part) {
      progress(at, part);
      final percent = ((at + (part ?? 1)) / files.length * 100).floor();
      if (percent == told) return;
      told = percent;
      unawaited(followed ? follow.sending(percent) : device.working('Envoi à l’imprimante', percent));
    }

    // Shown when the user is elsewhere.
    var end = 'L’envoi à l’imprimante a échoué';
    try {
      for (final (i, (file, name)) in files.indexed) {
        tell(i, 0);
        await sendToPrinter(link, file, name, start: i == files.length - 1 ? start : null, progress: (part) => tell(i, part));
      }
      end = start != null
          ? 'Impression lancée'
          : files.length > 1
          ? '${files.length} fichiers envoyés à l’imprimante'
          : 'Fichier envoyé à l’imprimante';
    } catch (_) {
      if (followed) unawaited(follow.end());
      rethrow;
    } finally {
      sending = false;
      unawaited(device.working(end, null));
    }
  }

  /// The G-code of every plate, or null when one of them is no longer sliced.
  Future<List<(File file, String name)>?> everyPlate() async {
    final files = <(File, String)>[], names = <String>{};
    for (final (i, plate) in plates.all.indexed) {
      if (plate.isEmpty) continue;
      final made = await engine.call('result', {'plate': i}) as Json?;
      if (made == null || plate.sliced?.fresh != true) return null;
      final result = SliceResult(made);
      var name = printerFileName(result.name);
      if (!names.add(name)) names.add(name = printerFileName('${i + 1}_${result.name}'));
      files.add((File(result.path), name));
    }
    return files;
  }
}
