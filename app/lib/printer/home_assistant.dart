import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'link.dart';
import 'mjpeg.dart';

typedef _Json = Map<String, dynamic>;

/// How the app proves who it is. It keeps the [refresh] token given by a sign-in, never the password; or a long-lived
/// token that the user made in Home Assistant.
class HomeAssistantAccess {
  const HomeAssistantAccess({required this.token, this.longLived = false});

  final String token;
  final bool longLived;
}

/// Asked during a sign-in when the account has two-step verification.
typedef AskCode = Future<String?> Function();

/// A Home Assistant server.
class HomeAssistant {
  HomeAssistant(this.url, this.access, {this.timeout = const Duration(seconds: 12)});

  /// Such as `https://maison.example.com`, without a slash at the end.
  final Uri url;
  final HomeAssistantAccess access;
  final Duration timeout;

  static const _unreachable = 'Home Assistant ne répond pas à cette adresse.';

  static HttpClient _client(Duration timeout) => HttpClient()..connectionTimeout = timeout;

  /// The web page of the server itself stands for the app: Home Assistant then needs nothing from the Internet to accept it.
  static String _clientId(Uri url) => '$url/';

  // ---- Address

  /// Turns what the user typed into an address that answers. Without http or https, a name of the Internet is only tried with
  /// https, so that a password never travels in clear without the user having asked for it.
  static Future<Uri> find(String typed, {Duration timeout = const Duration(seconds: 8)}) async {
    var text = typed.trim();
    final scheme = RegExp('^(https?)://', caseSensitive: false).firstMatch(text);
    if (scheme != null) text = text.substring(scheme.end);
    text = text.split(RegExp('[/?#]')).first;
    final parts = Uri.tryParse('http://$text');
    if (text.isEmpty || parts == null || parts.host.isEmpty) throw const PrinterException('Indiquez l’adresse de Home Assistant.');
    final local = isLocal(parts.host);
    final tries = [
      if (scheme != null)
        '${scheme[1]!.toLowerCase()}://$text'
      else if (local) ...[
        'http://$text${parts.hasPort ? '' : ':8123'}',
        if (parts.hasPort) 'https://$text',
      ] else
        'https://$text',
    ];
    // The most telling failure is the one to show.
    const failures = [
      _unreachable,
      'La connexion à ce serveur n’est pas sûre : son certificat n’est pas valable, ou il n’en utilise pas.',
      'Cette adresse répond, mais ce n’est pas Home Assistant.',
    ];
    var failure = 0;
    for (final base in tries) {
      final http = _client(timeout);
      try {
        final request = await http.getUrl(Uri.parse('$base/auth/providers')).timeout(timeout);
        final response = await request.close().timeout(timeout);
        final body = await utf8.decodeStream(response).timeout(timeout);
        final found = response.redirects.fold(request.uri, (from, r) => from.resolveUri(r.location));
        if (found.scheme != 'https' && request.uri.scheme == 'https') {
          failure = 1; // the password would travel in clear
          continue;
        }
        if (response.statusCode == 200 && (jsonDecode(body) as Map).containsKey('providers')) return found.replace(path: '').removeFragment();
        failure = 2;
      } on HandshakeException {
        failure = max(failure, 1);
      } on IOException {
        // Next one.
      } on TimeoutException {
        // Next one.
      } catch (_) {
        failure = 2; // not JSON, or not the one expected
      } finally {
        http.close(force: true);
      }
    }
    throw PrinterException(failures[failure]);
  }

  /// On the home network: an address without encryption is usual there.
  static bool isLocal(String host) {
    final address = InternetAddress.tryParse(host);
    if (address == null) return !host.contains('.') || RegExp(r'\.(local|lan|home|internal|home\.arpa)$', caseSensitive: false).hasMatch(host);
    if (address.isLoopback || address.isLinkLocal) return true;
    if (address.type == InternetAddressType.IPv6) return (address.rawAddress.first & 0xfe) == 0xfc;
    final [a, b, ...] = address.rawAddress;
    return a == 10 || (a == 172 && b >= 16 && b < 32) || (a == 192 && b == 168) || (a == 100 && b >= 64 && b < 128);
  }

  // ---- Sign-in

  static Future<_Json> _post(HttpClient http, Uri uri, Object body, Duration timeout, {bool form = false}) async {
    final request = await http.postUrl(uri).timeout(timeout);
    request.headers.contentType = form ? ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8') : ContentType.json;
    request.write(form ? Uri(queryParameters: (body as Map).cast<String, String>()).query : jsonEncode(body));
    final response = await request.close().timeout(timeout);
    final text = await utf8.decodeStream(response).timeout(timeout);
    if (response.statusCode == HttpStatus.forbidden && text.isEmpty) {
      throw const PrinterException('Home Assistant a bloqué cet appareil après trop d’essais.');
    }
    dynamic json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      json = null;
    }
    return {if (json is Map) ...json.cast<String, dynamic>(), 'status': response.statusCode};
  }

  /// Signs in like the web page does. The password is only sent to [url], and is not kept.
  static Future<HomeAssistantAccess> signIn(Uri url, String user, String password, AskCode askCode, {Duration timeout = const Duration(seconds: 12)}) async {
    final http = _client(timeout);
    final id = _clientId(url);
    try {
      var step = await _post(http, Uri.parse('$url/auth/login_flow'), {
        'client_id': id,
        'handler': ['homeassistant', null],
        'redirect_uri': id,
      }, timeout);
      var asked = false;
      while (step['type'] != 'create_entry') {
        final flow = step['flow_id'];
        if (step['type'] != 'form' || flow is! String) {
          throw PrinterException(
            step['status'] == 404
                ? 'Ce Home Assistant n’accepte pas de mot de passe. Utilisez un jeton.'
                : 'Home Assistant a refusé la connexion. Utilisez un jeton si votre compte ne peut se connecter que chez vous.',
          );
        }
        final errors = step['errors'];
        final error = errors is Map ? errors['base'] : null;
        if (error == 'invalid_auth') throw const PrinterException('Identifiant ou mot de passe refusé.');
        final Map<String, String> answer;
        if (step['step_id'] == 'init' && !asked) {
          answer = {'username': user, 'password': password};
          asked = true;
        } else if (step['step_id'] == 'mfa') {
          final code = await askCode();
          if (code == null) throw const PrinterException('Connexion annulée.');
          answer = {'code': code.replaceAll(' ', '')};
        } else {
          throw const PrinterException('Home Assistant demande une étape inconnue. Utilisez un jeton.');
        }
        step = await _post(http, Uri.parse('$url/auth/login_flow/$flow'), {'client_id': id, ...answer}, timeout);
      }
      final tokens = await _post(
        http,
        Uri.parse('$url/auth/token'),
        {'grant_type': 'authorization_code', 'code': step['result'] as String, 'client_id': id},
        timeout,
        form: true,
      );
      final refresh = tokens['refresh_token'];
      if (refresh is! String) throw const PrinterException('Home Assistant n’a pas ouvert la session.');
      return HomeAssistantAccess(token: refresh);
    } on PrinterException {
      rethrow;
    } on Exception {
      throw const PrinterException(_unreachable);
    } finally {
      http.close(force: true);
    }
  }

  String? _token;
  DateTime _expires = DateTime(0);

  Future<String> _accessToken() async {
    if (access.longLived) return access.token;
    if (_token != null && DateTime.now().isBefore(_expires)) return _token!;
    final http = _client(timeout);
    try {
      final reply = await _post(
        http,
        Uri.parse('$url/auth/token'),
        {'grant_type': 'refresh_token', 'refresh_token': access.token, 'client_id': _clientId(url)},
        timeout,
        form: true,
      );
      final token = reply['access_token'];
      if (token is! String) {
        final status = reply['status'] as int;
        if (status >= 500) throw const PrinterException(_unreachable);
        throw const PrinterException(_refused);
      }
      final seconds = reply['expires_in'];
      _expires = DateTime.now().add(Duration(seconds: (seconds is int ? seconds : 600) - 60));
      return _token = token;
    } on PrinterException {
      rethrow;
    } on Exception {
      throw const PrinterException(_unreachable);
    } finally {
      http.close(force: true);
    }
  }

  static const _refused = 'Home Assistant ne reconnaît plus l’app. Reconnectez-vous depuis « Mes imprimantes ».';

  /// Ends the session on the server, when the user forgets the printer.
  Future<void> signOut() async {
    if (access.longLived) return;
    final http = _client(timeout);
    try {
      await _post(http, Uri.parse('$url/auth/revoke'), {'token': access.token}, timeout, form: true);
    } on Exception {
      // The user can also remove it from their profile in Home Assistant.
    } finally {
      http.close(force: true);
    }
  }

  // ---- WebSocket

  WebSocket? _socket;
  Future<void>? _opening;
  int _id = 0;
  final _waiting = <int, Completer<dynamic>>{};
  final _events = <int, void Function(_Json event)>{};

  bool get isOpen => _socket != null;

  Future<WebSocket> _connection() async {
    if (_socket != null) return _socket!;
    await (_opening ??= _open().whenComplete(() => _opening = null));
    return _socket ?? (throw const PrinterException(_unreachable));
  }

  Future<void> _open() async {
    final token = await _accessToken();
    final WebSocket socket;
    try {
      socket = await WebSocket.connect('${url.replace(scheme: url.scheme == 'https' ? 'wss' : 'ws')}/api/websocket').timeout(timeout);
    } on Exception {
      throw const PrinterException(_unreachable);
    }
    final ready = Completer<void>();
    // A proxy in front of Home Assistant closes a silent connection.
    socket.pingInterval = const Duration(seconds: 20);
    socket.listen(
      (data) {
        final dynamic decoded = jsonDecode(data as String);
        // Home Assistant may send several messages at once.
        for (final dynamic message in decoded is List ? decoded : [decoded]) {
          _received(socket, (message as Map).cast(), token, ready);
        }
      },
      onError: (Object _) {},
      onDone: () {
        if (!ready.isCompleted) ready.completeError(const PrinterException(_unreachable));
        if (identical(_socket, socket)) _lost();
      },
    );
    try {
      await ready.future.timeout(timeout);
    } on TimeoutException {
      unawaited(socket.close());
      throw const PrinterException(_unreachable);
    }
    _socket = socket;
  }

  void _received(WebSocket socket, _Json message, String token, Completer<void> ready) {
    switch (message['type']) {
      case 'auth_required':
        socket.add(jsonEncode({'type': 'auth', 'access_token': token}));
      case 'auth_ok':
        if (!ready.isCompleted) ready.complete();
      case 'auth_invalid':
        _token = null;
        if (!ready.isCompleted) ready.completeError(const PrinterException(_refused));
      case 'result':
        final waiting = _waiting.remove(message['id']);
        if (message['success'] == true) {
          waiting?.complete(message['result']);
        } else {
          final error = message['error'];
          waiting?.completeError(PrinterException('Home Assistant a refusé la demande (${error is Map ? error['message'] : 'sans explication'}).'));
        }
      case 'event':
        _events[message['id']]?.call((message['event'] as Map).cast());
    }
  }

  void _lost() {
    _socket = null;
    _events.clear();
    final waiting = [..._waiting.values];
    _waiting.clear();
    for (final w in waiting) {
      w.completeError(const PrinterException('La connexion à Home Assistant a été coupée.'));
    }
  }

  /// Sends a command; [onEvent] receives what a subscription tells afterwards.
  Future<dynamic> command(Map<String, dynamic> command, {void Function(Map<String, dynamic> event)? onEvent, Duration? wait}) async {
    final socket = await _connection();
    final id = ++_id;
    final reply = Completer<dynamic>();
    _waiting[id] = reply;
    if (onEvent != null) _events[id] = onEvent;
    socket.add(jsonEncode({'id': id, ...command}));
    try {
      return await reply.future.timeout(wait ?? timeout);
    } on TimeoutException {
      _waiting.remove(id);
      throw const PrinterException('Home Assistant n’a pas répondu à temps. Vérifiez sur l’imprimante où elle en est.');
    }
  }

  /// Calls an action, and returns what it answers when it does.
  Future<Map<String, dynamic>> action(String domain, String name, Map<String, dynamic> data, {bool answers = false, Duration? wait}) async {
    final result = await command({
      'type': 'call_service',
      'domain': domain,
      'service': name,
      'service_data': data,
      if (answers) 'return_response': true,
    }, wait: wait);
    final response = result is Map ? result['response'] : null;
    return response is Map ? response.cast() : const {};
  }

  // ---- Files

  /// What Home Assistant accepts, and also the usual limit of a tunnel in front of it.
  static const maxFile = 100 * 1024 * 1024;

  /// Leaves a file in Home Assistant for the next action, and returns its number.
  Future<String> sendFile(File file, String name, void Function(double part) progress) async {
    final size = await file.length();
    if (size == 0) throw const PrinterException('Le fichier est vide.');
    const boundary = '----slicerupload7MA4YWxkTrZu0gW';
    final head = utf8.encode('--$boundary\r\nContent-Disposition: form-data; name="file"; filename="$name"\r\nContent-Type: application/octet-stream\r\n\r\n');
    final tail = utf8.encode('\r\n--$boundary--\r\n');
    const tooBig = PrinterException('Ce G-code est trop gros pour passer par Home Assistant (100 Mo au plus).');
    if (size + head.length + tail.length > maxFile) throw tooBig;
    final token = await _accessToken();
    final http = _client(timeout);
    try {
      final request = await http.postUrl(Uri.parse('$url/api/file_upload')).timeout(timeout);
      request.headers
        ..set(HttpHeaders.contentTypeHeader, 'multipart/form-data; boundary=$boundary')
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request
        ..contentLength = head.length + size + tail.length
        ..add(head);
      var sent = 0;
      await request.addStream(
        file.openRead().map((piece) {
          sent += piece.length;
          progress(sent / size);
          return piece;
        }),
      );
      request.add(tail);
      final response = await request.close().timeout(timeout * 10);
      final body = await utf8.decodeStream(response).timeout(timeout);
      if (response.statusCode == HttpStatus.requestEntityTooLarge) throw tooBig;
      if (response.statusCode == HttpStatus.unauthorized) throw const PrinterException(_refused);
      final id = response.statusCode == 200 ? (jsonDecode(body) as Map)['file_id'] : null;
      if (id is! String) throw PrinterException('Home Assistant a refusé le fichier (HTTP ${response.statusCode}).');
      return id;
    } on TimeoutException {
      throw const PrinterException('Home Assistant ne répond plus pendant l’envoi.');
    } on IOException {
      throw const PrinterException('L’envoi vers Home Assistant a été interrompu.');
    } on FormatException {
      throw const PrinterException('Home Assistant a refusé le fichier.');
    } finally {
      http.close(force: true);
    }
  }

  /// The pictures of a camera, as long as someone listens.
  Stream<Uint8List> pictures(String entity) async* {
    const silent = PrinterException('La caméra ne répond pas.');
    final token = await _accessToken();
    final http = _client(timeout);
    try {
      final request = await http.getUrl(Uri.parse('$url/api/camera_proxy_stream/$entity')).timeout(timeout);
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      // The camera of the printer is started first.
      final response = await request.close().timeout(timeout * 2);
      if (response.statusCode == HttpStatus.unauthorized) throw const PrinterException(_refused);
      if (response.statusCode != 200) throw silent;
      yield* jpegsOf(response.timeout(timeout * 2));
    } on TimeoutException {
      throw silent;
    } on IOException {
      throw silent;
    } on FormatException {
      throw silent;
    } finally {
      http.close(force: true);
    }
  }

  Future<void> close() async {
    final socket = _socket;
    _lost();
    await socket?.close().timeout(const Duration(seconds: 2), onTimeout: () {});
  }

  // ---- Printers

  static const _integration = 'elegoo_printer';

  /// The printers of the Elegoo integration, with the number Home Assistant gave to each.
  Future<List<({String entry, String name})>> printers() async {
    final entities = await command({'type': 'config/entity_registry/list'}) as List;
    final devices = await command({'type': 'config/device_registry/list'}) as List;
    final names = {for (final d in devices.cast<Map>()) d['id'] as String: (d['name_by_user'] ?? d['name'] ?? 'Imprimante') as String};
    final found = <String, String>{};
    for (final e in entities.cast<Map>()) {
      final entry = e['config_entry_id'];
      if (e['platform'] == _integration && entry is String && (e['entity_id'] as String).startsWith('sensor.')) {
        found[entry] ??= names[e['device_id']] ?? 'Imprimante';
      }
    }
    return [for (final MapEntry(:key, :value) in found.entries) (entry: key, name: value)];
  }
}

/// A printer that Home Assistant knows through the Elegoo integration (HACS, "elegoo_printer"). It works from anywhere
/// Home Assistant can be reached. Only the Centauri Carbon 2 takes files that way; the others are followed.
class HomeAssistantPrinter implements PrinterLink {
  HomeAssistantPrinter({required this.server, required this.entry});

  final HomeAssistant server;

  /// The number of the printer in Home Assistant.
  final String entry;

  /// What is read: the end of the unique number of each entity, which does not change with the language or a new name.
  static const _wanted = {
    'sensor': {'current_status', 'print_status', 'percent_complete', 'filename', 'current_layer', 'total_layers', 'ticks_remaining', 'nozzle_temp', 'bed_temp'},
    'number': {'target_nozzle_temp', 'target_bed_temp'},
    'button': {'pause_print', 'resume_print', 'stop_print'},
    'binary_sensor': {'ams_connected'},
    'light': {'second_light'},
    'select': {'print_speed'},
    'camera': {'chamber_camera'},
  };
  static const _speeds = ['Silent', 'Balanced', 'Sport', 'Ludicrous'];
  static final _tray = RegExp(r'_(a[1-4]_(?:color|name|attributes))$');

  /// Entity of each value, then its state.
  final _entities = <String, String>{};
  final _states = <String, ({String state, _Json attributes})>{};
  Future<void>? _following;
  Completer<void>? _changed;

  Future<void> _follow() async {
    if (server.isOpen && _states.isNotEmpty) return;
    await (_following ??= _subscribe().whenComplete(() => _following = null));
  }

  Future<void> _subscribe() async {
    _entities.clear();
    _states.clear();
    for (final e in (await server.command({'type': 'config/entity_registry/list'}) as List).cast<Map>()) {
      if (e['config_entry_id'] != entry || e['disabled_by'] != null) continue;
      final id = e['entity_id'] as String, unique = '_${e['unique_id'] ?? ''}';
      final domain = id.split('.').first;
      final tray = domain == 'sensor' ? _tray.firstMatch(unique) : null;
      final key = tray != null ? tray[1] : _wanted[domain]?.where((k) => unique.endsWith('_$k')).firstOrNull;
      if (key != null) _entities[key] = id;
    }
    if (!_entities.containsKey('current_status')) {
      throw const PrinterException('Cette imprimante n’est plus dans Home Assistant. Vérifiez l’intégration Elegoo.');
    }
    final first = Completer<void>();
    await server.command(
      {'type': 'subscribe_entities', 'entity_ids': _entities.values.toList()},
      onEvent: (event) {
        _apply(event);
        if (!first.isCompleted) first.complete();
      },
    );
    await first.future.timeout(server.timeout, onTimeout: () => throw const PrinterException('Home Assistant n’a pas répondu à temps.'));
  }

  /// First everything ("a"), then only what changes ("c") or goes away ("r").
  void _apply(_Json event) {
    for (final MapEntry(:key, :value) in ((event['a'] as Map?) ?? const {}).entries) {
      _states[key as String] = (state: '${(value as Map)['s']}', attributes: (value['a'] as Map? ?? const {}).cast());
    }
    for (final MapEntry(:key, :value) in ((event['c'] as Map?) ?? const {}).entries) {
      final old = _states[key];
      if (old == null) continue;
      final more = ((value as Map)['+'] as Map?) ?? const {}, less = ((value['-'] as Map?)?['a'] as List?) ?? const [];
      _states[key as String] = (
        state: '${more['s'] ?? old.state}',
        attributes: {...old.attributes, ...(more['a'] as Map? ?? const {}).cast<String, dynamic>()}..removeWhere((k, _) => less.contains(k)),
      );
    }
    for (final id in (event['r'] as List?) ?? const []) {
      _states.remove(id);
    }
    final changed = _changed;
    _changed = null;
    changed?.complete();
  }

  String? _value(String key) {
    final state = _states[_entities[key]]?.state;
    return state == null || state == 'unknown' || state == 'unavailable' ? null : state;
  }

  double? _number(String key) => double.tryParse(_value(key) ?? '');

  /// A duration, in the unit the user chose in Home Assistant.
  Duration? _duration(String key) {
    final value = _number(key);
    if (value == null) return null;
    final seconds = switch (_states[_entities[key]]?.attributes['unit_of_measurement']) {
      'ms' => value / 1000,
      's' => value,
      'h' => value * 3600,
      'd' => value * 86400,
      _ => value * 60,
    };
    return Duration(seconds: seconds.round());
  }

  PrinterStatus _read() {
    final machine = _value('current_status');
    if (machine == null) throw const PrinterException('Home Assistant ne joint pas l’imprimante. Est-elle allumée ?');
    final job = _value('print_status');
    return PrinterStatus(
      state: switch (machine) {
        'idle' => PrinterState.idle,
        'printing' => job == 'paused' || job == 'pausing' ? PrinterState.paused : PrinterState.printing,
        'stopped' => PrinterState.error, // its emergency stop
        _ => PrinterState.busy,
      },
      progress: _number('percent_complete'),
      file: _value('filename'),
      layer: _number('current_layer')?.toInt(),
      totalLayers: _number('total_layers')?.toInt(),
      remaining: _duration('ticks_remaining'),
      nozzle: _number('nozzle_temp'),
      nozzleTarget: _number('target_nozzle_temp'),
      bed: _number('bed_temp'),
      bedTarget: _number('target_bed_temp'),
      light: switch (_value('second_light')) {
        'on' => true,
        'off' => false,
        _ => null,
      },
      speed: _speeds.contains(_value('print_speed')) ? PrintSpeed.values[_speeds.indexOf(_value('print_speed')!)] : null,
      camera: _value('chamber_camera') != null,
    );
  }

  @override
  Future<PrinterStatus> status() async {
    await _follow();
    return _read();
  }

  @override
  Future<List<Tray>> trays() async {
    await _follow();
    if (_value('ams_connected') != 'on') return const [];
    return [for (var i = 1; i <= 4; i++) Tray(name: _value('a${i}_name') ?? '', type: _value('a${i}_attributes') ?? '', color: _value('a${i}_color') ?? '')];
  }

  Future<_Json> _printerAction(String name, _Json data, Duration wait) async {
    final reply = await server.action(HomeAssistant._integration, name, {'entry_id': entry, ...data}, answers: true, wait: wait);
    if (reply['success'] == true) return reply;
    final error = '${reply['error'] ?? ''}';
    if (error.contains('1009')) throw const PrinterException('L’imprimante est occupée.');
    if (error.contains('only available')) {
      throw const PrinterException('Home Assistant ne sait envoyer un fichier qu’à une Centauri 2 ou une Centauri Carbon 2.');
    }
    throw PrinterException('L’imprimante a refusé la demande${error.isEmpty ? '' : ' ($error)'}.');
  }

  @override
  Future<void> upload(File file, String name, void Function(double? part) progress) async {
    final id = await server.sendFile(file, name, progress);
    progress(null);
    // Home Assistant now sends it to the printer, and answers once it is there.
    await _printerAction('upload_gcode', {'file': id}, const Duration(minutes: 15));
    // Until its next reading, a few seconds later, it may still say that the printer receives a file.
    final end = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(end)) {
      await _follow();
      if (_value('current_status') != 'file_transferring') break;
      await (_changed ??= Completer()).future.timeout(const Duration(seconds: 5), onTimeout: () {});
    }
  }

  @override
  Future<void> start(String name, {required bool levelBed, Map<int, int> trays = const {}}) => _printerAction('start_print', {
    'filename': name,
    'bed_leveling': levelBed,
    if (trays.isNotEmpty)
      'tool_map': [
        for (final MapEntry(:key, :value) in trays.entries) {'t': key, 'tray': value},
      ],
  }, const Duration(minutes: 1));

  Future<void> _press(String key) async {
    await _follow();
    // Home Assistant says nothing when it ignores a button.
    if (_states[_entities[key]]?.state case null || 'unavailable') throw const PrinterException('L’imprimante n’accepte pas cette demande en ce moment.');
    await server.action('button', 'press', {'entity_id': _entities[key]}, wait: const Duration(seconds: 30));
  }

  @override
  Future<void> pause() => _press('pause_print');
  @override
  Future<void> resume() => _press('resume_print');
  @override
  Future<void> stop() => _press('stop_print');

  /// Acts, then waits a moment for Home Assistant to tell the new value.
  Future<void> _change(String domain, String name, String key, _Json data) async {
    await _follow();
    if (_value(key) == null) throw const PrinterException('L’imprimante n’accepte pas cette demande en ce moment.');
    final told = (_changed ??= Completer()).future;
    await server.action(domain, name, {'entity_id': _entities[key], ...data}, wait: const Duration(seconds: 30));
    await told.timeout(const Duration(seconds: 3), onTimeout: () {});
  }

  @override
  Future<void> setLight(bool on) => _change('light', on ? 'turn_on' : 'turn_off', 'second_light', const {});
  @override
  Future<void> setSpeed(PrintSpeed speed) => _change('select', 'select_option', 'print_speed', {'option': _speeds[speed.index]});

  @override
  Stream<Uint8List> camera() async* {
    await _follow();
    final camera = _entities['chamber_camera'];
    if (camera == null) throw const PrinterException('Home Assistant n’a pas la caméra de cette imprimante.');
    yield* server.pictures(camera);
  }

  @override
  Future<void> close() async {
    _states.clear();
    await server.close();
  }
}
