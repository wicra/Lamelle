import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/main.dart';
import 'package:slicer_mobile/platform.dart';
import 'package:slicer_mobile/state/studio.dart';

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

  @override
  Future<List<PickedFile>> pickModels() async => picked;

  @override
  Future<bool> saveCopy(String path, String name) async {
    shared.add((name, await File(path).readAsBytes()));
    return true;
  }
}

class Phone {
  Phone(this.tester, this.device);

  final WidgetTester tester;
  final TestDevice device;
  late Studio studio;

  static final _screen = GlobalKey();

  static Future<Phone> start(WidgetTester tester, Directory folder, {Size size = const Size(400, 860)}) async {
    await _loadFonts();
    await tester.binding.setSurfaceSize(size);
    final phone = Phone(tester, TestDevice(folder.path));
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
  static Future<void> _loadFonts() async {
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

  Future<void> wait([int milliseconds = 350]) async {
    final end = DateTime.now().add(Duration(milliseconds: milliseconds));
    do {
      await tester.pump(const Duration(milliseconds: 30));
    } while (DateTime.now().isBefore(end));
  }

  Future<void> until(bool Function() ready, {int seconds = 20}) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (!ready()) {
      if (DateTime.now().isAfter(end)) fail('Waited too long');
      await wait(50);
    }
    await wait();
  }

  Future<void> idle() => until(() => !studio.busy && !studio.slicing, seconds: 60);

  Future<void> tap(Object target) async {
    final finder = switch (target) {
      final String text => find.text(text).hitTestable(),
      final IconData icon => find.byIcon(icon).hitTestable(),
      final Finder finder => finder,
      _ => throw ArgumentError(target),
    };
    if (finder.evaluate().isEmpty) {
      await shoot('failure');
      fail('Not on screen: $target');
    }
    await tester.tap(finder.first);
    await wait();
    await idle();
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
    await wait(100);
    await studio.engine.dispose();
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
