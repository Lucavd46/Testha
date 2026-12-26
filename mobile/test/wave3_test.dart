import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/repository.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// Vague 3 : Freedom Admin et Freedom Copilot 3.0 (fixtures capturées depuis l'API locale, données fictives).
class Wave3Repository extends FakeRepository {
  CopilotSettings settings = CopilotSettings.fromJson(fixture('copilot_settings'));
  List<CopilotMemoryItem> memory = (fixture('copilot_memory')['items'] as List).map((e) => CopilotMemoryItem.fromJson((e as Map).cast())).toList();
  AdminCase current = AdminCase.fromJson(fixture('admin_case'));

  @override
  Future<AdminGuide> adminGuide() async => AdminGuide.fromJson(fixture('admin_guide'));
  @override
  Future<List<AdminCaseSummary>> adminCases() async =>
      (fixture('admin_cases')['items'] as List).map((e) => AdminCaseSummary.fromJson((e as Map).cast())).toList();
  @override
  Future<AdminCase> adminCase(String id) async => current;
  @override
  Future<AdminCase> createAdminCase(Map<String, dynamic> body) async {
    calls.add('createAdminCase:${body['kind']}');
    return current;
  }

  @override
  Future<AdminCase> setAdminChecklist(String id, String key, bool done) async {
    calls.add('checklist:$key:$done');
    return current;
  }

  @override
  Future<void> setAdminDeadlineDone(String id, bool done) async => calls.add('deadline:$id:$done');
  @override
  Future<AdminLetter> adminLetter(String caseId, String template) async {
    calls.add('letter:$template');
    return AdminLetter.fromJson(fixture('admin_letter'));
  }

  @override
  Future<CopilotSettings> copilotSettings() async => settings;
  @override
  Future<CopilotSettings> updateCopilotSettings(Map<String, dynamic> body) async {
    calls.add('copilotSettings:$body');
    final perms = {...settings.permissions, ...((body['permissions'] as Map?)?.cast<String, bool>() ?? {})};
    final memoryOn = body['memoryOn'] as bool? ?? settings.memoryOn;
    if (!memoryOn) memory = [];
    settings = CopilotSettings(permissions: perms, memoryOn: memoryOn, modules: settings.modules);
    return settings;
  }

  @override
  Future<List<CopilotMemoryItem>> copilotMemory() async => memory;
  @override
  Future<void> deleteCopilotMemory(String id) async {
    calls.add('deleteMemory:$id');
    memory = memory.where((m) => m.id != id).toList();
  }

  @override
  Future<Briefing> briefing({String? date}) async => Briefing.fromJson(fixture('copilot_briefing'));
}

String _location(Harness h) => h.router.routerDelegate.currentConfiguration.matches.last.matchedLocation;

Finder _buttonWithText(String text) => find.ancestor(of: find.text(text), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));

void main() {
  group('Freedom Admin', () {
    testWidgets('sans accord : refuser ne crée rien, accepter crée la démarche', (tester) async {
      final repo = Wave3Repository()..needsConsent = false;
      final h = await pumpApp(tester, location: '/admin', repoOverride: repo);
      Future<void> start() async {
        await tester.tap(find.text('Suivre une démarche'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('AAH').last);
        await tester.pumpAndSettle();
      }

      await start();
      await reveal(tester, find.text('Ne pas accepter'));
      await tester.tap(find.text('Ne pas accepter'));
      await tester.pumpAndSettle();
      expect(_location(h), '/admin');
      expect(repo.needsConsent, isFalse);
      expect(find.textContaining('vos soins, vos aides et vos démarches'), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.text('Suivre une démarche'))).removeCurrentSnackBar();
      await tester.pumpAndSettle();
      await start();
      await tester.ensureVisible(find.byKey(const Key('needs-consent')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('needs-consent')));
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Accepter et enregistrer'));
      await tester.tap(find.text('Accepter et enregistrer'));
      await tester.pumpAndSettle();
      expect(repo.needsConsent, isTrue);
      expect(_location(h), startsWith('/admin/cases/'));
    });

    testWidgets('liste : démarche suivie, prochaine échéance, action principale en bas', (tester) async {
      final h = await pumpApp(tester, location: '/admin', repoOverride: Wave3Repository());
      expect(find.text('Mes démarches'), findsOneWidget);
      expect(find.text('Allocation aux adultes handicapés (AAH)'), findsOneWidget);
      expect(find.textContaining('Prochaine échéance : 15 janvier 2027'), findsOneWidget);
      expect(find.textContaining('Aucun document n’est déposé'), findsOneWidget);
      final add = _buttonWithText('Suivre une démarche');
      final rect = tester.getRect(add);
      expect(rect.height, greaterThanOrEqualTo(56));
      expect(rect.top, greaterThan(915 * 0.75), reason: 'action principale atteignable au pouce, en bas de l’écran');
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Carte mobilité inclusion'));
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('createAdminCase:CMI'));
      expect(_location(h), startsWith('/admin/cases/'));
      await expectAccessibleScreen(tester);
    });

    testWidgets('démarche : échéances, pièces, sources datées, courrier jamais envoyé', (tester) async {
      final repo = Wave3Repository();
      final h = await pumpApp(tester, location: '/admin/cases/${repo.current.id}', repoOverride: repo);
      expect(find.text('Relancer la MDPH par téléphone'), findsOneWidget);
      expect(find.textContaining('2 mars 2027 · calculée'), findsOneWidget);
      await reveal(tester, find.textContaining('Pièces à rassembler (1/4 obligatoires)'));
      await reveal(tester, find.textContaining('Formulaire de demande'));
      final medical = find.ancestor(of: find.textContaining('Formulaire de demande'), matching: find.byType(CheckboxListTile));
      await tester.tap(medical);
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('checklist:form:true'));
      await tester.scrollUntilVisible(find.text('Comprendre'), -200, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Comprendre'));
      await tester.pumpAndSettle();
      await reveal(tester, find.textContaining('Vérifiée par l’éditeur le 14 septembre 2026'));
      expect(find.textContaining('Relue par UNLIMITED le 24 décembre 2026'), findsWidgets);
      // Les actions principales restent en bas, sans geste complexe.
      final letter = _buttonWithText('Courrier');
      expect(tester.getRect(letter).top, greaterThan(915 * 0.75));
      await tester.tap(letter);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Demander où en est le dossier'));
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('letter:follow_up'));
      expect(find.textContaining('ne l’envoie jamais à votre place'), findsOneWidget);
      expect(find.text('Copier le courrier'), findsOneWidget);
      expect(find.textContaining('Camille Démo'), findsWidgets);
      await expectAccessibleScreen(tester);
    });

    testWidgets('démarche : cocher une échéance appelle l’API', (tester) async {
      final repo = Wave3Repository();
      final h = await pumpApp(tester, location: '/admin/cases/${repo.current.id}', repoOverride: repo);
      final d = repo.current.deadlines.first;
      await tester.tap(find.ancestor(of: find.text(d.label), matching: find.byType(CheckboxListTile)));
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('deadline:${d.id}:true'));
      // Les rappels de l'appareil sont reprogrammés (le serveur y joint les échéances des démarches).
      expect(h.reminders.lastLockScreenDetails, isNotNull);
    });
  });

  group('Freedom Copilot 3.0', () {
    testWidgets('réglages : modules autorisés, mémoire visible et effaçable', (tester) async {
      final h = await pumpApp(tester, location: '/assistant/settings', repoOverride: Wave3Repository());
      expect(find.text('Freedom Together'), findsOneWidget);
      final together = find.ancestor(of: find.text('Freedom Together'), matching: find.byType(SwitchListTile));
      await reveal(tester, together);
      expect(tester.widget<SwitchListTile>(together).value, isFalse);
      await tester.tap(together);
      await tester.pumpAndSettle();
      expect(h.repo.calls.last, contains('together: true'));
      expect(tester.widget<SwitchListTile>(together).value, isTrue);
      await reveal(tester, find.text('éviter les escaliers'));
      expect(find.text('je préfère les sorties en début de soirée'), findsOneWidget);
      await tester.tap(find.byTooltip('Effacer « éviter les escaliers »'));
      await tester.pumpAndSettle();
      expect(find.text('éviter les escaliers'), findsNothing);
      await expectAccessibleScreen(tester);
    });

    testWidgets('désactiver la mémoire demande confirmation puis efface tout', (tester) async {
      final repo = Wave3Repository();
      await pumpApp(tester, location: '/assistant/settings', repoOverride: repo);
      final sw = find.ancestor(of: find.text('Retenir ce que je demande'), matching: find.byType(SwitchListTile));
      await reveal(tester, sw);
      await tester.tap(sw);
      await tester.pumpAndSettle();
      expect(find.text('Désactiver la mémoire ?'), findsOneWidget);
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
      expect(repo.settings.memoryOn, isTrue);
      await tester.tap(sw);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmer'));
      await tester.pumpAndSettle();
      expect(repo.settings.memoryOn, isFalse);
      expect(repo.memory, isEmpty);
    });

    testWidgets('résumé du jour : modules lus, conflit avec scénarios, actions à toucher', (tester) async {
      final h = await pumpApp(tester, location: '/assistant/briefing', repoOverride: Wave3Repository());
      expect(find.text('Résumé du 4 janvier 2027'), findsOneWidget);
      expect(find.textContaining('Lu avec votre accord : Planning, Démarches'), findsOneWidget);
      expect(find.textContaining('se chevauchent'), findsOneWidget);
      expect(find.text('Scénarios possibles :'), findsOneWidget);
      expect(find.textContaining('jamais déplacés'), findsOneWidget);
      await expectAccessibleScreen(tester);
      await reveal(tester, _buttonWithText('Voir le planning').first);
      await tester.tap(_buttonWithText('Voir le planning').first);
      await tester.pumpAndSettle();
      expect(_location(h), '/calendar');
    });

    testWidgets('brouillon du Copilot : formulaire pré-rempli, rien n’est écrit sans « Enregistrer »', (tester) async {
      final h = await pumpApp(tester, location: '/assistant/briefing', repoOverride: Wave3Repository());
      Future<void> open(String label) async {
        await reveal(tester, _buttonWithText(label));
        await tester.tap(_buttonWithText(label));
        await tester.pumpAndSettle();
      }

      await open('Préparer 30 min à 10:30');
      expect(find.text('Nouvel élément'), findsOneWidget);
      expect(find.text('Temps pour une démarche'), findsOneWidget);
      expect(find.textContaining('Rien n’est enregistré tant que'), findsOneWidget);
      Navigator.pop(tester.element(find.text('Nouvel élément')));
      await tester.pumpAndSettle();
      expect(h.repo.calls.where((c) => c.startsWith('createEvent')), isEmpty);

      await open('Préparer 30 min à 10:30');
      await reveal(tester, find.text('Enregistrer'));
      await tester.tap(find.text('Enregistrer'));
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('createEvent:Temps pour une démarche:0:null'));

      // Déplacement : l'élément existant est relu, l'horaire proposé pré-rempli.
      await tester.drag(find.byType(ListView).first, const Offset(0, 2000));
      await tester.pumpAndSettle();
      await open('Préparer le déplacement à 10:00');
      expect(find.text('Modifier'), findsOneWidget);
      expect(find.text('Café avec Sam'), findsOneWidget);
      await reveal(tester, find.text('Enregistrer'));
      await tester.tap(find.text('Enregistrer'));
      await tester.pumpAndSettle();
      expect(h.repo.calls, contains('updateEvent:31218d15-d123-45dc-8966-299f442d0dda:2027-01-04T09:00:00.000Z'));
    });

    testWidgets('Copilot : accès direct au résumé et aux réglages', (tester) async {
      final h = await pumpApp(tester, location: '/assistant', repoOverride: Wave3Repository());
      expect(find.byTooltip('Résumé de ma journée'), findsOneWidget);
      await tester.tap(find.byTooltip('Réglages du Copilot'));
      await tester.pumpAndSettle();
      expect(_location(h), '/assistant/settings');
    });
  });

  group('Texte 200 % et petit écran', () {
    for (final loc in ['/admin', '/admin/cases/x', '/assistant/settings', '/assistant/briefing']) {
      testWidgets('sans débordement : $loc', (tester) async {
        await pumpApp(tester, location: loc, repoOverride: Wave3Repository(), textScale: 2.0, size: const Size(320, 640));
        expect(tester.takeException(), isNull);
      });
    }
  });
}
