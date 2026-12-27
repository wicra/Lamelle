import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Where the app keeps its things.
class Folders {
  const Folders({required this.library, required this.data, required this.cache});

  /// Path of the engine library, folder that lasts, folder that may be emptied.
  final String library, data, cache;
}

typedef PickedFile = ({String path, String name});

/// Port for what the phone provides: files, texture, background work.
abstract interface class Device {
  Future<Folders> folders();

  /// Files opened with the app from elsewhere (downloads, messages, a web browser).
  Stream<PickedFile> get opened;
  Future<List<PickedFile>> pickModels();

  /// The same among the pictures only.
  Future<List<PickedFile>> pickPictures();

  /// Lets the user choose where a copy goes. False when they changed their mind.
  Future<bool> saveCopy(String path, String name);
  Future<void> share(String path, String name);

  /// Creates the texture the engine draws into, or null where the frames must be read back.
  Future<int?> createTexture(int engine, int width, int height);
  Future<void> resizeTexture(int width, int height);
  Future<void> releaseTexture();

  /// Keeps the app alive with a notification while a long job runs. [percent] null ends it;
  /// [title] is then told to the user if they are elsewhere.
  Future<void> working(String title, int? percent);

  // ---- A print that is followed, see `PrintFollow`

  /// Whether the app goes on while nobody sees it. The iPhone stops it: nothing is followed from there.
  bool get goesOn;

  /// Shows how far it is, and keeps the app awake behind this until [unfollow]. False when the phone may not show it.
  Future<bool> follow(String title, String text, int? percent);
  Future<void> unfollow();

  /// Calls the user.
  /// Takes the place of the one before [about] the same thing.
  Future<void> alert(String title, String text, {String about = ''});

  /// The user touched one of these.
  Stream<void> get recalled;

  /// Shows a page in the web browser. False when there is none.
  Future<bool> browse(Uri address);

  /// Which phone this is, and what it remembers of the last times the app stopped, see `Troubles`.
  Future<Map<String, dynamic>> troubles();

  // ---- The next version of the app, see `Updates`

  /// Whether the app installs its own versions. Not on the iPhone.
  bool get updates;

  /// Whether the connection of the moment may cost money.
  Future<bool> metered();

  /// Whether the phone lets the app install its own versions. [ask] opens the page where the user decides.
  Future<bool> mayInstall({bool ask = false});

  /// Replaces the app with the one in this file. The phone then stops the app: this only comes back when it did not work, with
  /// the reason, or null when the user said no. [usual]: with the installer of the phone, which asks everything itself.
  Future<String?> install(String path, {bool usual = false});

  /// Lets the phone install this file by itself while nobody uses it, or nothing any more. False when it cannot without the user.
  Future<bool> installLater(String? path);
}

/// Android (MainActivity.kt) and the iPhone (Phone.swift).
class PhoneDevice implements Device {
  PhoneDevice() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'opened') _opened.add(_file(call.arguments));
      if (call.method == 'recalled') _recalled.add(null);
    });
  }

  static const _channel = MethodChannel('slicer/device');
  final _opened = StreamController<PickedFile>();
  final _recalled = StreamController<void>();

  static PickedFile _file(dynamic map) => (path: map['path'] as String, name: map['name'] as String);

  @override
  Stream<PickedFile> get opened => _opened.stream;

  @override
  Future<Folders> folders() async {
    final map = (await _channel.invokeMapMethod<String, String>('folders'))!;
    return Folders(library: map['library']!, data: map['data']!, cache: map['cache']!);
  }

  @override
  Future<List<PickedFile>> pickModels() => _pick('*/*');

  @override
  Future<List<PickedFile>> pickPictures() => _pick('image/*');

  Future<List<PickedFile>> _pick(String type) async => [
    for (final file in await _channel.invokeListMethod<dynamic>('pick', {'type': type}) ?? const []) _file(file),
  ];

  @override
  Future<bool> saveCopy(String path, String name) async => await _channel.invokeMethod<bool>('save', {'path': path, 'name': name}) ?? false;

  @override
  Future<void> share(String path, String name) => _channel.invokeMethod('share', {'path': path, 'name': name});

  @override
  Future<int?> createTexture(int engine, int width, int height) =>
      _channel.invokeMethod<int>('texture.create', {'engine': engine, 'width': width, 'height': height});

  @override
  Future<void> resizeTexture(int width, int height) => _channel.invokeMethod('texture.resize', {'width': width, 'height': height});

  @override
  Future<void> releaseTexture() => _channel.invokeMethod('texture.release');

  @override
  Future<void> working(String title, int? percent) => _channel.invokeMethod('working', {'title': title, 'percent': percent});

  @override
  bool get goesOn => Platform.isAndroid;

  @override
  Future<bool> follow(String title, String text, int? percent) async =>
      await _channel.invokeMethod<bool>('follow', {'title': title, 'text': text, 'percent': percent}) ?? false;

  @override
  Future<void> unfollow() => _channel.invokeMethod('unfollow');

  @override
  Future<void> alert(String title, String text, {String about = ''}) => _channel.invokeMethod('alert', {'title': title, 'text': text, 'about': about});

  @override
  Stream<void> get recalled => _recalled.stream;

  @override
  Future<bool> browse(Uri address) async {
    try {
      await _channel.invokeMethod('browse', {'address': '$address'});
      return true;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<Map<String, dynamic>> troubles() async => await _channel.invokeMapMethod<String, dynamic>('troubles') ?? const {};

  @override
  bool get updates => Platform.isAndroid;

  @override
  Future<bool> metered() async => await _channel.invokeMethod<bool>('metered') ?? true;

  @override
  Future<bool> mayInstall({bool ask = false}) async => await _channel.invokeMethod<bool>('install.allowed', {'ask': ask}) ?? false;

  @override
  Future<String?> install(String path, {bool usual = false}) => _channel.invokeMethod<String>('install', {'path': path, 'usual': usual});

  @override
  Future<bool> installLater(String? path) async => await _channel.invokeMethod<bool>('install.later', {'path': path}) ?? false;
}

/// Linux, for development: `SLICER_ENGINE_LIB` gives the library, frames are read back, `zenity` picks files.
class DesktopDevice implements Device {
  DesktopDevice({this.root});

  final String? root;

  @override
  Stream<PickedFile> get opened => const Stream.empty();

  @override
  Future<Folders> folders() async {
    final base = root ?? '${Platform.environment['XDG_DATA_HOME'] ?? '${Platform.environment['HOME']}/.local/share'}/slicer_mobile';
    for (final name in ['data', 'cache']) {
      Directory('$base/$name').createSync(recursive: true);
    }
    return Folders(library: Platform.environment['SLICER_ENGINE_LIB'] ?? 'libslicer_engine.so', data: '$base/data', cache: '$base/cache');
  }

  @override
  Future<List<PickedFile>> pickModels() async {
    final reply = await Process.run('zenity', ['--file-selection', '--multiple', '--separator=\n']);
    return [
      for (final path in (reply.stdout as String).trim().split('\n'))
        if (path.isNotEmpty) (path: path, name: path.split('/').last),
    ];
  }

  @override
  Future<List<PickedFile>> pickPictures() => pickModels();

  @override
  Future<bool> saveCopy(String path, String name) async {
    final reply = await Process.run('zenity', ['--file-selection', '--save', '--filename=$name']);
    final target = (reply.stdout as String).trim();
    if (target.isEmpty) return false;
    await File(path).copy(target);
    return true;
  }

  @override
  Future<void> share(String path, String name) => saveCopy(path, name);

  @override
  Future<int?> createTexture(int engine, int width, int height) async => null;

  @override
  Future<void> resizeTexture(int width, int height) async {}

  @override
  Future<void> releaseTexture() async {}

  @override
  Future<void> working(String title, int? percent) async {}

  @override
  bool get goesOn => true;

  @override
  Future<bool> follow(String title, String text, int? percent) async => true;

  @override
  Future<void> unfollow() async {}

  @override
  Future<void> alert(String title, String text, {String about = ''}) async {}

  @override
  Stream<void> get recalled => const Stream.empty();

  @override
  Future<bool> browse(Uri address) async => (await Process.run('xdg-open', ['$address'])).exitCode == 0;

  @override
  Future<Map<String, dynamic>> troubles() async => {
    'phone': 'PC',
    'system': Platform.operatingSystemVersion,
    'chip': '',
    'memory': 0,
    'stops': const <Object>[],
  };

  @override
  bool get updates => true;

  @override
  Future<bool> metered() async => false;

  @override
  Future<bool> mayInstall({bool ask = false}) async => false;

  @override
  Future<String?> install(String path, {bool usual = false}) async => 'failed';

  @override
  Future<bool> installLater(String? path) async => false;
}
