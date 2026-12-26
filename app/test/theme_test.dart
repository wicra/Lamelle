import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slicer_mobile/state/studio.dart';
import 'package:slicer_mobile/ui/glass.dart';
import 'package:slicer_mobile/ui/theme.dart';
import 'package:slicer_mobile/ui/widgets.dart';

void main() {
  test('a look has one theme: another one, even alike, would have the whole screen drawn again', () {
    for (final look in ThemeChoice.values) {
      expect(identical(appTheme(look), appTheme(look)), isTrue);
    }
  });

  test('every text can be read on what is behind it', () {
    double contrast(Color a, Color b) {
      final lights = [a.computeLuminance() + .05, b.computeLuminance() + .05]..sort();
      return lights[1] / lights[0];
    }

    for (final look in [ThemeChoice.light, ThemeChoice.dark]) {
      final c = appTheme(look).colorScheme;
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
        expect(contrast(ink, paper), greaterThanOrEqualTo(4.5), reason: '$name, ${look.name}');
      }
    }
  });

  test('so can they on glass, even before a white object', () {
    double contrast(Color a, Color b) {
      final lights = [a.computeLuminance() + .05, b.computeLuminance() + .05]..sort();
      return lights[1] / lights[0];
    }

    final c = appTheme(ThemeChoice.glass).colorScheme;
    Color through(double smoke, Color sheen) => Color.alphaBlend(sheen, Color.lerp(Colors.black, Colors.white, BlackGlass.light * (1 - smoke))!);
    for (final (where, glass) in [
      ('in the light of a panel', through(BlackGlass.smoke, BlackGlass.sheen.first)),
      ('on a panel', through(BlackGlass.smoke, BlackGlass.sheen[1])),
      ('on a sheet', through(BlackGlass.deepSmoke, BlackGlass.sheen.first)),
      ('on a page', const Color(0xFF26282C)),
    ]) {
      for (final (name, ink, paper) in [
        ('text', c.onSurface, glass),
        ('quiet text', c.onSurfaceVariant, glass),
        ('link', c.primary, glass),
        ('fault', c.error, glass),
        ('chosen', c.onPrimaryContainer, Color.alphaBlend(c.primaryContainer, glass)),
        ('button', c.onSecondaryContainer, Color.alphaBlend(c.secondaryContainer, glass)),
        if (where != 'in the light of a panel') ('quiet text in a field', c.onSurfaceVariant, Color.alphaBlend(c.surfaceContainer, glass)),
      ]) {
        expect(contrast(ink, paper), greaterThanOrEqualTo(4.5), reason: '$name $where');
      }
    }
    for (final steel in PolishedSteel.colors) {
      expect(contrast(c.onPrimary, steel), greaterThanOrEqualTo(7));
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
