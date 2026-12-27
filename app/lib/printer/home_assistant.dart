import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'centauri2_words.dart';
import 'control.dart';
import 'link.dart';
import 'mjpeg.dart';

typedef _Json = Map<String, dynamic>;

/// The session was ended, or the key is wrong or was taken away.
class AccessRefused extends PrinterException {
  const AccessRefused() : super('Home Assistant ne reconnaît plus l’app. Reconnectez-vous depuis « Mes imprimantes ».');
}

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
                ? 'Ce Home Assistant n’accepte pas de mot de passe. Utilisez une clé.'
                : 'Home Assistant a refusé la connexion. Utilisez une clé si votre compte ne peut se connecter que chez vous.',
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
          throw const PrinterException('Home Assistant demande une étape inconnue. Utilisez une clé.');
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
        if (status >= 500) throw const NetworkCut(_unreachable);
        throw const AccessRefused();
      }
      final seconds = reply['expires_in'];
      _expires = DateTime.now().add(Duration(seconds: (seconds is int ? seconds : 600) - 60));
      return _token = token;
    } on PrinterException {
      rethrow;
    } on Exception {
      throw const NetworkCut(_unreachable);
    } finally {
      http.close(force: true);
    }
  }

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
    return _socket ?? (throw const NetworkCut(_unreachable));
  }

  Future<void> _open() async {
    final token = await _accessToken();
    final WebSocket socket;
    try {
      socket = await WebSocket.connect('${url.replace(scheme: url.scheme == 'https' ? 'wss' : 'ws')}/api/websocket').timeout(timeout);
    } on Exception {
      throw const NetworkCut(_unreachable);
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
        if (!ready.isCompleted) ready.completeError(const NetworkCut(_unreachable));
        if (identical(_socket, socket)) _lost();
      },
    );
    try {
      await ready.future.timeout(timeout);
    } on TimeoutException {
      unawaited(socket.close());
      throw const NetworkCut(_unreachable);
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
        if (!ready.isCompleted) ready.completeError(const AccessRefused());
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
      w.completeError(const NetworkCut('La connexion à Home Assistant a été coupée.'));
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
      if (wait == null && _waiting.isEmpty) {
        // It answers these at once: the phone changed networks, and nobody is left at the other end.
        if (identical(_socket, socket)) _lost();
        unawaited(socket.close());
        throw const NetworkCut(_unreachable);
      }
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
  Future<String> sendFile(File file, String name, void Function(double? part) progress) async {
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
      await pour(file, request, patience: timeout * 4, progress: progress);
      request.add(tail);
      final response = await request.close().timeout(timeout * 10);
      final body = await utf8.decodeStream(response).timeout(timeout);
      if (response.statusCode == HttpStatus.requestEntityTooLarge) throw tooBig;
      if (response.statusCode == HttpStatus.unauthorized) throw const AccessRefused();
      final id = response.statusCode == 200 ? (jsonDecode(body) as Map)['file_id'] : null;
      // From a tunnel or a proxy in front of it.
      if (const [502, 503, 504].contains(response.statusCode)) throw const NetworkCut(_unreachable);
      if (id is! String) throw PrinterException('Home Assistant a refusé le fichier (HTTP ${response.statusCode}).');
      return id;
    } on TimeoutException {
      throw const NetworkCut('Home Assistant ne répond plus pendant l’envoi.');
    } on IOException {
      throw const NetworkCut('L’envoi vers Home Assistant a été interrompu.');
    } on FormatException {
      throw const PrinterException('Home Assistant a refusé le fichier.');
    } finally {
      http.close(force: true);
    }
  }

  /// Sends a G-code of any size to the Elegoo integration, for one that offers it: packed, so that four times less leaves the phone,
  /// and in pieces, which no tunnel refuses and which a cut does not lose. Returns its number, as [sendFile] does.
  Future<String> sendPieces(File file, String name, {required String entry, required void Function(double? part) progress}) async {
    final size = await file.length();
    if (size == 0) throw const PrinterException('Le fichier est vide.');
    final id = (await command({'type': '$_integration/upload', 'entry_id': entry, 'filename': name, 'size': size}) as Map)['id'] as String;
    var read = 0, sent = 0;
    final packed = file
        .openRead()
        .map((bytes) {
          read += bytes.length;
          return bytes;
        })
        .transform(gzip.encoder);
    final piece = BytesBuilder(copy: false);
    Future<void> leave() async {
      final bytes = piece.takeBytes(), at = sent;
      // What is there already is not written twice: a cut only costs this piece.
      await insist(() => _sendPiece(id, at, bytes), timeout: timeout);
      sent += bytes.length;
      progress(read / size);
    }

    await for (final bytes in packed) {
      piece.add(bytes);
      if (piece.length >= pieceSize) await leave();
    }
    if (piece.isNotEmpty) await leave();
    return id;
  }

  /// Small enough to be sent again without regret.
  static const pieceSize = 2 * 1024 * 1024;

  Future<void> _sendPiece(String id, int at, Uint8List bytes) async {
    final token = await _accessToken(), http = _client(timeout);
    try {
      final request = await http.postUrl(Uri.parse('$url/api/$_integration/upload/$id?at=$at')).timeout(timeout);
      request.headers
        ..contentType = ContentType.binary
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.contentLength = bytes.length;
      // In parts: a network that falls silent is noticed.
      await pourBytes(
        Stream.fromIterable([for (var i = 0; i < bytes.length; i += 65536) Uint8List.sublistView(bytes, i, min(i + 65536, bytes.length))]),
        request,
        patience: timeout * 4,
      );
      final response = await request.close().timeout(timeout * 4);
      await response.drain<void>().timeout(timeout);
      if (response.statusCode == HttpStatus.unauthorized) throw const AccessRefused();
      if (const [502, 503, 504].contains(response.statusCode)) throw const NetworkCut(_unreachable);
      if (response.statusCode != HttpStatus.ok) throw PrinterException('Home Assistant a refusé le fichier (HTTP ${response.statusCode}).');
    } on TimeoutException {
      throw const NetworkCut('Home Assistant ne répond plus pendant l’envoi.');
    } on IOException {
      throw const NetworkCut('L’envoi vers Home Assistant a été interrompu.');
    } finally {
      http.close(force: true);
    }
  }

  /// Reads what is at an address that Home Assistant gave, such as a picture or a video.
  Future<void> fetch(String path, void Function(List<int> bytes, int size) receive) async {
    const gone = PrinterException('Home Assistant n’a plus ce fichier.');
    final token = await _accessToken(), http = _client(timeout), target = url.resolve(path);
    try {
      final request = await http.getUrl(target).timeout(timeout);
      // Its own addresses are signed, and nobody else gets the token.
      if (target.origin == url.origin && !target.queryParameters.containsKey('authSig')) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      final response = await request.close().timeout(timeout * 2);
      if (response.statusCode != HttpStatus.ok) throw gone;
      await for (final bytes in response.timeout(timeout * 2)) {
        receive(bytes, response.contentLength);
      }
    } on TimeoutException {
      throw const NetworkCut(_unreachable);
    } on IOException {
      throw const NetworkCut('La connexion à Home Assistant a été coupée.');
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
      if (response.statusCode == HttpStatus.unauthorized) throw const AccessRefused();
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
/// Home Assistant can be reached. Only the Centauri Carbon 2 takes files that way; the others are followed. What else it can do
/// depends on the version of the integration: see [can].
class HomeAssistantPrinter
    implements
        PrinterLink,
        Depending,
        HeatControl,
        FanControl,
        FileControl,
        MotionControl,
        SpoolControl,
        SpoolScale,
        TrialControl,
        CheckControl,
        EmergencyControl,
        HistoryControl {
  HomeAssistantPrinter({required this.server, required this.entry});

  final HomeAssistant server;

  /// The number of the printer in Home Assistant.
  final String entry;

  /// What is read: the end of the unique number of each entity, which does not change with the language or a new name.
  static const _wanted = {
    'sensor': {
      'current_status',
      'print_status',
      'print_error',
      'current_print_error_status_reason',
      'percent_complete',
      'filename',
      'current_layer',
      'total_layers',
      'ticks_remaining',
      'nozzle_temp',
      'bed_temp',
      'temp_of_box',
      'active_tray_id',
      'fault',
      'stage',
      'canvas_test',
      'free_space',
      'current_x',
      'current_y',
      'current_z',
    },
    'number': {'target_nozzle_temp', 'target_bed_temp', 'spool_remaining_a1', 'spool_remaining_a2', 'spool_remaining_a3', 'spool_remaining_a4'},
    'fan': {'model_fan', 'auxiliary_fan', 'box_fan'},
    'button': {
      'pause_print',
      'resume_print',
      'stop_print',
      'refresh_file_list',
      'home_all',
      'level_bed',
      'calibrate_vibration',
      'calibrate_heating',
      'self_check',
      'emergency_stop',
      'test_canvas',
    },
    'switch': {'canvas_auto_refill'},
    'binary_sensor': {'ams_connected'},
    'light': {'second_light'},
    'select': {'print_speed', 'print_file'},
    'camera': {'chamber_camera'},
  };
  static const _fans = {PrinterFan.part: 'model_fan', PrinterFan.side: 'auxiliary_fan', PrinterFan.chamber: 'box_fan'};
  static const _speeds = ['Silent', 'Balanced', 'Sport', 'Ludicrous'];

  /// What it does, by `print_status` during a print, else by `current_status`.
  static const _printing = {
    'file_checking': 'Vérification du fichier',
    'preheating': 'Chauffe',
    'homing': 'Prise d’origine',
    'leveling': 'Mesure du plateau',
    'resonance_testing': 'Mesure des vibrations',
    'pausing': 'Mise en pause',
    'resuming': 'Reprise de l’impression',
    'stopping': 'Arrêt de l’impression',
    'loading': 'Chargement du filament',
    'auto_feeding': 'Chargement du filament',
    'filament_unloading': 'Retrait du filament',
    'recovery': 'Reprise après la coupure de courant',
  };
  static const _working = {
    'homing': 'Prise d’origine',
    'leveling': 'Mesure du plateau',
    'input_shaping': 'Mesure des vibrations',
    'pid_tuning': 'Réglage du chauffage',
    'devices_testing': 'Contrôle complet',
    'loading_unloading': 'Filament en mouvement',
    'file_transferring': 'Réception d’un fichier',
    'stopping': 'Arrêt de l’impression',
    'recovery': 'Reprise après la coupure de courant',
    'stopped': 'Arrêt d’urgence : redémarrez l’imprimante',
  };

  /// The same, said more finely by the versions that have a "stage".
  static const _stages = {
    'starting': 'Démarrage',
    'heating_bed': 'Chauffe du plateau',
    'heating_nozzle': 'Chauffe de la buse',
    'cooling': 'Refroidissement',
    'homing': 'Prise d’origine',
    'leveling': 'Mesure du plateau',
    'checking_plate': 'Recherche d’objets sur le plateau',
    'pausing': 'Mise en pause',
    'resuming': 'Reprise de l’impression',
    'stopping': 'Arrêt de l’impression',
    'cutting_filament': 'Coupe du filament',
    'unloading_filament': 'Retrait du filament',
    'loading_filament': 'Chargement du filament',
    'purging_filament': 'Purge du filament précédent',
    'filament_failed': 'Un filament n’a pas pu être changé',
    'pid_tuning': 'Réglage du chauffage',
    'vibration_test': 'Mesure des vibrations',
    'self_check': 'Contrôle complet',
    'receiving_file': 'Réception d’un fichier',
    'making_timelapse': 'Préparation de la vidéo',
    'updating': 'Mise à jour de l’imprimante',
    'emergency_stop': 'Arrêt d’urgence : redémarrez l’imprimante',
  };
  static const _errors = {
    'check': 'Le fichier est arrivé abîmé. Envoyez-le de nouveau.',
    'fileio': 'L’imprimante n’a pas pu lire le fichier. Envoyez-le de nouveau.',
    'unknown_format': 'L’imprimante ne sait pas lire ce fichier.',
    'unknown_model': 'Ce fichier est fait pour une autre imprimante.',
  };
  static const _reasons = {
    'temp_error': 'La température de la buse ou du plateau n’est pas normale. Regardez l’écran de l’imprimante.',
    'filament_runout': 'Il n’y a plus de filament. Remettez-en, puis reprenez l’impression.',
    'filament_about_to_runout': 'Il n’y a plus de filament. Remettez-en, puis reprenez l’impression.',
    'filament_jam': 'Le filament est coincé, ou la buse bouchée.',
    'level_failed': 'La mesure du plateau a échoué. Dégagez-le, puis recommencez.',
    'home_failed_x': 'La prise d’origine a échoué. Regardez si quelque chose gêne la tête.',
    'home_failed_y': 'La prise d’origine a échoué. Regardez si quelque chose gêne la tête.',
    'home_failed_z': 'La prise d’origine a échoué. Regardez si quelque chose gêne le plateau.',
    'home_failed': 'La prise d’origine a échoué. Regardez si quelque chose gêne la tête.',
    'bed_adhesion_failed': 'La pièce s’est décollée du plateau.',
    'move_abnormal': 'Un moteur a bougé de façon anormale. Regardez si quelque chose gêne la tête.',
    'file_error': 'L’imprimante n’a pas pu lire le fichier.',
    'nozzle_temp_sensor_offline': 'La sonde de température de la buse est débranchée.',
    'bed_temp_sensor_offline': 'La sonde de température du plateau est débranchée.',
    'error': 'L’impression s’est arrêtée sur une erreur. Regardez l’écran de l’imprimante.',
  };
  static final _tray = RegExp(r'_(a[1-4]_(?:color|name|attributes))$');

  @override
  Duration get timeout => server.timeout;

  /// Entity of each value, then its state.
  final _entities = <String, String>{};
  final _states = <String, ({String state, _Json attributes})>{};

  /// The actions of this version of the integration, and what else it says that it offers.
  Set<String> _actions = const {}, _offers = const {};
  DateTime _looked = DateTime(0);
  Future<void>? _following;
  Completer<void>? _changed;

  Future<void> _follow() async {
    if (!server.isOpen || _states.isEmpty) await (_following ??= _subscribe().whenComplete(() => _following = null));
  }

  /// Says that someone is looking: the integration then asks the printer more often. Returns what it offers.
  Future<Set<String>> _look() async {
    _looked = DateTime.now();
    try {
      final reply = await server.command({'type': 'elegoo_printer/remote'});
      return {...?((reply as Map)['offers'] as List?)?.whereType<String>()};
    } on NetworkCut {
      rethrow;
    } on PrinterException {
      return const {}; // an older version
    }
  }

  @override
  bool can<T>() => switch (T) {
    const (MotionControl) => _actions.contains('move_axis') && _entities.containsKey('home_all'),
    const (SpoolControl) => _actions.containsAll(const ['load_filament', 'unload_filament', 'set_tray_filament']),
    const (SpoolScale) => _entities.containsKey('spool_remaining_a1'),
    const (TrialControl) => _entities.containsKey('test_canvas') && _entities.containsKey('canvas_test'),
    const (CheckControl) => _entities.containsKey('self_check'),
    const (EmergencyControl) => _entities.containsKey('emergency_stop'),
    const (HistoryControl) => _offers.contains('files'),
    _ => true,
  };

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
    final actions = ((await server.command({'type': 'get_services'}) as Map)[HomeAssistant._integration] as Map?)?.keys;
    _actions = {...?actions?.cast<String>()};
    _offers = await _look();
    final first = Completer<void>();
    await server.command(
      {'type': 'subscribe_entities', 'entity_ids': _entities.values.toList()},
      onEvent: (event) {
        _apply(event);
        if (!first.isCompleted) first.complete();
      },
    );
    await first.future.timeout(server.timeout, onTimeout: () => throw const NetworkCut('Home Assistant n’a pas répondu à temps.'));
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
    final job = _value('print_status'), stage = _value('stage');
    final told = _states[_entities['fault']]?.attributes['codes'], codes = told is List ? told.whereType<int>().toList() : const <int>[];
    final state = switch (machine) {
      'idle' => PrinterState.idle,
      'printing' => job == 'paused' || job == 'pausing' ? PrinterState.paused : PrinterState.printing,
      'stopped' => PrinterState.error, // its emergency stop
      _ => PrinterState.busy,
    };
    return PrinterStatus(
      state: state,
      activity: state == PrinterState.idle ? null : _stages[stage] ?? (machine == 'printing' ? _printing[job] : _working[machine]),
      problems: _entities.containsKey('fault')
          ? problemsOf(codes)
          // Out of a print, these are about the last one.
          : state == PrinterState.idle
          ? const []
          : [?_errors[_value('print_error')], ?_reasons[_value('current_print_error_status_reason')]],
      codes: codes,
      progress: _number('percent_complete'),
      file: _value('filename'),
      layer: _number('current_layer')?.toInt(),
      totalLayers: _number('total_layers')?.toInt(),
      remaining: _duration('ticks_remaining'),
      nozzle: _number('nozzle_temp'),
      nozzleTarget: _number('target_nozzle_temp'),
      bed: _number('bed_temp'),
      bedTarget: _number('target_bed_temp'),
      chamber: switch (_number('temp_of_box')) {
        0 => null, // what the integration tells when it does not know
        final double? temperature => temperature,
      },
      fans: {
        for (final MapEntry(key: fan, value: key) in _fans.entries)
          if (_value(key) case final String on) fan: on == 'on' ? _percent(key) : 0,
      },
      light: switch (_value('second_light')) {
        'on' => true,
        'off' => false,
        _ => null,
      },
      speed: _speeds.contains(_value('print_speed')) ? PrintSpeed.values[_speeds.indexOf(_value('print_speed')!)] : null,
      camera: _value('chamber_camera') != null,
      tellsWhy: _entities.containsKey('fault'),
      position: {
        for (final axis in MotionAxis.values)
          if (_number('current_${axis.name}') case final double at) axis: at,
      },
    );
  }

  int _percent(String fan) => switch (_states[_entities[fan]]?.attributes['percentage']) {
    final num power => power.round(),
    _ => 100,
  };

  @override
  Future<PrinterStatus> status() async {
    await _follow();
    if (DateTime.now().difference(_looked) > const Duration(seconds: 25)) _look().ignore();
    return _read();
  }

  @override
  Future<Changer> changer() async {
    await _follow();
    if (_value('ams_connected') != 'on') return const Changer();
    return Changer(
      trays: [
        for (var i = 1; i <= 4; i++)
          Tray(
            name: _value('a${i}_name') ?? '',
            type: _value('a${i}_attributes') ?? '',
            color: _value('a${i}_color') ?? '',
            counted: _entities.containsKey('spool_remaining_a$i'),
            grams: _number('spool_remaining_a$i'),
          ),
      ],
      loaded: _number('active_tray_id')?.toInt(),
      refill: switch (_value('canvas_auto_refill')) {
        'on' => true,
        'off' => false,
        _ => null,
      },
      trial: _trial(),
    );
  }

  static const _trials = {
    'waiting': TrayTrial.waiting,
    'loading': TrayTrial.loading,
    'ok': TrayTrial.good,
    'second_try': TrayTrial.secondTry,
    'empty': TrayTrial.empty,
    'not_tested': TrayTrial.skipped,
    'not_taken': TrayTrial.notTaken,
    'no_answer': TrayTrial.silent,
    'filament_not_fed': TrayTrial.notFed,
    'filament_not_extruding': TrayTrial.notTaken,
    'filament_not_unloading': TrayTrial.notOut,
    'filament_left_in_toolhead': TrayTrial.notOut,
  };

  ChangerTrial? _trial() {
    final state = _value('canvas_test'), told = _states[_entities['canvas_test']]?.attributes ?? const {};
    final trays = {
      for (var i = 0; i < 4; i++)
        if (told['a${i + 1}'] case final String result) i: _trials[result] ?? TrayTrial.fault,
    };
    return state == null || trays.isEmpty ? null : ChangerTrial(trays: trays, running: state == 'running');
  }

  @override
  Set<PrintOption> get options => {
    PrintOption.levelBed,
    if (_offers.contains('timelapse')) ...{PrintOption.film, PrintOption.side},
    if (_entities.containsKey('canvas_test')) PrintOption.checkTrays,
  };

  /// Why it was refused, in words of here.
  static const _refusals = {
    'at rest or paused': 'Possible quand l’imprimante est prête ou en pause.',
    'must be at rest': 'Possible quand l’imprimante est prête.',
    'No filament from the Canvas': 'Aucun filament du Canvas n’est dans la tête.',
    'There is no filament in tray': 'Cet emplacement est vide.',
    'Home the axes first': 'L’imprimante doit d’abord retrouver l’origine de ses axes. Touchez « Prise d’origine ».',
    'would hit it': 'La buse toucherait le plateau.',
    'is being printed': 'L’imprimante est en train d’imprimer ce fichier.',
    'is not on the printer': 'Ce fichier n’est plus sur l’imprimante.',
    'tested already': 'Le Canvas est déjà en train d’être testé.',
    'not reachable': 'Home Assistant ne joint pas l’imprimante. Est-elle allumée ?',
  };
  static String? _known(String error) => _refusals.entries.where((e) => error.contains(e.key)).firstOrNull?.value;

  Future<_Json> _printerAction(String name, _Json data, Duration wait) async {
    final reply = await server.action(HomeAssistant._integration, name, {'entry_id': entry, ...data}, answers: true, wait: wait);
    if (reply['success'] == true) return reply;
    final error = '${reply['error'] ?? ''}', code = reply['error_code'];
    if (error.contains('1009')) throw const PrinterException('L’imprimante est occupée.');
    if (_known(error) case final String known) throw PrinterException(known);
    if (code is int) throw PrinterException(refusalOf(code));
    if (error.contains('only available')) {
      throw const PrinterException('Home Assistant ne sait envoyer un fichier qu’à une Centauri 2 ou une Centauri Carbon 2.');
    }
    throw PrinterException('L’imprimante a refusé la demande${error.isEmpty ? '' : ' ($error)'}.');
  }

  @override
  Future<void> upload(File file, String name, void Function(double? part) progress) => insist(
    () async {
      // The one that a cut left Home Assistant alone with.
      await _received(const Duration(minutes: 10));
      final id = _offers.contains('upload')
          ? await server.sendPieces(file, name, entry: entry, progress: progress)
          : await server.sendFile(file, name, progress);
      progress(null);
      // Home Assistant now sends it to the printer, and answers once it is there.
      await _printerAction('upload_gcode', {'file': id}, const Duration(minutes: 15));
      // Until its next reading, a few seconds later, it may still say that the printer receives a file.
      await _received(const Duration(seconds: 20));
    },
    timeout: timeout,
    progress: progress,
  );

  Future<void> _received(Duration most) async {
    final end = DateTime.now().add(most);
    while (DateTime.now().isBefore(end)) {
      await _follow();
      if (_value('current_status') != 'file_transferring') break;
      await (_changed ??= Completer()).future.timeout(const Duration(seconds: 5), onTimeout: () {});
    }
  }

  @override
  Future<void> start(String name, PrintOptions options) => _printerAction('start_print', {
    'filename': name,
    'bed_leveling': options.levelBed,
    if (options.checkTrays) 'check_trays': true,
    if (_offers.contains('timelapse')) ...{'timelapse': options.film, 'plate_side': options.smoothPlate ? 'B' : 'A'},
    'tray': ?options.tray,
    if (options.tray == null && options.trays.isNotEmpty)
      'tool_map': [
        for (final MapEntry(:key, :value) in options.trays.entries) {'t': key, 'tray': value},
      ],
  }, const Duration(minutes: 1));

  /// Home Assistant gives up after ten seconds, when the printer may still be at it: whether it [heard] shows in what it does.
  Future<void> _press(String key, Set<String> heard) async {
    await _follow();
    // Home Assistant says nothing when it ignores a button.
    if (_states[_entities[key]]?.state case null || 'unavailable') throw const PrinterException('L’imprimante n’accepte pas cette demande en ce moment.');
    try {
      await server.action('button', 'press', {'entity_id': _entities[key]}, wait: const Duration(seconds: 30));
    } on PrinterException catch (e) {
      if (_known(e.message) case final String known) throw PrinterException(known);
      if (!heard.contains(_value('print_status'))) rethrow;
    }
  }

  // ---- By hand, with a version that can

  /// What it answers to an order, a moment after the printer took it.
  static const _soon = Duration(seconds: 45);

  @override
  bool get plateLifts => true;
  @override
  Future<void> home() => _press('home_all', const {});
  @override
  Future<void> move(MotionAxis axis, double distance) => _printerAction('move_axis', {'axis': axis.name, 'distance': distance}, _soon);

  @override
  Future<void> load(int tray) => _printerAction('load_filament', {'tray': tray}, _soon);
  @override
  Future<void> unload(int tray) => _printerAction('unload_filament', {'tray': tray}, _soon);
  @override
  Future<void> setRefill(bool on) => _change('switch', on ? 'turn_on' : 'turn_off', 'canvas_auto_refill', const {});
  @override
  Future<void> describe(int tray, String filament, String color) =>
      _printerAction('set_tray_filament', {'tray': tray, 'filament': filament, 'color': color.toUpperCase()}, _soon);

  @override
  Future<void> setGrams(int tray, double grams) async {
    await _follow();
    final told = (_changed ??= Completer()).future;
    await server.action('number', 'set_value', {'entity_id': _entities['spool_remaining_a${tray + 1}'], 'value': grams.clamp(0, 10000)});
    await told.timeout(const Duration(seconds: 3), onTimeout: () {});
  }

  @override
  Future<void> tryChanger() => _press('test_canvas', const {});

  static const _checks = {
    PrinterCheck.plate: 'level_bed',
    PrinterCheck.vibration: 'calibrate_vibration',
    PrinterCheck.heating: 'calibrate_heating',
    PrinterCheck.all: 'self_check',
  };
  @override
  Future<void> check(PrinterCheck what) => _press(_checks[what]!, const {});
  @override
  Future<void> stopAtOnce() => _press('emergency_stop', const {});

  @override
  Future<void> pause() => _press('pause_print', const {'pausing', 'paused'});
  @override
  Future<void> resume() => _press('resume_print', const {'resuming', 'printing', 'preheating'});
  @override
  Future<void> stop() => _press('stop_print', const {'stopping', 'stopped', 'idle'});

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
  int get maxNozzle => 320;
  @override
  int get maxBed => 110;

  @override
  Future<void> heat({int? nozzle, int? bed}) async {
    if (nozzle != null) await _change('number', 'set_value', 'target_nozzle_temp', {'value': nozzle.clamp(0, maxNozzle)});
    if (bed != null) await _change('number', 'set_value', 'target_bed_temp', {'value': bed.clamp(0, maxBed)});
  }

  @override
  Future<void> setFan(PrinterFan fan, int percent) => _change('fan', 'set_percentage', _fans[fan]!, {'percentage': percent.clamp(0, 100)});

  /// Older versions of the integration only tell their names.
  @override
  Future<List<PrinterFile>> files() async {
    await _follow();
    if (_offers.contains('files')) {
      final reply = await server.command({'type': 'elegoo_printer/files', 'entry_id': entry}, wait: const Duration(seconds: 40)) as Map;
      return [for (final file in (reply['files'] as List).cast<Map>()) _file(file.cast())];
    }
    if (!_entities.containsKey('print_file')) {
      throw const PrinterException('Votre intégration Elegoo ne donne pas la liste des fichiers. Mettez-la à jour dans Home Assistant (HACS).');
    }
    if (_entities['refresh_file_list'] case final String button) {
      final told = (_changed ??= Completer()).future;
      try {
        await server.action('button', 'press', {'entity_id': button}, wait: const Duration(seconds: 15));
        // The list only comes when it changed.
        await told.timeout(const Duration(seconds: 1), onTimeout: () {});
      } on PrinterException {
        // The list it already has will do.
      }
    }
    final names = _states[_entities['print_file']]?.attributes['options'];
    return [for (final name in (names is List ? names : const []).whereType<String>()) PrinterFile(name: name)];
  }

  static PrinterFile _file(_Json file) {
    num? some(String key) => switch (file[key]) {
      final num value when value > 0 => value,
      _ => null,
    };
    final filaments = (file['filaments'] as List? ?? const []).whereType<Map>().toList();
    final weights = [for (final w in file['weights'] as List? ?? const []) (w as num).toDouble()];
    return PrinterFile(
      name: file['name'] as String,
      time: some('seconds') == null ? null : Duration(seconds: some('seconds')!.round()),
      grams: some('grams')?.toDouble(),
      layers: some('layers')?.toInt(),
      bytes: some('size')?.toInt(),
      filaments: [
        for (final f in filaments)
          if (f['t'] case final int slot) (slot: slot, type: '${f['name'] ?? ''}', color: '${f['color'] ?? ''}'),
      ],
      // By number of filament, those the print leaves out included.
      weights: [
        for (final f in filaments)
          if (f['t'] case final int slot when slot < weights.length) weights[slot],
      ],
      picture: file['picture'] as String?,
    );
  }

  @override
  Future<Uint8List?> picture(PrinterFile file) => _picture(file.picture);

  Future<Uint8List?> _picture(String? path) async {
    if (path == null) return null;
    final picture = BytesBuilder(copy: false);
    await server.fetch(path, (bytes, _) => picture.add(bytes));
    return picture.takeBytes();
  }

  @override
  Future<int?> freeSpace() async {
    await _follow();
    final free = _number('free_space');
    const units = {'B': 1, 'kB': 1e3, 'MB': 1e6, 'GB': 1e9, 'KiB': 1024, 'MiB': 1048576, 'GiB': 1073741824};
    final unit = units[_states[_entities['free_space']]?.attributes['unit_of_measurement']];
    return free == null || unit == null ? null : (free * unit).round();
  }

  // ---- History

  @override
  Future<List<PastPrint>> history() async {
    await _follow();
    final reply = await server.command({'type': 'elegoo_printer/prints', 'entry_id': entry}, wait: const Duration(seconds: 40)) as Map;
    return [
      for (final one in (reply['prints'] as List).cast<Map>())
        PastPrint(
          id: '${one['task_id']}',
          file: '${one['file'] ?? '${one['name']}.gcode'}',
          outcome: switch (one['result']) {
            'complete' => PrintOutcome.done,
            'stopped' => PrintOutcome.stopped,
            _ => PrintOutcome.unknown,
          },
          spent: switch (one['minutes']) {
            final num minutes when minutes > 0 => Duration(minutes: minutes.round()),
            _ => null,
          },
          film: switch (one['timelapse']) {
            'pictures' => FilmState.pictures,
            'ready' => FilmState.ready,
            _ => FilmState.none,
          },
          uses: [
            for (final use in (one['used'] as List? ?? const []).cast<Map>())
              (place: use['tray'] as int?, grams: (use['grams'] as num).toDouble(), color: '${use['color'] ?? ''}'),
          ],
          picture: one['picture'] as String?,
        ),
    ];
  }

  /// It keeps what it counted.
  @override
  bool get forgets => false;
  @override
  Future<void> forget(PastPrint print) async {}

  @override
  Future<void> makeFilm(PastPrint print) => _printerAction('make_timelapse', {'task_id': print.id}, _soon);

  @override
  Future<void> fetchFilm(PastPrint print, File to, void Function(double? part) progress) async {
    // It copies the video from the printer first.
    final media = await server.command({
      'type': 'media_source/resolve_media',
      'media_content_id': 'media-source://elegoo_printer/$entry/${print.id}',
    }, wait: const Duration(minutes: 3)) as Map;
    final sink = to.openWrite();
    var got = 0;
    try {
      await server.fetch('${media['url']}', (bytes, size) {
        sink.add(bytes);
        got += bytes.length;
        progress(size > 0 ? min(1, got / size) : null);
      });
    } finally {
      await sink.close();
    }
  }

  /// Older versions of the integration delete by patterns, and only what is older than a day. A first call tells what it would do.
  @override
  Future<void> delete(PrinterFile file) async {
    if (_actions.contains('delete_file')) {
      await _printerAction('delete_file', {'filename': file.name}, const Duration(minutes: 1));
      return;
    }
    final pattern = file.name.replaceAllMapped(RegExp(r'[*?[]'), (m) => '[${m[0]}]');
    final data = {
      'include': [pattern],
      'older_than_days': 1,
    };
    const wait = Duration(minutes: 1);
    final plan = await _printerAction('cleanup_files', {...data, 'dry_run': true}, wait);
    final found = plan['would_delete'];
    if (found is! List || found.length != 1 || found.single != file.name) {
      throw PrinterException(switch ((plan['skipped'] as Map?)?[file.name]) {
        'younger_than_limit' => 'Home Assistant ne supprime que les fichiers de plus d’un jour.',
        'no_creation_date' => 'L’imprimante ne donne pas la date de ce fichier : Home Assistant refuse alors de le supprimer.',
        'currently_printing' => 'L’imprimante est en train d’imprimer ce fichier.',
        _ => 'Home Assistant n’a pas trouvé ce fichier sur l’imprimante.',
      });
    }
    await _printerAction('cleanup_files', {...data, 'dry_run': false}, wait);
  }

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
