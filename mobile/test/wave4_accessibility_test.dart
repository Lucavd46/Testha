import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/repository.dart';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show mine, sam;
import 'together_v4_test.dart' show populatedTogether;
import 'wave3_test.dart' show Wave3Repository;

const _lina = TogetherProfile(id: '33333333-3333-4333-8333-333333333333', alias: 'Lina', interests: ['cinema']);
final _soon = DateTime.now().add(const Duration(days: 4));

/// Listes à plusieurs éléments : c'est là que des boutons deviennent indiscernables.
FakeRepository crowdedTogether() {
  final repo = populatedTogether();
  final o = repo.groups.first.outings.first;
  TogetherGroupOuting other(String? decision) => TogetherGroupOuting(id: 'o2', title: 'Musée', location: 'Nancy', startAt: _soon, status: 'OPEN', going: 0, notGoing: 0, myDecision: decision, canManage: true);
  final g = repo.groups.first;
  repo
    ..directoryData = const TogetherDirectory(items: [sam, _lina])
    ..groups = [
      TogetherGroup(id: 'g1', name: g.name, owner: g.owner, isOwner: true, state: 'ACTIVE', membersCanPropose: true, memberCount: 3, openPolls: 2, members: g.members, outings: [o, other(null)]),
    ]
    ..polls = [
      ...repo.polls,
      const TogetherPoll(id: 'poll3', kind: 'ACTIVITY', title: 'Quelle envie ?', canManage: true, voters: 0, options: [TogetherPollOption(id: 'e', label: 'Concert', votes: 0), TogetherPollOption(id: 'f', label: 'Musée', votes: 0)]),
    ]
    ..togetherData = TogetherDashboard(me: mine, ageDeclared: true, connections: const [
      TogetherConnection(id: 'c1', state: 'FRIEND', profile: sam), TogetherConnection(id: 'c2', state: 'FRIEND', profile: _lina),
      TogetherConnection(id: 'c3', state: 'INCOMING', profile: TogetherProfile(id: 'y', alias: 'Inès', interests: [])),
      TogetherConnection(id: 'c4', state: 'INCOMING', profile: TogetherProfile(id: 'z', alias: 'Hugo', interests: [])),
    ], blocks: const [TogetherBlock(id: 'b', alias: 'Marc'), TogetherBlock(id: 'b2', alias: 'Paul')], sanction: _warning)
    ..sanctions = [_warning, TogetherSanction(id: 's2', kind: 'RESTRICTION', reason: 'SPAM', createdAt: DateTime(2026, 11, 2, 9), endsAt: DateTime(2026, 11, 9, 9), state: 'ENDED', canAppeal: true)]
    ..moderation = {
      'contributions': [for (final n in ['Musée A', 'Musée B']) {'id': n, 'key': 'ELEVATOR', 'value': 'yes · $n', 'createdAt': '2026-12-20T10:00:00.000Z', 'place': {'name': n, 'city': 'Nancy'}}],
    };
  return repo;
}

final _warning = TogetherSanction(id: 's1', kind: 'WARNING', reason: 'HARASSMENT', explanation: 'Messages insistants.', createdAt: DateTime(2026, 12, 20, 10), canAppeal: true);

/// Parcourt tout l'écran et rassemble les défauts.
Future<Set<String>> _audit(WidgetTester tester) async {
  final found = <String>{};
  for (var i = 0; i < 40; i++) {
    found
      ..addAll(ambiguousNames(tester).map((s) => 'nom en double : $s'))
      ..addAll(unreachable(tester));
    final list = find.byType(Scrollable);
    if (list.evaluate().isEmpty) break;
    final before = tester.state<ScrollableState>(list.first).position.pixels;
    await tester.drag(list.first, const Offset(0, -300), warnIfMissed: false);
    await tester.pumpAndSettle();
    if (tester.state<ScrollableState>(list.first).position.pixels == before) break;
  }
  return found;
}

void main() {
  group('chaque contrôle a un nom, un focus et ne se confond avec aucun autre', () {
    const general = ['/home', '/explore', '/explore?tab=events', '/places/x', '/places/real', '/plans/p', '/planner', '/calendar', '/profile', '/assistant',
      '/events/e1', '/profile/needs', '/profile/display', '/profile/privacy', '/profile/mobility', '/profile/sessions', '/profile/consents', '/profile/region',
      '/life/routines', '/life/helpers', '/life/settings', '/life/share', '/pass', '/pass/edit', '/pass/share'];
    const together = ['/together', '/together/edit', '/together/discover', '/together/rules', '/together/sanctions', '/together/sanctions/s1/appeal', '/together/groups',
      '/together/groups/g1', '/together/groups/g1?section=polls', '/together/groups/g1?section=members', '/together/groups/g1/chat', '/together/groups/g1/outings/o1',
      '/together/groups/g1/poll', '/together/groups/g1/sharing', '/together/thread/c1', '/together/notifications', '/moderation'];
    const wave3 = ['/admin', '/admin/cases/c', '/assistant/briefing', '/assistant/settings', '/profile/autonomy'];
    final all = <(String, FakeRepository Function())>[
      for (final r in general) (r, FakeRepository.new), for (final r in together) (r, crowdedTogether), for (final r in wave3) (r, Wave3Repository.new),
    ];
    for (final (route, repo) in all) {
      testWidgets(route, (tester) async {
        final handle = tester.ensureSemantics();
        await pumpApp(tester, location: route, repoOverride: repo());
        expect(find.byType(Scaffold), findsWidgets);
        expect(find.textContaining('Page Not Found'), findsNothing); // Une route mal écrite ne doit pas passer pour un écran sain.
        expect(await _audit(tester), isEmpty);
        handle.dispose();
      });
    }
  });

  group('clavier et contacteur', () {
    testWidgets('Explorer : Tab atteint une carte de lieu, son nom est annoncé avec le focus, Entrée l’ouvre', (tester) async {
      final handle = tester.ensureSemantics();
      final h = await pumpApp(tester, location: '/explore');
      final card = find.semantics.byPredicate((n) => n.label.startsWith('Musée Lorrain,') || n.label.contains('lieu réel, source'));
      expect(card, findsWidgets);
      var focused = '';
      for (var i = 0; i < 60 && !focused.contains('lieu réel, source'); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        focused = _focusedName(tester);
      }
      expect(focused, contains('lieu réel, source'));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(h.router.routerDelegate.currentConfiguration.matches.last.matchedLocation, startsWith('/places/'));
      handle.dispose();
    });

    for (final route in ['/home', '/together', '/together/sanctions', '/calendar', '/profile']) {
      testWidgets('Tab ne reste jamais bloqué : $route', (tester) async {
        final handle = tester.ensureSemantics();
        await pumpApp(tester, location: route, repoOverride: crowdedTogether());
        final visited = <FocusNode>[];
        for (var i = 0; i < 150; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
          final node = FocusManager.instance.primaryFocus!;
          expect(visited.isEmpty || visited.last != node, isTrue, reason: 'le focus ne bouge plus sur ${_focusedName(tester)}');
          if (visited.contains(node)) break; // Le tour est complet.
          visited.add(node);
        }
        expect(visited.length, greaterThan(1));
        handle.dispose();
      });
    }
  });

  testWidgets('fiche d’un lieu : le titre est un en-tête sans la pastille « démonstration »', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(tester, location: '/places/x');
    final headers = find.semantics.byPredicate((n) => n.getSemanticsData().flagsCollection.isHeader).evaluate().map((n) => n.label).toList();
    expect(headers, contains('Le Comptoir Vert'));
    expect(headers.where((l) => l.contains('démonstration')), isEmpty);
    expect(find.bySemanticsLabel(RegExp('Donnée de démonstration, fictive')), findsWidgets);
    handle.dispose();
  });

  group('écrans de la vague 4', () {
    const routes = ['/together', '/together/edit', '/together/rules', '/together/sanctions', '/together/sanctions/s1/appeal', '/moderation'];
    for (final route in routes) {
      for (final dark in [false, true]) {
        testWidgets('contraste, zones tactiles, libellés (${dark ? 'sombre' : 'clair'}) : $route', (tester) async {
          final handle = tester.ensureSemantics();
          await pumpApp(tester, location: route, repoOverride: crowdedTogether(), platformBrightness: dark ? Brightness.dark : Brightness.light);
          for (var i = 0; i < 12; i++) {
            await expectAccessibleScreen(tester);
            await tester.drag(find.byType(Scrollable).first, const Offset(0, -260), warnIfMissed: false);
            await tester.pumpAndSettle();
          }
          handle.dispose();
        });
      }
      testWidgets('320 dp, texte 200 %, contraste élevé : $route', (tester) async {
        await pumpApp(tester, location: route, repoOverride: crowdedTogether(), textScale: 2, size: const Size(320, 640), prefs: {'highContrast': true});
        for (var i = 0; i < 20; i++) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -260), warnIfMissed: false);
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      });
    }
  });
}

String _focusedName(WidgetTester tester) => find.semantics
    .byPredicate((n) => n.getSemanticsData().flagsCollection.isFocused.toString().endsWith('isTrue'))
    .evaluate().map((n) => n.getSemanticsData().label).join(' ');
