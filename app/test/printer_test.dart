import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/printer/centauri2.dart';
import 'package:slicer_mobile/printer/link.dart';
import 'package:slicer_mobile/printer/moonraker.dart';

typedef Json = Map<String, dynamic>;

/// A stand-in Centauri 2: MQTT broker, HTTP upload and UDP search.
class FakeCentauri {
  int status = 1, startError = 0, uploadError = 0;
  String register = 'ok';
  final commands = <Json>[];
  final pieces = <({String range, String md5, String token, String name, Uint8List body, int connection})>[];
  late ServerSocket mqtt, web;
  late RawDatagramSocket udp;

  Future<void> open() async {
    mqtt = await ServerSocket.bind('127.0.0.1', 0)
      ..listen(_client);
    var connections = 0;
    web = await ServerSocket.bind('127.0.0.1', 0)
      ..listen((socket) => _upload(socket, connections++));
    udp = await RawDatagramSocket.bind('127.0.0.1', 0);
    udp.listen((_) {
      final packet = udp.receive();
      if (packet == null) return;
      expect(jsonDecode(utf8.decode(packet.data)), {'id': 0, 'method': 7000});
      udp.send(utf8.encode('{"id":0,"result":{"sn":"SN1","host_name":"Atelier"}}'), packet.address, packet.port);
    });
  }

  Future<void> close() async {
    udp.close();
    await mqtt.close();
    await web.close();
  }

  Centauri2 link({String code = 'secret', String? serial}) => Centauri2(
    host: '127.0.0.1',
    accessCode: code,
    serial: serial,
    mqttPort: mqtt.port,
    httpPort: web.port,
    searchPort: udp.port,
    timeout: const Duration(seconds: 1),
  );

  void _client(Socket socket) {
    var buffer = <int>[];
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
      socket.add(packet.sublist(0, 5));
      socket.flush().then((_) => socket.add(packet.sublist(5)));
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
            socket.add([0x20, 2, 0, utf8.decode(body, allowMalformed: true).endsWith('secret') ? 0 : 5]);
          case 8:
            socket.add([0x90, 4, body[0], body[1], 0, 0]);
          case 3:
            final size = (body[0] << 8) | body[1];
            final topic = utf8.decode(body.sublist(2, 2 + size)).split('/');
            final message = jsonDecode(utf8.decode(body.sublist(2 + size))) as Json;
            if (topic.last == 'api_register') {
              publish('elegoo/SN1/${message['request_id']}/register_response', {'client_id': message['client_id'], 'error': register});
            } else {
              commands.add(message);
              publish('elegoo/SN1/${topic[2]}/api_response', {
                'id': message['id'],
                'result': message['method'] == 1002
                    ? {
                        'error_code': 0,
                        'machine_status': {'status': status, 'sub_status': 0, 'progress': 42},
                        'print_status': {'filename': 'a.gcode', 'current_layer': 3, 'total_layer': 10, 'remaining_time_sec': 60},
                        'extruder': {'temperature': 25.5, 'target': 0},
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

Matcher refused(String text) => throwsA(isA<PrinterException>().having((e) => e.message, 'message', contains(text)));

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('printer'));
  tearDown(() => folder.deleteSync(recursive: true));
  File file(int size) => File('${folder.path}/x.gcode')..writeAsBytesSync([for (var i = 0; i < size; i++) (i * 7 + i ~/ 256) & 255]);

  group('Centauri 2', () {
    late FakeCentauri printer;
    setUp(() async => await (printer = FakeCentauri()).open());
    tearDown(() => printer.close());

    test('is found on the network', () async {
      final found = await Centauri2.search(to: '127.0.0.1', port: printer.udp.port, wait: const Duration(milliseconds: 300));
      expect(found, [(host: '127.0.0.1', serial: 'SN1', name: 'Atelier')]);
    });

    test('finds the serial number and reads the status on one connection', () async {
      final link = printer.link();
      final status = await link.status();
      await link.status();
      expect(link.serial, 'SN1');
      expect((status.state, status.nozzle, status.progress, status.layer, status.remaining), (PrinterState.idle, 25.5, 42, 3, const Duration(minutes: 1)));
      expect(printer.commands.map((c) => c['method']), [1002, 1002]);
      await link.close();
    });

    test('tells paused from printing', () {
      PrinterState state(int code, [int detail = 0]) => Centauri2.read({
        'machine_status': {'status': code, 'sub_status': detail},
      }).state;
      expect(
        [state(2, 2502), state(2, 2075), state(5), state(14), state(1)],
        [PrinterState.paused, PrinterState.printing, PrinterState.busy, PrinterState.error, PrinterState.idle],
      );
    });

    test('sends the file in pieces of 1 MB on one connection', () async {
      final source = file(2 * 1024 * 1024 + 10);
      final steps = <double>[];
      await printer.link(serial: 'SN1').upload(source, 'a.gcode', steps.add);
      final data = source.readAsBytesSync();
      expect(printer.pieces.map((p) => p.range), [
        'bytes 0-1048575/${data.length}',
        'bytes 1048576-2097151/${data.length}',
        'bytes 2097152-${data.length - 1}/${data.length}',
      ]);
      expect({for (final p in printer.pieces) p.connection}, hasLength(1));
      expect(printer.pieces.expand((p) => p.body).toList(), data);
      expect((printer.pieces.first.token, printer.pieces.first.name, printer.pieces.first.md5), ('secret', 'a.gcode', md5.convert(data).toString()));
      expect((steps.length, steps.last), (3, 1));
    });

    test('states bed levelling and the trays', () async {
      final link = printer.link(serial: 'SN1');
      await link.start('a.gcode', levelBed: false, trays: {0: 2, 1: 3});
      expect(printer.commands.last['method'], 1020);
      expect(printer.commands.last['params'], {
        'storage_media': 'local',
        'filename': 'a.gcode',
        'config': {
          'slot_map': [
            {'t': 0, 'canvas_id': 0, 'tray_id': 2},
            {'t': 1, 'canvas_id': 0, 'tray_id': 3},
          ],
          'printer_check': false,
        },
      });
      await link.close();
    });

    test('starts nothing on a printer that is not idle', () async {
      printer.status = 2;
      final link = printer.link(serial: 'SN1');
      await expectLater(sendToPrinter(link, file(100), 'a.gcode', start: true, levelBed: true, progress: (_) {}), refused('occupée'));
      expect(printer.pieces, isEmpty);
      expect(printer.commands.map((c) => c['method']), [1002]);
      await link.close();
    });

    test('explains what went wrong', () async {
      await expectLater(printer.link(serial: 'SN1', code: 'no').status(), refused('Code d’accès'));
      printer.register = 'too many clients';
      await expectLater(printer.link(serial: 'SN1').status(), refused('n’accepte plus'));
      printer.register = 'ok';
      printer.startError = 1009;
      final link = printer.link(serial: 'SN1');
      await expectLater(link.start('a.gcode', levelBed: true), refused('occupée'));
      printer.uploadError = 3;
      await expectLater(link.upload(file(10), 'a.gcode', (_) {}), refused('refusé le fichier (code 3)'));
      await link.close();
      await expectLater(Centauri2(host: '127.0.0.1', accessCode: '', serial: 'X', mqttPort: 1).status(), refused('Impossible de joindre'));
    });
  });

  test('Moonraker: status, upload and commands', () async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    final calls = <String>[];
    var body = <int>[];
    server.listen((request) async {
      calls.add('${request.method} ${request.uri}');
      final data = await request.fold(<int>[], (all, piece) => all..addAll(piece));
      if (request.uri.path.endsWith('upload')) body = data;
      request.response.write(
        jsonEncode({
          'result': {
            'status': {
              'print_stats': {
                'state': 'printing',
                'filename': 'a.gcode',
                'print_duration': 100,
                'info': {'current_layer': 2, 'total_layer': 9},
              },
              'virtual_sdcard': {'progress': .25},
              'extruder': {'temperature': 210, 'target': 215},
            },
          },
        }),
      );
      await request.response.close();
    });
    final link = Moonraker(host: '127.0.0.1', port: server.port);
    final status = await link.status();
    expect((status.state, status.progress, status.remaining, status.totalLayers), (PrinterState.printing, 25, const Duration(minutes: 5), 9));
    final source = file(min(300000, 300000));
    await link.upload(source, 'a.gcode', (_) {});
    expect(latin1.decode(body), allOf(contains('filename="a.gcode"'), contains(latin1.decode(source.readAsBytesSync()))));
    await link.start('a.gcode', levelBed: true);
    await link.stop();
    expect(calls.skip(2), ['POST /printer/print/start?filename=a.gcode', 'POST /printer/print/cancel']);
    await link.close();
    await server.close(force: true);
  });

  test('file names suit the printer', () {
    expect(printerFileName('Pièce à café (v2).gcode'), 'Piece_a_cafe_v2.gcode');
    expect(printerFileName('???'), 'impression.gcode');
    expect(printerFileName('x' * 200), '${'x' * 60}.gcode');
  });
}
