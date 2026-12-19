import 'package:flutter/material.dart';

/// Design tokens UNLIMITED.
/// Toutes les paires texte/fond ont été contrôlées par script (voir ACCESSIBILITY.md,
/// `tool/contrast_check.dart`) : ratio ≥ 4,5:1 pour le texte courant.
class Palette {
  final Color background;
  final Color surface;
  final Color surfaceHigh;
  final Color onSurface;
  final Color muted;
  final Color primary;
  final Color onPrimary;
  final Color accent;
  final Color outline;
  final Color verified;
  final Color declared;
  final Color unknown;
  final Color danger;
  final Color focus;

  const Palette({
    required this.background,
    required this.surface,
    required this.surfaceHigh,
    required this.onSurface,
    required this.muted,
    required this.primary,
    required this.onPrimary,
    required this.accent,
    required this.outline,
    required this.verified,
    required this.declared,
    required this.unknown,
    required this.danger,
    required this.focus,
  });

  static const light = Palette(
    background: Color(0xFFF6F5FA),
    surface: Color(0xFFFFFFFF),
    surfaceHigh: Color(0xFFEDEBF5),
    onSurface: Color(0xFF14131A),
    muted: Color(0xFF52505F),
    primary: Color(0xFF5132E6),
    onPrimary: Color(0xFFFFFFFF),
    accent: Color(0xFFC2185B),
    outline: Color(0xFF8C8A9B),
    verified: Color(0xFF1B6E45),
    declared: Color(0xFF8A4B00),
    unknown: Color(0xFF55546A),
    danger: Color(0xFFB3261E),
    focus: Color(0xFF0B57D0),
  );

  static const dark = Palette(
    background: Color(0xFF0B0B12),
    surface: Color(0xFF17161F),
    surfaceHigh: Color(0xFF23222E),
    onSurface: Color(0xFFF3F2F8),
    muted: Color(0xFFB6B4C6),
    primary: Color(0xFFA494FF),
    onPrimary: Color(0xFF14131A),
    accent: Color(0xFFFF8FB8),
    outline: Color(0xFF7D7B8E),
    verified: Color(0xFF6FDBA6),
    declared: Color(0xFFF5C46A),
    unknown: Color(0xFFB3B2C2),
    danger: Color(0xFFFF8A80),
    focus: Color(0xFF8AB4F8),
  );

  /// Variante contraste élevé : fonds unis, texte pur.
  static const highContrastLight = Palette(
    background: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    surfaceHigh: Color(0xFFF0F0F0),
    onSurface: Color(0xFF000000),
    muted: Color(0xFF2B2B2B),
    primary: Color(0xFF3A1FCC),
    onPrimary: Color(0xFFFFFFFF),
    accent: Color(0xFF8E0038),
    outline: Color(0xFF000000),
    verified: Color(0xFF0B4D2C),
    declared: Color(0xFF5C3200),
    unknown: Color(0xFF2B2B2B),
    danger: Color(0xFF8C1D18),
    focus: Color(0xFF0033CC),
  );

  static const highContrastDark = Palette(
    background: Color(0xFF000000),
    surface: Color(0xFF000000),
    surfaceHigh: Color(0xFF1A1A1A),
    onSurface: Color(0xFFFFFFFF),
    muted: Color(0xFFE0E0E0),
    primary: Color(0xFFC9C0FF),
    onPrimary: Color(0xFF000000),
    accent: Color(0xFFFFB3D0),
    outline: Color(0xFFFFFFFF),
    verified: Color(0xFF9CF0C6),
    declared: Color(0xFFFFDB8F),
    unknown: Color(0xFFE0E0E0),
    danger: Color(0xFFFFB4AB),
    focus: Color(0xFFFFFF00),
  );
}

class Space {
  static const xs = 4.0;
  static const s = 8.0;
  static const m = 16.0;
  static const l = 24.0;
  static const xl = 32.0;
}

class Radii {
  static const card = 24.0;
  static const chip = 14.0;
  static const button = 18.0;
}

/// Zone tactile minimale : 48 dp (Android) / 44 pt (iOS). On vise 56 pour les actions principales.
const double kMinTap = 48;
const double kPrimaryTap = 56;
