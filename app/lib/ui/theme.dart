import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _accent = Color(0xFFFF8A3D);

ThemeData appTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final base = ColorScheme.fromSeed(seedColor: _accent, brightness: brightness, dynamicSchemeVariant: DynamicSchemeVariant.neutral);
  final scheme = base.copyWith(
    primary: dark ? _accent : const Color(0xFFB64E00),
    onPrimary: dark ? const Color(0xFF241000) : Colors.white,
    surface: dark ? const Color(0xFF1B1E24) : const Color(0xFFFAFAFB),
    surfaceContainerLowest: dark ? const Color(0xFF121418) : Colors.white,
    surfaceContainerLow: dark ? const Color(0xFF20242B) : const Color(0xFFF3F4F6),
    surfaceContainer: dark ? const Color(0xFF262A32) : const Color(0xFFECEEF1),
    surfaceContainerHigh: dark ? const Color(0xFF2D323B) : const Color(0xFFE4E7EB),
    surfaceContainerHighest: dark ? const Color(0xFF363C46) : const Color(0xFFDBDFE4),
    onSurface: dark ? const Color(0xFFECEEF2) : const Color(0xFF1A1D22),
    onSurfaceVariant: dark ? const Color(0xFFA9B0BC) : const Color(0xFF555D69),
    outlineVariant: dark ? const Color(0xFF3A404B) : const Color(0xFFD0D5DB),
  );
  final label = ThemeData(brightness: brightness).textTheme.labelLarge!;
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
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: scheme.surfaceContainer,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      border: UnderlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
    ),
    listTileTheme: ListTileThemeData(iconColor: scheme.onSurfaceVariant),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: label.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
  );
}

/// For a filled button beside other controls.
ButtonStyle compactButton(BuildContext context) => FilledButton.styleFrom(
  minimumSize: const Size(0, 40),
  textStyle: Theme.of(context).textTheme.labelLarge!.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
);
