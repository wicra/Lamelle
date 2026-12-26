import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/ui/plate_view.dart';

import '../support.dart';

/// Touches anything, anywhere, as a child would: nothing may break. MONKEY sets the seed, MONKEY_SECONDS how long.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  final seed = int.parse(Platform.environment['MONKEY'] ?? '1');
  final seconds = int.parse(Platform.environment['MONKEY_SECONDS'] ?? '35');

  testWidgets('random touches, seed $seed', (tester) async {
    // Each seed has its screen: a usual phone, a tiny one, one on its side, a tablet; every other time with large letters.
    final size = const [Size(400, 860), Size(320, 480), Size(800, 360), Size(1280, 800)][(seed - 1) % 4];
    tester.platformDispatcher.textScaleFactorTestValue = seed % 8 > 4 ? 1.6 : 1;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final phone = await Phone.ready(tester, folder, size: size);
    final random = Random(seed);
    phone.device.picked = [(path: '${Directory.current.path}/test/fixtures/tshape.stl', name: 'T.stl')];
    await phone.studio.addShape('cube', 'Cube');
    final end = DateTime.now().add(Duration(seconds: seconds));
    final touched = <String>[];
    var count = 0;
    while (DateTime.now().isBefore(end)) {
      count++;
      Offset anywhere() => Offset(random.nextDouble() * size.width, random.nextDouble() * phone.free);
      final choice = random.nextInt(20);
      if (choice < 13) {
        // Something made to be touched.
        final targets = find
            .byWidgetPredicate((w) => (w is InkResponse && w.onTap != null) || w is Slider || w is Switch || w is TextField)
            .hitTestable()
            .evaluate()
            .toList();
        if (targets.isEmpty) continue;
        final target = targets[random.nextInt(targets.length)];
        final box = target.renderObject! as RenderBox;
        final at = box.localToGlobal(box.size.center(Offset.zero));
        if (at.dy > phone.free) continue; // the finger is on the keyboard
        final text = find.descendant(of: find.byElementPredicate((e) => e == target), matching: find.byType(Text)).evaluate().firstOrNull?.widget as Text?;
        touched.add(text?.data ?? '${target.widget.runtimeType} $at');
        await tester.tapAt(at);
      } else if (choice < 16) {
        final from = anywhere();
        touched.add('drag $from');
        await tester.timedDragFrom(from, anywhere() - from, const Duration(milliseconds: 120));
      } else if (choice < 17) {
        if (find.byType(PlateView).evaluate().isEmpty) continue; // another page is open
        touched.add('hold');
        await tester.longPressAt(tester.getCenter(find.byType(PlateView)) + Offset(random.nextDouble() * 60 - 30, random.nextDouble() * 60 - 30));
      } else if (choice < 19) {
        touched.add('back');
        // At the root, this would close the app.
        final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
        if (navigator.canPop()) await tester.binding.handlePopRoute();
      } else if (tester.testTextInput.isVisible) {
        final text = ['', '-3', '1e9', 'abc', '0', '12,5'][random.nextInt(6)];
        touched.add('typed "$text"');
        tester.testTextInput.enterText(text);
        await phone.wait(60);
        if (tester.testTextInput.isVisible) await tester.testTextInput.receiveAction(TextInputAction.done);
      }
      await phone.wait(random.nextInt(4) == 0 ? 200 : 20);
      final error = tester.takeException();
      if (error != null) {
        await phone.shoot('monkey-$seed');
        fail('$error\nafter: ${touched.reversed.take(12).toList().reversed.join(' > ')}');
      }
    }
    // Still there, and still working.
    debugPrint('$count touches');
    phone.studio.cancelSlicing();
    await phone.idle();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    while (navigator.canPop()) {
      navigator.pop();
      await phone.wait();
    }
    await phone.studio.newProject();
    await phone.studio.addShape('cube', 'Cube');
    expect(phone.studio.scene.instances, hasLength(1));
    await phone.stop();
  }, skip: noEngine != false);
}
