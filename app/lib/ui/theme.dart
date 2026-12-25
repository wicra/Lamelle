import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _accent = Color(0xFFFF8A3D);

/// Slate greys, and one orange kept for what matters: the next step, and what is selected.
ThemeData appTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final base = ColorScheme.fromSeed(seedColor: _accent, brightness: brightness, dynamicSchemeVariant: DynamicSchemeVariant.neutral);
  final scheme = base.copyWith(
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
  final label = ThemeData(brightness: brightness).textTheme.labelLarge!;
  Color? selected(Set<WidgetState> states, Color on, [Color? off]) => states.contains(WidgetState.selected) ? on : off;
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    ),
    dialogTheme: DialogThemeData(backgroundColor: scheme.surfaceContainerLow, surfaceTintColor: Colors.transparent),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: scheme.surfaceContainer,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.primary, width: 1.6),
      ),
    ),
    listTileTheme: ListTileThemeData(iconColor: scheme.onSurfaceVariant),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surfaceContainer,
      selectedColor: scheme.primaryContainer,
      secondaryLabelStyle: TextStyle(color: scheme.onPrimaryContainer),
      side: BorderSide.none,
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
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: label.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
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
