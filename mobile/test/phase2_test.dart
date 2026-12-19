import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/models.dart';
import 'package:unlimited/features/explore/map_cluster.dart';
import 'helpers.dart';

PlaceSummary _place(String id, double lat, double lon, String level) => PlaceSummary.fromJson({
      ...(fixture('places')['items'] as List).first as Map<String, dynamic>,
      'id': id,
      'latitude': lat,
      'longitude': lon,
      'accessLevel': level,
    });

void main() {
  group('Regroupement des marqueurs', () {
    final places = [
      _place('a', 48.6930, 6.1830, 'verified_accessible'),
      _place('b', 48.6931, 6.1832, 'verified_accessible'),
      _place('c', 48.6932, 6.1829, 'not_accessible'),
      _place('d', 48.6600, 6.1600, 'unknown'),
    ];
    test('zoom éloigné : les lieux proches sont regroupés, le lieu isolé reste seul', () {
      final k = clusterPlaces(places, 12);
      expect(k.length, 2);
      final group = k.firstWhere((c) => !c.isSingle);
      expect(group.count, 3);
      // Niveaux variés : le groupe ne prétend jamais être « vérifié ».
      expect(group.level, 'mixed');
      expect(k.firstWhere((c) => c.isSingle).places.single.id, 'd');
    });
    test('groupe homogène : le niveau est conservé', () {
      final k = clusterPlaces(places.take(2).toList(), 12);
      expect(k.single.count, 2);
      expect(k.single.level, 'verified_accessible');
    });
    test('zoom rapproché (≥ 16) : chaque lieu est sélectionnable individuellement', () {
      final k = clusterPlaces(places, 17);
      expect(k.length, 4);
      expect(k.every((c) => c.isSingle), isTrue);
    });
    test('aucun lieu perdu ni dupliqué, quel que soit le zoom', () {
      for (final z in [5.0, 10.0, 13.0, 15.0, 18.0]) {
        final ids = clusterPlaces(places, z).expand((c) => c.places).map((p) => p.id).toList()..sort();
        expect(ids, ['a', 'b', 'c', 'd']);
      }
    });
  });

  group('Explorer : pagination et sorties', () {
    testWidgets('liste paginée : compteur honnête et « Afficher plus »', (tester) async {
      final h = await pumpApp(tester, location: '/explore');
      expect(h.repo.calls, contains('page:0:30'));
      final total = (fixture('places')['items'] as List).length;
      if (total > 30) {
        expect(find.byKey(const Key('places-more')), findsOneWidget);
      } else {
        // La fixture (16 lieux) tient en une page : pas de bouton trompeur.
        expect(find.byKey(const Key('places-more')), findsNothing);
        expect(find.textContaining('$total lieu(x)'), findsOneWidget);
      }
    });
    testWidgets('onglet Sorties : événements réels, filtres et accessibilité', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/explore');
      await tester.tap(find.byKey(const Key('tab-sorties')));
      await tester.pumpAndSettle();
      expect(h.repo.calls.any((c) => c.startsWith('events:')), isTrue);
      expect(find.textContaining('Nancy Jazz Dinner Club'), findsWidgets);
      await expectAccessibleScreen(tester);
      handle.dispose();
    });
  });

  group('Freedom Night : fiche événement', () {
    testWidgets('sources, prix publiés, PMR non communiqué, billets non vérifiés, Organiser ma sortie', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/events/e1');
      expect(find.text('Nancy Jazz Dinner Club 3.0'), findsWidgets);
      expect(find.textContaining('146 EUR'), findsWidgets);
      expect(find.textContaining('non communiqué'), findsWidgets);
      await expectAccessibleScreen(tester);
      await tester.scrollUntilVisible(find.byKey(const Key('organise-outing')), 200, scrollable: find.byType(Scrollable).first);
      // Aucune réservation simulée : pas de lien de billetterie quand la source n'en publie pas.
      expect(find.textContaining('Réserver sur le site officiel'), findsNothing);
      expect(find.textContaining('aucune billetterie'), findsWidgets);
      await tester.tap(find.byKey(const Key('organise-outing')));
      await tester.pumpAndSettle();
      expect(h.repo.calls.any((c) => c.startsWith('planForEvent:')), isTrue);
      handle.dispose();
    });
  });

  group('Compte', () {
    testWidgets('déplacements : réglages enregistrés dans le profil chiffré', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/profile/mobility');
      expect(find.textContaining('GTFS STAN'), findsNothing); // section plus bas
      await expectAccessibleScreen(tester);
      await tester.scrollUntilVisible(find.byKey(const Key('save-mobility')), 200, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.byKey(const Key('save-mobility')));
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('updateProfile:sensitive:homeStopId,maxWalkMinutes,transferBufferMinutes,returnBy'));
      await tester.scrollUntilVisible(find.textContaining('n’est donc pas un trajet dont l’accessibilité est confirmée'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('Handistan'), findsWidgets);
      handle.dispose();
    });
    testWidgets('sessions : appareil courant non révocable, déconnexion des autres', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/profile/sessions');
      expect(find.textContaining('Cet appareil'), findsOneWidget);
      expect(find.text('Révoquer'), findsNWidgets(2));
      await expectAccessibleScreen(tester);
      await tester.tap(find.byKey(const Key('revoke-others')));
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('revokeOthers'));
      handle.dispose();
    });
    testWidgets('consentements : IA externe désactivable, voix sur l’appareil uniquement', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/profile/consents');
      expect(find.textContaining('reste toujours locale'), findsOneWidget);
      expect(find.textContaining('sur l’appareil'), findsOneWidget);
      await expectAccessibleScreen(tester);
      await tester.tap(find.byKey(const Key('ai-consent')));
      await tester.pumpAndSettle();
      expect(h.repo.calls.last, 'updateProfile:aiExternalConsent');
      handle.dispose();
    });
    testWidgets('fuseau horaire : choix enregistré', (tester) async {
      final h = await pumpApp(tester, location: '/profile/region');
      await tester.tap(find.byKey(const Key('tz-Indian/Reunion')));
      await tester.pumpAndSettle();
      expect(h.repo.calls.last, 'updateProfile:timeZone');
    });
    testWidgets('profil : entrée Modération masquée pour un compte non modérateur', (tester) async {
      await pumpApp(tester, location: '/profile');
      expect(find.text('Modération'), findsNothing);
      expect(find.text('Déplacements'), findsOneWidget);
    });
  });

  group('Accueil tableau de bord', () {
    testWidgets('profil à compléter, sorties, déplacements et suggestions non tronquées', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, size: const Size(360, 1600));
      expect(find.text('Pour des plans plus justes'), findsOneWidget);
      expect(find.text('Besoins indispensables'), findsOneWidget);
      expect(find.text('Sorties à venir'), findsOneWidget);
      // Chaque suggestion est affichée en entier (le texte passe à la ligne).
      for (final s in (fixture('home')['suggestions'] as List).take(4).cast<String>()) {
        final f = find.text(s);
        expect(f, findsWidgets);
        final para = tester.renderObject<RenderParagraph>(f.first);
        expect(para.didExceedMaxLines, isFalse);
      }
      await expectAccessibleScreen(tester);
      await tester.scrollUntilVisible(find.text('Choisir mon arrêt de départ'), 200, scrollable: find.byType(Scrollable).first);
      handle.dispose();
    });
  });

  group('Plan : trajet', () {
    testWidgets('trajet calculé : horaires, accessibilité non confirmée, alternatives', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/plans/travel');
      expect(h.repo.calls, isNot(contains('error')));
      await tester.scrollUntilVisible(find.text('Trajet calculé (horaires STAN)'), 200, scrollable: find.byType(Scrollable).first);
      await tester.scrollUntilVisible(find.textContaining('Ligne T3'), 120, scrollable: find.byType(Scrollable).first);
      expect(find.text('Accessibilité du trajet non confirmée'), findsWidgets);
      await tester.scrollUntilVisible(find.textContaining('Handistan'), 120, scrollable: find.byType(Scrollable).first);
      await expectAccessibleScreen(tester);
      handle.dispose();
    });
  });
}
