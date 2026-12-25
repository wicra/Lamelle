import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/state/studio.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('slicer'));
  tearDown(() => folder.deleteSync(recursive: true));

  test('small files are written one after the other, the last one stays', () async {
    final file = File('${folder.path}/app.json');
    await Future.wait([
      for (var i = 0; i < 40; i++) Studio.writeJson(file, {'n': i, 'text': 'x' * (400 - i)}),
    ]);
    expect(jsonDecode(file.readAsStringSync())['n'], 39);
    expect(folder.listSync().single.path, file.path);
  });

  test('one that cannot be written does not stop the next ones', () async {
    final lost = Studio.writeJson(File('${folder.path}/nowhere/a.json'), 1);
    final kept = Studio.writeJson(File('${folder.path}/b.json'), 2);
    await expectLater(lost, throwsA(isA<FileSystemException>()));
    await kept;
    expect(File('${folder.path}/b.json').readAsStringSync(), '2');
  });
}
