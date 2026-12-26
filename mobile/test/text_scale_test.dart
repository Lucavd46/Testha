import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'helpers.dart';

/// Taille de texte 200 % sur un petit écran (360 × 740 dp) : aucun débordement autorisé (WCAG 1.4.4).
void main() {
  const screens = ['/home', '/explore', '/places/x', '/places/real', '/plans/p', '/calendar', '/profile', '/assistant', '/profile/needs', '/profile/display', '/profile/privacy', '/planner',
    // Phase 2
    '/events/e1', '/profile/mobility', '/profile/sessions', '/profile/consents', '/profile/region', '/moderation',
    // Phase 3
    '/life/routines', '/life/helpers', '/life/settings', '/life/share', '/pass', '/pass/edit', '/pass/share',
    // Freedom Together
    '/together', '/together/edit', '/together/discover', '/together/groups', '/together/groups/new', '/together/groups/g/poll', '/together/groups/g/outing',
    // Vague 4
    '/together/rules', '/together/sanctions', '/together/sanctions/s/appeal',
    // Vague 8
    '/onboarding', '/your-data', '/profile/password', '/profile/legal', '/beta/feedback', '/beta/inbox'];
  for (final loc in screens) {
    testWidgets('texte 200 % sans débordement : $loc', (tester) async {
      await pumpApp(tester, textScale: 2.0, location: loc, size: const Size(360, 740));
      expect(find.byType(Scaffold), findsWidgets);
    });
  }
  // Écran très étroit (320 dp, ex. petit téléphone ou affichage zoomé) : texte normal et 200 %.
  for (final scale in [1.0, 2.0]) {
    for (final loc in screens) {
      testWidgets('écran étroit 320 dp, texte ${(scale * 100).round()} % : $loc', (tester) async {
        await pumpApp(tester, textScale: scale, location: loc, size: const Size(320, 640));
        expect(find.byType(Scaffold), findsWidgets);
      });
    }
  }
  // Mode sombre : mêmes écrans sans débordement (le thème change aussi les composants).
  for (final loc in screens) {
    testWidgets('mode sombre, texte 200 % : $loc', (tester) async {
      await pumpApp(tester, textScale: 2.0, location: loc, size: const Size(360, 740), platformBrightness: Brightness.dark);
      expect(find.byType(Scaffold), findsWidgets);
    });
  }
  testWidgets('texte 200 % sans débordement : /login', (tester) async {
    await pumpApp(tester, textScale: 2.0, signedIn: false, location: '/login', size: const Size(360, 740));
    expect(find.text('Connexion'), findsOneWidget);
  });
}
