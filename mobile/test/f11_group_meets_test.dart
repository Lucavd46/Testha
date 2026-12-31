import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/repository.dart';
import 'package:unlimited/features/together/meet_form.dart';
import 'a11y_audit.dart';
import 'together_test.dart' show reveal;
import 'together_v4_test.dart' show populatedTogether;
import 'helpers.dart';

/// F11 « Organiser une sortie à plusieurs ». Fixture : réponses réelles du serveur, comptes et lieu fictifs.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

FakeRepository _repo([String view = 'member']) => populatedTogether()..meetView = view;
const _meet = '/together/groups/g1/meets/m1';
Finder _key(FakeRepository repo, String start, int i) => find.byKey(Key('$start${(((repo.meetFixture['member'] as Map)['options'] as List)[i] as Map)['id']}'));

void main() {
  group('accessibilité', () {
    for (final (name, route, view) in [('organisateur', _meet, 'organizer'), ('membre', _meet, 'member'), ('formulaire', '/together/groups/g1/meet', 'member'), ('codes', '/together/groups/g1/links', 'member'), ('rejoindre', '/together/join', 'member')]) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %']) {
        testWidgets('$name, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          await pumpApp(tester, location: route, repoOverride: _repo(view), size: small ? const Size(320, 7000) : const Size(412, 4000), textScale: small ? 2 : 1,
              platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light, prefs: {if (mode == 'contraste élevé') 'highContrast': true});
          if (find.byKey(const Key('feasibility')).evaluate().isNotEmpty) await _tap(tester, find.byKey(const Key('feasibility')));
          if (name == 'codes') await _tap(tester, find.text('Créer un code'));
          await tester.pumpAndSettle(const Duration(seconds: 5));
          expect(tester.takeException(), isNull);
          expect(ambiguousNames(tester), isEmpty);
          expect(unreachable(tester), isEmpty);
          await expectAccessibleScreen(tester);
          h.dispose();
        });
      }
    }
  });

  testWidgets('répondre, vérifier pour soi, puis « sans moi » : aucune raison demandée ni envoyée', (tester) async {
    final h = await pumpApp(tester, location: _meet, repoOverride: _repo());
    expect(find.textContaining('83 cm'), findsNothing);
    await _tap(tester, find.byKey(const Key('feasibility')));
    await reveal(tester, find.text('Pas possible pour vous').first);
    expect(find.text('Visible par vous seul·e'), findsWidgets);
    expect(h.repo.calls.where((c) => c.startsWith('answerMeet')), isEmpty);
    await _tap(tester, _key(h.repo, 'cannot-', 0));
    expect(h.repo.calls.last, contains('answerMeet:false:false,true:true'));
    await reveal(tester, find.textContaining('Au moins une personne ne peut pas'));
    await _tap(tester, find.byKey(const Key('meet-point')));
    await tester.enterText(find.byKey(const Key('point-text')), 'Devant la mairie');
    await tester.pump();
    await _tap(tester, find.byKey(const Key('save-point')));
    expect(h.repo.calls, contains('meetPoint:Devant la mairie'));
    await _tap(tester, find.byKey(const Key('without-me')));
    expect(h.repo.calls, contains('answerMeet:true::false'));
    await reveal(tester, find.textContaining('Le groupe peut choisir sans vous attendre'));
    expect(_key(h.repo, 'can-', 0), findsNothing);
  });

  testWidgets('organisateur : un conflit ne se choisit pas, un autre créneau se propose, le silence se confirme', (tester) async {
    final h = await pumpApp(tester, location: _meet, repoOverride: _repo('organizer'));
    // Premier créneau en conflit : aucun bouton pour passer outre.
    expect(_key(h.repo, 'choose-', 0), findsNothing);
    await _tap(tester, _key(h.repo, 'other-', 0));
    expect(find.text('Possibles pour vous. Les autres devront répondre.'), findsOneWidget);
    await tester.tap(find.textContaining('Proposer ').first);
    await tester.pumpAndSettle();
    expect(h.repo.calls.where((c) => c.startsWith('suggest:')), hasLength(1));
    await _tap(tester, _key(h.repo, 'choose-', 1));
    expect(find.textContaining('ne seront pas comptées comme présentes'), findsOneWidget);
    await tester.tap(find.text('Confirmer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Devant la gare').last);
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const Key('save-point')));
    expect(h.repo.calls, contains('chooseMeet:true:Devant la gare'));
    expect(find.text('Organiser la sortie'), findsOneWidget);
  });

  testWidgets('depuis un plan : choisir le groupe, relire l’aperçu, puis envoyer', (tester) async {
    final start = DateTime.now().add(const Duration(days: 5));
    final repo = _repo();
    final h = await pumpApp(tester, location: '/together', repoOverride: repo);
    h.router.push('/together/meet', extra: MeetDraft(planId: 'plan1', title: 'Sortie : Salle fictive', location: 'Salle fictive', startAt: start, place: const TogetherPlace(id: 'p1', name: 'Salle fictive', city: '')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Votre plan reste privé'), findsOneWidget);
    await _tap(tester, find.widgetWithText(RadioListTile<String>, repo.groups.first.name));
    await _tap(tester, find.byKey(const Key('add-slot')));
    // Le sélecteur s'ouvre sur le créneau déjà proposé : on prend le lendemain.
    final next = start.add(const Duration(days: 1));
    if (next.month != start.month) {
      await tester.tap(find.byTooltip('Mois suivant'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.descendant(of: find.byType(DatePickerDialog), matching: find.text('${next.day}')));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Voir l’aperçu'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Le verront : Bob, Chloe'), findsOneWidget);
    expect(h.repo.calls.where((c) => c.startsWith('createMeet')), isEmpty);
    await _tap(tester, find.byKey(const Key('send-meet')));
    expect(h.repo.calls, contains('createMeet:g1:Sortie : Salle fictive:2:plan1'));
    expect(find.text('Proposé par vous'), findsOneWidget);
  });

  testWidgets('code : un refus ne dit pas pourquoi ; aperçu, puis accord explicite', (tester) async {
    final h = await pumpApp(tester, location: '/together/join', repoOverride: _repo());
    await tester.enterText(find.byKey(const Key('join-field')), 'ZZZZ-ZZZZ-ZZZZ');
    await tester.pump();
    await _tap(tester, find.byKey(const Key('look-group')));
    expect(find.textContaining('peut-être expiré ou fermé'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('join-field')), 'ABCD-ABCD-ABCD');
    await tester.pump();
    await _tap(tester, find.byKey(const Key('look-group')));
    expect(find.text('Vous pourrez lire le groupe, sans répondre ni écrire.'), findsOneWidget);
    expect(h.repo.calls.where((c) => c.startsWith('joinLink')), isEmpty);
    await _tap(tester, find.byKey(const Key('join-group')));
    expect(h.repo.calls, contains('joinLink:ABCD-ABCD-ABCD'));
  });

  testWidgets('codes : créer, fermer ; la limite des copies hors ligne est dite', (tester) async {
    final h = await pumpApp(tester, location: '/together/groups/g1/links', repoOverride: _repo());
    await _tap(tester, find.text('Lire seulement'));
    await tester.tap(find.text('Créer un code'));
    await tester.pumpAndSettle();
    expect(h.repo.calls, contains('createLink:READER:24'));
    await reveal(tester, find.byKey(const Key('link-code')));
    await reveal(tester, find.textContaining('ne peut pas être effacé à distance'));
    await _tap(tester, find.textContaining('Fermer ce code'));
    expect(h.repo.calls, contains('closeLink'));
    expect(find.byKey(const Key('link-code')), findsNothing);
  });

  testWidgets('sortie modifiée : « venez-vous toujours ? », tâche à réattribuer, lecteur sans bouton', (tester) async {
    final base = _repo();
    final o = base.outingDetail!.outing;
    base.outingDetail = TogetherOutingDetail(groupName: 'Groupe', rides: const [], tasks: const [TogetherTask(id: 't1', label: 'Appeler la salle', toReassign: true)],
        outing: TogetherGroupOuting(id: o.id, title: o.title, location: o.location, startAt: DateTime.now().add(const Duration(days: 3)), status: 'OPEN', going: 1, notGoing: 0, reconfirm: true, toReconfirm: 1, meetingPoint: 'Devant la gare', canManage: true));
    final h = await pumpApp(tester, location: '/together/groups/g1/outings/o1', repoOverride: base);
    expect(find.text('La sortie a changé. Venez-vous toujours ?'), findsOneWidget);
    expect(find.text('Rendez-vous : Devant la gare'), findsOneWidget);
    await reveal(tester, find.text('À réattribuer : la personne s’est retirée'));
    await _tap(tester, find.byKey(const Key('change-outing')));
    await tester.enterText(find.widgetWithText(TextField, 'Rendez-vous public'), 'Devant la mairie');
    await tester.pump();
    await _tap(tester, find.byKey(const Key('save-change')));
    expect(h.repo.calls, contains('changeOuting:meetingPoint'));
  });
}
