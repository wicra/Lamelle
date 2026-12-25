import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'link.dart';
import 'mjpeg.dart';
import 'mqtt.dart';

typedef _Json = Map<String, dynamic>;

/// Elegoo Centauri 2 and Centauri Carbon 2 in "LAN only" mode.
///
/// The printer runs the MQTT broker (1883), takes files on HTTP PUT /upload (80) and answers a
/// UDP search (52700). It accepts about four clients, the desktop slicer included: the
/// connection is opened for the first request and given back by [close].
class Centauri2 implements PrinterLink {
  Centauri2({
    required this.host,
    required this.accessCode,
    this.serial,
    this.mqttPort = 1883,
    this.httpPort = 80,
    this.searchPort = 52700,
    this.cameraPort = 8080,
    this.timeout = const Duration(seconds: 8),
  });

  final String host, accessCode;
  String? serial;
  final int mqttPort, httpPort, searchPort, cameraPort;
  final Duration timeout;

  static const _status = 1002, _start = 1020, _pause = 1021, _stop = 1022, _resume = 1023, _canvas = 2005;
  static const _light = 1029, _speed = 1031, _video = 1042;
  static const _busy = 1009;
  static const _pausedStates = {2501, 2502, 2505};

  // ---- Search

  static Future<List<({String host, String serial, String name})>> search({
    String to = '255.255.255.255',
    int port = 52700,
    Duration wait = const Duration(seconds: 2),
  }) async {
    final found = <String, ({String host, String serial, String name})>{};
    final RawDatagramSocket socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    } on SocketException {
      return const [];
    }
    socket.broadcastEnabled = true;
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final packet = socket.receive();
      if (packet == null) return;
      try {
        final result = (jsonDecode(utf8.decode(packet.data)) as _Json)['result'] as _Json;
        final serial = result['sn'] as String;
        final name = result['host_name'] ?? result['machine_name'] ?? result['machine_model'] ?? result['model'];
        found[serial] = (host: packet.address.address, serial: serial, name: name is String && name.isNotEmpty ? name : 'Centauri 2');
      } catch (_) {
        // Something else answered.
      }
    }, onError: (_) {});
    final question = utf8.encode(jsonEncode({'id': 0, 'method': 7000}));
    try {
      for (var i = 0; i < 3; i++) {
        socket.send(question, InternetAddress(to), port);
        await Future<void>.delayed(wait ~/ 3);
        if (found.isNotEmpty && to != '255.255.255.255') break;
      }
    } on SocketException {
      // No network: nothing found.
    }
    socket.close();
    return found.values.toList();
  }

  // ---- Requests

  MqttConnection? _mqtt;
  String _client = '';
  int _id = 0;
  Future<void>? _opening;

  Future<MqttConnection> _connection() async {
    if (_mqtt?.isOpen ?? false) return _mqtt!;
    await (_opening ??= _open().whenComplete(() => _opening = null));
    return _mqtt!;
  }

  Future<void> _open() async {
    serial ??= (await search(to: host, port: searchPort)).firstOrNull?.serial;
    if (serial == null) {
      throw PrinterException('Aucune réponse de l’imprimante à l’adresse $host. Vérifiez qu’elle est allumée, sur le même Wi-Fi, en mode « LAN uniquement ».');
    }
    _client = '1_PC_${1000 + Random().nextInt(9000)}';
    final MqttConnection mqtt;
    try {
      mqtt = await MqttConnection.open(host, port: mqttPort, clientId: _client, user: 'elegoo', password: accessCode, timeout: timeout);
    } on MqttRefused catch (e) {
      throw PrinterException(e.code == 4 || e.code == 5 ? 'Code d’accès refusé par l’imprimante.' : 'L’imprimante refuse la connexion (${e.code}).');
    } catch (_) {
      throw PrinterException('Impossible de joindre l’imprimante à l’adresse $host.');
    }
    try {
      final request = '${_client}_req';
      final registered = 'elegoo/$serial/$request/register_response';
      await mqtt.subscribe([registered, 'elegoo/$serial/$_client/api_response'], timeout);
      final reply = await _ask(mqtt, 'elegoo/$serial/api_register', {'client_id': _client, 'request_id': request}, registered, (_) => true);
      if (reply['error'] != 'ok') {
        throw const PrinterException('L’imprimante n’accepte plus de connexion. Fermez une autre application reliée à elle, puis réessayez.');
      }
      _mqtt = mqtt;
    } catch (_) {
      await mqtt.close();
      rethrow;
    }
  }

  Future<_Json> _ask(MqttConnection mqtt, String topic, _Json question, String replyTopic, bool Function(_Json) match) async {
    final reply = Completer<_Json>();
    final listening = mqtt.messages.listen(
      (message) {
        if (message.topic != replyTopic || reply.isCompleted) return;
        try {
          final json = jsonDecode(message.payload) as _Json;
          if (match(json)) reply.complete(json);
        } on FormatException {
          // Not for us.
        }
      },
      onDone: () {
        if (!reply.isCompleted) reply.completeError(const PrinterException('L’imprimante a coupé la connexion.'));
      },
    );
    mqtt.publish(topic, jsonEncode(question));
    try {
      return await reply.future.timeout(
        timeout,
        onTimeout: () => throw const PrinterException('L’imprimante n’a pas répondu à temps. Vérifiez sur son écran où elle en est.'),
      );
    } finally {
      await listening.cancel();
    }
  }

  Future<_Json> _request(int method, [_Json params = const {}]) async {
    final mqtt = await _connection();
    final id = ++_id;
    final reply = await _ask(
      mqtt,
      'elegoo/$serial/$_client/api_request',
      {'id': id, 'method': method, 'params': params},
      'elegoo/$serial/$_client/api_response',
      (m) => m['id'] == id,
    );
    final result = reply['result'] as _Json? ?? const {};
    final code = result['error_code'];
    if (code == _busy) throw const PrinterException('L’imprimante est occupée.');
    // A command answered without a code was not acknowledged.
    if (code != 0 && !(method == _status && code == null)) throw PrinterException('L’imprimante a refusé la demande (code $code).');
    return result;
  }

  static PrinterStatus read(Map<String, dynamic> json) {
    _Json part(String key) => json[key] is Map ? (json[key] as Map).cast() : const {};
    double? number(dynamic v) => v is num && v.isFinite ? v.toDouble() : null;
    final machine = part('machine_status'), print = part('print_status');
    final code = number(machine['status'])?.toInt() ?? -1;
    final detail = number(machine['sub_status'])?.toInt() ?? 0;
    final remaining = number(print['remaining_time_sec']);
    final light = number(part('led')['status']), speed = number(part('gcode_move_inf')['speed_mode'])?.toInt();
    final file = print['filename'];
    return PrinterStatus(
      state: switch (code) {
        1 => PrinterState.idle,
        2 => _pausedStates.contains(detail) ? PrinterState.paused : PrinterState.printing,
        14 => PrinterState.error,
        _ => PrinterState.busy,
      },
      progress: number(machine['progress']),
      file: file is String && file.isNotEmpty ? file : null,
      layer: number(print['current_layer'])?.toInt(),
      totalLayers: number(print['total_layer'])?.toInt(),
      remaining: remaining == null ? null : Duration(seconds: remaining.round()),
      nozzle: number(part('extruder')['temperature']),
      nozzleTarget: number(part('extruder')['target']),
      bed: number(part('heater_bed')['temperature']),
      bedTarget: number(part('heater_bed')['target']),
      light: light == null ? null : light > 0,
      speed: speed == null || speed < 0 ? null : PrintSpeed.values.elementAtOrNull(speed),
      camera: true,
    );
  }

  @override
  Future<PrinterStatus> status() async {
    final result = await _request(_status);
    if (result['machine_status'] is! Map) throw const PrinterException('État de l’imprimante illisible.');
    return read(result);
  }

  /// The Canvas, Elegoo's filament changer.
  static List<Tray> readTrays(Map<String, dynamic> json) {
    final info = json['canvas_info'];
    final units = info is Map ? info['canvas_list'] : null;
    // The printer puts a dash or a question mark where it knows nothing.
    String text(dynamic v) => v is String && !v.startsWith('—') && v != '?' ? v : '';
    return [
      for (final unit in units is List ? units.whereType<Map>().where((u) => u['connected'] == 1 || u['connected'] == true).take(1) : const <Map>[])
        for (final tray in (unit['tray_list'] as List? ?? const []).whereType<Map>())
          Tray(name: text(tray['filament_name']), type: text(tray['filament_type']), color: text(tray['filament_color'])),
    ];
  }

  @override
  Future<List<Tray>> trays() async => readTrays(await _request(_canvas));

  @override
  Future<void> start(String name, {required bool levelBed, Map<int, int> trays = const {}}) => _request(_start, {
    'storage_media': 'local',
    'filename': name,
    // Bed levelling is always stated: the printer otherwise reuses the previous choice.
    'config': {
      'slot_map': [
        for (final MapEntry(:key, :value) in trays.entries) {'t': key, 'canvas_id': 0, 'tray_id': value},
      ],
      'printer_check': levelBed,
    },
  });

  @override
  Future<void> pause() => _request(_pause);
  @override
  Future<void> resume() => _request(_resume);
  @override
  Future<void> stop() => _request(_stop);

  @override
  Future<void> setLight(bool on) => _request(_light, {'brightness': on ? 255 : 0, 'power': on ? 1 : 0});
  @override
  Future<void> setSpeed(PrintSpeed speed) => _request(_speed, {'mode': speed.index});

  /// Left on afterwards: the screen of the printer or Home Assistant may be watching too.
  @override
  Stream<Uint8List> camera() async* {
    await _request(_video, {'enable': 1});
    final http = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await http.getUrl(Uri(scheme: 'http', host: host, port: cameraPort, path: '/', query: 'action=stream')).timeout(timeout);
      final response = await request.close().timeout(timeout);
      yield* jpegsOf(response.timeout(timeout * 2));
    } on IOException {
      throw const PrinterException('La caméra ne répond pas. Une autre application la regarde peut-être déjà.');
    } on TimeoutException {
      throw const PrinterException('La caméra ne répond pas. Une autre application la regarde peut-être déjà.');
    } on FormatException {
      throw const PrinterException('L’image de la caméra est illisible.');
    } finally {
      http.close(force: true);
    }
  }

  // ---- Files

  static const _chunk = 1024 * 1024;

  /// Pieces of 1 MB on one connection, never sent twice: the printer refuses a new connection per
  /// piece, and a repeated piece damages the file.
  @override
  Future<void> upload(File file, String name, void Function(double? part) progress) async {
    final size = await file.length();
    if (size == 0) throw const PrinterException('Le fichier est vide.');
    final digest = (await md5.bind(file.openRead()).first).toString();
    final Socket socket;
    try {
      socket = await Socket.connect(host, httpPort, timeout: timeout);
    } on SocketException {
      throw PrinterException('Impossible d’envoyer le fichier à l’adresse $host.');
    }
    final replies = _HttpReplies(socket);
    final source = await file.open();
    try {
      for (var at = 0; at < size; at += _chunk) {
        final piece = await source.read(min(_chunk, size - at));
        socket.add(
          ascii.encode(
            'PUT /upload HTTP/1.1\r\n'
            'Host: $host\r\n'
            'Connection: keep-alive\r\n'
            'Accept: application/json\r\n'
            'Content-Type: application/octet-stream\r\n'
            'Content-Length: ${piece.length}\r\n'
            'Content-Range: bytes $at-${at + piece.length - 1}/$size\r\n'
            'X-File-Name: $name\r\n'
            'X-File-MD5: $digest\r\n'
            'X-Token: $accessCode\r\n\r\n',
          ),
        );
        socket.add(piece);
        final (int code, String body) = await replies.next.timeout(
          timeout * 4,
          onTimeout: () => throw const PrinterException('L’imprimante ne répond plus pendant l’envoi.'),
        );
        if (code == 429) throw const PrinterException('L’imprimante est occupée. Réessayez dans un moment.');
        dynamic error;
        try {
          error = (jsonDecode(body) as _Json)['error_code'];
        } catch (_) {}
        if (code != 200 || error != 0) throw PrinterException('L’imprimante a refusé le fichier (${code != 200 ? 'HTTP $code' : 'code $error'}).');
        progress((at + piece.length) / size);
      }
    } on SocketException {
      throw const PrinterException('L’envoi a été interrompu.');
    } finally {
      await source.close();
      socket.destroy();
    }
  }

  @override
  Future<void> close() async {
    final mqtt = _mqtt;
    _mqtt = null;
    await mqtt?.close();
  }
}

/// Answers read one after the other on a kept connection.
class _HttpReplies {
  _HttpReplies(Socket socket) {
    socket.listen(
      (data) {
        _buffer.add(data);
        _parse();
      },
      onError: (Object _) => _fail(),
      onDone: () {
        _closed = true;
        _parse();
        _fail();
      },
      cancelOnError: true,
    );
    // Errors while writing are also reported by the reading side.
    socket.done.catchError((_) {});
  }

  final _buffer = BytesBuilder();
  Completer<(int, String)>? _waiting;
  bool _closed = false;

  Future<(int, String)> get next {
    final waiting = _waiting = Completer();
    _parse();
    if (_closed) _fail();
    return waiting.future;
  }

  void _fail() {
    _closed = true;
    final waiting = _waiting;
    _waiting = null;
    waiting?.completeError(const PrinterException('L’envoi a été interrompu.'));
  }

  void _parse() {
    final waiting = _waiting;
    if (waiting == null) return;
    final text = latin1.decode(_buffer.toBytes());
    final end = text.indexOf('\r\n\r\n');
    if (end < 0) return;
    final head = text.substring(0, end);
    final code = int.tryParse(head.split(' ').elementAtOrNull(1) ?? '') ?? 0;
    final length = RegExp(r'content-length:\s*(\d+)', caseSensitive: false).firstMatch(head);
    final String body;
    final int used;
    if (length != null) {
      used = end + 4 + int.parse(length[1]!);
      if (text.length < used) return;
      body = text.substring(end + 4, used);
    } else if (RegExp(r'transfer-encoding:\s*chunked', caseSensitive: false).hasMatch(head)) {
      final out = StringBuffer();
      var at = end + 4;
      while (true) {
        final line = text.indexOf('\r\n', at);
        if (line < 0) return;
        final size = int.tryParse(text.substring(at, line).split(';').first.trim(), radix: 16) ?? 0;
        if (text.length < line + 2 + size + 2) return;
        out.write(text.substring(line + 2, line + 2 + size));
        at = line + 2 + size + 2;
        if (size == 0) break;
      }
      body = out.toString();
      used = at;
    } else if (_closed) {
      body = text.substring(end + 4);
      used = text.length;
    } else {
      return;
    }
    final rest = _buffer.toBytes().sublist(used);
    _buffer
      ..clear()
      ..add(rest);
    _waiting = null;
    waiting.complete((code, body));
  }
}
