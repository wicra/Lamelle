import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/printer/centauri2.dart';

import 'fake_home_assistant.dart' show showPictures;

typedef Json = Map<String, dynamic>;

/// A stand-in Centauri 2: MQTT broker, HTTP upload and UDP search.
class FakeCentauri {
  int status = 1, startError = 0, uploadError = 0;
  String register = 'ok';
  bool canvas = true;
  int light = 1, speed = 1;
  final commands = <Json>[];
  final pieces = <({String range, String md5, String token, String name, Uint8List body, int connection})>[];
  late ServerSocket mqtt, web;
  late HttpServer video;
  late RawDatagramSocket udp;

  /// The port 0 is any free one.
  Future<void> open({int mqttPort = 0, int webPort = 0, int searchPort = 0, int videoPort = 0}) async {
    mqtt = await ServerSocket.bind('127.0.0.1', mqttPort)
      ..listen(_client);
    var connections = 0;
    web = await ServerSocket.bind('127.0.0.1', webPort)
      ..listen((socket) => _upload(socket, connections++));
    video = await HttpServer.bind('127.0.0.1', videoPort)
      ..listen((request) => showPictures(request.response));
    udp = await RawDatagramSocket.bind('127.0.0.1', searchPort);
    udp.listen((_) {
      final packet = udp.receive();
      if (packet == null) return;
      expectSync(jsonDecode(utf8.decode(packet.data)), {'id': 0, 'method': 7000});
      udp.send(utf8.encode('{"id":0,"result":{"sn":"SN1","host_name":"Atelier"}}'), packet.address, packet.port);
    });
  }

  Future<void> close() async {
    udp.close();
    await mqtt.close();
    await web.close();
    await video.close(force: true);
  }

  Centauri2 link({String code = 'secret', String? serial}) => Centauri2(
    host: '127.0.0.1',
    accessCode: code,
    serial: serial,
    mqttPort: mqtt.port,
    httpPort: web.port,
    searchPort: udp.port,
    cameraPort: video.port,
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
              final params = message['params'] as Json? ?? const {};
              if (message['method'] == 1029) light = params['power'] as int;
              if (message['method'] == 1031) speed = params['mode'] as int;
              publish('elegoo/SN1/${topic[2]}/api_response', {
                'id': message['id'],
                'result': message['method'] == 2005
                    ? {
                        'error_code': 0,
                        'canvas_info': {
                          'canvas_list': [
                            {
                              'canvas_id': 0,
                              'connected': canvas ? 1 : 0,
                              'tray_list': [
                                {'tray_id': 0, 'filament_type': 'PLA', 'filament_name': 'PLA', 'filament_color': '#2850DF'},
                                {'tray_id': 1, 'filament_type': 'PETG', 'filament_name': 'PETG', 'filament_color': '#FFFFFF'},
                                {'tray_id': 2, 'filament_type': '?', 'filament_name': '——', 'filament_color': ''},
                                {'tray_id': 3, 'filament_type': 'PLA', 'filament_name': 'PLA Silk', 'filament_color': '#101010'},
                              ],
                            },
                          ],
                        },
                      }
                    : message['method'] == 1002
                    ? {
                        'error_code': 0,
                        'machine_status': {'status': status, 'sub_status': 0, 'progress': 42},
                        'print_status': {'filename': 'a.gcode', 'current_layer': 3, 'total_layer': 10, 'remaining_time_sec': 60},
                        'extruder': {'temperature': 25.5, 'target': 0},
                        'led': {'status': light},
                        'gcode_move_inf': {'speed_mode': speed},
                      }
                    : {'error_code': message['method'] == 1020 ? startError : 0},
              });
            }
        }
      }
    }, onError: (_) {});
  }

  void _upload(Socket socket, int connection) {
    var buffer = Uint8List(0);
    socket.listen((data) {
      buffer = Uint8List.fromList([...buffer, ...data]);
      final text = latin1.decode(buffer);
      final end = text.indexOf('\r\n\r\n');
      if (end < 0) return;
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
      final reply = '{"error_code":$uploadError}';
      socket.write('HTTP/1.1 200 OK\r\nContent-Length: ${reply.length}\r\n\r\n$reply');
    }, onError: (_) {});
  }
}
