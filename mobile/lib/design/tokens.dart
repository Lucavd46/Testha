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

  static const horizon = Palette(
    background: Color(0xFFFFF8F0),
    surface: Color(0xFFFFFFFF),
    surfaceHigh: Color(0xFFF9EDE4),
    onSurface: Color(0xFF102747),
    muted: Color(0xFF4D586B),
    primary: Color(0xFF97341F),
    onPrimary: Color(0xFFFFFFFF),
    accent: Color(0xFF12557A),
    outline: Color(0xFF796C6B),
    verified: Color(0xFF086045),
    declared: Color(0xFF774000),
    unknown: Color(0xFF544F63),
    danger: Color(0xFFA01C24),
    focus: Color(0xFF0057A3),
  );

  static const heure = Palette(
    background: Color(0xFF1B2052),
    surface: Color(0xFF282B62),
    surfaceHigh: Color(0xFF35376A),
    onSurface: Color(0xFFFFF6E8),
    muted: Color(0xFFE0DBF5),
    primary: Color(0xFFFFA38B),
    onPrimary: Color(0xFF231D43),
    accent: Color(0xFFB5DFFF),
    outline: Color(0xFFA7A9CE),
    verified: Color(0xFF8BEACD),
    declared: Color(0xFFFFD594),
    unknown: Color(0xFFDFD6FC),
    danger: Color(0xFFFFA7AD),
    focus: Color(0xFFFFDF90),
  );

  static const calme = Palette(
    background: Color(0xFFFAF7F1),
    surface: Color(0xFFFFFFFF),
    surfaceHigh: Color(0xFFF2EEE8),
    onSurface: Color(0xFF191817),
    muted: Color(0xFF484441),
    primary: Color(0xFF191817),
    onPrimary: Color(0xFFFFFFFF),
    accent: Color(0xFF9B321A),
    outline: Color(0xFF6F6A66),
    verified: Color(0xFF234F40),
    declared: Color(0xFF6B3800),
    unknown: Color(0xFF494542),
    danger: Color(0xFF982510),
    focus: Color(0xFF99311B),
  );

  /// Identité « Horizon » : bleu pétrole et lagon.
  /// Moins de contours : la hiérarchie vient des surfaces tonales et de l'ombre douce.
  static const light = Palette(
    background: Color(0xFFF4F8F8),
    surface: Color(0xFFFFFFFF),
    surfaceHigh: Color(0xFFE4EFEF),
    onSurface: Color(0xFF10252F),
    muted: Color(0xFF455964),
    primary: Color(0xFF174C64),
    onPrimary: Color(0xFFFFFFFF),
    accent: Color(0xFF09665B),
    outline: Color(0xFF85829A),
    verified: Color(0xFF1B6E45),
    declared: Color(0xFF8A4B00),
    unknown: Color(0xFF55546A),
    danger: Color(0xFFB3261E),
    focus: Color(0xFF0B57D0),
  );

  /// Mode sombre soigné : encre bleutée (pas de noir pur), surfaces étagées, couleurs désaturées.
  static const dark = Palette(
    background: Color(0xFF08171E),
    surface: Color(0xFF10242D),
    surfaceHigh: Color(0xFF19323D),
    onSurface: Color(0xFFF3F2F8),
    muted: Color(0xFFB6B3C8),
    primary: Color(0xFF94D8F4),
    onPrimary: Color(0xFF08232F),
    accent: Color(0xFF5FD8C6),
    outline: Color(0xFF7D7A90),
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
    accent: Color(0xFF004D45),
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
    accent: Color(0xFF8FF5E4),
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
  static const card = 22.0;
  static const chip = 12.0;
  static const button = 16.0;
  static const sheet = 28.0;
}

/// Zone tactile minimale : 48 dp (Android) / 44 pt (iOS). On vise 56 pour les actions principales.
const double kMinTap = 48;
const double kPrimaryTap = 56;

/// Main qui tient le téléphone : l'action principale se place de son côté.
enum Hand {
  none,
  left,
  right;

  static Hand parse(String? v) => Hand.values.where((h) => h.name == v).firstOrNull ?? Hand.none;
}
