import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/ui/theme.dart';
import 'package:slicer_mobile/ui/widgets.dart';

void main() {
  test('every text can be read on what is behind it', () {
    double contrast(Color a, Color b) {
      final lights = [a.computeLuminance() + .05, b.computeLuminance() + .05]..sort();
      return lights[1] / lights[0];
    }

    for (final brightness in Brightness.values) {
      final c = appTheme(brightness).colorScheme;
      for (final (name, ink, paper) in [
        ('text', c.onSurface, c.surface),
        ('text in a field', c.onSurface, c.surfaceContainer),
        ('quiet text', c.onSurfaceVariant, c.surface),
        ('quiet text in a field', c.onSurfaceVariant, c.surfaceContainer),
        ('link', c.primary, c.surface),
        ('main button', c.onPrimary, c.primary),
        ('chosen', c.onPrimaryContainer, c.primaryContainer),
        ('button', c.onSecondaryContainer, c.secondaryContainer),
        ('fault', c.error, c.surface),
      ]) {
        expect(contrast(ink, paper), greaterThanOrEqualTo(4.5), reason: '$name, ${brightness.name}');
      }
    }
  });

  test('says when a print ends', () {
    final now = DateTime(2026, 1, 23, 22, 10);
    String end(int hours, [int minutes = 0]) => formatEnd(
      Duration(hours: hours, minutes: minutes),
      now: now,
    ).replaceAll('\u00A0', ' ');
    expect(end(1, 5), '23 h 15');
    expect(end(8), 'demain à 6 h 10');
    expect(end(40), 'dimanche à 14 h 10');
    expect(end(24 * 9), 'le 1/02');
  });
}
