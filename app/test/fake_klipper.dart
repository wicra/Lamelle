import 'dart:convert';
import 'dart:io';

/// A printer with Klipper and Moonraker, one spool and no changer.
class FakeKlipper {
  late final HttpServer _server;
  String state = 'standby';
  double progress = 0;
  int layer = 0, layers = 100;
  String? file;
  final calls = <String>[];

  /// The bytes of each file it received.
  final received = <int>[];

  String get host => '127.0.0.1:${_server.port}';

  Future<void> open() async {
    _server = await HttpServer.bind('127.0.0.1', 0);
    _server.listen((request) async {
      final path = request.uri.path;
      if (request.method == 'POST') calls.add(path);
      final int size;
      try {
        size = await request.fold<int>(0, (all, piece) => all + piece.length);
      } on HttpException {
        return; // cut in the middle
      }
      if (path.endsWith('/upload')) received.add(size);
      if (path == '/printer/print/start') {
        file = request.uri.queryParameters['filename'];
        state = 'printing';
      }
      if (path == '/printer/print/pause') state = 'paused';
      if (path == '/printer/print/resume') state = 'printing';
      if (path == '/printer/print/cancel') state = 'cancelled';
      request.response.write(
        jsonEncode({
          'result': {
            'status': {
              'print_stats': {
                'state': state,
                'filename': file ?? '',
                'print_duration': 100,
                'info': {'current_layer': layer, 'total_layer': layers},
              },
              'virtual_sdcard': {'progress': progress},
              'extruder': {'temperature': 210, 'target': 215},
              'heater_bed': {'temperature': 60, 'target': 60},
            },
          },
        }),
      );
      await request.response.close();
    });
  }

  Future<void> close() => _server.close(force: true);
}
