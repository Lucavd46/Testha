import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:unlimited/features/life/life_providers.dart';
import 'helpers.dart';

/// Phase 3 : Freedom Life (planning) et Freedom Pass (carte partagée par QR temporaire).
/// Les données viennent des réponses réelles de l'API locale capturées dans test/fixtures.
ButtonStyleButton _button(WidgetTester t, Finder label) => t.widget<ButtonStyleButton>(find.ancestor(of: label, matching: find.bySubtype<ButtonStyleButton>()).first);

void main() {
  group('Freedom Life', () {
    testWidgets('semaine : conflit détecté, la proposition déplace l’activité libre et jamais le soin prescrit', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/calendar');
      expect(find.text('1 conflit détecté'), findsOneWidget);
      expect(find.textContaining('Kiné'), findsWidgets);
      await tester.tap(find.textContaining('Appliquer'));
      await tester.pumpAndSettle();
      expect(h.repo.calls.where((c) => c.startsWith('resolve:')), ['resolve:event:31218d15-d123-45dc-8966-299f442d0dda']);
      await expectAccessibleScreen(tester);
      handle.dispose();
    });

    testWidgets('vues Jour, Semaine et Mois', (tester) async {
      await pumpApp(tester, location: '/calendar');
      await tester.tap(find.text('Mois'));
      await tester.pumpAndSettle();
      expect(find.text('Revenir à aujourd’hui'), findsNothing); // On y est déjà.
      await tester.tap(find.byTooltip('Période suivante'));
      await tester.pumpAndSettle();
      expect(find.text('Revenir à aujourd’hui'), findsOneWidget);
      await tester.tap(find.text('Revenir à aujourd’hui'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jour'));
      await tester.pumpAndSettle();
      expect(find.byType(Scaffold), findsWidgets);
      await tester.tap(find.text('Semaine'));
      await tester.pumpAndSettle();
      expect(find.text('1 conflit détecté'), findsOneWidget);
    });

    testWidgets('hors ligne : planning enregistré affiché avec bandeau', (tester) async {
      final h = await pumpApp(tester, location: '/calendar');
      expect(h.cache.data.keys.where((k) => k.startsWith('agenda')), isNotEmpty);
      h.repo.offline = true;
      // Semaine suivante (jamais chargée) puis retour : la semaine courante est relue depuis le cache.
      await tester.tap(find.byTooltip('Période suivante'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Période précédente'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Hors ligne : planning enregistré'), findsOneWidget);
      expect(find.textContaining('Café avec Sam'), findsWidgets);
    });

    testWidgets('routine : « Pas cette fois » annule une seule occurrence', (tester) async {
      final h = await pumpApp(tester, location: '/calendar');
      await tester.tap(find.text('Jour'));
      await tester.pumpAndSettle();
      final tile = find.textContaining('Aide au lever').last;
      await tester.scrollUntilVisible(tile, 200, scrollable: find.byType(Scrollable).first);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -250));
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pas cette fois'));
      await tester.pumpAndSettle();
      if (find.text('Je confirme').evaluate().isNotEmpty) {
        await tester.tap(find.text('Je confirme'));
        await tester.pumpAndSettle();
      }
      expect(h.repo.calls.where((c) => c.startsWith('skip:')), hasLength(1));
    });

    testWidgets('rappels : programmés localement, détails masqués sur l’écran verrouillé par défaut', (tester) async {
      final h = await pumpApp(tester, location: '/calendar');
      // Programmés automatiquement à l'ouverture du planning (défaut trouvé par l'E2E : rien n'était programmé).
      expect(h.reminders.scheduled, isNotEmpty);
      final n = await syncReminders(h.repo, h.reminders);
      expect(n, greaterThan(0));
      expect(h.reminders.scheduled, isNotEmpty);
      expect(h.reminders.lastLockScreenDetails, isFalse);
      for (final r in h.reminders.scheduled) {
        expect(r.publicText, startsWith('Rappel UNLIMITED'));
      }
    });

    for (final loc in ['/life/routines', '/life/helpers', '/life/settings', '/life/share']) {
      testWidgets('écran accessible : $loc', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpApp(tester, location: loc);
        expect(find.byType(Scaffold), findsWidgets);
        await expectAccessibleScreen(tester);
        handle.dispose();
      });
    }
  });

  group('Freedom Pass', () {
    testWidgets('carte affichée, accessible', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, location: '/pass');
      expect(find.text('• Camille'), findsWidgets);
      await tester.scrollUntilVisible(find.text('Partager par QR code'), 120, scrollable: find.byType(Scrollable).first);
      expect(find.text('Partager par QR code'), findsOneWidget);
      await expectAccessibleScreen(tester);
      handle.dispose();
    });

    testWidgets('partage : rien coché par défaut, aperçu, QR temporaire puis révocation immédiate', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/pass/share');
      for (final c in tester.widgetList<CheckboxListTile>(find.byType(CheckboxListTile))) {
        expect(c.value, isFalse);
      }
      final preview = find.text('Voir l’aperçu');
      expect(_button(tester, preview).onPressed, isNull);
      await tester.tap(find.text('Mobilité'));
      await tester.pumpAndSettle();
      await tester.tap(preview);
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('passPreview:mobility'));
      expect(find.text('Aperçu exact'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Créer le QR code'), 120, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Créer le QR code'));
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('createPassShare:mobility:30'));
      expect(find.byType(QrImageView), findsOneWidget);
      await expectAccessibleScreen(tester);
      await tester.tap(find.text('Révoquer maintenant'));
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('revokePassShare:share-1'));
      expect(find.text('QR code révoqué'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('texte sensible : partage bloqué tant que l’utilisateur ne l’a pas relu et confirmé', (tester) async {
      final h = await pumpApp(tester, location: '/pass/share');
      h.repo.nextPreview = fixture('pass_preview_sensitive');
      await tester.tap(find.text('Pour communiquer avec moi'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Voir l’aperçu'));
      await tester.pumpAndSettle();
      final create = find.text('Créer le QR code');
      await tester.scrollUntilVisible(create, 120, scrollable: find.byType(Scrollable).first);
      expect(_button(tester, create).onPressed, isNull);
      await tester.tap(find.text('Un texte ressemble à une information de santé ou sensible'));
      await tester.pumpAndSettle();
      expect(_button(tester, create).onPressed, isNotNull);
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('createPassShare:communication:30:ack'));
    });

    testWidgets('hors ligne : la carte reste consultable', (tester) async {
      final h = await pumpApp(tester, location: '/pass');
      h.repo.offline = true;
      h.router.go('/home');
      await tester.pumpAndSettle();
      h.router.go('/pass');
      await tester.pumpAndSettle();
      expect(find.text('• Camille'), findsWidgets);
    });
  });
}
