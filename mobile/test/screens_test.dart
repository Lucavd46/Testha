import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/settings/app_settings.dart';
import 'helpers.dart';

final settingsProviderForTest = settingsProvider;

void main() {
  group('Connexion', () {
    testWidgets('écran de connexion accessible (clair)', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, signedIn: false, location: '/login');
      expect(find.text('Connexion'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Se connecter'), findsOneWidget);
      await expectAccessibleScreen(tester);
      handle.dispose();
    });
    testWidgets('écran de connexion accessible (sombre)', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, signedIn: false, location: '/login', platformBrightness: Brightness.dark);
      await expectAccessibleScreen(tester);
      handle.dispose();
    });
    testWidgets('inscription exige le consentement', (tester) async {
      await pumpApp(tester, signedIn: false, location: '/register');
      await tester.scrollUntilVisible(find.text('Créer mon compte'), 200, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Créer mon compte'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Lisez « Vos données »'), findsOneWidget);
    });
  });

  group('Accueil', () {
    testWidgets('affiche le tableau de bord et Freedom Planner', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester);
      expect(h.repo.calls, contains('home'));
      expect(find.textContaining('Alex (démo)'), findsOneWidget);
      expect(find.text('Freedom Planner'), findsOneWidget);
      expect(find.text('Accueil'), findsOneWidget); // navigation principale
      expect(find.text('Explorer'), findsWidgets);
      await expectAccessibleScreen(tester);
      handle.dispose();
    });
    testWidgets('état d’erreur avec bouton Réessayer', (tester) async {
      final h = await pumpApp(tester);
      h.repo.failHome = true;
      await tester.tap(find.byTooltip('Actualiser'));
      await tester.pumpAndSettle();
      expect(find.text('Réessayer'), findsOneWidget);
      h.repo.failHome = false;
      await tester.tap(find.text('Réessayer'));
      await tester.pumpAndSettle();
      expect(find.text('Freedom Planner'), findsOneWidget);
    });
    testWidgets('personnalisation de l’accueil sans glisser-déposer', (tester) async {
      final h = await pumpApp(tester);
      await tester.tap(find.byTooltip('Personnaliser l’accueil'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Descendre Ensuite'));
      await tester.pumpAndSettle();
      expect(h.container.read(settingsProviderForTest).homeOrder.first, 'reminders');
      await tester.tap(find.bySemanticsLabel('Afficher À confirmer avant de partir'));
      await tester.pumpAndSettle();
      expect(h.container.read(settingsProviderForTest).hiddenSections, contains('reminders'));
    });
  });

  group('Explorer et fiche lieu', () {
    testWidgets('liste accessible, filtre « Selon mes besoins »', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/explore');
      expect(find.textContaining('lieux réels'), findsOneWidget);
      await expectAccessibleScreen(tester);
      await tester.tap(find.text('Selon mes besoins'));
      await tester.pumpAndSettle();
      expect(h.repo.calls.last, contains('matchMyNeeds'));
      handle.dispose();
    });
    testWidgets('fiche : statuts vérifié / déclaré / inconnu et badge démo', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, location: '/places/x');
      expect(find.text('Le Comptoir Vert'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Donnée de démonstration')), findsWidgets);
      await expectAccessibleScreen(tester);
      await tester.scrollUntilVisible(find.text('Largeur de porte (cm)'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('Déclaré'), findsWidgets);
      expect(find.text('Inconnu'), findsWidgets);
      expect(find.text('Information inconnue'), findsWidgets);
      await expectAccessibleScreen(tester);
      handle.dispose();
    });
  });

  group('Données réelles et provenance', () {
    testWidgets('Explorer : données réelles par défaut, bascule démo séparée', (tester) async {
      final h = await pumpApp(tester, location: '/explore');
      expect(h.repo.calls.last, contains('dataset: real'));
      expect(find.textContaining('réels'), findsWidgets);
      await tester.tap(find.byKey(const Key('filters')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Démo'));
      await tester.pumpAndSettle();
      expect(h.repo.calls.last, contains('dataset: demo'));
    });
    testWidgets('fiche réelle : photo créditée, source, licence, dates, jamais vérifié sur place', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, location: '/places/real');
      expect(find.bySemanticsLabel(RegExp(r'Photo du lieu, crédit : .*CC BY')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Lieu réel, données Acceslibre')), findsWidgets);
      expect(find.text('Freedom Score'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('D’où viennent ces informations ?'), 200, scrollable: find.byType(Scrollable).first);
      await tester.scrollUntilVisible(find.textContaining('Jamais vérifié sur place'), 120, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('Licence Ouverte 2.0'), findsWidgets);
      expect(find.textContaining('Jeu de données Acceslibre publié le'), findsOneWidget);
      await expectAccessibleScreen(tester);
      handle.dispose();
    });
  });

  group('Freedom Planner', () {
    testWidgets('plan détaillé : 8 étapes et validation explicite', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/plans/p1');
      expect(find.text('Déroulé'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Les 8 étapes'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('Les 8 étapes'), findsOneWidget);
      for (final t in ["Vérification de l'accessibilité", 'Billets et places PMR', 'Organisation du transport', 'Contraintes horaires',
        'Coordination avec vos routines', 'À préparer', 'Plan B en cas d’imprévu', 'Planning complet']) {
        // Pas de 120 px : les étapes dépliées (checklist) sont hautes, un pas de 300 px pouvait sauter un titre.
        await tester.scrollUntilVisible(find.text(t), 120, scrollable: find.byType(Scrollable).first);
        expect(find.text(t), findsOneWidget);
      }
      await expectAccessibleScreen(tester);
      // Plan « à confirmer » : la validation passe par la lecture des points ouverts.
      await tester.tap(find.text('Valider et ajouter au planning'));
      await tester.pumpAndSettle();
      expect(find.text('Avant de valider'), findsOneWidget);
      await expectAccessibleScreen(tester);
      await tester.tap(find.text('Revenir au plan'));
      await tester.pumpAndSettle();
      expect(h.repo.calls.any((c) => c.startsWith('confirm:')), isFalse);
      await tester.tap(find.text('Valider et ajouter au planning'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('J’ai compris, valider'));
      await tester.pumpAndSettle();
      expect(h.repo.calls.where((c) => c.startsWith('confirm:') && c.endsWith(':ack')), hasLength(1));
      handle.dispose();
    });
    testWidgets('timeline : checklist persistante (appel API au cochage)', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/plans/p1');
      await tester.scrollUntilVisible(find.textContaining('Préparatifs : 0 /'), 120, scrollable: find.byType(Scrollable).first);
      await tester.scrollUntilVisible(find.byType(CheckboxListTile), 120, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.byType(CheckboxListTile).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CheckboxListTile).first);
      await tester.pumpAndSettle();
      expect(h.repo.calls.where((c) => c.startsWith('check:')), hasLength(1));
      await expectAccessibleScreen(tester);
      handle.dispose();
    });
  });

  group('Assistant et planning', () {
    testWidgets('assistant : envoi et réponse avec lieux', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/assistant');
      await tester.enterText(find.byType(TextField), 'Trouve-moi un concert accessible');
      await tester.tap(find.byTooltip('Envoyer'));
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('chat:Trouve-moi un concert accessible'));
      expect(find.textContaining('La Station Lumière'), findsWidgets);
      expect(find.bySemanticsLabel(RegExp('Voir La Station Lumière')), findsOneWidget);
      handle.dispose();
    });
    testWidgets('planning : conflit affiché avec proposition', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester, location: '/calendar');
      expect(find.textContaining('conflit détecté'), findsOneWidget);
      expect(find.textContaining('Appliquer'), findsOneWidget);
      await expectAccessibleScreen(tester);
      handle.dispose();
    });
  });

  group('Profil', () {
    testWidgets('profil et réglages d’affichage accessibles', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/profile');
      expect(find.text('Besoins, déplacements et routines'), findsOneWidget);
      await expectAccessibleScreen(tester);
      h.router.push('/profile/display');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Contraste élevé'));
      await tester.pumpAndSettle();
      expect(h.container.read(settingsProviderForTest).highContrast, isTrue);
      await expectAccessibleScreen(tester);
      handle.dispose();
    });
  });

  testWidgets('double appui rapide : un seul plan construit', (tester) async {
    final h = await pumpApp(tester, location: '/planner');
    await tester.enterText(find.widgetWithText(TextField, 'Votre envie'), 'Un restaurant dans 6 jours');
    await tester.pump();
    final at = tester.getCenter(find.text('Construire mon plan'));
    // Deux appuis avant que l'écran ait eu le temps de se redessiner.
    await tester.tapAt(at);
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect(h.repo.calls.where((c) => c.startsWith('createPlan')), hasLength(1));
  });
}
