import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/object_tools.dart';
import 'package:slicer_mobile/ui/preview_view.dart';

import '../support.dart';

/// The choices of an object and of the layers that the other tests leave aside: each is touched, and does what it says.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  Finder inside() => find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;

  testWidgets('what « Plus » offers for an object', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    Future<void> more(String what) async {
      await phone.scrollTo('Plus', within: find.byType(Scrollable).last, by: 60);
      await phone.tap('Plus');
      await phone.scrollTo(what, within: inside());
      await phone.tap(what);
      await phone.idle();
    }

    await phone.add('Cône');
    final cone = studio.scene.objects.single.id;
    bool printable() => studio.scene.instances.first.printable;
    await more('Ne pas imprimer');
    expect(printable(), isFalse);
    await more('Imprimer à nouveau');
    expect(printable(), isTrue);

    await more('Couches variables');
    expect(studio.scene.objects.single.variableLayers, isTrue);
    await more('Couches régulières');
    expect(studio.scene.objects.single.variableLayers, isFalse);

    // Laid on its side, then found again by the app.
    final upright = studio.scene.instances.single.size[2];
    await studio.edit('rotate', {
      'instances': [studio.scene.instances.single.id],
      'axis': [1, 0, 0],
      'angle': 100,
    });
    expect(studio.scene.instances.single.size[2], isNot(closeTo(upright, .1)));
    await more('Orienter automatiquement');
    expect(studio.scene.instances.single.size[2], closeTo(upright, .1));

    await more('Exporter en STL ou DRC');
    await phone.tap(find.textContaining('STL').last);
    await phone.idle();
    expect(phone.device.shared.last.$1, endsWith('.stl'));

    // Two objects: one hole in the other.
    await studio.select({});
    await phone.add('Cube');
    await more('Tout sélectionner');
    expect(studio.selection, hasLength(2));
    await more('Combiner les deux objets');
    await phone.shoot('147-combine');
    await phone.back();
    expect(studio.scene.objects.map((o) => o.id), contains(cone));

    // Copies: a whole plate of them.
    await studio.select({studio.scene.instances.last.id});
    await phone.wait();
    await phone.scrollTo('Copier', within: find.byType(Scrollable).last, by: 60);
    await phone.tap('Copier');
    await phone.tap(find.byTooltip('Plus').hitTestable());
    await phone.tap(find.byTooltip('Plus').hitTestable());
    await phone.tap(find.byTooltip('Moins').hitTestable());
    await phone.tap(find.widgetWithText(FilledButton, 'Copier'));
    expect(studio.scene.instances, hasLength(4));
    await phone.tap('Remplir le plateau');
    await phone.idle();
    expect(studio.scene.instances.length, greaterThan(20));
    expect(studio.scene.instances.every((i) => i.inside), isTrue);
    await phone.shoot('148-filled');
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('the page of an object', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await studio.setFilaments([...studio.presets.filaments, studio.presets.filaments.first.copyWith(color: const Color(0xFFFFFFFF))]);
    await phone.add('Cube');
    Future<void> open() async {
      await phone.scrollTo('Réglages', within: find.byType(Scrollable).last, by: 60);
      await phone.tap('Réglages');
      expect(find.byType(ObjectPage), findsOneWidget);
    }

    await open();
    await phone.tap(find.byTooltip('Renommer'));
    await phone.write(find.byType(TextField).last, 'Socle', done: false);
    await phone.tap('Renommer');
    expect(studio.scene.objects.single.name, 'Socle');
    await phone.tap(find.descendant(of: find.byType(ObjectPage), matching: find.text('2')).first);
    expect(studio.scene.objects.single.extruder, 2);
    await phone.shoot('149-object-page');
    await phone.tap(find.widgetWithText(ListTile, 'Changer entre deux hauteurs'));
    await phone.idle();
    expect((find.byType(ObjectPage).evaluate().isEmpty, studio.tool), (true, Tool.heights));
    await phone.back();

    await open();
    await phone.tap(find.descendant(of: find.byType(ObjectPage), matching: find.byIcon(Icons.chevron_right)).first);
    await phone.idle();
    expect((find.byType(ObjectPage).evaluate().isEmpty, studio.part?.id), (true, studio.scene.objects.single.volumes.single.id));
    await phone.back();
    await open();
    await phone.tap(find.byTooltip('Ajouter une partie'));
    expect(find.byType(BottomSheet), findsOneWidget);
    await phone.back();

    // From its panel too.
    if (studio.selection.isEmpty) await studio.select({studio.scene.instances.single.id});
    await phone.wait();
    await phone.tap(find.byTooltip('Filament de l’objet'));
    await phone.tap(find.textContaining('1').hitTestable().last);
    await phone.idle();
    expect(studio.scene.objects.single.extruder, 1);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('what the layers show', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    final spoken = tester.ensureSemantics();
    await phone.add('Cube');
    await studio.select({});
    await phone.wait();
    await phone.tap('Découper');
    await phone.idle();
    final model = tester.widget<LayerSlider>(find.byType(LayerSlider)).model, all = model.high, layers = studio.preview!.layers.length;

    // The two ends of the range, with the finger, then one layer at a time as a screen reader does.
    final rail = find.bySemanticsLabel('Couches affichées'), area = tester.getRect(rail);
    expect(all, layers - 1);
    await tester.dragFrom(area.topCenter + const Offset(0, 16), const Offset(0, 80));
    await phone.idle();
    expect(model.high, lessThan(all));
    final top = model.high;
    await tester.dragFrom(area.bottomCenter - const Offset(0, 16), const Offset(0, -60));
    await phone.idle();
    expect(model.high, top);
    expect(model.low, greaterThan(0));
    await phone.shoot('150-between');
    tester.semantics.increase(find.semantics.byLabel('Couches affichées'));
    await phone.idle();
    expect(model.high, top + 1);

    await phone.tap(find.byTooltip('Couleurs'));
    final first = find.byType(CheckboxListTile).first;
    await phone.show(first);
    await phone.tap(first);
    expect(model.hiddenRoles, hasLength(1));
    await phone.tap(first);
    expect(model.hiddenRoles, isEmpty);
    final shown = {...model.shownOptions};
    final last = find.byType(CheckboxListTile);
    await phone.scrollTo(last.last, within: inside());
    await phone.tap(last.last);
    expect(model.shownOptions, isNot(shown));
    await phone.shoot('151-legend');
    spoken.dispose();
    await phone.stop();
  }, skip: noEngine != false);
}
