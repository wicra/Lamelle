import 'dart:math' as math;
import 'dart:ui';

import 'engine.dart';

List<T> _list<T>(dynamic json, T Function(Json) make) => [for (final item in json as List? ?? const []) make(item as Json)];
List<double> _doubles(dynamic json) => [for (final v in json as List) (v as num).toDouble()];
double _double(dynamic json) => (json as num? ?? 0).toDouble();

Color parseColor(String hex) => Color(0xFF000000 | (int.tryParse(hex.replaceFirst('#', '').padRight(6, '0').substring(0, 6), radix: 16) ?? 0x36A8E1));
String formatColor(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

// ---- Printers and presets

class PrinterModel {
  PrinterModel(Json j)
    : name = j['name'] as String,
      cover = j['cover'] as String? ?? '',
      variants = [for (final v in j['variants'] as List) (nozzle: v['nozzle'] as String, preset: v['preset'] as String)]
        ..sort((a, b) => a.nozzle.compareTo(b.nozzle));

  final String name, cover;
  final List<({String nozzle, String preset})> variants;
}

class PresetItem {
  PresetItem(Json j)
    : name = j['name'] as String,
      label = j['label'] as String,
      user = j['user'] == true,
      type = j['type'] as String? ?? '',
      vendor = j['vendor'] as String? ?? '',
      layerHeight = _double(j['layerHeight']);

  final String name, label, type, vendor;
  final bool user;
  final double layerHeight;

  /// "0.20mm Standard" is called "Standard": the height is told apart.
  String get shortLabel => profileName(label);
}

/// The print profiles of the manufacturer have English names, the same as in the desktop application.
String profileName(String label) {
  const names = {
    'Extra Fine': 'Très fin',
    'Fine': 'Fin',
    'Optimal': 'Soigné',
    'Standard': 'Standard',
    'Strength': 'Solide',
    'Draft': 'Rapide',
    'Extra Draft': 'Très rapide',
  };
  final name = RegExp(r'^\d+(\.\d+)?\s?mm (.+)$').firstMatch(label)?.group(2);
  return names[name] ?? name ?? label;
}

class FilamentSlot {
  FilamentSlot(Json j)
    : preset = j['preset'] as String,
      label = j['label'] as String,
      type = j['type'] as String? ?? '',
      dirty = j['dirty'] == true,
      color = parseColor(j['color'] as String);
  const FilamentSlot.of({required this.preset, required this.color, this.label = '', this.type = '', this.dirty = false});

  final String preset, label, type;
  final bool dirty;
  final Color color;

  FilamentSlot copyWith({String? preset, Color? color}) =>
      FilamentSlot.of(preset: preset ?? this.preset, color: color ?? this.color, label: label, type: type, dirty: dirty);
  Json toJson() => {'preset': preset, 'color': formatColor(color)};
}

/// A profile made by the user, or brought from the desktop.
class OwnProfile {
  OwnProfile(Json j)
    : type = j['type'] as String,
      name = j['name'] as String,
      parent = j['parent'] as String? ?? '',
      used = j['used'] == true,
      fits = j['fits'] == true;

  /// "printer", "print" or "filament", its name, and the one it started from.
  final String type, name, parent;

  /// On the plate now; made for the printer chosen now.
  final bool used, fits;
}

/// What one nozzle purges from a filament (line) to another (column), in mm³.
class Purge {
  Purge(Json j) : volumes = _table(j['volumes']), automatic = _table(j['automatic']), multiplier = _double(j['multiplier']);

  static List<List<double>> _table(dynamic json) => [for (final line in json as List) _doubles(line)];

  /// Those in use, and those computed from the colours.
  final List<List<double>> volumes, automatic;
  final double multiplier;

  bool byHand(int from, int to) => (volumes[from][to] - automatic[from][to]).abs() > .5;
  bool get changed =>
      multiplier != 1 ||
      [
        for (var i = 0; i < volumes.length; i++)
          for (var j = 0; j < volumes.length; j++) byHand(i, j),
      ].contains(true);

  /// The one of a change of filament, whichever it is.
  double get average {
    final n = volumes.length;
    return n < 2 ? 0 : volumes.expand((line) => line).fold(0.0, (sum, v) => sum + v) / (n * (n - 1)) * multiplier;
  }
}

typedef OwnPrinter = ({String preset, String model, String nozzle});

class Presets {
  Presets(Json j)
    : printer = (j['printer'] as Json)['preset'] as String,
      printerModel = (j['printer'] as Json)['model'] as String,
      nozzle = (j['printer'] as Json)['nozzle'] as String,
      printerDirty = (j['printer'] as Json)['dirty'] == true,
      size = _doubles((j['printer'] as Json)['size']),
      print = (j['print'] as Json)['preset'] as String,
      printLabel = (j['print'] as Json)['label'] as String,
      printDirty = (j['print'] as Json)['dirty'] == true,
      oneByOne = (j['print'] as Json)['oneByOne'] == true,
      ordered = (j['print'] as Json)['ordered'] == true,
      plate = j['plate'] as String,
      plates = [for (final p in j['plates'] as List) (value: p['value'] as String, label: p['label'] as String)],
      prints = _list(j['prints'], PresetItem.new),
      filamentPresets = _list(j['filamentPresets'], PresetItem.new),
      filaments = _list(j['filaments'], FilamentSlot.new),
      ownPrinters = _list(j['ownPrinters'], (p) => (preset: p['preset'] as String, model: p['model'] as String, nozzle: p['nozzle'] as String));

  final String printer, printerModel, nozzle, print, printLabel, plate;
  final bool printerDirty, printDirty;

  /// Each object is finished before the next one; each layer goes through them in the order of their list.
  final bool oneByOne, ordered;
  final List<double> size;
  final List<({String value, String label})> plates;
  final List<PresetItem> prints, filamentPresets;
  final List<FilamentSlot> filaments;

  /// The profiles of printers the user made.
  final List<OwnPrinter> ownPrinters;

  /// The name of a profile of this type if the user made it, which can then be saved again.
  String? own(String type, {int slot = 0}) => switch (type) {
    'printer' => ownPrinters.where((p) => p.preset == printer).map((p) => p.preset).firstOrNull,
    'print' => prints.where((p) => p.user && p.name == print).map((p) => p.name).firstOrNull,
    _ => filamentPresets.where((p) => p.user && p.name == filaments.elementAtOrNull(slot)?.preset).map((p) => p.name).firstOrNull,
  };

  String get plateLabel => plates.where((p) => p.value == plate).map((p) => p.label).firstOrNull ?? '';
  double get layerHeight => prints.where((p) => p.name == print).map((p) => p.layerHeight).firstOrNull ?? 0;
  String get shortPrinter => printerModel.replaceFirst('Elegoo ', '');
}

/// 0 for everyone, 1 advanced, 2 expert.
class OptionDefinition {
  OptionDefinition(Json j)
    : key = j['key'] as String,
      label = j['label'] as String? ?? '',
      fullLabel = j['fullLabel'] as String? ?? j['label'] as String? ?? '',
      help = j['help'] as String? ?? '',
      type = j['type'] as String,
      unit = (j['unit'] as String? ?? '').replaceAll('℃', '°C'), // a sign that few fonts have
      level = math.min(j['level'] as int? ?? 0, 2),
      scope = j['scope'] as String? ?? '',
      multiline = j['multiline'] == true || j['code'] == true,
      nullable = j['nullable'] == true,
      choices = [for (final c in j['choices'] as List? ?? const []) (value: c[0] as String, label: c[1] as String)];

  /// The full one is for a setting shown alone, out of its group.
  final String key, label, fullLabel, help, type, unit;

  /// What can have its own value: an "object", even a "part" of one, or nothing but the whole plate.
  final String scope;
  final int level;
  final bool multiline;

  /// May be "nil": what the machine or the print says is kept.
  final bool nullable;
  final List<({String value, String label})> choices;
}

class OptionLine {
  OptionLine(Json j) : label = j['label'] as String? ?? '', help = j['help'] as String? ?? '', keys = (j['keys'] as List).cast();
  OptionLine.of(String key) : label = '', help = '', keys = [key];
  final String label, help;
  final List<String> keys;
}

class OptionGroup {
  OptionGroup(Json j) : title = j['title'] as String, lines = _list(j['lines'], OptionLine.new);
  const OptionGroup.of(this.title, this.lines);
  final String title;
  final List<OptionLine> lines;
}

class OptionPage {
  OptionPage(Json j) : title = j['title'] as String, groups = _list(j['groups'], OptionGroup.new);
  const OptionPage.of(this.title, this.groups);
  final String title;
  final List<OptionGroup> groups;
}

class ConfigValues {
  ConfigValues(Json j)
    : values = j['values'] as Json,
      saved = j['saved'] as Json,
      overridden = {...(j['overridden'] as List).cast<String>()},
      disabled = {...(j['disabled'] as List).cast<String>()},
      own = {...(j['own'] as List? ?? const []).cast<String>()},
      hidden = {...(j['hidden'] as List).cast<String>()},
      preset = j['preset'] as String,
      system = j['system'] == true;

  /// Text, or a list of texts for settings that exist once per extruder.
  final Json values;

  /// Value in the saved preset of what was modified since.
  final Json saved;
  final Set<String> overridden, disabled, hidden;

  /// Those that only the plate shown has like this.
  final Set<String> own;
  final String preset;
  final bool system;

  String text(String key) {
    final value = values[key];
    return value is List ? (value.isEmpty ? '' : '${value.first}') : '${value ?? ''}';
  }
}

// ---- Plate

/// Something with a place on the plate, in mm.
class Placed {
  Placed(Json j) : min = _doubles(j['min']), max = _doubles(j['max']), scale = _doubles(j['scale']), square = j['square'] == true, round = j['round'] == true;

  final List<double> min, max, scale;

  /// Its sides follow those of the plate: it can be sized along one of them only.
  final bool square;

  /// A cylinder or a cone that stands: it has a diameter.
  final bool round;

  List<double> get size => [for (var i = 0; i < 3; i++) max[i] - min[i]];
  List<double> get center => [for (var i = 0; i < 3; i++) (max[i] + min[i]) / 2];
}

class SceneInstance extends Placed {
  SceneInstance(super.j)
    : id = j['id'] as int,
      offset = _doubles(j['offset']),
      rotation = _doubles(j['rotation']),
      printable = j['printable'] == true,
      inside = j['state'] == 'inside';

  final int id;
  final List<double> offset, rotation;
  final bool printable, inside;
}

/// What a part of an object is for.
enum Role { part, negative, modifier, blocker, enforcer }

/// What a part can be made from, other than a shape.
enum Stamp { text, drawing }

/// A part of an object. Its place is that in the first copy of the object.
class SceneVolume extends Placed {
  SceneVolume(super.j)
    : id = j['id'] as int,
      name = j['name'] as String,
      role = Role.values.byName(j['type'] as String),
      extruder = j['extruder'] as int? ?? 1,
      triangles = j['triangles'] as int,
      openEdges = j['openEdges'] as int? ?? 0,
      stamp = Stamp.values.asNameMap()[j['emboss']],
      config = (j['config'] as Json).cast(),
      painted = {
        for (final kind in ['support', 'seam', 'color', 'fuzzy'])
          if (j['${kind}Painted'] == true) kind,
      };

  final int id, extruder, triangles, openEdges;
  final String name;
  final Role role;

  /// It was made from this, and can be changed again.
  final Stamp? stamp;
  final Map<String, String> config;
  final Set<String> painted;

  /// Its own, from 1. 0: that of its object.
  int get filament => int.tryParse(config['extruder'] ?? '') ?? 0;
}

/// What an object has of its own between two heights. In mm.
class HeightRange {
  HeightRange(Json j) : from = _double(j['from']), to = _double(j['to']), config = (j['config'] as Json).cast();

  final double from, to;
  final Map<String, String> config;
}

class SceneObject {
  SceneObject(Json j)
    : id = j['id'] as int,
      name = j['name'] as String,
      extruder = j['extruder'] as int? ?? 1,
      variableLayers = j['variableLayers'] == true,
      ears = j['ears'] as int? ?? 0,
      unit = j['unit'] as String? ?? 'mm',
      ranges = _list(j['ranges'], HeightRange.new),
      config = (j['config'] as Json).cast(),
      volumes = _list(j['volumes'], SceneVolume.new),
      instances = _list(j['instances'], SceneInstance.new);

  final int id, extruder;
  final String name;
  final bool variableLayers;

  /// How many brim ears hold it.
  final int ears;

  /// What the numbers of its file were taken for: mm, inch or meter.
  final String unit;

  /// From the lowest to the highest.
  final List<HeightRange> ranges;
  final Map<String, String> config;
  final List<SceneVolume> volumes;
  final List<SceneInstance> instances;

  /// What it is made of, without what only changes how it is printed.
  Iterable<SceneVolume> get solids => volumes.where((v) => v.role == Role.part);

  /// The box of what is solid beside this part, or of the part when it is alone. On the plate, in the first copy.
  ({List<double> min, List<double> max}) around(SceneVolume part) {
    final others = solids.where((v) => v.id != part.id).toList();
    if (others.isEmpty) others.add(part);
    return (
      min: [for (var i = 0; i < 3; i++) others.map((v) => v.min[i]).reduce(math.min)],
      max: [for (var i = 0; i < 3; i++) others.map((v) => v.max[i]).reduce(math.max)],
    );
  }

  int get triangles => volumes.fold(0, (sum, v) => sum + v.triangles);
  int get openEdges => volumes.fold(0, (sum, v) => sum + v.openEdges);
}

/// Something asked for just before a layer: a pause, another filament (from 1), or some G-code.
class LayerCode {
  LayerCode(Json j) : z = _double(j['z']), type = j['type'] as String, filament = j['filament'] as int? ?? 1, text = j['text'] as String? ?? '';

  final double z;
  final String type, text;
  final int filament;
}

/// One plate of a project of the desktop, before it is opened.
class FilePlate {
  FilePlate(Json j)
    : index = j['index'] as int,
      name = j['name'] as String? ?? '',
      objects = j['objects'] as int,
      picture = j['picture'] as String?,
      gcode = j['gcode'] as int?;

  final int index, objects;
  final String name;
  final String? picture;

  /// Its place in the archive, when the plate is already sliced and has no objects any more.
  final int? gcode;
}

/// Something that can be opened in an archive: a "model", a "gcode", or a "profile".
class ArchiveFile {
  ArchiveFile(Json j) : index = j['index'] as int, name = j['name'] as String, bytes = j['bytes'] as int, kind = j['kind'] as String;

  final int index, bytes;
  final String name, kind;

  bool get goesOnPlate => kind != 'profile';
}

/// The filaments of some layers, from the first printed to the last. Everything counts from 1.
typedef LayerOrder = ({int from, int to, List<int> order});

/// One of the plates of the project.
class PlateInfo {
  PlateInfo(Json j)
    : id = j['id'] as int,
      name = j['name'] as String,
      objects = j['objects'] as int,
      locked = j['locked'] == true,
      config = j['config'] as Json,
      file = switch (j['file']) {
        final Json f => (name: f['name'] as String, path: f['path'] as String),
        _ => null,
      },
      sliced = switch (j['result']) {
        final Json r => (fresh: r['fresh'] == true, time: Duration(seconds: _double(r['time']).round()), grams: _double(r['grams'])),
        _ => null,
      };

  /// Stays the same when the plates change places.
  final int id;

  /// Given by the user, or nothing.
  final String name;

  /// How many, copies included.
  final int objects;

  /// Its objects stay where they are when the others are arranged.
  final bool locked;

  /// The settings it does not share with the others.
  final Json config;

  /// A G-code that was opened: it has the plate for itself.
  final ({String name, String path})? file;

  /// Its last slicing. Not fresh: something changed since.
  final ({bool fresh, Duration time, double grams})? sliced;

  bool get isEmpty => objects == 0 && file == null;

  /// The name the user gave, or that of its file.
  String get title => name.isEmpty ? file?.name ?? '' : name;
  List<int> get firstLayerOrder => (config['first_layer_print_sequence'] as List? ?? const []).cast();
  List<LayerOrder> get otherLayersOrder => [
    for (final o in config['other_layers_print_sequence'] as List? ?? const [])
      (from: o['from'] as int, to: o['to'] as int, order: (o['order'] as List).cast()),
  ];
}

/// The plate on the screen, and what is known of the others.
class Scene {
  Scene(Json j)
    : objects = _list(j['objects'], SceneObject.new),
      plate = j['plate'] as int,
      plates = _list(j['plates'], PlateInfo.new),
      undo = j['undo'] as String?,
      redo = j['redo'] as String?,
      tower = j['tower'] != null,
      layerCodes = _list(j['layerCodes'], LayerCode.new),
      usedFilaments = (j['usedFilaments'] as List).cast(),
      filamentsInUse = (j['filamentsInUse'] as List).cast(),
      calibration = j['calibration'] as Json?;
  const Scene.empty()
    : objects = const [],
      plate = 0,
      plates = const [],
      undo = null,
      redo = null,
      tower = false,
      layerCodes = const [],
      usedFilaments = const [],
      filamentsInUse = const [],
      calibration = null;

  final List<SceneObject> objects;

  /// Every plate, and which one is shown.
  final List<PlateInfo> plates;
  final int plate;
  PlateInfo? get shown => plates.elementAtOrNull(plate);

  final String? undo, redo;
  final bool tower;
  final List<LayerCode> layerCodes;

  /// Numbers, from 1, of the filaments this plate is printed with, and of those any object of the project has.
  final List<int> usedFilaments, filamentsInUse;

  /// What the test print on the plate is for, see calibration.dart.
  final Json? calibration;

  /// No object on this plate, and nothing on any. A project is made of the objects, whatever the plate they are on.
  bool get isEmpty => objects.isEmpty;
  bool get isBlank => plates.every((p) => p.isEmpty);
  bool get hasProject => plates.any((p) => p.objects > 0);
  Iterable<SceneInstance> get instances => objects.expand((o) => o.instances);
  SceneVolume? volume(int id) => objects.expand((o) => o.volumes).where((v) => v.id == id).firstOrNull;
  SceneObject? objectWith(int volume) => objects.where((o) => o.volumes.any((v) => v.id == volume)).firstOrNull;
  SceneObject? objectOf(int instance) => objects.where((o) => o.instances.any((i) => i.id == instance)).firstOrNull;
  SceneInstance? instance(int id) => instances.where((i) => i.id == id).firstOrNull;
}

// ---- Measures

/// What a finger found on a shape. "wall" is that of a cylinder.
enum FeatureKind { corner, point, edge, circle, wall, ball, face }

/// With its own measures, on the plate. In mm.
class Feature {
  Feature(Json j)
    : kind = FeatureKind.values.byName(j['kind'] as String),
      instance = j['instance'] as int,
      length = (j['length'] as num?)?.toDouble(),
      diameter = (j['diameter'] as num?)?.toDouble(),
      area = (j['area'] as num?)?.toDouble(),
      slope = (j['slope'] as num?)?.toDouble(),
      hollow = j['hollow'] == true,
      point = j['point'] == null ? null : _doubles(j['point']);

  final FeatureKind kind;

  /// The copy of an object it is on.
  final int instance;
  final double? length, diameter, area;

  /// Of a face, in degrees: 0 as the plate, 90 upright.
  final double? slope;

  /// A hole rather than a pin.
  final bool hollow;
  final List<double>? point;
}

/// One or two of them, and what is between.
class Measured {
  Measured(Json j)
    : features = _list(j['features'], Feature.new),
      distance = (j['distance'] as num?)?.toDouble(),
      delta = j['delta'] == null ? null : _doubles(j['delta']),
      perpendicular = (j['perpendicular'] as num?)?.toDouble(),
      axes = (j['axes'] as num?)?.toDouble(),
      angle = (j['angle'] as num?)?.toDouble();

  final List<Feature> features;

  /// The shortest way, that between the planes or lines they are on when it is another one, and that between the axes of two circles.
  final double? distance, perpendicular, axes;

  /// Along each side of the plate.
  final List<double>? delta;
  final double? angle;
}

// ---- Result

class FilamentUse {
  FilamentUse(Json j)
    : slot = j['slot'] as int,
      grams = _double(j['grams']),
      meters = _double(j['meters']),
      cost = _double(j['cost']),
      model = _double(j['model']),
      support = _double(j['support']),
      wasted = _double(j['tower']) + _double(j['flushed']),
      course = _doubles(j['course']);
  final int slot;
  final double grams, meters, cost, model, support, wasted;

  /// The grams used once each step is over. The layers are shared evenly between the steps.
  final List<double> course;
}

/// What a G-code made elsewhere says of itself. Some say nothing: empty texts, and 0.
class Origin {
  Origin(Json j)
    : producer = j['producer'] as String,
      printer = j['printer'] as String,
      bed = j['bed'] as String,
      nozzle = _double(j['nozzle']),
      layerHeight = _double(j['layerHeight']),
      filaments = _list(
        j['filaments'],
        (f) => FilamentSlot.of(preset: f['name'] as String, label: f['name'] as String, type: f['type'] as String, color: parseColor(f['color'] as String)),
      );

  /// "Cura 5.9.0", "Elegoo Centauri 2", and the kind of plate.
  final String producer, printer, bed;

  /// In mm.
  final double nozzle, layerHeight;
  final List<FilamentSlot> filaments;

  String get shortPrinter => printer.replaceFirst('Elegoo ', '');
}

class SliceResult {
  SliceResult(Json j)
    : time = Duration(seconds: _double(j['time']).round()),
      prepareTime = Duration(seconds: _double(j['prepareTime']).round()),
      grams = _double(j['grams']),
      meters = _double(j['meters']),
      cost = _double(j['cost']),
      layers = j['layers'] as int,
      filamentChanges = j['filamentChanges'] as int,
      bytes = j['bytes'] as int,
      name = j['name'] as String,
      path = j['path'] as String,
      origin = j['file'] == null ? null : Origin(j['file'] as Json),
      filaments = _list(j['filaments'], FilamentUse.new),
      course = _doubles(j['course']),
      warnings = [for (final w in j['warnings'] as List) (level: w['level'] as int, text: w['text'] as String, remedy: w['remedy'] as String? ?? '')];

  final Duration time, prepareTime;
  final double grams, meters, cost;
  final int layers, filamentChanges, bytes;
  final String name, path;

  /// Of a file that was opened. Null: it was sliced here.
  final Origin? origin;
  final List<FilamentUse> filaments;

  /// The seconds at which each step of [FilamentUse.course] ends.
  final List<double> course;

  /// The remedy names what the app can do about it: "supports", or nothing.
  final List<({int level, String text, String remedy})> warnings;
}

class PreviewRole {
  PreviewRole(Json j)
    : id = j['id'] as int,
      name = j['name'] as String,
      color = parseColor(j['color'] as String),
      time = Duration(milliseconds: (_double(j['time']) * 1000).round()),
      grams = _double(j['grams']);
  final int id;
  final String name;
  final Color color;
  final Duration time;
  final double grams;
}

class PreviewInfo {
  PreviewInfo(Json j)
    : layers = _doubles(j['layers']),
      layerTimes = _doubles(j['layerTimes']),
      modes = [for (final m in j['modes'] as List) (id: m['id'] as int, name: m['name'] as String)],
      options = [for (final o in j['options'] as List) (id: o['id'] as int, name: o['name'] as String)],
      roles = _list(j['roles'], PreviewRole.new),
      colors = [for (final c in j['colors'] as List) parseColor(c as String)],
      time = _double(j['time']);

  final List<double> layers, layerTimes;
  final List<({int id, String name})> modes, options;
  final List<PreviewRole> roles;
  final List<Color> colors;
  final double time;
}

class MoveDetails {
  MoveDetails(Json j)
    : first = j['first'] as int,
      last = j['last'] as int,
      current = j['current'] as int,
      line = j['line'] as int,
      role = j['role'] as String? ?? '',
      speed = _double(j['speed']),
      flow = _double(j['flow']),
      width = _double(j['width']),
      height = _double(j['height']),
      fan = _double(j['fan']),
      temperature = _double(j['temperature']),
      position = [_double(j['x']), _double(j['y']), _double(j['z'])];
  final int first, last, current, line;
  final String role;
  final double speed, flow, width, height, fan, temperature;
  final List<double> position;
}
