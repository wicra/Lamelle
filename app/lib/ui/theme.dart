import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/studio.dart';
import 'glass.dart';

const _accent = Color(0xFFFF8A3D);

/// Slate greys, and one orange kept for what matters: the next step, and what is selected.
ColorScheme _slate(bool dark) =>
    ColorScheme.fromSeed(
      seedColor: _accent,
      brightness: dark ? Brightness.dark : Brightness.light,
      dynamicSchemeVariant: DynamicSchemeVariant.neutral,
    ).copyWith(
      primary: dark ? _accent : const Color(0xFFB64E00),
      onPrimary: dark ? const Color(0xFF241000) : Colors.white,
      // Selected.
      primaryContainer: dark ? const Color(0xFF46301F) : const Color(0xFFFFE7D8),
      onPrimaryContainer: dark ? const Color(0xFFFFC29B) : const Color(0xFF7A3300),
      // Buttons beside the main one.
      secondaryContainer: dark ? const Color(0xFF353B46) : const Color(0xFFE1E5EA),
      onSecondaryContainer: dark ? const Color(0xFFECEEF2) : const Color(0xFF1A1D22),
      secondary: dark ? const Color(0xFFB4BCC9) : const Color(0xFF4C5563),
      tertiary: dark ? const Color(0xFF7FD1A6) : const Color(0xFF1B7A4B),
      tertiaryContainer: dark ? const Color(0xFF1E3B2D) : const Color(0xFFD8F1E3),
      onTertiaryContainer: dark ? const Color(0xFFB4E8CC) : const Color(0xFF0C4A2B),
      surface: dark ? const Color(0xFF1B1E24) : const Color(0xFFFAFAFB),
      surfaceContainerLowest: dark ? const Color(0xFF121418) : Colors.white,
      surfaceContainerLow: dark ? const Color(0xFF20242B) : const Color(0xFFF3F4F6),
      surfaceContainer: dark ? const Color(0xFF262A32) : const Color(0xFFECEEF1),
      surfaceContainerHigh: dark ? const Color(0xFF2D323B) : const Color(0xFFE4E7EB),
      surfaceContainerHighest: dark ? const Color(0xFF363C46) : const Color(0xFFDBDFE4),
      onSurface: dark ? const Color(0xFFECEEF2) : const Color(0xFF1A1D22),
      onSurfaceVariant: dark ? const Color(0xFFA9B0BC) : const Color(0xFF555D69),
      outline: dark ? const Color(0xFF6D7582) : const Color(0xFF7C8592),
      outlineVariant: dark ? const Color(0xFF3A404B) : const Color(0xFFD0D5DB),
    );

/// On glass and black metal, what is raised is a veil of light. Copper for what is selected.
final _black = ColorScheme.fromSeed(seedColor: _accent, brightness: Brightness.dark, dynamicSchemeVariant: DynamicSchemeVariant.neutral).copyWith(
  primary: const Color(0xFFFFAF78),
  onPrimary: const Color(0xFF16181B),
  primaryContainer: const Color(0x3DFF9147),
  onPrimaryContainer: const Color(0xFFFFE0C9),
  secondaryContainer: const Color(0x29FFFFFF),
  onSecondaryContainer: const Color(0xFFF6F7F9),
  secondary: const Color(0xFFC9CED7),
  tertiary: const Color(0xFF8FE3B8),
  tertiaryContainer: const Color(0x3D49D08D),
  onTertiaryContainer: const Color(0xFFC5F5DB),
  error: const Color(0xFFFFB4AB),
  errorContainer: const Color(0x66C7423A),
  onErrorContainer: const Color(0xFFFFDAD6),
  surface: const Color(0xFF0B0C0E),
  surfaceContainerLowest: const Color(0x66000000),
  surfaceContainerLow: const Color(0x0FFFFFFF),
  surfaceContainer: const Color(0x17FFFFFF),
  surfaceContainerHigh: const Color(0x21FFFFFF),
  surfaceContainerHighest: const Color(0x33FFFFFF),
  onSurface: const Color(0xFFF6F7F9),
  onSurfaceVariant: const Color(0xFFCFD4DD),
  outline: const Color(0xFF8B929E),
  outlineVariant: const Color(0x30FFFFFF),
);

/// The bars of the phone, which the pages go under.
SystemUiOverlayStyle _bars(bool dark) => (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
  statusBarColor: Colors.transparent,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarDividerColor: Colors.transparent,
  systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
);

final _themes = <ThemeChoice, ThemeData>{};

/// Always the same one for a look: Flutter takes another as a change, and would draw the whole screen again for a fifth of a second.
ThemeData appTheme(ThemeChoice look) => _themes[look] ??= _theme(look);

ThemeData _theme(ThemeChoice look) {
  final glass = look == ThemeChoice.glass, dark = look != ThemeChoice.light;
  final brightness = dark ? Brightness.dark : Brightness.light;
  final scheme = glass ? _black : _slate(dark);
  // Menus and dialogs are not of glass: their edge parts them from what is behind.
  final raised = glass ? const Color(0xFF191B1F) : scheme.surfaceContainerLow;
  final rim = glass ? const BorderSide(color: Color(0x33FFFFFF)) : BorderSide.none;
  final label = ThemeData(brightness: brightness).textTheme.labelLarge!;
  Color? selected(Set<WidgetState> states, Color on, [Color? off]) => states.contains(WidgetState.selected) ? on : off;
  return ThemeData(
    colorScheme: scheme,
    extensions: [if (glass) const BlackGlass()],
    scaffoldBackgroundColor: glass ? Colors.transparent : scheme.surface,
    canvasColor: glass ? raised : null,
    pageTransitionsTheme: glass
        ? PageTransitionsTheme(builders: {for (final page in const PageTransitionsTheme().builders.entries) page.key: BlackMetalPages(page.value)})
        : null,
    appBarTheme: AppBarTheme(
      backgroundColor: glass ? Colors.transparent : scheme.surface,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: _bars(dark),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28), side: rim),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: rim),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    // Lists go under it.
    floatingActionButtonTheme: glass ? const FloatingActionButtonThemeData(backgroundColor: Color(0xFFDFE2E7), foregroundColor: Color(0xFF16181B)) : null,
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: rim),
      backgroundColor: glass ? const Color(0xFF26292F) : null,
      contentTextStyle: glass ? TextStyle(color: scheme.onSurface) : null,
      actionTextColor: glass ? scheme.primary : null,
      closeIconColor: glass ? scheme.onSurface : null,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: scheme.surfaceContainer,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      border: const FieldBorder(borderSide: BorderSide.none),
      focusedBorder: FieldBorder(borderSide: BorderSide(color: scheme.primary, width: 1.6)),
    ),
    listTileTheme: ListTileThemeData(iconColor: scheme.onSurfaceVariant),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surfaceContainer,
      selectedColor: scheme.primaryContainer,
      secondaryLabelStyle: TextStyle(color: scheme.onPrimaryContainer),
      side: glass ? const BorderSide(color: Color(0x1FFFFFFF)) : BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((s) => selected(s, scheme.primaryContainer)),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? null : selected(s, scheme.onPrimaryContainer, scheme.onSurface),
        ),
        side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
      ),
    ),
    sliderTheme: SliderThemeData(
      inactiveTrackColor: scheme.surfaceContainerHighest,
      activeTickMarkColor: Colors.transparent,
      inactiveTickMarkColor: Colors.transparent,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(linearTrackColor: scheme.surfaceContainerHighest),
    switchTheme: SwitchThemeData(trackOutlineColor: WidgetStateProperty.resolveWith((s) => selected(s, Colors.transparent, scheme.outline))),
    filledButtonTheme: FilledButtonThemeData(
      style:
          FilledButton.styleFrom(
            minimumSize: const Size(48, 50),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            textStyle: label.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
          ).copyWith(
            backgroundBuilder: glass ? (_, states, child) => PolishedSteel(pressed: states.contains(WidgetState.pressed), child: child!) : null,
          ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    ),
  );
}

/// For a filled button beside other controls.
ButtonStyle compactButton(BuildContext context) => FilledButton.styleFrom(
  minimumSize: const Size(0, 44),
  padding: const EdgeInsets.symmetric(horizontal: 14),
  textStyle: Theme.of(context).textTheme.labelLarge!.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
);

/// All around a field, whose name stays inside rather than across the line.
class FieldBorder extends OutlineInputBorder {
  const FieldBorder({super.borderSide, super.borderRadius = const BorderRadius.all(Radius.circular(12))});

  @override
  bool get isOutline => false;

  @override
  FieldBorder copyWith({BorderSide? borderSide, BorderRadius? borderRadius, double? gapPadding}) =>
      FieldBorder(borderSide: borderSide ?? this.borderSide, borderRadius: borderRadius ?? this.borderRadius);

  @override
  FieldBorder scale(double t) => FieldBorder(borderSide: borderSide.scale(t), borderRadius: borderRadius * t);

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => a is FieldBorder ? _between(a, this, t) : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) => b is FieldBorder ? _between(this, b, t) : super.lerpTo(b, t);

  static FieldBorder _between(FieldBorder a, FieldBorder b, double t) =>
      FieldBorder(borderSide: BorderSide.lerp(a.borderSide, b.borderSide, t), borderRadius: BorderRadius.lerp(a.borderRadius, b.borderRadius, t)!);

  /// Without the gap that would let the name through.
  @override
  void paint(Canvas canvas, Rect rect, {double? gapStart, double gapExtent = 0, double gapPercentage = 0, TextDirection? textDirection}) =>
      super.paint(canvas, rect, textDirection: textDirection);
}
