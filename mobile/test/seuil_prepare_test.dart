import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/models.dart';
import 'package:unlimited/features/planner/share_outing_screen.dart';
import 'helpers.dart';

/// Réponse au format du serveur. Lieux fictifs.
Map<String, dynamic> answer({String? activity = 'concert', List<Map<String, dynamic>>? choices, String? message, List<Map<String, dynamic>> later = const []}) => {
      'understood': {'activity': activity, 'date': '2027-01-09', 'dateLabel': 'samedi 9 janvier', 'startTime': '20:00', 'companions': 'avec 2 amis', 'city': 'Nancy', 'returnBy': '00:30', 'budgetCents': 4500, 'assumed': ['startTime']},
      'kinds': [{'id': 'concert', 'label': 'concert'}, {'id': 'bar', 'label': 'bar'}],
      'choices': choices ?? [
        {'key': 'place:a', 'placeId': 'a', 'cultureEventId': null, 'title': 'Salle Fictive', 'venue': 'Salle Fictive', 'address': '1 rue du Test', 'isDemo': false, 'startTime': '20:00', 'schedule': 'asked', 'warning': 'Aucun programme connu ici ce jour-là : vérifiez avant de réserver.', 'weakest': 'Toilettes adaptées : inconnu, à vérifier.', 'facts': [{'label': 'Toilettes adaptées', 'level': 'unknown', 'essential': true}, {'label': 'Entrée sans marche', 'level': 'declared', 'essential': true}], 'price': 'Prix inconnu', 'overBudget': false},
        {'key': 'event:e', 'placeId': null, 'cultureEventId': 'e', 'title': 'Concert d’essai', 'venue': 'Autre salle', 'address': '', 'isDemo': false, 'startTime': '20:30', 'schedule': 'published', 'warning': null, 'weakest': 'Accessibilité de la salle inconnue : à demander avant de réserver.', 'facts': [], 'price': 'Prix publié : 35 €', 'overBudget': false},
      ],
      'later': later, 'message': message, 'needsDeclared': true, 'note': 'Rien n’est réservé ni enregistré.',
    };

Future<void> say(WidgetTester tester, String wish) async {
  await tester.enterText(find.byKey(const Key('wish')), wish);
  await tester.tap(find.byKey(const Key('wish-next')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('envie, reformulation, choix, puis vérification avec l’heure de retour', (tester) async {
    final repo = FakeRepository()..intentJson = answer();
    await pumpApp(tester, seuil: true, location: '/planner', repoOverride: repo);
    await expectAccessibleScreen(tester);
    await say(tester, 'Concert samedi avec deux amis, 45 €, rentré avant 00 h 30');
    expect(repo.intentBodies.single, {'text': 'Concert samedi avec deux amis, 45 €, rentré avant 00 h 30'});
    expect(find.text('Voilà ce que j’ai compris'), findsOneWidget);
    expect(find.text('20 h 00 (supposé)'), findsOneWidget);
    expect(find.text('00 h 30'), findsOneWidget);
    expect(find.text('45 € au plus'), findsOneWidget);
    await expectAccessibleScreen(tester);
    await tester.tap(find.byKey(const Key('understood-next')));
    await tester.pumpAndSettle();
    // Le point faible est lu avant le reste de la carte.
    final weak = tester.getTopLeft(find.text('Toilettes adaptées : inconnu, à vérifier.')).dy;
    expect(weak, lessThan(tester.getTopLeft(find.text('Entrée sans marche : déclaré')).dy));
    expect(find.textContaining('accessible', findRichText: true), findsNothing);
    await expectAccessibleScreen(tester);
    await tester.ensureVisible(find.byKey(const Key('check-place:a')));
    await tester.tap(find.byKey(const Key('check-place:a')));
    await tester.pumpAndSettle();
    expect(repo.outingBodies.single, {'placeId': 'a', 'date': '2027-01-09', 'startTime': '20:00', 'door': {'returnBy': '00:30'}});
  });

  testWidgets('une correction garde la phrase ; retour revient d’un écran', (tester) async {
    final repo = FakeRepository()..intentJson = answer();
    await pumpApp(tester, seuil: true, location: '/planner', repoOverride: repo);
    await say(tester, 'concert samedi');
    await tester.tap(find.byKey(const Key('fix-return')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pas d’heure limite'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fix-budget')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('30 € au plus'));
    await tester.pumpAndSettle();
    expect(repo.intentBodies.last, {'text': 'concert samedi', 'returnBy': null, 'budgetCents': 3000});
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('De quoi avez-vous envie ?'), findsOneWidget);
    expect(find.text('concert samedi'), findsOneWidget);
  });

  testWidgets('type non reconnu : la question est posée, rien n’est proposé', (tester) async {
    final repo = FakeRepository()..intentJson = answer(activity: null, choices: [], message: 'Je n’ai pas reconnu le type de sortie. Choisissez-en un.');
    await pumpApp(tester, seuil: true, location: '/planner', repoOverride: repo);
    await say(tester, 'sortir un peu');
    expect(find.byKey(const Key('prepare-message')), findsOneWidget);
    expect(find.byKey(const Key('understood-next')), findsNothing);
    await tester.tap(find.byKey(const Key('fix-kind')));
    await tester.pumpAndSettle();
    repo.intentJson = answer();
    await tester.tap(find.text('Bar'));
    await tester.pumpAndSettle();
    expect(repo.intentBodies.last['kind'], 'bar');
    expect(find.byKey(const Key('understood-next')), findsOneWidget);
  });

  testWidgets('sans réseau, la phrase reste écrite', (tester) async {
    final repo = FakeRepository()..outingError = ApiException(null, 'offline', 'Connexion interrompue');
    await pumpApp(tester, seuil: true, location: '/planner', repoOverride: repo);
    await say(tester, 'concert samedi');
    expect(find.text('Connexion interrompue'), findsOneWidget);
    expect(find.text('concert samedi'), findsOneWidget);
  });

  testWidgets('texte à 200 % sur petit écran : les trois étapes tiennent', (tester) async {
    final repo = FakeRepository()..intentJson = answer(later: [{'cultureEventId': 'z', 'title': 'Une autre date', 'venue': 'Salle', 'date': '2027-01-10', 'dateLabel': 'dimanche 10 janvier', 'startTime': '16:00'}]);
    await pumpApp(tester, seuil: true, location: '/planner', repoOverride: repo, textScale: 2, size: const Size(360, 720));
    await say(tester, 'concert samedi');
    await tester.tap(find.byKey(const Key('understood-next')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('later-z')), 200, scrollable: find.byType(Scrollable).first);
    expect(tester.takeException(), isNull);
  });

  testWidgets('partage : aperçu exact ; besoins et domicile seulement si cochés', (tester) async {
    final sent = <String>[];
    await pumpApp(tester, seuil: true, location: '/plans/p/partager', sharedTexts: sent);
    String preview() => tester.widget<Text>(find.byKey(const Key('share-preview'))).data!;
    final first = preview();
    expect(first, isNot(contains('chez moi')));
    expect(first, isNot(contains('à vérifier :')));
    await tester.tap(find.byKey(const Key('share-unknowns')));
    await tester.pumpAndSettle();
    expect(preview(), contains('vérifier'));
    await tester.tap(find.byKey(const Key('share-other')));
    await tester.pumpAndSettle();
    expect(sent.single, preview());
    await expectAccessibleScreen(tester);
  });

  test('le texte partagé ne dit jamais « accessible »', () {
    final plan = Plan.fromJson(fixture('plan'));
    expect(shareText(plan, SharePart.values.toSet()).toLowerCase(), isNot(contains('accessible')));
  });
}
