import 'dart:convert';
import 'dart:io';

typedef Json = Map<String, dynamic>;

/// A small picture of a printer, sent as cameras do: cut anywhere.
Future<void> showPictures(HttpResponse response) async {
  final picture = base64Decode(
    '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABQODxIPDRQSEBIXFRQYHjIhHhwcHj0sLiQySUBMS0dARkVQWnNiUFVtVkVGZIhlbXd7gYKBTmCNl4x9lnN+gXz/'
    '2wBDARUXFx4aHjshITt8U0ZTfHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHx8fHz/wAARCAAkAEADASIAAhEBAxEB/8QA'
    'GQABAAMBAQAAAAAAAAAAAAAAAAQFBgID/8QALhAAAQIFAQQJBQAAAAAAAAAAAAERAgMEEhMUBWFjohUhIzFBUXGh4TRCc4Gx/8QAGAEBAAMBAAAAAAAAAAAA'
    'AAAAAAEDBAL/xAAbEQACAgMBAAAAAAAAAAAAAAAAAgEDBBIyEf/aAAwDAQACEQMRAD8AzAAOiATdl0HSNTFJy47YFie1/FE895CL6l2dPo5izKersjVLVXEi'
    '9X7XcVvYqdFiVs/MELa2yujMXbZcj/azM2/eVxoKuhqa2zU1l9j29kiM/p6FFOl4p0ct3siWF/NglivzIetk6g4ABYVgHcmXlmpA7P4krQcXl+QCEa8zug4v'
    'L8lvreH7mXIrZ/NYNWPYqe7SSzLVn1k/8kX9L7W8P3KudR5Z0czI18SxM3c5FFbJM7QTkWo8RrJXgm6Di8vyR6iThjSG650fuY1mQ8gAAAAAAAAAAAf/2Q==',
  );
  response
    ..headers.set('content-type', 'multipart/x-mixed-replace; boundary=--frame_boundary')
    ..bufferOutput = false;
  try {
    for (var i = 0; i < 400; i++) {
      response.write('--frame_boundary\r\nContent-Type: image/jpeg\r\nContent-Length: ${picture.length}\r\n\r\n');
      response.add(picture.sublist(0, 40));
      await response.flush();
      response.add(picture.sublist(40));
      response.write('\r\n');
      await response.flush();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await response.close();
  } on Exception catch (_) {
    // The app no longer looks.
  }
}

/// A stand-in Home Assistant with the Elegoo integration. Its answers are those of a real one (2026.2, integration 2.17).
class FakeHomeAssistant {
  late HttpServer _server;
  String get url => 'http://127.0.0.1:${_server.port}';

  bool mfa = false;

  /// What the integration answers to `start_print`.
  Json startReply = {'success': true, 'message': 'Print started'};
  final calls = <Json>[];
  final files = <String, ({String name, int size})>{};
  final revoked = <String>[];
  final _sockets = <WebSocket, int>{};

  /// Value of each entity, by the end of its unique number.
  final values = <String, String>{
    'sensor.current_status': 'idle',
    'sensor.print_status': 'idle',
    'sensor.percent_complete': 'unknown',
    'sensor.filename': 'unknown',
    'sensor.current_layer': '0',
    'sensor.total_layers': '0',
    'sensor.ticks_remaining': '0.0',
    'sensor.nozzle_temp': '27.9',
    'sensor.bed_temp': '26.1',
    'sensor.a1_color': '#000000',
    'sensor.a1_name': 'PLA',
    'sensor.a1_attributes': 'PLA',
    'sensor.a2_color': '#FFFFFF',
    'sensor.a2_name': 'PLA Silk',
    'sensor.a2_attributes': 'PLA',
    'sensor.a3_color': 'unknown',
    'sensor.a3_name': 'unknown',
    'sensor.a3_attributes': 'unknown',
    'sensor.a4_color': '#D2C5A3',
    'sensor.a4_name': 'PETG',
    'sensor.a4_attributes': 'PETG',
    'number.target_nozzle_temp': '0',
    'number.target_bed_temp': '0',
    'button.pause_print': 'unknown',
    'button.resume_print': 'unavailable',
    'button.stop_print': 'unknown',
    'binary_sensor.ams_connected': 'on',
    'light.second_light': 'off',
    'select.print_speed': 'Balanced',
    'camera.chamber_camera': 'idle',
  };

  // The names shown to the user are translated: they tell nothing.
  static String entity(String key) => '${key.split('.').first}.salon_${key.split('.').last.split('').reversed.join()}';
  static Json _attributes(String key) => key == 'sensor.ticks_remaining' ? {'unit_of_measurement': 'min'} : {};

  Future<void> open() async {
    _server = await HttpServer.bind('127.0.0.1', 0)
      ..listen((request) async {
        try {
          await _answer(request);
        } on Exception catch (_) {
          // The app left.
        }
      });
  }

  Future<void> close() => _server.close(force: true);

  /// Changes a value, and tells it as Home Assistant does: only the difference.
  void change(Map<String, String> news) {
    values.addAll(news);
    for (final MapEntry(key: socket, value: id) in _sockets.entries) {
      _send(socket, {
        'id': id,
        'type': 'event',
        'event': {
          'c': {
            for (final MapEntry(:key, :value) in news.entries)
              entity(key): {
                '+': {'s': value, 'lc': 1.0},
              },
          },
        },
      });
    }
  }

  void drop() {
    for (final socket in [..._sockets.keys]) {
      socket.close();
    }
    _sockets.clear();
  }

  static void _send(WebSocket socket, Object message) => socket.add(jsonEncode(message));

  Future<void> _answer(HttpRequest request) async {
    final path = request.uri.path;
    void reply(Object json, [int status = 200]) {
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(json))
        ..close();
    }

    if (path == '/api/camera_proxy_stream/${entity('camera.chamber_camera')}') {
      if (request.headers.value('authorization') != 'Bearer access') return reply({}, 401);
      return showPictures(request.response);
    }
    if (path == '/api/websocket') return _talk(await WebSocketTransformer.upgrade(request));
    if (path == '/api/file_upload') {
      if (request.headers.value('authorization') != 'Bearer access') return reply({}, 401);
      final body = latin1.decode(await request.expand((b) => b).toList());
      final end = body.indexOf('\r\n\r\n') + 4;
      final id = 'file${files.length}';
      files[id] = (name: RegExp('filename="([^"]*)"').firstMatch(body)![1]!, size: body.lastIndexOf('\r\n--') - end);
      return reply({'file_id': id});
    }
    final text = await utf8.decodeStream(request);
    if (path == '/auth/providers') {
      return reply({
        'providers': [
          {'name': 'Home Assistant Local', 'id': null, 'type': 'homeassistant'},
        ],
        'preselect_remember_me': true,
      });
    }
    if (path == '/auth/revoke') {
      revoked.add(Uri.splitQueryString(text)['token']!);
      return reply({});
    }
    if (path == '/auth/token') {
      final form = Uri.splitQueryString(text);
      if (form['client_id'] != '$url/') return reply({'error': 'invalid_request'}, 400);
      if (form['code'] == 'code') return reply({'access_token': 'access', 'token_type': 'Bearer', 'refresh_token': 'refresh', 'expires_in': 1800});
      if (form['refresh_token'] == 'refresh' && !revoked.contains('refresh')) {
        return reply({'access_token': 'access', 'token_type': 'Bearer', 'expires_in': 1800});
      }
      return reply({'error': 'invalid_grant'}, 400);
    }
    final json = jsonDecode(text) as Json;
    Json form(String step, [String? error]) => {
      'type': 'form',
      'flow_id': 'flow',
      'step_id': step,
      'errors': error == null ? <String, String>{} : {'base': error},
    };
    if (path == '/auth/login_flow') return reply(form('init'));
    if (path == '/auth/login_flow/flow') {
      final done = {'type': 'create_entry', 'flow_id': 'flow', 'result': 'code'};
      if (json['code'] != null) return reply(json['code'] == '123456' ? done : form('mfa', 'invalid_code'));
      if (json['password'] != 'secret') return reply(form('init', 'invalid_auth'));
      return reply(mfa ? form('mfa') : done);
    }
    return reply({}, 404);
  }

  void _talk(WebSocket socket) {
    _send(socket, {'type': 'auth_required', 'ha_version': '2026.2.3'});
    socket.listen((data) {
      final message = jsonDecode(data as String) as Json;
      final id = message['id'];
      void result(Object? value) => _send(socket, {'id': id, 'type': 'result', 'success': true, 'result': value});
      switch (message['type']) {
        case 'auth':
          final token = message['access_token'];
          final good = token == 'long' || (token == 'access' && !revoked.contains('refresh'));
          _send(socket, {'type': good ? 'auth_ok' : 'auth_invalid'});
          if (!good) socket.close();
        case 'config/entity_registry/list':
          result([
            {'entity_id': 'light.cuisine', 'platform': 'hue', 'config_entry_id': 'other', 'unique_id': 'x_current_status', 'device_id': 'd0'},
            for (final key in values.keys)
              {
                'entity_id': entity(key),
                'platform': 'elegoo_printer',
                'config_entry_id': 'entry1',
                'unique_id': 'centauri_2_${key.split('.').last}',
                'device_id': 'd1',
              },
          ]);
        case 'config/device_registry/list':
          result([
            {'id': 'd0', 'name': 'Lampe', 'name_by_user': null},
            {'id': 'd1', 'name': 'Centauri 2', 'name_by_user': null},
          ]);
        case 'subscribe_entities':
          result(null);
          final wanted = (message['entity_ids'] as List).cast<String>();
          _send(socket, {
            'id': id,
            'type': 'event',
            'event': {
              'a': {
                for (final MapEntry(:key, :value) in values.entries)
                  if (wanted.contains(entity(key))) entity(key): {'s': value, 'a': _attributes(key), 'c': 'x', 'lc': 1.0},
              },
            },
          });
          _sockets[socket] = id as int;
        case 'call_service':
          calls.add(message);
          final data = message['service_data'] as Json;
          if (message['domain'] == 'button') return result({'context': <String, dynamic>{}});
          if (message['domain'] == 'light' || message['domain'] == 'select') {
            result({'context': <String, dynamic>{}});
            return change({
              if (message['domain'] == 'light')
                'light.second_light': message['service'] == 'turn_on' ? 'on' : 'off'
              else
                'select.print_speed': '${data['option']}',
            });
          }
          final response = switch (message['service']) {
            'upload_gcode' when files.containsKey(data['file']) => {'success': true, 'message': 'Uploaded', 'filename': files[data['file']]!.name},
            'start_print' => startReply,
            _ => {'success': false, 'error': 'Uploaded file not available'},
          };
          result({'context': <String, dynamic>{}, 'response': response});
        default:
          _send(socket, {
            'id': id,
            'type': 'result',
            'success': false,
            'error': {'code': 'unknown_command', 'message': 'Unknown command.'},
          });
      }
    }, onDone: () => _sockets.remove(socket));
  }
}
