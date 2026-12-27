import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/printer/control.dart';
import 'package:slicer_mobile/printer/home_assistant.dart';
import 'package:slicer_mobile/printer/link.dart';

import 'fake_home_assistant.dart';

Matcher refused(String text) => throwsA(isA<PrinterException>().having((e) => e.message, 'message', contains(text)));

class _Trusting extends HttpOverrides {
  _Trusting(this.context);
  final SecurityContext context;
  @override
  HttpClient createHttpClient(SecurityContext? _) => super.createHttpClient(context);
}

void main() {
  late FakeHomeAssistant fake;
  late Uri url;
  late HomeAssistant server;
  late HomeAssistantPrinter link;
  late Directory folder;
  Future<String?> noCode() async => fail('No code was needed');

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('ha');
    fake = FakeHomeAssistant();
    await fake.open();
    url = Uri.parse(fake.url);
    server = HomeAssistant(url, const HomeAssistantAccess(token: 'refresh'), timeout: const Duration(seconds: 2));
    link = HomeAssistantPrinter(server: server, entry: 'entry1');
  });
  tearDown(() async {
    await server.close();
    await fake.close();
    folder.deleteSync(recursive: true);
  });

  test('finds the server from what the user types', () async {
    expect(await HomeAssistant.find(' 127.0.0.1:${url.port}/lovelace/0 '), url);
    expect(await HomeAssistant.find('${fake.url}/'), url);
    await expectLater(HomeAssistant.find(''), refused('Indiquez'));
    await expectLater(HomeAssistant.find('127.0.0.1:1'), refused('ne répond pas'));
    final other = await HttpServer.bind('127.0.0.1', 0)
      ..listen(
        (r) => r.response
          ..write('hello')
          ..close(),
      );
    await expectLater(HomeAssistant.find('127.0.0.1:${other.port}'), refused('pas Home Assistant'));
    await other.close(force: true);
  });

  test('follows a redirection, but never to an address without encryption', () async {
    var target = '';
    Future<void> redirect(HttpRequest r) => r.response.redirect(Uri.parse('$target/auth/providers'));
    final plain = await HttpServer.bind('127.0.0.1', 0)
      ..listen(redirect);
    target = fake.url;
    expect(await HomeAssistant.find('http://127.0.0.1:${plain.port}'), url);
    await plain.close(force: true);

    final made = await Process.run('openssl', [
      ...'req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=localhost -addext subjectAltName=DNS:localhost'.split(' '),
      ...['-keyout', '${folder.path}/key.pem', '-out', '${folder.path}/cert.pem'],
    ]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    final keys = SecurityContext()
      ..useCertificateChain('${folder.path}/cert.pem')
      ..usePrivateKey('${folder.path}/key.pem');
    final safe = await HttpServer.bindSecure('localhost', 0, keys)
      ..listen(redirect);
    await expectLater(HomeAssistant.find('https://localhost:${safe.port}'), refused('pas sûre'), reason: 'nobody vouches for this certificate');
    final trusting = SecurityContext()..setTrustedCertificates('${folder.path}/cert.pem');
    await HttpOverrides.runWithHttpOverrides(() async {
      await expectLater(HomeAssistant.find('https://localhost:${safe.port}'), refused('pas sûre'), reason: 'it leads to http');
    }, _Trusting(trusting));
    await safe.close(force: true);
  });

  test('knows a home address, where encryption is unusual', () {
    for (final host in ['homeassistant.local', 'homeassistant', '192.168.1.4', '10.0.0.2', '172.20.1.1', '100.100.1.1', '127.0.0.1', 'fd00::1']) {
      expect(HomeAssistant.isLocal(host), isTrue, reason: host);
    }
    for (final host in ['maison.exemple.fr', '172.40.1.1', '8.8.8.8', '2001:db8::1']) {
      expect(HomeAssistant.isLocal(host), isFalse, reason: host);
    }
  });

  test('signs in, also with a code, and signs out', () async {
    await expectLater(HomeAssistant.signIn(url, 'moi', 'faux', noCode), refused('refusé'));
    expect((await HomeAssistant.signIn(url, 'moi', 'secret', noCode)).token, 'refresh');
    fake.mfa = true;
    final codes = ['000000', '123 456'];
    expect((await HomeAssistant.signIn(url, 'moi', 'secret', () async => codes.removeAt(0))).token, 'refresh');
    expect(codes, isEmpty, reason: 'a wrong code is asked again');
    await expectLater(HomeAssistant.signIn(url, 'moi', 'secret', () async => null), refused('annulée'));
    expect(await server.printers(), [(entry: 'entry1', name: 'Centauri 2')]);
    await server.signOut();
    expect(fake.revoked, ['refresh']);
    await server.close();
    await expectLater(HomeAssistant(url, const HomeAssistantAccess(token: 'refresh')).printers(), refused('Reconnectez-vous'));
  });

  test('a token made by the user is used as it is, and never revoked', () async {
    final mine = HomeAssistant(url, const HomeAssistantAccess(token: 'long', longLived: true));
    expect(await mine.printers(), hasLength(1));
    await mine.signOut();
    expect(fake.revoked, isEmpty);
    await mine.close();
    final wrong = HomeAssistant(url, const HomeAssistantAccess(token: 'other', longLived: true));
    await expectLater(wrong.printers(), refused('Reconnectez-vous'));
  });

  test('follows the printer', () async {
    expect((await link.status()).state, PrinterState.idle);
    fake.change({
      'sensor.current_status': 'printing',
      'sensor.print_status': 'printing',
      'sensor.percent_complete': '68.0',
      'sensor.filename': 'vase.gcode',
      'sensor.current_layer': '737',
      'sensor.total_layers': '1105',
      'sensor.ticks_remaining': '184.5',
      'number.target_nozzle_temp': '210',
    });
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final s = await link.status();
    expect((s.state, s.progress, s.file, s.layer, s.totalLayers), (PrinterState.printing, 68, 'vase.gcode', 737, 1105));
    expect((s.remaining, s.nozzle, s.nozzleTarget, s.bed), (const Duration(hours: 3, minutes: 4, seconds: 30), 27.9, 210, 26.1));
    for (final (machine, job, state) in [
      ('printing', 'paused', PrinterState.paused),
      ('leveling', 'printing', PrinterState.busy),
      ('stopped', 'stopped', PrinterState.error),
    ]) {
      fake.change({'sensor.current_status': machine, 'sensor.print_status': job});
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect((await link.status()).state, state);
    }
    fake.change({'sensor.current_status': 'unavailable'});
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await expectLater(link.status(), refused('allumée'));
  });

  test('comes back after a cut', () async {
    await link.status();
    fake
      ..drop()
      ..values['sensor.current_status'] = 'printing';
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((await link.status()).state, PrinterState.printing);
    await link.close();
    expect((await link.status()).state, PrinterState.printing, reason: 'the app was in the background');
  });

  test('tells what the filament changer holds', () async {
    final changer = await link.changer();
    expect((changer.loaded, changer.refill), (1, null));
    expect(changer.trays.map((t) => (t.name, t.type, t.color)), [
      ('PLA', 'PLA', '#000000'),
      ('PLA Silk', 'PLA', '#FFFFFF'),
      ('', '', ''),
      ('PETG', 'PETG', '#D2C5A3'),
    ]);
    fake.change({'binary_sensor.ams_connected': 'off'});
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect((await link.changer()).trays, isEmpty);
  });

  test('sends a file, then starts it with the chosen trays', () async {
    final file = File('${folder.path}/x.gcode')..writeAsStringSync('G1 X1\n' * 50000);
    final parts = <double?>[];
    await sendToPrinter(
      link,
      file,
      'vase.gcode',
      start: const PrintOptions(levelBed: false, trays: {0: 3, 1: 0}),
      progress: parts.add,
    );
    expect(fake.files['file0'], (name: 'vase.gcode', size: 300000));
    expect((parts[parts.length - 2], parts.last), (1.0, null));
    expect(fake.calls.map((c) => (c['service'], c['service_data'], c['return_response'])).map((c) => '$c'), [
      '(upload_gcode, {entry_id: entry1, file: file0}, true)',
      '(start_print, {entry_id: entry1, filename: vase.gcode, bed_leveling: false, tool_map: [{t: 0, tray: 3}, {t: 1, tray: 0}]}, true)',
    ]);
  });

  test('explains what went wrong', () async {
    final file = File('${folder.path}/x.gcode')..writeAsStringSync('G1 X1\n');
    fake.startReply = {'success': false, 'error': 'Printer is busy (error_code 1009)'};
    await expectLater(link.start('x.gcode', const PrintOptions()), refused('occupée'));
    fake.startReply = {'success': false, 'error': 'Printer refused the job (error_code 1003)'};
    await expectLater(link.start('x.gcode', const PrintOptions()), refused('1003'));
    await expectLater(HomeAssistantPrinter(server: server, entry: 'gone').status(), refused('n’est plus'));
    fake.change({'sensor.current_status': 'printing'});
    await expectLater(sendToPrinter(link, file, 'x.gcode', start: const PrintOptions(), progress: (_) {}), refused('occupée'));
    expect(fake.files, isEmpty, reason: 'nothing is sent to a printer that works');
    final big = File('${folder.path}/big.gcode')..openSync(mode: FileMode.write).truncateSync(HomeAssistant.maxFile);
    await expectLater(link.upload(big, 'big.gcode', (_) {}), refused('100 Mo'));
    await expectLater(link.upload(File('${folder.path}/empty.gcode')..createSync(), 'e.gcode', (_) {}), refused('vide'));
  });

  test('lights up, changes pace, and shows the camera', () async {
    var s = await link.status();
    expect((s.light, s.speed, s.camera), (false, PrintSpeed.balanced, true));
    await link.setLight(true);
    await link.setSpeed(PrintSpeed.sport);
    s = await link.status();
    expect((s.light, s.speed), (true, PrintSpeed.sport));
    expect([for (final c in fake.calls) (c['domain'], c['service'])], [('light', 'turn_on'), ('select', 'select_option')]);
    final pictures = await link.camera().take(2).toList();
    expect(pictures.every((p) => p.first == 0xFF && p.last == 0xD9), true);
    // Without these entities, nothing is offered.
    fake.change({'light.second_light': 'unavailable', 'select.print_speed': 'unavailable', 'camera.chamber_camera': 'unavailable'});
    await Future<void>.delayed(const Duration(milliseconds: 30));
    s = await link.status();
    expect((s.light, s.speed, s.camera), (null, null, false));
    await expectLater(link.setLight(true), refused('en ce moment'));
  });

  test('controls the print, when the printer accepts it', () async {
    await link.pause();
    await link.stop();
    expect(fake.calls.map((c) => (c['service_data'] as Map)['entity_id']), [
      FakeHomeAssistant.entity('button.pause_print'),
      FakeHomeAssistant.entity('button.stop_print'),
    ]);
    await expectLater(link.resume(), refused('en ce moment'));
  });

  test('a pause that Home Assistant did not wait for is not a failure', () async {
    fake
      ..refused.add('press')
      ..change({'sensor.current_status': 'printing', 'sensor.print_status': 'pausing'});
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await link.pause();
    await expectLater(link.stop(), refused('Timeout'));
    final s = await link.status();
    expect((s.state, s.activity), (PrinterState.paused, 'Mise en pause'));
  });

  test('heats, blows, and tells what is wrong', () async {
    var s = await link.status();
    expect((s.chamber, s.activity), (31.0, null));
    expect(s.fans, {PrinterFan.part: 0, PrinterFan.side: 70});
    expect(s.problems, isEmpty);
    await link.heat(nozzle: 210, bed: 500);
    await link.setFan(PrinterFan.part, 40);
    s = await link.status();
    expect((s.nozzleTarget, s.bedTarget, s.fans[PrinterFan.part]), (210, 110, 40));
    await expectLater(link.setFan(PrinterFan.chamber, 10), refused('en ce moment'));
    fake.change({
      'sensor.current_status': 'printing',
      'sensor.print_status': 'preheating',
      'sensor.current_print_error_status_reason': 'filament_runout',
      'sensor.temp_of_box': '0.0',
    });
    await Future<void>.delayed(const Duration(milliseconds: 30));
    s = await link.status();
    expect((s.activity, s.chamber), ('Chauffe', null));
    expect(s.problems.single, contains('plus de filament'));
  });

  group('with an integration that does all that the screen does', () {
    setUp(() => fake.modernize());
    Iterable<Json> called(String service) => fake.calls.where((c) => c['service'] == service).map((c) => c['service_data'] as Json);

    test('says so, and an older one says that it does not', () async {
      await link.status();
      expect(link.ability<MotionControl>(), isNotNull);
      expect(link.ability<SpoolControl>(), isNotNull);
      expect(link.ability<HistoryControl>()!.forgets, isFalse);
      expect(link.options, contains(PrintOption.checkTrays));
      final old = FakeHomeAssistant();
      await old.open();
      final other = HomeAssistantPrinter(
        server: HomeAssistant(Uri.parse(old.url), const HomeAssistantAccess(token: 'long', longLived: true)),
        entry: 'entry1',
      );
      await other.status();
      for (final missing in [
        other.ability<MotionControl>(),
        other.ability<SpoolControl>(),
        other.ability<SpoolScale>(),
        other.ability<TrialControl>(),
        other.ability<CheckControl>(),
        other.ability<EmergencyControl>(),
        other.ability<HistoryControl>(),
      ]) {
        expect(missing, isNull);
      }
      expect(other.ability<HeatControl>(), isNotNull);
      expect(other.options, isNot(contains(PrintOption.checkTrays)));
      await other.close();
      await old.close();
    });

    test('tells why the printer waits, and what it is at', () async {
      fake.change({'sensor.current_status': 'printing', 'sensor.print_status': 'printing', 'sensor.stage': 'purging_filament'});
      var status = await link.status();
      expect(status.activity, 'Purge du filament précédent');
      expect(status.problems, isEmpty);
      expect(status.tellsWhy, isTrue);
      expect(status.position, {MotionAxis.x: 128, MotionAxis.y: 128, MotionAxis.z: 5});
      fake.change(
        {'sensor.print_status': 'paused', 'sensor.stage': 'paused', 'sensor.fault': 'filament_not_unloading'},
        also: {
          'sensor.fault': {
            'codes': [1251],
          },
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      status = await link.status();
      expect(status.state, PrinterState.paused);
      expect(status.codes, [1251]);
      expect(status.problems.single, contains('n’est pas ressortie de la tête'));
    });

    test('moves, loads and describes, or explains why not', () async {
      await link.home();
      await link.move(MotionAxis.z, -2.5);
      expect(called('move_axis').single, {'entry_id': 'entry1', 'axis': 'z', 'distance': -2.5});
      await link.load(3);
      await link.unload(3);
      expect([called('load_filament').single['tray'], called('unload_filament').single['tray']], [3, 3]);
      await link.describe(1, 'PLA-CF', '#af7832');
      expect(called('set_tray_filament').single, {'entry_id': 'entry1', 'tray': 1, 'filament': 'PLA-CF', 'color': '#AF7832'});
      await link.setRefill(true);
      expect((await link.changer()).refill, isTrue);
      await link.check(PrinterCheck.vibration);
      await link.stopAtOnce();
      expect(called('press').map((data) => data['entity_id']), [
        FakeHomeAssistant.entity('button.home_all'),
        FakeHomeAssistant.entity('button.calibrate_vibration'),
        FakeHomeAssistant.entity('button.emergency_stop'),
      ]);

      Future<String> refusal(Json reply) async {
        fake.moreReplies['move_axis'] = reply;
        try {
          await link.move(MotionAxis.x, 1);
        } on PrinterException catch (e) {
          return e.message;
        }
        return '';
      }

      expect(await refusal({'success': false, 'error': 'Home the axes first: the printer does not know where x is'}), contains('Prise d’origine'));
      expect(await refusal({'success': false, 'error': 'The printer refused (error_code 1010)', 'error_code': 1010}), 'L’imprimante n’imprime pas.');
    });

    test('counts the spools, and tries them', () async {
      var changer = await link.changer();
      expect(changer.trays.map((t) => t.grams), [640, null, null, 12]);
      expect(changer.trays.every((t) => t.counted), isTrue);
      expect(changer.trial, isNull);
      await link.setGrams(1, 512.5);
      expect((await link.changer()).trays[1].grams, 512.5);
      await link.tryChanger();
      fake.change(
        {'sensor.canvas_test': 'running'},
        also: {
          'sensor.canvas_test': {'a1': 'second_try', 'a2': 'loading', 'a3': 'empty', 'a4': 'waiting'},
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      changer = await link.changer();
      expect(changer.trial!.running, isTrue);
      expect(changer.trial!.trays.values, [TrayTrial.secondTry, TrayTrial.loading, TrayTrial.empty, TrayTrial.waiting]);
      fake.change(
        {'sensor.canvas_test': 'failed'},
        also: {
          'sensor.canvas_test': {'a2': 'filament_not_unloading', 'a4': 'motor_error'},
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      changer = await link.changer();
      expect(changer.trial!.trays.values, [TrayTrial.secondTry, TrayTrial.notOut, TrayTrial.empty, TrayTrial.fault]);
      expect(changer.trial!.passed, isFalse);
    });

    test('tells its files and its past, with pictures and videos', () async {
      final files = await link.files(), vase = files.first;
      expect((vase.name, vase.grams, vase.layers, vase.time), ('vase.gcode', 45.2, 320, const Duration(seconds: 11040)));
      expect(vase.weights, [30.2, 15]);
      expect(await link.picture(vase), hasLength(5000));
      expect(await link.picture(files.last), isNull);
      expect(await link.freeSpace(), 4200000000);
      await link.delete(vase);
      expect(called('delete_file').single['filename'], 'vase.gcode');

      final [past, cube] = await link.history();
      expect((past.outcome, past.film, past.spent), (PrintOutcome.done, FilmState.ready, const Duration(minutes: 184)));
      expect(past.uses, [(place: 0, grams: 30.2, color: '#000000'), (place: 3, grams: 15.0, color: '')]);
      expect((cube.file, cube.outcome, cube.film, cube.spent), ('cube.gcode', PrintOutcome.stopped, FilmState.pictures, null));
      await link.makeFilm(cube);
      expect(called('make_timelapse').single['task_id'], 'b');
      final film = File('${folder.path}/film.mp4'), parts = <double?>[];
      await link.fetchFilm(past, film, parts.add);
      expect(film.lengthSync(), 5000);
      expect(parts.last, 1);
      await expectLater(link.fetchFilm(cube, film, parts.add), throwsA(isA<PrinterException>()));
    });

    test('sends a file of any size in pieces, and a cut only costs one', () async {
      // Does not shrink, so that it takes several pieces.
      final random = Random(1), bytes = Uint8List.fromList([for (var i = 0; i < 5 * 1024 * 1024; i++) random.nextInt(256)]);
      final file = File('${folder.path}/big.gcode')..writeAsBytesSync(bytes);
      fake.cuts = 2;
      final parts = <double?>[];
      await link.upload(file, 'big.gcode', parts.add);
      expect(fake.files['pieces-1'], (name: 'big.gcode', size: bytes.length));
      expect(fake.pieces.length, 3);
      expect(parts.whereType<double>().last, 1);
      expect(called('upload_gcode').single['file'], 'pieces-1');
      await link.start('big.gcode', const PrintOptions(levelBed: false, film: true, checkTrays: true, trays: {0: 1}));
      expect(called('start_print').single, {
        'entry_id': 'entry1',
        'filename': 'big.gcode',
        'bed_leveling': false,
        'check_trays': true,
        'timelapse': true,
        'plate_side': 'A',
        'tool_map': [
          {'t': 0, 'tray': 1},
        ],
      });
    });
  });

  test('lists the files, prints one again, and deletes only what was asked', () async {
    Future<List<String>> names() async => [for (final f in await link.files()) f.name];
    expect(await names(), ['vase.gcode', 'récent.gcode', 'a[1]*.gcode']);
    await link.start('vase.gcode', const PrintOptions(tray: 2));
    expect('${fake.calls.last['service_data']}', '{entry_id: entry1, filename: vase.gcode, bed_leveling: true, tray: 2}');

    await link.delete(const PrinterFile(name: 'a[1]*.gcode'));
    expect([for (final c in fake.calls.skip(fake.calls.length - 2)) (c['service_data'] as Map)['dry_run']], [true, false]);
    expect((fake.calls.last['service_data'] as Map)['include'], ['a[[]1][*].gcode']);
    expect(await names(), ['vase.gcode', 'récent.gcode']);
    final before = fake.calls.length;
    await expectLater(link.delete(const PrinterFile(name: 'récent.gcode')), refused('plus d’un jour'));
    await expectLater(link.delete(const PrinterFile(name: 'autre.gcode')), refused('pas trouvé'));
    expect([for (final c in fake.calls.skip(before)) (c['service_data'] as Map)['dry_run']], [true, true], reason: 'nothing was deleted');
    expect(await link.picture(const PrinterFile(name: 'vase.gcode')), null);

    // An older integration has no such list.
    fake.values.remove('select.print_file');
    await expectLater(HomeAssistantPrinter(server: server, entry: 'entry1').files(), refused('HACS'));
  });
}
