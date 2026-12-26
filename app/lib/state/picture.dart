import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../platform.dart';
import 'studio.dart';

/// What the phone can read. A drawing (SVG) is no picture: the engine reads its lines.
final pictureFile = RegExp(r'\.(png|jpe?g|webp|heic|heif|gif|bmp)$', caseSensitive: false);

/// What a picture becomes.
enum PictureKind { colors, relief, light }

/// What carries the colours.
enum Footing { none, outline, plate }

/// The pixels of a picture, in a file that the engine reads.
class Pixels {
  const Pixels._(this.path, this.width, this.height);

  final String path;
  final int width, height;

  Json get request => {'path': path, 'width': width, 'height': height};

  /// As many pixels on the longest side as asked, whatever the picture has.
  static Future<Pixels> of(String source, {required int side, required String to}) async {
    try {
      final descriptor = await ui.ImageDescriptor.encoded(await ui.ImmutableBuffer.fromFilePath(source));
      final scale = side / math.max(descriptor.width, descriptor.height);
      final width = math.max(2, (descriptor.width * scale).round()), height = math.max(2, (descriptor.height * scale).round());
      final codec = scale < 1 ? await descriptor.instantiateCodec(targetWidth: width, targetHeight: height) : await descriptor.instantiateCodec();
      var image = (await codec.getNextFrame()).image;
      codec.dispose();
      descriptor.dispose();
      if (image.width != width || image.height != height) {
        // Small: what is between its pixels is drawn, or else its edges would be stairs.
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawImageRect(
          image,
          ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
          ui.Paint()..filterQuality = ui.FilterQuality.high,
        );
        final small = image, picture = recorder.endRecording();
        image = await picture.toImage(width, height);
        picture.dispose();
        small.dispose();
      }
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      image.dispose();
      await File(to).writeAsBytes(bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
      return Pixels._(to, width, height);
    } on FileSystemException {
      rethrow;
    } catch (_) {
      throw const EngineException('Cette image ne se lit pas. Essayez en PNG ou en JPEG.');
    }
  }
}

/// A colour of the picture and the filament that prints it, from 1. 0: left out.
@immutable
class Ink {
  const Ink(this.color, this.slot);

  final ui.Color color;
  final int slot;
}

/// How far two colours are for the eye: about 2 cannot be told apart, 100 is from black to white.
double colorGap(ui.Color a, ui.Color b) {
  (double, double, double) lab(ui.Color c) {
    double linear(double v) => v <= .04045 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();
    double curve(double v) => v > .008856 ? math.pow(v, 1 / 3).toDouble() : 7.787 * v + 16 / 116;
    final r = linear(c.r), g = linear(c.g), b = linear(c.b);
    final x = curve((.4124 * r + .3576 * g + .1805 * b) / .9505),
        y = curve(.2126 * r + .7152 * g + .0722 * b),
        z = curve((.0193 * r + .1192 * g + .9505 * b) / 1.089);
    return (116 * y - 16, 500 * (x - y), 200 * (y - z));
  }

  final (l, m, n) = lab(a);
  final (o, p, q) = lab(b);
  return math.sqrt((l - o) * (l - o) + (m - p) * (m - p) + (n - q) * (n - q));
}

/// The number, from 1, of the filament that looks the most like a colour.
int closestFilament(ui.Color color, List<FilamentSlot> filaments) {
  var best = 0;
  for (var i = 1; i < filaments.length; i++) {
    if (colorGap(color, filaments[i].color) < colorGap(color, filaments[best].color)) best = i;
  }
  return best + 1;
}

/// A picture on its way to the plate.
class PictureModel extends ChangeNotifier {
  PictureModel(this.studio, this.file) {
    studio.addListener(_filamentsChanged);
  }

  final Studio studio;
  final PickedFile file;
  List<FilamentSlot> get filaments => studio.presets.filaments;
  String get title => file.name.replaceFirst(RegExp(r'\.[^.]+$'), '');

  PictureKind kind = PictureKind.colors;

  /// Width of the picture, in mm.
  double size = 80;

  // ---- In colours

  /// From the lowest.
  List<Ink> inks = const [];

  /// A photo is told by the filaments there are, and not by its own colours.
  bool photo = false;

  /// Each colour lies on the one before, and not beside it.
  bool stacked = true;
  double thick = .6;
  Footing footing = Footing.none;
  double base = 1.2, margin = 2;

  /// The filament of what is under.
  int under = 1;

  // ---- In thickness

  int slot = 1;
  double low = .8, high = 3, smooth = 0, frame = 2;

  /// Dark is what stands out.
  bool invert = false;
  bool stand = true;

  // ---- What it will look like

  Pixels? _small;
  ui.Image? seen;

  /// As it will be printed, in mm.
  List<double> measures = const [];

  /// The share of it that the nozzle cannot draw.
  double thin = 0;
  String? wrong;
  bool ready = false;

  bool _closed = false, _looking = false, _again = false;
  late List<ui.Color> _known = [for (final f in filaments) f.color];
  String get _folder => studio.folders.cache;

  @override
  void dispose() {
    _closed = true;
    studio.removeListener(_filamentsChanged);
    seen?.dispose();
    for (final name in const ['small', 'seen', 'whole']) {
      final file = File('$_folder/picture-$name');
      if (file.existsSync()) file.deleteSync();
    }
    super.dispose();
  }

  Future<void> load() async {
    try {
      final small = _small = await Pixels.of(file.path, side: 512, to: '$_folder/picture-small');
      final found = await _find();
      if (_closed) return;
      photo = (found['flat'] as num) < .75;
      // One filament is enough for a photo that light goes through.
      if (photo && filaments.length < 2) kind = PictureKind.light;
      if (photo) smooth = .3;
      invert = kind == PictureKind.light;
      final longest = photo ? 100 : 80;
      size = (longest * math.min(1, small.width / small.height)).roundToDouble();
      _adopt(found);
      ready = true;
      await _look();
    } on EngineException catch (e) {
      wrong = Studio.words(e.message);
    } on FileSystemException {
      wrong = 'Cette image ne se lit plus. Choisissez-la de nouveau.';
    }
    if (!_closed) notifyListeners();
  }

  Future<Json> _find([int? count]) async => await studio.engine.call('picture.colors', {..._small!.request, 'count': ?count}) as Json;

  /// How many colours are looked for.
  int get count => inks.length;
  static const fewest = 2, most = 8;

  Future<void> setCount(int count) async {
    final found = await _find(count.clamp(fewest, most));
    if (_closed || photo) return;
    _adopt(found);
    change(() {});
  }

  void setPhoto(bool value) {
    photo = value;
    smooth = value ? .3 : 0;
    unawaited(_colorsAgain());
  }

  Future<void> _colorsAgain() async {
    if (_small == null) return;
    final found = await _find();
    if (_closed) return;
    _adopt(found);
    change(() {});
  }

  void _adopt(Json found) {
    final colors = [for (final c in found['colors'] as List) (color: parseColor((c as Json)['color'] as String), share: (c['share'] as num).toDouble())];
    final back = found['back'] as int?;
    if (photo) {
      // The dark ones below, as a photo is brighter where more light comes back.
      final order = [for (var i = 0; i < filaments.length; i++) i]
        ..sort((a, b) => filaments[a].color.computeLuminance().compareTo(filaments[b].color.computeLuminance()));
      inks = [for (final i in order) Ink(filaments[i].color, i + 1)];
      footing = Footing.none;
    } else {
      // What goes around is the paper. The largest colour carries the others.
      final order = [
        for (var i = 0; i < colors.length; i++)
          if (i != back) i,
      ]..sort((a, b) => colors[b].share.compareTo(colors[a].share));
      inks = [if (back != null) Ink(colors[back].color, 0), for (final i in order) Ink(colors[i].color, closestFilament(colors[i].color, filaments))];
      footing = back == null ? Footing.none : Footing.outline;
      if (back != null) under = closestFilament(colors[back].color, filaments);
    }
    _known = [for (final f in filaments) f.color];
  }

  /// A photo is told by the filaments: it changes with them. A logo keeps its own.
  void _filamentsChanged() {
    final colors = [for (final f in filaments) f.color];
    if (_closed || !ready || listEquals(colors, _known)) return;
    _known = colors;
    int kept(int slot) => slot > colors.length ? 1 : slot;
    if (photo) {
      unawaited(_colorsAgain());
    } else {
      change(() {
        inks = [for (final i in inks) Ink(i.color, kept(i.slot))];
        under = kept(under);
        slot = kept(slot);
      });
    }
  }

  void setKind(PictureKind value) => change(() {
    kind = value;
    invert = value == PictureKind.light;
  });

  void setInk(int index, int slot) => change(() => inks = [for (final (i, ink) in inks.indexed) i == index ? Ink(ink.color, slot) : ink]);

  void order(int from, int to) => change(() {
    final next = [...inks];
    next.insert(to, next.removeAt(from));
    inks = next;
  });

  /// The colours of a logo that no filament has.
  List<ui.Color> get missing => [
    if (!photo)
      for (final i in inks)
        if (i.slot > 0 && colorGap(i.color, filaments[i.slot - 1].color) > 25) i.color,
  ];

  /// A filament for one colour, or for each that has none, like the first one.
  Future<void> addFilaments(List<ui.Color> colors) async {
    final before = filaments.length;
    await studio.setFilaments([...filaments, for (final c in colors) filaments.first.copyWith(color: c)]);
    if (_closed || filaments.length != before + colors.length) return;
    change(
      () => inks = [
        for (final i in inks)
          switch (colors.indexOf(i.color)) {
            -1 => i,
            final n => Ink(i.color, before + 1 + n),
          },
      ],
    );
  }

  void change(VoidCallback what) {
    if (_closed) return;
    what();
    notifyListeners();
    unawaited(_look());
  }

  ui.Color _filament(int slot) => filaments[(slot - 1).clamp(0, filaments.length - 1)].color;

  Json _request(Pixels pixels) => {
    ...pixels.request,
    'kind': kind.name,
    'name': title,
    'size': size,
    if (kind == PictureKind.colors) ...{
      'inks': [
        for (final i in inks)
          {'color': formatColor(i.color), 'shown': formatColor(i.slot == 0 ? i.color : _filament(i.slot)), 'slot': i.slot, 'name': 'Couleur ${i.slot}'},
      ],
      'photo': photo,
      'smooth': photo ? smooth : 0,
      'stacked': stacked,
      'thick': thick,
      'base': footing == Footing.none ? 0 : base,
      'baseShape': footing.name,
      'margin': margin,
      'under': {'color': formatColor(_filament(under)), 'slot': under, 'name': 'Socle'},
    } else ...{
      'inks': [
        {'color': formatColor(_filament(slot)), 'slot': slot},
      ],
      'low': low,
      'high': math.max(low, high),
      'invert': invert,
      'smooth': smooth,
      'frame': frame,
      'stand': stand && kind == PictureKind.light,
    },
  };

  /// One after the other, and only the last one asked for.
  Future<void> _look() async {
    if (_small == null) return;
    if (_looking) {
      _again = true;
      return;
    }
    _looking = true;
    do {
      _again = false;
      try {
        final path = '$_folder/picture-seen';
        final reply = await studio.engine.call('picture.look', {..._request(_small!), 'to': path}) as Json;
        final image = await _decode(await File(path).readAsBytes(), reply['width'] as int, reply['height'] as int);
        if (_closed) return image.dispose();
        seen?.dispose();
        seen = image;
        measures = [for (final v in reply['size'] as List) (v as num).toDouble()];
        thin = (reply['thin'] as num).toDouble();
        wrong = null;
      } on EngineException catch (e) {
        wrong = Studio.words(e.message);
      } on FileSystemException {
        if (!_closed) wrong = 'La mémoire du téléphone est pleine.';
      }
      if (_closed) return;
      notifyListeners();
    } while (_again);
    _looking = false;
  }

  static Future<ui.Image> _decode(Uint8List bytes, int width, int height) {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(bytes, width, height, ui.PixelFormat.rgba8888, done.complete);
    return done.future;
  }

  /// On the plate, with all its details. False when it could not.
  Future<bool> add() async {
    final ratio = _small!.height / _small!.width;
    // A tenth of a millimetre: the nozzle draws nothing finer.
    final side = (size * math.max(1, ratio) * 10).round().clamp(640, 1600);
    final done = await studio.run(() async {
      final whole = await Pixels.of(file.path, side: side, to: '$_folder/picture-whole');
      await studio.addPicture(title, _request(whole));
      return true;
    });
    return done ?? false;
  }

  /// The shape of a logo, as a drawing that can be engraved: what is not its paper, or else what is dark in it.
  static Future<PickedFile> drawing(Studio studio, PickedFile file) async {
    final folder = studio.folders.cache;
    final pixels = await Pixels.of(file.path, side: 1000, to: '$folder/picture-whole');
    final found = await studio.engine.call('picture.colors', pixels.request) as Json;
    final colors = [for (final c in found['colors'] as List) (c as Json)['color'] as String], back = found['back'] as int?;
    final light = [for (final c in colors) parseColor(c).computeLuminance()];
    final middle = light.isEmpty ? 0 : (light.reduce(math.min) + light.reduce(math.max)) / 2;
    bool drawn(int i) => back != null ? i != back : colors.length == 1 || light[i] <= middle;
    final to = '$folder/picture-${pixels.hashCode}.svg';
    await studio.engine.call('picture.svg', {
      ...pixels.request,
      'kind': 'colors',
      'size': 80,
      'to': to,
      'inks': [
        for (final (i, c) in colors.indexed) {'color': c, 'slot': drawn(i) ? 1 : 0},
      ],
    });
    await File(pixels.path).delete();
    return (path: to, name: file.name);
  }
}
