import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/printers.dart';
import 'package:slicer_mobile/state/settings.dart';
import 'package:slicer_mobile/state/guide.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/about.dart';
import 'package:slicer_mobile/ui/add_sheet.dart';
import 'package:slicer_mobile/ui/advisor_sheet.dart';
import 'package:slicer_mobile/ui/discover.dart';
import 'package:slicer_mobile/ui/filaments_view.dart';
import 'package:slicer_mobile/ui/guide_card.dart';
import 'package:slicer_mobile/ui/home.dart';
import 'package:slicer_mobile/ui/look_sheet.dart';
import 'package:slicer_mobile/ui/object_tools.dart';
import 'package:slicer_mobile/ui/objects_sheet.dart';
import 'package:slicer_mobile/ui/parts_bar.dart';
import 'package:slicer_mobile/ui/plates_sheet.dart';
import 'package:slicer_mobile/ui/print_sheet.dart';
import 'package:slicer_mobile/ui/printer_sheet.dart';
import 'package:slicer_mobile/ui/printers_view.dart';
import 'package:slicer_mobile/ui/profiles_view.dart';
import 'package:slicer_mobile/ui/projects_view.dart';
import 'package:slicer_mobile/ui/purge_page.dart';
import 'package:slicer_mobile/ui/report_sheet.dart';
import 'package:slicer_mobile/ui/settings_view.dart';
import 'package:slicer_mobile/ui/shape_sheets.dart';
import 'package:slicer_mobile/ui/widgets.dart';

import '../support.dart';
import '../visit.dart';

/// Every page and every sheet that no other test looks at on each kind of screen, to its end, with the keyboard in its fields.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;

  setUp(() => folder = Directory.systemTemp.createTempSync('tour'));
  tearDown(() => folder.deleteSync(recursive: true));

  BuildContext home(Phone phone) => phone.tester.element(find.byType(HomePage));

  Future<void> page(Phone phone, Visit visit, String name, Widget page) async {
    openPage<void>(home(phone), page).ignore();
    await phone.idle();
    await visit.pages(name);
    await phone.back();
    expect(ModalRoute.isCurrentOf(home(phone)), isTrue, reason: name);
  }

  Future<void> sheet(Phone phone, Visit visit, String name, Widget sheet, {double height = .8}) async {
    openSheet<void>(home(phone), sheet, height: height).ignore();
    await phone.idle();
    await visit.pages(name);
    await phone.back();
  }

  onEveryScreen('menu', () => folder, (phone, visit) async {
    await page(phone, visit, 'discover', const DiscoverPage());
    await page(phone, visit, 'about', const AboutPage());
    await sheet(phone, visit, 'report', const ReportSheet(), height: .85);
    await sheet(phone, visit, 'look', const LookSheet());
    await phone.add('Cube');
    await phone.studio.saveProject('Un projet au nom assez long pour un petit téléphone');
    await page(phone, visit, 'projects', const ProjectsPage());
    await page(phone, visit, 'profiles', const ProfilesPage());
    await sheet(phone, visit, 'add', const AddSheet());
    await sheet(phone, visit, 'objects', const ObjectsSheet());
    await phone.studio.select({});
    await phone.idle();
    await phone.add('Cylindre');
    await phone.studio.edit('duplicate', {
      'instances': [phone.studio.scene.objects.last.instances.single.id],
      'copies': 2,
    });
    await sheet(phone, visit, 'objects-many', const ObjectsSheet());
  });

  onEveryScreen('printers', () => folder, (phone, visit) async {
    await sheet(phone, visit, 'choice', const PrinterSheet(), height: .75);
    await sheet(phone, visit, 'offer', const LinkOffer());
    for (final kind in PrinterKind.values) {
      await page(phone, visit, 'add-${kind.name}', AddPrinterPage(kind: kind));
    }
    // Nobody answers there.
    await phone.studio.savePrinters([
      const SavedPrinter(kind: PrinterKind.centauri2, name: 'L’imprimante du garage', host: '127.0.0.1', code: 'secret', serial: 'SN1'),
      const SavedPrinter(kind: PrinterKind.klipper, name: 'Neptune', host: '127.0.0.1:9'),
    ]);
    await page(phone, visit, 'saved', const PrintersPage());
    await page(phone, visit, 'machine', const MachinePage());
    await phone.add('Cube');
    await phone.studio.select({});
    await phone.studio.slice();
    await phone.idle();
    await sheet(phone, visit, 'print', const PrintSheet(), height: .88);
  });

  onEveryScreen('settings', () => folder, (phone, visit) async {
    Future<void> tabs(String name) async {
      // Those out of sight are only made when the line slides.
      final seen = <String>{};
      // A tablet has the same tabs beside its plate.
      final view = find.byType(SettingsView).last;
      String? next() => phone.tester
          .widgetList<ChoiceChip>(find.descendant(of: view, matching: find.byType(ChoiceChip)))
          .map((c) => (c.label as Text).data!)
          .where((t) => !seen.contains(t))
          .firstOrNull;
      for (var title = next(); title != null; title = next()) {
        seen.add(title);
        final chip = find.descendant(of: view, matching: find.widgetWithText(ChoiceChip, title));
        await phone.show(chip);
        await phone.tap(chip);
        await visit.pages('$name-${seen.length}');
      }
      expect(seen.length, greaterThan(2));
    }

    openSheet<void>(home(phone), SettingsHost(create: (s) => SettingsModel(s, 'print')), height: .88).ignore();
    await phone.idle();
    await tabs('print');
    await phone.back();
    openPage<void>(home(phone), const FilamentSettingsPage(slot: 0)).ignore();
    await phone.idle();
    await tabs('filament');
    await phone.back();
  });

  onEveryScreen('filaments', () => folder, (phone, visit) async {
    final studio = phone.studio;
    await sheet(phone, visit, 'one', const FilamentSheet(slot: 0));
    await page(phone, visit, 'presets', FilamentPresets(current: studio.presets.filaments.first.preset));
    await studio.addFilament();
    await phone.idle();
    await page(phone, visit, 'purge', const PurgePage());
    await sheet(phone, visit, 'plate', PlateSettings(id: studio.scene.plates.first.id));
    // The plates, one of them being renamed: the sheet stays below, with the keyboard.
    await phone.add('Cube');
    await studio.select({});
    await studio.plates.add();
    openPlates(home(phone)).ignore();
    await phone.idle();
    await visit.pages('plates');
    await phone.tester.tap(find.byTooltip('Actions sur Plateau 1'));
    await phone.wait();
    await phone.tap('Renommer');
    await phone.write(find.byType(TextField).last, 'Avant', done: false);
    await visit.check('plates-renamed');
    await phone.back();
    await phone.back();
    await phone.back();
  });

  onEveryScreen('tools', () => folder, (phone, visit) async {
    final studio = phone.studio;
    await phone.add('Cube');
    for (final tool in [Tool.move, Tool.rotate, Tool.scale, Tool.flat, Tool.copy, Tool.cut, Tool.heights, Tool.ears, Tool.measure]) {
      await studio.setTool(tool);
      await phone.idle();
      await visit.pages(tool.name);
      if (tool != Tool.move && tool != Tool.rotate) continue;
      await phone.tap(tool == Tool.move ? 'Position exacte' : 'Angle exact');
      await visit.pages('${tool.name}-exact');
      await phone.tap('Masquer');
    }
  });

  onEveryScreen('guide', () => folder, (phone, visit) async {
    final studio = phone.studio;
    await ColorGuide.start(studio);
    for (var at = 0; studio.guide != null; at++) {
      await phone.until(() => studio.guide?.at == at && !studio.guide!.acting && !studio.busy, seconds: 60);
      if (studio.guide!.step.spot == Spot.slice) await phone.until(() => studio.selection.isEmpty);
      await visit.pages('step-$at');
      // Its button is in sight on the smallest of them.
      await phone.scrollTo(studio.guide!.step.action, by: -60);
      await phone.tap(find.descendant(of: find.byType(GuideCard), matching: find.byType(TextButton)));
    }
    expect(studio.stage, Stage.assembly);
  });

  onEveryScreen('object', () => folder, (phone, visit) async {
    final studio = phone.studio;
    await phone.add('Cube');
    await phone.scrollTo('Plus', by: 60);
    await phone.tap('Plus');
    await visit.pages('more');
    await phone.back();
    final object = studio.scene.objects.single;
    await page(phone, visit, 'settings', ObjectPage(object: object.id));
    await sheet(phone, visit, 'parts', AddPartSheet(object: object.id));
    await sheet(phone, visit, 'simplify', SimplifySheet(target: studio.targetObjects, triangles: 12));
    await sheet(phone, visit, 'units', UnitSheet(objects: [object]));
    await sheet(phone, visit, 'advisor', const AdvisorSheet(), height: .88);
  });
}
