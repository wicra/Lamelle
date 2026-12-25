import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slicer_mobile/brand.dart';
import 'package:slicer_mobile/ui/logo.dart';

void main() {
  test('the logo and the name are the same everywhere', () {
    String read(String path) => File(path).readAsStringSync();
    List<String> shapes(String path, String attribute) => [for (final m in RegExp('$attribute="(M[^"]+)"').allMatches(read(path))) m[1]!];

    const icons = 'android/app/src/main/res/drawable';
    final here = [for (final (_, shape) in Logo.strands) shape];
    expect(shapes('../docs/logo.svg', ' d'), here);
    expect(shapes('$icons/ic_logo.xml', 'pathData'), here);
    expect(shapes('$icons/ic_logo_mono.xml', 'pathData'), here);
    final colors = [for (final (color, _) in Logo.strands) '#${color.toRadixString(16).substring(2).toUpperCase()}'];
    expect([for (final m in RegExp('fillColor="([^"]+)"').allMatches(read('$icons/ic_logo.xml'))) m[1]], colors);
    expect([for (final m in RegExp('<path [^>]*fill="([^"]+)"').allMatches(read('../docs/logo.svg'))) m[1]], colors);

    final manifest = [for (final m in RegExp('android:label="([^"]+)"').allMatches(read('android/app/src/main/AndroidManifest.xml'))) m[1]];
    expect(manifest.toSet(), {appName});
    expect(read('../README.md'), contains('# $appName\n'));
    expect(read('../.github/workflows/app.yml'), contains('"$appName-\$version.apk"'));
  });
}
