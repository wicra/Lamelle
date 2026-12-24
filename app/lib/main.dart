import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'engine.dart';
import 'mesh.dart';
import 'viewer.dart';

void main() => runApp(const SlicerApp());

const printers = [BuildVolume('Elegoo Centauri 2', 256, 256, 256)];

class SlicerApp extends StatelessWidget {
  const SlicerApp({super.key, this.engine = const NoEngine(), this.initial});
  final SlicingEngine engine;
  final LoadedModel? initial;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Slicer',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: const Color(0xFF1565C0)),
    darkTheme: ThemeData(colorSchemeSeed: const Color(0xFF1565C0), brightness: Brightness.dark),
    home: HomePage(engine: engine, initial: initial),
  );
}

class LoadedModel {
  LoadedModel(this.name, this.triangles, this.analysis);
  final String name;
  final Triangles triangles;
  final Analysis analysis;

  static LoadedModel parse((String, Uint8List) file) {
    final triangles = parseMesh(file.$1, file.$2);
    return LoadedModel(file.$1, triangles, analyze(triangles));
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.engine, this.initial});
  final SlicingEngine engine;
  final LoadedModel? initial;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late LoadedModel? model = widget.initial;
  Turn turn = Turn.asIs;
  BuildVolume printer = printers.first;
  bool busy = false;

  Triangles? _shown;
  (LoadedModel, Turn)? _shownFor;
  Triangles get shown {
    final key = (model!, turn);
    if (key != _shownFor) {
      _shownFor = key;
      _shown = orient(model!.triangles, turn);
    }
    return _shown!;
  }

  void say(String message) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  Future<void> run(Future<void> Function() task) async {
    setState(() => busy = true);
    try {
      await task();
    } on FormatException catch (e) {
      if (mounted) say(e.message);
    } catch (e) {
      if (mounted) say('Échec : $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> import() => run(() async {
    final files = await FilePicker.pickFiles(); // no extension filter: phones often lack a STL type
    if (files.isEmpty) return;
    final file = files.first;
    final loaded = await compute(LoadedModel.parse, (file.name, await file.readAsBytes()));
    setState(() {
      model = loaded;
      turn = Turn.asIs;
    });
  });

  Future<void> export() => run(() async {
    final base = model!.name.replaceFirst(RegExp(r'\.[^.]+$'), '');
    final saved = await FilePicker.saveFile(fileName: '${base}_oriente.stl', bytes: toBinaryStl(shown));
    if (saved != null && mounted) say('STL orienté enregistré.');
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Slicer')),
    body: SafeArea(child: model == null ? _welcome() : _workspace()),
    floatingActionButton: model == null
        ? null
        : FloatingActionButton.small(
            onPressed: busy ? null : import,
            tooltip: 'Importer',
            child: const Icon(Icons.folder_open),
          ),
    floatingActionButtonLocation: FloatingActionButtonLocation.endTop,
  );

  Widget _welcome() => Center(
    child: busy
        ? const CircularProgressIndicator()
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.view_in_ar, size: 96, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 16),
              const Text('Tout reste sur ton téléphone.'),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: import,
                icon: const Icon(Icons.folder_open),
                label: const Text('Importer un modèle (STL, OBJ)'),
              ),
            ],
          ),
  );

  Widget _workspace() {
    final a = model!.analysis;
    final current = a.orientations[turn.index];
    final best = a.best(printer);
    String mm(double v) => v.toStringAsFixed(1);
    return Column(
      children: [
        if (busy) const LinearProgressIndicator(),
        Expanded(flex: 4, child: MeshViewer(triangles: shown)),
        Expanded(
          flex: 5,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(model!.name, style: Theme.of(context).textTheme.titleLarge),
              Text('${a.triangleCount} triangles · ${a.volumeCm3.toStringAsFixed(1)} cm³'),
              if ((a.openEdges ?? 0) > 0)
                Text(
                  'Maillage ouvert (${a.openEdges} arêtes) : à réparer avant impression.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 12),
              DropdownMenu<BuildVolume>(
                label: const Text('Imprimante'),
                initialSelection: printer,
                expandedInsets: EdgeInsets.zero,
                dropdownMenuEntries: [for (final p in printers) DropdownMenuEntry(value: p, label: p.name)],
                onSelected: (p) => setState(() => printer = p ?? printer),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final t in Turn.values)
                    ChoiceChip(label: Text(t.label), selected: t == turn, onSelected: (_) => setState(() => turn = t)),
                ],
              ),
              const SizedBox(height: 8),
              Text('${mm(current.width)} × ${mm(current.depth)} × ${mm(current.height)} mm'),
              Text(current.fits(printer) ? 'Tient dans le volume d’impression.' : 'Trop grand pour cette imprimante.'),
              Text(
                'Contact plateau : ${current.bedContactMm2.round()} mm² · supports (estimation haute) : '
                '${current.supportCm3.toStringAsFixed(1)} cm³',
              ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: best == null || best.turn == turn ? null : () => setState(() => turn = best.turn),
                icon: const Icon(Icons.auto_fix_high),
                label: const Text('Meilleure orientation'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: busy ? null : export,
                icon: const Icon(Icons.save_alt),
                label: const Text('Exporter le STL orienté'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: widget.engine.available && !busy && current.fits(printer)
                    ? () => run(() async {
                        final gcode = await widget.engine.slice(shown, printer);
                        await FilePicker.saveFile(fileName: '${model!.name}.gcode', bytes: gcode);
                      })
                    : null,
                icon: const Icon(Icons.layers),
                label: const Text('Découper en G-code'),
              ),
              if (!widget.engine.available)
                Text(
                  'Découpe pas encore disponible : le moteur reste à intégrer.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
