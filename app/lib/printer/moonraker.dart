import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'link.dart';

typedef _Json = Map<String, dynamic>;

/// Printers that run Klipper with Moonraker, such as the Neptune 4 family.
class Moonraker implements PrinterLink {
  Moonraker({required this.host, this.port = 7125, this.timeout = const Duration(seconds: 8)});

  final String host;
  final int port;
  final Duration timeout;
  late final _http = HttpClient()..connectionTimeout = timeout;

  Uri _uri(String path, [Map<String, String>? query]) => Uri(scheme: 'http', host: host, port: port, path: path, queryParameters: query);

  Future<_Json> _call(String method, String path, [Map<String, String>? query]) async {
    try {
      final request = await _http.openUrl(method, _uri(path, query)).timeout(timeout);
      return await _read(await request.close().timeout(timeout));
    } on SocketException {
      throw PrinterException('Impossible de joindre l’imprimante à l’adresse $host.');
    } on TimeoutException {
      throw const PrinterException('L’imprimante n’a pas répondu à temps.');
    }
  }

  Future<_Json> _read(HttpClientResponse response) async {
    final body = await utf8.decodeStream(response);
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
    final file = stats['filename'];
    return PrinterStatus(
      state: switch (stats['state']) {
        'standby' || 'complete' || 'cancelled' => PrinterState.idle,
        'printing' => PrinterState.printing,
        'paused' => PrinterState.paused,
        'error' => PrinterState.error,
        _ => PrinterState.busy,
      },
      progress: done == null ? null : done * 100,
      file: file is String && file.isNotEmpty ? file : null,
      layer: number(info['current_layer'])?.toInt(),
      totalLayers: number(info['total_layer'])?.toInt(),
      remaining: done != null && done > .02 && spent != null ? Duration(seconds: (spent / done - spent).round()) : null,
      nozzle: number(part('extruder')['temperature']),
      nozzleTarget: number(part('extruder')['target']),
      bed: number(part('heater_bed')['temperature']),
      bedTarget: number(part('heater_bed')['target']),
    );
  }

  @override
  Future<PrinterStatus> status() async {
    final reply = await _call('GET', '/printer/objects/query', {
      for (final o in const ['print_stats', 'virtual_sdcard', 'extruder', 'heater_bed']) o: '',
    });
    return read(((reply['result'] as _Json?)?['status'] as _Json?) ?? const {});
  }

  @override
  Future<List<Tray>> trays() async => const [];

  @override
  Future<void> upload(File file, String name, void Function(double? part) progress) async {
    final size = await file.length();
    if (size == 0) throw const PrinterException('Le fichier est vide.');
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
      var sent = 0;
      await request.addStream(
        file.openRead().map((piece) {
          sent += piece.length;
          progress(sent / size);
          return piece;
        }),
      );
      request.add(tail);
      await _read(await request.close().timeout(timeout * 8));
    } on SocketException {
      throw PrinterException('L’envoi vers $host a été interrompu.');
    } on TimeoutException {
      throw const PrinterException('L’imprimante ne répond plus pendant l’envoi.');
    }
  }

  @override
  Future<void> start(String name, {required bool levelBed, Map<int, int> trays = const {}}) => _call('POST', '/printer/print/start', {'filename': name});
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
  @override
  Future<void> close() async => _http.close();
}
