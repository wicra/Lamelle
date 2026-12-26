import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/printer/centauri2.dart';
import 'package:slicer_mobile/printer/centauri2_words.dart';
import 'package:slicer_mobile/printer/control.dart';
import 'package:slicer_mobile/printer/link.dart';
import 'package:slicer_mobile/printer/mjpeg.dart';
import 'package:slicer_mobile/printer/moonraker.dart';
import 'package:slicer_mobile/printer/mqtt.dart';
import 'package:slicer_mobile/ui/print_parts.dart';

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
      final changer = await printer.link().changer();
      expect(changer.trays.map((t) => (t.type, t.color)), [('PLA', '#2850DF'), ('PETG', '#FFFFFF'), ('', ''), ('PLA', '#101010')]);
      expect((changer.loaded, changer.refill), (1, false));
      // It remembers what was there.
      printer.trays[0]['status'] = 0;
      expect((await printer.link().changer()).trays.first.isEmpty, true);
      printer.canvas = false;
      final none = await printer.link().changer();
      expect(none.trays, isEmpty);
      expect((none.loaded, none.refill), (null, null));
      expect(Centauri2.readChanger(const {}).trays, isEmpty);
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
      await link.start('a.gcode', const PrintOptions(levelBed: false, trays: {0: 2, 1: 3}));
      expect(printer.commands.last['method'], 1020);
      expect(printer.commands.last['params'], {
        'storage_media': 'local',
        'filename': 'a.gcode',
        'config': {
          'delay_video': false,
          'printer_check': false,
          'print_layout': 'A',
          'bedlevel_force': false,
          'slot_map': [
            {'t': 0, 'canvas_id': 0, 'tray_id': 2},
            {'t': 1, 'canvas_id': 0, 'tray_id': 3},
          ],
        },
      });
      await link.start('a.gcode', const PrintOptions(film: true, smoothPlate: true, tray: 1));
      expect((printer.commands.last['params'] as Json)['config'], {
        'delay_video': true,
        'printer_check': true,
        'print_layout': 'B',
        'bedlevel_force': false,
        'slot_map': [
          {'t': 0, 'canvas_id': 0, 'tray_id': 1},
        ],
      });
      await link.close();
    });

    test('measures a plate that never was, as the desktop does', () async {
      final link = printer.link(serial: 'SN1');
      printer.refusals[1020] = 1026;
      await expectLater(link.start('a.gcode', const PrintOptions()), refused('pas encore mesuré'));
      expect(printer.asked(1020).map((p) => ((p as Json)['config'] as Json)['bedlevel_force']), [false, true]);
      printer.commands.clear();
      await expectLater(link.start('a.gcode', const PrintOptions(levelBed: false)), refused('Cochez'));
      expect(printer.asked(1020), hasLength(1), reason: 'the user does not want it');
      await link.close();
    });

    test('tells what it does and what is wrong', () {
      PrinterStatus read(int code, int detail, [List<int> wrong = const []]) => Centauri2.read({
        'machine_status': {'status': code, 'sub_status': detail, 'exception_status': wrong},
      });
      expect([read(1, 0), read(2, 2075), read(2, 1405), read(2, 2501), read(5, 0), read(13, 1156), read(14, 0)].map((s) => s.activity), [
        null,
        null,
        'Chauffe du plateau',
        'Mise en pause',
        'Mesure du plateau',
        'Purge du filament précédent',
        'Arrêt d’urgence : redémarrez l’imprimante',
      ]);
      expect(read(2, 2502, [109, 2003, 1202, 1211]).problems, [contains('plus de filament'), contains('bobine du Canvas est terminée')]);
      expect(read(1, 0, [4242]).problems.single, contains('4242'));
      expect(problemsOf([for (var code = 100; code < 1400; code++) code]).where((text) => text.length > 130), isEmpty, reason: 'short enough to be read');
    });

    test('tells its place, its fans and the heat of its chamber', () async {
      final link = printer.link(serial: 'SN1');
      var s = await link.status();
      expect((s.chamber, s.position[MotionAxis.z]), (28.4, 0));
      expect(s.homed, isEmpty);
      expect(s.fans, {PrinterFan.part: 0, PrinterFan.side: 50, PrinterFan.chamber: 100});
      await link.home();
      await link.move(MotionAxis.z, -4.5);
      s = await link.status();
      expect(s.homed, MotionAxis.values.toSet());
      expect(s.position, {MotionAxis.x: 128, MotionAxis.y: 128, MotionAxis.z: .5});
      expect(printer.asked(1026).single, {'homed_axes': 'xyz'});
      expect(printer.asked(1027).single, {'axes': 'z', 'distance': -4.5});
      // Others name them otherwise, or not at all.
      final other = Centauri2.read({
        'machine_status': {'status': 1},
        'gcode_move': {'x': 1, 'speed_mode': 3},
        'tool_head': {'homed_axes': 'xy'},
        'chamber': {'temperature': 40},
      });
      expect(other.position, {MotionAxis.x: 1});
      expect(other.homed, {MotionAxis.x, MotionAxis.y});
      expect((other.chamber, other.speed), (40, PrintSpeed.ludicrous));
      expect(Centauri2.read(const {}).homed, null);
      await link.close();
    });

    test('heats, blows, and moves the spools', () async {
      final link = printer.link(serial: 'SN1');
      await link.heat(nozzle: 210, bed: 60);
      await link.heat(bed: 500);
      expect(printer.asked(1028), [
        {'extruder': 210},
        {'heater_bed': 60},
        {'heater_bed': 110},
      ]);
      await link.setFan(PrinterFan.chamber, 50);
      expect(printer.asked(1030).single, {'box_fan': 127});
      expect((await link.status()).fans[PrinterFan.chamber], 50);
      await link.load(3);
      expect(printer.asked(2001).single, {'canvas_id': 0, 'tray_id': 3});
      expect((await link.changer()).loaded, 3);
      await link.unload(3);
      expect((await link.changer()).loaded, null);
      await link.setRefill(true);
      expect((await link.changer()).refill, true);
      await link.describe(2, 'PLA-CF', '#af7832');
      expect(printer.asked(2003).single, {
        'canvas_id': 0,
        'tray_id': 2,
        'brand': 'Generic',
        'filament_type': 'PLA',
        'filament_name': 'PLA-CF',
        'filament_code': '0x0004',
        'filament_color': '#AF7832',
        'filament_min_temp': 210,
        'filament_max_temp': 240,
      });
      expect(link.filaments['PETG'], ['PETG', 'PETG-CF', 'PETG-GF', 'PETG PRO', 'PETG Translucent', 'RAPID PETG']);
      await link.close();
    });

    test('checks itself, and stops at once', () async {
      final link = printer.link(serial: 'SN1');
      for (final what in PrinterCheck.values) {
        await link.check(what);
      }
      await link.stopAtOnce();
      expect(printer.commands.map((c) => c['method']), [1032, 1033, 1034, 1035, 1007]);
      expect(printer.asked(1035).single, {'ringing_optimize': true, 'pid_check': true, 'auto_bed_leveling': true});
      await link.close();
    });

    test('what takes minutes is not a failure, but a refusal is told', () async {
      final link = printer.link(serial: 'SN1');
      // It only answers once the nozzle is hot again.
      printer.refusals.addAll({1023: null, 1026: null, 2001: null});
      await link.resume();
      await link.home();
      await link.load(1);
      printer.refusals.addAll({1023: 1010, 1026: 1009, 1020: null});
      await expectLater(link.resume(), refused('n’imprime pas'));
      await expectLater(link.home(), refused('occupée'));
      await expectLater(link.start('a.gcode', const PrintOptions()), refused('à temps'));
      printer.refusals[1026] = 4242;
      await expectLater(link.home(), refused('code 4242'));
      await link.close();
    });

    test('lists its files, the newest first, with their pictures', () async {
      final link = printer.link(serial: 'SN1');
      final files = await link.files();
      expect(files, hasLength(24), reason: 'the folder is not one');
      expect(printer.asked(1044).map((p) => (p as Json)['offset']), [0, 20]);
      final vase = files.first;
      expect((vase.name, vase.time, vase.grams, vase.layers, vase.bytes), ('vase.gcode', const Duration(hours: 3, minutes: 4), 45.2, 320, 4200000));
      expect(vase.filaments, [(slot: 0, type: 'PLA', color: '#2850DF'), (slot: 2, type: 'PETG', color: '#FFFFFF')]);
      expect(files[1].name, 'piece 23.gcode');
      expect((await link.picture(vase))!.take(4), [0x89, 0x50, 0x4E, 0x47]);
      printer.refusals[1045] = 1015;
      expect(await link.picture(vase), null);
      printer.refusals[1045] = 1009;
      await expectLater(link.picture(vase), refused('occupée'));
      expect(await link.freeSpace(), 4200000000);
      await link.delete(vase);
      expect(printer.asked(1047).single, {
        'storage_media': 'local',
        'file_path': ['vase.gcode'],
      });
      expect((await link.files()).first.name, 'piece 23.gcode');
      printer.files.clear();
      expect(await link.files(), isEmpty);
      await link.close();
    });

    test('remembers its prints, and gives their videos', () async {
      final link = printer.link(serial: 'SN1');
      var past = await link.history();
      expect(past.map((p) => (p.file, p.outcome, p.spent, p.film)), [
        ('cube.gcode', PrintOutcome.stopped, const Duration(minutes: 10), FilmState.pictures),
        ('vase.gcode', PrintOutcome.done, const Duration(hours: 3, minutes: 4), FilmState.ready),
        ('vieux.gcode', PrintOutcome.unknown, null, FilmState.none),
      ]);
      final film = File('${folder.path}/film.mp4');
      final parts = <double?>[];
      await link.fetchFilm(past[1], film, parts.add);
      expect(film.readAsBytesSync(), printer.video);
      expect(parts.last, 1);
      expect('${printer.downloads.single}', '/download?X-Token=secret&file_name=video%2Fvase%20%C3%A9.mp4');
      await expectLater(link.fetchFilm(past[0], film, (_) {}), refused('n’est plus'));

      await link.makeFilm(past[0]);
      expect(printer.asked(1051).single, {'url': 'picture/cube20000'});
      past = await link.history();
      expect(past.first.film, FilmState.ready);
      await link.forget(past.first);
      expect((await link.history()).map((p) => p.id), ['a', 'c']);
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
      await printer.eye.close(force: true);
      await expectLater(link.camera().toList(), refused('caméra'));
      await link.close();
    });

    test('starts nothing on a printer that is not idle', () async {
      printer.status = 2;
      final link = printer.link(serial: 'SN1');
      await expectLater(sendToPrinter(link, file(100), 'a.gcode', start: const PrintOptions(), progress: (_) {}), refused('occupée'));
      expect(printer.pieces, isEmpty);
      expect(printer.commands.map((c) => c['method']), [1002]);
      await link.close();
    });

    test('a network that fails in the middle of a file starts nothing', () async {
      final link = printer.link(serial: 'SN1');
      Future<void> send() => sendToPrinter(link, file(3 * 1024 * 1024), 'a.gcode', start: const PrintOptions(), progress: (_) {});
      printer.cutAfter = 2;
      await expectLater(send(), refused('L’envoi a été interrompu'));
      printer
        ..cutAfter = null
        ..deafAfter = printer.pieces.length + 2;
      await expectLater(send(), refused('ne répond plus pendant l’envoi'));
      expect(printer.commands.map((c) => c['method']), isNot(contains(1020)));
      // And it works again once the network is back.
      printer.deafAfter = null;
      await send();
      expect(printer.commands.last['method'], 1020);
      await link.close();
    });

    test('explains what went wrong', () async {
      await expectLater(printer.link(serial: 'SN1', code: 'no').status(), refused('Code d’accès'));
      printer.register = 'too many clients';
      await expectLater(printer.link(serial: 'SN1').status(), refused('n’accepte plus'));
      printer.register = 'ok';
      printer.refusals[1020] = 1009;
      final link = printer.link(serial: 'SN1');
      await expectLater(link.start('a.gcode', const PrintOptions()), refused('occupée'));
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
    await link.start('a.gcode', const PrintOptions());
    await link.stop();
    expect(calls.skip(2), ['POST /printer/print/start?filename=a.gcode', 'POST /printer/print/cancel']);
    await link.close();
    await server.close(force: true);
  });

  test('Klipper: the parts of a print', () {
    PrinterStatus read(Object? told) => Moonraker.read({
      'print_stats': {'state': 'printing'},
      'exclude_object': told,
    });
    expect(read(null).parts, isEmpty);
    expect(read({'objects': <Object>[], 'excluded_objects': <Object>[], 'current_object': null}).parts, isEmpty);
    expect(read({'objects': 'none', 'excluded_objects': 3}).parts, isEmpty);
    final parts = read({
      'objects': [
        {
          'name': 'A',
          'center': [1, 2],
          'polygon': [
            [0, 0],
            [2.5, 0],
            [2, 4],
          ],
        },
        {'name': 'B'},
        {'center': <Object>[]},
      ],
      'excluded_objects': ['B'],
      'current_object': 'A',
    }).parts;
    expect([for (final p in parts) (p.id, p.cancelled, p.current)], [('A', false, true), ('B', true, false)]);
    expect(parts.first.outline, [(0, 0), (2.5, 0), (2, 4)]);
    expect(parts.last.outline, isEmpty);

    List<String> names(List<String> ids) => partNames([for (final id in ids) PrintPart(id: id)]);
    expect(names(['CUBE_ID_0_COPY_0', 'CUBE_ID_0_COPY_1', 'BAGUE_À_CLÉ.STL_ID_1_COPY_0', '_id_2_copy_0']), ['Cube 1', 'Cube 2', 'Bague à clé', 'Pièce']);
    expect(names(['Boîte_LED.3mf_id_0_copy_0', 'by_hand']), ['Boîte LED', 'By hand']);
  });

  test('Moonraker: by hand, and its files', () async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    final calls = <String>[];
    final facts = {
      'estimated_time': 3600.4,
      'filament_weight_total': 12.5,
      'layer_count': 80,
      'thumbnails': [
        {'width': 32, 'relative_path': '.thumbs/a-32x32.png'},
        {'width': 300, 'relative_path': '.thumbs/a-300x300.png'},
      ],
    };
    server.listen((request) async {
      calls.add('${request.method} ${Uri.decodeFull('${request.uri}')}');
      final path = request.uri.path;
      if (path.endsWith('.png')) {
        request.response.add([1, 2, 3]);
        return request.response.close();
      }
      request.response.write(
        jsonEncode({
          'result': switch (path) {
            '/server/files/list' => [
              {'path': 'vieux.gcode', 'modified': 1, 'size': 10},
              {'path': 'pièces/a.gcode', 'modified': 2, 'size': 20},
            ],
            '/server/files/metadata' => request.uri.queryParameters['filename'] == 'vieux.gcode' ? <String, Object>{} : facts,
            '/server/files/directory' => {
              'disk_usage': {'free': 77},
            },
            _ => {
              'status': {
                'print_stats': {'state': 'error', 'message': 'Move out of range'},
                'fan': {'speed': .5},
                'toolhead': {
                  'homed_axes': 'xyz',
                  'position': [1, 2, 3, 0],
                },
              },
            },
          },
        }),
      );
      await request.response.close();
    });
    final link = Moonraker(host: '127.0.0.1', port: server.port);
    final s = await link.status();
    expect(s.state, PrinterState.error);
    expect(s.problems.single, contains('Move out of range'));
    expect(s.fans, {PrinterFan.part: 50});
    expect(s.position, {MotionAxis.x: 1, MotionAxis.y: 2, MotionAxis.z: 3});
    expect(s.homed, MotionAxis.values.toSet());
    calls.clear();
    await link.heat(nozzle: 400, bed: 60);
    await link.setFan(PrinterFan.part, 100);
    await link.home();
    await link.move(MotionAxis.z, .1);
    await link.stopAtOnce();
    expect(calls, [
      'POST /printer/gcode/script?script=M104+S300\nM140+S60',
      'POST /printer/gcode/script?script=M106+S255',
      'POST /printer/gcode/script?script=G28',
      'POST /printer/gcode/script?script=SAVE_GCODE_STATE+NAME=lamelle\nG91\nG1+Z0.1+F600\nRESTORE_GCODE_STATE+NAME=lamelle',
      'POST /printer/emergency_stop',
    ]);
    final files = await link.files();
    expect(files.map((f) => (f.name, f.time, f.grams, f.layers, f.bytes)), [
      ('pièces/a.gcode', const Duration(hours: 1), 12.5, 80, 20),
      ('vieux.gcode', null, null, null, 10),
    ]);
    calls.clear();
    expect(await link.picture(files.first), [1, 2, 3]);
    expect(await link.picture(files.last), null);
    await link.delete(files.first);
    expect(await link.freeSpace(), 77);
    expect(calls, [
      'GET /server/files/gcodes/pièces/.thumbs/a-300x300.png',
      'DELETE /server/files/gcodes/pièces/a.gcode',
      'GET /server/files/directory?path=gcodes',
    ]);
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
