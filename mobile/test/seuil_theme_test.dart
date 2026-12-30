import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/design/seuil_components.dart';
import 'package:unlimited/design/theme.dart';
import 'package:unlimited/design/tokens.dart';

double contrast(Color a, Color b) {
  final x = a.computeLuminance() + .05;
  final y = b.computeLuminance() + .05;
  return x > y ? x / y : y / x;
}

void main() {
  test('SEUIL • contraste AA sur chaque surface et bouton', () {
    for (final p in [Palette.horizon, Palette.heure, Palette.calme]) {
      for (final bg in [p.background, p.surface, p.surfaceHigh]) {
        for (final fg in [p.onSurface, p.muted, p.primary, p.accent, p.verified, p.declared, p.unknown, p.danger, p.focus]) {
          expect(contrast(fg, bg), greaterThanOrEqualTo(4.5), reason: '$fg sur $bg');
        }
        expect(contrast(p.outline, bg), greaterThanOrEqualTo(3));
      }
      expect(contrast(p.primary, p.onPrimary), greaterThanOrEqualTo(4.5));
      expect(contrast(p.accent, p.onPrimary), greaterThanOrEqualTo(4.5));
    }
    expect(contrast(ink, coral), greaterThanOrEqualTo(4.5));
  });

  test('SEUIL • le contraste renforcé prime et les deux polices sont configurées', () {
    for (final b in Brightness.values) {
      final theme = buildTheme(brightness: b, highContrast: true, reduceMotion: true, simplified: true, seuil: true);
      final u = theme.extension<UnlimitedTheme>()!;
      expect(u.palette, b == Brightness.dark ? Palette.highContrastDark : Palette.highContrastLight);
      expect(u.motion, Duration.zero);
      expect(theme.textTheme.titleLarge?.fontFamily, 'Sora');
      expect(theme.textTheme.bodyMedium?.fontFamily, 'AtkinsonHyperlegible');
    }
  });
}
