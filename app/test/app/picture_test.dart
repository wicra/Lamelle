import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/engine/models.dart';
import 'package:slicer_mobile/platform.dart';
import 'package:slicer_mobile/state/picture.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/picture_page.dart';

import '../support.dart';

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  Future<PickedFile> draw(WidgetTester tester, String name, void Function(Canvas canvas) paint) async {
    final path = '${folder.path}/$name';
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      paint(Canvas(recorder));
      final image = await recorder.endRecording().toImage(300, 200);
      await File(path).writeAsBytes((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    });
    return (path: path, name: name);
  }

  /// A blue disc with a red square in it, on white.
  Future<PickedFile> logo(WidgetTester tester) => draw(tester, 'Mon logo.png', (canvas) {
    canvas.drawColor(Colors.white, BlendMode.src);
    canvas.drawCircle(const Offset(150, 100), 90, Paint()..color = const Color(0xFF1050C0));
    canvas.drawRect(const Rect.fromLTRB(115, 65, 185, 135), Paint()..color = const Color(0xFFD01020));
  });

  /// From black to white, as smooth as a photo of the sky.
  Future<PickedFile> photo(WidgetTester tester) => draw(tester, 'photo.png', (canvas) {
    canvas.drawPaint(
      Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(300, 200), const [Colors.black, Colors.orange, Colors.white], const [0, .5, 1]),
    );
  });

  Future<void> open(Phone phone, PickedFile file) async {
    phone.device.picked = [file];
    if (phone.studio.scene.isEmpty) {
      await phone.tap('Image');
    } else {
      await phone.studio.select(const {});
      await phone.wait();
      await phone.tap('Ajouter');
      await phone.tap('Une image');
    }
    await phone.until(() => find.text('Poser sur le plateau').evaluate().isNotEmpty);
    await phone.wait(300);
  }

  testWidgets('a logo becomes colours, one on the other', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await open(phone, await logo(tester));
    await phone.shoot('200-picture-logo');
    // One filament only: the others can be had at once.
    expect(find.text('Pas imprimée'), findsOneWidget);
    await phone.tap(find.textContaining('L’ajouter').evaluate().isEmpty ? 'Les ajouter' : 'L’ajouter');
    expect(studio.presets.filaments, hasLength(3));
    await phone.wait(300);
    await phone.shoot('201-picture-logo-colours');
    await phone.tap('Poser sur le plateau');
    await phone.until(() => studio.scene.objects.isNotEmpty);
    await phone.idle();
    final object = studio.scene.objects.single;
    expect(object.name, 'Mon logo');
    expect(object.volumes.map((v) => v.extruder), [1, 2, 3]); // what is under, then blue, then red
    // 180 pixels of 300 on 80 mm, with 2 mm around.
    expect(object.instances.single.size[0], closeTo(52, .2));
    expect(object.instances.single.size[2], closeTo(2.4, .01));
    expect(studio.stage, Stage.prepare);
    expect(studio.selection, {object.instances.single.id});
    await phone.shoot('202-picture-on-plate');
    await studio.slice();
    await phone.idle();
    expect(studio.result?.filaments, hasLength(3));
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('what is chosen shows in the picture', (tester) async {
    final phone = await Phone.ready(tester, folder);
    await phone.studio.setFilaments([
      for (final c in const [Colors.white, Color(0xFF1050C0), Color(0xFFD01020)]) phone.studio.presets.filaments.first.copyWith(color: c),
    ]);
    await phone.wait();
    await open(phone, await logo(tester));
    final page = find.descendant(of: find.byType(PicturePage), matching: find.byType(Scrollable)).first;
    Finder height(String mm) => find.textContaining('× $mm mm');
    expect(find.textContaining('n’a pas de filament'), findsNothing);
    expect(height('2,4'), findsOneWidget);
    await phone.scrollTo('L’une sur l’autre', within: page);
    await phone.tap('L’une sur l’autre');
    await phone.until(() => height('1,8').evaluate().isNotEmpty);
    await phone.scrollTo('Sans', within: page);
    await phone.tap('Sans');
    await phone.until(() => height('0,6').evaluate().isNotEmpty);

    // Nothing left to print.
    for (final n in ['1', '2', '3']) {
      final menu = find.byTooltip('Filament de la couleur $n');
      await phone.show(menu);
      if (find.descendant(of: menu, matching: find.text('Pas imprimée')).evaluate().isNotEmpty) continue;
      await phone.tap(menu);
      await phone.tap(find.text('Ne pas imprimer').last);
    }
    await phone.until(() => find.textContaining('Rien à imprimer').evaluate().isNotEmpty);
    expect(tester.widget<FilledButton>(find.ancestor(of: find.text('Poser sur le plateau'), matching: find.bySubtype<FilledButton>())).onPressed, isNull);
    await phone.back();
    expect(phone.studio.scene.objects, isEmpty);
    expect(Directory(phone.studio.folders.cache).listSync().where((f) => f.path.contains('picture-')), isEmpty);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a photo becomes a relief or a lithophane', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final file = await photo(tester);
    await open(phone, file);
    // With one filament, the light tells it best.
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Lithophanie')).selected, isTrue);
    await phone.shoot('203-picture-light');
    await phone.tap('Poser sur le plateau');
    await phone.until(() => phone.studio.scene.objects.length == 1);
    await phone.idle();
    expect(phone.studio.scene.objects.single.instances.single.size, [closeTo(104, .3), closeTo(3, .02), closeTo(70.7, .4)]);
    await phone.shoot('204-picture-light-on-plate');

    await open(phone, file);
    await phone.tap('En relief');
    await phone.shoot('205-picture-relief');
    await phone.tap('Poser sur le plateau');
    await phone.until(() => phone.studio.scene.objects.length == 2);
    await phone.idle();
    expect(phone.studio.scene.objects.last.instances.single.size[2], closeTo(3, .02));

    // In colours, it takes several filaments.
    await open(phone, file);
    await phone.tap('En couleurs');
    await phone.tap('En ajouter');
    await phone.until(() => find.textContaining('au moins deux').evaluate().isEmpty);
    await phone.shoot('206-picture-photo-colours');
    await phone.tap('Poser sur le plateau');
    await phone.until(() => phone.studio.scene.objects.length == 3);
    await phone.stop();
  }, skip: noEngine != false);

  testWidgets('a picture engraved in an object, and one that cannot be read', (tester) async {
    final phone = await Phone.ready(tester, folder);
    final studio = phone.studio;
    await phone.add('Cube');
    await phone.scrollTo('Texte, logo');
    await phone.tap('Texte, logo');
    phone.device.picked = [await logo(tester)];
    await phone.tap(find.byTooltip('Un logo ou une image'));
    await phone.until(() => studio.scene.objects.single.volumes.length == 2);
    await phone.idle();
    expect(find.text('Mon logo.png'), findsOneWidget);
    await phone.shoot('207-picture-on-object');
    await phone.back();

    final broken = '${folder.path}/broken.jpg';
    File(broken).writeAsStringSync('not a picture');
    phone.device.given.add((path: broken, name: 'broken.jpg'));
    await phone.until(() => find.textContaining('ne se lit pas').evaluate().isNotEmpty);
    expect(find.text('Poser sur le plateau'), findsNothing);
    await phone.back();

    // Without a name that tells what it is, as some apps share them.
    final file = await photo(tester);
    phone.device.given.add((path: file.path, name: '1000012345'));
    await phone.until(() => find.text('Poser sur le plateau').evaluate().isNotEmpty);
    await phone.stop();
  }, skip: noEngine != false);

  test('colours look alike or not', () {
    expect(colorGap(Colors.black, Colors.white), closeTo(100, .1));
    expect(colorGap(const Color(0xFFD01020), const Color(0xFFD21222)), lessThan(2));
    final filaments = [
      for (final c in const [Colors.black, Colors.white, Color(0xFFD2C5A3)]) FilamentSlot.of(preset: '', color: c),
    ];
    expect(
      [
        for (final c in const [Color(0xFF303030), Color(0xFFF0F0F0), Color(0xFFC8B890)]) closestFilament(c, filaments),
      ],
      [1, 2, 3],
    );
  });
}
