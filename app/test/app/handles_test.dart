import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/engine/engine.dart';
import 'package:slicer_mobile/engine/models.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/handle_label.dart';
import 'package:slicer_mobile/ui/plate_view.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('says what the finger does', () {
    String turned(double angle, {List<double> axis = const [1, 0, 0], bool flat = false}) => describeHeld(Held(Grip.turn, axis, angle, flat: flat));
    expect(turned(0), '0°');
    expect(turned(0, flat: true), '0°');
    expect(turned(37), '+37°');
    expect(turned(-90, flat: true), '−90° · à plat');
    expect(turned(54.7356, flat: true), '+54,7° · à plat');
    expect(turned(270), '−90°');
    expect(turned(-450), '−90°');
    expect(turned(180), '+180°');
    expect(turned(90, axis: [0, 0, 1], flat: true), '+90° · aligné');
    expect(describeHeld(const Held(Grip.move, [-1, 0, 0], 12.54)), 'X −12,5 mm');
    expect(describeHeld(const Held(Grip.move, [0, 1, 0], -20, flat: true)), 'Y −20 mm · au centre');
    expect(describeHeld(const Held(Grip.size, [.5, .5, .5], 1.5)), '150 %');
  });

  testWidgets('turns, moves and sizes with a finger', (tester) async {
    // Someone who knows already that a piece slides.
    final phone = await Phone.ready(
      tester,
      folder,
      prefs: {
        'discovered': ['drag'],
      },
    );
    final studio = phone.studio;
    const hint = 'Tirez une poignée pour tourner la pièce.';
    expect(find.text(hint), findsNothing);
    await phone.add('Cube');
    expect(find.text(hint), findsOne);
    await phone.shoot('90-handles');

    /// Where a finger finds one of the handles, in the middle of what it reaches.
    Offset grip(bool Function(Held) wanted) {
      final box = tester.getRect(find.byType(PlateView)), found = <Offset>[];
      for (var y = 0.0; y < box.height; y += 6) {
        for (var x = 0.0; x < box.width; x += 6) {
          final held = studio.view.hold(HoldPhase.take, x * tester.view.devicePixelRatio, y * tester.view.devicePixelRatio);
          if (held != null && wanted(held)) found.add(box.topLeft + Offset(x, y));
        }
      }
      studio.view.hold(HoldPhase.back, 0, 0);
      expect(found, isNotEmpty);
      return found.reduce((a, b) => a + b) / found.length.toDouble();
    }

    List<double> size() => studio.scene.instances.single.size;
    Placed placed() => studio.scene.instances.single;
    final cube = size().first;

    // Around, on the plate. The label follows, and the engine only hears of it at the end.
    final blue = grip((h) => h.axis[2] == 1);
    var finger = await tester.startGesture(blue);
    await phone.wait(60);
    expect(studio.handles.held.value, isNotNull);
    for (var step = 1; step <= 10; step++) {
      await finger.moveBy(const Offset(9, -2));
      await phone.wait(20);
    }
    expect(studio.handles.held.value!.value.abs(), greaterThan(10));
    expect(find.text(describeHeld(studio.handles.held.value!)), findsOne);
    expect(size().first, closeTo(cube, .01));
    await phone.shoot('91-turning');
    final angle = studio.handles.held.value!.value;
    await finger.up();
    await phone.wait();
    await phone.idle();
    expect(studio.handles.held.value, null);
    expect(studio.selection, hasLength(1), reason: 'still in hand');
    final turned = math.cos(angle.remainder(90).abs() * math.pi / 180) + math.sin(angle.remainder(90).abs() * math.pi / 180);
    expect(size().first, closeTo(cube * turned, .05));
    expect(find.text(hint), findsNothing, reason: 'the user knows them now');
    await studio.undo();
    expect(size().first, closeTo(cube, .01));

    // Tapped, or with a second finger to look around: nothing changes.
    await phone.tapAt(blue);
    expect(studio.selection, hasLength(1));
    finger = await tester.startGesture(blue);
    await finger.moveBy(const Offset(40, 0));
    final second = await tester.startGesture(blue + const Offset(0, -200), pointer: 7);
    await second.moveBy(const Offset(0, -30));
    expect(studio.handles.held.value, null);
    await second.up();
    await finger.up();
    await phone.wait();
    expect(size().first, closeTo(cube, .01));

    await phone.tap('Déplacer');
    await phone.wait(500);
    final from = placed().center, red = grip((h) => h.axis[0] != 0);
    await phone.drag(red, red + (red - phone.at(from[0], from[1], 0)) * .5);
    expect(placed().center[0], isNot(closeTo(from[0], 1)));
    expect(placed().center[1], closeTo(from[1], .01));
    await phone.shoot('92-moved');

    await phone.tap('Échelle');
    await phone.wait(500);
    final corner = grip((h) => h.grip == Grip.size), foot = phone.at(placed().center[0], placed().center[1], 0);
    await phone.drag(corner, corner + (corner - foot) * .5);
    expect(size().first, closeTo(cube * 1.5, .2));
    expect(placed().min[2], closeTo(0, .01));
    await phone.shoot('93-sized');

    // None in the other tools, nor on the layers.
    await studio.setTool(Tool.measure);
    await phone.wait();
    expect(studio.handles.grip, Grip.none);
    await studio.setTool(Tool.none);
    await phone.wait();
    expect(studio.handles.grip, Grip.turn);
    await studio.select({});
    expect(studio.handles.grip, Grip.none);
    await phone.stop();
  }, skip: noEngine != false);
}
