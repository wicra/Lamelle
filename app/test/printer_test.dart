import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/printer/centauri2.dart';
import 'package:slicer_mobile/printer/link.dart';
import 'package:slicer_mobile/printer/mjpeg.dart';
import 'package:slicer_mobile/printer/moonraker.dart';
import 'package:slicer_mobile/printer/mqtt.dart';

import 'fake_centauri.dart';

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

    test('a question asked while leaving does no harm', () async {
      final mqtt = await MqttConnection.open(
        '127.0.0.1',
        port: printer.mqtt.port,
        clientId: 'a',
        user: 'elegoo',
        password: 'secret',
        timeout: const Duration(seconds: 1),
      );
      final leaving = mqtt.close();
      mqtt.publish('elegoo/SN1/a/api_request', '{}');
      expect(mqtt.isOpen, isFalse);
      await leaving;
      await mqtt.close();
    });

    test('tells what the filament changer holds', () async {
      expect((await printer.link().trays()).map((t) => (t.type, t.color)), [('PLA', '#2850DF'), ('PETG', '#FFFFFF'), ('', ''), ('PLA', '#101010')]);
      printer.canvas = false;
      expect(await printer.link().trays(), isEmpty);
      expect(Centauri2.readTrays(const {}), isEmpty);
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
      final steps = <double?>[];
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

    test('lights up, changes pace, and shows its camera', () async {
      final link = printer.link(serial: 'SN1');
      var s = await link.status();
      expect((s.light, s.speed, s.camera), (true, PrintSpeed.balanced, true));
      await link.setLight(false);
      await link.setSpeed(PrintSpeed.ludicrous);
      s = await link.status();
      expect((s.light, s.speed), (false, PrintSpeed.ludicrous));
      expect(printer.commands.where((c) => c['method'] == 1029).single['params'], {'brightness': 0, 'power': 0});
      final pictures = await link.camera().take(3).toList();
      expect(pictures, hasLength(3));
      expect(pictures.every((p) => p.first == 0xFF && p.last == 0xD9 && p.length == pictures.first.length), true);
      expect(printer.commands.last['method'], 1042);
      await printer.video.close(force: true);
      await expectLater(link.camera().toList(), refused('caméra'));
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

  test('the pictures of a camera are found however they are cut', () async {
    final a = [0xFF, 0xD8, 1, 0xFF, 0, 2, 0xFF, 0xD9], b = [0xFF, 0xD8, 3, 0xFF, 0xD9];
    final sent = [...'--x\r\nContent-Type: image/jpeg\r\n\r\n'.codeUnits, ...a, 13, 10, 45, 45, ...b, 13, 10, 0xFF, 0xD8, 9];
    for (final size in [1, 2, 3, 7, 1000]) {
      final pieces = [for (var i = 0; i < sent.length; i += size) sent.sublist(i, min(i + size, sent.length))];
      expect(await jpegsOf(Stream.fromIterable(pieces)).toList(), [a, b], reason: '$size');
    }
  });

  test('each filament gets the tray that suits it best', () {
    const trays = [Tray(type: 'PLA', color: '#000000'), Tray(type: 'PLA', color: '#FFFFFF'), Tray(), Tray(type: 'PETG', color: '#D2C5A3')];
    ({String type, int rgb}) pla(int rgb) => (type: 'PLA', rgb: rgb);
    expect(matchTrays({0: pla(0xEEEEEE)}, trays), {0: 1});
    expect(matchTrays({0: pla(0xFFFFFF), 2: pla(0xDDDDDD)}, trays), {0: 1, 2: 0}, reason: 'not the same one twice');
    expect(matchTrays({0: pla(0), 1: pla(0), 2: pla(0)}, trays), {0: 0, 1: 1, 2: 0}, reason: 'unless there is no other');
    expect(matchTrays({0: (type: 'PETG', rgb: 0)}, trays), {0: 3});
    expect(matchTrays({0: (type: 'TPU', rgb: 0)}, trays), isEmpty);
  });

  test('file names suit the printer', () {
    expect(printerFileName('Pièce à café (v2).gcode'), 'Piece_a_cafe_v2.gcode');
    expect(printerFileName('???'), 'impression.gcode');
    expect(printerFileName('x' * 200), '${'x' * 60}.gcode');
  });
}
