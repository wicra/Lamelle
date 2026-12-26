import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/advisor.dart';
import 'package:slicer_mobile/ui/advisor_sheet.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));
  final tshape = (path: '${Directory.current.path}/test/fixtures/tshape.stl', name: 'Pièce en T.stl');

  Future<void> finished(Phone phone) => phone.until(() => !phone.studio.advisor.running && phone.studio.advisor.done > 0, seconds: 60);

  testWidgets('an object just opened is compared in better configurations, applied in one touch', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    phone.device.picked = [tshape];
    await phone.tap('Ouvrir un fichier');
    await phone.until(() => studio.hint != null); // found while the user looks at the object
    expect(studio.hint!.gain, true);
    await phone.wait();
    expect(find.textContaining('se passerait de supports'), findsOneWidget);
    await phone.shoot('80-hint');

    await tester.tap(find.text('Comparer'));
    await phone.wait(900);
    await phone.shoot('81-comparing');
    await finished(phone);
    final advisor = studio.advisor;
    expect(advisor.supportsMissing, true);
    expect(advisor.proposals.keys, [Goal.best, Goal.fast, Goal.strong, Goal.fine]);
    final best = advisor.proposals[Goal.best]!;
    expect((best.supports, best.needed), (0, false));
    expect(best.time, lessThan(advisor.now!.time));
    expect(advisor.proposals[Goal.fast]!.time, lessThan(best.time));
    expect(find.text('sans supports'), findsWidgets);
    await phone.shoot('82-compared');
    final height = studio.scene.instances.single.size[2];
    await phone.tap(find.text('Appliquer').first);
    expect(find.byType(AdvisorSheet), findsNothing);
    expect(studio.scene.instances.single.size[2], lessThan(height));
    expect(studio.hint, null);
    await phone.shoot('83-applied');

    // Exactly what was announced.
    await studio.slice();
    await phone.wait();
    expect(studio.result!.time, best.time);
    expect(studio.result!.grams, closeTo(best.grams, .001));

    // Undone in one step, settings included.
    await phone.back();
    await studio.undo();
    expect(studio.scene.instances.single.size[2], height);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a piece longer than the plate is laid across it', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    // A bar of 330 mm, standing: too high, and too long to lie along a side.
    await studio.engine.call('shape.add', {
      'shape': 'cube',
      'size': [20, 20, 330],
    });
    await studio.engine.call('export.stl', {'path': '${folder.path}/barre.stl'});
    await studio.newProject();
    phone.device.picked = [(path: '${folder.path}/barre.stl', name: 'Barre.stl')];
    await phone.wait();
    await phone.tap('Ouvrir un fichier');
    await phone.until(() => studio.hint != null);
    await phone.wait();
    expect(studio.hint!.text, 'Posée autrement, cette pièce tient sur le plateau en diagonale.');
    // The two messages are told one above the other, whichever came first.
    await phone.wait(300);
    final advice = tester.getRect(find.text('Comparer')), told = find.textContaining('Le modèle dépasse du plateau');
    if (told.evaluate().isNotEmpty) expect(tester.getRect(told).bottom, lessThan(advice.top - 20));
    studio.notify('Un message, puis un conseil.');
    studio.dropHint();
    await phone.wait(900);
    final before = tester.getRect(find.text('Un message, puis un conseil.')).bottom;
    studio.hint = (text: 'Posée autrement, cette pièce tient sur le plateau en diagonale.', gain: true);
    await studio.select(studio.selection);
    await phone.wait(900);
    expect(tester.getRect(find.text('Un message, puis un conseil.')).bottom, lessThan(before - 40));
    await phone.shoot('86-too-long');
    await tester.tap(find.text('Comparer'));
    await finished(phone);
    await phone.wait();
    expect(find.text('Couchée, en diagonale'), findsWidgets);
    await phone.shoot('87-across');
    await phone.tap(find.text('Appliquer').first);
    expect(studio.scene.instances.single.inside, true);
    await phone.shoot('88-across-applied');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a profile can be chosen, and undone', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await studio.select({});
    await phone.wait();
    await phone.tap('Optimiser');
    await finished(phone);
    expect(studio.advisor.alreadyBest, true);
    expect(find.textContaining('déjà la meilleure'), findsOneWidget);
    await phone.shoot('84-already-best');
    expect(studio.presets.print, startsWith('0.20mm Standard'));
    await phone.tap(find.text('Appliquer').first);
    expect(studio.presets.print, startsWith('0.28mm'));
    await phone.shoot('85-fast');
    await studio.undo();
    expect(studio.presets.print, startsWith('0.20mm Standard'));
    expect(studio.presets.printDirty, false);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('another posture can be preferred', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    phone.device.picked = [(path: '${Directory.current.path}/test/fixtures/peg.step', name: 'Équerre.step')];
    await phone.tap('Ouvrir un fichier');
    await phone.tap('Optimiser');
    await finished(phone);
    expect(studio.advisor.others, isNotEmpty);
    await phone.shoot('88-others');
    final list = find.descendant(of: find.byType(AdvisorSheet), matching: find.byType(Scrollable)).first;
    await phone.scrollTo('Autres postures essayées', within: list);
    final other = find.text(formatDuration(studio.advisor.others.first.time)).last;
    await phone.show(other);
    await phone.shoot('89-other');
    await phone.tap(other);
    expect(find.byType(AdvisorSheet), findsNothing);
    expect(studio.scene.undo, 'Best settings');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('stops at once, and keeps what was found', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await studio.edit('shape.add', {'shape': 'sphere', 'name': 'Boule', 'size': 150});
    await phone.wait();
    await tester.tap(find.text('Optimiser').hitTestable().first);
    await phone.until(() => studio.advisor.running, seconds: 10);
    await phone.wait(600);
    await phone.shoot('86-running');
    await tester.tap(find.text('Arrêter'));
    await phone.until(() => !studio.advisor.running, seconds: 10);
    expect((studio.advisor.running, studio.advisor.stopped), (false, true));
    await phone.shoot('86-stopped');
    // The sheet closes, and the plate is as before.
    await phone.back();
    expect(find.byType(AdvisorSheet), findsNothing);
    expect(studio.scene.instances.single.size[2], closeTo(150, .5));
    // Closing stops too.
    await tester.tap(find.text('Optimiser').hitTestable().first);
    await phone.until(() => studio.advisor.running, seconds: 10);
    await tester.binding.handlePopRoute();
    await phone.until(() => !studio.advisor.running, seconds: 10);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('one object among others keeps the settings of the plate', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    phone.device.picked = [tshape];
    await studio.pickFiles();
    await phone.wait();
    expect(studio.selectedObjects.single.name, 'Pièce en T');
    await phone.tap('Optimiser');
    await finished(phone);
    expect(studio.advisor.scope, [studio.selectedObjects.single.id]);
    expect(studio.advisor.proposals.keys, [Goal.best, Goal.strong]);
    await phone.shoot('87-one-of-two');
    await phone.tap(find.text('Appliquer').last);
    final [cube, piece] = studio.scene.objects;
    expect(cube.config['sparse_infill_density'], null);
    expect(piece.config['sparse_infill_density'], '25%');
    expect(studio.presets.printDirty, false);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('says when nothing is to be printed', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await studio.edit('printable', {
      'instances': [studio.scene.instances.single.id],
      'value': false,
    });
    await phone.tap('Optimiser');
    await phone.until(() => studio.advisor.problem != null);
    expect(studio.advisor.proposals, isEmpty);
    expect(find.text('Il n’y a rien à imprimer sur ce plateau.'), findsOneWidget);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('the advice can be closed', (tester) async {
    final phone = await Phone.ready(tester, folder);
    phone.device.picked = [tshape];
    await phone.tap('Ouvrir un fichier');
    await phone.tap(find.byTooltip('Fermer le conseil'));
    expect(find.text('Comparer'), findsNothing);
    await phone.stop();
  }, skip: noEngine != false);
}
