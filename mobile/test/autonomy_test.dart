import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/settings/app_settings.dart';
import 'package:unlimited/features/autonomy/autonomy.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;
import 'wave3_test.dart' show Wave3Repository;

/// Mode normal et mode autonomie maximale, testés séparément (brief vague 3, § 7).
String _location(Harness h) => h.router.routerDelegate.currentConfiguration.matches.last.matchedLocation;

void main() {
  group('Commandes vocales (analyse locale)', () {
    test('mots simples vers les écrans, avec ou sans accents', () {
      expect(parseVoiceCommand('Ouvrir le planning'), '/calendar');
      expect(parseVoiceCommand('ma journée'), '/assistant/briefing');
      expect(parseVoiceCommand('résumé'), '/assistant/briefing');
      expect(parseVoiceCommand('explorer'), '/explore');
      expect(parseVoiceCommand('Copilote'), '/assistant');
      expect(parseVoiceCommand('mes démarches'), '/admin');
      expect(parseVoiceCommand('sortir à plusieurs'), '/together');
      expect(parseVoiceCommand('profil'), '/profile');
      expect(parseVoiceCommand('accueil'), '/home');
      expect(parseVoiceCommand('retour'), 'back');
      expect(parseVoiceCommand('bonjour'), isNull);
      expect(parseVoiceCommand(''), isNull);
    });
  });

  group('Mode normal', () {
    testWidgets('accueil sans raccourcis ; actions principales à 56 dp ; barre de navigation standard', (tester) async {
      await pumpApp(tester);
      expect(find.text('Mes raccourcis'), findsNothing);
      expect(find.byType(VoiceCommandButton), findsNothing);
      expect(tester.getSize(find.byType(NavigationBar)).height, greaterThanOrEqualTo(76));
      expect(AppSettings.defaults.minTap, 48);
      await expectAccessibleScreen(tester);
    });

    testWidgets('démarche : boutons du bas à 56 dp', (tester) async {
      final repo = Wave3Repository();
      await pumpApp(tester, location: '/admin/cases/${repo.current.id}', repoOverride: repo);
      expect(tester.getSize(find.byTooltip('Plus d’actions')).height, greaterThanOrEqualTo(56));
    });
  });

  group('Mode autonomie maximale', () {
    const prefs = <String, Object>{'autonomy': true, 'touchSize': 80};

    testWidgets('accueil : raccourcis favoris en tête, grandes cibles, un appui suffit', (tester) async {
      final h = await pumpApp(tester, prefs: prefs);
      expect(find.text('Mes raccourcis'), findsOneWidget);
      final planning = find.ancestor(of: find.text('Planning').first, matching: find.byType(FilledButton));
      expect(tester.getSize(planning.first).height, greaterThanOrEqualTo(96));
      expect(find.text('Commande vocale'), findsOneWidget);
      expect(tester.getSize(find.byType(NavigationBar)).height, greaterThanOrEqualTo(76 + 32));
      await expectAccessibleScreen(tester);
      await tester.tap(find.ancestor(of: find.text('Ma journée'), matching: find.byType(FilledButton)));
      await tester.pumpAndSettle();
      expect(_location(h), '/assistant/briefing');
    });

    testWidgets('commande vocale : « planning » ouvre le planning', (tester) async {
      debugVoiceListener = () async => 'planning';
      addTearDown(() => debugVoiceListener = null);
      final h = await pumpApp(tester, prefs: prefs);
      await reveal(tester, find.text('Commande vocale'));
      await tester.tap(find.text('Commande vocale'));
      await tester.pumpAndSettle();
      expect(_location(h), '/calendar');
    });

    testWidgets('commande vocale non reconnue : exemples proposés, aucune action', (tester) async {
      debugVoiceListener = () async => 'bonjour';
      addTearDown(() => debugVoiceListener = null);
      final h = await pumpApp(tester, prefs: prefs);
      await reveal(tester, find.text('Commande vocale'));
      await tester.tap(find.text('Commande vocale'));
      await tester.pumpAndSettle();
      expect(find.textContaining('non reconnue'), findsOneWidget);
      expect(_location(h), '/home');
    });

    testWidgets('commande vocale indisponible : message clair, aucune action', (tester) async {
      debugVoiceListener = () async => null;
      addTearDown(() => debugVoiceListener = null);
      final h = await pumpApp(tester, prefs: prefs);
      await reveal(tester, find.text('Commande vocale'));
      await tester.tap(find.text('Commande vocale'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Commande vocale indisponible'), findsOneWidget);
      expect(_location(h), '/home');
    });

    testWidgets('zones tactiles agrandies partout (thème) : 80 dp', (tester) async {
      final repo = Wave3Repository();
      await pumpApp(tester, location: '/admin/cases/${repo.current.id}', repoOverride: repo, prefs: prefs);
      expect(tester.getSize(find.byTooltip('Plus d’actions')).height, greaterThanOrEqualTo(80));
      final status = find.ancestor(of: find.text('Statut'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
      expect(tester.getSize(status).height, greaterThanOrEqualTo(80));
      // Lignes de liste au moins aussi hautes que la zone tactile choisie.
      final row = find.ancestor(of: find.text('Relancer la MDPH par téléphone'), matching: find.byType(CheckboxListTile));
      expect(tester.getSize(row).height, greaterThanOrEqualTo(80));
      await expectAccessibleScreen(tester);
    });

    testWidgets('64 dp au minimum en mode autonomie même si « Standard » est choisi', (tester) async {
      final repo = Wave3Repository();
      await pumpApp(tester, location: '/admin/cases/${repo.current.id}', repoOverride: repo, prefs: const {'autonomy': true, 'touchSize': 48});
      expect(tester.getSize(find.byTooltip('Plus d’actions')).height, greaterThanOrEqualTo(64));
    });

    testWidgets('raccourcis réordonnables sans glisser : Monter, Descendre, Retirer, Ajouter', (tester) async {
      final h = await pumpApp(tester, location: '/profile/autonomy', prefs: prefs);
      expect(h.container.read(settingsProvider).shortcuts, kDefaultShortcuts);
      await reveal(tester, find.byTooltip('Descendre Ma journée'));
      await tester.tap(find.byTooltip('Descendre Ma journée'));
      await tester.pumpAndSettle();
      expect(h.container.read(settingsProvider).shortcuts.take(2), ['planning', 'day']);
      await reveal(tester, find.byTooltip('Monter Ma journée'));
      await tester.tap(find.byTooltip('Monter Ma journée'));
      await tester.pumpAndSettle();
      expect(h.container.read(settingsProvider).shortcuts.first, 'day');
      await reveal(tester, find.byTooltip('Retirer Sortir à plusieurs'));
      await tester.tap(find.byTooltip('Retirer Sortir à plusieurs'));
      await tester.pumpAndSettle();
      expect(h.container.read(settingsProvider).shortcuts, isNot(contains('together')));
      await reveal(tester, find.text('Mes démarches'));
      await tester.tap(find.text('Mes démarches'));
      await tester.pumpAndSettle();
      expect(h.container.read(settingsProvider).shortcuts.last, 'admin');
      await expectAccessibleScreen(tester);
    });

    testWidgets('réglage : activer depuis Affichage, taille choisie conservée', (tester) async {
      final h = await pumpApp(tester, location: '/profile/autonomy');
      await tester.tap(find.text('Activer le mode autonomie maximale'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Très grande'));
      await tester.pumpAndSettle();
      final s = h.container.read(settingsProvider);
      expect(s.autonomy, isTrue);
      expect(s.minTap, 80);
    });

    for (final loc in ['/home', '/profile/autonomy']) {
      testWidgets('texte 200 % sur 320 dp sans débordement : $loc', (tester) async {
        await pumpApp(tester, location: loc, prefs: prefs, textScale: 2.0, size: const Size(320, 640));
        expect(tester.takeException(), isNull);
      });
    }
  });
}
