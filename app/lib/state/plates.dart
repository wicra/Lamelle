import 'dart:async';
import 'dart:io';

import '../engine/engine.dart';
import '../engine/models.dart';
import 'studio.dart';

/// The plates of the project. One is on the screen; the engine keeps the others, with their objects and their slicing.
class Plates {
  Plates(this.studio);

  final Studio studio;

  List<PlateInfo> get all => studio.scene.plates;
  bool get several => all.length > 1;

  /// Those with something to print, and those among them that are not sliced, or no longer.
  Iterable<PlateInfo> get filled => all.where((p) => !p.isEmpty);
  Iterable<PlateInfo> get waiting => filled.where((p) => p.sliced?.fresh != true);

  /// "Plateau 2", unless the user gave it a name, or it holds a G-code.
  String nameOf(int index) => all[index].title.isEmpty ? 'Plateau ${index + 1}' : all[index].title;

  /// Puts another plate on the screen: its layers, if the ones of this plate are there and it is sliced.
  Future<void> show(int index) async {
    if (studio.slicing || index == studio.scene.plate || index < 0 || index >= all.length) return;
    if (studio.painting != null) await studio.endPainting();
    await studio.run(() => bring(all[index].id));
    unawaited(studio.engine.call('view.frame'));
  }

  /// The same, inside another action. Answers with its number.
  Future<int> bring(int id) async {
    final index = all.indexWhere((p) => p.id == id);
    if (index != studio.scene.plate) await studio.adoptScene(await studio.engine.call('plate.select', {'plate': index}) as Json, changed: false);
    return index;
  }

  Future<bool> add() => studio.edit('plate.add');
  Future<bool> duplicate(int index) => studio.edit('plate.duplicate', {'plate': index});
  Future<bool> delete(int index) => studio.edit('plate.delete', {'plate': index});
  Future<bool> rename(int index, String name) => studio.edit('plate.rename', {'plate': index, 'name': name});
  Future<bool> lock(int index, {required bool locked}) => studio.edit('plate.lock', {'plate': index, 'locked': locked});
  Future<bool> order(int index, int to) => studio.edit('plate.order', {'plate': index, 'to': to});

  /// Gives a plate its own value of a setting. Null: the same as the others.
  Future<bool> set(int index, String key, Object? value) => studio.edit('plate.config', {'plate': index, 'key': key, 'value': value});

  /// Everything on as few plates as possible.
  Future<bool> arrange() => studio.edit('plates.arrange');

  /// Takes the selection to another plate, or to a new one. The user stays here.
  Future<void> moveSelection([int? to]) async {
    final count = studio.selection.length;
    if (!await studio.edit('plate.move', {...studio.target, 'plate': ?to})) return;
    final index = to ?? all.length - 1;
    studio.notify('${count > 1 ? '$count objets déplacés' : 'Objet déplacé'} : ${nameOf(index)}.', action: (label: 'Voir', onTap: () => show(index)));
  }

  /// A picture of each plate that holds something. The files of the last time are gone.
  Future<List<File?>> pictures() async => [
    for (final path in await studio.engine.call('plates.pictures', {'folder': '${studio.folders.cache}/plates'}) as List)
      path == '' ? null : File(path as String),
  ];
}
