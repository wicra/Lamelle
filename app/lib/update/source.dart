import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../brand.dart';

/// A version of the app that was published.
class Release {
  const Release({required this.version, required this.notes, required this.date, required this.name, required this.size, required this.file, this.sha256});

  Release.fromJson(Map<String, dynamic> j)
    : version = j['version'] as String,
      notes = j['notes'] as String,
      date = DateTime.parse(j['date'] as String),
      name = j['name'] as String,
      size = j['size'] as int,
      file = Uri.parse(j['file'] as String),
      sha256 = j['sha256'] as String?;

  /// Such as "0.11.0".
  final String version;

  /// What it brings, as written in CHANGELOG.md.
  final String notes;
  final DateTime date;

  /// The file to install: its name, its size in bytes, where it is, and what proves that it came whole.
  final String name;
  final int size;
  final Uri file;
  final String? sha256;

  Map<String, dynamic> toJson() => {
    'version': version,
    'notes': notes,
    'date': date.toIso8601String(),
    'name': name,
    'size': size,
    'file': '$file',
    'sha256': ?sha256,
  };

  /// Whether version [a] comes after version [b]: "0.10.0" comes after "0.9.1".
  static bool after(String a, String b) {
    List<int> numbers(String version) => [for (final part in version.split(RegExp('[-+ ]')).first.split('.')) int.tryParse(part) ?? 0];
    final left = numbers(a), right = numbers(b);
    for (var i = 0; i < 3; i++) {
      final difference = (left.elementAtOrNull(i) ?? 0) - (right.elementAtOrNull(i) ?? 0);
      if (difference != 0) return difference > 0;
    }
    return false;
  }
}

/// Message for the user. [locked] when the versions can only be read with a key.
class UpdateException implements Exception {
  const UpdateException(this.message, {this.locked = false});

  final String message;
  final bool locked;

  @override
  String toString() => message;
}

/// Port for the place where the versions of the app are published.
abstract interface class UpdateSource {
  Future<Release> latest();

  /// What a version brought; null when it was never published.
  Future<String?> notes(String version);

  /// The file of a version. It may start later than asked by [from], never after: [start] tells where.
  Future<({int start, Stream<List<int>> content})> open(Release release, {int from = 0});
}

/// The releases of a GitHub [repository]. A private one needs a [token] that may read its content.
class GitHubReleases implements UpdateSource {
  GitHubReleases({Uri? api, this.repository = home, this.token = '', this.timeout = const Duration(seconds: 20)})
    : api = api ?? Uri.parse('https://api.github.com');

  /// Where this app is published: https://github.com/wicra/Lamelle, by its number, which stays when the name changes.
  static const home = '/repositories/1510678191';

  final Uri api;
  final String repository, token;
  final Duration timeout;

  static const _silent = UpdateException('GitHub ne répond pas. Vérifiez la connexion du téléphone.');

  Future<HttpClientResponse> _get(HttpClient http, Uri from, String accept, {int at = 0}) async {
    var uri = from;
    try {
      for (var hop = 0; hop < 6; hop++) {
        final request = await http.getUrl(uri).timeout(timeout);
        request
          ..followRedirects = false
          ..headers.set(HttpHeaders.userAgentHeader, appName)
          ..headers.set(HttpHeaders.acceptHeader, accept);
        // The key is only for GitHub itself, not for where it keeps the files.
        if (token.isNotEmpty && uri.origin == api.origin) request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        if (at > 0) request.headers.set(HttpHeaders.rangeHeader, 'bytes=$at-');
        final response = await request.close().timeout(timeout);
        final next = response.headers.value(HttpHeaders.locationHeader);
        if (!const [301, 302, 303, 307, 308].contains(response.statusCode) || next == null) return response;
        await response.drain<void>().timeout(timeout);
        final to = uri.resolve(next);
        if (uri.scheme == 'https' && to.scheme != 'https') throw const UpdateException('La connexion à GitHub n’est pas sûre.');
        uri = to;
      }
    } on IOException {
      throw _silent;
    } on TimeoutException {
      throw _silent;
    }
    throw _silent;
  }

  UpdateException _refusal(int code) => switch (code) {
    401 => const UpdateException('GitHub ne reconnaît pas ce jeton. Il a peut-être expiré.', locked: true),
    404 => UpdateException(
      token.isEmpty
          ? 'Les versions de l’app sont dans un dépôt privé : il faut un jeton GitHub pour les lire.'
          : 'Ce jeton ne donne pas accès au dépôt de l’app, ou aucune version n’est publiée.',
      locked: true,
    ),
    403 || 429 => const UpdateException('GitHub a reçu trop de demandes de cette connexion. Réessayez dans une heure.'),
    _ => UpdateException('GitHub a répondu par une erreur (HTTP $code). Réessayez plus tard.'),
  };

  Future<Map<String, dynamic>?> _release(String which, {bool maybe = false}) async {
    final http = HttpClient()..connectionTimeout = timeout;
    try {
      final response = await _get(http, api.replace(path: '${api.path}$repository/releases/$which'), 'application/vnd.github+json');
      if (response.statusCode == 404 && maybe) return null;
      if (response.statusCode != 200) throw _refusal(response.statusCode);
      return jsonDecode(await utf8.decodeStream(response).timeout(timeout)) as Map<String, dynamic>;
    } on IOException {
      throw _silent;
    } on TimeoutException {
      throw _silent;
    } on FormatException {
      throw _silent; // the page of a public Wi-Fi, which wants the user to sign in
    } finally {
      http.close(force: true);
    }
  }

  static String _notes(Map<String, dynamic> release) => ((release['body'] as String?) ?? '').replaceAll('\r', '').trim();

  @override
  Future<Release> latest() async {
    final release = (await _release('latest'))!;
    final files = (release['assets'] as List? ?? const []).cast<Map<String, dynamic>>().where((f) => (f['name'] as String).endsWith('.apk'));
    if (files.isEmpty) throw const UpdateException('La dernière version n’a pas de fichier à installer.');
    final file = files.first, digest = file['digest'] as String?;
    return Release(
      version: (release['tag_name'] as String).replaceFirst(RegExp('^v'), ''),
      notes: _notes(release),
      date: DateTime.parse(release['published_at'] as String),
      name: file['name'] as String,
      size: file['size'] as int,
      file: Uri.parse(file['url'] as String),
      sha256: digest != null && digest.startsWith('sha256:') ? digest.substring(7) : null,
    );
  }

  @override
  Future<String?> notes(String version) async {
    final release = await _release('tags/v$version', maybe: true);
    return release == null ? null : _notes(release);
  }

  @override
  Future<({int start, Stream<List<int>> content})> open(Release release, {int from = 0}) async {
    final http = HttpClient()..connectionTimeout = timeout;
    try {
      final response = await _get(http, release.file, 'application/octet-stream', at: from);
      if (response.statusCode != 200 && response.statusCode != 206) throw _refusal(response.statusCode);
      http.close(); // once the last byte is there, or when nobody listens any more
      return (
        start: response.statusCode == 206 ? from : 0,
        content: response.timeout(timeout).handleError((Object _) => throw _silent, test: (e) => e is IOException || e is TimeoutException),
      );
    } catch (_) {
      http.close(force: true);
      rethrow;
    }
  }
}
