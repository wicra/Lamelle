import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'control.dart';
import 'link.dart';

typedef _Json = Map<String, dynamic>;

/// Printers that run Klipper with Moonraker, such as the Neptune 4 family.
class Moonraker implements PrinterLink, HeatControl, FanControl, MotionControl, PartControl, EmergencyControl, FileControl {
  Moonraker({required this.host, this.port = 7125, this.timeout = const Duration(seconds: 8)});

  final String host;
  final int port;
  @override
  final Duration timeout;

  /// Closed when the app is left; opened again when it is back.
  HttpClient? _open;
  HttpClient get _http => _open ??= HttpClient()..connectionTimeout = timeout;

  Uri _uri(String path, [Map<String, String>? query]) => Uri(scheme: 'http', host: host, port: port, path: path, queryParameters: query);

  Future<_Json> _call(String method, String path, [Map<String, String>? query]) async {
    try {
      final request = await _http.openUrl(method, _uri(path, query)).timeout(timeout);
      return await _read(await request.close().timeout(timeout));
    } on IOException {
      throw NetworkCut('Impossible de joindre l’imprimante à l’adresse $host.');
    } on TimeoutException {
      throw const _Silence();
    }
  }

  Future<_Json> _read(HttpClientResponse response) async {
    // The network may fall silent in the middle of an answer too.
    final body = await const Utf8Decoder(allowMalformed: true).bind(response).join().timeout(timeout);
    _Json json;
    try {
      json = jsonDecode(body) as _Json;
    } catch (_) {
      json = const {};
    }
    if (response.statusCode >= 300) {
      final message = json['error'] is Map ? (json['error'] as Map)['message'] : null;
      throw PrinterException('L’imprimante a refusé la demande (${message ?? 'HTTP ${response.statusCode}'}).');
    }
    return json;
  }

  static PrinterStatus read(Map<String, dynamic> objects) {
    _Json part(String key) => objects[key] is Map ? (objects[key] as Map).cast() : const {};
    double? number(dynamic v) => v is num ? v.toDouble() : null;
    final stats = part('print_stats');
    final info = stats['info'] is Map ? stats['info'] as Map : const <dynamic, dynamic>{};
    final done = number(part('virtual_sdcard')['progress']);
    final spent = number(stats['print_duration']);
    final file = stats['filename'], message = stats['message'];
    final place = part('toolhead')['position'], homed = part('toolhead')['homed_axes'];
    final fan = number(part('fan')['speed']);
    return PrinterStatus(
      tellsWhy: false,
      state: switch (stats['state']) {
        'standby' || 'complete' || 'cancelled' => PrinterState.idle,
        'printing' => PrinterState.printing,
        'paused' => PrinterState.paused,
        'error' => PrinterState.error,
        _ => PrinterState.busy,
      },
      problems: [if (stats['state'] == 'error' && message is String && message.isNotEmpty) 'L’imprimante s’est arrêtée : $message'],
      progress: done == null ? null : done * 100,
      file: file is String && file.isNotEmpty ? file : null,
      layer: number(info['current_layer'])?.toInt(),
      totalLayers: number(info['total_layer'])?.toInt(),
      remaining: done != null && done > .02 && spent != null ? Duration(seconds: (spent / done - spent).round()) : null,
      nozzle: number(part('extruder')['temperature']),
      nozzleTarget: number(part('extruder')['target']),
      bed: number(part('heater_bed')['temperature']),
      bedTarget: number(part('heater_bed')['target']),
      fans: {if (fan != null) PrinterFan.part: (fan * 100).round()},
      position: {
        if (place is List)
          for (final axis in MotionAxis.values)
            if (number(place.elementAtOrNull(axis.index)) case final double at) axis: at,
      },
      homed: homed is String
          ? {
              for (final axis in MotionAxis.values)
                if (homed.contains(axis.name)) axis,
            }
          : null,
      parts: _parts(part('exclude_object')),
    );
  }

  /// What the file told of its objects: nothing when it was sliced without « exclude_object », or when Klipper is set without it.
  static List<PrintPart> _parts(_Json told) {
    final objects = told['objects'], out = told['excluded_objects'];
    return [
      if (objects is List)
        for (final object in objects.whereType<Map<dynamic, dynamic>>())
          if (object['name'] case final String name)
            PrintPart(
              id: name,
              cancelled: out is List && out.contains(name),
              current: told['current_object'] == name,
              outline: [
                if (object['polygon'] case final List<dynamic> points)
                  for (final point in points)
                    if (point case [final num x, final num y, ...]) (x.toDouble(), y.toDouble()),
              ],
            ),
    ];
  }

  @override
  Future<PrinterStatus> status() async {
    final reply = await _call('GET', '/printer/objects/query', {
      for (final o in const ['print_stats', 'virtual_sdcard', 'extruder', 'heater_bed', 'fan', 'toolhead', 'exclude_object']) o: '',
    });
    return read(((reply['result'] as _Json?)?['status'] as _Json?) ?? const {});
  }

  @override
  Future<Changer> changer() async => const Changer();
  @override
  Set<PrintOption> get options => const {};

  @override
  Future<void> upload(File file, String name, void Function(double? part) progress) async {
    if (await file.length() == 0) throw const PrinterException('Le fichier est vide.');
    await insist(() => _send(file, name, progress), timeout: timeout, progress: progress);
  }

  Future<void> _send(File file, String name, void Function(double? part) progress) async {
    final size = await file.length();
    const boundary = '----slicerupload7MA4YWxkTrZu0gW';
    final head = utf8.encode(
      '--$boundary\r\nContent-Disposition: form-data; name="root"\r\n\r\ngcodes\r\n'
      '--$boundary\r\nContent-Disposition: form-data; name="file"; filename="$name"\r\nContent-Type: application/octet-stream\r\n\r\n',
    );
    final tail = utf8.encode('\r\n--$boundary--\r\n');
    try {
      final request = await _http.postUrl(_uri('/server/files/upload')).timeout(timeout);
      request.headers.set(HttpHeaders.contentTypeHeader, 'multipart/form-data; boundary=$boundary');
      request.contentLength = head.length + size + tail.length;
      request.add(head);
      await pour(file, request, patience: timeout * 8, progress: progress);
      request.add(tail);
      await _read(await request.close().timeout(timeout * 8));
    } on IOException {
      throw NetworkCut('L’envoi vers $host a été interrompu.');
    } on TimeoutException {
      throw const NetworkCut('L’imprimante ne répond plus pendant l’envoi.');
    }
  }

  @override
  Future<void> start(String name, PrintOptions options) => _call('POST', '/printer/print/start', {'filename': name});
  @override
  Future<void> pause() => _call('POST', '/printer/print/pause');
  @override
  Future<void> resume() => _call('POST', '/printer/print/resume');
  @override
  Future<void> stop() => _call('POST', '/printer/print/cancel');
  @override
  Future<void> setLight(bool on) async {}
  @override
  Future<void> setSpeed(PrintSpeed speed) async {}
  @override
  Stream<Uint8List> camera() => const Stream.empty();

  // ---- By hand

  /// Klipper answers once it is done.
  Future<void> _run(String script) async {
    try {
      await _call('POST', '/printer/gcode/script', {'script': script});
    } on _Silence {
      // It is at work.
    }
  }

  @override
  Future<void> leaveOut(PrintPart part) => _run('EXCLUDE_OBJECT NAME=${part.id}');

  @override
  int get maxNozzle => 300;
  @override
  int get maxBed => 110;
  @override
  Future<void> heat({int? nozzle, int? bed}) =>
      _run([if (nozzle != null) 'M104 S${nozzle.clamp(0, maxNozzle)}', if (bed != null) 'M140 S${bed.clamp(0, maxBed)}'].join('\n'));

  @override
  Future<void> setFan(PrinterFan fan, int percent) => _run('M106 S${(percent.clamp(0, 100) * 2.55).round()}');

  @override
  bool get plateLifts => false;
  @override
  Future<void> home() => _run('G28');
  @override
  Future<void> move(MotionAxis axis, double distance) => _run(
    'SAVE_GCODE_STATE NAME=lamelle\nG91\nG1 ${axis.name.toUpperCase()}$distance F${axis == MotionAxis.z ? 600 : 6000}\nRESTORE_GCODE_STATE NAME=lamelle',
  );

  @override
  Future<void> stopAtOnce() => _call('POST', '/printer/emergency_stop');

  // ---- What it holds

  /// Where the picture of each file is.
  final _pictures = <String, String>{};

  @override
  Future<List<PrinterFile>> files() async {
    final list = ((await _call('GET', '/server/files/list', {'root': 'gcodes'}))['result'] as List? ?? const []).whereType<Map>().toList();
    num time(Map file) => file['modified'] is num ? file['modified'] as num : 0;
    list.sort((a, b) => time(b).compareTo(time(a)));
    return [
      // What a file is made of has to be asked for each: the last ones are enough.
      for (final (i, file) in list.indexed) i < 40 ? await _describe(file) : PrinterFile(name: '${file['path']}', bytes: (file['size'] as num?)?.toInt()),
    ];
  }

  Future<PrinterFile> _describe(Map file) async {
    final name = '${file['path']}', bytes = (file['size'] as num?)?.toInt();
    try {
      final facts = (await _call('GET', '/server/files/metadata', {'filename': name}))['result'] as Map? ?? const {};
      final pictures = (facts['thumbnails'] as List? ?? const []).whereType<Map>().toList()
        ..sort((a, b) => (b['width'] as num? ?? 0).compareTo(a['width'] as num? ?? 0));
      if (pictures.firstOrNull?['relative_path'] case final String path) {
        _pictures[name] = [...name.split('/')..removeLast(), path].join('/');
      }
      num? some(String key) => facts[key] is num && (facts[key] as num) > 0 ? facts[key] as num : null;
      final time = some('estimated_time');
      return PrinterFile(
        name: name,
        time: time == null ? null : Duration(seconds: time.round()),
        grams: some('filament_weight_total')?.toDouble(),
        layers: some('layer_count')?.toInt(),
        bytes: bytes,
      );
    } on PrinterException {
      return PrinterFile(name: name, bytes: bytes);
    }
  }

  Uri _file(String path) => Uri(scheme: 'http', host: host, port: port, pathSegments: ['server', 'files', 'gcodes', ...path.split('/')]);

  @override
  Future<Uint8List?> picture(PrinterFile file) async {
    final path = _pictures[file.name];
    if (path == null) return null;
    try {
      final response = await (await _http.getUrl(_file(path)).timeout(timeout)).close().timeout(timeout);
      final bytes = await response.fold(BytesBuilder(), (all, piece) => all..add(piece)).timeout(timeout);
      return response.statusCode == 200 ? bytes.takeBytes() : null;
    } on IOException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  @override
  Future<void> delete(PrinterFile file) => _call('DELETE', _file(file.name).path);

  @override
  Future<int?> freeSpace() async {
    final disk = ((await _call('GET', '/server/files/directory', {'path': 'gcodes'}))['result'] as Map?)?['disk_usage'];
    return disk is Map && disk['free'] is num ? (disk['free'] as num).toInt() : null;
  }

  @override
  Future<void> close() async {
    _open?.close();
    _open = null;
  }
}

/// No answer in time.
class _Silence extends NetworkCut {
  const _Silence() : super('L’imprimante n’a pas répondu à temps.');
}
