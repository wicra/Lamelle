import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../engine/engine.dart';
import '../update/source.dart';
import 'studio.dart';

/// How the app keeps itself up to date.
enum UpdateMode {
  automatic('Automatiques', 'Téléchargées en Wi-Fi, puis installées quand le téléphone ne sert pas. Android peut demander votre accord.'),
  told('Me prévenir', 'Rien n’est téléchargé sans vous.'),
  never('Jamais', 'Vous cherchez vous-même les nouvelles versions.');

  const UpdateMode(this.label, this.meaning);

  final String label, meaning;
}

/// What the user should hear about: a version to fetch, to install, the one they were installing, the one now in place.
enum UpdateNews { available, ready, resumed, installed }

/// Finds, fetches and installs the next version of the app. Never during a slicing or a transfer, and always with the plate kept.
class Updates extends ChangeNotifier {
  Updates(this._studio);

  final Studio _studio;

  /// The version of this app, such as "0.10.0". Empty on the computer of a developer: nothing is then newer.
  String version = const String.fromEnvironment('APP_VERSION').split(' ').first;

  /// Where versions come from; the tests have their own.
  late UpdateSource Function() source = () => GitHubReleases(api: _server, token: key);

  /// The version to install, when there is a newer one. [ready] once its file is there, whole.
  Release? newer;
  bool ready = false;

  bool checking = false, installing = false;

  /// How much of it is there, while it is being fetched.
  double? part;
  bool get downloading => part != null;

  /// What went wrong, for the user. [locked]: a key would help. [refused]: the phone did not install it, its own installer may.
  String? problem;
  bool locked = false, refused = false;

  void Function(UpdateNews news, String version)? tell;

  // ---- What is kept: the choice of the user, the last version seen, what they were already told

  Json get _memory => _studio.prefs['updates'] as Json? ?? const {};
  Future<void> _remember(Json news) => _studio.setPref('updates', {..._memory, ...news});

  DateTime? _date(String key) => DateTime.tryParse(_memory[key] as String? ?? '');
  static bool _within(Duration time, DateTime? date) {
    final since = date == null ? null : DateTime.now().difference(date);
    return since != null && !since.isNegative && since < time;
  }

  /// The last time the versions could be read.
  DateTime? get checked => _date('checked');

  UpdateMode get mode => UpdateMode.values.asNameMap()[_memory['mode']] ?? UpdateMode.automatic;

  Future<void> setMode(UpdateMode mode) async {
    await _remember({'mode': mode.name});
    notifyListeners();
    if (mode != UpdateMode.automatic) await _studio.device.installLater(null);
    if (mode != UpdateMode.never) await check();
  }

  // ---- The key of a private repository. In its own file, which the backups of the phone leave out

  File get _keyFile => File('${_studio.folders.data}/updates.json');
  late Json _access = () {
    try {
      return jsonDecode(_keyFile.readAsStringSync()) as Json;
    } catch (_) {
      return <String, dynamic>{};
    }
  }();

  String get key => _access['token'] as String? ?? '';

  /// Another place than GitHub: the test on an emulated phone has its own.
  Uri? get _server => Uri.tryParse(_access['server'] as String? ?? '-')?.takeIfAbsolute;

  Future<void> setKey(String key) async {
    _access = {..._access, 'token': key.trim()};
    await Studio.writeJson(_keyFile, _access);
    await check(asked: true);
  }

  // ---- Start

  bool _begun = false;

  /// Once the plate is on the screen.
  Future<void> begin() async {
    if (_begun || version.isEmpty || !_studio.device.updates) return;
    _begun = true;
    final before = _memory['version'] as String?, installing = _memory['installing'];
    await _remember({'version': version, 'installing': null});
    if (before != null && Release.after(version, before)) tell?.call(UpdateNews.installed, version);
    // What was found the last time holds without a connection.
    if (_memory['release'] case final Json known) {
      final release = Release.fromJson(known);
      if (Release.after(release.version, version)) {
        newer = release;
        ready = _file(release).existsSync();
        notifyListeners();
        // Android stops the app when the user lets it install its versions: they come back here with one step left.
        if (ready && installing == release.version) tell?.call(UpdateNews.resumed, release.version);
      } else if (_folder.existsSync()) {
        await _folder.delete(recursive: true);
      }
    }
    await check();
  }

  /// What the present version brought: kept when it was found from here, or read again.
  Future<String?> notes() async {
    if (_memory['release'] case {'version': final String of, 'notes': final String text} when of == version) return text;
    return source().notes(version);
  }

  // ---- Search

  static const _often = Duration(hours: 6);

  /// Looks for a newer version. By itself: from time to time, and in silence when it cannot.
  Future<void> check({bool asked = false}) async {
    if (version.isEmpty || checking || downloading || installing) return;
    if (asked || (mode != UpdateMode.never && !_within(_often, checked))) await _search(asked: asked);
    if (!asked) await _go();
  }

  Future<void> _search({required bool asked}) async {
    checking = true;
    problem = null;
    notifyListeners();
    try {
      final release = await source().latest();
      final next = Release.after(release.version, version) ? release : null;
      if (next != null && next.version != newer?.version) await _remember({'found': DateTime.now().toIso8601String()});
      newer = next;
      ready = next != null && _file(next).existsSync();
      locked = refused = false;
      await _remember({'checked': DateTime.now().toIso8601String(), 'release': ?next?.toJson()});
    } on UpdateException catch (e) {
      locked = e.locked;
      if (asked || locked) problem = e.message; // only the page about versions shows it
    } finally {
      checking = false;
      notifyListeners();
    }
  }

  bool _going = false;

  /// What comes next without the user: the file when it costs nothing, then its installation when the phone allows it.
  Future<void> _go() async {
    final release = newer;
    if (release == null || mode == UpdateMode.never || _going) return;
    _going = true;
    try {
      var quiet = false;
      if (mode == UpdateMode.automatic) {
        if (!ready && !await _studio.device.metered()) await download(asked: false);
        if (newer != release) return;
        quiet = !ready || await _studio.device.installLater(_file(release).path);
      }
      // It is on its way. After a few days without a Wi-Fi, or without a quiet night, the user may want to help.
      if (quiet && _within(const Duration(days: 3), _date('found'))) return;
      if (tell == null || _memory['told'] == release.version) return;
      await _remember({'told': release.version});
      tell!(ready ? UpdateNews.ready : UpdateNews.available, release.version);
    } finally {
      _going = false;
    }
  }

  // ---- Download

  Directory get _folder => Directory('${_studio.folders.cache}/update');
  File _file(Release release) => File('${_folder.path}/${release.version}.apk');
  StreamIterator<List<int>>? _content;
  bool _stopped = false;

  void stopDownload() {
    _stopped = true;
    unawaited(_content?.cancel());
  }

  /// Goes on from where it was left.
  Future<void> download({bool asked = true}) async {
    final release = newer;
    if (release == null || downloading || ready || installing) return;
    final whole = _file(release), partial = File('${whole.path}.part');
    problem = null;
    _stopped = false;
    part = 0;
    notifyListeners();
    try {
      await _folder.create(recursive: true);
      for (final other in _folder.listSync()) {
        if (other.path != partial.path) await other.delete(recursive: true);
      }
      var size = partial.existsSync() ? await partial.length() : 0;
      if (size != release.size) size = await _fetch(release, partial, size < release.size ? size : 0);
      if (_stopped) return;
      if (size < release.size) throw const UpdateException('La connexion a été coupée. Le téléchargement reprendra où il en est.');
      if (size > release.size || !await _isWhole(partial.path, release.sha256)) {
        await partial.delete();
        throw const UpdateException('Le fichier reçu est abîmé. Recommencez le téléchargement.');
      }
      await partial.rename(whole.path);
      ready = true;
    } on UpdateException catch (e) {
      locked = e.locked;
      if (asked) problem = e.message;
    } on FileSystemException {
      if (asked) problem = 'Il n’y a pas assez de place sur le téléphone pour la nouvelle version.';
    } finally {
      part = null;
      notifyListeners();
    }
  }

  /// Returns how many bytes are there.
  Future<int> _fetch(Release release, File partial, int had) async {
    final (:start, :content) = await source().open(release, from: had);
    final pieces = _content = StreamIterator(content);
    var size = start, told = -1;
    final out = await partial.open(mode: start == 0 ? FileMode.write : FileMode.append);
    try {
      while (!_stopped && size <= release.size && await pieces.moveNext()) {
        final piece = pieces.current; // no longer there once stopped
        await out.writeFrom(piece);
        size += piece.length;
        final now = (size * 100 / release.size).floor();
        if (now == told) continue;
        told = now;
        part = size / release.size;
        notifyListeners();
      }
      await out.flush();
    } finally {
      _content = null;
      await out.close();
      await pieces.cancel();
    }
    return size;
  }

  static Future<bool> _isWhole(String path, String? expected) async =>
      expected == null || await Isolate.run(() async => '${await sha256.bind(File(path).openRead()).first}') == expected.toLowerCase();

  // ---- Installation

  /// Why it must wait, for the user.
  String? get obstacle => _studio.slicing || _studio.advisor.running
      ? 'Possible dès que la découpe sera finie.'
      : _studio.sending
      ? 'Possible dès que l’envoi à l’imprimante sera fini.'
      : null;

  /// Whether the phone lets the app install its versions. [ask] opens the page where the user decides: Android may then stop the app.
  Future<bool> allowed({bool ask = false}) async {
    if (!ask) return _studio.device.mayInstall();
    await _studio.saveNow(whole: true);
    await _remember({'installing': newer?.version});
    final may = await _studio.device.mayInstall(ask: true);
    await _remember({'installing': null});
    return may;
  }

  static const _refusals = {
    'blocked': 'Le téléphone a bloqué l’installation.',
    'conflict':
        'Cette version n’est pas signée avec la même clé que la vôtre : Android refuse de l’installer par-dessus. Enregistrez vos projets ailleurs, '
        'désinstallez l’app, puis installez la nouvelle version.',
    'incompatible': 'Cette version ne convient pas à ce téléphone.',
    'invalid': 'Android ne reconnaît pas ce fichier. Recommencez le téléchargement.',
    'older': 'Vous avez déjà une version plus récente.',
    'storage': 'Il n’y a pas assez de place sur le téléphone.',
    'failed': 'L’installation n’a pas abouti.',
  };

  int _attempt = 0;

  /// The phone stops the app to replace it: this only ends when it did not work.
  Future<void> install({bool usual = false}) async {
    final release = newer;
    if (release == null || !ready || installing || obstacle != null) return;
    final attempt = ++_attempt;
    installing = true;
    problem = null;
    notifyListeners();
    String? reason;
    try {
      if (!_file(release).existsSync()) {
        ready = false;
        throw const UpdateException('Le téléphone a effacé le fichier pour faire de la place. Téléchargez-le de nouveau.');
      }
      await _studio.saveNow(whole: true);
      reason = await _studio.device.install(_file(release).path, usual: usual);
      if (reason == 'invalid') {
        await _file(release).delete();
        ready = false;
      }
    } on UpdateException catch (e) {
      problem = e.message;
    } on PlatformException {
      reason = 'failed';
    }
    if (attempt != _attempt) return;
    problem ??= reason == null ? null : _refusals[reason] ?? _refusals['failed'];
    refused = ready;
    installing = false;
    notifyListeners();
  }

  /// The app is in front again. Its replacement takes some seconds, unless the question of the phone was left without an answer.
  Future<void> back() async {
    if (!installing) return check();
    final attempt = _attempt;
    await Future<void>.delayed(const Duration(seconds: 40));
    if (!installing || attempt != _attempt) return;
    _attempt++;
    installing = false;
    refused = true;
    notifyListeners();
  }
}

extension on Uri {
  Uri? get takeIfAbsolute => hasScheme && host.isNotEmpty ? this : null;
}
