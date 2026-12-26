import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'centauri2_words.dart';
import 'control.dart';
import 'http_replies.dart';
import 'link.dart';
import 'mjpeg.dart';
import 'mqtt.dart';

typedef _Json = Map<String, dynamic>;

/// Elegoo Centauri 2 and Centauri Carbon 2 in "LAN only" mode.
///
/// The printer runs the MQTT broker (1883), takes files on HTTP PUT /upload (80) and answers a
/// UDP search (52700). It accepts about four clients, the desktop slicer included: the
/// connection is opened for the first request and given back by [close].
///
/// What it is asked comes from the page that ElegooSlicer shows for it (`resources/web/elegoolink`), and from what
/// others measured: https://github.com/danielcherubini/elegoo-homeassistant/blob/main/docs/CC2_PROTOCOL.md
class Centauri2 implements PrinterLink, HeatControl, FanControl, MotionControl, SpoolControl, CheckControl, EmergencyControl, FileControl, HistoryControl {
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
  @override
  final Duration timeout;

  static const _status = 1002, _start = 1020, _pause = 1021, _stop = 1022, _resume = 1023, _emergency = 1007;
  static const _home = 1026, _move = 1027, _heat = 1028, _light = 1029, _fan = 1030, _speed = 1031, _video = 1042;
  static const _checks = {PrinterCheck.plate: 1032, PrinterCheck.vibration: 1033, PrinterCheck.heating: 1034, PrinterCheck.all: 1035};
  static const _history = 1036, _forget = 1038, _files = 1044, _picture = 1045, _delete = 1047, _space = 1048, _film = 1051;
  static const _load = 2001, _unload = 2002, _describe = 2003, _refill = 2004, _canvas = 2005;
  static const _noPicture = {1015, 1016}, _notMeasured = 1026;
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
      throw NetworkCut('Impossible de joindre l’imprimante à l’adresse $host.');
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
    } on PrinterException {
      await mqtt.close();
      rethrow;
    } catch (_) {
      await mqtt.close();
      throw const _Silence();
    }
  }

  Future<_Json> _ask(MqttConnection mqtt, String topic, _Json question, String replyTopic, bool Function(_Json) match, {Duration? wait}) async {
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
        if (!reply.isCompleted) reply.completeError(const NetworkCut('L’imprimante a coupé la connexion.'));
      },
    );
    mqtt.publish(topic, jsonEncode(question));
    try {
      return await reply.future.timeout(wait ?? timeout, onTimeout: () => throw const _Silence());
    } finally {
      await listening.cancel();
    }
  }

  Future<_Json> _request(int method, [_Json params = const {}, Duration? wait]) async {
    final mqtt = await _connection();
    final id = ++_id;
    final reply = await _ask(
      mqtt,
      'elegoo/$serial/$_client/api_request',
      {'id': id, 'method': method, 'params': params},
      'elegoo/$serial/$_client/api_response',
      (m) => m['id'] == id,
      wait: wait,
    );
    final result = reply['result'] as _Json? ?? const {};
    final code = result['error_code'];
    // A command answered without a code was not acknowledged.
    if (code != 0 && !(method == _status && code == null)) throw _Refusal(code);
    return result;
  }

  /// For what takes time: a refusal comes at once, but the answer only when all is done, up to minutes later. Meanwhile
  /// the status tells what the printer does.
  Future<void> _order(int method, [_Json params = const {}]) async {
    try {
      await _request(method, params, timeout ~/ 2);
    } on _Silence {
      // It is at work.
    }
  }

  static const _fanKeys = {PrinterFan.part: 'fan', PrinterFan.side: 'aux_fan', PrinterFan.chamber: 'box_fan'};

  static PrinterStatus read(Map<String, dynamic> json) {
    _Json part(String key) => json[key] is Map ? (json[key] as Map).cast() : const {};
    double? number(dynamic v) => v is num && v.isFinite ? v.toDouble() : null;
    final machine = part('machine_status'), print = part('print_status');
    final code = number(machine['status'])?.toInt() ?? -1;
    final detail = number(machine['sub_status'])?.toInt() ?? 0;
    final remaining = number(print['remaining_time_sec']);
    final motion = json['gcode_move_inf'] is Map ? part('gcode_move_inf') : part('gcode_move');
    final homed = (json['toolhead'] is Map ? part('toolhead') : part('tool_head'))['homed_axes'];
    final chamber = json['ztemperature_sensor'] is Map ? part('ztemperature_sensor') : part('chamber');
    final light = number(part('led')['status']), speed = number(motion['speed_mode'])?.toInt();
    final file = print['filename'], wrong = machine['exception_status'];
    return PrinterStatus(
      state: switch (code) {
        1 => PrinterState.idle,
        2 => _pausedStates.contains(detail) ? PrinterState.paused : PrinterState.printing,
        14 => PrinterState.error,
        _ => PrinterState.busy,
      },
      activity: code == 1 ? null : activityOf(code, detail),
      problems: problemsOf(wrong is List ? wrong.whereType<int>() : const []),
      progress: number(machine['progress']),
      file: file is String && file.isNotEmpty ? file : null,
      layer: number(print['current_layer'])?.toInt(),
      totalLayers: number(print['total_layer'])?.toInt(),
      remaining: remaining == null ? null : Duration(seconds: remaining.round()),
      nozzle: number(part('extruder')['temperature']),
      nozzleTarget: number(part('extruder')['target']),
      bed: number(part('heater_bed')['temperature']),
      bedTarget: number(part('heater_bed')['target']),
      chamber: number(chamber['temperature']),
      fans: {
        for (final MapEntry(:key, :value) in _fanKeys.entries)
          if (number((part('fans')[value] as Map?)?['speed']) case final double power) key: (power / 2.55).round(),
      },
      position: {
        for (final axis in MotionAxis.values)
          if (number(motion[axis.name]) case final double at) axis: at,
      },
      homed: homed is String
          ? {
              for (final axis in MotionAxis.values)
                if (homed.contains(axis.name)) axis,
            }
          : null,
      light: light == null ? null : light > 0,
      speed: speed == null || speed < 0 ? null : PrintSpeed.values.elementAtOrNull(speed),
      camera: true,
    );
  }

  @override
  Future<PrinterStatus> status() async {
    final _Json result;
    try {
      result = await _request(_status);
    } on _Silence {
      // It answers this one at once: the phone changed networks, and nobody is left at the other end.
      final gone = _mqtt;
      _mqtt = null;
      unawaited(gone?.close());
      rethrow;
    }
    if (result['machine_status'] is! Map) throw const PrinterException('État de l’imprimante illisible.');
    return read(result);
  }

  /// The Canvas, Elegoo's filament changer.
  static Changer readChanger(Map<String, dynamic> json) {
    final info = json['canvas_info'];
    if (info is! Map) return const Changer();
    // The printer puts a dash or a question mark where it knows nothing.
    String text(dynamic v) => v is String && !v.startsWith('—') && v != '?' ? v : '';
    final units = info['canvas_list'];
    final unit = (units is List ? units.whereType<Map>() : const <Map>[]).where((u) => u['connected'] == 1 || u['connected'] == true).firstOrNull;
    final trays = (unit?['tray_list'] as List? ?? const []).whereType<Map>().toList();
    final loaded = trays.indexWhere((t) => t['status'] == 2);
    return Changer(
      // It remembers the spool that was in a place now empty.
      trays: [
        for (final t in trays)
          t['status'] == 0 ? const Tray() : Tray(name: text(t['filament_name']), type: text(t['filament_type']), color: text(t['filament_color'])),
      ],
      loaded: loaded < 0 ? null : loaded,
      refill: trays.isEmpty || info['auto_refill'] is! bool ? null : info['auto_refill'] as bool,
    );
  }

  @override
  Future<Changer> changer() async => readChanger(await _request(_canvas));

  @override
  Set<PrintOption> get options => PrintOption.values.toSet();

  @override
  Future<void> start(String name, PrintOptions options) async {
    Future<void> ask({bool again = false}) => _request(_start, {
      'storage_media': 'local',
      'filename': name,
      // All is stated: the printer otherwise reuses the previous choices.
      'config': {
        'delay_video': options.film,
        'printer_check': options.levelBed,
        'print_layout': options.smoothPlate ? 'B' : 'A',
        'bedlevel_force': again,
        'slot_map': [
          for (final MapEntry(:key, :value) in (options.tray == null ? options.trays : {0: options.tray!}).entries)
            {'t': key, 'canvas_id': 0, 'tray_id': value},
        ],
      },
    });
    try {
      await ask();
    } on _Refusal catch (e) {
      // The plate was never measured: the desktop then asks again, and so that it is.
      if (e.code != _notMeasured || !options.levelBed) rethrow;
      await ask(again: true);
    }
  }

  @override
  Future<void> pause() => _order(_pause);
  @override
  Future<void> resume() => _order(_resume);
  @override
  Future<void> stop() => _order(_stop);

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

  // ---- By hand

  @override
  int get maxNozzle => 350;
  @override
  int get maxBed => 110;

  @override
  Future<void> heat({int? nozzle, int? bed}) async {
    if (nozzle != null) await _request(_heat, {'extruder': nozzle.clamp(0, maxNozzle)});
    if (bed != null) await _request(_heat, {'heater_bed': bed.clamp(0, maxBed)});
  }

  @override
  Future<void> setFan(PrinterFan fan, int percent) => _request(_fan, {_fanKeys[fan]!: (percent.clamp(0, 100) * 2.55).round()});

  @override
  bool get plateLifts => true;
  @override
  Future<void> home() => _order(_home, {'homed_axes': 'xyz'});
  @override
  Future<void> move(MotionAxis axis, double distance) => _order(_move, {'axes': axis.name, 'distance': distance});

  @override
  Future<void> load(int tray) => _order(_load, {'canvas_id': 0, 'tray_id': tray});
  @override
  Future<void> unload(int tray) => _order(_unload, {'canvas_id': 0, 'tray_id': tray});
  @override
  Future<void> setRefill(bool on) => _request(_refill, {'auto_refill': on});

  @override
  Map<String, List<String>> get filaments {
    final names = <String, List<String>>{};
    for (final MapEntry(key: name, value: (type, _, _, _)) in spoolKinds.entries) {
      (names[type] ??= []).add(name);
    }
    return names;
  }

  @override
  List<String> get colors => spoolColors;

  @override
  Future<void> describe(int tray, String filament, String color) {
    final (type, code, coolest, hottest) = spoolKinds[filament]!;
    return _request(_describe, {
      'canvas_id': 0,
      'tray_id': tray,
      'brand': 'Generic',
      'filament_type': type,
      'filament_name': filament,
      'filament_code': code,
      'filament_color': color.toUpperCase(),
      'filament_min_temp': coolest,
      'filament_max_temp': hottest,
    });
  }

  @override
  Future<void> check(PrinterCheck what) =>
      _order(_checks[what]!, what == PrinterCheck.all ? {'ringing_optimize': true, 'pid_check': true, 'auto_bed_leveling': true} : const {});

  @override
  Future<void> stopAtOnce() => _order(_emergency);

  // ---- What it holds

  static const _page = 20;

  @override
  Future<List<PrinterFile>> files() async {
    final found = <String, _Json>{};
    var seen = 0;
    while (true) {
      final reply = await _request(_files, {'storage_media': 'local', 'offset': seen, 'limit': _page});
      final page = (reply['file_list'] as List? ?? const []).whereType<Map>().toList(), known = found.length, total = reply['total'];
      seen += page.length;
      for (final file in page) {
        final name = file['filename'];
        if (name is String && (file['type'] ?? 'file') == 'file') found[name] = file.cast();
      }
      final more = total is int ? seen < total : page.length >= _page;
      if (!more || found.length == known) break;
    }
    int made(_Json file) => file['create_time'] is num ? (file['create_time'] as num).toInt() : 0;
    return [for (final file in found.values.toList()..sort((a, b) => made(b).compareTo(made(a)))) _readFile(file)];
  }

  static PrinterFile _readFile(_Json file) {
    num? some(dynamic v) => v is num && v > 0 ? v : null;
    final time = some(file['print_time'])?.round();
    return PrinterFile(
      name: file['filename'] as String,
      time: time == null ? null : Duration(seconds: time),
      grams: some(file['total_filament_used'])?.toDouble(),
      layers: some(file['layer'])?.toInt(),
      bytes: some(file['size'])?.toInt(),
      filaments: [
        for (final tool in (file['color_map'] as List? ?? const []).whereType<Map>())
          if (tool['t'] case final int slot) (slot: slot, type: '${tool['name'] ?? ''}', color: '${tool['color'] ?? ''}'),
      ],
    );
  }

  @override
  Future<Uint8List?> picture(PrinterFile file) async {
    final _Json reply;
    try {
      reply = await _request(_picture, {'storage_media': 'local', 'file_name': file.name});
    } on _Refusal catch (e) {
      if (_noPicture.contains(e.code)) return null;
      rethrow;
    }
    final text = reply['thumbnail'];
    if (text is! String || text.isEmpty) return null;
    try {
      return base64Decode(text.split(',').last.replaceAll(RegExp(r'\s'), ''));
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> delete(PrinterFile file) => _request(_delete, {
    'storage_media': 'local',
    'file_path': [file.name],
  });

  @override
  Future<int?> freeSpace() async {
    final free = (await _request(_space, {'storage_media': 'local'}))['free_bytes'];
    return free is num ? free.toInt() : null;
  }

  @override
  Future<List<PastPrint>> history() async {
    final list = ((await _request(_history))['history_task_list'] as List? ?? const []).whereType<Map>().toList();
    int number(Map task, String key) => task[key] is num ? (task[key] as num).toInt() : 0;
    list.sort((a, b) => number(b, 'begin_time').compareTo(number(a, 'begin_time')));
    return [
      for (final task in list)
        PastPrint(
          id: '${task['task_id']}',
          file: '${task['task_name'] ?? ''}',
          outcome: switch (task['task_status']) {
            1 => PrintOutcome.done,
            2 || 3 => PrintOutcome.stopped,
            4 || 5 => PrintOutcome.running,
            _ => PrintOutcome.unknown,
          },
          spent: number(task, 'end_time') > number(task, 'begin_time') && number(task, 'begin_time') > 0
              ? Duration(seconds: number(task, 'end_time') - number(task, 'begin_time'))
              : null,
          film: switch (task['time_lapse_video_status']) {
            1 => FilmState.pictures,
            2 => FilmState.ready,
            3 => FilmState.lost,
            _ => FilmState.none,
          },
          filmPath: '${task['time_lapse_video_url'] ?? ''}',
          filmBytes: number(task, 'time_lapse_video_size'),
        ),
    ];
  }

  @override
  Future<void> forget(PastPrint print) => _request(_forget, {
    'list': [print.id],
  });

  @override
  Future<void> makeFilm(PastPrint print) => _request(_film, {'url': print.filmPath});

  /// Every sign but these has to be written with numbers.
  static String _escape(String text) => utf8
      .encode(text)
      .map((b) => RegExp(r'[\w.~-]').hasMatch(String.fromCharCode(b)) ? String.fromCharCode(b) : '%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}')
      .join();

  @override
  Future<void> fetchFilm(PastPrint print, File to, void Function(double? part) progress) async {
    // A file that is no longer there gets no answer at all, as any file during a print.
    const gone = PrinterException('Cette vidéo n’est plus sur l’imprimante, ou elle est occupée.');
    final http = HttpClient()..connectionTimeout = timeout;
    final sink = to.openWrite();
    try {
      final address = Uri.parse('http://$host:$httpPort/download?X-Token=${_escape(accessCode)}&file_name=${_escape(print.filmPath)}');
      final request = await http.getUrl(address).timeout(timeout);
      final response = await request.close().timeout(timeout);
      if (response.statusCode != 200) throw gone;
      final size = print.filmBytes;
      var got = 0;
      await sink.addStream(
        response.timeout(timeout).map((piece) {
          got += piece.length;
          progress(size > 0 ? min(1, got / size) : null);
          return piece;
        }),
      );
      if (got == 0) throw gone;
    } on TimeoutException {
      throw gone;
    } on IOException {
      throw const PrinterException('La vidéo n’est pas arrivée entière. Réessayez.');
    } finally {
      await sink.close();
      http.close(force: true);
    }
  }

  // ---- Upload

  static const _chunk = 1024 * 1024;

  /// Pieces of 1 MB on one connection, never sent twice: the printer refuses a new connection per
  /// piece, and a repeated piece damages the file.
  @override
  Future<void> upload(File file, String name, void Function(double? part) progress) async {
    if (await file.length() == 0) throw const PrinterException('Le fichier est vide.');
    final digest = (await md5.bind(file.openRead()).first).toString();
    await insist(() => _send(file, name, digest, progress), timeout: timeout, progress: progress);
  }

  Future<void> _send(File file, String name, String digest, void Function(double? part) progress) async {
    final size = await file.length();
    final Socket socket;
    try {
      socket = await Socket.connect(host, httpPort, timeout: timeout);
    } on SocketException {
      throw NetworkCut('Impossible d’envoyer le fichier à l’adresse $host.');
    }
    final replies = HttpReplies(socket);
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
          onTimeout: () => throw const NetworkCut('L’imprimante ne répond plus pendant l’envoi.'),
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
      throw const NetworkCut('L’envoi a été interrompu.');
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

/// No answer in time.
class _Silence extends NetworkCut {
  const _Silence() : super('L’imprimante n’a pas répondu à temps. Vérifiez sur son écran où elle en est.');
}

class _Refusal extends PrinterException {
  _Refusal(this.code) : super(refusalOf(code));

  final Object? code;
}
