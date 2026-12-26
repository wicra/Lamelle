import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/printer/home_assistant.dart';
import 'package:slicer_mobile/printer/http_replies.dart';
import 'package:slicer_mobile/printer/link.dart';
import 'package:slicer_mobile/printer/moonraker.dart';

/// What a network may do to the answers of a printer: cut them in pieces, stop in the middle, say something else.
void main() {
  /// A server that answers each piece it receives with what [answer] writes.
  Future<ServerSocket> server(Future<void> Function(Socket) answer) async {
    final server = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(server.close);
    server.listen((socket) {
      addTearDown(socket.destroy);
      socket.done.catchError((_) {});
      socket.listen((_) => unawaited(answer(socket)), onError: (_) {});
    });
    return server;
  }

  Future<HttpReplies> replies(Future<void> Function(Socket) answer) async {
    final socket = await Socket.connect('127.0.0.1', (await server(answer)).port);
    addTearDown(socket.destroy);
    final replies = HttpReplies(socket);
    socket.write('?');
    return replies;
  }

  Future<void> inPieces(Socket to, String text, int size) async {
    for (var i = 0; i < text.length; i += size) {
      to.write(text.substring(i, i + size > text.length ? text.length : i + size));
      await to.flush();
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  test('an answer is read however it is cut, and the next one is not lost', () async {
    for (final size in [1, 3, 7, 1000]) {
      final read = await replies(
        (to) => inPieces(
          to,
          'HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\n{"cod\r\nA;x=1\r\ne":"00000"\r\n1\r\n}\r\n0\r\n\r\n'
          'HTTP/1.1 413 No\r\nContent-Length: 3\r\n\r\nbig',
          size,
        ),
      );
      expect(await read.next, (200, '{"code":"00000"}'));
      expect(await read.next, (413, 'big'));
    }
  });

  test('without a length, an answer ends with the connection', () async {
    final read = await replies((to) async {
      to.write('HTTP/1.0 200 OK\r\n\r\nall of it');
      await to.close();
    });
    expect(await read.next, (200, 'all of it'));
    await expectLater(read.next, throwsA(isA<NetworkCut>()));
  });

  test('half an answer is a cut', () async {
    final read = await replies((to) async {
      to.write('HTTP/1.1 200 OK\r\nContent-Length: 50\r\n\r\nhalf');
      await to.close();
    });
    await expectLater(read.next, throwsA(isA<NetworkCut>()));
  });

  test('a network that falls silent while a file leaves is noticed', () async {
    final server = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(server.close);
    var calls = 0;
    server.listen((socket) {
      calls++;
      addTearDown(socket.destroy);
      socket.done.catchError((_) {});
      socket.listen((_) {}, onError: (_) {}).pause(); // what is sent is not read
    });
    final file = File('${Directory.systemTemp.createTempSync('slicer').path}/a.gcode')..openSync(mode: FileMode.write).truncateSync(40 << 20);
    addTearDown(() => file.parent.deleteSync(recursive: true));
    final parts = <double?>[];
    final link = Moonraker(host: '127.0.0.1', port: server.port, timeout: const Duration(milliseconds: 100));
    await expectLater(link.upload(file, 'a.gcode', parts.add), throwsA(isA<NetworkCut>()));
    expect(calls, 4, reason: 'it is sent again before giving up');
    expect(parts, isNot(contains(1.0)));

    final home = HomeAssistant(
      Uri.parse('http://127.0.0.1:${server.port}'),
      const HomeAssistantAccess(token: 'long', longLived: true),
      timeout: const Duration(milliseconds: 100),
    );
    addTearDown(home.close);
    await expectLater(home.sendFile(file, 'a.gcode', (_) {}), throwsA(isA<NetworkCut>()));
  });

  group('Klipper', () {
    Future<Moonraker> printer(Future<void> Function(Socket) answer) async =>
        Moonraker(host: '127.0.0.1', port: (await server(answer)).port, timeout: const Duration(milliseconds: 300));

    test('silent in the middle of an answer, it is not waited for without end', () async {
      final link = await printer((to) async => to.write('HTTP/1.1 200 OK\r\nContent-Length: 500\r\n\r\n{"result":'));
      await expectLater(link.status(), throwsA(isA<PrinterException>()));
      final file = File('${Directory.systemTemp.createTempSync('slicer').path}/a.gcode')..writeAsStringSync('G28\n');
      addTearDown(() => file.parent.deleteSync(recursive: true));
      await expectLater(link.upload(file, 'a.gcode', (_) {}), throwsA(isA<PrinterException>()));
    });

    test('a refusal is told, with its reason when there is one', () async {
      Future<Moonraker> saying(String body) => printer((to) async => to.write('HTTP/1.1 400 Bad\r\nContent-Length: ${body.length}\r\n\r\n$body'));
      Matcher refused(String why) => throwsA(isA<PrinterException>().having((e) => e.message, 'message', 'L’imprimante a refusé la demande ($why).'));
      await expectLater((await saying('{"error":{"message":"Must home axis first"}}')).pause(), refused('Must home axis first'));
      await expectLater((await saying('<html>')).resume(), refused('HTTP 400'));
    });

    test('an answer that is not text, or not the one expected, breaks nothing', () async {
      final link = await printer((to) async {
        to.write('HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\n');
        to.add([0xff, 0xfe, 0x80, 0x22]);
      });
      expect((await link.status()).state, PrinterState.busy);
      expect(await link.files(), isEmpty);
    });
  });
}
