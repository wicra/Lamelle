import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/engine/engine.dart';
import 'package:slicer_mobile/platform.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/state/updates.dart';
import 'package:slicer_mobile/update/source.dart';

import 'fake_github.dart';
import 'support.dart';

/// Nothing here needs the plate.
class _NoEngine implements SlicerEngine {
  final calls = <String>[];

  @override
  Future<Object?> call(String method, [Json args = const {}]) async {
    calls.add(method);
    return <String, dynamic>{};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The file comes when the test says so.
class _Pieces implements UpdateSource {
  _Pieces(this.content);

  final Stream<List<int>> content;

  @override
  Future<({int start, Stream<List<int>> content})> open(Release release, {int from = 0}) async => (start: from, content: content);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late FakeGitHub github;
  late Directory folder;
  late TestDevice device;
  late Studio studio;
  late List<(UpdateNews, String)> told;

  /// The app as it starts, with what it kept from the last time.
  Updates open({String version = '0.10.0', String token = ''}) {
    final prefs = File('${folder.path}/data/app.json');
    studio = Studio(_NoEngine(), device, Folders(library: '', data: '${folder.path}/data', cache: '${folder.path}/cache'));
    if (prefs.existsSync()) studio.prefs = jsonDecode(prefs.readAsStringSync()) as Json;
    if (token.isNotEmpty) File('${folder.path}/data/updates.json').writeAsStringSync(jsonEncode({'token': token}));
    final updates = studio.updates..version = version;
    updates
      ..source = (() => GitHubReleases(api: github.address, token: updates.key, timeout: const Duration(seconds: 2)))
      ..tell = (news, version) => told.add((news, version));
    return updates;
  }

  File apk([String version = '0.11.0']) => File('${folder.path}/cache/update/$version.apk');

  setUp(() async {
    github = FakeGitHub();
    await github.start();
    folder = Directory.systemTemp.createTempSync('updates');
    for (final name in ['data', 'cache']) {
      Directory('${folder.path}/$name').createSync();
    }
    device = TestDevice(folder.path);
    told = [];
  });
  tearDown(() async {
    await github.stop();
    folder.deleteSync(recursive: true);
  });

  test('versions follow each other by their numbers', () {
    expect(Release.after('0.10.0', '0.9.9'), isTrue);
    expect(Release.after('0.9.9', '0.10.0'), isFalse);
    expect(Release.after('1.0', '0.99.99'), isTrue);
    expect(Release.after('0.10.0', '0.10.0'), isFalse);
    expect(Release.after('0.10.1', '0.10'), isTrue);
    expect(Release.after('0.11.0-beta', '0.11.0'), isFalse);
  });

  test('by itself: finds the version, fetches it, checks it, and lets the phone install it', () async {
    device.quiet = true;
    final updates = open();
    await updates.begin();
    expect([updates.newer!.version, updates.ready, updates.problem], ['0.11.0', true, null]);
    expect(apk().readAsBytesSync(), github.file);
    expect([device.later, told], [apk().path, isEmpty]); // the phone does the rest: nobody is disturbed
    expect(updates.newer!.notes, startsWith('**Mise à jour automatique**\n- L’app'));
    expect(github.leaks, 0);

    // Not again for some hours, nor once it is there.
    github.asked.clear();
    await updates.back();
    expect(github.asked, isEmpty);

    // The new version, some night later.
    final next = open(version: '0.11.0');
    await next.begin();
    expect(
      [next.newer, told, apk().parent.existsSync()],
      [
        null,
        [(UpdateNews.installed, '0.11.0')],
        false,
      ],
    );
    expect(await next.notes(), startsWith('**Mise à jour automatique**'));
    told.clear();
    await open(version: '0.11.0').begin();
    expect(told, isEmpty);
  });

  test('when the user must agree, they are told once', () async {
    final updates = open();
    await updates.begin();
    expect(told, [(UpdateNews.ready, '0.11.0')]);
    await updates.back();
    await updates.check(asked: true);
    await open().begin();
    expect(told, hasLength(1));
  });

  test('mobile data: nothing is fetched by itself', () async {
    device.paid = true;
    var updates = open();
    await updates.begin();
    expect([updates.newer!.version, updates.ready, github.ranges, told], ['0.11.0', false, isEmpty, isEmpty]);
    // Days later, still no Wi-Fi: the user may want to help.
    (studio.prefs['updates'] as Json)['found'] = DateTime.now().subtract(const Duration(days: 4)).toIso8601String();
    await updates.back();
    expect(told, [(UpdateNews.available, '0.11.0')]);
    await updates.download();
    expect(updates.ready, isTrue);

    // Then a Wi-Fi.
    folder.listSync().whereType<Directory>().forEach((d) => d.listSync().forEach((f) => f.deleteSync(recursive: true)));
    updates = open();
    await updates.begin();
    device.paid = false;
    await updates.back();
    expect(updates.ready, isTrue);
  });

  test('the choice of the user', () async {
    final updates = open();
    await updates.setMode(UpdateMode.told);
    expect(
      [updates.newer!.version, updates.ready, told],
      [
        '0.11.0',
        false,
        [(UpdateNews.available, '0.11.0')],
      ],
    );
    github.asked.clear();

    final never = open();
    await never.setMode(UpdateMode.never);
    await never.begin();
    expect([github.asked, never.mode], [isEmpty, UpdateMode.never]);
    expect(never.newer!.version, '0.11.0'); // known, and never spoken of
    expect(told, hasLength(1));
    await never.check(asked: true);
    expect(github.asked, hasLength(1));
  });

  test('up to date, or ahead of what is published', () async {
    for (final version in ['0.11.0', '0.12.0']) {
      final updates = open(version: version);
      await updates.begin();
      expect([updates.newer, updates.problem, updates.checked == null, told], [null, null, false, isEmpty]);
      File('${folder.path}/data/app.json').deleteSync();
    }
    final unknown = open(version: '');
    await unknown.begin();
    await unknown.check(asked: true);
    expect(github.asked, hasLength(2));
    expect(await open(version: '0.10.0').notes(), '- Ce qu’apportait la 0.10.0.');
    expect(await open(version: '0.1.0').notes(), isNull);
  });

  test('a private repository wants a key, which only GitHub gets', () async {
    github.token = 'github_pat_secret';
    var updates = open();
    await updates.begin();
    expect([updates.locked, updates.problem, told], [true, contains('dépôt privé'), isEmpty]);

    await updates.setKey(' wrong ');
    expect([updates.key, updates.locked, updates.problem], ['wrong', true, contains('ne reconnaît pas ce jeton')]);

    await updates.setKey('github_pat_secret');
    expect([updates.locked, updates.problem, updates.newer!.version], [false, null, '0.11.0']);
    await updates.download();
    expect([updates.ready, github.leaks], [true, 0]);
    // Kept apart from what the phone may copy elsewhere.
    expect(File('${folder.path}/data/app.json').readAsStringSync(), isNot(contains('secret')));
    expect(open().key, 'github_pat_secret');
  });

  test('the repository may change its name', () async {
    github.token = 'github_pat_secret';
    final release = await GitHubReleases(api: github.address, repository: FakeGitHub.formerly, token: 'github_pat_secret').latest();
    expect([release.version, github.leaks], ['0.11.0', 0]);
    expect(github.asked, ['${FakeGitHub.formerly}/releases/latest', '${GitHubReleases.home}/releases/latest']);
  });

  test('what may go wrong with GitHub is said clearly', () async {
    final updates = open();
    for (final (code, words) in [(403, 'trop de demandes'), (429, 'trop de demandes'), (503, 'HTTP 503')]) {
      github.refusal = code;
      await updates.check(asked: true);
      expect(updates.problem, contains(words));
      expect([updates.locked, updates.checking], [false, false]);
    }
    github.refusal = null;
    await github.stop();
    await updates.check(asked: true);
    expect(updates.problem, contains('ne répond pas'));
    await github.start();
    await updates.check(asked: true);
    expect([updates.problem, updates.newer!.version], [null, '0.11.0']);
  });

  test('a cut download goes on from where it was left', () async {
    github.cutAt = 120000;
    final updates = open();
    await updates.check(asked: true);
    await updates.download();
    expect([updates.ready, updates.problem], [false, isNotNull]);
    final had = File('${apk().path}.part').lengthSync();
    expect(had, allOf(greaterThan(0), lessThanOrEqualTo(120000)));
    await updates.download();
    expect([updates.ready, updates.problem], [true, null]);
    expect(github.ranges, [null, 'bytes=$had-']);
    expect(apk().readAsBytesSync(), github.file);
  });

  test('a wrong file is never kept', () async {
    github.damaged = true;
    final updates = open();
    await updates.check(asked: true);
    await updates.download();
    expect([updates.ready, updates.problem], [false, contains('abîmé')]);
    expect(apk().parent.listSync(), isEmpty);
    github.damaged = false;
    await updates.download();
    expect([updates.ready, updates.problem], [true, null]);
  });

  test('stopping, and a newer version while one is being fetched', () async {
    github.slow = true;
    final updates = open();
    await updates.check(asked: true);
    final download = updates.download();
    while ((updates.part ?? 0) < .1) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    updates.stopDownload();
    await download.timeout(const Duration(seconds: 1));
    expect([updates.ready, updates.downloading, updates.problem], [false, false, null]);
    expect(File('${apk().path}.part').existsSync(), isTrue);

    github
      ..slow = false
      ..version = '0.12.0'
      ..file = github.file.sublist(1000);
    await updates.check(asked: true);
    await updates.download();
    expect([updates.newer!.version, updates.ready], ['0.12.0', true]);
    expect(apk('0.12.0').parent.listSync().map((f) => f.uri.pathSegments.last), ['0.12.0.apk']);
  });

  test('stopping at the very moment a piece of the file arrives', () async {
    final updates = open();
    await updates.check(asked: true);
    final pieces = StreamController<List<int>>(sync: true);
    updates.source = () => _Pieces(pieces.stream);
    final download = updates.download();
    while (!pieces.hasListener) {
      await Future<void>.delayed(Duration.zero);
    }
    pieces.add([1, 2, 3]);
    updates.stopDownload();
    await download;
    expect([updates.downloading, updates.ready, updates.problem], [false, false, null]);
    await pieces.close();
  });

  test('installing: the plate is saved first, and what the phone answers is explained', () async {
    final updates = open();
    await updates.begin();
    final engine = studio.engine as _NoEngine;
    engine.calls.clear();
    device.installer = (_) async {
      expect(engine.calls, contains('session'));
      return 'storage';
    };
    await updates.install();
    expect([updates.installing, updates.problem, updates.refused], [false, contains('assez de place'), true]);

    device.installer = null; // the user said no
    await updates.install();
    expect([updates.problem, updates.refused, updates.ready], [null, true, true]);
    await updates.install(usual: true);
    expect(device.installed.map((i) => i.$2), [false, false, true]);

    for (final busy in [true, false]) {
      studio.sending = busy;
      expect(updates.obstacle, busy ? contains('envoi') : null);
      studio.sending = false;
      studio.slicing = busy;
      expect(updates.obstacle, busy ? contains('découpe') : null);
      studio.slicing = false;
    }
    studio.slicing = true;
    await updates.install();
    expect(device.installed, hasLength(3));
    studio.slicing = false;

    device.installer = (_) async => 'invalid';
    await updates.install();
    expect([updates.ready, apk().existsSync()], [false, false]);
    await updates.download();
    apk().deleteSync(); // by the phone, which needed room
    await updates.install();
    expect([updates.ready, updates.problem, device.installed.length], [false, contains('effacé'), 4]);
  });

  test('Android stops the app when it is allowed to install: it goes on from there', () async {
    final updates = open();
    await updates.begin();
    told.clear();
    // Stopped while the page of the phone is open.
    await studio.setPref('updates', {...studio.prefs['updates'] as Json, 'installing': '0.11.0'});
    await open().begin();
    expect(told, [(UpdateNews.resumed, '0.11.0')]);
    told.clear();
    await open().begin();
    expect(told, isEmpty);

    // Not stopped.
    expect(await studio.updates.allowed(), isFalse);
    expect(await studio.updates.allowed(ask: true), isTrue);
    expect((studio.prefs['updates'] as Json)['installing'], isNull);
  });
}
