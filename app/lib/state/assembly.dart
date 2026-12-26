import 'dart:async';

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import 'studio.dart';

/// One of those that go together: a copy of an object, whatever the plate it is printed on.
class Piece {
  Piece(Json j, this.name) : object = j['object'] as int, instance = j['instance'] as int, plate = j['plate'] as int;

  final int object, instance, plate;

  /// With a number when several have the same one.
  final String name;

  static List<Piece> all(List<dynamic> list) {
    final names = [for (final j in list) (j as Json)['name'] as String], met = <String, int>{};
    return [
      for (final (i, name) in names.indexed)
        Piece(list[i] as Json, names.where((n) => n == name).length == 1 ? name : '$name ${met[name] = (met[name] ?? 0) + 1}'),
    ];
  }
}

/// All the pieces of the project as they go together once printed. What is moved here changes nothing on the plates.
class AssemblyModel extends ChangeNotifier {
  AssemblyModel(this._studio);

  final Studio _studio;

  static const farthest = 3.0;

  bool _open = false;
  List<Piece> pieces = const [];

  /// Something says where they go: a project of the desktop, a cut, or the user. Otherwise they are as on the plates.
  bool known = false;

  /// How many times farther from the middle of all each part is.
  double apart = 1;
  Set<int> hidden = {};
  int? _chosen;
  Grip _grip = Grip.none;

  Piece? get chosen => pieces.where((p) => p.instance == _chosen).firstOrNull;

  /// Whether a finger now shows a face, to put it against that of another piece. [faced]: the first one is known.
  bool joining = false, faced = false;

  /// The handles around the chosen one, which are of no use while it is away from its place.
  Grip get grip => _open && chosen != null && apart == 1 ? _grip : Grip.none;

  /// Worth a look: there is something to put together.
  bool get worth =>
      _studio.plates.all.fold(0, (sum, p) => sum + p.objects) > 1 || _studio.scene.objects.any((o) => o.volumes.where((v) => v.role == Role.part).length > 1);

  /// The view shows them, or the plate again.
  Future<void> show(bool on) async {
    if (on == _open) return;
    _open = on;
    if (on) {
      apart = 1;
      hidden = {};
      _chosen = null;
      _grip = Grip.none;
      joining = faced = false;
      await _look();
    } else {
      await _studio.engine.call('assembly.show');
      await _studio.engine.call('view.select', {'instances': _studio.selection.toList()});
    }
    await _studio.engine.call('view.frame');
  }

  Future<void> _look() async {
    final reply = await _studio.engine.call('assembly.show', {
      'apart': apart,
      'hidden': hidden.toList(),
      'selected': [?_chosen],
      'face': joining && faced,
    }) as Json;
    if (!_open) return;
    pieces = Piece.all(reply['pieces'] as List);
    known = reply['known'] == true;
    if (chosen == null) _chosen = null;
    hidden = hidden.where((id) => pieces.any((p) => p.instance == id)).toSet();
    _tell();
  }

  void _tell() {
    notifyListeners();
    _studio.tell(); // the handles, and the way back
  }

  bool _late = false;
  Future<void>? _looking;

  /// Shows it as it is now: only the last of the changes that came meanwhile.
  Future<void> look() {
    _late = true;
    return _looking ??= _studio
        .run(() async {
          while (_late && _open) {
            _late = false;
            await _look();
          }
        })
        .whenComplete(() => _looking = null);
  }

  Future<void> spread(double to) {
    apart = (to.clamp(1.0, farthest) * 50).round() / 50;
    if (apart != 1) _grip = Grip.none;
    _tell();
    return look();
  }

  Future<void> choose(int? instance) {
    _chosen = _chosen == instance ? null : instance;
    if (_chosen == null) _grip = Grip.none;
    _tell();
    return look();
  }

  /// Two faces to touch: that of the piece that moves, then the one it goes against.
  Future<void> join() {
    joining = !joining;
    faced = false;
    _grip = Grip.none;
    _tell();
    return look();
  }

  /// A finger on the view, in its pixels. [instance]: the piece that is there. Returns true when it was for something.
  Future<bool> touch(double x, double y, int? instance) async {
    if (!joining) {
      await choose(instance);
      return instance != null;
    }
    if (instance == null) return false;
    final at = {'x': x, 'y': y};
    if (!faced || instance == _chosen) {
      final found = await _studio.run(() => _studio.engine.call('assembly.face', at));
      if (found is! int) return false;
      _chosen = found;
      faced = true;
      _tell();
      await look();
      return true;
    }
    final done = await _studio.edit('assembly.join', at);
    if (done) {
      // They come back together: one sees where it went.
      joining = faced = false;
      apart = 1;
    }
    await look();
    if (done) await _studio.engine.call('view.frame');
    return done;
  }

  Future<void> hide(int instance) {
    hidden = {...hidden, instance};
    if (_chosen == instance) _chosen = null;
    return look();
  }

  Future<void> showAll() {
    hidden = {};
    return look();
  }

  /// To move or to turn the chosen one: they all come back together first.
  Future<void> take(Grip grip) async {
    joining = faced = false;
    _grip = _grip == grip ? Grip.none : grip;
    if (apart != 1) {
      apart = 1;
      return look();
    }
    _tell();
  }

  Json get _held => {
    'instances': [_chosen],
  };

  Future<bool> move(List<double> delta) => _edit('assembly.move', {..._held, 'delta': delta});
  Future<bool> turn(List<double> axis, double angle) => _edit('assembly.rotate', {..._held, 'axis': axis, 'angle': angle});

  Future<bool> _edit(String method, Json arguments) async {
    if (chosen == null) return false;
    final done = await _studio.edit(method, arguments);
    await look();
    return done;
  }

  /// Only what was done here, not to undo something one does not see.
  bool get canUndo => const {'Move in the assembly', 'Rotate in the assembly', 'Join in the assembly'}.contains(_studio.scene.undo);

  Future<void> undo() async {
    await _studio.undo();
    await look();
  }

  /// The chosen one, where it is printed.
  Future<void> toPlate() async {
    final piece = chosen;
    if (piece == null) return;
    await _studio.show(Stage.prepare);
    if (piece.plate != _studio.scene.plate) await _studio.plates.show(piece.plate);
    if (_studio.scene.instance(piece.instance) != null) await _studio.select({piece.instance});
  }
}
