import 'dart:io';

import '../engine/engine.dart';
import '../engine/models.dart';
import '../platform.dart';
import 'picture.dart';
import 'studio.dart';

/// What the app can put on the plate.
const modelFormats = 'STL, STEP, 3MF, OBJ, AMF, DRC, SVG';

/// What CAD programs draw: exact surfaces, not triangles.
final solidFile = RegExp(r'\.(step|stp)$', caseSensitive: false);

/// What it opens to look at and to print, already sliced. The binary one is there to be explained.
final gcodeFile = RegExp(r'\.(gcode|gco|g|bgcode)$', caseSensitive: false);

/// What only the user can tell about the files being opened. The home screen asks.
abstract interface class Questions {
  /// Its index in the file, or -1 for all of them. Null gives up.
  Future<int?> whichPlate(String file, List<FilePlate> plates);
  Future<List<ArchiveFile>?> whichModels(String file, List<ArchiveFile> models);
  Future<bool> replaceProfiles(List<String> names);

  /// What to make of it: the page that asks also does it.
  Future<void> openPicture(PickedFile picture);

  /// Whether to print together filaments that are not made for the same temperatures.
  Future<bool> mixTemperatures();
}

/// Receives the files, whatever they are: models, profiles of the desktop, archives of both.
class Intake {
  Intake(this.studio);

  final Studio studio;
  Questions? questions;

  Future<void> _last = Future.value();

  /// One batch after the other: what is done with a file depends on what the plate already holds.
  Future<void> open(List<PickedFile> files) {
    final next = _last.then((_) => studio.run(() => _open(files)));
    _last = next.catchError((_) => null);
    return next;
  }

  static final _models = RegExp(r'\.(stl|oltp|step|stp|3mf|obj|amf|drc|svg)$', caseSensitive: false);

  /// What the desktop, and those it comes from, call the archives of their profiles.
  static final _bundles = RegExp(r'\.(json|elegoo_(printer|filament|bundle)|orca_(printer|filament|bundle)|bbscfg|bbsflmt)$', caseSensitive: false);
  static final _archives = RegExp(r'\.zip$', caseSensitive: false);

  Future<void> _open(List<PickedFile> files) async {
    final models = <PickedFile>[], profiles = <PickedFile>[], pictures = <PickedFile>[], unknown = <String>[];
    await _cleared();
    for (var file in files) {
      if (![_models, gcodeFile, pictureFile, _bundles, _archives].any((kind) => kind.hasMatch(file.name))) file = await _recognised(file);
      if (_models.hasMatch(file.name) || gcodeFile.hasMatch(file.name)) {
        models.add(file);
      } else if (pictureFile.hasMatch(file.name)) {
        pictures.add(file);
      } else if (_bundles.hasMatch(file.name)) {
        profiles.add(file);
      } else if (_archives.hasMatch(file.name)) {
        final found = await _unpack(file);
        models.addAll(found.models);
        if (found.profiles) profiles.add(file);
        if (found.empty) unknown.add('« ${file.name} » ne contient ni modèle ni profil.');
      } else {
        unknown.add('« ${file.name} » : format inconnu. L’app ouvre les fichiers $modelFormats, G-code, ZIP, les images, et les profils d’ElegooSlicer.');
      }
    }
    if (unknown.isNotEmpty) studio.notify(unknown.join('\n'), error: true);
    if (profiles.isNotEmpty) await importProfiles(profiles);
    if (models.isNotEmpty) await studio.addModels(models);
    for (final picture in pictures) {
      await studio.ask(() async => questions?.openPicture(picture));
    }
  }

  Directory get _folder => Directory('${studio.folders.cache}/given');
  Future<void> _cleared() async {
    if (_folder.existsSync()) await _folder.delete(recursive: true);
    await _folder.create(recursive: true);
  }

  /// Some apps hide the name of a file, or change it: what it holds tells more.
  Future<PickedFile> _recognised(PickedFile file) async {
    final start = await File(file.path).openRead(0, 1024).expand((bytes) => bytes).toList();
    final text = String.fromCharCodes(start).trimLeft();
    bool binaryStl() => start.length > 84 && File(file.path).lengthSync() == 84 + 50 * (start[80] | start[81] << 8 | start[82] << 16 | start[83] << 24);
    final extension = switch (text) {
      _ when text.startsWith('PK') => 'zip',
      _ when text.startsWith('ISO-10303-21') => 'step',
      _ when text.startsWith('{') => 'json',
      _ when text.startsWith('GCDE') => 'bgcode',
      _ when text.startsWith('DRACO') => 'drc',
      _ when text.startsWith('\u0089PNG') => 'png',
      _ when text.startsWith('\u00ff\u00d8\u00ff') => 'jpg',
      _ when text.startsWith('RIFF') && text.startsWith('WEBP', 8) => 'webp',
      _ when RegExp('^.{4}ftyp(heic|heix|mif1|msf1|avif)', dotAll: true).hasMatch(text) => 'heic',
      _ when RegExp('^GIF8[79]a').hasMatch(text) => 'gif',
      _ when RegExp(r'^(;|[GM]\d+\b)').hasMatch(text) => 'gcode',
      _ when text.contains('<svg') => 'svg',
      _ when text.contains('<amf') => 'amf',
      _ when binaryStl() || text.startsWith('solid') && text.contains('facet') => 'stl',
      _ => null,
    };
    if (extension == null) return file;
    final copy = await File(file.path).copy('${_folder.path}/${file.path.hashCode}.$extension');
    return (path: copy.path, name: '${file.name}.$extension');
  }

  Future<({List<PickedFile> models, bool profiles, bool empty})> _unpack(PickedFile file) async {
    final reply = await studio.engine.call('zip.list', {'path': file.path}) as Json;
    final folder = '${_folder.path}/${file.path.hashCode}';
    if (reply['project'] == true) {
      // Renamed by the web browser: "piece.3mf.zip".
      final name = file.name.replaceFirst(RegExp(r'(\.3mf)?\.zip$', caseSensitive: false), '.3mf');
      final copy = await File(file.path).copy('$folder.3mf');
      return (models: [(path: copy.path, name: name)], profiles: false, empty: false);
    }
    final all = [for (final f in reply['files'] as List) ArchiveFile(f as Json)];
    final models = [...all.where((f) => f.goesOnPlate)], profiles = all.length > models.length;
    var chosen = models;
    if (models.length > 1) chosen = await studio.ask(() async => await questions?.whichModels(file.name, models) ?? const []);
    if (chosen.isEmpty) return (models: const <PickedFile>[], profiles: profiles, empty: all.isEmpty);
    final files = await studio.engine.call('zip.extract', {
      'path': file.path,
      'folder': folder,
      'files': [for (final f in chosen) f.index],
    }) as List;
    return (models: [for (final f in files) (path: f['path'] as String, name: f['name'] as String)], profiles: profiles, empty: false);
  }

  /// Adds profiles to those of the user, and tells what became of them.
  Future<void> importProfiles(List<PickedFile> files) => studio.run(() async {
    final request = {
      'files': [
        for (final f in files) {'path': f.path, 'name': f.name},
      ],
    };
    var reply = await studio.engine.call('profiles.import', request) as Json;
    final existing = [for (final p in reply['exists'] as List) p['name'] as String];
    if (existing.isNotEmpty && await studio.ask(() async => await questions?.replaceProfiles(existing) ?? false)) {
      reply = await studio.engine.call('profiles.import', {...request, 'replace': true}) as Json;
    }
    await studio.adoptPresets(reply['presets'] as Json);
    final done = [for (final p in reply['done'] as List) p['name'] as String], failed = (reply['failed'] as List).cast<Json>();
    final told = [
      if (done.length == 1) 'Profil « ${done.single} » ajouté.',
      if (done.length > 1) '${done.length} profils ajoutés.',
      for (final f in failed.take(3))
        switch (f['why']) {
          'parent' => '« ${f['file']} » part de « ${f['parent']} », qui n’existe pas dans l’app.',
          'system' => '« ${f['file']} » est déjà fourni avec l’app.',
          _ => '« ${f['file']} » n’est pas un profil lisible.',
        },
      if (failed.length > 3) '${failed.length - 3} autres n’ont pas pu être ajoutés.',
    ];
    if (told.isNotEmpty) studio.notify(told.join('\n'), error: failed.isNotEmpty);
  });
}
