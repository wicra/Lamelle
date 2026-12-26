import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import 'support.dart';

/// A tiny phone, one with large letters, both at once, one on its side, and a tablet.
final _looks = {
  'small': (const Size(320, 480), 1.0, 'light'),
  'large': (const Size(360, 740), 1.6, 'dark'),
  'least': (const Size(320, 480), 1.6, 'light'),
  'wide': (const Size(800, 360), 1.6, 'glass'),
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
      for (final text in visit.cut) {
        debugPrint('CUT ${visit.name} $text');
      }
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
  final faults = <String>[], cut = <String>{};

  Future<void> check(String screen) async {
    await phone.wait(400);
    await phone.shoot('190-$name-$screen');
    for (final guideline in [androidTapTargetGuideline, labeledTapTargetGuideline]) {
      final verdict = await guideline.evaluate(phone.tester);
      if (verdict.passed) continue;
      final left = await _besideTheEdge(guideline, verdict.reason!);
      if (left.isNotEmpty) faults.add('== $screen\n${left.join('\n')}');
    }
    _unsaid(screen);
    _cut(screen);
    await _fields(screen);
  }

  /// A screen reader says what is written on a button, and then not what a long touch shows: « Aa », and not « Police et style ».
  void _unsaid(String screen) {
    void visit(SemanticsNode node) {
      final data = node.getSemanticsData();
      if (data.label.isNotEmpty && !data.label.toLowerCase().contains(data.tooltip.toLowerCase())) {
        faults.add('== $screen\n« ${data.label} » does not say « ${data.tooltip} »');
      }
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    visit(phone.tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
  }

  /// A button half out of what scrolls is no fault: those are left out that are fine a little higher or lower.
  Future<List<String>> _besideTheEdge(AccessibilityGuideline guideline, String reason) async {
    // By their name, or else by what they are.
    String name(String one) =>
        RegExp('(?:label|tooltip): "([^"]*)').firstMatch(one)?.group(1) ?? RegExp(r'flags:\s*\[[^\]]*\]').firstMatch(one)?.group(0) ?? '';
    Map<String, String> each(String text) => {
      for (final one in text.split(RegExp('(?=SemanticsNode#)')))
        if (one.startsWith('Semantics')) name(one): one,
    };
    var found = each(reason);
    final state = _scrolled();
    if (state == null) return [...found.values];
    final at = state.position.pixels;
    for (final by in const [30.0, -30.0, 60.0, -60.0]) {
      final to = (at + by).clamp(0.0, state.position.maxScrollExtent);
      if (to == at) continue;
      state.position.jumpTo(to);
      await phone.wait(100);
      final again = each((await guideline.evaluate(phone.tester)).reason ?? '');
      found = {
        for (final MapEntry(:key, :value) in found.entries)
          if (again.containsKey(key)) key: value,
      };
    }
    state.position.jumpTo(at);
    await phone.wait(100);
    return [...found.values];
  }

  /// What scrolls on this screen. Not the field of a number, which scrolls too, nor a grid that leaves it to its page.
  ScrollableState? _scrolled() => phone.tester
      .stateList<ScrollableState>(find.byType(Scrollable).hitTestable())
      .where((s) => s.position.axis == Axis.vertical && s.position.viewportDimension > 90 && s.widget.physics is! NeverScrollableScrollPhysics)
      .lastOrNull;

  /// Words that end with « … »: only what the user named may, and what says it whole elsewhere.
  void _cut(String screen) {
    for (final element in find.byType(RichText).hitTestable().evaluate()) {
      final text = element.renderObject;
      if (text is RenderParagraph && text.didExceedMaxLines) cut.add('$screen: ${text.text.toPlainText()}');
    }
  }

  /// Touches the first and the last field on the screen, as someone who is about to type: the keyboard comes, stays, and leaves the field in sight.
  Future<void> _fields(String screen) async {
    final tester = phone.tester;
    if (tester.testTextInput.isVisible) return;
    final texts = find.descendant(of: find.byWidgetPredicate((w) => w is TextField && w.enabled != false), matching: find.byType(EditableText));
    final fields = tester.stateList<EditableTextState>(texts.hitTestable()).toList();
    for (final field in {?fields.firstOrNull, ?fields.lastOrNull}) {
      if (!field.mounted) continue;
      final at = find.byElementPredicate((e) => e == field.context);
      if (at.hitTestable().evaluate().isEmpty) continue;
      final name = field.context.findAncestorWidgetOfExactType<TextField>()?.decoration;
      final what = '== $screen, field ${name?.labelText ?? (name?.label as FitText?)?.text ?? name?.hintText ?? field.textEditingValue.text}';
      await tester.tap(at);
      await phone.wait(500);
      if (!field.mounted) {
        faults.add('$what: made anew when it is touched, nothing can be typed');
      } else if (!tester.testTextInput.isVisible || !field.widget.focusNode.hasFocus) {
        faults.add('$what: the keyboard does not stay');
      } else if (at.hitTestable().evaluate().isEmpty || tester.getRect(at).bottom > phone.free + 1 || tester.getRect(at).top < 0) {
        faults.add('$what: out of sight behind the keyboard, ${tester.getRect(at)} for ${phone.free}');
        await phone.shoot('191-${this.name}-$screen-hidden');
      }
      FocusManager.instance.primaryFocus?.unfocus();
      await phone.wait(400);
    }
  }

  /// To the end of the page, a screen at a time.
  Future<void> pages(String screen) async {
    await phone.wait(400);
    final state = _scrolled();
    if (state == null) return check(screen);
    for (var part = 0; ; part++) {
      final at = state.position.pixels;
      await check('$screen-$part');
      if (!state.mounted) return;
      state.position.jumpTo(at.clamp(0, state.position.maxScrollExtent)); // the keyboard may have moved it
      if (state.position.pixels >= state.position.maxScrollExtent - 1) break;
      // The rows of a catalogue are all alike: the first ones, then the last.
      final next = part < 7 ? state.position.pixels + state.position.viewportDimension * .8 : state.position.maxScrollExtent;
      state.position.jumpTo(next.clamp(0, state.position.maxScrollExtent));
    }
    state.position.jumpTo(0);
    await phone.wait(100);
  }
}
