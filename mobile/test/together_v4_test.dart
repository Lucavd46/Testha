import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/models.dart';
import 'package:unlimited/core/api/repository.dart';
import 'package:unlimited/features/together/activity.dart';
import 'helpers.dart';
import 'together_test.dart' show mine, reveal, sam;

final _soon = DateTime.now().add(const Duration(days: 4));
const _place = TogetherPlace(id: 'p1', name: 'Salle des Lilas', city: 'Nancy', isDemo: true, accessLevel: 'partial');

TogetherGroupOuting _outing({String? decision, bool manage = true}) => TogetherGroupOuting(
  id: 'o1', title: 'Concert de jazz du samedi soir', location: 'Salle des Lilas', startAt: _soon, status: 'OPEN', going: 2, notGoing: 1, myDecision: decision, canManage: manage, place: _place);

TogetherGroup _group({int unread = 3}) => TogetherGroup(
  id: 'g1', name: 'Les sorties du samedi', owner: mine, isOwner: true, state: 'ACTIVE', unread: unread, memberCount: 3, openPolls: 1, membersCanPropose: true,
  nextOuting: TogetherNextOuting(id: 'o1', title: 'Concert de jazz du samedi soir', startAt: _soon),
  outings: [_outing()],
  members: const [
    TogetherGroupMember(id: 'm1', profile: mine, mine: true, isOwner: true, state: 'ACTIVE'),
    TogetherGroupMember(id: 'm2', profile: sam, mine: false, isOwner: false, state: 'ACTIVE', shared: [TogetherShare('AVAILABILITY', 'Plutôt le samedi après-midi')]),
    TogetherGroupMember(id: 'm3', profile: TogetherProfile(id: 'x', alias: 'Lina', interests: []), mine: false, isOwner: false, state: 'INVITED'),
  ]);

FakeRepository _repo() => populatedTogether();

/// Dépôt rempli, partagé avec l'audit d'accessibilité de la vague 4.
FakeRepository populatedTogether() => FakeRepository()
  ..togetherData = const TogetherDashboard(me: mine, connections: [
    TogetherConnection(id: 'c1', state: 'FRIEND', profile: sam, unread: 2),
    TogetherConnection(id: 'c2', state: 'INCOMING', profile: TogetherProfile(id: 'y', alias: 'Inès', interests: ['cinema'])),
  ], blocks: [TogetherBlock(id: 'b', alias: 'Marc')])
  ..groups = [_group()]
  ..threadData = TogetherThread(peer: sam, messages: [TogetherMessage(id: 'm1', mine: false, content: 'Salut, on sort ?', createdAt: DateTime(2026, 12, 21, 12))])
  ..groupMessages = [
    TogetherGroupMessage(id: 'gm2', mine: false, author: 'Sam', content: 'On se retrouve devant l’entrée principale, à côté de l’arrêt de tram.', createdAt: DateTime(2026, 12, 21, 12, 5), canDelete: true),
    TogetherGroupMessage(id: 'gm1', mine: true, author: 'Alex', content: 'Bonjour à tous', createdAt: DateTime(2026, 12, 21, 12), canDelete: true),
  ]
  ..polls = [
    TogetherPoll(id: 'poll1', kind: 'DATE', title: 'Quand sortons-nous ?', canManage: true, voters: 2, options: [
      TogetherPollOption(id: 'a', label: '', startAt: _soon, votes: 2, mine: true),
      TogetherPollOption(id: 'b', label: '', startAt: _soon.add(const Duration(days: 1)), votes: 1),
    ]),
    const TogetherPoll(id: 'poll2', kind: 'PLACE', title: 'Où allons-nous ?', multiple: false, closed: true, canManage: true, voters: 2, options: [
      TogetherPollOption(id: 'c', label: 'Salle des Lilas', place: _place, votes: 2),
      TogetherPollOption(id: 'd', label: 'Au parc', votes: 0),
    ]),
  ]
  ..outingDetail = TogetherOutingDetail(
    outing: _outing(), groupName: 'Les sorties du samedi',
    access: TogetherAccess(address: '1 rue Fictive', openReports: 1, needs: [
      NeedCheck.fromJson({'need': 'STEP_FREE', 'label': 'Entrée sans marche', 'result': 'met', 'status': 'DECLARED'}),
      NeedCheck.fromJson({'need': 'TOILET', 'label': 'Toilettes adaptées', 'result': 'unknown'}),
    ]),
    tasks: const [
      TogetherTask(id: 't1', label: 'Réserver les places', canDelete: true),
      TogetherTask(id: 't2', label: 'Appeler la salle', assignee: 'Alex', mine: true),
      TogetherTask(id: 't3', label: 'Prévoir le retour', assignee: 'Sam', done: true),
    ],
    rides: const [TogetherRide(id: 'r1', kind: 'OFFER', alias: 'Sam', location: 'Gare de Nancy', seats: 2, seatsLeft: 1)],
  )
  ..activityData = TogetherActivity(unreadMessages: 5, items: [
    TogetherActivityItem(key: 'message:c1', kind: 'MESSAGE', title: 'Sam', count: 2, at: DateTime(2026, 12, 21, 12), connectionId: 'c1'),
    TogetherActivityItem(key: 'poll:poll1', kind: 'POLL', title: 'Quand sortons-nous ?', at: DateTime(2026, 12, 21, 11), groupId: 'g1'),
  ]);

void main() {
  testWidgets('accueil Together : prochaine sortie, à voir, non lus', (tester) async {
    await pumpApp(tester, location: '/together', repoOverride: _repo());
    expect(find.text('Votre prochaine sortie'), findsOneWidget);
    await reveal(tester, find.text('2 nouveaux messages de Sam'));
    await reveal(tester, find.text('Sondage à compléter : Quand sortons-nous ?'));
    await tester.tap(find.text('Sondage à compléter : Quand sortons-nous ?'));
    await tester.pumpAndSettle();
    await reveal(tester, find.text('Décider ensemble'));
    expect(find.text('Décider ensemble'), findsOneWidget);
  });

  testWidgets('hors ligne : le dernier contenu reste affiché avec un avertissement', (tester) async {
    final repo = _repo();
    await pumpApp(tester, location: '/together/groups/g1', repoOverride: repo);
    repo.togetherOffline = true;
    await tester.tap(find.byTooltip('Actualiser le groupe'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pas à jour'), findsOneWidget);
    expect(find.text('Les sorties du samedi'), findsOneWidget);
  });

  testWidgets('accès retiré : la discussion affichée disparaît immédiatement', (tester) async {
    final repo = _repo();
    await pumpApp(tester, location: '/together/groups/g1/chat', repoOverride: repo);
    expect(find.text('Bonjour à tous'), findsOneWidget);
    expect(repo.calls, contains('readGroup:g1:gm2'));
    repo.groups = const [];
    await tester.tap(find.byTooltip('Actualiser'));
    await tester.pumpAndSettle();
    expect(find.text('Bonjour à tous'), findsNothing);
    expect(find.text('Groupe indisponible'), findsOneWidget);
  });

  testWidgets('discussion : réponse rapide modifiable, puis envoi', (tester) async {
    final repo = _repo();
    await pumpApp(tester, location: '/together/groups/g1/chat', repoOverride: repo);
    await tester.tap(find.byTooltip('Réponses rapides'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Oui, avec plaisir !'));
    await tester.pumpAndSettle();
    expect(repo.calls.where((c) => c.startsWith('sendGroup')), isEmpty, reason: 'rien ne part sans appui sur Envoyer');
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('sendGroup:g1:Oui, avec plaisir !'));
    expect(find.text('Message envoyé'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
  });

  testWidgets('brouillon conservé en quittant la discussion', (tester) async {
    final h = await pumpApp(tester, location: '/together/groups/g1/chat', repoOverride: _repo());
    await tester.enterText(find.byType(TextField), 'À demain');
    h.router.go('/together');
    await tester.pumpAndSettle();
    h.router.go('/together/groups/g1/chat');
    await tester.pumpAndSettle();
    expect(find.text('À demain'), findsOneWidget);
  });

  testWidgets('sondage : voter en un appui, puis créer la sortie depuis le résultat', (tester) async {
    final repo = _repo();
    await pumpApp(tester, location: '/together/groups/g1?section=polls', repoOverride: repo);
    final options = find.byIcon(Icons.check_box_outline_blank_rounded);
    await reveal(tester, options);
    await tester.tap(options);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('vote:poll1:a,b'));
    final plan = find.text('Créer la sortie : Salle des Lilas');
    await reveal(tester, plan);
    await tester.tap(plan);
    await tester.pumpAndSettle();
    expect(find.text('Nouvelle sortie'), findsOneWidget);
    expect(find.text('Salle des Lilas'), findsOneWidget);
    expect(find.text('Accessibilité partielle'), findsOneWidget);
  });

  testWidgets('nouveau sondage : deux idées suffisent', (tester) async {
    final repo = _repo();
    await pumpApp(tester, location: '/together/groups/g1/poll', repoOverride: repo);
    final send = find.widgetWithText(FilledButton, 'Envoyer le sondage');
    expect(tester.widget<ButtonStyleButton>(find.ancestor(of: find.text('Envoyer le sondage'), matching: find.bySubtype<ButtonStyleButton>())).onPressed, isNull);
    for (final idea in ['Concert', 'Musée']) {
      await reveal(tester, find.text(idea));
      await tester.tap(find.text(idea));
      await tester.pumpAndSettle();
    }
    await tester.tap(send.evaluate().isEmpty ? find.text('Envoyer le sondage') : send);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('createPoll:ACTIVITY:Que faisons-nous ?:true:Concert|Musée'));
  });

  testWidgets('sortie : accessibilité inconnue affichée, tâche volontaire, trajet sans préremplissage', (tester) async {
    final repo = _repo();
    await pumpApp(tester, location: '/together/groups/g1/outings/o1', repoOverride: repo);
    await reveal(tester, find.text('Pour vous, visible par vous seul·e'));
    expect(find.text('Toilettes adaptées : inconnu, à confirmer'), findsOneWidget);
    await reveal(tester, find.text('Je m’en occupe'));
    await tester.tap(find.text('Je m’en occupe'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('task:t1:claim'));
    await reveal(tester, find.text('Demander une place'));
    await tester.tap(find.text('Demander une place'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('rideRequest:r1'));
    await reveal(tester, find.text('Je propose des places'));
    await tester.tap(find.text('Je propose des places'));
    await tester.pumpAndSettle();
    final meeting = find.widgetWithText(TextField, 'Lieu public de rendez-vous');
    await reveal(tester, meeting);
    expect(tester.widget<TextField>(meeting).controller!.text, isEmpty);
    await tester.enterText(meeting, 'Gare');
    await tester.pumpAndSettle();
    await reveal(tester, find.text('Publier pour le groupe'));
    await tester.tap(find.text('Publier pour le groupe'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('ride:OFFER:1:Gare:null'));
  });

  testWidgets('partage choisi : rien de prérempli, accord exigé et redemandé après modification', (tester) async {
    final repo = _repo();
    await pumpApp(tester, location: '/together/groups/g1/sharing', repoOverride: repo);
    final about = find.widgetWithText(TextField, 'À propos de moi');
    expect(tester.widget<TextField>(about).controller!.text, isEmpty);
    await tester.enterText(about, 'J’aime le jazz');
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Partager avec ce groupe');
    await reveal(tester, save);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await reveal(tester, find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await reveal(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('sharing:g1:ABOUT=J’aime le jazz'));
  });

  group('notifications', () {
    Future<void> newMessage(Harness h) async {
      final a = h.repo.activityData!;
      h.repo.activityData = TogetherActivity(prefs: a.prefs, items: [
        TogetherActivityItem(key: 'message:c1', kind: 'MESSAGE', title: 'Sam', count: 3, at: DateTime(2026, 12, 21, 13), connectionId: 'c1'), ...a.items.skip(1),
      ]);
      await h.container.read(togetherActivityProvider.notifier).refresh();
    }

    testWidgets('désactivées par défaut', (tester) async {
      final h = await pumpApp(tester, repoOverride: _repo());
      await newMessage(h);
      expect(h.alerts.shown, isEmpty);
    });

    testWidgets('texte générique par défaut, une seule fois par nouveauté', (tester) async {
      final h = await pumpApp(tester, repoOverride: _repo(), prefs: {'togetherAlerts': true});
      expect(h.alerts.shown, isEmpty, reason: 'ce qui attendait déjà n’alerte pas au démarrage');
      await newMessage(h);
      await h.container.read(togetherActivityProvider.notifier).refresh();
      expect(h.alerts.shown.single.body, 'Du nouveau dans Together');
      expect(h.alerts.shown.toString(), isNot(contains('Sam')));
    });

    testWidgets('pseudos affichés seulement sur choix', (tester) async {
      final repo = _repo();
      final h = await pumpApp(tester, repoOverride: repo, prefs: {'togetherAlerts': true});
      repo.activityData = TogetherActivity(items: repo.activityData!.items, prefs: const TogetherPrefs(showDetails: true));
      await newMessage(h);
      expect(h.alerts.shown.single.body, '3 nouveaux messages de Sam');
    });

    testWidgets('aucune alerte pendant les heures calmes', (tester) async {
      final repo = _repo();
      final h = await pumpApp(tester, repoOverride: repo, prefs: {'togetherAlerts': true});
      final now = DateTime.now();
      String at(int delta) => '${((now.hour + delta) % 24).toString().padLeft(2, '0')}:00';
      repo.activityData = TogetherActivity(items: repo.activityData!.items, prefs: TogetherPrefs(quietStart: at(-1), quietEnd: at(2)));
      await newMessage(h);
      expect(h.alerts.shown, isEmpty);
    });

    test('heures calmes à cheval sur minuit', () {
      const p = TogetherPrefs(quietStart: '22:00', quietEnd: '08:00');
      expect(p.isQuietAt(DateTime(2026, 1, 1, 23)), isTrue);
      expect(p.isQuietAt(DateTime(2026, 1, 1, 7, 59)), isTrue);
      expect(p.isQuietAt(DateTime(2026, 1, 1, 8)), isFalse);
      expect(p.isQuietAt(DateTime(2026, 1, 1, 12)), isFalse);
    });

    testWidgets('réglage par type enregistré', (tester) async {
      final repo = _repo();
      await pumpApp(tester, location: '/together/notifications', repoOverride: repo);
      await reveal(tester, find.text('Sondages'));
      await tester.tap(find.text('Sondages'));
      await tester.pumpAndSettle();
      expect(repo.calls.where((c) => c.startsWith('prefs:') && c.contains('"polls":false')), hasLength(1));
    });
  });

  const routes = {
    'accueil': '/together', 'groupes': '/together/groups', 'sorties': '/together/groups/g1', 'sondages': '/together/groups/g1?section=polls',
    'membres': '/together/groups/g1?section=members', 'discussion': '/together/groups/g1/chat', 'message privé': '/together/thread/c1',
    'organisation': '/together/groups/g1/outings/o1', 'nouveau sondage': '/together/groups/g1/poll', 'partage': '/together/groups/g1/sharing',
    'notifications': '/together/notifications',
  };
  Future<void> browse(WidgetTester tester, {bool guidelines = false}) async {
    if (guidelines) await expectAccessibleScreen(tester);
    final list = find.byType(Scrollable).first;
    for (var i = 0; i < 25; i++) {
      final before = tester.state<ScrollableState>(list).position.pixels;
      await tester.drag(list, const Offset(0, -260), warnIfMissed: false);
      await tester.pumpAndSettle();
      if (guidelines) await expectAccessibleScreen(tester);
      if (tester.state<ScrollableState>(list).position.pixels == before) break;
    }
    expect(tester.takeException(), isNull);
  }

  for (final e in routes.entries) {
    testWidgets('contraste, zones tactiles et libellés, clair : ${e.key}', (tester) async {
      final s = tester.ensureSemantics();
      await pumpApp(tester, location: e.value, repoOverride: _repo());
      await browse(tester, guidelines: true);
      s.dispose();
    });
    testWidgets('contraste, zones tactiles et libellés, sombre : ${e.key}', (tester) async {
      final s = tester.ensureSemantics();
      await pumpApp(tester, location: e.value, repoOverride: _repo(), platformBrightness: Brightness.dark);
      await browse(tester, guidelines: true);
      s.dispose();
    });
    testWidgets('contraste élevé : ${e.key}', (tester) async {
      await pumpApp(tester, location: e.value, repoOverride: _repo(), prefs: {'highContrast': true});
      await browse(tester);
    });
    testWidgets('320 dp, texte 200 % : ${e.key}', (tester) async {
      await pumpApp(tester, location: e.value, repoOverride: _repo(), textScale: 2, size: const Size(320, 640));
      await browse(tester);
    });
  }
  for (final loc in ['/together/groups/g1/chat', '/together/thread/c1']) {
    testWidgets('clavier ouvert, 320 dp, texte 200 % : $loc', (tester) async {
      await pumpApp(tester, location: loc, repoOverride: _repo(), textScale: 2, size: const Size(320, 640));
      tester.view.viewInsets = const FakeViewPadding(bottom: 520);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
