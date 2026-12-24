import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/main.dart';

void main() {
  testWidgets('import screen, then orientation can be optimised; slicing stays disabled', (tester) async {
    await tester.pumpWidget(const SlicerApp());
    expect(find.textContaining('Importer un modèle'), findsOneWidget);

    tester.view.physicalSize = const Size(1200, 6000);
    addTearDown(tester.view.reset);
    final model = LoadedModel.parse(('tshape.stl', File('test/fixtures/tshape.stl').readAsBytesSync()));
    await tester.pumpWidget(SlicerApp(key: UniqueKey(), initial: model));
    expect(find.textContaining('50.0 × 10.0 × 38.0 mm'), findsOneWidget);

    await tester.tap(find.text('Meilleure orientation'));
    await tester.pump();
    expect(find.textContaining('50.0 × 38.0 × 10.0 mm'), findsOneWidget);
    expect(find.textContaining('moteur reste à intégrer'), findsOneWidget);
    final slice = tester.widget<OutlinedButton>(find.byType(OutlinedButton));
    expect(slice.onPressed, isNull);
  });
}
