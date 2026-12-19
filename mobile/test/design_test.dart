import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/models.dart';
import 'package:unlimited/design/theme.dart';
import 'package:unlimited/design/tokens.dart';
import 'helpers.dart';

/// Ratio de contraste WCAG 2.x.
double contrast(Color a, Color b) {
  double lum(Color c) {
    double ch(double v) => v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4).toDouble();
    return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
  }

  final l1 = lum(a), l2 = lum(b);
  return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05);
}

void main() {
  group('Contrastes des palettes (WCAG 2.2 AA, texte ≥ 4,5:1)', () {
    final palettes = {'clair': Palette.light, 'sombre': Palette.dark, 'contraste élevé clair': Palette.highContrastLight, 'contraste élevé sombre': Palette.highContrastDark};
    for (final e in palettes.entries) {
      test(e.key, () {
        final p = e.value;
        final pairs = {
          'texte / fond': (p.onSurface, p.background),
          'texte / surface': (p.onSurface, p.surface),
          'texte secondaire / fond': (p.muted, p.background),
          'texte secondaire / surface': (p.muted, p.surface),
          'texte secondaire / surface haute': (p.muted, p.surfaceHigh),
          'bouton principal': (p.onPrimary, p.primary),
          'lien / surface': (p.primary, p.surface),
          'vérifié / surface': (p.verified, p.surface),
          'déclaré / surface': (p.declared, p.surface),
          'inconnu / surface': (p.unknown, p.surface),
          'danger / surface': (p.danger, p.surface),
          'accent (lagon) / surface': (p.accent, p.surface),
          'accent (lagon) / fond': (p.accent, p.background),
          'lien / surface haute': (p.primary, p.surfaceHigh),
        };
        for (final pair in pairs.entries) {
          final r = contrast(pair.value.$1, pair.value.$2);
          // ignore: avoid_print
          print('${e.key.padRight(24)} ${pair.key.padRight(34)} ${r.toStringAsFixed(2)}:1');
          expect(r, greaterThanOrEqualTo(4.5), reason: '${e.key} — ${pair.key}');
        }
      });
    }
  });

  test('cartes teintées (alertes) : texte coloré lisible, régression corrigée', () {
    for (final p in [Palette.light, Palette.dark]) {
      for (final c in [p.declared, p.danger, p.verified, p.unknown, p.accent, p.primary]) {
        // Pastilles « Horizon » sans contour : texte coloré sur sa propre teinte à 10–16 %, sur surface et sur fond.
        for (final a in [0.10, 0.12, 0.16]) {
          for (final base in [p.surface, p.background]) {
            final bg = Color.alphaBlend(c.withValues(alpha: a), base);
            expect(contrast(c, bg), greaterThanOrEqualTo(4.5), reason: 'teinte $a');
            expect(contrast(p.onSurface, bg), greaterThanOrEqualTo(4.5));
          }
        }
      }
    }
  });

  test('crédit photo : blanc sur voile noir 70 % lisible même sur une photo blanche', () {
    final worst = Color.alphaBlend(Colors.black.withValues(alpha: 0.70), Colors.white);
    expect(contrast(Colors.white, worst), greaterThanOrEqualTo(4.5));
  });

  test('en-tête signature : icône blanche lisible sur les deux extrémités du dégradé (≥ 3:1, élément graphique)', () {
    for (final c in const [Color(0xFF4B36D6), Color(0xFF09665B), Color(0xFF2B2370), Color(0xFF0F4F49)]) {
      expect(contrast(Colors.white, c), greaterThanOrEqualTo(3.0));
    }
  });

  test('réduction des animations : durée nulle', () {
    final t = buildTheme(brightness: Brightness.light, highContrast: false, reduceMotion: true);
    expect(t.extension<UnlimitedTheme>()!.motion, Duration.zero);
  });

  test('contraste élevé : effet verre désactivé', () {
    final t = buildTheme(brightness: Brightness.dark, highContrast: true, reduceMotion: false);
    expect(t.extension<UnlimitedTheme>()!.glass, isFalse);
  });

  test('zones tactiles minimales du thème', () {
    final t = buildTheme(brightness: Brightness.light, highContrast: false, reduceMotion: false);
    expect(t.filledButtonTheme.style!.minimumSize!.resolve({})!.height, greaterThanOrEqualTo(kPrimaryTap));
    expect(t.materialTapTargetSize, MaterialTapTargetSize.padded);
  });

  group('Modèles (réponses réelles de l’API)', () {
    test('plan Freedom Planner', () {
      final p = Plan.fromJson(fixture('plan'));
      expect(p.steps.length, 8);
      expect(p.timeline.length, 6);
      expect(p.place, isNotNull);
      expect(p.disclaimers, isNotEmpty);
    });
    test('fiche lieu : 9 attributs avec statut', () {
      final d = PlaceDetail.fromJson(fixture('place_detail'));
      expect(d.attributes.length, 9);
      expect(d.attributes.map((a) => a.status).toSet(), containsAll(['DECLARED', 'UNKNOWN']));
    });
    test('accueil, planning, profil', () {
      expect(HomeData.fromJson(fixture('home')).greeting, isNotEmpty);
      expect(CalendarRange.fromJson(fixture('calendar')).conflicts, isNotEmpty);
      expect(Profile.fromJson(fixture('profile')).accessNeeds, isNotEmpty);
    });
  });
}
