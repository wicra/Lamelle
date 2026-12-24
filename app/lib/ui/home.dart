import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../engine/engine.dart';
import '../state/preview_model.dart';
import '../state/settings.dart';
import '../state/studio.dart';
import 'about.dart';
import 'calibration_view.dart';
import 'export.dart';
import 'filaments_view.dart';
import 'object_tools.dart';
import 'paint_bar.dart';
import 'plate_view.dart';
import 'preview_view.dart';
import 'printers_view.dart';
import 'projects_view.dart';
import 'settings_view.dart';
import 'welcome.dart';
import 'widgets.dart';

/// The plate, with everything else around it.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final Studio _studio = context.readStudio;
  late final _preview = PreviewModel(_studio);
  late final StreamSubscription<Notice> _notices;
  late final _files = _studio.device.opened.listen((file) => _studio.addFiles([file]));

  /// The settings stay open beside the plate on wide screens.
  static const _wide = 900.0;

  /// The view keeps the plate in the middle of what the panels leave free.
  void _panelSized(Size size) {
    _panelSize = size;
    _sized?.cancel();
    // Once the panel has stopped growing.
    _sized = Timer(const Duration(milliseconds: 90), () {
      if (!mounted) return;
      final scale = MediaQuery.devicePixelRatioOf(context);
      final edges = MediaQuery.paddingOf(context);
      final low = _isLow(context);
      unawaited(
        _studio.engine.call('view.margins', {
          'top': (edges.top + (low ? 0 : 60)) * scale,
          'bottom': low ? 0 : (edges.bottom + 14 + _panelSize.height) * scale,
          'right': low ? (edges.right + 14 + _panelSize.width) * scale : 0,
        }),
      );
    });
  }

  Size _panelSize = Size.zero;
  Timer? _sized;

  static bool _isLow(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.height < 520 && size.width > size.height;
  }

  @override
  void initState() {
    super.initState();
    _files;
    _notices = _studio.notices.listen((notice) {
      if (!mounted) return;
      final side = math.max(16.0, (MediaQuery.sizeOf(context).width - 560) / 2);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(notice.text),
            duration: Duration(milliseconds: (2500 + notice.text.length * 45).clamp(3000, 9000)),
            showCloseIcon: true,
            margin: EdgeInsets.fromLTRB(side, 0, side, _isLow(context) ? 16 : 180),
          ),
        );
    });
    if (_studio.welcome case final String text) {
      _studio.welcome = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _studio.notify(text, error: true));
    }
  }

  @override
  void dispose() {
    _sized?.cancel();
    _notices.cancel();
    _files.cancel();
    _preview.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final wide = MediaQuery.sizeOf(context).width >= _wide;
    final preview = studio.stage == Stage.preview && studio.result != null;
    final panel = SizeReporter(
      onSize: _panelSized,
      child: Panel(
        child: SingleChildScrollView(
          child: AnimatedSize(
            duration: const Duration(milliseconds: 160),
            alignment: Alignment.bottomCenter,
            child: studio.slicing
                ? const _Progress()
                : preview
                ? ListenableBuilder(
                    listenable: _preview,
                    builder: (context, _) => PreviewBar(model: _preview, onPrint: () => openSheet<void>(context, const PrintSheet(), height: .8)),
                  )
                : studio.painting != null
                ? PaintBar(key: ValueKey(studio.painting), kind: studio.painting!)
                : _PrepareBar(wide: wide),
          ),
        ),
      ),
    );
    final above = Column(
      children: [
        const _TopBar(),
        const SizedBox(height: 8),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SingleChildScrollView(child: _ViewButtons()),
              const Spacer(),
              if (preview)
                ListenableBuilder(
                  listenable: _preview,
                  builder: (context, _) => _preview.info == null || _preview.info!.layers.isEmpty ? const SizedBox.shrink() : LayerSlider(model: _preview),
                ),
            ],
          ),
        ),
      ],
    );
    final plate = Stack(
      children: [
        Positioned.fill(child: PlateView(studio: studio)),
        SafeArea(
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.2,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: LayoutBuilder(
                builder: (context, box) => _isLow(context)
                    // A phone on its side: the tools go beside the plate.
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(child: above),
                          const SizedBox(width: 8),
                          SizedBox(width: math.min(360, box.maxWidth * .48), child: panel),
                        ],
                      )
                    : Column(
                        children: [
                          Expanded(child: above),
                          const SizedBox(height: 8),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: 640, maxHeight: math.max(120, box.maxHeight - 160)),
                            child: panel,
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
        if (studio.busy && !studio.slicing) const Positioned(top: 0, left: 0, right: 0, child: SafeArea(child: _SlowProgress())),
      ],
    );
    return PopScope(
      // The back button first leaves what is open on the plate.
      canPop: !preview && studio.painting == null && studio.selection.isEmpty,
      onPopInvokedWithResult: (popped, _) {
        if (popped || studio.slicing) return;
        if (studio.painting != null) {
          studio.endPainting();
        } else if (preview) {
          studio.show(Stage.prepare);
        } else if (studio.tool != Tool.none) {
          studio.setTool(Tool.none);
        } else {
          studio.select({});
        }
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        body: wide
            ? Row(
                children: [
                  SizedBox(
                    width: 380,
                    child: SafeArea(
                      child: SettingsHost(create: (s) => SettingsModel(s, 'print'), header: const PrintProfileHeader()),
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(child: plate),
                ],
              )
            : plate,
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar();

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final presets = studio.presets;
    final idle = !studio.slicing && studio.painting == null;
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Panel(
              radius: 14,
              child: InkWell(
                onTap: idle ? () => openSheet<void>(context, const _PrinterSheet()) : null,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              presets.shortPrinter,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            Text(
                              ['buse ${presets.nozzle.replaceFirst('.', ',')}', if (presets.plateLabel.isNotEmpty) presets.plateLabel].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11.5, color: context.colors.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.expand_more, size: 20),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Panel(
          radius: 14,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (studio.stage == Stage.prepare) ...[
                IconButton(tooltip: 'Annuler', onPressed: idle && studio.scene.undo != null ? studio.undo : null, icon: const Icon(Icons.undo)),
                IconButton(tooltip: 'Rétablir', onPressed: idle && studio.scene.redo != null ? studio.redo : null, icon: const Icon(Icons.redo)),
              ],
              const _Menu(),
            ],
          ),
        ),
      ],
    );
  }
}

class _Menu extends StatelessWidget {
  const _Menu();

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final empty = studio.scene.isEmpty;
    PopupMenuItem<String> item(String value, IconData icon, String text, {bool enabled = true}) => PopupMenuItem(
      value: value,
      enabled: enabled,
      child: Row(children: [Icon(icon, size: 21), const SizedBox(width: 14), Text(text)]),
    );
    return PopupMenuButton<String>(
      tooltip: 'Menu',
      enabled: !studio.slicing && studio.painting == null,
      onSelected: (choice) async {
        switch (choice) {
          case 'new':
            if (await confirm(context, 'Le plateau sera vidé.', title: 'Nouveau projet ?', yes: 'Vider', no: 'Annuler') ?? false) await studio.newProject();
          case 'projects':
            await openPage<void>(context, const ProjectsPage());
          case 'save':
            await askAndSave(context);
          case 'share':
            await shareProject(studio);
          case 'stl':
            await exportFile(studio, 'export.stl', 'stl', studio.projectName.isEmpty ? 'plateau' : studio.projectName);
          case 'printers':
            await openPage<void>(context, const PrintersPage());
          case 'calibration':
            await openPage<void>(context, const CalibrationPage());
          case 'theme':
            await studio.setDark(!studio.dark);
          case 'about':
            await openPage<void>(context, const AboutPage());
        }
      },
      itemBuilder: (_) => [
        item('projects', Icons.folder_open, 'Projets'),
        item('save', Icons.save_outlined, 'Enregistrer le projet', enabled: !empty),
        item('new', Icons.add_box_outlined, 'Nouveau projet', enabled: !empty),
        const PopupMenuDivider(),
        item('share', Icons.ios_share, 'Partager en 3MF', enabled: !empty),
        item('stl', Icons.view_in_ar, 'Partager en STL', enabled: !empty),
        const PopupMenuDivider(),
        item('printers', Icons.print_outlined, 'Mes imprimantes'),
        item('calibration', Icons.straighten, 'Calibrer un filament'),
        item('theme', studio.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, studio.dark ? 'Thème clair' : 'Thème sombre'),
        item('about', Icons.info_outline, 'À propos'),
      ],
    );
  }
}

/// Points of view.
class _ViewButtons extends StatelessWidget {
  const _ViewButtons();

  @override
  Widget build(BuildContext context) {
    final studio = context.readStudio;
    const views = [
      ('iso', 'Trois quarts'),
      ('top', 'Dessus'),
      ('bottom', 'Dessous'),
      ('front', 'Devant'),
      ('back', 'Derrière'),
      ('left', 'Gauche'),
      ('right', 'Droite'),
    ];
    return Panel(
      radius: 14,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(tooltip: 'Tout voir', onPressed: () => studio.engine.call('view.frame'), icon: const Icon(Icons.center_focus_strong_outlined)),
          PopupMenuButton<String>(
            tooltip: 'Vues',
            icon: const Icon(Icons.view_in_ar_outlined),
            onSelected: (view) => studio.engine.call('view.look', {'direction': view}),
            itemBuilder: (_) => [for (final (id, name) in views) PopupMenuItem(value: id, child: Text(name))],
          ),
        ],
      ),
    );
  }
}

class _PrepareBar extends StatelessWidget {
  const _PrepareBar({required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final presets = studio.presets;
    final empty = studio.scene.isEmpty;
    final outside = studio.scene.instances.where((i) => !i.inside && i.printable).length;
    if (studio.selection.isNotEmpty) return const ObjectBar();
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (empty)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 2, 6, 10),
              child: Text('Ajoutez un modèle STL, 3MF ou OBJ pour commencer.', style: TextStyle(color: context.colors.onSurfaceVariant)),
            ),
          if (outside > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 2, 6, 10),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_rounded, size: 20, color: context.colors.error),
                  const SizedBox(width: 8),
                  Expanded(child: Text(outside == 1 ? 'Un objet dépasse du plateau.' : '$outside objets dépassent du plateau.')),
                ],
              ),
            ),
          if (studio.scene.calibration case final Json request) CalibrationBanner(request: request),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final (i, f) in presets.filaments.indexed)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ActionChip(
                      avatar: FilamentDot(color: f.color, label: '${i + 1}', size: 24),
                      label: Text(f.label.replaceFirst('Elegoo ', '')),
                      onPressed: () => openSheet<void>(context, FilamentSheet(slot: i)),
                    ),
                  ),
                if (presets.filaments.length < 16)
                  IconButton(tooltip: 'Ajouter un filament', onPressed: studio.addFilament, icon: const Icon(Icons.add_circle_outline)),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              ToolButton(icon: Icons.add, label: 'Ajouter', width: 58, onTap: () => openSheet<void>(context, const _AddSheet())),
              ToolButton(icon: Icons.grid_view, label: 'Disposer', width: 58, onTap: empty ? null : () => studio.edit('arrange', {'rotate': false})),
              if (!wide)
                ToolButton(
                  icon: Icons.tune,
                  label: presets.printDirty ? 'Réglages •' : 'Réglages',
                  width: 58,
                  onTap: () =>
                      openSheet<void>(context, SettingsHost(create: (s) => SettingsModel(s, 'print'), header: const PrintProfileHeader()), height: .88),
                ),
              if (studio.result != null) ToolButton(icon: Icons.layers_outlined, label: 'Aperçu', width: 58, onTap: () => studio.show(Stage.preview)),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
                  onPressed: empty || studio.busy ? null : () => startSlicing(context),
                  child: const FitText('Découper'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AddSheet extends StatelessWidget {
  const _AddSheet();

  static const _shapes = [
    ('cube', Icons.crop_square, 'Cube'),
    ('cylinder', Icons.battery_full, 'Cylindre'),
    ('sphere', Icons.circle_outlined, 'Sphère'),
    ('cone', Icons.change_history, 'Cône'),
    ('pyramid', Icons.details, 'Pyramide'),
    ('torus', Icons.trip_origin, 'Anneau'),
  ];

  @override
  Widget build(BuildContext context) {
    final studio = context.readStudio;
    return ListView(
      shrinkWrap: true,
      children: [
        ListTile(
          leading: const Icon(Icons.file_open_outlined),
          title: const Text('Un fichier du téléphone'),
          subtitle: const Text('STL, 3MF, OBJ, AMF'),
          onTap: () async {
            Navigator.pop(context);
            final files = await studio.run(studio.device.pickModels);
            if (files != null && files.isNotEmpty) await studio.addFiles(files);
          },
        ),
        ListTile(
          leading: const Icon(Icons.folder_open),
          title: const Text('Un projet enregistré'),
          onTap: () {
            Navigator.pop(context);
            openPage<void>(context, const ProjectsPage());
          },
        ),
        const SectionTitle('Formes simples'),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          child: Wrap(
            children: [
              for (final (id, icon, name) in _shapes)
                ToolButton(
                  icon: icon,
                  label: name,
                  width: 76,
                  onTap: () {
                    Navigator.pop(context);
                    studio.addShape(id, name);
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PrinterSheet extends StatelessWidget {
  const _PrinterSheet();

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final presets = studio.presets;
    return ListView(
      shrinkWrap: true,
      children: [
        ListTile(
          leading: const Icon(Icons.print_outlined),
          title: Text('${presets.shortPrinter}, buse ${presets.nozzle.replaceFirst('.', ',')} mm'),
          subtitle: Text('Volume ${presets.size.map((v) => formatNumber(v, 0)).join(' × ')} mm'),
          trailing: const Text('Changer'),
          onTap: () {
            Navigator.pop(context);
            openPage<void>(context, const PrinterPage());
          },
        ),
        ListTile(
          leading: const Icon(Icons.precision_manufacturing_outlined),
          title: const Text('Réglages de la machine'),
          subtitle: presets.printerDirty ? const Text('Modifiés') : null,
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            Navigator.pop(context);
            openPage<void>(context, const _MachinePage());
          },
        ),
        if (presets.plates.isNotEmpty) ...[
          const SectionTitle('Plateau'),
          RadioGroup<String>(
            groupValue: presets.plate,
            onChanged: (value) {
              if (value != null) studio.choosePlate(value);
            },
            child: Column(
              children: [for (final p in presets.plates) RadioListTile<String>(dense: true, value: p.value, title: Text(p.label))],
            ),
          ),
        ],
        const SizedBox(height: 12),
      ],
    );
  }
}

class _MachinePage extends StatelessWidget {
  const _MachinePage();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Réglages de la machine')),
    body: SafeArea(
      child: SettingsHost(
        create: (s) => SettingsModel(s, 'printer'),
        header: context.studio.presets.printerDirty ? const DirtyActions(type: 'printer') : null,
      ),
    ),
  );
}

class _Progress extends StatelessWidget {
  const _Progress();

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${studio.percent} %', style: context.texts.titleMedium!.copyWith(fontWeight: FontWeight.w700)),
                Text(
                  studio.step.isEmpty ? 'Préparation' : studio.step,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: context.colors.onSurfaceVariant),
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: studio.percent / 100, minHeight: 6, borderRadius: BorderRadius.circular(3)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(onPressed: studio.cancelSlicing, child: const Text('Annuler')),
        ],
      ),
    );
  }
}

/// Only shows for actions one can notice.
class _SlowProgress extends StatefulWidget {
  const _SlowProgress();

  @override
  State<_SlowProgress> createState() => _SlowProgressState();
}

class _SlowProgressState extends State<_SlowProgress> {
  bool _visible = false;
  late final Timer _timer = Timer(const Duration(milliseconds: 250), () => setState(() => _visible = true));

  @override
  void initState() {
    super.initState();
    _timer;
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _visible ? const LinearProgressIndicator(minHeight: 3) : const SizedBox.shrink();
}
