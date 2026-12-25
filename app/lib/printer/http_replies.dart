import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'link.dart';

/// Answers read one after the other on a kept connection.
class HttpReplies {
  HttpReplies(Socket socket) {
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
