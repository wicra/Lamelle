import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import 'studio.dart';

/// Asks the question of the engine ("spiral mode needs one wall, change it?"). Null cancels the change.
typedef Ask = Future<bool?> Function(String question);

/// The settings of one preset (print, one filament, or printer), or what one object or part changes in them.
class SettingsModel extends ChangeNotifier {
  SettingsModel(this.studio, this.type, {this.slot}) : target = const {};
  SettingsModel.object(this.studio, int id) : type = 'print', slot = null, target = {'object': id};
  SettingsModel.volume(this.studio, int id) : type = 'print', slot = null, target = {'volume': id};

  final Studio studio;
  final String type;
  final int? slot;
  final Json target;

  bool get ofObject => target.isNotEmpty;

  /// What the object or part has of its own.
  Map<String, String> get own => {
    for (final object in studio.scene.objects) ...{
      if (object.id == target['object']) ...object.config,
      for (final volume in object.volumes)
        if (volume.id == target['volume']) ...volume.config,
    },
  };

  String text(String key) => own[key] ?? config!.text(key);
  bool modified(String key) => ofObject ? own.containsKey(key) : config!.saved.containsKey(key);

  Map<String, OptionDefinition> definitions = const {};
  List<OptionPage> pages = const [];
  ConfigValues? config;
  bool _disposed = false;

  static final _definitions = <(SlicerEngine, String), Map<String, OptionDefinition>>{};
  static final _pages = <(SlicerEngine, String), List<OptionPage>>{};

  Json get _target => {'type': type, 'slot': ?slot};

  Future<void> load() async {
    await null; // called while the screen is being built
    await studio.run(_load);
  }

  static Future<Map<String, OptionDefinition>> definitionsOf(SlicerEngine engine, String type) async => _definitions[(engine, type)] ??= {
    for (final d in await engine.call('definitions', {'type': type}) as List) (d as Json)['key'] as String: OptionDefinition(d),
  };

  Future<void> _load() async {
    definitions = await definitionsOf(studio.engine, type);
    pages = _pages[(studio.engine, type)] ??= [
      for (final p in await studio.engine.call('layout', {'type': type}) as List) OptionPage(p as Json),
    ];
    await _reload();
  }

  Future<void> _reload() async {
    config = ConfigValues(await studio.engine.call('config', _target) as Json);
    if (!_disposed) notifyListeners();
  }

  Future<void> reload() => studio.run(_reload);

  /// Sets one value; [value] null goes back to the saved one.
  Future<void> set(String key, Object? value, Ask ask) => ofObject ? _setOwn(key, value) : _setPreset(key, value, ask);

  Future<void> _setOwn(String key, Object? value) async {
    await studio.edit('object.config', {...target, 'key': key, 'value': value});
    if (!_disposed) notifyListeners();
  }

  Future<void> _setPreset(String key, Object? value, Ask ask) => studio.run(() async {
    final values = {key: value ?? config!.saved[key]};
    if (values[key] == null) return;
    final answers = <bool>[];
    while (true) {
      final reply = await studio.engine.call('config.set', {..._target, 'values': values, if (answers.isNotEmpty) 'answers': answers}) as Json;
      final question = reply['question'] as String?;
      if (question == null) {
        for (final message in reply['messages'] as List) {
          studio.notify(message as String);
        }
        break;
      }
      final answer = await ask(question);
      if (answer == null) break;
      answers.add(answer);
    }
    await _reload();
    await studio.refreshPresets();
  });

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
