import 'dart:io';

import 'package:flutter/foundation.dart';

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

/// What went wrong with the app, told by the phone, to give to who can mend it. It only leaves the phone when the user shares it.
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
  Future<String> report() async {
    final told = await _studio.device.troubles(), memory = await _studio.engine.call('memory') as Json, speed = await _studio.engine.call('view.speed') as Json;
    String ms(String key) => '${(speed[key] as num).toStringAsFixed(1)} ms';
    final text = StringBuffer()
      ..writeln('Lamelle ${const String.fromEnvironment('APP_VERSION', defaultValue: 'de développement')}')
      ..writeln('Téléphone : ${told['phone']}, Android ${told['android']}, ${told['chip']}, ${told['memory']} Mo, ${Platform.numberOfProcessors} cœurs')
      ..writeln('Dessin : ${speed['gpu']}, ${speed['width']} × ${speed['height']}')
      ..writeln('  ${speed['pictures']} images, dont ${speed['light']} allégées à ${speed['segments']} segments au plus')
      ..writeln(
        '  dernière ${ms('last')}, la plus longue ${ms('longest')}, complète ${ms('wholeLast')} (${speed['whole']} finies, ${speed['stopped']} interrompues)',
      )
      ..writeln('Mémoire : ${memory['used']} Mo pris, ${memory['available']} Mo libres sur ${memory['total']}');
    for (final stop in _stops(told)) {
      text
        ..writeln()
        ..writeln('Arrêt du ${stop.at.toIso8601String().substring(0, 19)} : ${stop.kind.text}, ${stop.memory} Mo')
        ..writeln(stop.text);
      if (stop.kind != StopKind.other) text.writeln(stop.trace);
    }
    return text.toString();
  }

  Future<void> share() => _studio.run(() async {
    final file = File('${_studio.folders.cache}/rapport.txt');
    await file.writeAsString(await report());
    await _studio.device.share(file.path, 'rapport-lamelle.txt');
  });
}
