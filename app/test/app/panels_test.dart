import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/engine/engine.dart';
import 'package:slicer_mobile/state/calibration.dart';
import 'package:slicer_mobile/update/source.dart';
import 'package:slicer_mobile/ui/add_sheet.dart';
import 'package:slicer_mobile/ui/calibration_view.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import '../fake_github.dart';
import '../support.dart';

/// The panels and pages that the other tests only see on a usual phone: a tiny one, one with large letters, one on its side.
/// Anything that does not fit is an error of Flutter; what cannot be read, touched or heard is a fault.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // the stand-in for GitHub is a real server
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  final looks = {'small': (const Size(320, 480), 1.0, 'light'), 'large': (const Size(360, 740), 1.6, 'dark'), 'wide': (const Size(800, 360), 1.0, 'glass')};

  void everywhere(String what, Future<void> Function(Phone phone, Visit visit) walk) {
    for (final MapEntry(key: name, value: (size, text, theme)) in looks.entries) {
      testWidgets('$what, $name', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = text;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final spoken = tester.ensureSemantics();
        final phone = await Phone.ready(tester, folder, size: size, prefs: {'theme': theme});
        final visit = Visit(phone, '$what-$name', theme);
        await walk(phone, visit);
        expect(visit.faults.join('\n'), isEmpty);
        spoken.dispose();
        await phone.stop();
      }, skip: noEngine != false);
    }
  }

  everywhere('text', (phone, visit) async {
    await phone.add('Cube');
    await phone.scrollTo('Texte, logo', by: 60);
    await phone.tap('Texte, logo');
    await phone.until(() => find.byType(TextField).evaluate().isNotEmpty);
    await phone.tester.enterText(find.widgetWithText(TextField, 'Votre texte'), 'Zoé');
    await phone.idle();
    final view = phone.tester.view;
    view.viewInsets = FakeViewPadding(bottom: view.physicalSize.height * .45); // the keyboard
    addTearDown(view.resetViewInsets);
    await visit.check('typing');
    await phone.tap(find.byTooltip('Terminé'));
    view.resetViewInsets();
    await phone.wait();
    await visit.pages('panel');
  });

  everywhere('parts', (phone, visit) async {
    final studio = phone.studio;
    await phone.add('Cube');
    await phone.scrollTo('Parties', by: 60);
    await phone.tap('Parties');
    await visit.pages('add');
    await phone.scrollTo('Cylindre', within: find.byType(Scrollable).hitTestable().last);
    await phone.tap('Cylindre');
    await visit.check('hole');
    for (final tool in ['Tourner', 'Échelle']) {
      await phone.scrollTo(tool, by: 60);
      await phone.tap(tool);
      await visit.check(tool);
    }
    await studio.select({});
    await studio.selectAll();
    await phone.wait();
    await phone.scrollTo('Mesurer', by: 60);
    await phone.tap('Mesurer');
    await visit.check('measure');
    await phone.tapAt(phone.at(128, 118, 20));
    await visit.check('edge');
  });

  everywhere('ready', (phone, visit) async {
    await phone.tap('Formes');
    await phone.wait(600);
    await visit.pages('list');
    await phone.scrollTo(
      'Petit chat',
      within: find.descendant(of: find.byType(ShapesSheet), matching: find.byType(Scrollable)).first,
    );
    await phone.tap('Petit chat');
    expect(phone.studio.scene.objects.single.name, 'Petit chat');
    expect(phone.studio.projectName, 'Petit chat');
    await visit.check('cat');
  });

  everywhere('plates', (phone, visit) async {
    final studio = phone.studio;
    await phone.add('Cube');
    await studio.edit('plate.add');
    await studio.addShape('cylinder', 'Cylindre');
    await phone.wait();
    await visit.check('switch');
    await phone.tap(find.byTooltip('Tous les plateaux'));
    await phone.wait(600);
    await visit.pages('all');
    await phone.back();
    await phone.idle();
    await studio.select({});
    await phone.wait();
    await visit.check('second');
  });

  everywhere('updates', (phone, visit) async {
    final github = FakeGitHub();
    await github.start();
    addTearDown(github.stop);
    github.notes = '**Plus d’outils sur les objets**\n- Percer, fusionner, ajouter une forme à la place exacte, en millimètres.\n- Remplacer une pièce en gardant sa place.';
    final updates = phone.studio.updates;
    updates
      ..version = '0.10.0'
      ..source = (() => GitHubReleases(api: github.address, token: updates.key));
    await updates.begin();
    await phone.wait(600);
    await visit.check('ready');
    await phone.tap(find.byTooltip('Menu'));
    await visit.pages('menu');
    await phone.scrollTo('Installer la version 0.11.0', within: find.byType(Scrollable).hitTestable().last, by: -80);
    await phone.tap('Installer la version 0.11.0');
    await visit.pages('page');
  });

  everywhere('calibration', (phone, visit) async {
    final studio = phone.studio;
    await phone.tap(find.byTooltip('Menu'));
    await phone.scrollTo('Calibrer', within: find.byType(Scrollable).hitTestable().last);
    await phone.tap('Calibrer');
    await visit.pages('list');
    await phone.back();
    await phone.idle();
    for (final test in Test.values) {
      await studio.setPref('calibrations', <String, Json>{}); // each starts from the plate
      await studio.startCalibration(Calibration.usual(test));
      await phone.idle();
      if (test == Test.temperature) await visit.check('banner');
      final context = phone.tester.element(find.byType(CalibrationBanner));
      openPage<void>(context, CalibrationTestPage(test: test));
      await phone.wait(600);
      await visit.pages(test.name);
      await phone.back();
      await studio.newProject();
      await phone.idle();
    }
  });

  everywhere('gcode', (phone, visit) async {
    final file = File('${folder.path}/seau.gcode')
      ..writeAsStringSync(
        [
          ';FLAVOR:Marlin',
          ';Generated with Cura_SteamEngine 5.9.0',
          'G28',
          'G90',
          'M83',
          for (var i = 0; i < 5; i++) ...[
            ';LAYER:$i',
            'G0 X100 Y100 Z${(.2 * (i + 1)).toStringAsFixed(2)} F9000',
            ';TYPE:WALL-OUTER',
            for (var n = 0; n < 40; n++) 'G1 X${n.isEven ? 120 : 100} Y${(100 + n / 2).toStringAsFixed(3)} E0.68 F1800',
          ],
          '',
        ].join('\n'),
      );
    phone.device.picked = [(path: file.path, name: 'seau.gcode')];
    await phone.tap('Ouvrir un fichier');
    await phone.idle();
    await visit.check('layers');
    await phone.tap(find.byTooltip('Couleurs'));
    await visit.pages('legend');
    await phone.back();
    await phone.tap('durée');
    await visit.pages('result');
    await phone.back();
  });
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
