import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:slicer_mobile/update/source.dart';

/// A stand-in GitHub with one published version, kept private or not. Files are on another server, as those of GitHub.
class FakeGitHub {
  late HttpServer _api, _files;
  late Uri address;

  String version = '0.11.0';
  String notes = '**Mise à jour automatique**\r\n- L’app se tient **à jour** seule.\r\n- Un dessin sur une pièce.\r\n\r\n**Corrigé**\r\n- Une panne.';
  Uint8List file = Uint8List.fromList([for (var i = 0; i < 300000; i++) (i * 7) % 251]);

  /// The key that a private repository wants.
  String? token;

  /// What GitHub answers instead of the versions.
  int? refusal;

  /// The file is cut after so many bytes, once; or its content is wrong; or it comes slowly.
  int? cutAt;
  bool damaged = false, slow = false;

  final asked = <String>[];

  /// Where each download started.
  final ranges = <String?>[];
  int leaks = 0;

  static const _repository = GitHubReleases.home;

  /// Another address of the repository: a name it had before.
  static const formerly = '/repos/wicra/Ancien-nom';

  Future<void> start() async {
    _api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
      ..listen(_answer);
    address = Uri.parse('http://127.0.0.1:${_api.port}');
    _files = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
      ..listen(_give);
  }

  Future<void> stop() async {
    await _api.close(force: true);
    await _files.close(force: true);
  }

  Map<String, dynamic> _release(String version) => {
    'tag_name': 'v$version',
    'body': version == this.version ? notes : '- Ce qu’apportait la $version.',
    'published_at': '2027-01-03T09:30:00Z',
    'assets': [
      {'name': 'sommes.txt', 'size': 80, 'url': '$address$_repository/releases/assets/1', 'digest': null},
      {'name': 'Lamelle-$version.apk', 'size': file.length, 'url': '$address$_repository/releases/assets/2', 'digest': 'sha256:${sha256.convert(file)}'},
    ],
  };

  Future<void> _answer(HttpRequest request) async {
    final path = request.uri.path, response = request.response;
    asked.add(path);
    if (request.headers.value('user-agent') != 'Lamelle') leaks++;
    if (path.startsWith(formerly)) {
      response
        ..statusCode = 301
        ..headers.set('location', '$address${path.replaceFirst(formerly, _repository)}');
      return response.close();
    }
    final known = token == null || request.headers.value('authorization') == 'Bearer $token';
    if (refusal != null || !known) {
      response.statusCode = refusal ?? (request.headers.value('authorization') == null ? 404 : 401);
    } else if (path == '$_repository/releases/latest') {
      response.write(jsonEncode(_release(version)));
    } else if (path == '$_repository/releases/tags/v0.10.0') {
      response.write(jsonEncode(_release('0.10.0')));
    } else if (path == '$_repository/releases/assets/2' && request.headers.value('accept') == 'application/octet-stream') {
      response
        ..statusCode = 302
        ..headers.set('location', 'http://127.0.0.1:${_files.port}/file?signature=1');
    } else {
      response.statusCode = 404;
    }
    await response.close();
  }

  Future<void> _give(HttpRequest request) async {
    final response = request.response, range = request.headers.value('range');
    ranges.add(range);
    if (request.headers.value('authorization') != null) leaks++;
    final start = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range ?? '')?[1] ?? '0');
    final whole = damaged ? Uint8List(file.length) : file;
    final cut = cutAt;
    cutAt = null;
    response
      ..statusCode = start > 0 ? 206 : 200
      ..contentLength = whole.length - start
      ..bufferOutput = false;
    try {
      const piece = 20000;
      for (var at = start; at < whole.length; at += piece) {
        final end = at + piece < whole.length ? at + piece : whole.length;
        if (cut != null && end > cut) break; // closing before the end breaks the connection
        response.add(whole.sublist(at, end));
        await response.flush();
        // Slower and slower: it must not be over before the test looks at it.
        if (slow) await Future<void>.delayed(Duration(milliseconds: at < whole.length * .4 ? 150 : 3000));
      }
      await response.close();
    } on Exception catch (_) {
      // The app stopped listening.
    }
  }
}
