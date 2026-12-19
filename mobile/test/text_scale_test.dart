import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'helpers.dart';

/// Taille de texte 200 % sur un petit écran (360 × 740 dp) : aucun débordement autorisé (WCAG 1.4.4).
void main() {
  const screens = ['/home', '/explore', '/places/x', '/plans/p', '/calendar', '/profile', '/assistant', '/profile/needs', '/profile/display', '/profile/privacy', '/planner'];
  for (final loc in screens) {
    testWidgets('texte 200 % sans débordement : $loc', (tester) async {
      await pumpApp(tester, textScale: 2.0, location: loc, size: const Size(360, 740));
      expect(find.byType(Scaffold), findsWidgets);
    });
  }
  testWidgets('texte 200 % sans débordement : /login', (tester) async {
    await pumpApp(tester, textScale: 2.0, signedIn: false, location: '/login', size: const Size(360, 740));
    expect(find.text('Connexion'), findsOneWidget);
  });
}
