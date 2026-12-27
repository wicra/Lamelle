import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/main.dart';
import 'package:slicer_mobile/platform.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/plate_view.dart';

/// The engine built for this computer (see engine/README.md); the tests that need it are skipped without it.
final engineLibrary = Platform.environment['SLICER_ENGINE_LIB'];
final noEngine = engineLibrary == null ? 'SLICER_ENGINE_LIB is not set' : false;

/// Pictures of the screens are written here when it is set.
final screenshots = Platform.environment['SCREENSHOTS'];

/// A desktop where everything a user would choose in a dialog is already decided.
class TestDevice extends DesktopDevice {
  TestDevice(String root) : super(root: root);

  List<PickedFile> picked = [];
  final shared = <(String, List<int>)>[];

  /// Given by another app, perhaps before the first screen is there.
  final given = StreamController<PickedFile>();

  @override
  Stream<PickedFile> get opened => given.stream;

  @override
  Future<List<PickedFile>> pickModels() async => picked;

  @override
  Future<List<PickedFile>> pickPictures() async => picked;

  @override
  Future<bool> saveCopy(String path, String name) async {
    shared.add((name, await File(path).readAsBytes()));
    return true;
  }

  /// What the phone shows of a print, what it called the user for, and whether it may.
  final followed = <String>[], alerts = <String>[];

  /// What it shows of a long work, and of its end.
  final works = <String>[];

  @override
  Future<void> working(String title, int? percent) async => works.add('$title $percent');
  bool silent = false;
  final touched = StreamController<void>();

  @override
  Future<bool> follow(String title, String text, int? percent) async {
    if (!silent) followed.add('$title · $text');
    return !silent;
  }

  @override
  Future<void> unfollow() async => followed.clear();

  @override
  Future<void> alert(String title, String text, {String about = ''}) async => alerts.add('$title\n$text');

  @override
  Stream<void> get recalled => touched.stream;

  /// Like an iPhone, which stops the apps nobody sees and installs their versions another way.
  bool iPhone = false;

  @override
  bool get goesOn => !iPhone;

  @override
  bool get updates => !iPhone;

  final browsed = <Uri>[];

  @override
  Future<bool> browse(Uri address) async {
    browsed.add(address);
    return true;
  }

  /// The last times the app stopped, as Android tells them.
  List<Map<String, Object?>> stops = [];

  @override
  Future<Map<String, dynamic>> troubles() async => {...await super.troubles(), 'stops': stops};

  /// Mobile data; what the user allowed; whether the phone installs by itself at night; what it answers to an installation.
  bool paid = false, allowed = false, quiet = false;
  Future<String?> Function(String path)? installer;
  final installed = <(String path, bool usual)>[];
  String? later;

  @override
  Future<bool> metered() async => paid;

  @override
  Future<bool> mayInstall({bool ask = false}) async => allowed = allowed || ask;

  @override
  Future<String?> install(String path, {bool usual = false}) async {
    installed.add((path, usual));
    return installer == null ? null : await installer!(path);
  }

  @override
  Future<bool> installLater(String? path) async {
    later = quiet ? path : null;
    return later != null;
  }
}

class Phone {
  Phone(this.tester, this.device);

  final WidgetTester tester;
  final TestDevice device;
  late Studio studio;

  static final _screen = GlobalKey();

  /// Starts with the printer already chosen.
  static Future<Phone> ready(
    WidgetTester tester,
    Directory folder, {
    Size size = const Size(400, 860),
    Map<String, Object?> prefs = const {},
    List<Map<String, Object?>> stops = const [],
  }) async {
    final data = Directory('${folder.path}/data')..createSync(recursive: true);
    File('${data.path}/app.json').writeAsStringSync(
      jsonEncode({
        'session': {'printer': 'Elegoo Centauri 2 0.4 nozzle'},
        ...prefs,
      }),
    );
    return start(tester, folder, size: size, stops: stops);
  }

  static Future<Phone> start(
    WidgetTester tester,
    Directory folder, {
    Size size = const Size(400, 860),
    PickedFile? given,
    List<Map<String, Object?>> stops = const [],
  }) async {
    await loadFonts();
    await tester.binding.setSurfaceSize(size);
    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = size * 2;
    addTearDown(tester.view.reset);
    final phone = Phone(tester, TestDevice(folder.path));
    if (given != null) phone.device.given.add(given);
    phone.device.stops = stops;
    await tester.pumpWidget(
      RepaintBoundary(
        key: _screen,
        child: SlicerApp(key: UniqueKey(), start: () async => phone.studio = await startStudio(phone.device)),
      ),
    );
    await phone.until(() => find.text('Préparation du moteur…').evaluate().isEmpty, seconds: 60);
    return phone;
  }

  static bool _fonts = false;
  static Future<void> loadFonts() async {
    if (_fonts) return;
    _fonts = true;
    final root = Platform.environment['FLUTTER_ROOT'];
    final folder = Directory('$root/bin/cache/artifacts/material_fonts');
    final roboto = FontLoader('Roboto');
    for (final file in folder.listSync().whereType<File>()) {
      final name = file.uri.pathSegments.last;
      if (RegExp(r'^Roboto-(Regular|Medium|Bold)\.ttf$', caseSensitive: false).hasMatch(name)) roboto.addFont(file.readAsBytes().then(ByteData.sublistView));
      if (name.toLowerCase().startsWith('materialicons')) {
        await (FontLoader('MaterialIcons')..addFont(file.readAsBytes().then(ByteData.sublistView))).load();
      }
    }
    await roboto.load();
  }

  /// The keyboard covers the bottom of the screen for as long as the app wants it, as on a phone.
  void _keyboard() {
    final view = tester.view, size = view.physicalSize;
    final wanted = tester.testTextInput.isVisible ? size.height * (size.width > size.height ? .52 : .4) : 0.0, now = view.viewInsets.bottom;
    if (wanted == now) return;
    // It slides in.
    final step = size.height / 8;
    view.viewInsets = FakeViewPadding(bottom: (wanted - now).abs() <= step ? wanted : now + (wanted > now ? step : -step));
  }

  /// Down to where the screen is not covered by the keyboard.
  double get free => (tester.view.physicalSize.height - tester.view.viewInsets.bottom) / tester.view.devicePixelRatio;

  Future<void> wait([int milliseconds = 350]) async {
    final end = DateTime.now().add(Duration(milliseconds: milliseconds));
    // As many pictures on a slow machine as on a fast one.
    for (var shown = 0; shown < milliseconds / 30 || DateTime.now().isBefore(end); shown++) {
      _keyboard();
      await tester.pump(const Duration(milliseconds: 30));
    }
  }

  /// Touches a field, then types as the keyboard does: only where the app still listens, and in sight.
  Future<void> write(Finder field, String text, {bool done = true}) async {
    Future<void> check(bool right, String what) async {
      if (right) return;
      await shoot('failure');
      fail(what);
    }

    await tester.tap(field);
    await wait(500);
    await check(tester.testTextInput.isVisible, 'The keyboard went away from $field');
    await check(field.evaluate().isNotEmpty, 'The field went away: $field');
    // What is typed: a line of help under it may be hidden.
    final box = tester.getRect(find.descendant(of: field, matching: find.byType(EditableText), matchRoot: true).first);
    await check(box.top >= 0 && box.bottom <= free + 1, 'The keyboard hides the field: $box, free down to $free');
    tester.testTextInput.enterText(text);
    await wait(150);
    await check(
      find
          .descendant(
            of: field,
            matching: find.byWidgetPredicate((w) => w is EditableText && w.controller.text.replaceAll('\n', '') == text.replaceAll('\n', '')),
            matchRoot: true,
          )
          .evaluate()
          .isNotEmpty,
      'Nothing is written in $field',
    );
    if (!done) return;
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await wait();
    await idle();
  }

  Future<void> until(bool Function() ready, {int seconds = 20}) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (!ready()) {
      if (DateTime.now().isAfter(end)) {
        await shoot('failure');
        fail('Waited too long');
      }
      await wait(50);
    }
    await wait();
  }

  Future<void> idle() => until(() => !studio.busy && !studio.slicing && !studio.cut.busy, seconds: 60);

  Future<void> tap(Object target) async {
    Finder search() {
      final finder = switch (target) {
        final String text => find.text(text).hitTestable(),
        final IconData icon => find.byIcon(icon).hitTestable(),
        final Finder finder => finder,
        _ => throw ArgumentError(target),
      };
      // The text of a chip does not take the touch itself.
      return target is String && finder.evaluate().isEmpty ? find.widgetWithText(RawChip, target).hitTestable() : finder;
    }

    // It may still be coming, on a slow machine.
    final end = DateTime.now().add(const Duration(seconds: 4));
    var finder = search();
    while (finder.evaluate().isEmpty && DateTime.now().isBefore(end)) {
      await wait(50);
      finder = search();
    }
    if (finder.evaluate().isEmpty) {
      await shoot('failure');
      fail('Not on screen: $target');
    }
    await tester.tap(finder.first);
    await wait();
    await idle();
  }

  /// What Android tells a screen reader, and integration_test/phone.py: the names on the screen, and their middle.
  List<(String, Offset)> heard() {
    final found = <(String, Offset)>[];
    void visit(SemanticsNode node, Matrix4 to) {
      final here = node.transform == null ? to : to.multiplied(node.transform!);
      final data = node.getSemanticsData(), said = [data.value, data.label, data.hint].where((t) => t.isNotEmpty).join(', ');
      final name = said.isEmpty ? data.tooltip : said;
      if (name.isNotEmpty && !data.flagsCollection.scopesRoute && !node.isInvisible) {
        found.add((name, MatrixUtils.transformPoint(here, node.rect.center) / tester.view.devicePixelRatio));
      }
      node.visitChildren((child) {
        visit(child, here);
        return true;
      });
    }

    visit(tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!, Matrix4.identity());
    return found;
  }

  /// Touches what is heard as [name].
  Future<void> tapHeard(String name, {bool exact = false}) async {
    bool called((String, Offset) it) => exact ? it.$1 == name : it.$1.contains(name);
    final end = DateTime.now().add(const Duration(seconds: 20));
    while (!heard().any(called)) {
      if (DateTime.now().isAfter(end)) {
        await shoot('failure');
        fail('Not heard: $name, among ${[for (final (label, _) in heard()) label]}');
      }
      await wait(100);
    }
    await tapAt(heard().firstWhere(called).$2);
  }

  /// Puts a simple shape on the plate, from the card of an empty plate or from the button.
  Future<void> add(String shape) async {
    await tap(studio.scene.isEmpty ? 'Formes' : 'Ajouter');
    if (find.text(shape).hitTestable().evaluate().isEmpty) await scrollTo(shape);
    await tap(shape);
    // The plate is framed again above the new panel.
    await wait(400);
  }

  /// Types in the field named [label], inside it or on its line.
  Future<void> type(String label, String text) async {
    var field = find.byWidgetPredicate((w) => w is TextField && (w.decoration?.labelText == label || w.decoration?.hintText == label));
    if (field.evaluate().isEmpty) field = find.widgetWithText(TextField, label);
    if (field.evaluate().isEmpty) {
      final line = find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is Row || w is Column));
      if (line.evaluate().isNotEmpty) field = find.descendant(of: line.first, matching: find.byType(TextField));
    }
    if (field.evaluate().isEmpty) {
      await shoot('failure');
      fail('No field: $label');
    }
    await write(field.first, text);
  }

  /// Position on the screen of a point of the plate, in mm.
  Offset at(double x, double y, double z) {
    final (px, py) = studio.view.project(x, y, z)!;
    final box = tester.getRect(find.byType(PlateView));
    final image = tester.widget<RawImage>(find.descendant(of: find.byType(PlateView), matching: find.byType(RawImage))).image!;
    return box.topLeft + Offset(px * box.width / image.width, py * box.height / image.height);
  }

  Future<void> tapAt(Offset at) async {
    await tester.tapAt(at);
    await wait();
    await idle();
  }

  Future<void> drag(Offset from, Offset to) async {
    final finger = await tester.startGesture(from);
    for (var i = 1; i <= 12; i++) {
      await finger.moveTo(Offset.lerp(from, to, i / 12)!);
      await wait(20);
    }
    await finger.up();
    await wait();
    await idle();
  }

  Future<void> scrollTo(Object target, {Finder? within, double by = 120}) async {
    final finder = target is String ? find.text(target) : target as Finder;
    await tester.scrollUntilVisible(finder, by, scrollable: within ?? find.byType(Scrollable).last, maxScrolls: 80);
    await wait();
  }

  /// Brings something already built, but out of sight, on the screen.
  Future<void> show(Finder finder) async {
    await tester.ensureVisible(finder);
    await wait();
  }

  Future<void> back() async {
    await tester.binding.handlePopRoute();
    await wait();
    await idle();
  }

  /// Closes the app as Android does: the screen first, then the engine.
  Future<void> stop() async {
    await studio.remember();
    await tester.pumpWidget(const SizedBox());
    // Android ends the whole program, with what asks the printer from time to time.
    studio.watch.dispose();
    studio.follow.dispose();
    await wait(100);
    await studio.engine.dispose();
    await Studio.written; // the folder goes next
  }

  /// Keeps a picture of the screen, for people to look at.
  Future<void> shoot(String name) async {
    if (screenshots == null) return;
    await wait(500);
    final screen = _screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await screen.toImage(pixelRatio: 2);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$screenshots/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  }
}
