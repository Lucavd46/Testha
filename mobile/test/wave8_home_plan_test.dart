import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/core/demo/demo_server.dart';
import 'package:unlimited/core/settings/app_settings.dart';
import 'package:unlimited/features/home/next_card.dart';
import 'a11y_audit.dart';
import 'dart:convert';
import 'dart:io';
import 'helpers.dart';

const _v7 = ['planner', 'today', 'together', 'setup', 'events', 'day', 'pass', 'plans', 'mobility', 'reminders', 'recommended'];

String _iso(Duration d) => DateTime.now().add(d).toUtc().toIso8601String();

Map<String, dynamic> _nextOuting() => {
      'next': {
        'id': 'e', 'title': 'Restaurant fictif', 'category': 'OUTING', 'startAt': _iso(const Duration(hours: 3, minutes: 20, seconds: 5)), 'endAt': _iso(const Duration(hours: 5)),
        'ongoing': false, 'prepAt': _iso(const Duration(hours: 1)), 'departAt': _iso(const Duration(hours: 2)), 'location': 'Bon Accueil', 'planId': 'p1', 'route': '/plans/p1',
      },
      'toConfirm': [
        {'kind': 'plan_changed', 'text': 'Bon Accueil : changé depuis votre validation', 'detail': 'Nouveau signalement, non vérifié : lieu fermé.', 'route': '/plans/p1', 'planId': 'p1'},
        {'kind': 'conflict', 'text': '1 conflit dans votre planning cette semaine', 'detail': null, 'route': '/calendar', 'planId': null},
      ],
      'transit': {'state': 'expired', 'label': 'Horaires STAN périmés depuis le 24/02/2027 : aucun trajet n’est calculé.'},
    };

Future<void> _show(WidgetTester tester, Finder f, {double delta = 200}) async {
  await tester.scrollUntilVisible(f, delta, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

/// Fait défiler tout l'écran : chaque partie doit rester lisible, atteignable et sans débordement.
Future<void> _auditAll(WidgetTester tester) async {
  for (var i = 0; i < 25; i++) {
    expect(tester.takeException(), isNull);
    expect(unreachable(tester), isEmpty);
    expect(ambiguousNames(tester), isEmpty);
    await freshSemantics(tester);
    await expectAccessibleScreen(tester);
    final pos = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    if (pos.pixels >= pos.maxScrollExtent) return;
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -450));
    await tester.pumpAndSettle();
  }
}

void main() {
  group('Accueil', () {
    testWidgets('« Ensuite » : titre, temps restant, départ, et le plan à un geste', (tester) async {
      final repo = FakeRepository()..homeExtra = _nextOuting();
      final h = await pumpApp(tester, repoOverride: repo);
      expect(find.text('Ensuite'), findsOneWidget);
      expect(find.textContaining('dans 3 h 2'), findsOneWidget);
      expect(find.textContaining('Se préparer dès'), findsOneWidget);
      expect(find.text('À confirmer avant de partir'), findsOneWidget);
      expect(find.text('Bon Accueil : changé depuis votre validation'), findsOneWidget);
      // Le doublon a disparu : une seule section pour la journée.
      expect(find.text('Résumé de la journée'), findsNothing);
      await tester.tap(find.text('Ouvrir le plan'));
      await tester.pumpAndSettle();
      expect(h.router.state.uri.path, '/plans/p1');
    });

    testWidgets('rien de prévu : un état vide qui propose une action', (tester) async {
      final h = await pumpApp(tester);
      expect(find.text('Rien de prévu pour l’instant'), findsOneWidget);
      await tester.tap(find.text('Préparer une sortie'));
      await tester.pumpAndSettle();
      expect(h.router.state.uri.path, '/planner');
    });

    testWidgets('la journée : liste et résumé réunis, sans perte', (tester) async {
      await pumpApp(tester);
      await _show(tester, find.text('Aujourd’hui'));
      expect(find.text('Cours de design (démo)'), findsOneWidget);
      await _show(tester, find.textContaining('Passages prévus'));
      expect(find.textContaining('Soins prévus'), findsOneWidget);
      expect(find.textContaining('Plus long moment libre'), findsOneWidget);
    });

    testWidgets('horaires de transport périmés : dit dans les déplacements', (tester) async {
      await pumpApp(tester, repoOverride: FakeRepository()..homeExtra = _nextOuting());
      await _show(tester, find.textContaining('périmés depuis le 24/02/2027'));
    });

    for (final (name, size, scale, brightness, prefs) in <(String, Size, double, Brightness, Map<String, Object>)>[
      ('clair', const Size(412, 915), 1.0, Brightness.light, {}),
      ('sombre', const Size(412, 915), 1.0, Brightness.dark, {}),
      ('contraste élevé', const Size(412, 915), 1.0, Brightness.light, {'highContrast': true}),
      ('200 % sur 320 dp', const Size(320, 640), 2.0, Brightness.light, {}),
    ]) {
      testWidgets('accueil et plan accessibles : $name', (tester) async {
        final handle = tester.ensureSemantics();
        final repo = FakeRepository()
          ..homeExtra = _nextOuting()
          ..planJson = fixture('plan_v8');
        final h = await pumpApp(tester, size: size, textScale: scale, platformBrightness: brightness, prefs: prefs, repoOverride: repo);
        await _auditAll(tester);
        h.router.go('/plans/p1');
        await tester.pumpAndSettle();
        await _auditAll(tester);
        h.router.go('/plans/p1/imprevu');
        await tester.pumpAndSettle();
        await _show(tester, find.text('Mon transport'));
        await tester.tap(find.text('Mon transport'));
        await tester.pumpAndSettle();
        await _show(tester, find.text('Chercher des solutions'));
        await tester.tap(find.text('Chercher des solutions'));
        await tester.pumpAndSettle();
        await _auditAll(tester);
        handle.dispose();
      });
    }
  });

  group('Personnalisation', () {
    Future<AppSettings> open(WidgetTester tester, Map<String, Object> prefs) async => (await pumpApp(tester, prefs: prefs)).container.read(settingsProvider);

    testWidgets('accueil jamais modifié : nouvel ordre', (tester) async {
      expect((await open(tester, {'homeOrder': _v7, 'hiddenSections': <String>[]})).homeOrder, kHomeSections);
    });

    testWidgets('accueil réorganisé : l’ordre choisi reste, rien ne se perd ni ne se répète', (tester) async {
      final mine = ['recommended', 'day', ..._v7.where((s) => s != 'day' && s != 'recommended')];
      final s = await open(tester, {'homeOrder': mine, 'hiddenSections': ['pass']});
      expect(s.homeOrder.toSet(), kHomeSections.toSet());
      expect(s.homeOrder.length, kHomeSections.length);
      final kept = s.homeOrder.where((x) => ['recommended', 'today', 'planner', 'together', 'setup', 'events', 'pass', 'plans', 'mobility', 'reminders'].contains(x));
      expect(kept, ['recommended', 'today', 'planner', 'together', 'setup', 'events', 'pass', 'plans', 'mobility', 'reminders']);
      expect(s.homeOrder.first, 'next');
      expect(s.hiddenSections, {'pass'});
    });

    testWidgets('journée : masquée seulement si les deux sections l’étaient', (tester) async {
      expect((await open(tester, {'homeOrder': _v7, 'hiddenSections': ['today']})).hiddenSections, isEmpty);
    });
    testWidgets('journée : les deux masquées, elle reste masquée', (tester) async {
      expect((await open(tester, {'homeOrder': _v7, 'hiddenSections': ['today', 'day']})).hiddenSections, {'today'});
    });

    testWidgets('masquer « Aujourd’hui » après la migration tient au redémarrage', (tester) async {
      expect((await open(tester, {'homeOrder': kHomeSections, 'hiddenSections': ['today']})).hiddenSections, {'today'});
    });

    testWidgets('« Rétablir » remet l’ordre et réaffiche tout, à 200 % sur 320 dp', (tester) async {
      final h = await pumpApp(tester, size: const Size(320, 640), textScale: 2, prefs: {'homeOrder': [...kHomeSections.reversed], 'hiddenSections': ['next', 'pass']});
      expect(find.text('Ensuite'), findsNothing);
      await tester.tap(find.byTooltip('Personnaliser l’accueil'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Rétablir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rétablir'));
      await tester.pumpAndSettle();
      final s = h.container.read(settingsProvider);
      expect(s.homeOrder, kHomeSections);
      expect(s.hiddenSections, isEmpty);
      expect((await SharedPreferences.getInstance()).getStringList('homeOrder'), kHomeSections);
    });
  });

  test('temps restant : dit simplement, minuit compris', () {
    final now = DateTime(2027, 1, 11, 22);
    expect(timeLeft(now.add(const Duration(seconds: 20)), now), 'maintenant');
    expect(timeLeft(now.add(const Duration(minutes: 25)), now), 'dans 25 min');
    expect(timeLeft(DateTime(2027, 1, 12, 0, 5), now), 'dans 2 h 05');
    expect(timeLeft(DateTime(2027, 1, 12, 14), now), 'demain');
    expect(timeLeft(DateTime(2027, 1, 15, 14), now), 'dans 4 jours');
  });

  group('Plan', () {
    testWidgets('constats groupés sous quatre titres, information indispensable en tête', (tester) async {
      final json = fixture('plan_v8');
      final c = json['content'] as Map<String, dynamic>;
      c['findings'] = [...c['findings'] as List, {'state': 'obstacle', 'topic': 'Signalement', 'text': 'Travaux, signalé récemment.', 'source': 'Signalé par une personne, non vérifié', 'action': {'label': 'Appeler le lieu', 'phone': '01 00 00 00 00'}, 'essential': false}];
      await pumpApp(tester, location: '/plans/p1', repoOverride: FakeRepository()..planJson = json);
      expect(find.byKey(const Key('plan-headline')), findsOneWidget);
      expect(find.textContaining('Information indispensable manquante'), findsOneWidget);
      for (final t in ['Obstacles', 'Informations manquantes', 'Incertain', 'Vérifié']) {
        await _show(tester, find.text(t));
      }
      await _show(tester, find.textContaining('Appeler le lieu · 01 00 00 00 00'), delta: -200);
      expect(find.text('Signalé par une personne, non vérifié'), findsOneWidget);
      // Les constats remplacent la liste de raisons : rien n'est dit deux fois.
      expect(find.textContaining('• Durée de trajet forfaitaire'), findsNothing);
      expect(find.textContaining(RegExp('accessible garanti', caseSensitive: false)), findsNothing);
    });

    testWidgets('ancien plan sans constats : les raisons d’origine restent lisibles', (tester) async {
      await pumpApp(tester, location: '/plans/p1');
      expect(find.textContaining('• Une routine fixe'), findsOneWidget);
      expect(find.text('Ce que l’on sait'), findsNothing);
    });

    testWidgets('le nom du lieu n’est pas répété dans le titre', (tester) async {
      final json = fixture('plan_v8')..['title'] = 'Restaurant — Chez Margot · samedi 2 janvier';
      ((json['content'] as Map)['place'] as Map)
        ..['name'] = 'Chez Margot'
        ..['event'] = null;
      await pumpApp(tester, location: '/plans/p1', repoOverride: FakeRepository()..planJson = json);
      expect(find.text('Restaurant · samedi 2 janvier'), findsOneWidget);
      expect(find.text('Chez Margot'), findsOneWidget);
    });

    testWidgets('un imprévu : deux cases, des solutions, un choix explicite qui ouvre le brouillon', (tester) async {
      final json = fixture('plan_v8')..['date'] = _iso(const Duration(days: 2));
      final repo = FakeRepository()..planJson = json;
      final h = await pumpApp(tester, location: '/plans/p1', repoOverride: repo);
      await _show(tester, find.text('Un imprévu ?'));
      await tester.tap(find.text('Un imprévu ?'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(find.ancestor(of: find.text('Chercher des solutions'), matching: find.byWidgetPredicate((w) => w is FilledButton))).onPressed, isNull);
      await tester.tap(find.text('Mon transport'));
      await tester.tap(find.text('Le lieu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chercher des solutions'));
      await tester.pumpAndSettle();
      final id = json['id'];
      expect(repo.calls, contains('fallbacks:$id:transport,place'));
      expect(repo.calls.any((c) => c.startsWith('applyFallback')), isFalse);
      expect(find.text('2 solutions possibles'), findsOneWidget);
      // Solution disparue entre-temps : dite, et les anciennes propositions s'effacent.
      await _show(tester, find.text('Choisir cette solution').first);
      await tester.tap(find.text('Choisir cette solution').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('Cette solution n’est plus possible'), findsOneWidget);
      expect(find.text('2 solutions possibles'), findsNothing);
      repo.planJson = null;
      await tester.tap(find.text('Chercher des solutions'));
      await tester.pumpAndSettle();
      await _show(tester, find.text('Choisir cette solution').first);
      await tester.tap(find.text('Choisir cette solution').first);
      await tester.pumpAndSettle();
      expect(h.router.state.uri.path, '/plans/repli');
    });

    testWidgets('brouillon de repli : dit qu’il remplacera le plan d’origine', (tester) async {
      final json = fixture('plan_v8')..['replacesId'] = 'p0';
      await pumpApp(tester, location: '/plans/p1', repoOverride: FakeRepository()..planJson = json);
      expect(find.textContaining('Votre plan d’origine ne change pas tant que vous ne validez pas'), findsOneWidget);
    });

    testWidgets('aucune solution : dit, avec une suite possible', (tester) async {
      final repo = FakeRepository()..fallbacksJson = {'issues': ['place'], 'placeGone': true, 'solutions': <Map>[], 'excluded': ['2 solutions écartées : elles tombaient pendant un soin.'], 'note': 'Aucune solution trouvée avec les informations connues d’UNLIMITED.'};
      await pumpApp(tester, location: '/plans/p1/imprevu', repoOverride: repo);
      await tester.tap(find.text('Le lieu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chercher des solutions'));
      await tester.pumpAndSettle();
      expect(find.text('Aucune solution trouvée'), findsOneWidget);
      expect(find.textContaining('pendant un soin'), findsOneWidget);
      await _show(tester, find.text('Préparer une autre sortie'));
    });

    testWidgets('trajet : période périmée dite, jamais présentée comme actuelle', (tester) async {
      final json = fixture('plan_travel');
      (((json['content'] as Map)['travel'] as Map)['source'] as Map)
        ..['validFrom'] = '20200101'
        ..['validTo'] = '20200301';
      await pumpApp(tester, location: '/plans/travel', repoOverride: FakeRepository()..planJson = json);
      await _show(tester, find.textContaining('Horaires périmés depuis le 01/03/2020'));
    });
  });

  group('Mode essai', () {
    DemoData demo(DateTime now) => DemoData(jsonDecode(File('assets/demo/snapshot.json').readAsStringSync()) as Map<String, dynamic>, () => now);
    test('un imprévu : solution enregistrée, brouillon, puis remplacement à la validation', () {
      final raw = jsonDecode(File('assets/demo/snapshot.json').readAsStringSync()) as Map<String, dynamic>;
      final d = demo(DateTime.parse('${raw['monday']}T10:00:00').add(const Duration(days: 1)));
      final plan = ((d.handle('GET', '/planner/plans', {}, {}).$2 as Map)['items'] as List).first as Map;
      final path = '/planner/plans/${plan['id']}';
      final r = d.handle('POST', '$path/fallbacks', {}, {'issues': ['transport']}).$2 as Map;
      final s = (r['solutions'] as List).first as Map;
      final (status, draft) = d.handle('POST', '$path/fallbacks/apply', {}, {'issues': ['transport'], 'solutionId': s['id']});
      expect(status, 201);
      expect((draft as Map)['replacesId'], plan['id']);
      expect((d.handle('GET', path, {}, {}).$2 as Map)['status'], 'DRAFT');
      expect(d.handle('POST', '/planner/plans/${draft['id']}/confirm', {}, {}).$1, 200);
      expect((d.handle('GET', path, {}, {}).$2 as Map)['status'], 'CANCELLED');
      final home = d.handle('GET', '/home', {}, {}).$2 as Map;
      expect((home['upcomingPlans'] as List).map((p) => (p as Map)['id']), [draft['id']]);
      expect((home['toConfirm'] as List).any((t) => (t as Map)['kind'] == 'plan_open'), isTrue);
      // Deux imprévus à la fois : pas de réponse inventée.
      final both = d.handle('POST', '/planner/plans/${draft['id']}/fallbacks', {}, {'issues': ['transport', 'place']}).$2 as Map;
      expect(both['solutions'], isEmpty);
      expect(both['note'], contains('mode essai'));
    });
  });
}
