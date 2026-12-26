import 'dart:ui' show Tristate;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/repository.dart';
import 'package:unlimited/features/moderation/widgets.dart';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show mine, reveal;

Map<String, dynamic> _report(String id, {bool minor = false, Map? claim}) => {
  'id': id, 'reason': 'HARASSMENT', 'reportedAlias': 'Sam', 'currentAlias': 'Sam', 'createdAt': '2026-12-20T10:00:00.000Z', 'evidence': 'Réponds-moi !',
  'minorInvolved': minor, 'previous': {'WARNING': 1}, 'active': null, 'claim': claim,
};
Map<String, dynamic> _claim(bool mine) => {'mine': mine, 'until': '2026-12-26T10:30:00.000Z'};
Map<String, dynamic> _measure(String id, {bool lift = false, String author = 'ME', bool appealOpen = false}) => {
  'type': 'MEASURE', 'id': id, 'sanctionId': id, 'at': '2026-12-20T10:00:00.000Z', 'author': author, 'kind': 'SUSPENSION', 'reason': 'SPAM', 'alias': 'Sam',
  'endsAt': '2027-01-20T10:00:00.000Z', 'state': 'ACTIVE', 'text': 'Messages répétés.', 'note': 'à surveiller', 'outcome': null, 'appealOpen': appealOpen, 'canLift': lift,
};
const _pastMeasure = {
  'id': 's0', 'kind': 'SUSPENSION', 'reason': 'SPAM', 'createdAt': '2026-11-20T10:00:00.000Z', 'endsAt': '2026-11-27T10:00:00.000Z', 'state': 'ENDED',
  'explanation': 'Trop de messages.', 'author': 'OTHER', 'appeal': 'UPHELD',
};

/// Files remplies de cas semblables : c'est là que des boutons deviennent indiscernables.
FakeRepository _busy() => FakeRepository()
  ..overview = {
    'together': {'count': 3, 'oldestAt': '2020-01-01T10:00:00.000Z', 'urgent': 1, 'claimedByMe': 1, 'claimedByOthers': 1},
    'appeals': {'count': 2, 'oldestAt': '2020-01-01T10:00:00.000Z', 'forMe': 1},
    'contributions': {'count': 1, 'oldestAt': null}, 'reports': {'count': 0, 'oldestAt': null}, 'obstacles': {'count': 0, 'oldestAt': null},
    'activeMeasures': 2, 'team': {'moderators': 1, 'needsMore': true},
  }
  ..moderation = {
    'together': [_report('r1', minor: true, claim: _claim(false)), _report('r2'), _report('r3', claim: _claim(true))],
    'appeals': [for (final id in ['a1', 'a2']) {'id': id, 'createdAt': '2026-12-21T10:00:00.000Z', 'message': 'Je conteste.', 'kind': 'SUSPENSION', 'reason': 'SPAM', 'reportedAlias': 'Sam', 'canDecide': true}],
    'contributions': [for (final id in ['c1', 'c2']) {'id': id, 'key': 'ELEVATOR', 'value': 'yes', 'createdAt': '2026-12-20T10:00:00.000Z', 'place': {'name': 'Musée $id', 'city': 'Nancy'}}],
  }
  ..reportDetail = {'measures': [_pastMeasure], 'otherOpenReports': 2}
  ..historyPages = [
    [_measure('s1', lift: true), _measure('s2', lift: true, author: 'OTHER'), _measure('s3', appealOpen: true)],
    [
      {'type': 'DISMISSAL', 'id': 'd1', 'at': '2026-12-01T10:00:00.000Z', 'author': 'OTHER', 'reason': 'OTHER', 'alias': 'Léo', 'text': null, 'note': null},
      {'type': 'APPEAL', 'id': 'p1', 'sanctionId': 's9', 'at': '2026-12-01T09:00:00.000Z', 'author': 'ME', 'kind': 'EXCLUSION', 'reason': 'SPAM', 'alias': null, 'state': 'LIFTED', 'text': 'Vous aviez raison.', 'note': null, 'outcome': 'OVERTURNED'},
      {'type': 'LIFT', 'id': 's8', 'sanctionId': 's8', 'at': '2026-12-01T08:00:00.000Z', 'author': null, 'kind': 'RESTRICTION', 'reason': 'SPAM', 'alias': 'Zoé', 'state': 'LIFTED', 'text': 'Situation réglée.', 'note': null, 'outcome': null},
    ],
  ];

class _Refused extends FakeRepository {
  @override
  Future<Map<String, dynamic>> moderationOverview() async => throw ApiException(403, 'forbidden', 'Réservé à la modération');
  @override
  Future<({List<Map<String, dynamic>> items, String? next})> moderationHistory(String filter, {String? before}) async => throw ApiException(403, 'forbidden', 'Réservé à la modération');
}

class _Taken extends FakeRepository {
  @override
  Future<void> claimReport(String id) async => throw ApiException(409, 'report_claimed', 'Une autre personne traite déjà ce signalement.');
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}
VoidCallback? _onPressed(WidgetTester tester, String label) =>
    tester.widget<FilledButton>(find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is FilledButton))).onPressed;

void main() {
  test('durée d’attente arrondie vers le bas', () {
    final now = DateTime.utc(2026, 12, 26, 12);
    expect(waitingFor('2026-12-26T11:30:00.000Z', now: now), 'moins d’une heure');
    expect(waitingFor('2026-12-26T10:30:00.000Z', now: now), '1 heure');
    expect(waitingFor('2026-12-25T12:30:00.000Z', now: now), '23 heures');
    expect(waitingFor('2026-12-20T10:00:00.000Z', now: now), '6 jours');
  });

  testWidgets('accueil : Together en premier, priorité, attente et équipe trop petite', (tester) async {
    final repo = _busy();
    final h = await pumpApp(tester, location: '/moderation', repoOverride: repo);
    expect(find.text('Il faut une deuxième personne'), findsOneWidget);
    expect(find.text('1 signalement concerne un mineur.'), findsOneWidget);
    expect(find.textContaining('1 pris en charge par une autre personne.'), findsOneWidget);
    await reveal(tester, find.text('Réexamens'));
    expect(find.textContaining('Vous pouvez en traiter 1.'), findsOneWidget);
    await reveal(tester, find.text('Contributions'));
    expect(tester.getTopLeft(find.text('Réexamens')).dy, lessThan(tester.getTopLeft(find.text('Contributions')).dy));
    await _tap(tester, find.text('Mesures en cours'));
    expect(repo.calls, contains('history:active:null'));
    expect(h.router.routerDelegate.currentConfiguration.matches.last.matchedLocation, '/moderation/history');
  });

  testWidgets('accueil sans rien à traiter', (tester) async {
    await pumpApp(tester, location: '/moderation');
    expect(find.text('Rien à traiter.'), findsWidgets);
    expect(find.text('Il faut une deuxième personne'), findsNothing);
    expect(find.text('À traiter d’abord'), findsNothing);
  });

  testWidgets('sans rôle : entrée masquée, et rien d’autre que le refus du serveur', (tester) async {
    final h = await pumpApp(tester, location: '/profile', repoOverride: _Refused());
    await reveal(tester, find.text('Se déconnecter')); // Juste après l'emplacement de l'entrée.
    expect(find.text('Confidentialité et données'), findsOneWidget);
    expect(find.text('Modération'), findsNothing);
    for (final path in ['/moderation', '/moderation/history']) {
      h.router.go(path);
      await tester.pumpAndSettle();
      expect(find.text('Réservé à la modération'), findsOneWidget, reason: path);
      expect(find.text('Signalements de membres'), findsNothing);
      expect(find.text('Lever la mesure'), findsNothing);
    }
  });

  testWidgets('dossier : faits, mesures passées, prise en charge puis libération', (tester) async {
    final repo = _busy();
    await pumpApp(tester, location: '/moderation/together/r2', repoOverride: repo);
    expect(find.text('Réponds-moi !'), findsOneWidget);
    expect(find.text('2 autres signalements ouverts visent la même personne.'), findsOneWidget);
    await _tap(tester, find.text('Prendre en charge'));
    expect(repo.calls, contains('claim:r2'));
    await reveal(tester, find.text('Réexaminée, puis maintenue.'));
    expect(find.textContaining('prise par une autre personne de la modération'), findsOneWidget);
    repo.reportDetail = {...repo.reportDetail, 'claim': _claim(true)};
    await tester.tap(find.byTooltip('Actualiser'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Libérer'));
    expect(repo.calls, contains('release:r2'));
  });

  testWidgets('dossier suivi par une autre personne, ou déjà traité : pas de décision', (tester) async {
    final repo = _busy();
    final h = await pumpApp(tester, location: '/moderation/together/r1', repoOverride: repo);
    expect(find.text('Une autre personne s’en occupe.'), findsOneWidget);
    expect(_onPressed(tester, 'Décider'), isNull);
    expect(find.text('Prendre en charge'), findsNothing);
    repo.reportDetail = {'status': 'RESOLVED', 'evidence': null};
    h.router.go('/moderation/together/r2');
    await tester.pumpAndSettle();
    expect(find.text('Ce signalement a déjà été traité.'), findsOneWidget);
    expect(find.text('Décider'), findsNothing);
  });

  testWidgets('prise en charge refusée au dernier moment : message, aucune décision ouverte', (tester) async {
    await pumpApp(tester, location: '/moderation/together/r2', repoOverride: _Taken()..moderation = _busy().moderation);
    await tester.tap(find.text('Décider'));
    await tester.pumpAndSettle();
    expect(find.text('Une autre personne traite déjà ce signalement.'), findsOneWidget);
    expect(find.text('Votre décision'), findsNothing);
  });

  testWidgets('historique : auteurs sans nom, pages, filtres', (tester) async {
    final repo = _busy();
    await pumpApp(tester, location: '/moderation/history', repoOverride: repo);
    expect(find.textContaining('par vous.'), findsWidgets);
    await _tap(tester, find.text('Voir plus de décisions'));
    expect(repo.calls, contains('history:all:1'));
    await reveal(tester, find.text('Signalement classé'));
    await reveal(tester, find.text('Réexamen : mesure annulée'));
    await reveal(tester, find.text('Mesure levée avant la fin'));
    expect(find.textContaining('une personne dont le compte n’existe plus'), findsOneWidget);
    await reveal(tester, find.text('Fin de la liste.'));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 9000));
    await tester.pumpAndSettle();
    repo.historyPages = [];
    await tester.tap(find.text('Classements'));
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'history:dismissals:null');
    expect(find.text('Aucune décision'), findsOneWidget);
  });

  testWidgets('levée : motif obligatoire, confirmation, envoi', (tester) async {
    final repo = _busy();
    await pumpApp(tester, location: '/moderation/history?filter=active', repoOverride: repo);
    await _tap(tester, find.text('Lever la mesure').first);
    expect(_onPressed(tester, 'Lever la mesure'), isNull);
    await reveal(tester, find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'La situation est réglée.');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lever la mesure'));
    await tester.pumpAndSettle();
    expect(repo.calls.where((c) => c.startsWith('lift:')), isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, 'Confirmer'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('lift:s1:La situation est réglée.'));
    expect(find.text('Mesure levée'), findsOneWidget);
  });

  testWidgets('personne concernée : levée expliquée, distincte d’un réexamen', (tester) async {
    await pumpApp(tester, location: '/together', repoOverride: FakeRepository()..togetherData = TogetherDashboard(me: mine, ageDeclared: true,
      sanction: TogetherSanction(id: 's', kind: 'SUSPENSION', reason: 'SPAM', createdAt: DateTime(2026, 12, 20), state: 'LIFTED', liftReason: 'La situation est réglée.')));
    expect(find.text('Accès suspendu : mesure levée'), findsOneWidget);
    expect(find.text('Message : La situation est réglée.'), findsOneWidget);
    expect(find.text('J’ai compris'), findsOneWidget);
  });

  group('accessibilité', () {
    const routes = ['/moderation', '/moderation/together', '/moderation/appeals', '/moderation/contributions', '/moderation/together/r1', '/moderation/together/r2', '/moderation/history', 'levée'];
    Future<Harness> open(WidgetTester tester, String route, {double scale = 1, Size size = const Size(412, 915), bool dark = false, bool contrast = false}) async {
      final h = await pumpApp(tester, location: route == 'levée' ? '/moderation/history' : route, repoOverride: _busy(), textScale: scale, size: size,
        platformBrightness: dark ? Brightness.dark : Brightness.light, prefs: {if (contrast) 'highContrast': true});
      if (route == 'levée') await _tap(tester, find.text('Lever la mesure').first);
      return h;
    }
    Future<void> down(WidgetTester tester) async {
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -260), warnIfMissed: false);
      await tester.pumpAndSettle();
    }
    for (final route in routes) {
      for (final dark in [false, true]) {
        testWidgets('noms uniques, focus, contraste, 48 dp (${dark ? 'sombre' : 'clair'}) : $route', (tester) async {
          final handle = tester.ensureSemantics();
          await open(tester, route, dark: dark);
          for (var i = 0; i < 10; i++) {
            expect([...ambiguousNames(tester), ...unreachable(tester)], isEmpty);
            await expectAccessibleScreen(tester);
            await down(tester);
          }
          handle.dispose();
        });
      }
      testWidgets('320 dp, texte 200 %, contraste élevé : $route', (tester) async {
        await open(tester, route, scale: 2, size: const Size(320, 640), contrast: true);
        for (var i = 0; i < 25; i++) {
          await down(tester);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('clavier : Tab atteint une file et Entrée l’ouvre', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/moderation', repoOverride: _busy());
      bool onQueue() => find.semantics.byPredicate((n) => n.getSemanticsData().flagsCollection.isFocused == Tristate.isTrue && n.getSemanticsData().label.startsWith('Réexamens')).evaluate().isNotEmpty;
      for (var i = 0; i < 20 && !onQueue(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(onQueue(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(h.router.routerDelegate.currentConfiguration.matches.last.matchedLocation, '/moderation/appeals');
      handle.dispose();
    });
  });
}
