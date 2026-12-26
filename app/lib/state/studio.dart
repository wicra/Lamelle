import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;

import '../engine/engine.dart';
import '../engine/models.dart';
import '../platform.dart';
import 'advisor.dart';
import 'assembly.dart';
import 'calibration.dart';
import 'cut.dart';
import 'ears.dart';
import 'discovery.dart';
import 'emboss.dart';
import 'follow.dart';
import 'guide.dart';
import 'handles.dart';
import 'heights.dart';
import 'intake.dart';
import 'measure.dart';
import 'plates.dart';
import 'printers.dart';
import 'settings.dart';
import 'spools.dart';
import 'troubles.dart';
import 'updates.dart';
import 'watch.dart';

enum Stage {
  prepare,
  preview,

  /// The pieces of all plates together, see [AssemblyModel].
  assembly,
}

/// What the bottom of the plate shows.
enum Tool {
  none,
  move,
  rotate,
  scale,
  flat,
  cut,
  paint,
  copy,
  text,
  heights,
  ears,
  measure;

  /// Takes the whole panel, for a single object.
  bool get one => this == cut || this == heights || this == ears || this == measure || this == text;

  /// The finger touches the object itself, which has to be large enough on the screen.
  bool get close => one || this == paint || this == flat;
}

enum PaintKind { support, seam, color, fuzzy }

/// What the app looks like: as the phone, which is light or dark, or the choice of the user.
enum ThemeChoice {
  system('Comme le téléphone'),
  light('Clair'),
  dark('Sombre'),
  glass('Verre noir');

  const ThemeChoice(this.label);

  final String label;
}

/// A project kept in the app, with its picture beside.
typedef SavedProject = ({String path, String name, DateTime date, int bytes});

typedef Notice = ({String text, bool error, NoticeAction? action});

/// What the user may want to do about it.
typedef NoticeAction = ({String label, VoidCallback onTap});

/// What becomes of the changes of a profile when another one is chosen.
enum Changes { dropped, kept }

/// Everything the screens show, and every action of the user on the plate.
class Studio extends ChangeNotifier {
  Studio(this.engine, this.device, this.folders);

  final SlicerEngine engine;
  final Device device;
  final Folders folders;

  EngineView get view => engine.view;

  late Presets presets;
  List<PrinterModel> printers = const [];
  Scene scene = const Scene.empty();
  Set<int> selection = {};
  Stage stage = Stage.prepare;
  Tool tool = Tool.none;

  /// The last slicing of the plate, and its layers once they are on the screen.
  SliceResult? result;
  PreviewInfo? preview;

  /// Something changed since: what is shown is no longer what would be printed.
  bool get outdated => scene.shown?.sliced?.fresh != true;

  /// What [result] is printed with: the filaments of the project, or those a file tells.
  List<FilamentSlot> get printedWith => result?.origin?.filaments ?? presets.filaments;

  bool slicing = false;
  int percent = 0;
  String step = '';

  /// Which plate is being sliced or read, out of how many, when there are several.
  ({int at, int of})? series;

  Json prefs = {};
  String projectName = '';

  final _notices = StreamController<Notice>.broadcast();
  Stream<Notice> get notices => _notices.stream;
  void notify(String text, {bool error = false, NoticeAction? action}) => _notices.add((text: words(text), error: error, action: action));

  /// Shows the page where the user can tell what went wrong. Given by the screen.
  VoidCallback? report;

  /// What the engine says, or only has a code for.
  static String words(String text) => _words[text] ?? text;
  static const _words = {
    'unexpected': 'Quelque chose d’imprévu est arrivé dans l’app. Votre plateau est toujours là.',
    'memory': 'Le téléphone n’a plus assez de mémoire pour ça. Fermez d’autres apps, ou allégez le modèle.',
    'disk-full': 'Il n’y a plus de place sur le téléphone. Libérez-en un peu, puis recommencez.',
    'file-gone': 'Ce fichier n’est plus là.',
    'file-refused': 'Le téléphone n’a pas laissé l’app lire ou écrire ce fichier.',
    'picture-empty': 'Rien à imprimer : donnez un filament à une couleur au moins.',
    'none-printed': 'Rien ne s’imprimerait : les objets de ce plateau sont en « Ne pas imprimer », ou à côté.',
    'too-large': 'Le modèle dépasse du plateau : posez-le autrement, réduisez-le ou coupez-le.',
    'no-corner': 'Cet objet n’a pas d’angle vif. Touchez son bord là où il faut le tenir.',
    'ears-lost': 'Les oreilles de bordure qui ne touchent plus le plateau ont été enlevées.',
    'layers-lost': 'Les couches variables de cet objet ont été enlevées : elles passeraient avant cette hauteur de couche.',
    'heights-lost': 'Les couches variables remplacent la hauteur de couche choisie par tranche.',
    'spilled': 'Tout ne tenait pas sur ce plateau : le reste est sur les suivants.',
    'next-plate': 'Le plateau était plein : la suite est sur celui-ci.',
    'no-room': 'Il n’y a plus assez de place sur ce plateau.',
    'locked-plate': 'Ce plateau est verrouillé : ses objets restent où ils sont.',
    'too-many-plates': 'Un projet a 36 plateaux au plus.',
    'no-overlap': 'Ces deux formes ne se touchent pas.',
    'nothing-left': 'Il ne resterait rien : la seconde forme recouvre toute la première.',
    'too-many-triangles': 'Le résultat aurait trop de triangles. Allégez d’abord la forme.',
    'other-face': 'Touchez une face d’une autre pièce.',
    'ten-metres': 'La pièce ferait plus de 10 m : l’app ne sait pas travailler sur une telle taille.',
    'paint-too-large': 'Cette pièce est trop grande pour être peinte. Réduisez-la d’abord avec « Échelle ».',
    'repair-first': 'Cette forme a des trous. Réparez-la d’abord.',
    'empty-drawing': 'Ce dessin est vide : il ne contient ni forme remplie ni trait.',
    'no-drawing': 'Le fichier de ce dessin n’est pas dans le projet. Choisissez-le de nouveau.',
    'other-plate': 'Placé sur un autre plateau : le précédent contient un G-code.',
    'gcode-plate': 'Ce plateau contient un G-code : il est déjà découpé et ne se modifie plus.',
    'gcode-empty': 'Ce fichier n’imprime rien : aucun de ses déplacements ne dépose de matière.',
    'gcode-binary': 'Ce G-code est au format binaire de Prusa, que les imprimantes Elegoo ne lisent pas. Exportez-le en texte (.gcode).',
    'gcode-unreadable': 'Ce fichier n’a pas pu être lu.',
    'too-many-lines': 'Il y aurait trop de lignes pour ce plateau : augmentez le pas.',
    'mixed-temperatures': 'Ces matières ne s’impriment pas à la même température.',
    'only-gcode': 'Il n’y a pas d’objet à enregistrer : un G-code ne fait pas partie d’un projet.',
  };

  /// What the printer of the user is doing.
  late final PrinterWatch watch = PrinterWatch(this);

  /// Calls the user when a print waits or ends.
  late final PrintFollow follow = PrintFollow(this);

  /// What is left on its spools.
  late final SpoolBook spools = SpoolBook(this);

  /// The other plates of the project.
  late final Plates plates = Plates(this);

  /// Compares better ways to print the plate.
  late final Advisor advisor = Advisor(this);

  /// The object about to be cut.
  late final CutModel cut = CutModel(this);

  /// Other settings between two heights of an object.
  late final HeightsModel heights = HeightsModel(this);

  /// What holds the corners of an object on the plate.
  late final EarsModel ears = EarsModel(this);

  /// Texts and drawings on the objects.
  late final EmbossModel emboss = EmbossModel(this);

  /// Lengths and angles, by touching what they are of.
  late final MeasureModel measure = MeasureModel(this);

  /// The pieces together, once printed.
  late final AssemblyModel assembly = AssemblyModel(this);

  /// Opens the files the user chooses, or that other apps give.
  late final Intake intake = Intake(this);

  /// The next version of the app.
  late final Updates updates = Updates(this);
  late final Troubles troubles = Troubles(this);
  late final Handles handles = Handles(this);
  late final Discovery discovery = Discovery(this);

  /// What is being shown step by step, if anything.
  Guide? guide;

  @override
  void notifyListeners() {
    guide?.look();
    super.notifyListeners();
  }

  /// A file is on its way to a printer.
  bool sending = false;

  /// What could be better in the objects just added. Said until the user answers, or slices.
  ({String text, bool gain})? hint;
  void dropHint() {
    _noHint();
    notifyListeners();
  }

  /// Nor the one that was about to be found.
  void _noHint() {
    hint = null;
    _looking++;
  }

  int _looking = 0;

  int _running = 0;
  bool get busy => _running > 0;

  // ---- Start and end

  File get _prefsFile => File('${folders.data}/app.json');

  /// Apart from the rest: it holds the keys of the printers, and stays out of the backups of the phone.
  File get _printersFile => File('${folders.data}/printers.json');
  String get _autosave => '${folders.data}/current.3mf';

  Future<void> open() async {
    try {
      prefs = jsonDecode(await _prefsFile.readAsString()) as Json;
    } catch (_) {
      prefs = {};
    }
    try {
      printerData = (jsonDecode(await _printersFile.readAsString()) as List).cast();
    } catch (_) {
      printerData = const [];
    }
    await engine.call('language', {'code': prefs['language'] ?? 'fr'});
    await engine.call('view.theme', {'look': look.name});
    printers = [for (final p in await engine.call('printers') as List) PrinterModel(p as Json)];
    if (firstRun) {
      presets = Presets(await engine.call('presets') as Json);
      return;
    }
    try {
      presets = Presets(await engine.call('session.restore', prefs['session'] as Json) as Json);
    } on EngineException catch (e) {
      debugPrint('Session not restored: $e');
      presets = Presets(await engine.call('presets') as Json);
    }
    await _reopen();
    unawaited(engine.call('view.look', {'direction': 'iso'}));
  }

  /// The project of the last time, and the G-codes that were beside it.
  Future<void> _reopen() async {
    // Still set when one of them made the app crash, which must not happen again at each start.
    final guilty = prefs['opening'], shown = (prefs['session'] as Json)['shown'] ?? 0;
    if (File(_autosave).existsSync()) {
      var refused = guilty == true;
      if (!refused) {
        await setPref('opening', true);
        try {
          await engine.call('project.open', {'path': _autosave, 'settings': false, 'restore': true, 'show': shown});
          projectName = prefs['project'] as String? ?? '';
        } on EngineException catch (e) {
          debugPrint('Plate not restored: $e');
          refused = true;
        }
      }
      if (refused) {
        await projects.create(recursive: true);
        // Beside the one of another time.
        var name = 'Plateau récupéré';
        for (var i = 2; File('${projects.path}/$name.3mf').existsSync(); i++) {
          name = 'Plateau récupéré $i';
        }
        await File(_autosave).rename('${projects.path}/$name.3mf');
        welcome = 'Le dernier plateau n’a pas pu être rouvert. Il est gardé dans vos projets, sous le nom « $name ».';
      }
    }
    final files = [for (final f in prefs['gcodes'] as List? ?? const []) f as Json];
    if (files.isNotEmpty && guilty != 'gcodes') {
      await setPref('opening', 'gcodes');
      var blank = Scene(await engine.call('scene') as Json).isBlank;
      for (final f in files) {
        try {
          await engine.call('gcode.open', {
            'path': '${gcodes.path}/${f['file']}',
            'name': f['name'],
            'own': true,
            'restore': true,
            // Alone, it has the first plate.
            if (!blank) 'at': f['at'],
          });
          blank = false;
        } on EngineException catch (e) {
          debugPrint('G-code not restored: $e');
          welcome ??= 'Le G-code « ${f['name']} » n’a pas pu être rouvert.';
        }
      }
    }
    await setPref('opening', false);
    var json = await engine.call('scene') as Json;
    if (files.isNotEmpty && shown as int < (json['plates'] as List).length) json = await engine.call('plate.select', {'plate': shown}) as Json;
    await adoptScene(json, changed: false);
    await _forgetGcodes();
  }

  /// The G-codes that were opened, as long as a plate has them. The engine deletes them after that, unless the app is closed first.
  Directory get gcodes => Directory('${folders.data}/gcode');

  Future<void> _forgetGcodes() async {
    if (!gcodes.existsSync()) return;
    final used = [for (final p in scene.plates) ?p.file?.path];
    for (final file in gcodes.listSync()) {
      if (!used.any(file.path.startsWith)) await file.delete();
    }
  }

  /// What happened during the start, told once the screen is there.
  String? welcome;

  bool get firstRun => prefs['session'] == null;
  ThemeChoice get theme => ThemeChoice.values.asNameMap()[prefs['theme']] ?? ThemeChoice.system;

  /// Never [ThemeChoice.system].
  ThemeChoice get look => switch (theme) {
    ThemeChoice.system => WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark ? ThemeChoice.dark : ThemeChoice.light,
    final choice => choice,
  };

  /// 0 simple, 1 advanced, 2 expert.
  int get level => prefs['level'] as int? ?? 0;

  Future<void> setPref(String key, Object? value) async {
    prefs[key] = value;
    notifyListeners();
    await _writePrefs();
  }

  Future<void> _writePrefs() => writeJson(_prefsFile, prefs);

  static Future<void> _writing = Future.value();

  /// Once everything asked so far is on the disk.
  static Future<void> get written => _writing;

  /// Never leaves half a file. One at a time, in order: two at once would take the same temporary file from each other.
  static Future<void> writeJson(File file, Object? json) {
    final text = jsonEncode(json);
    final done = _writing.then((_) async {
      final next = File('${file.path}.new');
      await next.writeAsString(text, flush: true);
      await next.rename(file.path);
    });
    _writing = done.catchError((_) {});
    return done;
  }

  /// The printers of the user, see `printers.dart`.
  List<Json> printerData = const [];
  Future<void> writePrinters(List<Json> list) async {
    printerData = list;
    notifyListeners();
    await writeJson(_printersFile, list);
  }

  Future<void> setTheme(ThemeChoice choice) async {
    await setPref('theme', choice.name);
    await followTheme();
  }

  /// Also when the phone goes from light to dark.
  Future<void> followTheme() async {
    notifyListeners();
    await engine.call('view.theme', {'look': look.name});
  }

  Future<void>? _saving;

  /// Keeps the project and the settings for the next start.
  Future<void> remember() async {
    if (firstRun && printers.isNotEmpty && !_chosen) return;
    // The engine would only answer once it is done, and all was saved just before.
    if (slicing || advisor.running) return _saving;
    return saveNow();
  }

  /// Gives back the memory of what can be computed again.
  Future<void> lighten() async {
    if (!slicing && !advisor.running) await engine.call('memory', {'trim': true});
  }

  /// Without [whole], the project may still be on its way to the file: the app must live on for some time.
  Future<void> saveNow({bool whole = false}) async {
    await _save();
    if (whole && await engine.call('project.kept') != true) debugPrint('Not saved: the project');
  }

  Future<void> _save() {
    return _saving ??= () async {
      try {
        prefs['session'] = await engine.call('session');
        prefs['project'] = projectName;
        prefs['gcodes'] = [
          for (final (i, plate) in scene.plates.indexed)
            if (plate.file case final file?) {'at': i, 'name': file.name, 'file': file.path.split('/').last},
        ];
        if (_changed) await engine.call('project.keep', {'path': _autosave, 'empty': !scene.hasProject});
        _changed = false;
        await _writePrefs();
      } catch (e) {
        debugPrint('Not saved: $e');
      } finally {
        _saving = null;
      }
    }();
  }

  bool _chosen = false, _changed = false;

  // ---- Running engine calls

  /// Runs an action; a refusal of the engine becomes a message for the user.
  Future<T?> run<T>(Future<T> Function() action) async {
    _running++;
    notifyListeners();
    try {
      return await action();
    } on EngineException catch (e) {
      final report = this.report;
      if (!e.canceled) notify(e.message, error: true, action: e.internal && report != null ? (label: 'Signaler', onTap: report) : null);
    } on FileSystemException catch (e) {
      debugPrint('$e');
      // The numbers of Linux, the same on every phone.
      notify(switch (e.osError?.errorCode) {
        28 => 'disk-full',
        2 => 'file-gone',
        _ => 'file-refused',
      }, error: true);
    } finally {
      _running--;
      notifyListeners();
    }
    return null;
  }

  /// Something only the user knows, needed in the middle of an action, or of one inside another: the app does not look busy meanwhile.
  Future<T> ask<T>(Future<T> Function() question) async {
    final waiting = _running;
    _running = 0;
    notifyListeners();
    try {
      return await question();
    } finally {
      _running += waiting;
      notifyListeners();
    }
  }

  /// An action that changes the plate and answers with the new one.
  Future<bool> edit(String method, [Json arguments = const {}]) async {
    final done = await run(() async {
      final reply = await engine.call(method, arguments) as Json;
      if (reply['presets'] == true) presets = Presets(await engine.call('presets') as Json);
      await adoptScene(reply);
      if (reply['note'] case final String note) notify(note);
      return true;
    });
    return done ?? false;
  }

  /// Takes the state of the project as the engine tells it. The plate shown may be another one than before.
  Future<void> adoptScene(Json json, {bool changed = true}) async {
    final before = scene.shown;
    scene = Scene(json);
    _changed |= changed;
    final now = scene.shown!, moved = before?.id != now.id || before?.file != now.file;
    final kept = selection.where((id) => scene.instance(id) != null).toSet();
    if (_part != null && part == null) {
      // Another one took its place, or it is gone.
      final next = json['volume'] as int? ?? _neighbour(kept);
      unawaited(next == null ? select(kept) : selectPart(next));
    } else if (kept.length != selection.length) {
      unawaited(select(kept));
    }
    if (scene.isEmpty || moved) _noHint();
    if (selection.isEmpty && tool != Tool.paint) unawaited(_setTool(Tool.none));
    _follow();
    notifyListeners();
    if (moved || jsonEncode(before?.config) != jsonEncode(now.config)) {
      // It may have its own bed, and its own order of printing.
      presets = Presets(await engine.call('presets') as Json);
    }
    if (moved) await _followResult();
    notifyListeners();
  }

  /// Another part of an object that still has several.
  int? _neighbour(Set<int> instances) {
    final object = instances.isEmpty ? null : scene.objectOf(instances.first);
    return object == null || object.volumes.length < 2 ? null : object.volumes.last.id;
  }

  /// The slicing the engine holds for the plate shown.
  Future<void> _followResult() async {
    final summary = await engine.call('result') as Json?;
    result = summary == null ? null : SliceResult(summary);
    preview = null;
    if (result == null) stage = Stage.prepare;
    await _showStage();
  }

  /// Puts the objects on the screen, or the layers. A G-code has nothing but its layers: they come when they are read.
  Future<void> _showStage() async {
    await assembly.show(stage == Stage.assembly);
    if (stage == Stage.prepare && scene.shown?.file != null) {
      unawaited(run(() => engine.call('preview.show', {'on': true})));
      return;
    }
    await engine.call('preview.show', {'on': stage == Stage.preview});
    if (stage == Stage.preview) preview ??= PreviewInfo(await engine.call('preview.info') as Json);
    notifyListeners();
  }

  /// One of the models changed something that the screen or the handles depend on.
  void tell() => notifyListeners();

  /// The open tool shows the object as it is now.
  void _follow() {
    if (selection.isEmpty) return;
    if (tool == Tool.cut) cut.begin(selectedInstances.first);
    if (tool == Tool.heights) heights.begin(selectedObjects.first);
    if (tool == Tool.ears) ears.begin(selectedInstances.first);
    if (tool == Tool.measure) measure.begin();
    if (tool == Tool.text) emboss.begin(selectedInstances.first);
  }

  // ---- Printer, filaments, profiles

  Future<void> _presets(String method, [Json arguments = const {}]) => run(() async => adoptPresets(await engine.call(method, arguments) as Json));

  Future<void> adoptPresets(Json state) async {
    presets = Presets(state);
    await adoptScene(await engine.call('scene') as Json);
  }

  /// Set after the very first choice of a printer: the screen then offers to connect to it.
  bool offerLink = false;

  Future<void> choosePrinter(String preset, {Changes changes = Changes.dropped}) async {
    final first = firstRun;
    _chosen = true;
    await _presets('printer.select', {'preset': preset, 'keep': changes == Changes.kept});
    offerLink = first && printerCanBeLinked;
    await setPref('session', await engine.call('session'));
    watch.follow();
    unawaited(engine.call('view.look', {'direction': 'iso'}));
  }

  Future<void> choosePrint(String preset, {Changes changes = Changes.dropped}) => _presets('print.select', {'preset': preset, 'keep': changes == Changes.kept});
  Future<void> choosePlate(String value) => _presets('plate.set', {'value': value});
  Future<void> setFilaments(List<FilamentSlot> slots) => _presets('filaments.set', {
    'slots': [for (final s in slots) s.toJson()],
  });
  Future<void> savePreset(String type, String name) => _presets('preset.save', {'type': type, 'name': name});
  Future<void> discardPreset(String type) => _presets('preset.discard', {'type': type});
  Future<void> deletePreset(String type, String name) => _presets('preset.delete', {'type': type, 'name': name});
  Future<void> renamePreset(String type, String name, String to) => _presets('preset.rename', {'type': type, 'name': name, 'to': to.trim()});
  Future<void> refreshPresets() => _presets('presets');

  /// What each nozzle purges between two filaments, and the density of these in g/cm³.
  Future<({List<Purge> nozzles, List<double> densities})> purge() async => _purge(await engine.call('flush') as Json);

  /// Changes some of it, see `flush.set` in the engine.
  Future<({List<Purge> nozzles, List<double> densities})?> setPurge(Json change) => run(() async {
    final next = _purge(await engine.call('flush.set', change) as Json);
    await adoptPresets(await engine.call('presets') as Json);
    return next;
  });

  static ({List<Purge> nozzles, List<double> densities}) _purge(Json reply) =>
      (nozzles: [for (final n in reply['nozzles'] as List) Purge(n as Json)], densities: [for (final d in reply['densities'] as List) (d as num).toDouble()]);

  /// The names of the settings changed since the profile was saved.
  Future<List<String>> changedSettings(String type) async {
    final config = ConfigValues(await engine.call('config', {'type': type}) as Json);
    final names = await SettingsModel.definitionsOf(engine, type);
    return [for (final key in config.saved.keys) names[key]?.fullLabel ?? key];
  }

  Future<List<OwnProfile>> ownProfiles() async => [for (final p in await engine.call('profiles') as List) OwnProfile(p as Json)];

  static const swatches = ['#FFFFFF', '#212121', '#E53935', '#1E88E5', '#43A047', '#FDD835', '#FB8C00', '#8E24AA', '#8D6E63', '#90A4AE'];

  Future<void> addFilament() {
    final used = presets.filaments.map((f) => formatColor(f.color)).toSet();
    final color = swatches.firstWhere((c) => !used.contains(c), orElse: () => swatches.first);
    return setFilaments([...presets.filaments, presets.filaments.last.copyWith(color: parseColor(color))]);
  }

  // ---- Plate

  /// Lets the user choose files of the phone, then opens them.
  Future<void> pickFiles() async {
    final files = await run(device.pickModels);
    if (files != null && files.isNotEmpty) await intake.open(files);
  }

  /// See [Intake.open], which gives them. Those already sliced have plates of their own.
  Future<void> addModels(List<PickedFile> files) => run(() async {
    final added = <int>[], told = <String>{}, sliced = <PickedFile>[];
    var decided = false, failed = false;
    for (final file in files) {
      final blank = !scene.hasProject;
      final Json reply;
      try {
        if (gcodeFile.hasMatch(file.name)) {
          sliced.add(file);
          continue;
        }
        int? plate = -1;
        if (file.name.toLowerCase().endsWith('.3mf')) {
          final plates = [
            for (final p in await engine.call('file.plates', {'path': file.path, 'folder': folders.cache}) as List) FilePlate(p as Json),
          ];
          final questions = intake.questions;
          if (plates.length > 1 && questions != null) plate = await ask<int?>(() => questions.whichPlate(file.name, plates));
          if (plate == null) continue;
          final chosen = plates.where((p) => plate == -1 || p.index == plate), ready = [...chosen.where((p) => p.gcode != null)];
          if (ready.isNotEmpty) sliced.addAll(await _slicedIn(file, ready));
          if (ready.isNotEmpty && ready.length == chosen.length) continue;
        }
        final read = await _read(file, {'path': file.path, 'name': file.name, 'settings': blank, 'plate': plate});
        if (read == null) continue;
        reply = read;
      } on EngineException catch (e) {
        told.add('${file.name} : ${words(e.message)}');
        failed = true;
        continue;
      }
      if (blank) projectName = file.name.replaceFirst(RegExp(r'\.[^.]+$'), '');
      await adoptScene(reply['scene'] as Json);
      added.addAll((reply['objects'] as List).cast<int>());
      for (final note in reply['notes'] as List) {
        told.add(words(note as String));
      }
      if (reply['settings'] == true) {
        presets = Presets(await engine.call('presets') as Json);
        decided = true;
        told.add('Les réglages du fichier ont été repris.');
      }
    }
    if (sliced.isNotEmpty) {
      final wrong = await _openSliced(sliced);
      told.addAll(wrong);
      failed |= wrong.isNotEmpty;
    }
    if (told.isNotEmpty) notify(told.join('\n'), error: failed);
    // Some may be on other plates.
    final here = [...scene.objects.where((o) => added.contains(o.id))];
    if (here.isEmpty) return;
    await show(Stage.prepare);
    await select({for (final o in here) o.instances.first.id});
    await engine.call('view.frame');
    unawaited(_lookAt([for (final o in here.take(20)) o.id], decided: decided));
  });

  /// Lets the user choose a picture, to make a piece of it.
  Future<void> pickPicture() async {
    final files = await run(device.pickPictures);
    if (files != null && files.isNotEmpty) await intake.open(files);
  }

  /// See [PictureModel], which says what to make of it.
  Future<void> addPicture(String name, Json request) async {
    final blank = !scene.hasProject, before = {for (final o in scene.objects) o.id};
    final reply = await engine.call('picture.add', request) as Json;
    if (blank) projectName = name;
    await adoptScene(reply);
    await show(Stage.prepare);
    await select({for (final o in scene.objects.where((o) => !before.contains(o.id))) o.instances.first.id});
    await engine.call('view.frame');
  }

  /// Adds a file. What a CAD program made takes a while to become triangles: one sees how far it is, and may give up, which answers null.
  Future<Json?> _read(PickedFile file, Json how) async {
    Future<Json> add() async => await engine.call('model.add', how) as Json;
    if (!solidFile.hasMatch(file.name) || await File(file.path).length() < _long) return add();
    reading = 'Lecture de la pièce';
    EngineException? wrong;
    final reply = await _following(() async {
      try {
        return await add();
      } on EngineException catch (e) {
        if (e.canceled) rethrow;
        wrong = e;
        return null;
      }
    }, saying: 'Lecture de ${file.name}');
    reading = null;
    if (wrong case final e?) throw e;
    return reply;
  }

  /// Bytes from which the reading of a [solidFile] is felt.
  static const _long = 1500000;

  /// The G-codes of these plates, in an archive that the desktop made of what it sliced.
  Future<List<PickedFile>> _slicedIn(PickedFile file, List<FilePlate> plates) async {
    final files = await engine.call('zip.extract', {
      'path': file.path,
      'folder': '${folders.cache}/given/${file.path.hashCode}',
      'files': [for (final p in plates) p.gcode],
    }) as List;
    final name = file.name.replaceFirst(RegExp(r'(\.gcode)?\.3mf$', caseSensitive: false), '');
    String suffix(FilePlate p) => plates.length == 1 ? '' : ' ${p.name.isEmpty ? 'plateau ${p.index + 1}' : p.name}';
    return [for (final (i, p) in plates.indexed) (path: files[i]['path'] as String, name: '$name${suffix(p)}.gcode')];
  }

  /// Opens G-codes, and shows the layers of the last one. Answers with what went wrong.
  Future<List<String>> _openSliced(List<PickedFile> files) async {
    final wrong = <String>[];
    var opened = false;
    reading = 'Lecture du G-code';
    await _following(() async {
      for (final (i, file) in files.indexed) {
        series = (at: i + 1, of: files.length);
        percent = 0;
        try {
          await gcodes.create(recursive: true);
          final kept = await File(file.path).copy('${gcodes.path}/${DateTime.now().microsecondsSinceEpoch}.gcode');
          final name = file.name.replaceFirst(gcodeFile, '.gcode');
          final reply = await engine.call('gcode.open', {'path': kept.path, 'name': name, 'own': true, 'more': opened}) as Json;
          opened = true;
          await adoptScene(reply);
        } on EngineException catch (e) {
          if (e.canceled) rethrow;
          wrong.add('${file.name} : ${words(e.message)}');
        }
      }
      return true;
    }, saying: 'Lecture du G-code');
    reading = null;
    series = null;
    if (opened) {
      await show(Stage.preview);
      await engine.call('view.frame');
    } else {
      // The layers of this plate, if they were on the screen.
      await _showStage();
    }
    return wrong;
  }

  /// Would the objects just added be better otherwise?
  /// The user goes on meanwhile: a large object takes a while, and whatever is asked of the engine comes first.
  Future<void> _lookAt(List<int> objects, {required bool decided}) async {
    final turn = ++_looking;
    final seen = <List<Posture>>[];
    try {
      for (final id in objects) {
        List<dynamic>? postures;
        for (var tries = 0; postures == null; tries++) {
          if (tries > 0) await Future<void>.delayed(const Duration(milliseconds: 500));
          if (turn != _looking || tries > 40) return;
          if (busy) continue;
          if (!scene.objects.any((o) => o.id == id)) break;
          postures = await engine.glance(id);
        }
        if (postures != null) seen.add([for (final p in postures) Posture(p as Json)]);
      }
      final config = ConfigValues(await engine.call('config', {'type': 'print'}) as Json);
      if (turn != _looking || seen.isEmpty) return;
      final look = firstLook(seen, supportsOn: config.text('enable_support') == '1');
      // The author of a project already thought about it.
      hint = look.gain || !decided ? look : null;
      notifyListeners();
    } on EngineException catch (_) {
      // Nothing to say about it, then.
    }
  }

  Future<void> addShape(String shape, String name) async {
    if (!await edit('shape.add', {'shape': shape, 'name': name, 'size': 20})) return;
    if (projectName.isEmpty) projectName = name;
    await select({scene.objects.last.instances.first.id});
    await engine.call('view.frame');
  }

  /// One of the models that come with the app.
  Future<void> addReady(String id, String name) => run(() async {
    final reply = await engine.call('model.add', {'ready': id, 'name': name, 'settings': false}) as Json;
    if (projectName.isEmpty) projectName = name;
    await adoptScene(reply['scene'] as Json);
    await show(Stage.prepare);
    await select({for (final o in scene.objects.where((o) => (reply['objects'] as List).contains(o.id))) o.instances.first.id});
    await engine.call('view.frame');
  });

  // ---- Test prints

  /// The last object made for this test: its result is read hours later.
  Calibration? lastCalibration(Test test) => Calibration.from((prefs['calibrations'] as Json?)?[test.name] as Json?);

  /// On a plate of its own, when this one already has objects.
  Future<bool> startCalibration(Calibration next) async {
    final blank = scene.isBlank, before = scene.shown?.id;
    await show(Stage.prepare);
    if (!await edit('calibration.start', next.request)) return false;
    if (blank) projectName = next.test.object;
    if (before != scene.shown?.id) notify('L’objet du test est sur un plateau à part. Les vôtres n’ont pas changé.');
    await select({});
    await engine.call('view.frame');
    await setPref('calibrations', {...?prefs['calibrations'] as Json?, next.test.name: scene.calibration});
    return true;
  }

  /// Gives the filament, or the printer, what its test showed.
  Future<bool> applyCalibration(Calibration made, List<double> values) async {
    final slot = made.slot.clamp(0, presets.filaments.length - 1);
    final done = await run(() async {
      final limits = made.test.ofPrinter ? ConfigValues(await engine.call('config', {'type': 'printer'}) as Json) : null;
      for (final MapEntry(key: type, value: settings) in made.settings(values).entries) {
        // A limit of the printer is only raised.
        settings.removeWhere((key, value) => key.startsWith('machine_max_') && (double.tryParse(limits!.text(key)) ?? 0) >= (value as num));
        if (settings.isEmpty) continue;
        final reply = await engine.call('config.set', {'type': type, if (type == 'filament') 'slot': slot, 'values': settings}) as Json;
        for (final message in reply['messages'] as List? ?? const []) {
          notify(message as String);
        }
        if (reply['question'] != null) return false;
      }
      return true;
    });
    if (done != true) return false;
    await refreshPresets();
    notify(switch (made.test) {
      Test.cornering => 'Les angles sont réglés. Enregistrez le profil d’impression pour garder ce réglage.',
      Test(ofPrinter: true) => 'L’imprimante est réglée. Enregistrez son profil pour garder ce réglage.',
      _ => '${presets.filaments[slot].label} est réglé. Enregistrez ce profil dans ses réglages pour le garder à part.',
    });
    return true;
  }

  Future<void> newProject() async {
    projectName = '';
    await edit('clear');
  }

  Future<void> openProject(String path, String name) => run(() async {
    final reply = await engine.call('project.open', {'path': path, 'name': name}) as Json;
    projectName = name;
    _noHint();
    await adoptScene(reply['scene'] as Json);
    await engine.call('view.look', {'direction': 'iso'});
  });

  Directory get projects => Directory('${folders.data}/projects');

  /// The last one first.
  List<SavedProject> get savedProjects => !projects.existsSync()
      ? const []
      : ([
          for (final file in projects.listSync().whereType<File>())
            if (file.path.endsWith('.3mf') && !file.path.endsWith('.new.3mf'))
              (path: file.path, name: file.uri.pathSegments.last.replaceFirst(RegExp(r'\.3mf$'), ''), date: file.lastModifiedSync(), bytes: file.lengthSync()),
        ]..sort((a, b) => b.date.compareTo(a.date)));

  Future<bool> saveProject(String name) async {
    final clean = name.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), ' ').trim();
    if (clean.isEmpty) return false;
    final done = await run(() async {
      await projects.create(recursive: true);
      final path = '${projects.path}/$clean';
      await engine.call('project.save', {'path': '$path.3mf.new.3mf'});
      await File('$path.3mf.new.3mf').rename('$path.3mf');
      await engine.call('view.snapshot', {'path': '$path.png', 'width': 480, 'height': 360});
      projectName = clean;
      notify('Projet « $clean » enregistré${scene.plates.any((p) => p.file != null) ? ', sans les G-code' : ''}.');
      return true;
    });
    return done ?? false;
  }

  /// Writes a file in the cache, ready to be shared or saved elsewhere.
  Future<String?> export(String method, String extension, [Json arguments = const {}]) => run(() async {
    final path = '${folders.cache}/export.$extension';
    await engine.call(method, {...arguments, 'path': path});
    return path;
  });

  Future<void> undo() => edit('undo');
  Future<void> redo() => edit('redo');

  // ---- Selection and tools

  List<SceneObject> get selectedObjects => [
    for (final o in scene.objects)
      if (o.instances.any((i) => selection.contains(i.id))) o,
  ];
  List<SceneInstance> get selectedInstances => [
    for (final i in scene.instances)
      if (selection.contains(i.id)) i,
  ];

  Future<void> select(Set<int> instances) async {
    selection = instances;
    _part = null;
    if (selection.isEmpty && tool != Tool.paint) await _setTool(Tool.none);
    _follow();
    notifyListeners();
    await engine.call('view.select', {'instances': instances.toList()});
  }

  Future<void> selectAll() => select({for (final i in scene.instances) i.id});

  int? _part;

  /// What the tools act on in the selected object, when it is not the whole of it.
  SceneVolume? get part => _part == null ? null : scene.volume(_part!);

  /// Always in the first copy of its object, where the engine tells its place.
  Future<void> selectPart(int volume) async {
    final copy = scene.objectWith(volume)!.instances.first.id;
    if (tool.one) await _setTool(Tool.none);
    selection = {copy};
    _part = volume;
    notifyListeners();
    await engine.call('view.select', {
      'instances': [copy],
      'volume': volume,
    });
  }

  /// A new part, in hand at once. With [path], the shape is that of a file.
  Future<void> addPart(SceneObject object, Role role, String name, {String? shape, String? path}) => run(() async {
    final reply = await engine.call('shape.add', {'object': object.id, 'type': role.name, 'name': name, 'shape': ?shape, 'path': ?path}) as Json;
    await adoptScene(reply);
    if (reply['note'] case final String note) notify(note);
    await selectPart(reply['volume'] as int);
    await setTool(Tool.move);
  });

  /// The same with files of the phone.
  Future<void> addPartFile(SceneObject object, Role role) async {
    for (final file in await run(device.pickModels) ?? const <PickedFile>[]) {
      await addPart(object, role, file.name.replaceFirst(RegExp(r'\.[^.]+$'), ''), path: file.path);
    }
  }

  /// Another shape for a part, from a file of the phone.
  Future<void> replacePart(int volume) => run(() async {
    final files = await device.pickModels();
    if (files.isEmpty) return;
    await edit('replace', {'volume': volume, 'path': files.first.path, 'name': files.first.name});
  });

  /// What the tools move, turn and size.
  Placed get held => part ?? selectedInstances.first;
  Json get target => _part == null ? {'instances': selection.toList()} : {'volume': _part};

  Json get targetObjects => {
    'objects': [for (final o in selectedObjects) o.id],
  };

  Future<void> setTool(Tool next) async {
    await _setTool(next);
    notifyListeners();
  }

  Future<void> _setTool(Tool next) async {
    if (next != Tool.cut) cut.end();
    if (next != Tool.heights) heights.end();
    if (next != Tool.ears) ears.end();
    if (next != Tool.measure) measure.end();
    if (next != Tool.text) emboss.end();
    tool = next;
    _follow();
  }

  Tool? _close;

  /// The panels have their size. What a tool works on comes close when it opens; from then on, only the user moves the view.
  Future<void> approach() async {
    if (_close == tool) return;
    _close = tool;
    if (tool.close) await engine.call('view.approach');
  }

  /// End of a drag on the plate.
  Future<void> moveSelection(double dx, double dy) async {
    await edit('move', {
      ...target,
      'delta': [dx, dy, 0],
    });
    view.drag(0, 0);
  }

  // ---- Painting

  PaintKind? painting;
  bool paintUndo = false, paintRedo = false;

  void _paintState(dynamic json) {
    paintUndo = (json as Json)['undo'] == true;
    paintRedo = json['redo'] == true;
    notifyListeners();
  }

  Future<void> startPainting(PaintKind kind) => run(() async {
    final angle = kind == PaintKind.support ? 45 : 0;
    final state = await engine.call('paint.begin', {'kind': kind.name, 'overhangAngle': angle});
    painting = kind;
    await _setTool(Tool.paint);
    _paintState(state);
  });

  Future<void> paint(String action, [Json arguments = const {}]) => run(() async => _paintState(await engine.call('paint.$action', arguments)));

  /// Called after each stroke: the engine paints on its own thread.
  Future<void> strokeDone() async {
    paintUndo = true;
    paintRedo = false;
    notifyListeners();
  }

  Future<void> endPainting({bool keep = true}) async {
    painting = null;
    tool = Tool.none;
    await edit('paint.end', {'keep': keep});
    if (keep) unawaited(refreshPresets());
  }

  // ---- What happens at a layer

  /// Before the layer at this height; a null [type] takes it away.
  Future<bool> setLayerCode(double z, String? type, {int filament = 1, String text = ''}) =>
      edit('layer.code', {'z': z, 'type': type, 'filament': filament, 'text': text});

  /// The slicing about which the user no longer wants to hear of waste.
  SliceResult? quietWaste;
  void hushWaste(SliceResult result) {
    quietWaste = result;
    notifyListeners();
  }

  /// Changes one setting of the print, for a button that offers it.
  Future<void> setPrint(Json values) async {
    await run(() async => engine.call('config.set', {'type': 'print', 'values': values}));
    await refreshPresets();
  }

  /// Changes settings of the print or of a filament, for a button that offers them. False when they are refused.
  Future<bool> setProfile(String type, Json values, {int slot = 0}) async {
    final done = await run(() async {
      final reply = await engine.call('config.set', {
        'type': type,
        if (type == 'filament') 'slot': slot,
        'values': values,
        'answers': const [true, true, true],
      }) as Json;
      for (final message in reply['messages'] as List? ?? const []) {
        notify(message as String);
      }
      return true;
    });
    await refreshPresets();
    return done == true;
  }

  // ---- Slicing and preview

  Future<void> show(Stage next) async {
    if (stage == next || next == Stage.preview && result == null) return;
    stage = next;
    if (next != Stage.prepare) unawaited(_setTool(Tool.none));
    await run(_showStage);
  }

  /// Slices the plate shown, then shows its layers.
  Future<bool> slice() async {
    if (slicing) return false;
    if (!scene.instances.any((i) => i.printable)) {
      notify('Il n’y a rien à imprimer sur ce plateau.', error: true);
      return false;
    }
    final done = await _slicing(() async {
      await _slice();
      preview = PreviewInfo(await engine.call('preview.info') as Json);
      return true;
    });
    if (done != true) return false;
    stage = Stage.preview;
    unawaited(_setTool(Tool.none));
    await run(_showStage);
    await engine.call('view.frame');
    return true;
  }

  /// Slices the plates that need it one after the other, then comes back to this one. What is wrong with one does not stop the others.
  Future<void> sliceAll() async {
    if (slicing) return;
    final waiting = [
      for (final p in scene.plates)
        if (!p.isEmpty && p.sliced?.fresh != true) p.id,
    ];
    final here = scene.shown!.id, failed = <String>[];
    await _slicing(() async {
      for (final (i, id) in waiting.indexed) {
        series = (at: i + 1, of: waiting.length);
        percent = 0;
        step = '';
        final index = await plates.bring(id);
        try {
          await _slice();
        } on EngineException catch (e) {
          if (e.canceled) rethrow;
          failed.add('${plates.nameOf(index)} : ${words(e.message)}');
        }
      }
      return true;
    });
    series = null;
    await run(() => plates.bring(here));
    if (failed.isNotEmpty) notify(failed.join('\n'), error: true);
  }

  /// The filaments the user agreed to print together although their temperatures differ.
  String? _mixed;

  Future<void> _slice() async {
    final together = [for (final filament in presets.filaments) filament.preset].join('\n');
    try {
      result = SliceResult(await engine.call('slice', {'mixed': _mixed == together}) as Json);
    } on EngineException catch (e) {
      // It may have dropped the previous one before giving up.
      await _followResult();
      if (e.message != 'mixed-temperatures') rethrow;
      if (!await ask(() async => await intake.questions?.mixTemperatures() ?? false)) throw const EngineException('', canceled: true);
      _mixed = together;
      return await _slice();
    } finally {
      await adoptScene(await engine.call('scene') as Json, changed: false);
    }
  }

  /// How far the slicing is, from 0 to 1.
  double get progress => series == null ? percent / 100 : (series!.at - 1 + percent / 100) / series!.of;

  /// The engine reads a G-code: like slicing, it takes a while and can be stopped.
  /// What it does then, or null.
  String? reading;

  Future<T?> _slicing<T>(Future<T> Function() work) => _following(work, saying: 'Découpe en cours', done: 'Découpe terminée');

  /// Follows the engine during a long work, which the user can stop. The phone tells it when the app is not on the screen.
  Future<T?> _following<T>(Future<T> Function() work, {required String saying, String done = ''}) async {
    slicing = true;
    _noHint();
    percent = 0;
    step = '';
    notifyListeners();
    if (painting != null) await endPainting();
    await saveNow();
    var told = -1;
    final since = DateTime.now();
    final timer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      final now = engine.progress();
      if (now.percent >= 0) percent = now.percent;
      if (now.step.isNotEmpty) step = now.step;
      // Short jobs do not deserve a notification.
      final long = DateTime.now().difference(since) > const Duration(milliseconds: 1500), part = (progress * 100).floor();
      if (long && part != told) unawaited(device.working(saying, told = part));
      notifyListeners();
    });
    final reply = await run(work);
    timer.cancel();
    slicing = false;
    unawaited(device.working(reply == null ? '' : done, null));
    notifyListeners();
    return reply;
  }

  void cancelSlicing() => engine.cancel();

  @override
  void dispose() {
    _looking++;
    watch.dispose();
    follow.dispose();
    advisor.dispose();
    cut.dispose();
    heights.dispose();
    ears.dispose();
    updates.dispose();
    _notices.close();
    super.dispose();
  }
}
