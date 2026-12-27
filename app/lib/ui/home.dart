import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../brand.dart';
import '../engine/engine.dart';
import '../engine/models.dart';
import '../platform.dart';
import '../state/guide.dart';
import '../state/intake.dart';
import '../state/preview_model.dart';
import '../state/printers.dart';
import '../state/settings.dart';
import '../state/studio.dart';
import '../state/updates.dart';
import 'about.dart';
import 'add_sheet.dart';
import 'advisor_sheet.dart';
import 'assembly_bar.dart';
import 'calibration_view.dart';
import 'discover.dart';
import 'export.dart';
import 'filaments_view.dart';
import 'file_choice.dart';
import 'gcode_bar.dart';
import 'gesture_hint.dart';
import 'guide_card.dart';
import 'handle_label.dart';
import 'logo.dart';
import 'look_sheet.dart';
import 'monitor_page.dart';
import 'object_tools.dart';
import 'objects_sheet.dart';
import 'paint_bar.dart';
import 'picture_page.dart';
import 'plate_view.dart';
import 'plates_sheet.dart';
import 'preview_view.dart';
import 'print_sheet.dart';
import 'printer_sheet.dart';
import 'printers_view.dart';
import 'profiles_view.dart';
import 'projects_view.dart';
import 'remedies_page.dart';
import 'report_sheet.dart';
import 'start_card.dart';
import 'updates_view.dart';
import 'widgets.dart';

/// What a small message is placed for.
typedef _Place = ({Size screen, double keyboard, double panel, bool alone});

/// The plate, with everything else around it.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver implements Questions {
  late final Studio _studio = context.readStudio;
  late final _preview = PreviewModel(_studio);
  late final StreamSubscription<Notice> _notices;
  late final _files = _studio.device.opened.listen((file) => _studio.intake.open([file]));

  /// The user touched what the phone said about a print.
  late final _recalled = _studio.device.recalled.listen((_) {
    final follow = _studio.follow, several = follow.printers.length > 1;
    if (!mounted || follow.looking != null) return;
    if (several) return unawaited(openPage<void>(context, const PrintersPage()));
    final printer = follow.printers.firstOrNull ?? _studio.linkedPrinter;
    if (printer != null) openPage<void>(context, MonitorPage(printer: printer));
  });

  /// The settings stay open beside the plate on wide screens.
  static const _wide = 900.0;

  /// The view keeps the plate in the middle of what the panels leave free.
  void _panelSized(Size size) {
    _panelSize = size;
    _fit();
  }

  void _fit() {
    _sized?.cancel();
    // Once the panel has stopped growing.
    _sized = Timer(const Duration(milliseconds: 90), () {
      if (!mounted) return;
      _fitted = _studio.tool;
      final scale = MediaQuery.devicePixelRatioOf(context);
      final edges = MediaQuery.paddingOf(context);
      final low = isLowScreen(context);
      unawaited(
        _studio.engine.call('view.margins', {
          'top': (edges.top + (low ? 0 : 60) + (_several ? 52 : 0)) * scale,
          'bottom': low ? 0 : (edges.bottom + 14 + _panelSize.height) * scale,
          'right': low ? (edges.right + 14 + _panelSize.width) * scale : 0,
        }),
      );
      unawaited(_studio.approach());
      // What came with it, like an advice, must not be under what is being told. Once told, it does not come down for a lower panel.
      if (_told case final told?) {
        final was = told.place, now = _place;
        if (now.panel > was.panel || (now.screen, now.keyboard, now.alone) != (was.screen, was.keyboard, was.alone)) _tellAgain();
      }
    });
  }

  /// What is on the screen now, this far from the bottom, and what it was placed for.
  ({Notice notice, DateTime until, double margin, _Place place})? _told;

  /// Nothing is over the plate: no page, sheet or question.
  bool _alone = true;

  _Place get _place {
    // From the phone itself: the widgets are not told yet that it was turned, or that the keyboard came.
    final screen = MediaQueryData.fromView(View.of(context));
    return (screen: screen.size, keyboard: math.max(0, screen.viewInsets.bottom - screen.viewPadding.bottom), panel: _panelSize.height, alone: _alone);
  }

  /// Above the buttons, which the user may want at once, if there is enough place for that.
  static double _marginFor(_Place p) {
    final above = p.keyboard + (p.alone ? 22 + p.panel : (p.keyboard > 0 ? 16 : 88));
    return isLow(p.screen) || above > p.screen.height * .7 ? p.keyboard + 16 : above;
  }

  /// It was placed for something else: another panel, another page, the keyboard, or the phone standing up.
  void _tellAgain() {
    final told = _told;
    if (!mounted || told == null || told.margin == _marginFor(_place)) return;
    final left = told.until.difference(DateTime.now());
    // Said about the plate, and now there is something over it.
    if (left < const Duration(milliseconds: 300) || told.place.alone && !_alone) return ScaffoldMessenger.of(context).removeCurrentSnackBar();
    _tell(told.notice, left: left);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final alone = ModalRoute.isCurrentOf(context) ?? true;
    if (alone == _alone) return;
    _alone = alone;
    WidgetsBinding.instance.addPostFrameCallback((_) => _tellAgain());
  }

  /// Over everything there is, see main.dart. left: it was already there, lower or higher.
  void _tell(Notice notice, {Duration? left}) {
    final place = _place, margin = _marginFor(place), width = place.screen.width, side = math.max(16.0, (width - 560) / 2);
    // On a phone on its side, the buttons are beside it.
    final right = isLow(place.screen) && _alone ? math.min(width * .5, _panelSize.width + 28) : side;
    final duration = left ?? Duration(milliseconds: (2500 + notice.text.length * 45).clamp(3000, 9000));
    final messenger = ScaffoldMessenger.of(context);
    left == null ? messenger.hideCurrentSnackBar() : messenger.removeCurrentSnackBar();
    final told = _told = (notice: notice, until: DateTime.now().add(duration), margin: margin, place: place);
    final shown = messenger.showSnackBar(
      SnackBar(
        content: Text(notice.text),
        duration: duration,
        persist: false,
        actionOverflowThreshold: .5,
        action: notice.action == null ? null : SnackBarAction(label: notice.action!.label, onPressed: notice.action!.onTap),
        showCloseIcon: true,
        margin: EdgeInsets.fromLTRB(math.min(side, right), 0, right, margin),
      ),
      snackBarAnimationStyle: left == null ? null : AnimationStyle.noAnimation,
    );
    unawaited(
      shown.closed.then((_) {
        if (_told == told) _told = null;
      }),
    );
  }

  @override
  Future<int?> whichPlate(String file, List<FilePlate> plates) async =>
      mounted ? openSheet<int>(context, PlateChoice(name: file, plates: plates), height: .8) : null;

  @override
  Future<List<ArchiveFile>?> whichModels(String file, List<ArchiveFile> models) async =>
      mounted ? openSheet<List<ArchiveFile>>(context, ModelsChoice(name: file, models: models), height: .8) : null;

  @override
  Future<void> openPicture(PickedFile picture) async {
    if (mounted) await openPage<void>(context, PicturePage(file: picture));
  }

  @override
  Future<bool> replaceProfiles(List<String> names) async {
    final text = names.length == 1
        ? 'Vous avez déjà un profil « ${names.single} ». Le remplacer par celui du fichier ?'
        : 'Vous avez déjà ${names.length} de ces profils : ${names.map((n) => '« $n »').join(', ')}. Les remplacer par ceux du fichier ?';
    return mounted && (await confirm(context, text, title: 'Remplacer vos profils ?', yes: 'Remplacer', no: 'Garder les miens') ?? false);
  }

  @override
  Future<bool> mixTemperatures() async =>
      mounted &&
      (await confirm(
            context,
            'Ces matières ne s’impriment pas à la même température. La buse peut se boucher ou s’abîmer, et les couches mal tenir entre elles.',
            title: 'Les imprimer ensemble ?',
            yes: 'Imprimer quand même',
            no: 'Annuler',
          ) ??
          false);

  /// What there is to say often comes with another panel: it is told above the new one.
  Future<void> _settled() async {
    var size = _panelSize;
    // An animation only moves from its third picture on.
    for (var still = 0; mounted && still < 5; still++) {
      await WidgetsBinding.instance.endOfFrame;
      if (_panelSize != size) still = 0;
      size = _panelSize;
    }
  }

  Size _panelSize = Size.zero;
  Timer? _sized;
  Tool _fitted = Tool.none;
  bool _several = false;

  bool _watching = false;
  void _watch(bool on) {
    if (on == _watching) return;
    _watching = on;
    on ? _studio.watch.release() : _studio.watch.hold();
  }

  /// The keyboard is moving, or the phone was turned: the view waits for the end of it.
  @override
  void didChangeMetrics() {
    // At once if it is now out of the screen, else when the keyboard has stopped moving.
    if (_told case final told? when told.margin > _place.screen.height * .7) _tellAgain();
    if (!_panelSize.isEmpty) _fit();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _watch(true);
      unawaited(_studio.updates.back());
    }
    if (state == AppLifecycleState.paused) _watch(false);
  }

  void _tellUpdate(UpdateNews news, String version) {
    if (!mounted) return;
    void open() {
      if (mounted) openPage<void>(context, const UpdatesPage());
    }

    if (news == UpdateNews.resumed) return open();
    // An empty plate already says so.
    if (news == UpdateNews.ready && (_studio.scene.shown?.isEmpty ?? true)) return;
    final (text, action) = switch (news) {
      UpdateNews.available => ('$appName $version est disponible.', 'Voir'),
      UpdateNews.ready => ('$appName $version est prête.', 'Installer'),
      _ => ('$appName $version est installée.', 'Nouveautés'),
    };
    _studio.notify(text, action: (label: action, onTap: open));
  }

  @override
  void initState() {
    super.initState();
    _files;
    _recalled;
    WidgetsBinding.instance.addObserver(this);
    _watch(true);
    unawaited(_studio.follow.recall());
    _studio.intake.questions = this;
    if (_studio.offerLink) {
      _studio.offerLink = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) openSheet<void>(context, const LinkOffer());
      });
    }
    _notices = _studio.notices.listen((notice) async {
      await _settled();
      if (mounted) _tell(notice);
    });
    if (_studio.welcome case final String text) {
      _studio.welcome = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _studio.notify(text, error: true));
    }
    unawaited(_tellTrouble());
    _studio.report = _report;
    _studio.updates.tell = _tellUpdate;
    WidgetsBinding.instance.addPostFrameCallback((_) => _studio.updates.begin());
  }

  /// The app stopped by itself the last time: who made it can only mend what they are told.
  Future<void> _tellTrouble() async {
    final stop = await _studio.troubles.look();
    if (stop == null || !mounted) return;
    _studio.notify(
      '${stop.kind.text} la dernière fois. Un rapport aide à corriger : il décrit le téléphone, jamais vos fichiers.',
      error: true,
      action: (label: 'Signaler', onTap: _report),
    );
  }

  void _report() {
    if (mounted) unawaited(openSheet<void>(context, const ReportSheet(), height: .85));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _watch(false);
    _studio.intake.questions = null;
    _studio.updates.tell = null;
    _sized?.cancel();
    _notices.cancel();
    _files.cancel();
    _recalled.cancel();
    _preview.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final wide = MediaQuery.sizeOf(context).width >= _wide;
    final preview = studio.stage == Stage.preview && studio.result != null;
    if (_several != studio.plates.several || _fitted != studio.tool) {
      _several = studio.plates.several;
      _fitted = studio.tool;
      _fit();
    }
    final panel = SizeReporter(
      onSize: _panelSized,
      child: Panel(
        child: SingleChildScrollView(
          child: AnimatedSize(
            duration: const Duration(milliseconds: 160),
            alignment: Alignment.bottomCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!studio.slicing && studio.painting == null) const GuideCard(),
                if (studio.slicing)
                  const SlicingProgress()
                else if (preview)
                  ListenableBuilder(
                    listenable: _preview,
                    builder: (context, _) => PreviewBar(model: _preview, onPrint: () => openSheet<void>(context, const PrintSheet(), height: .88)),
                  )
                else if (studio.painting != null)
                  PaintBar(key: ValueKey(studio.painting), kind: studio.painting!)
                else if (studio.stage == Stage.assembly)
                  const AssemblyBar()
                else
                  _PrepareBar(wide: wide),
              ],
            ),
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
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Column(
                    children: [
                      if (_several && studio.stage != Stage.assembly) const Padding(padding: EdgeInsets.only(bottom: 8), child: PlateSwitch()),
                      const HandleLabel(),
                    ],
                  ),
                ),
              ),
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
    // Panels of glass share one look at what is behind them.
    final plate = BackdropGroup(
      child: Stack(
        children: [
          Positioned.fill(child: PlateView(studio: studio)),
          const Positioned.fill(child: GestureHint()),
          SafeArea(
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.2,
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: LayoutBuilder(
                  builder: (context, box) => isLowScreen(context)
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
          if (studio.busy && !studio.slicing)
            const Positioned.fill(
              child: IgnorePointer(child: SafeArea(child: _SlowProgress())),
            ),
        ],
      ),
    );
    return PopScope(
      // The back button first leaves what is open on the plate.
      canPop: !preview && studio.stage != Stage.assembly && studio.painting == null && studio.selection.isEmpty,
      onPopInvokedWithResult: (popped, _) {
        if (popped || studio.slicing) return;
        if (studio.painting != null) {
          studio.endPainting();
        } else if (preview || studio.stage == Stage.assembly) {
          studio.show(Stage.prepare);
        } else if (studio.tool != Tool.none) {
          studio.setTool(Tool.none);
        } else {
          // From a part to its object, then to the plate.
          studio.select(studio.part == null ? {} : studio.selection);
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
    final idle = !studio.slicing && studio.painting == null;
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Panel(
              radius: 16,
              child: InkWell(onTap: idle ? () => openSheet<void>(context, const PrinterSheet(), height: .75) : null, child: const PrinterChip()),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Panel(
          radius: 16,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (studio.stage == Stage.prepare) ...[
                IconButton(tooltip: 'Annuler', onPressed: idle && studio.scene.undo != null ? studio.undo : null, icon: const Icon(Icons.undo)),
                IconButton(tooltip: 'Rétablir', onPressed: idle && studio.scene.redo != null ? studio.redo : null, icon: const Icon(Icons.redo)),
              ] else
                const _BackToPlate(),
              const _Menu(),
            ],
          ),
        ),
      ],
    );
  }
}

/// From the layers to the objects, to change something.
class _BackToPlate extends StatelessWidget {
  const _BackToPlate();

  @override
  Widget build(BuildContext context) {
    void back() => context.readStudio.show(Stage.prepare);
    const icon = Icon(Icons.arrow_back);
    final roomy = MediaQuery.sizeOf(context).width >= 380 && MediaQuery.textScalerOf(context).scale(14) <= 17;
    return roomy
        ? TextButton.icon(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: context.colors.onSurface),
            onPressed: back,
            icon: icon,
            label: const Text('Plateau'),
          )
        : IconButton(tooltip: 'Revenir au plateau', onPressed: back, icon: icon);
  }
}

class _Menu extends StatelessWidget {
  const _Menu();

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final empty = studio.scene.isEmpty, project = studio.scene.hasProject;
    PopupMenuItem<String> item(String value, IconData icon, String text, {bool enabled = true}) => PopupMenuItem(
      value: value,
      enabled: enabled,
      child: Row(
        children: [
          Icon(icon, size: 21),
          const SizedBox(width: 14),
          Flexible(child: Text(text)),
        ],
      ),
    );
    return PopupMenuButton<String>(
      tooltip: 'Menu',
      enabled: !studio.slicing && studio.painting == null,
      // A dot when there is a newer version of the app.
      icon: ListenableBuilder(
        listenable: studio.updates,
        builder: (context, _) =>
            Badge(isLabelVisible: studio.updates.newer != null, backgroundColor: context.colors.primary, child: const Icon(Icons.more_vert)),
      ),
      onSelected: (choice) async {
        switch (choice) {
          case 'update':
            await openPage<void>(context, const UpdatesPage());
          case 'new':
            final text = studio.plates.several ? 'Tous les plateaux seront vidés.' : 'Le plateau sera vidé.';
            if (await confirm(context, text, title: 'Nouveau projet ?', yes: 'Vider', no: 'Annuler') ?? false) await studio.newProject();
          case 'plates':
            await openPlates(context);
          case 'assembly':
            await studio.show(Stage.assembly);
          case 'projects':
            await openPage<void>(context, const ProjectsPage());
          case 'save':
            await askAndSave(context);
          case 'share':
            await shareProject(studio);
          case 'stl':
            await exportMesh(context, studio.projectName.isEmpty ? 'plateau' : studio.projectName);
          case 'printers':
            await openPage<void>(context, const PrintersPage());
          case 'profiles':
            await openPage<void>(context, const ProfilesPage());
          case 'faults':
            await openPage<void>(context, const FaultsPage());
          case 'calibration':
            await openPage<void>(context, const CalibrationPage());
          case 'discover':
            await openDiscover(context);
          case 'theme':
            await openSheet<void>(context, const LookSheet(), height: .8);
          case 'about':
            await openPage<void>(context, const AboutPage());
        }
      },
      itemBuilder: (_) => [
        if (studio.updates.newer case final release?) ...[
          item('update', Icons.system_update, studio.updates.ready ? 'Installer la version ${release.version}' : 'Version ${release.version} disponible'),
          const PopupMenuDivider(),
        ],
        item('discover', Icons.explore_outlined, 'Découvrir'),
        item('projects', Icons.folder_open, 'Projets'),
        item('save', Icons.save_outlined, 'Enregistrer le projet', enabled: project),
        item('new', Icons.add_box_outlined, 'Nouveau projet', enabled: !studio.scene.isBlank || studio.plates.several),
        item('plates', Icons.filter_none, 'Plateaux'),
        item('assembly', Icons.extension_outlined, 'Vue assemblée', enabled: studio.stage != Stage.assembly && studio.assembly.worth),
        const PopupMenuDivider(),
        item('share', Icons.ios_share, 'Partager en 3MF', enabled: project),
        item('stl', Icons.view_in_ar, 'Partager en STL ou DRC', enabled: !empty),
        const PopupMenuDivider(),
        item('printers', Icons.print_outlined, 'Mes imprimantes'),
        item('profiles', Icons.bookmarks_outlined, 'Mes profils'),
        item('calibration', Icons.straighten, 'Calibrer'),
        item('faults', Icons.healing, 'Impression ratée'),
        item('theme', Icons.contrast, 'Apparence'),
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
    final studio = context.studio;
    final count = studio.scene.instances.length;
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
          if (count > 0 && studio.stage == Stage.prepare && studio.painting == null)
            IconButton(
              tooltip: 'Objets',
              onPressed: () => openSheet<void>(context, const ObjectsSheet()),
              icon: Badge(
                isLabelVisible: count > 1,
                backgroundColor: context.colors.secondaryContainer,
                textColor: context.colors.onSecondaryContainer,
                label: Text('$count', semanticsLabel: 'Objets : $count'),
                child: const Icon(Icons.format_list_bulleted),
              ),
            ),
        ],
      ),
    );
  }
}

class _PrepareBar extends StatelessWidget {
  const _PrepareBar({required this.wide});

  final bool wide;

  static void _openSettings(BuildContext context) =>
      openSheet<void>(context, SettingsHost(create: (s) => SettingsModel(s, 'print'), header: const PrintProfileHeader()), height: .88);

  @override
  Widget build(BuildContext context) {
    final studio = context.studio;
    final presets = studio.presets;
    final empty = studio.scene.isEmpty;
    if (studio.selection.isNotEmpty) return const ObjectBar();
    if (studio.scene.shown?.file != null) return const GcodeBar();
    final outside = studio.scene.instances.where((i) => !i.inside && i.printable).toList();
    // Arranging only helps what is not larger than the plate.
    final fits = outside.every((i) => i.size[0] <= presets.size[0] && i.size[1] <= presets.size[1] && i.size[2] <= presets.size[2]);
    final fresh = !studio.outdated;
    // Names take room: only when they tell something.
    final count = presets.filaments.length;
    final named = count == 1 || count <= 3 && presets.filaments.map((f) => f.label).toSet().length > 1;
    final settings = '${presets.layerHeight > 0 ? '${formatNumber(presets.layerHeight, 2)} mm · ' : ''}${profileName(presets.printLabel)}';
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (empty) ...[const StartCard(), const SizedBox(height: 12)],
          if (outside.isNotEmpty)
            Advice(
              text: outside.length == 1 ? 'Un objet dépasse du plateau.' : '${outside.length} objets dépassent du plateau.',
              action: fits && !studio.scene.shown!.locked ? 'Replacer' : null,
              onAction: () => studio.edit('arrange', {'rotate': false}),
            ),
          if (studio.scene.calibration case final Json request) CalibrationBanner(request: request) else if (outside.isEmpty) const HintCard(),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                if (!wide)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ActionChip(
                      tooltip: 'Réglages d’impression',
                      avatar: Icon(Icons.layers_outlined, size: 20, color: context.colors.onSurfaceVariant),
                      label: Text(
                        '$settings${presets.printDirty ? ' •' : ''}',
                        semanticsLabel: 'Réglages d’impression : $settings${presets.printDirty ? ', modifiés' : ''}',
                      ),
                      onPressed: () => _openSettings(context),
                    ),
                  ),
                for (final (i, f) in presets.filaments.indexed)
                  !named
                      ? DotButton(
                          name: 'Filament ${i + 1}, ${f.label}',
                          color: f.color,
                          label: '${i + 1}',
                          size: 32,
                          onTap: () => openSheet<void>(context, FilamentSheet(slot: i)),
                        )
                      : Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ActionChip(
                            avatar: FilamentDot(color: f.color, label: presets.filaments.length > 1 ? '${i + 1}' : '', size: 24),
                            label: Text(f.label.replaceFirst('Elegoo ', '')),
                            onPressed: () => openSheet<void>(context, FilamentSheet(slot: i)),
                          ),
                        ),
                if (presets.filaments.length < 16)
                  IconButton(tooltip: 'Ajouter un filament', onPressed: studio.addFilament, icon: const Icon(Icons.add_circle_outline)),
              ],
            ),
          ),
          if (!empty) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                ToolButton(icon: Icons.add, label: 'Ajouter', onTap: () => openSheet<void>(context, const AddSheet())),
                studio.scene.calibration == null
                    ? ToolButton(icon: Icons.auto_awesome, label: 'Optimiser', onTap: () => openAdvisor(context))
                    : ToolButton(icon: Icons.grid_view, label: 'Disposer', onTap: () => studio.edit('arrange', {'rotate': false})),
                if (!wide) ToolButton(icon: Icons.tune, label: 'Réglages', onTap: () => _openSettings(context)),
                const SizedBox(width: 8),
                Expanded(
                  child: Beacon(
                    spot: Spot.slice,
                    radius: 14,
                    gap: 4,
                    child: FilledButton(
                      style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12), minimumSize: const Size(0, 54)),
                      onPressed: studio.busy
                          ? null
                          : fresh
                          ? () => studio.show(Stage.preview)
                          : () => startSlicing(context),
                      child: FitText(fresh ? 'Aperçu' : 'Découper'),
                    ),
                  ),
                ),
              ],
            ),
          ],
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
  /// Milliseconds after which the line shows, then the logo.
  static const _line = 250, _logo = 1200;
  int _waited = 0;
  late Timer _timer = _after(_line, () => _timer = _after(_logo - _line));

  Timer _after(int wait, [void Function()? then]) => Timer(Duration(milliseconds: wait), () {
    setState(() => _waited += wait);
    then?.call();
  });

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
  Widget build(BuildContext context) => Stack(
    children: [
      if (_waited >= _line) const Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator(minHeight: 3)),
      if (_waited >= _logo) const Waiting(),
    ],
  );
}
