import 'package:flutter/material.dart';

/// Monochrome design tokens modelled on CapCut's layout (our own branding):
/// light (white) for Home / Library / Me, dark for the editor and export flow.
///
/// [AppColors] = dark editor palette (used directly by editor widgets).
abstract final class AppColors {
  static const bg = Color(0xFF101010);
  static const previewBg = Color(0xFF000000);
  static const surface = Color(0xFF1A1A1A);
  static const surfaceRaised = Color(0xFF262626);
  static const divider = Color(0xFF2E2E2E);
  static const primary = Color(0xFFFFFFFF);
  static const onPrimary = Color(0xFF000000);
  static const textPrimary = Color(0xFFFFFFFF);
  static const textSecondary = Color(0xFF8E8E93);
  static const error = Color(0xFFFF453A);
}

/// Light palette for the Home / Library / Me tabs.
abstract final class LightColors {
  static const bg = Color(0xFFFFFFFF);
  static const surface = Color(0xFFF4F4F5);
  static const surfaceRaised = Color(0xFFEBEBED);
  static const divider = Color(0xFFE2E2E4);
  static const primary = Color(0xFF000000);
  static const onPrimary = Color(0xFFFFFFFF);
  static const textPrimary = Color(0xFF000000);
  static const textSecondary = Color(0xFF8A8A8E);
  static const disabled = Color(0xFFC4C4C7);
}

abstract final class AppRadius {
  static const button = 12.0;
  static const card = 16.0;
  static const sheet = 24.0;
}

abstract final class AppSpace {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  static const sheetPadding = 20.0;
}

abstract final class AppMotion {
  static const fast = Duration(milliseconds: 150);
  static const normal = Duration(milliseconds: 220);

  static Duration of(BuildContext context, Duration d) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false ? Duration.zero : d;
}

TextTheme _text(Color primary, Color secondary) => TextTheme(
      headlineMedium: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: primary, height: 1.2),
      titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: primary),
      titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: primary),
      bodyLarge: TextStyle(fontSize: 16, color: primary),
      bodyMedium: TextStyle(fontSize: 14, color: primary),
      bodySmall: TextStyle(fontSize: 12, color: secondary),
      labelLarge: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      labelMedium: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      labelSmall: TextStyle(fontSize: 12, color: secondary),
    );

ThemeData _build({
  required Brightness brightness,
  required Color bg,
  required Color surface,
  required Color raised,
  required Color divider,
  required Color primary,
  required Color onPrimary,
  required Color textPrimary,
  required Color textSecondary,
}) {
  final scheme = ColorScheme(
    brightness: brightness,
    primary: primary,
    onPrimary: onPrimary,
    secondary: textSecondary,
    onSecondary: onPrimary,
    surface: surface,
    onSurface: textPrimary,
    surfaceContainerHighest: raised,
    outline: divider,
    outlineVariant: divider,
    error: AppColors.error,
    onError: Colors.white,
  );
  final text = _text(textPrimary, textSecondary);
  final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.button));
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    canvasColor: bg,
    textTheme: text,
    dividerColor: divider,
    dividerTheme: DividerThemeData(color: divider, thickness: 1, space: 1),
    iconTheme: IconThemeData(color: textPrimary),
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: primary,
        foregroundColor: onPrimary,
        disabledBackgroundColor: raised,
        disabledForegroundColor: textSecondary,
        minimumSize: const Size(48, 48),
        shape: buttonShape,
        textStyle: text.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: textPrimary,
        side: BorderSide(color: divider),
        minimumSize: const Size(48, 48),
        shape: buttonShape,
        textStyle: text.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: textPrimary, minimumSize: const Size(48, 48)),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: textPrimary),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: primary,
      inactiveTrackColor: divider,
      thumbColor: brightness == Brightness.dark ? Colors.white : Colors.black,
      overlayColor: primary.withOpacity(0.12),
      valueIndicatorColor: raised,
      valueIndicatorTextStyle: TextStyle(color: textPrimary),
      activeTickMarkColor: Colors.transparent,
      inactiveTickMarkColor: Colors.transparent,
      trackHeight: 3,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? onPrimary : Colors.white),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? primary : raised),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: surface,
      showDragHandle: true,
      dragHandleColor: divider,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet))),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: raised,
      selectedColor: primary,
      disabledColor: surface,
      labelStyle: text.labelMedium?.copyWith(color: textPrimary),
      secondaryLabelStyle: text.labelMedium?.copyWith(color: onPrimary),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.button)),
      showCheckmark: false,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? primary : raised),
        foregroundColor:
            WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? onPrimary : textPrimary),
        side: WidgetStateProperty.all(BorderSide.none),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: bg,
      indicatorColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      height: 64,
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
            fontSize: 12,
            fontWeight: s.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w400,
            color: s.contains(WidgetState.selected) ? textPrimary : textSecondary,
          )),
      iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(color: s.contains(WidgetState.selected) ? textPrimary : textSecondary, size: 26)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: brightness == Brightness.dark ? AppColors.surfaceRaised : const Color(0xFF1C1C1E),
      contentTextStyle: const TextStyle(color: Colors.white),
      actionTextColor: Colors.white,
      behavior: SnackBarBehavior.floating,
    ),
    dialogTheme: DialogTheme(
      backgroundColor: surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.card)),
    ),
    radioTheme: RadioThemeData(fillColor: WidgetStateProperty.all(textPrimary)),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: primary),
  );
}

/// Dark editor / export theme.
ThemeData buildAppTheme() => _build(
      brightness: Brightness.dark,
      bg: AppColors.bg,
      surface: AppColors.surface,
      raised: AppColors.surfaceRaised,
      divider: AppColors.divider,
      primary: AppColors.primary,
      onPrimary: AppColors.onPrimary,
      textPrimary: AppColors.textPrimary,
      textSecondary: AppColors.textSecondary,
    );

/// Light Home / Library / Me theme.
ThemeData buildLightTheme() => _build(
      brightness: Brightness.light,
      bg: LightColors.bg,
      surface: LightColors.surface,
      raised: LightColors.surfaceRaised,
      divider: LightColors.divider,
      primary: LightColors.primary,
      onPrimary: LightColors.onPrimary,
      textPrimary: LightColors.textPrimary,
      textSecondary: LightColors.textSecondary,
    );
