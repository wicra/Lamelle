import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/ui/about.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the page of the licences covers what is inside the engine', () async {
    registerEngineLicenses();
    final entries = await LicenseRegistry.licenses.toList();
    String textOf(String component) => [
      for (final entry in entries)
        if (entry.packages.contains(component))
          for (final paragraph in entry.paragraphs) paragraph.text,
    ].join('\n');
    expect(textOf('OpenCASCADE 7.6.0'), allOf(contains('GNU LESSER GENERAL PUBLIC LICENSE'), contains('exception')));
    expect(textOf('oneTBB 2021.5.0'), contains('Apache License'));
    // No text is forgotten.
    final index = jsonDecode(File('assets/licenses/index.json').readAsStringSync()) as Map<String, dynamic>;
    final named = {for (final texts in index.values) ...(texts as List).map((name) => '$name.txt')};
    expect(named, {
      for (final file in Directory('assets/licenses').listSync())
        if (file.path.endsWith('.txt')) file.uri.pathSegments.last,
    });
  });
}
