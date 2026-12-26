import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/models.dart';
import 'package:unlimited/core/api/repository.dart';
import 'package:unlimited/core/demo/demo_server.dart';
import 'package:unlimited/features/together/activity.dart';
import 'dart:convert';
import 'dart:io';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show mine, reveal, sam;
import 'together_v4_test.dart' show populatedTogether;

const _ines = TogetherProfile(id: 'y', alias: 'Inès', interests: ['cinema']);
const _lina = TogetherProfile(id: 'x', alias: 'Lina', interests: []);
final _soon = DateTime.now().add(const Duration(days: 4));
final _day = DateTime(2026, 12, 20, 10);

/// Groupe dont je suis simple membre : on peut le quitter.
TogetherGroup _asMember({String state = 'ACTIVE'}) => TogetherGroup(
  id: 'g1', name: 'Les sorties du samedi', owner: sam, isOwner: false, state: state, unread: 0, memberCount: 2, membersCanPropose: true,
  members: const [
    TogetherGroupMember(id: 'm1', profile: sam, mine: false, isOwner: true, state: 'ACTIVE'),
    TogetherGroupMember(id: 'm2', profile: mine, mine: true, isOwner: false, state: 'ACTIVE'),
  ]);

FakeRepository _repo() {
  final base = populatedTogether();
  final outing = base.outingDetail!.outing;
  TogetherGroupOuting other(String id, String status) => TogetherGroupOuting(id: id, title: 'Sortie $id', location: 'Parc fictif', startAt: _soon, status: status, going: 1, notGoing: 0, author: sam);
  return base
    ..groupMessages = [TogetherGroupMessage(id: 'gm2', mine: false, author: 'Sam', content: 'On se retrouve devant ?', createdAt: _day, profileId: sam.id)]
    ..outingDetail = TogetherOutingDetail(outing: other('o1', 'OPEN'), groupName: 'Les sorties du samedi', rides: [
      TogetherRide(id: 'r1', kind: 'OFFER', alias: 'Lina', location: 'Gare', seats: 2, seatsLeft: 1, profileId: _lina.id),
      const TogetherRide(id: 'r2', kind: 'OFFER', alias: 'Alex', location: 'Gare', seats: 2, seatsLeft: 1, mine: true, requests: [TogetherRideRequest(id: 'q1', alias: 'Lina', state: 'PENDING', profileId: 'x')]),
    ])
    ..invitations = TogetherInvitations(
      receivedContacts: [TogetherInvite(id: 'c2', title: 'Inès', person: _ines, createdAt: _day)],
      receivedGroups: [TogetherInvite(id: 'g9', title: 'Ciné du jeudi', person: _lina, createdAt: _day)],
      sentContacts: [TogetherInvite(id: 'c7', title: 'Noé', person: const TogetherProfile(id: 'n', alias: 'Noé', interests: []), createdAt: _day)],
      sentGroups: [TogetherInvite(id: 'g1', title: 'Les sorties du samedi', person: _lina, memberId: 'm3', createdAt: _day)],
    )
    ..visibility = const TogetherVisibility(preview: mine, contacts: ['Sam'], pending: 1, reviewName: 'Alexandra Fictive', reviewCount: 2, groups: [
      (id: 'g1', name: 'Les sorties du samedi', memberCount: 3, showRsvp: false, shared: [TogetherShare('AVAILABILITY', 'Plutôt le samedi')]),
      (id: 'g2', name: 'Musées', memberCount: 1, showRsvp: true, shared: []),
    ])
    ..summary = TogetherSummary(groupName: 'Les sorties du samedi',
      waiting: [(kind: 'OUTING', id: 'o2', title: 'Sortie o2', startAt: _soon), (kind: 'POLL', id: 'poll1', title: 'Quand ?', startAt: null)],
      confirmed: [TogetherSummaryOuting(outing: outing, attendees: const ['Sam'], others: 1, tasks: const [TogetherTask(id: 't', label: 'Réserver')], rides: const [TogetherRide(id: 'r', kind: 'OFFER', alias: 'Sam', location: 'Gare', seats: 2, seatsLeft: 1)])],
      upcoming: [TogetherSummaryOuting(outing: other('o2', 'OPEN'))], cancelled: [TogetherSummaryOuting(outing: other('o3', 'CANCELLED'))],
      closedPolls: const [(id: 'p', title: 'Où ?', voters: 2, winners: [TogetherPollOption(id: '', label: 'Au parc', votes: 1), TogetherPollOption(id: '', label: 'Au musée', votes: 1)])])
    ..ideas = TogetherIdeas(canPropose: true, city: 'Nancy', cityFrom: 'PROFILE', items: [
      const TogetherIdea(id: 'i1', kind: 'PLACE', why: 'Vous avez indiqué aimer les concerts.', title: 'Salle des Lilas', location: 'Salle des Lilas', isDemo: true, place: TogetherPlace(id: 'p1', name: 'Salle des Lilas', city: 'Nancy', isDemo: true)),
      TogetherIdea(id: 'i2', kind: 'EVENT', why: 'Vous et un autre membre avez indiqué aimer les concerts.', title: 'Festival fictif', location: 'Place fictive', startAt: _soon, allDay: true, isDemo: true),
    ])
    ..memberReports = [MyReport(id: 'a', subject: 'HARASSMENT', state: 'IN_PROGRESS', createdAt: _day), MyReport(id: 'b', subject: 'SPAM', state: 'DONE', createdAt: _day, closedAt: _day)]
    ..placeReports = [MyReport(id: 'c', subject: 'ELEVATOR_OUT_OF_ORDER', place: 'Musée fictif', state: 'RECEIVED', createdAt: _day)];
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

const _screens = {
  'invitations': '/together/invitations', 'visibilité': '/together/visibility', 'signalements': '/together/reports',
  'idées': '/together/groups/g1/ideas', 'récapitulatif': '/together/groups/g1/summary', 'sortie': '/together/groups/g1/outings/o1', 'relecture': '/moderation/texts',
};
class _OwnTexts extends FakeRepository {
  @override
  Future<PlaceDetail> place(String id) async {
    final j = fixture('place_detail');
    Map<String, dynamic> review(String id, String? status, String? reason) => {
      'id': id, 'author': 'Alex', 'rating': 4, 'accessibilityRating': null, 'comment': 'Texte $id', 'criteria': <String, dynamic>{}, 'mine': status != null,
      'createdAt': '2026-12-20T10:00:00.000Z', 'textStatus': status, 'textReason': reason,
    };
    return PlaceDetail.fromJson({...j, 'reviews': [review('attente', 'PENDING', null), review('refus', 'REJECTED', 'Nomme une personne.'), review('autre', null, null)]});
  }
}

Map<String, dynamic> _text(String id, {Map? claim}) => {
  'id': id, 'kind': 'REVIEW', 'text': 'Entrée facile $id.', 'version': 'v-$id', 'rating': 4, 'type': null, 'createdAt': '2026-12-20T10:00:00.000Z', 'place': {'name': 'Musée $id', 'city': 'Nancy'}, 'claim': claim,
};
FakeRepository _withTexts() => _repo()..moderation = {'texts': [_text('t1'), _text('t2', claim: {'mine': false, 'until': '2026-12-26T10:30:00.000Z'}), _text('t3', claim: {'mine': true, 'until': '2026-12-26T10:30:00.000Z'})]};

void main() {
  // Écran très haut : tout le contenu est contrôlé d'un coup, sans élément coupé par le défilement.
  group('accessibilité', () {
    for (final e in _screens.entries) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %']) {
        testWidgets('${e.key}, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          await pumpApp(tester, location: e.value, repoOverride: _withTexts(), size: small ? const Size(320, 7000) : const Size(412, 4000), textScale: small ? 2 : 1,
              platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light, prefs: {if (mode == 'contraste élevé') 'highContrast': true});
          expect(tester.takeException(), isNull);
          expect(ambiguousNames(tester), isEmpty);
          expect(unreachable(tester), isEmpty);
          await expectAccessibleScreen(tester);
          h.dispose();
        });
      }
    }
  });

  testWidgets('invitations : accepter, refuser, annuler son envoi, contacts et groupes', (tester) async {
    final repo = _repo();
    await pumpApp(tester, location: '/together/invitations', repoOverride: repo);
    expect(find.text('Reçues (2)'), findsOneWidget);
    repo.invitations = TogetherInvitations(receivedGroups: repo.invitations.receivedGroups, sentContacts: repo.invitations.sentContacts, sentGroups: repo.invitations.sentGroups);
    await tester.tap(find.text('Accepter').first);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('acceptTogether:c2'));
    expect(find.text('Reçues (1)'), findsOneWidget, reason: 'compte à jour sans recharger');
    await _tap(tester, find.text('Annuler mon invitation').last);
    expect(repo.calls, contains('removeGroupMember:g1:m3'));
    await _tap(tester, find.text('Refuser').first);
    expect(repo.calls, contains('leaveGroup:g9'));
  });

  testWidgets('invitation retirée pendant que l’écran est ouvert : elle disparaît seule', (tester) async {
    final repo = _repo()..activityData = TogetherActivity(items: [TogetherActivityItem(key: 'contact:c2', kind: 'CONTACT_INVITE', title: 'Inès', at: _day)]);
    final h = await pumpApp(tester, location: '/together/invitations', repoOverride: repo);
    await h.container.read(togetherActivityProvider.notifier).refresh();
    await tester.pumpAndSettle();
    repo.invitations = const TogetherInvitations();
    repo.activityData = const TogetherActivity();
    await h.container.read(togetherActivityProvider.notifier).refresh();
    await tester.pumpAndSettle();
    expect(find.text('Reçues (0)'), findsOneWidget);
  });

  testWidgets('onglet Accueil : messages non lus annoncés, puis retirés après lecture', (tester) async {
    final repo = _repo();
    final sem = tester.ensureSemantics();
    final h = await pumpApp(tester, location: '/explore', repoOverride: repo);
    await h.container.read(togetherActivityProvider.notifier).refresh();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('5 messages non lus dans Together')), findsWidgets);
    repo.activityData = const TogetherActivity();
    await h.container.read(togetherActivityProvider.notifier).refresh();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('non lus dans Together')), findsNothing);
    sem.dispose();
  });

  group('bloquer, signaler, quitter en deux appuis', () {
    // Écran, bouton qui ouvre le menu, personne concernée.
    final cases = {
      'contact': ('/together', find.byTooltip('Options pour Sam'), sam),
      'conversation': ('/together/thread/c1', find.byTooltip('Options pour Sam'), sam),
      'message de groupe': ('/together/groups/g1/chat', find.byTooltip(RegExp('Options du message.*')), sam),
      'sortie': ('/together/groups/g1/outings/o1', find.byTooltip('Options pour Sam, sortie'), sam),
      'trajet': ('/together/groups/g1/outings/o1', find.byTooltip('Options pour Lina, trajet'), _lina),
      'demande de trajet': ('/together/groups/g1/outings/o1', find.byTooltip('Options pour Lina, demande de trajet'), _lina),
      'groupe': ('/together/groups/g1', find.byTooltip('Options du groupe'), sam),
      'invitation reçue': ('/together/invitations', find.byTooltip('Signaler ou bloquer Inès, Inès'), _ines),
      'invitation de groupe': ('/together/invitations', find.byTooltip('Signaler ou bloquer Lina, groupe Ciné du jeudi'), _lina),
    };
    for (final e in cases.entries) {
      testWidgets(e.key, (tester) async {
        final (path, button, person) = e.value;
        final repo = _repo()..groups = [_asMember()];
        await pumpApp(tester, location: path, repoOverride: repo);
        await _tap(tester, button);
        expect(find.textContaining('Signaler'), findsWidgets);
        await tester.tap(find.textContaining(RegExp('^Bloquer( ce contact| ${person.alias})?\$')));
        await tester.pumpAndSettle();
        expect(repo.calls.where((c) => c.startsWith('blockTogether')), isEmpty, reason: 'confirmation demandée');
        await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
        await tester.pumpAndSettle();
        expect(repo.calls, contains('blockTogether:${person.id}'));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('quitter un groupe depuis la barre du haut', (tester) async {
      final repo = _repo()..groups = [_asMember()];
      await pumpApp(tester, location: '/together/groups/g1', repoOverride: repo);
      await tester.tap(find.byTooltip('Options du groupe'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quitter le groupe'));
      await tester.pumpAndSettle();
      expect(find.text('Quitter ce groupe ?'), findsOneWidget);
    });
  });

  testWidgets('qui voit quoi : réglage du groupe et accord avant l’annuaire', (tester) async {
    final repo = _repo();
    await pumpApp(tester, location: '/together/visibility', repoOverride: repo);
    await _tap(tester, find.text('Apparaître dans l’annuaire'));
    expect(find.text('Apparaître dans l’annuaire ?'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(repo.calls.where((c) => c.startsWith('saveTogether')), isEmpty);
    await _tap(tester, find.text('Montrer mon pseudo quand je participe').first);
    expect(repo.calls, contains('showRsvp:g1:true'));
    await reveal(tester, find.textContaining('Alexandra Fictive'));
  });

  testWidgets('idée : la sortie est préremplie, heure à choisir, rien n’est envoyé', (tester) async {
    final repo = _repo()..groups = [_asMember()];
    await pumpApp(tester, location: '/together/groups/g1/ideas', repoOverride: repo);
    expect(find.textContaining('Vous avez indiqué aimer les concerts.'), findsOneWidget);
    await _tap(tester, find.text('Préparer cette sortie').last);
    expect(find.widgetWithText(TextField, 'Festival fictif'), findsOneWidget);
    expect(repo.calls.where((c) => c.toLowerCase().contains('outing')), isEmpty);
  });

  testWidgets('idée : le sondage est prérempli, il reste à compléter', (tester) async {
    final repo = _repo()..groups = [_asMember()];
    await pumpApp(tester, location: '/together/groups/g1/ideas', repoOverride: repo);
    await _tap(tester, find.text('Mettre dans un sondage').first);
    await reveal(tester, find.textContaining('Salle des Lilas'));
    expect(repo.calls.where((c) => c.toLowerCase().contains('poll')), isEmpty);
  });

  testWidgets('récapitulatif : ce qui m’attend d’abord, égalité dite, personnes masquées comptées', (tester) async {
    await pumpApp(tester, location: '/together/groups/g1/summary', repoOverride: _repo());
    final first = tester.getTopLeft(find.text('Dire si vous venez : Sortie o2')).dy;
    await reveal(tester, find.text('Participation : Sam, 1 autre.'));
    expect(first, lessThan(400));
    await reveal(tester, find.text('Égalité : Au parc, Au musée (1 voix)'));
  });

  testWidgets('signalements : reçu, en cours, traité, sans détail', (tester) async {
    await pumpApp(tester, location: '/together/reports', repoOverride: _repo());
    expect(find.textContaining('ni la décision prise'), findsOneWidget);
    for (final s in ['En cours', 'Traité', 'Reçu']) {
      await reveal(tester, find.text(s));
    }
  });

  testWidgets('Together fermé : message clair, blocage possible, aucune conversation', (tester) async {
    final repo = _repo()..togetherData = const TogetherDashboard(me: mine, closed: true, connections: [TogetherConnection(id: 'c1', state: 'FRIEND', profile: sam)]);
    await pumpApp(tester, location: '/together', repoOverride: repo);
    expect(find.text('Together n’est pas encore ouvert'), findsOneWidget);
    expect(find.text('Mes groupes privés'), findsNothing);
    await _tap(tester, find.byTooltip('Options pour Sam'));
    expect(find.text('Bloquer'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await reveal(tester, find.text('Mes signalements'));
  });

  group('relecture des textes', () {
    testWidgets('publier demande confirmation et envoie la version relue', (tester) async {
      final repo = _withTexts();
      await pumpApp(tester, location: '/moderation/texts', repoOverride: repo);
      await _tap(tester, find.text('Publier').first);
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('text:t1:v-t1:null'));
    });
    testWidgets('refuser exige un motif', (tester) async {
      final repo = _withTexts();
      await pumpApp(tester, location: '/moderation/texts', repoOverride: repo);
      await _tap(tester, find.text('Refuser').first);
      final ok = find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton));
      expect(tester.widget<FilledButton>(ok).onPressed, isNull);
      await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Ce texte nomme une personne.');
      await tester.pump();
      await tester.tap(ok);
      await tester.pumpAndSettle();
      expect(repo.calls, contains('text:t1:v-t1:Ce texte nomme une personne.'));
    });
    testWidgets('prise en charge par une autre personne : aucune action ; la mienne : libérer', (tester) async {
      final repo = _withTexts()..moderation = {'texts': [_text('t2', claim: {'mine': false, 'until': '2026-12-26T10:30:00.000Z'}), _text('t3', claim: {'mine': true, 'until': '2026-12-26T10:30:00.000Z'})]};
      await pumpApp(tester, location: '/moderation/texts', repoOverride: repo);
      expect(find.text('Prendre en charge'), findsNothing);
      await _tap(tester, find.text('Libérer'));
      expect(repo.calls, contains('release:texts:t3'));
      expect(find.text('Publier'), findsOneWidget);
    });
    testWidgets('accueil modération : fermeture et textes visibles', (tester) async {
      final repo = _withTexts();
      repo.overview = {...await FakeRepository().moderationOverview(), 'texts': {'count': 3, 'oldestAt': null, 'claimedByMe': 1}, 'launch': {'enabled': true, 'needsTeam': true, 'open': false}};
      await pumpApp(tester, location: '/moderation', repoOverride: repo);
      await reveal(tester, find.text('Together est fermé aux membres'));
      expect(find.text('Il faut au moins deux comptes de modération.'), findsOneWidget);
      await _tap(tester, find.text('Textes à relire'));
      expect(find.text('Publier'), findsWidgets);
    });
  });

  testWidgets('fiche d’un lieu : l’état de mon texte est affiché et annoncé', (tester) async {
    final sem = tester.ensureSemantics();
    await pumpApp(tester, location: '/places/p1', repoOverride: _OwnTexts());
    await reveal(tester, find.textContaining('en attente de relecture'));
    expect(find.bySemanticsLabel(RegExp('Texte attente.*en attente de relecture')), findsOneWidget);
    await reveal(tester, find.text('Votre texte n’est pas publié : Nomme une personne.'));
    await reveal(tester, find.text('Texte autre'));
    expect(find.bySemanticsLabel(RegExp('Texte autre.*relecture')), findsNothing);
    sem.dispose();
  });

  test('avis : état de relecture lu dans la réponse', () {
    final r = Review.fromJson({'id': 'r', 'author': 'Alex', 'rating': 4, 'comment': 'Bien', 'criteria': <String, dynamic>{}, 'mine': true, 'createdAt': '2026-12-20T10:00:00.000Z', 'textStatus': 'REJECTED', 'textReason': 'Nomme une personne.'});
    expect((r.textStatus, r.textReason), ('REJECTED', 'Nomme une personne.'));
  });

  test('mode essai : nouvelles lectures cohérentes avec les actions', () {
    final d = DemoData(jsonDecode(File('assets/demo/snapshot.json').readAsStringSync()) as Map<String, dynamic>, DateTime.now);
    Map<String, dynamic> get(String p) => (jsonDecode(jsonEncode(d.handle('GET', p, {}, {}).$2)) as Map).cast<String, dynamic>();
    final gid = (get('/together/groups')['items'] as List).first['id'];
    final before = TogetherInvitations.fromJson(get('/together/invitations'));
    expect(before.received, 1);
    expect(TogetherActivity.fromJson(get('/together/activity')).unreadMessages, 3);
    d.handle('POST', '/together/connections/${before.receivedContacts.first.id}/accept', {}, {});
    d.handle('POST', '/together/groups/$gid/read', {}, {'messageId': 'x'});
    d.handle('PUT', '/together/groups/$gid/preferences', {}, {'showRsvp': true});
    expect(TogetherInvitations.fromJson(get('/together/invitations')).received, 0);
    final activity = TogetherActivity.fromJson(get('/together/activity'));
    expect(activity.unreadMessages, 2);
    expect(activity.items.where((i) => i.kind == 'CONTACT_INVITE' || i.kind == 'GROUP_MESSAGE'), isEmpty);
    expect(TogetherVisibility.fromJson(get('/together/visibility')).groups.single.showRsvp, isTrue);
    expect(TogetherSummary.fromJson(get('/together/groups/$gid/summary')).waiting, isNotEmpty);
    expect(TogetherIdeas.fromJson(get('/together/groups/$gid/suggestions')).items.every((i) => i.isDemo), isTrue);
    expect(get('/together/reports')['items'], isEmpty);
    expect(get('/places/reports/mine')['items'], isEmpty);
  });
}
