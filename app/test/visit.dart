import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

/// A tiny phone, one with large letters, one on its side, and a tablet.
final _looks = {
  'small': (const Size(320, 480), 1.0, 'light'),
  'large': (const Size(360, 740), 1.6, 'dark'),
  'wide': (const Size(800, 360), 1.0, 'glass'),
  'tablet': (const Size(1280, 800), 1.0, 'light'),
};

/// Goes through a part of the app on each of them. Anything that does not fit is an error of Flutter; what cannot be read,
/// touched or heard is a fault.
void onEveryScreen(String what, Directory Function() folder, Future<void> Function(Phone phone, Visit visit) walk) {
  for (final MapEntry(key: name, value: (size, text, theme)) in _looks.entries) {
    testWidgets('$what, $name', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final spoken = tester.ensureSemantics();
      final phone = await Phone.ready(tester, folder(), size: size, prefs: {'theme': theme});
      final visit = Visit(phone, '$what-$name', theme);
      await walk(phone, visit);
      expect(visit.faults.join('\n'), isEmpty);
      spoken.dispose();
      await phone.stop();
    }, skip: noEngine != false);
  }
}

/// Looks at each screen as those who will use it.
class Visit {
  Visit(this.phone, this.name, this.theme);

  final Phone phone;
  final String name, theme;
  final faults = <String>[];

  Future<void> check(String screen) async {
    await phone.wait(400);
    await phone.shoot('190-$name-$screen');
    for (final guideline in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
      final verdict = await guideline.evaluate(phone.tester);
      if (!verdict.passed) faults.add('== $screen\n${verdict.reason}');
    }
  }

  /// To the end of the page, a screen at a time.
  Future<void> pages(String screen) async {
    await phone.wait(400);
    // Not the field of a number, which scrolls too, nor a grid that leaves it to its page.
    final state = phone.tester
        .stateList<ScrollableState>(find.byType(Scrollable).hitTestable())
        .where((s) => s.position.axis == Axis.vertical && s.position.viewportDimension > 90 && s.widget.physics is! NeverScrollableScrollPhysics)
        .lastOrNull;
    if (state == null) return check(screen);
    for (var part = 0; ; part++) {
      await check('$screen-$part');
      if (state.position.pixels >= state.position.maxScrollExtent - 1) break;
      state.position.jumpTo((state.position.pixels + state.position.viewportDimension * .8).clamp(0, state.position.maxScrollExtent));
    }
    state.position.jumpTo(0);
    await phone.wait(100);
  }
}
