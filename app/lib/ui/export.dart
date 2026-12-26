import 'package:material_ui/material_ui.dart';

import '../state/studio.dart';
import 'widgets.dart';

/// Writes a file and hands it to the phone's share sheet.
Future<void> exportFile(Studio studio, String method, String extension, String name, [Map<String, dynamic> arguments = const {}]) async {
  final path = await studio.export(method, extension, arguments);
  if (path != null) await studio.run(() => studio.device.share(path, _named(name, extension)));
}

/// The meshes, in the format that the user chooses. Those of some objects, or of the whole plate.
Future<void> exportMesh(BuildContext context, String name, [Map<String, dynamic> objects = const {}]) async {
  final studio = context.readStudio;
  final format = await openSheet<String>(
    context,
    Builder(
      builder: (context) => ListView(
        shrinkWrap: true,
        children: [
          for (final (format, use) in const [('stl', 'Le format que tout le monde lit'), ('drc', 'Bien plus léger, pour ElegooSlicer, OrcaSlicer et Lamelle')])
            ListTile(leading: const Icon(Icons.view_in_ar), title: Text(format.toUpperCase()), subtitle: Text(use), onTap: () => closePage(context, format)),
        ],
      ),
    ),
  );
  if (format != null) await exportFile(studio, 'export.stl', format, name, objects);
}

/// Writes a file and lets the user choose where it goes.
Future<void> saveFile(Studio studio, String method, String extension, String name) async {
  final path = await studio.export(method, extension);
  if (path == null) return;
  final saved = await studio.run(() => studio.device.saveCopy(path, _named(name, extension)));
  if (saved ?? false) studio.notify('Fichier enregistré.');
}

String _named(String name, String extension) => name.toLowerCase().endsWith('.$extension') ? name : '$name.$extension';
