import '../state/studio.dart';

/// Writes a file and hands it to the phone's share sheet.
Future<void> exportFile(Studio studio, String method, String extension, String name, [Map<String, dynamic> arguments = const {}]) async {
  final path = await studio.export(method, extension, arguments);
  if (path != null) await studio.run(() => studio.device.share(path, _named(name, extension)));
}

/// Writes a file and lets the user choose where it goes.
Future<void> saveFile(Studio studio, String method, String extension, String name) async {
  final path = await studio.export(method, extension);
  if (path == null) return;
  final saved = await studio.run(() => studio.device.saveCopy(path, _named(name, extension)));
  if (saved ?? false) studio.notify('Fichier enregistré.');
}

String _named(String name, String extension) => name.toLowerCase().endsWith('.$extension') ? name : '$name.$extension';
