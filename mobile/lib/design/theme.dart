import 'package:flutter/material.dart';
import 'tokens.dart';

class UnlimitedTheme extends ThemeExtension<UnlimitedTheme> {
  final Palette palette;
  final bool glass;
  final bool reduceMotion;
  const UnlimitedTheme({required this.palette, required this.glass, required this.reduceMotion});

  Duration get motion => reduceMotion ? Duration.zero : const Duration(milliseconds: 220);

  @override
  UnlimitedTheme copyWith({Palette? palette, bool? glass, bool? reduceMotion}) =>
      UnlimitedTheme(palette: palette ?? this.palette, glass: glass ?? this.glass, reduceMotion: reduceMotion ?? this.reduceMotion);

  @override
  UnlimitedTheme lerp(UnlimitedTheme? other, double t) => t < 0.5 ? this : (other ?? this);
}

extension UnlimitedContext on BuildContext {
  UnlimitedTheme get u => Theme.of(this).extension<UnlimitedTheme>()!;
  Palette get palette => u.palette;
}

ThemeData buildTheme({required Brightness brightness, required bool highContrast, required bool reduceMotion}) {
  final p = highContrast
      ? (brightness == Brightness.dark ? Palette.highContrastDark : Palette.highContrastLight)
      : (brightness == Brightness.dark ? Palette.dark : Palette.light);
  final scheme = ColorScheme(
    brightness: brightness,
    primary: p.primary,
    onPrimary: p.onPrimary,
    secondary: p.accent,
    onSecondary: p.onPrimary,
    error: p.danger,
    onError: brightness == Brightness.dark ? Colors.black : Colors.white,
    surface: p.surface,
    onSurface: p.onSurface,
    onSurfaceVariant: p.muted,
    outline: p.outline,
    surfaceContainerHighest: p.surfaceHigh,
    surfaceContainerHigh: p.surfaceHigh,
    surfaceContainer: p.surfaceHigh,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: brightness);
  final text = base.textTheme.apply(bodyColor: p.onSurface, displayColor: p.onSurface).copyWith(
        displaySmall: base.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -1, color: p.onSurface),
        headlineMedium: base.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.6, color: p.onSurface),
        headlineSmall: base.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.4, color: p.onSurface),
        titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, color: p.onSurface),
        titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600, color: p.onSurface),
        bodyLarge: base.textTheme.bodyLarge?.copyWith(height: 1.45, color: p.onSurface),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.45, color: p.onSurface),
        bodySmall: base.textTheme.bodySmall?.copyWith(color: p.muted),
      );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.button));
  final focusSide = BorderSide(color: p.focus, width: 3);
  return base.copyWith(
    scaffoldBackgroundColor: p.background,
    textTheme: text,
    focusColor: p.focus.withValues(alpha: 0.24),
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    pageTransitionsTheme: reduceMotion
        ? const PageTransitionsTheme(builders: {
            TargetPlatform.android: _NoTransition(),
            TargetPlatform.iOS: _NoTransition(),
          })
        : base.pageTransitionsTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: p.background,
      foregroundColor: p.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(kMinTap, kPrimaryTap)),
        shape: WidgetStatePropertyAll(shape),
        textStyle: WidgetStatePropertyAll(text.titleMedium),
        side: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? focusSide : null),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(kMinTap, kPrimaryTap)),
        shape: WidgetStatePropertyAll(shape),
        foregroundColor: WidgetStatePropertyAll(p.onSurface),
        side: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? focusSide : BorderSide(color: p.outline)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(kMinTap, kMinTap)),
        foregroundColor: WidgetStatePropertyAll(p.primary),
        side: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? focusSide : null),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(minimumSize: const WidgetStatePropertyAll(Size(kMinTap, kMinTap))),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surfaceHigh,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.button), borderSide: BorderSide(color: p.outline)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.button), borderSide: BorderSide(color: p.outline)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.button), borderSide: focusSide),
      labelStyle: TextStyle(color: p.muted),
      hintStyle: TextStyle(color: p.muted),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: p.surfaceHigh,
      selectedColor: p.primary,
      labelStyle: TextStyle(color: p.onSurface),
      secondaryLabelStyle: TextStyle(color: p.onPrimary),
      checkmarkColor: p.onPrimary,
      side: BorderSide(color: p.outline),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.chip)),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 76,
      backgroundColor: p.surface.withValues(alpha: highContrast ? 1 : 0.82),
      indicatorColor: p.primary.withValues(alpha: brightness == Brightness.dark ? 0.32 : 0.16),
      labelTextStyle: WidgetStatePropertyAll(TextStyle(color: p.onSurface, fontWeight: FontWeight.w600, fontSize: 12)),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? p.primary : p.muted)),
    ),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: p.onSurface, contentTextStyle: TextStyle(color: p.surface)),
    dividerTheme: DividerThemeData(color: p.outline.withValues(alpha: 0.4)),
    extensions: [UnlimitedTheme(palette: p, glass: !highContrast, reduceMotion: reduceMotion)],
  );
}

class _NoTransition extends PageTransitionsBuilder {
  const _NoTransition();
  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> a, Animation<double> b, Widget child) => child;
}
