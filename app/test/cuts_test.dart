import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/printer/centauri2.dart';
import 'package:slicer_mobile/printer/home_assistant.dart';
import 'package:slicer_mobile/printer/link.dart';
import 'package:slicer_mobile/printer/moonraker.dart';

import 'fake_centauri.dart';
import 'fake_home_assistant.dart';
import 'fake_klipper.dart';

/// What the network does to a phone that walks away from its router.
enum Trouble {
  /// Every connection breaks, and new ones are refused.
  cut,

  /// Connections look alive, but nothing arrives any more.
  deaf,

  /// They break, and the next ones work.
  blink,
}

/// Stands between the app and a printer.
class Router {
  Router(this.target);

  final int target;
  late final ServerSocket _server;
  final _pairs = <(Socket, Socket)>{};
  Trouble? trouble;

  int get port => _server.port;

  Future<void> open() async {
    _server = await ServerSocket.bind('127.0.0.1', 0);
    _server.listen((phone) async {
      phone.done.ignore();
      if (trouble == Trouble.cut) return phone.destroy();
      final Socket printer;
      try {
        printer = await Socket.connect('127.0.0.1', target);
      } on SocketException {
        return phone.destroy();
      }
      printer.done.ignore();
      final pair = (phone, printer);
      _pairs.add(pair);
      void end() {
        _pairs.remove(pair);
        phone.destroy();
        printer.destroy();
      }

      // What a deaf network swallowed never comes back: the connection is lost for good.
      var lost = false;
      void pass(Socket from, Socket to) => from.listen(
        (data) {
          if (trouble == Trouble.deaf) lost = true;
          if (!lost) to.add(data);
        },
        onError: (_) => end(),
        onDone: end,
      );
      pass(phone, printer);
      pass(printer, phone);
    });
  }

  void suffer(Trouble what) {
    trouble = what == Trouble.blink ? null : what;
    if (what == Trouble.deaf) return;
    for (final (phone, printer) in [..._pairs]) {
      phone.destroy();
      printer.destroy();
    }
    _pairs.clear();
  }

  Future<void> close() async {
    suffer(Trouble.cut);
    await _server.close();
  }
}

void main() {
  late Directory folder;
  late File file;
  late String digest;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('cuts');
    file = File('${folder.path}/a.gcode')..writeAsBytesSync([for (var i = 0; i < 5 * 1024 * 1024 + 77; i++) 32 + (i * i >> 7) % 90]);
    digest = md5.convert(file.readAsBytesSync()).toString();
  });
  tearDown(() => folder.deleteSync(recursive: true));

  /// Sends and starts again and again while the network fails at any moment. [state] tells the orders to print that the printer
  /// heard, and how many whole files it holds; [rest] makes it wait for work again.
  Future<void> walk({
    required List<Router> routers,
    required PrinterLink Function() connect,
    required ({int started, int whole}) Function() state,
    required void Function() rest,
    required int seeds,
  }) async {
    // How long a sending takes on this computer, so that the cuts fall in it. The first ones are slower.
    var window = 0;
    for (var i = 0; i < 3; i++) {
      final link = connect(), clock = Stopwatch()..start();
      rest();
      await sendToPrinter(link, file, 'a.gcode', start: const PrintOptions(), progress: (_) {});
      window = max(30, clock.elapsedMilliseconds);
      await link.close();
    }
    var cuts = 0;
    for (var seed = 0; seed < seeds; seed++) {
      final random = Random(seed);
      final link = connect();
      rest();
      final before = state();
      final trouble = Trouble.values[seed % 3];
      final after = Duration(milliseconds: random.nextInt(window)), length = Duration(milliseconds: 20 + random.nextInt(seed % 5 == 0 ? 2500 : 300));
      var sending = false, during = false;
      final failing = Timer(after, () {
        during = sending;
        for (final r in routers) {
          r.suffer(trouble);
        }
      });
      final back = Timer(after + length, () => [for (final r in routers) r.trouble = null]);
      PrinterException? error;
      try {
        await sendToPrinter(link, file, 'a.gcode', start: const PrintOptions(), progress: (_) => sending = true).timeout(const Duration(seconds: 20));
      } on PrinterException catch (e) {
        error = e;
      }
      failing.cancel();
      back.cancel();
      for (final r in routers) {
        r.trouble = null;
      }
      final now = state(), started = now.started - before.started;
      final what = 'seed $seed, $trouble after $after for $length: $error';
      expect(started, lessThanOrEqualTo(1), reason: 'printed twice! $what');
      if (error == null) expect(started, 1, reason: what);
      if (started == 1) expect(now.whole, greaterThan(before.whole), reason: 'printed what never arrived. $what');
      if (during) cuts++;
      // Nobody has to notice a short cut in the middle of a file. When it falls on the order to print, the app may not know, and says so.
      if (during && length.inMilliseconds < 350) expect(error == null || error.message.contains('au moment du lancement'), isTrue, reason: what);
      // The same link works again as soon as the network does.
      rest();
      await insist(link.status, timeout: link.timeout);
      await link.close();
    }
    expect(cuts, greaterThan(seeds / 4), reason: 'most of them come too early or too late, in $window ms');
  }

  const seeds = int.fromEnvironment('SEEDS', defaultValue: 18);

  test('Centauri 2: cuts anywhere', () async {
    final printer = FakeCentauri();
    await printer.open();
    final orders = Router(printer.mqtt.port), files = Router(printer.web.port);
    await orders.open();
    await files.open();
    int whole() {
      var count = 0, at = 0;
      for (final piece in printer.pieces) {
        final from = int.parse(RegExp(r'bytes (\d+)-').firstMatch(piece.range)![1]!);
        at = from == 0
            ? piece.body.length
            : from == at
            ? at + piece.body.length
            : -1;
        if (at == file.lengthSync() && piece.md5 == digest) count++;
      }
      return count;
    }

    await walk(
      routers: [orders, files],
      connect: () => Centauri2(
        host: '127.0.0.1',
        accessCode: 'secret',
        serial: 'SN1',
        mqttPort: orders.port,
        httpPort: files.port,
        timeout: const Duration(milliseconds: 400),
      ),
      state: () => (started: printer.commands.where((c) => c['method'] == 1020).length, whole: whole()),
      rest: () => printer.status = 1,
      seeds: seeds,
    );
    await orders.close();
    await files.close();
    await printer.close();
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('Klipper: cuts anywhere', () async {
    final printer = FakeKlipper();
    await printer.open();
    final router = Router(int.parse(printer.host.split(':').last));
    await router.open();
    await walk(
      routers: [router],
      connect: () => Moonraker(host: '127.0.0.1', port: router.port, timeout: const Duration(milliseconds: 400)),
      state: () =>
          (started: printer.calls.where((c) => c == '/printer/print/start').length, whole: printer.received.where((size) => size > file.lengthSync()).length),
      rest: () => printer.state = 'standby',
      seeds: seeds,
    );
    await router.close();
    await printer.close();
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('Home Assistant: cuts anywhere', () async {
    final fake = FakeHomeAssistant();
    await fake.open();
    final router = Router(Uri.parse(fake.url).port);
    await router.open();
    await walk(
      routers: [router],
      connect: () => HomeAssistantPrinter(
        server: HomeAssistant(
          Uri.parse('http://127.0.0.1:${router.port}'),
          const HomeAssistantAccess(token: 'long', longLived: true),
          timeout: const Duration(milliseconds: 400),
        ),
        entry: 'entry1',
      ),
      state: () =>
          (started: fake.calls.where((c) => c['service'] == 'start_print').length, whole: fake.files.values.where((f) => f.size == file.lengthSync()).length),
      rest: () {},
      seeds: seeds,
    );
    await router.close();
    await fake.close();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
