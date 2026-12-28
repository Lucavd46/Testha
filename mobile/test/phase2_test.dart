import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/models.dart';
import 'package:unlimited/design/theme.dart';
import 'package:unlimited/features/explore/map_cluster.dart';
import 'package:unlimited/features/night/night_screens.dart';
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
        expect(find.textContaining('$total lieux'), findsOneWidget);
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

  group('Freedom Night : lecteur d’écran', () {
    for (final (demo, favorite) in [(true, true), (false, false)]) {
      testWidgets('carte d’événement : fictif $demo et favori $favorite dits comme à l’écran', (tester) async {
        final handle = tester.ensureSemantics();
        final e = EventSummary.fromJson({...(fixture('events')['items'] as List).first as Map<String, dynamic>, 'isDemo': demo, 'favorite': favorite});
        await tester.pumpWidget(MaterialApp(theme: buildTheme(brightness: Brightness.light, highContrast: false, reduceMotion: false), home: Scaffold(body: EventCard(event: e, onTap: () {}))));
        expect(find.bySemanticsLabel(RegExp('Nancy Jazz Dinner Club.*Donnée de démonstration, fictive')), demo ? findsOneWidget : findsNothing);
        expect(find.bySemanticsLabel(RegExp('Nancy Jazz Dinner Club.*Favori')), favorite ? findsOneWidget : findsNothing);
        handle.dispose();
      });
    }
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
    testWidgets('déplacements : plusieurs réseaux affichés, chacun avec sa licence (Lyon fictif)', (tester) async {
      final repo = _TwoNetworks();
      await pumpApp(tester, location: '/profile/mobility', repoOverride: repo);
      final scroll = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.textContaining('Licence : Licence Mobilités'), 200, scrollable: scroll);
      expect(find.textContaining('Réseau fictif de test'), findsOneWidget);
      await tester.scrollUntilVisible(find.textContaining('GTFS STAN'), -200, scrollable: scroll);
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
      await expectAccessibleScreen(tester);
      await tester.tap(find.byKey(const Key('ai-consent')));
      await tester.pumpAndSettle();
      expect(h.repo.calls.last, 'updateProfile:aiExternalConsent');
      await tester.scrollUntilVisible(find.textContaining('sur l’appareil'), 200);
      expect(find.textContaining('sur l’appareil'), findsOneWidget);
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
      // Chaque suggestion est affichée en entier (le texte passe à la ligne).
      for (final s in (fixture('home')['suggestions'] as List).take(4).cast<String>()) {
        final f = find.text(s);
        expect(f, findsWidgets);
        final para = tester.renderObject<RenderParagraph>(f.first);
        expect(para.didExceedMaxLines, isFalse);
      }
      await expectAccessibleScreen(tester);
      // Ordre de la vague 8 : sorties, déplacements, puis profil à compléter en dernier.
      for (final s in ['Sorties à venir', 'Choisir mon arrêt de départ', 'Pour des plans plus justes', 'Besoins indispensables']) {
        await tester.scrollUntilVisible(find.text(s), 200, scrollable: find.byType(Scrollable).first);
        expect(find.text(s), findsOneWidget);
      }
      await expectAccessibleScreen(tester);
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

  group('Copilot premium', () {
    testWidgets('question : réponses rapides envoyées d’un toucher', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/assistant');
      h.repo.nextReply = fixture('assistant_question');
      await tester.enterText(find.byType(TextField), 'Organise-moi une sortie');
      await tester.tap(find.byTooltip('Envoyer'));
      await tester.pumpAndSettle();
      expect(find.text('Un concert'), findsOneWidget);
      await expectAccessibleScreen(tester);
      h.repo.nextReply = fixture('assistant_events');
      await tester.tap(find.text('Un concert'));
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('chat:Un concert'));
      // Les réponses rapides d'une question déjà traitée disparaissent.
      expect(find.text('Un restaurant'), findsNothing);
      expect(find.text('1. Nancy Jazz Dinner Club 3.0'), findsOneWidget);
      handle.dispose();
    });
    testWidgets('scénarios : choisir un scénario envoie la référence', (tester) async {
      final h = await pumpApp(tester, location: '/assistant');
      h.repo.nextReply = fixture('assistant_scenarios');
      await tester.enterText(find.byType(TextField), 'Plusieurs scénarios');
      await tester.tap(find.byTooltip('Envoyer'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Scénario 1'), findsOneWidget);
      await tester.tap(find.text('Choisir ce scénario'));
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('chat:Je choisis le scénario 1'));
    });
    testWidgets('conversation sensible : bandeau « traitée uniquement sur le serveur »', (tester) async {
      final h = await pumpApp(tester, location: '/assistant');
      h.repo.nextReply = fixture('assistant_sensitive');
      await tester.enterText(find.byType(TextField), 'rendez-vous neurologue');
      await tester.tap(find.byTooltip('Envoyer'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Conversation sensible'), findsOneWidget);
    });
    testWidgets('historique : tiroir et suppression complète confirmée', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/assistant');
      await tester.tap(find.byTooltip('Historique des conversations'));
      await tester.pumpAndSettle();
      expect(find.text('Historique'), findsOneWidget);
      await expectAccessibleScreen(tester);
      await tester.tap(find.byKey(const Key('delete-all-conversations')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Effacer'));
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('deleteAllConversations'));
      handle.dispose();
    });
    testWidgets('micro : bouton de dictée libellé, grande zone tactile', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, location: '/assistant');
      expect(find.byTooltip('Dicter un message (reconnaissance sur l’appareil)'), findsOneWidget);
      await expectAccessibleScreen(tester);
      handle.dispose();
    });
  });
}

class _TwoNetworks extends FakeRepository {
  @override
  Future<Map<String, dynamic>> moveSource() async {
    final base = fixture('move_source');
    final stan = base['transit'] as Map<String, dynamic>;
    return {...base, 'networks': [stan, {...stan, 'network': 'TCL', 'name': 'GTFS TCL', 'agency': 'Réseau fictif de test', 'licence': 'Licence Mobilités'}]};
  }
}
