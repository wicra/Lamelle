import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/printer/centauri2.dart';

import 'fake_home_assistant.dart' show showPictures;

typedef Json = Map<String, dynamic>;

/// A stand-in Centauri 2: MQTT broker, HTTP upload and download, UDP search.
class FakeCentauri {
  int status = 1, detail = 0, uploadError = 0;

  /// How far its print is.
  int progress = 42;

  /// The network fails at this piece of a file: the connection is closed, or nothing comes back.
  int? cutAfter, deafAfter;
  List<int> wrong = [];
  String register = 'ok';
  bool canvas = true, refill = false;

  /// The places that do not feed, and how many times they fail.
  final jams = <int, int>{};
  int light = 1, speed = 1;
  final heat = {'extruder': 0, 'heater_bed': 0};
  final fans = {'fan': 0, 'aux_fan': 128, 'box_fan': 255};
  final at = {'x': 0.0, 'y': 0.0, 'z': 0.0};
  String homed = '';
  final trays = <Json>[
    {'tray_id': 0, 'status': 1, 'filament_type': 'PLA', 'filament_name': 'PLA', 'filament_color': '#2850DF'},
    {'tray_id': 1, 'status': 2, 'filament_type': 'PETG', 'filament_name': 'PETG', 'filament_color': '#FFFFFF'},
    {'tray_id': 2, 'status': 0, 'filament_type': '?', 'filament_name': '——', 'filament_color': ''},
    {'tray_id': 3, 'status': 1, 'filament_type': 'PLA', 'filament_name': 'PLA Silk', 'filament_color': '#101010'},
  ];

  /// What it holds. The names of the videos are those of the history.
  final files = <Json>[
    for (var i = 1; i <= 23; i++)
      {
        'filename': 'piece $i.gcode',
        'type': 'file',
        'size': 1000000 * i,
        'create_time': 1700000000 + i,
        'layer': 100 + i,
        'print_time': 600 * i,
        'total_filament_used': 1.5 * i,
        'color_map': <Json>[],
      },
    {
      'filename': 'vase.gcode',
      'type': 'file',
      'size': 4200000,
      'create_time': 1800000000,
      'layer': 320,
      'print_time': 11040,
      'total_filament_used': 45.2,
      'color_map': [
        {'t': 0, 'color': '#2850DF', 'name': 'PLA'},
        {'t': 2, 'color': '#FFFFFF', 'name': 'PETG'},
      ],
    },
    {'filename': 'dossier', 'type': 'folder'},
  ];
  final past = <Json>[
    {
      'task_id': 'a',
      'task_name': 'vase.gcode',
      'begin_time': 1000,
      'end_time': 12040,
      'task_status': 1,
      'time_lapse_video_status': 2,
      'time_lapse_video_url': 'video/vase é.mp4',
      'time_lapse_video_size': 300000,
    },
    {
      'task_id': 'b',
      'task_name': 'cube.gcode',
      'begin_time': 20000,
      'end_time': 20600,
      'task_status': 2,
      'time_lapse_video_status': 1,
      'time_lapse_video_url': 'picture/cube20000',
    },
    {'task_id': 'c', 'task_name': 'vieux.gcode', 'begin_time': 0, 'end_time': 0, 'task_status': 0},
  ];
  final video = Uint8List.fromList([for (var i = 0; i < 300000; i++) i * 7 & 255]);

  /// The answer to a method when it is not what was asked: its number, or null for none.
  final refusals = <int, int?>{};
  final commands = <Json>[];
  final downloads = <Uri>[];

  Iterable<Object?> asked(int method) => commands.where((c) => c['method'] == method).map((c) => c['params']);
  final pieces = <({String range, String md5, String token, String name, Uint8List body, int connection})>[];
  late ServerSocket mqtt, web;
  late HttpServer eye;
  late RawDatagramSocket udp;

  /// The port 0 is any free one.
  Future<void> open({int mqttPort = 0, int webPort = 0, int searchPort = 0, int videoPort = 0}) async {
    mqtt = await ServerSocket.bind(InternetAddress.anyIPv4, mqttPort)
      ..listen(_client);
    var connections = 0;
    web = await ServerSocket.bind('127.0.0.1', webPort)
      ..listen((socket) => _upload(socket, connections++));
    eye = await HttpServer.bind('127.0.0.1', videoPort)
      ..listen((request) => showPictures(request.response));
    udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, searchPort); // it is looked for on the whole network
    udp.listen((_) {
      final packet = udp.receive();
      if (packet == null) return;
      expectSync(jsonDecode(utf8.decode(packet.data)), {'id': 0, 'method': 7000});
      udp.send(utf8.encode('{"id":0,"result":{"sn":"SN1","host_name":"Atelier"}}'), packet.address, packet.port);
    });
  }

  /// On the ports of a real one, which a single test can have at a time: the others wait for their turn.
  /// Null where they cannot be opened, and the test is skipped.
  static Future<FakeCentauri?> atHome() async {
    final turn = await File('${Directory.systemTemp.path}/fake-centauri.lock').open(mode: FileMode.write);
    await turn.lock(FileLock.blockingExclusive);
    final printer = FakeCentauri();
    try {
      await printer.open(mqttPort: 1883, webPort: 80, searchPort: 52700, videoPort: 8080);
    } on SocketException catch (e) {
      await turn.close();
      markTestSkipped('Needs the ports of a printer: $e');
      return null;
    }
    addTearDown(() async {
      await printer.close();
      await turn.close();
    });
    return printer;
  }

  Future<void> close() async {
    udp.close();
    await mqtt.close();
    await web.close();
    await eye.close(force: true);
  }

  Centauri2 link({String code = 'secret', String? serial}) => Centauri2(
    host: '127.0.0.1',
    accessCode: code,
    serial: serial,
    mqttPort: mqtt.port,
    httpPort: web.port,
    searchPort: udp.port,
    cameraPort: eye.port,
    timeout: const Duration(seconds: 1),
  );

  void _client(Socket socket) {
    var buffer = <int>[];
    // One at a time: nothing can be added to a socket during a flush.
    var sending = Future<void>.value();
    void send(List<List<int>> parts) => sending = sending
        .then((_) async {
          for (final part in parts) {
            socket.add(part);
            await socket.flush();
          }
        })
        .catchError((_) {}); // the app may leave at any time
    void publish(String topic, Object body) {
      final text = utf8.encode(jsonEncode(body)), name = utf8.encode(topic);
      final length = 2 + name.length + text.length;
      final packet = [
        0x30,
        if (length > 127) ...[(length & 127) | 128, length >> 7] else length,
        name.length >> 8,
        name.length & 255,
        ...name,
        ...text,
      ];
      // In two parts, as the network may do.
      send([packet.sublist(0, 5), packet.sublist(5)]);
    }

    socket.listen((data) {
      buffer = [...buffer, ...data];
      while (buffer.length >= 2) {
        var length = 0, shift = 0, at = 1;
        do {
          length |= (buffer[at] & 127) << shift;
          shift += 7;
        } while (buffer[at++] >= 128);
        if (buffer.length < at + length) return;
        final kind = buffer[0] >> 4;
        final body = buffer.sublist(at, at + length);
        buffer = buffer.sublist(at + length);
        switch (kind) {
          case 1:
            send([
              [0x20, 2, 0, utf8.decode(body, allowMalformed: true).endsWith('secret') ? 0 : 5],
            ]);
          case 8:
            send([
              [0x90, 4, body[0], body[1], 0, 0],
            ]);
          case 3:
            final size = (body[0] << 8) | body[1];
            final topic = utf8.decode(body.sublist(2, 2 + size)).split('/');
            final message = jsonDecode(utf8.decode(body.sublist(2 + size))) as Json;
            if (topic.last == 'api_register') {
              publish('elegoo/SN1/${message['request_id']}/register_response', {'client_id': message['client_id'], 'error': register});
            } else {
              commands.add(message);
              final method = message['method'] as int;
              if (refusals.containsKey(method) && refusals[method] == null) break;
              publish('elegoo/SN1/${topic[2]}/api_response', {
                'id': message['id'],
                'method': method,
                'result': {'error_code': refusals[method] ?? 0, if (!refusals.containsKey(method)) ..._do(method, message['params'] as Json? ?? const {})},
              });
            }
        }
      }
    }, onError: (_) {});
  }

  /// Does it at once, and tells what the real one tells.
  Json _do(int method, Json params) {
    switch (method) {
      case 1002:
        return {
          'machine_status': {'status': status, 'sub_status': detail, 'progress': progress, 'exception_status': wrong},
          'print_status': {'filename': 'a.gcode', 'current_layer': 3, 'total_layer': 10, 'remaining_time_sec': 60},
          'extruder': {'temperature': 25.5, 'target': heat['extruder']},
          'heater_bed': {'temperature': 24.0, 'target': heat['heater_bed']},
          'ztemperature_sensor': {'temperature': 28.4},
          'fans': {
            for (final MapEntry(:key, :value) in fans.entries) key: {'speed': value, 'rpm': value * 20},
          },
          'led': {'status': light},
          'gcode_move_inf': {...at, 'speed_mode': speed},
          'toolhead': {'homed_axes': homed},
        };
      case 1026:
        homed = params['homed_axes'] as String;
        at.addAll({'x': 128, 'y': 128, 'z': 5});
      case 1027:
        final axis = params['axes'] as String;
        at[axis] = at[axis]! + (params['distance'] as num);
      case 1028:
        heat.addAll(params.cast());
      case 1029:
        light = params['power'] as int;
      case 1030:
        fans.addAll(params.cast());
      case 1031:
        speed = params['mode'] as int;
      case 1036:
        return {'history_task_list': past};
      case 1038:
        past.removeWhere((task) => (params['list'] as List).contains(task['task_id']));
      case 1044:
        return {'file_list': files.skip(params['offset'] as int).take(params['limit'] as int).toList(), 'total': files.length};
      case 1045:
        return {'thumbnail': base64Encode(_picture)};
      case 1047:
        files.removeWhere((file) => (params['file_path'] as List).contains(file['filename']));
      case 1048:
        return {'total_bytes': 8000000000, 'free_bytes': 4200000000, 'used_bytes': 3800000000};
      case 1051:
        for (final task in past.where((task) => task['time_lapse_video_url'] == params['url'])) {
          task.addAll({'time_lapse_video_status': 2, 'time_lapse_video_url': 'video/${task['task_name']}.mp4'});
        }
      case 2001 || 2002:
        for (final tray in trays.where((tray) => tray['status'] == 2)) {
          tray['status'] = 1;
        }
        final tray = params['tray_id'] as int, jam = jams[tray] ?? 0;
        wrong = [];
        if (method == 2001) heat['extruder'] = 220;
        if (method == 2001 && jam > 0) {
          jams[tray] = jam - 1;
          wrong = [1241];
        } else if (method == 2001) {
          trays[tray]['status'] = 2;
        }
      case 2003:
        trays[params['tray_id'] as int].addAll(params);
      case 2004:
        refill = params['auto_refill'] as bool;
      case 2005:
        return {
          'canvas_info': {
            'auto_refill': refill,
            'canvas_list': [
              {'canvas_id': 0, 'connected': canvas ? 1 : 0, 'tray_list': trays},
            ],
          },
        };
    }
    return const {};
  }

  /// An orange disc.
  static final _picture = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAIAAABvFaqvAAAARklEQVR42mNQ0zKiCmIYmQZ9K5FHQyQbhGkEQeMYSDUFl1kMZJiC1SzaGES8KZhmjRo0UAYNvnREzSxCzUxLzWJktMxG'
    'RgAmE/pA+UYcSwAAAABJRU5ErkJggg==',
  );

  void _upload(Socket socket, int connection) {
    socket.done.ignore();
    var buffer = Uint8List(0);
    socket.listen((data) {
      buffer = Uint8List.fromList([...buffer, ...data]);
      final text = latin1.decode(buffer);
      final end = text.indexOf('\r\n\r\n');
      if (end < 0) return;
      if (text.startsWith('GET ')) {
        final address = Uri.parse(text.split(' ')[1]);
        downloads.add(address);
        buffer = Uint8List(0);
        // Not a word when it has no such file. Pictures that were not made into a video yet are not one.
        final name = address.queryParameters['file_name'] ?? '';
        if (address.queryParameters['X-Token'] != 'secret' || !name.startsWith('video/') || !past.any((task) => task['time_lapse_video_url'] == name)) return;
        // Both headers at once, as the real one.
        socket.write('HTTP/1.1 200 OK\r\nContent-Length: ${video.length}\r\nTransfer-Encoding: chunked\r\n\r\n');
        for (var at = 0; at < video.length; at += 65536) {
          final piece = video.sublist(at, at + 65536 < video.length ? at + 65536 : video.length);
          socket
            ..write('${piece.length.toRadixString(16)}\r\n')
            ..add(piece)
            ..write('\r\n');
        }
        socket.write('0\r\n\r\n');
        return;
      }
      String header(String name) => RegExp('$name: (.*)').firstMatch(text.substring(0, end))![1]!.trim();
      final length = int.parse(header('Content-Length'));
      if (buffer.length < end + 4 + length) return;
      pieces.add((
        range: header('Content-Range'),
        md5: header('X-File-MD5'),
        token: header('X-Token'),
        name: header('X-File-Name'),
        body: buffer.sublist(end + 4, end + 4 + length),
        connection: connection,
      ));
      buffer = Uint8List(0);
      if (cutAfter case final after? when pieces.length >= after) {
        socket.destroy();
        return;
      }
      if (deafAfter case final after? when pieces.length >= after) return;
      final reply = '{"error_code":$uploadError}';
      socket.write('HTTP/1.1 200 OK\r\nContent-Length: ${reply.length}\r\n\r\n$reply');
    }, onError: (_) {});
  }
}
