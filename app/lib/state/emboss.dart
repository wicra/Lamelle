import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import 'picture.dart';
import 'studio.dart';

/// How a text or a drawing lies on its object.
enum Drape {
  flat('À plat'),
  surface('Suit la surface'),
  around('Fait le tour'),

  /// Straight letters around the object, from the projects of a computer.
  letters('Lettre par lettre');

  const Drape(this.label);

  final String label;
}

enum Side { left, center, right }

/// A text or a drawing as the user wants it, wherever it is.
@immutable
class Inscription {
  const Inscription({
    this.text = '',
    this.drawn = false,
    this.name = '',
    this.svg,
    this.size = 10,
    this.depth = 1,
    this.role = Role.part,
    this.drape = Drape.surface,
    this.angle = 0,
    this.font = '',
    this.bold = 0,
    this.skew = 0,
    this.gap = 0,
    this.lineGap = 0,
    this.side = Side.center,
    this.extruder = 0,
  });

  /// As the engine tells one that is on the plate.
  factory Inscription.of(Json j) {
    double number(Object? v) => (v as num? ?? 0).toDouble();
    final style = j['style'] as Json? ?? const {};
    return Inscription(
      text: j['text'] as String? ?? '',
      drawn: j['text'] == null,
      name: j['file'] as String? ?? j['name'] as String,
      size: number(j['size']),
      depth: number(j['depth']),
      role: Role.values.byName(j['type'] as String),
      drape: Drape.values.byName(j['wrap'] as String),
      angle: number(j['angle']),
      font: j['font'] as String? ?? '',
      bold: number(style['bold']),
      skew: number(style['skew']),
      gap: number(style['gap']),
      lineGap: number(style['lineGap']),
      side: Side.values.asNameMap()[style['align']] ?? Side.center,
    );
  }

  final String text;

  /// A drawing, with the name of its file. [svg] is where that file is, when it was just chosen.
  final bool drawn;
  final String name;
  final String? svg;

  /// Height of the capitals, or width of the drawing. How far it goes out or in. In mm.
  final double size, depth;

  /// Added to the object, cut out of it, or level with it in another colour.
  final Role role;
  final Drape drape;

  /// Turned from the vertical, in degrees.
  final double angle;

  /// Path of the font. Empty: the one of the app.
  final String font;

  /// Added on each side of the strokes, in mm.
  final double bold;
  final double skew;

  /// More room between letters and between lines, as a share of the size of the font.
  final double gap, lineGap;
  final Side side;

  /// Its filament, from 1. 0: that of the object.
  final int extruder;

  bool get empty => !drawn && text.trim().isEmpty;
  bool get severalLines => text.trim().contains('\n');

  Inscription copyWith({
    String? text,
    bool? drawn,
    String? name,
    ValueGetter<String?>? svg,
    double? size,
    double? depth,
    Role? role,
    Drape? drape,
    double? angle,
    String? font,
    double? bold,
    double? skew,
    double? gap,
    double? lineGap,
    Side? side,
    int? extruder,
  }) => Inscription(
    text: text ?? this.text,
    drawn: drawn ?? this.drawn,
    name: name ?? this.name,
    svg: svg == null ? this.svg : svg(),
    size: size ?? this.size,
    depth: depth ?? this.depth,
    role: role ?? this.role,
    drape: drape ?? this.drape,
    angle: angle ?? this.angle,
    font: font ?? this.font,
    bold: bold ?? this.bold,
    skew: skew ?? this.skew,
    gap: gap ?? this.gap,
    lineGap: lineGap ?? this.lineGap,
    side: side ?? this.side,
    extruder: extruder ?? this.extruder,
  );

  Json get request => {
    if (drawn) ...{'svg': ?svg, 'name': name},
    if (!drawn) ...{
      'text': text,
      'font': font,
      'style': {'bold': bold, 'skew': skew, 'gap': gap, 'lineGap': lineGap, 'align': side.name},
    },
    'size': size,
    'depth': depth,
    'type': role.name,
    'wrap': drape.name,
    'angle': angle,
    'extruder': extruder,
  };
}

/// A font to write with: what the engine is told, how the user knows it, and where it is.
typedef Typeface = ({String path, String name, String file});

/// Puts a text or a drawing on an object, and changes it as the user types.
class EmbossModel extends ChangeNotifier {
  EmbossModel(this.studio);

  final Studio studio;

  /// What is on the plate, or will be. Its look stays from one text to the next.
  Inscription draft = const Inscription();

  /// The part it is, once on the plate.
  int? volume;

  /// The object is this text, and nothing else.
  bool alone = false;

  /// Letters that no font has. How much of it is beside the object, and how much is too thin for the nozzle: 1 for all.
  String missing = '';
  double beside = 0, thin = 0;

  /// It could not follow the surface.
  bool flattened = false;

  /// It is on one flat face: every way to lie on it is the same.
  bool flat = false;

  /// Its font, or its drawing, stayed on the computer that made it.
  String? lost;

  /// Why the last change was refused.
  String? problem;

  /// What is typed replaces the whole text.
  bool fresh = false;

  int? _instance;
  bool get open => _instance != null;
  SceneObject? get _object => open ? studio.scene.objectOf(_instance!) : null;

  /// The parts it was after each change: undoing brings one of these back.
  final _ids = <int>{};

  /// The texts and drawings that were on the object the last time.
  Set<int> _there = const {};

  // ---- Which one

  /// The scene is the answer to a change made here.
  bool _own = false;

  /// Starts with this object, or follows it.
  void begin(SceneInstance held) {
    final before = _there;
    _there = {
      for (final v in studio.scene.objectOf(held.id)!.volumes)
        if (v.stamp != null) v.id,
    };
    if (_own) return;
    _last = null;
    if (_instance != held.id) {
      _forget();
      _instance = held.id;
      draft = draft.copyWith(size: (_widest / 5).clamp(3.0, 10.0).roundToDouble());
      if (fonts.isEmpty) unawaited(loadFonts());
      final only = _object!.volumes.singleOrNull;
      if (only?.stamp != null) unawaited(take(only!.id));
    } else if (volume != null) {
      // Something else changed the plate, or the user went back.
      final now = _object!.volumes.where((v) => _ids.contains(v.id)).firstOrNull;
      now == null ? _forget() : unawaited(take(now.id));
    } else if (draft.empty) {
      // And forth.
      final back = _there.difference(before).lastOrNull;
      if (back != null) unawaited(take(back));
    }
    notifyListeners();
  }

  double get _widest => _object!.instances.first.size.take(2).reduce(math.max);

  void end() {
    if (!open) return;
    _instance = null;
    _forget();
  }

  /// Back to nothing written, with the same look.
  void _forget() {
    _reset();
    _ids.clear();
    volume = null;
    alone = false;
    draft = Inscription(
      size: draft.drawn ? const Inscription().size : draft.size,
      depth: draft.depth,
      role: draft.role,
      drape: draft.drape == Drape.letters ? Drape.around : draft.drape,
      font: draft.font,
      bold: draft.bold,
      skew: draft.skew,
      gap: draft.gap,
      lineGap: draft.lineGap,
      side: draft.side,
      extruder: draft.extruder > studio.presets.filaments.length ? 0 : draft.extruder,
    );
  }

  /// What waited no longer matters, nor does the answer to what is on its way.
  void _reset() {
    ++_turn;
    _kind = _last = null;
    _to = _place = null;
    _like = null;
    fresh = false;
    _clean();
  }

  void _clean() {
    missing = '';
    beside = thin = 0;
    flattened = flat = false;
    lost = problem = null;
  }

  /// Another one on the same object.
  void another() {
    _forget();
    notifyListeners();
  }

  /// One that is already on the plate comes in hand.
  Future<void> take(int id) async {
    _reset();
    if (!_ids.contains(id)) _ids.clear();
    _ids.add(id);
    volume = id;
    final turn = _turn;
    final state = await studio.run(() => studio.engine.call('emboss.of', {'volume': id, 'instance': _instance}));
    final part = studio.scene.volume(id);
    if (state is! Json || turn != _turn || part == null) return;
    alone = state['alone'] == true;
    flat = state['flat'] == true;
    draft = Inscription.of(state).copyWith(extruder: part.filament);
    if (state['fontHere'] == false) {
      lost = 'La police « ${state['fontName']} » n’est pas sur ce téléphone : changer ce texte l’écrira avec une autre.';
    } else if (state['fileHere'] == false) {
      lost = 'Le fichier de ce dessin n’est pas dans le projet : choisissez-le de nouveau pour le changer.';
    }
    notifyListeners();
  }

  /// Opens the tool on a text or a drawing.
  Future<void> edit(int id, {int? instance}) async {
    await studio.select({instance ?? studio.scene.objectWith(id)!.instances.first.id});
    await studio.setTool(Tool.text);
    if (volume != id) await take(id);
  }

  /// A text that is an object by itself, to type over.
  Future<void> add() => studio.run(() async {
    final reply = await studio.engine.call('emboss', const Inscription(text: 'Texte', size: 20, depth: 3).request) as Json;
    await studio.adoptScene(reply);
    if (reply['note'] case final String note) studio.notify(note);
    await edit(reply['volume'] as int);
    await studio.engine.call('view.frame');
    fresh = true;
    notifyListeners();
  });

  // ---- Changes

  /// One at a time, and only the last of those that wait: the text follows the keyboard and the sliders as fast as it can.
  Future<void>? _job;

  /// What the user is changing, as "size". The next change of the same kind is undone with it.
  String? _kind, _last;

  /// Where it has to go. Before it is written, where it will be.
  Hit? _to, _place;

  /// The one it is a copy of, on another object.
  int? _like;
  int _turn = 0;

  void write(String text) => change('text', draft.copyWith(text: text));

  void change(String kind, Inscription next) {
    draft = next;
    fresh = false;
    notifyListeners();
    if (next.empty) return;
    _kind = kind;
    unawaited(_work());
  }

  /// Level with the object, it is only seen in another colour.
  void setRole(Role role) {
    var filament = draft.extruder;
    if (role == Role.modifier) {
      final own = _object!.extruder;
      if (studio.presets.filaments.length < 2) {
        return studio.notify('À fleur, il faut un second filament pour le voir.', action: (label: 'Ajouter', onTap: () => unawaited(studio.addFilament())));
      }
      if (filament == 0 || filament == own) filament = own == 1 ? 2 : 1;
    }
    change('role', draft.copyWith(role: role, extruder: filament));
  }

  /// Smaller, until all of it is on the object.
  Future<void> shrink() async {
    for (var i = 0; i < 16 && beside > .01 && draft.size > 1; i++) {
      change('size', draft.copyWith(size: draft.size * .85));
      await _job;
    }
  }

  Future<void> _work() => _job ??= _changes().whenComplete(() => _job = null);

  Future<void> _changes() async {
    while (open && (_kind != null || _to != null)) {
      if (_to case final to? when volume != null) {
        _to = null;
        await _tell('place', 'emboss.place', {'volume': volume, 'instance': to.instance, 'point': to.point, 'normal': to.normal});
      } else {
        final kind = _kind ?? 'text';
        _kind = _to = null;
        await _tell(kind, 'emboss', {
          ...draft.request,
          if (!alone) 'instance': _instance,
          'volume': ?(volume ?? _like),
          if (_place case final place?) ...{'point': place.point, 'normal': place.normal},
          'more': volume != null && _last == kind && kind != 'drawing',
        });
      }
    }
  }

  Future<void> _tell(String kind, String method, Json arguments) async {
    final turn = _turn;
    String? refused;
    final reply = await studio.run(() async {
      try {
        return await studio.engine.call(method, arguments);
      } on EngineException catch (e) {
        if (e.internal) rethrow;
        refused = Studio.words(e.message);
      }
    });
    if (reply is! Json) {
      if (turn == _turn) problem = refused;
      return notifyListeners();
    }
    if (turn == _turn) {
      final now = reply['emboss'] as Json;
      _clean();
      volume = now['volume'] as int;
      _ids.add(volume!);
      _place = _like = null;
      _last = kind;
      alone = now['alone'] == true;
      missing = now['missing'] as String;
      beside = (now['beside'] as num).toDouble();
      thin = (now['thin'] as num).toDouble();
      flat = now['flat'] == true;
      flattened = reply['note'] == 'emboss-flat';
      // Its file is in the project from now on. Where it went may have turned it, unless the user just did.
      if (_kind == null) draft = draft.copyWith(svg: () => null, angle: (now['angle'] as num).toDouble());
    }
    _own = open;
    final adopted = studio.adoptScene(reply);
    _own = false;
    if (reply['note'] case final String note when note != 'emboss-flat') studio.notify(note);
    await adopted;
    if (alone) await studio.engine.call('view.approach', {'again': true});
    notifyListeners();
  }

  Future<void> remove() => studio.edit(
    'delete',
    alone
        ? {
            'instances': [_instance],
          }
        : {'volume': volume},
  );

  // ---- Where

  Future<void> move(Hit to) async {
    if (volume != null) {
      _to = to;
    } else {
      _place = to;
      if (draft.empty) return;
      _kind = 'text';
    }
    await _work();
  }

  /// The finger on an object, with this tool.
  Future<void> touch(Hit hit) async {
    if (hit.volume == volume) return;
    final here = hit.instance == _instance;
    if (studio.scene.volume(hit.volume)!.stamp != null) return here ? take(hit.volume) : edit(hit.volume, instance: hit.instance);
    if (here) return alone ? null : move(hit);
    // On another object: written there too.
    final same = draft, like = alone ? null : volume;
    await studio.select({hit.instance});
    if (like == null) return;
    draft = same.copyWith(angle: 0);
    _like = like;
    await move(hit);
  }

  ({int instance, int volume, (double, double) from, Hit? to})? _held;

  /// The finger takes it, at a pixel: it then slides along the surface.
  bool hold(Hit hit, double x, double y) {
    if (studio.scene.volume(hit.volume)?.stamp == null || studio.scene.objectWith(hit.volume)!.volumes.length == 1) return false;
    _held = (instance: hit.instance, volume: hit.volume, from: (x, y), to: null);
    return true;
  }

  void slide(double x, double y) {
    final held = _held!;
    // A change that ends meanwhile gives it another number.
    final id = _ids.contains(held.volume) ? volume! : held.volume;
    final to = studio.view.slide(held.instance, id, held.from, (x, y));
    if (to != null) _held = (instance: held.instance, volume: held.volume, from: held.from, to: to);
  }

  Future<void> drop() async {
    final held = _held!;
    _held = null;
    if (held.to case final to?) {
      if (!open) {
        await studio.edit('emboss.place', {'volume': held.volume, 'instance': to.instance, 'point': to.point, 'normal': to.normal});
      } else {
        if (!_ids.contains(held.volume)) await take(held.volume);
        await move(to);
      }
    }
    if (_held == null) studio.view.slide(0, 0, (0, 0), (0, 0)); // back where it was, when it could not go there
  }

  // ---- Drawings and fonts

  Future<void> pickDrawing() => studio.run(() async {
    final files = await studio.device.pickModels();
    if (files.isEmpty) return;
    final file = files.first;
    final picture = pictureFile.hasMatch(file.name);
    if (!picture && !RegExp(r'\.svg$', caseSensitive: false).hasMatch(file.name)) {
      return studio.notify('${file.name} : choisissez une image, ou un dessin SVG.', error: true);
    }
    final drawing = picture ? await PictureModel.drawing(studio, file) : file;
    final size = draft.drawn ? draft.size : (_widest / 2).clamp(8.0, 40.0).roundToDouble();
    change('drawing', draft.copyWith(drawn: true, text: '', name: file.name, svg: () => drawing.path, size: size));
  });

  /// Letters in place of the drawing.
  void writeInstead() {
    draft = draft.copyWith(drawn: false, text: '', svg: () => null, size: (_widest / 5).clamp(3.0, 10.0).roundToDouble());
    notifyListeners();
  }

  List<Typeface> fonts = const [];

  /// What the fonts of the app are called here, and in which order.
  static const _known = {
    'text': 'Normale',
    'Fredoka-SemiBold': 'Ronde',
    'Anton-Regular': 'Affiche',
    'NotoSerif-ExtraBold': 'Classique',
    'Pacifico-Regular': 'Attachée',
    'Caveat-Bold': 'Manuscrite',
    'LuckiestGuy-Regular': 'BD',
    'SairaStencilOne-Regular': 'Pochoir',
    'ZenDots-Regular': 'Futuriste',
    'PixelifySans-Bold': 'Pixels',
    'PermanentMarker-Regular': 'Marqueur',
  };

  static String _stem(String path) => path.split('/').last.replaceFirst(RegExp(r'\.[^.]+$'), '');

  /// Where the engine looks for those the user added.
  late Directory _folder;

  Future<void> loadFonts() => studio.run(() async {
    var reply = await studio.engine.call('emboss.fonts') as Json;
    _folder = Directory(reply['folder'] as String);
    final before = Directory('${studio.folders.data}/fonts'); // that of the first versions of the app
    if (before.existsSync() && !_folder.existsSync()) {
      await before.rename(_folder.path);
      reply = await studio.engine.call('emboss.fonts') as Json;
    }
    final shipped = {for (final path in (reply['shipped'] as List).cast<String>()) _stem(path): path};
    fonts = [
      for (final MapEntry(key: file, value: name) in _known.entries)
        if (shipped[file] case final path?) (path: file == 'text' ? '' : path, name: name, file: path),
      for (final path in (reply['own'] as List).cast<String>()) (path: path, name: _stem(path), file: path),
    ];
    notifyListeners();
  });

  Future<void> addFont() => studio.run(() async {
    String? added;
    for (final file in await studio.device.pickModels()) {
      if (!RegExp(r'\.(ttf|otf|ttc)$', caseSensitive: false).hasMatch(file.name)) {
        studio.notify('${file.name} : choisissez une police TTF ou OTF.', error: true);
        continue;
      }
      await _folder.create(recursive: true);
      added = (await File(file.path).copy('${_folder.path}/${file.name}')).path;
    }
    if (added == null) return;
    await loadFonts();
    change('font', draft.copyWith(font: added));
  });
}
