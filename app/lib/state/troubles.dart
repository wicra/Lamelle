import 'dart:io';

import 'package:flutter/foundation.dart';

import '../brand.dart';
import '../engine/engine.dart' show Json;
import 'studio.dart';

/// Why Android says that the app stopped.
enum StopKind {
  /// It did not answer the finger any more.
  frozen('L’app ne répondait plus'),
  crashed('Une erreur a arrêté l’app'),
  memory('Le téléphone manquait de mémoire'),
  other('Arrêt normal');

  const StopKind(this.text);
  final String text;

  /// The numbers of `ApplicationExitInfo`.
  static StopKind of(int reason, {required bool seen}) => switch (reason) {
    6 => frozen,
    4 || 5 || 7 => crashed,
    // Hidden, an app is stopped as soon as another one needs the room: there is nothing wrong.
    3 || 9 when seen => memory,
    _ => other,
  };
}

class Stop {
  Stop(Map<dynamic, dynamic> map)
    : at = DateTime.fromMillisecondsSinceEpoch(map['at'] as int),
      kind = StopKind.of(map['reason'] as int, seen: map['seen'] as bool),
      memory = map['memory'] as int,
      text = map['text'] as String? ?? '',
      trace = map['trace'] as String? ?? '';

  final DateTime at;
  final StopKind kind;

  /// Megabytes that the app had.
  final int memory;
  final String text, trace;
}

/// What to tell those who make the app, on a page of its repository that the user still has to send.
class Ticket {
  const Ticket({required this.title, required this.report});

  /// Empty when the app did not stop.
  final String title;
  final String report;

  /// GitHub refuses a long address, and writes it a second time in its own for who has to sign in first.
  static const _longest = 4000;

  /// The page with everything written in it. [words] is what the user was doing.
  Uri page(String words) {
    final told = words.trim(), first = told.split('\n').first;
    var lines = report.trimRight().split('\n');
    while (true) {
      final page = appHome.replace(
        path: '${appHome.path}/issues/new',
        queryParameters: {
          'template': 'probleme.yml',
          'title': title.isNotEmpty ? title : (first.length > 80 ? '${first.substring(0, 80)}…' : first),
          'fait': told,
          'rapport': lines.join('\n'),
        },
      );
      if (page.toString().length <= _longest || lines.length < 2) return page;
      lines = lines.sublist(0, lines.length - 1);
    }
  }
}

/// What went wrong with the app, told by the phone, to give to who can mend it. It only leaves the phone when the user sends it.
class Troubles {
  Troubles(this._studio);

  final Studio _studio;

  /// The last time the app stopped by itself, if the user does not know yet.
  Future<Stop?> look() async {
    try {
      final stops = _stops(await _studio.device.troubles());
      if (stops.isEmpty) return null;
      final known = _studio.prefs['stop'] as int? ?? 0, last = stops.first.at.millisecondsSinceEpoch;
      if (last <= known) return null;
      await _studio.setPref('stop', last);
      return stops.where((s) => s.kind != StopKind.other && s.at.millisecondsSinceEpoch > known).firstOrNull;
    } catch (e) {
      debugPrint('Troubles: $e');
      return null;
    }
  }

  static List<Stop> _stops(Map<String, dynamic> told) => [for (final stop in told['stops'] as List? ?? const []) Stop(stop as Map)];

  /// No name, no file, no address: what the phone is, how fast it draws, and where the app was when it stopped.
  Future<String> report() async => _report(await _studio.device.troubles());

  /// The same for a ticket, that anyone can read: of what the phone kept, only the names of functions.
  Future<Ticket> ticket() async {
    final told = await _studio.device.troubles(), stops = _stops(told).where((s) => s.kind != StopKind.other).toList();
    final at = stops.isEmpty ? const <String>[] : functions(stops.first.trace);
    final where = at.where((name) => name.contains('Slic3r') || name.startsWith('sc_') || name.contains('slicer_mobile')).firstOrNull ?? at.firstOrNull;
    return Ticket(title: stops.isEmpty ? '' : [stops.first.kind.text, ?where].join(' : '), report: await _report(told, open: true));
  }

  static final _function = RegExp(
    r'^\s*at ([\w.$]+)\(' // Java
    r'|#\d+ pc .*? \(([^()]+(?:\([^()]*\))?[^()]*?)\+\d+\)' // what was compiled, in the list of a thread
    r'|((?:[A-Za-z_]\w*::)+~?[A-Za-z_]\w*|\bsc_\w+|\bSIG[A-Z]{3,5}\b)', // the same, in what is left of a fall
  );

  /// Where the app was, from the last call to the first: the names of functions, and nothing else, for the rest could hold a word of the user's.
  @visibleForTesting
  static List<String> functions(String trace) {
    // Of an app that no longer answers, the thread that should have.
    final main = trace.indexOf('"main"'), end = main < 0 ? -1 : trace.indexOf('\n\n', main);
    final names = <String>[];
    for (final line in (main < 0 ? trace : trace.substring(main, end < 0 ? null : end)).split('\n')) {
      final found = _function.firstMatch(line);
      final name = found?.group(1) ?? found?.group(2)?.split('(').first ?? found?.group(3);
      if (name != null && name != names.lastOrNull) names.add(name);
      if (names.length == 30) break;
    }
    return names;
  }

  static final _private = RegExp(r"""«[^»]*»|"[^"]*"|\S*/\S*""");

  Future<String> _report(Map<String, dynamic> told, {bool open = false}) async {
    final memory = await _studio.engine.call('memory') as Json, speed = await _studio.engine.call('view.speed') as Json;
    String ms(String key) => '${(speed[key] as num).toStringAsFixed(1)} ms';
    final text = StringBuffer()
      ..writeln('Lamelle ${const String.fromEnvironment('APP_VERSION', defaultValue: 'de développement')}')
      ..writeln('Téléphone : ${told['phone']}, ${told['system']}, ${told['chip']}, ${told['memory']} Mo, ${Platform.numberOfProcessors} cœurs')
      ..writeln('Dessin : ${speed['gpu']}, ${speed['width']} × ${speed['height']}')
      ..writeln('  ${speed['pictures']} images, dont ${speed['light']} allégées à ${speed['segments']} segments au plus')
      ..writeln(
        '  dernière ${ms('last')}, la plus longue ${ms('longest')}, complète ${ms('wholeLast')} (${speed['whole']} finies, ${speed['stopped']} interrompues)',
      )
      ..writeln('Mémoire : ${memory['used']} Mo pris, ${memory['available']} Mo libres sur ${memory['total']}');
    for (final what in _studio.engine.surprises) {
      text.writeln('Imprévu : ${open ? what.replaceAll(_private, '…') : what}');
    }
    for (final stop in _stops(told).where((s) => !open || s.kind != StopKind.other)) {
      text
        ..writeln()
        ..writeln('Arrêt du ${stop.at.toIso8601String().substring(0, 19)} : ${stop.kind.text}, ${stop.memory} Mo');
      if (open) {
        functions(stop.trace).forEach(text.writeln);
      } else {
        text.writeln(stop.text);
        if (stop.kind != StopKind.other) text.writeln(stop.trace);
      }
    }
    return text.toString();
  }

  Future<void> share() => _studio.run(() async {
    final file = File('${_studio.folders.cache}/rapport.txt');
    await file.writeAsString(await report());
    await _studio.device.share(file.path, 'rapport-lamelle.txt');
  });
}
