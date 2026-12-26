import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'helpers.dart';
import 'wave8_audit_test.dart' show auditThemes, screens, scrollPage, setView;

/// Contraste de chaque écran de l'audit, de haut en bas, dans les trois thèmes.
/// Fichier à part : la mesure n'est juste qu'avec la police de test (aplats, sans lissage des lettres).
void main() {
  for (final MapEntry(key: route, value: repo) in screens.entries) {
    testWidgets('contraste : $route', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: route, repoOverride: repo());
      final found = <String>{};
      for (final theme in auditThemes.keys) {
        await setView(tester, h, const Size(412, 915), 1, theme);
        await scrollPage(tester, () async {
          final r = await textContrastGuideline.evaluate(tester);
          if (!r.passed) found.add('$theme : ${r.reason}');
        });
      }
      expect(found, isEmpty, reason: found.map((f) => '@@ $f').join('\n'));
      handle.dispose();
    });
  }
}
