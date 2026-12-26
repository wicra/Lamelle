import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

typedef MqttMessage = ({String topic, String payload});

/// The part of MQTT 3.1.1 that the printer uses: QoS 0 both ways.
class MqttConnection {
  MqttConnection._(this._socket);

  static Future<MqttConnection> open(
    String host, {
    required int port,
    required String clientId,
    required String user,
    required String password,
    required Duration timeout,
  }) async {
    final socket = await Socket.connect(host, port, timeout: timeout);
    // Errors while writing are also reported by the reading side.
    socket.done.ignore();
    final connection = MqttConnection._(socket);
    socket.setOption(SocketOption.tcpNoDelay, true);
    socket.listen(connection._received, onError: (_) => connection._ended(), onDone: connection._ended, cancelOnError: true);
    connection._send(0x10, [
      ..._text('MQTT'),
      4, // protocol 3.1.1
      0xC2, // user, password, clean session
      0, _keepAlive,
      ..._text(clientId),
      ..._text(user),
      ..._text(password),
    ]);
    final int code;
    try {
      code = await connection._connected.future.timeout(timeout);
    } catch (_) {
      await connection.close();
      rethrow;
    }
    if (code != 0) {
      await connection.close();
      throw MqttRefused(code);
    }
    connection._ping = Timer.periodic(const Duration(seconds: _keepAlive ~/ 2), (_) => connection._send(0xC0, const []));
    return connection;
  }

  static const _keepAlive = 30;

  final Socket _socket;
  final _connected = Completer<int>();
  final _messages = StreamController<MqttMessage>.broadcast();
  final _subscribed = <int, Completer<void>>{};
  var _buffer = Uint8List(0);
  Timer? _ping;
  int _packet = 0;
  bool isOpen = true, _over = false;

  Stream<MqttMessage> get messages => _messages.stream;

  static List<int> _text(String text) {
    final bytes = utf8.encode(text);
    return [bytes.length >> 8, bytes.length & 0xFF, ...bytes];
  }

  void _send(int head, List<int> body) {
    if (!isOpen) return;
    final length = <int>[];
    var rest = body.length;
    do {
      final digit = rest & 0x7F;
      rest >>= 7;
      length.add(rest > 0 ? digit | 0x80 : digit);
    } while (rest > 0);
    _socket.add([head, ...length, ...body]);
  }

  Future<void> subscribe(List<String> topics, Duration timeout) {
    final id = ++_packet & 0xFFFF;
    final done = _subscribed[id] = Completer<void>();
    _send(0x82, [
      id >> 8,
      id & 0xFF,
      for (final topic in topics) ...[..._text(topic), 0],
    ]);
    return done.future.timeout(timeout);
  }

  void publish(String topic, String payload) => _send(0x30, [..._text(topic), ...utf8.encode(payload)]);

  void _received(Uint8List data) {
    _buffer = Uint8List.fromList([..._buffer, ...data]);
    while (_buffer.length >= 2) {
      var length = 0, shift = 0, at = 1;
      while (true) {
        if (at >= _buffer.length) return; // more to come
        final digit = _buffer[at++];
        length |= (digit & 0x7F) << shift;
        shift += 7;
        if (digit & 0x80 == 0) break;
        if (shift > 21) return _ended();
      }
      if (_buffer.length < at + length) return;
      final head = _buffer[0];
      final body = Uint8List.sublistView(_buffer, at, at + length);
      _handle(head, body);
      _buffer = _buffer.sublist(at + length);
    }
  }

  void _handle(int head, Uint8List body) {
    switch (head >> 4) {
      case 2:
        if (!_connected.isCompleted) _connected.complete(body.length > 1 ? body[1] : 255);
      case 3:
        final size = (body[0] << 8) | body[1];
        final qos = (head >> 1) & 3;
        _messages.add((
          topic: utf8.decode(body.sublist(2, 2 + size), allowMalformed: true),
          payload: utf8.decode(body.sublist(2 + size + (qos > 0 ? 2 : 0)), allowMalformed: true),
        ));
      case 9:
        _subscribed.remove((body[0] << 8) | body[1])?.complete();
    }
  }

  void _ended() {
    if (_over) return;
    _over = true;
    isOpen = false;
    _ping?.cancel();
    if (!_connected.isCompleted) _connected.completeError(const SocketException('Connection closed'));
    for (final waiting in _subscribed.values) {
      waiting.completeError(const SocketException('Connection closed'));
    }
    _subscribed.clear();
    _messages.close();
    _socket.destroy();
  }

  Future<void> close() async {
    if (!isOpen) return;
    _send(0xE0, const []);
    isOpen = false; // nothing more can be added to a socket during its flush
    try {
      await _socket.flush().timeout(const Duration(seconds: 1));
    } catch (_) {}
    _ended();
  }
}

class MqttRefused implements Exception {
  const MqttRefused(this.code);

  /// 4 and 5: wrong user or password.
  final int code;
}
