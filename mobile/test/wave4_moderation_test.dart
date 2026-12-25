import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/repository.dart';
import 'package:unlimited/features/together/activity.dart';
import 'helpers.dart';
import 'together_test.dart' show enterBirth, mine, reveal, sam;

TogetherSanction _sanction(String kind, {String state = 'ACTIVE', bool canAppeal = true, bool read = false, TogetherAppeal? appeal}) => TogetherSanction(
  id: 's1', kind: kind, reason: 'HARASSMENT', explanation: 'Messages insistants après un refus.', createdAt: DateTime(2026, 12, 20, 10),
  endsAt: kind == 'RESTRICTION' || kind == 'SUSPENSION' ? DateTime(2027, 1, 20, 10) : null, state: state, canAppeal: canAppeal, acknowledged: read, appeal: appeal);

const _friend = TogetherConnection(id: 'c1', state: 'FRIEND', profile: sam);
Map<String, dynamic> _report({bool minor = false}) => {
  'id': 'r1', 'reason': 'HARASSMENT', 'reportedAlias': 'Sam', 'currentAlias': 'Sam', 'createdAt': '2026-12-20T10:00:00.000Z', 'evidence': 'Réponds-moi !',
  'minorInvolved': minor, 'previous': {'WARNING': 2}, 'active': null,
};

/// Bouton plein, avec ou sans icône.
Finder button(String label) => find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is FilledButton));

void main() {
  group('personne concernée', () {
    testWidgets('avertissement : motif, « J’ai compris », le reste fonctionne', (tester) async {
      final repo = FakeRepository()..togetherData = TogetherDashboard(me: mine, connections: const [_friend], sanction: _sanction('WARNING'));
      await pumpApp(tester, location: '/together', repoOverride: repo);
      expect(find.text('Avertissement'), findsOneWidget);
      expect(find.textContaining('Motif : Harcèlement'), findsOneWidget);
      await reveal(tester, find.text('J’ai compris'));
      await tester.tap(find.text('J’ai compris'));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('acknowledge:s1'));
      expect(find.text('Avertissement'), findsNothing);
    });

    for (final kind in ['SUSPENSION', 'EXCLUSION']) {
      testWidgets('$kind : Together fermé, réexamen possible, rien n’est contournable', (tester) async {
        final repo = FakeRepository()..togetherData = TogetherDashboard(me: kind == 'EXCLUSION' ? null : mine, sanction: _sanction(kind));
        await pumpApp(tester, location: '/together', repoOverride: repo);
        for (final gone in ['Créer mon profil Together', 'Mes groupes privés', 'Mes amis', 'J’ai compris']) {
          expect(find.text(gone), findsNothing, reason: gone);
        }
        if (kind == 'SUSPENSION') expect(find.textContaining('Jusqu’au mercredi 20 janv.'), findsOneWidget);
        await reveal(tester, find.text('Demander un réexamen'));
        await tester.tap(find.text('Demander un réexamen'));
        await tester.pumpAndSettle();
        final send = button('Envoyer la demande');
        expect(tester.widget<FilledButton>(send).onPressed, isNull);
        await tester.enterText(find.byType(TextField), 'Il y a erreur sur la personne.');
        await tester.pumpAndSettle();
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(repo.calls, contains('appeal:s1:Il y a erreur sur la personne.'));
      });
    }

    testWidgets('décision annulée : réponse visible, profil de nouveau possible', (tester) async {
      final repo = FakeRepository()..togetherData = TogetherDashboard(sanction: _sanction('EXCLUSION', state: 'LIFTED', canAppeal: false,
        appeal: const TogetherAppeal(status: 'OVERTURNED', message: 'Erreur', reply: 'Vous aviez raison.')));
      await pumpApp(tester, location: '/together', repoOverride: repo);
      expect(find.text('Exclusion : annulé'), findsOneWidget);
      expect(find.text('Réponse : Vous aviez raison.'), findsOneWidget);
      expect(find.text('Demander un réexamen'), findsNothing);
      await reveal(tester, find.text('Créer mon profil Together'));
    });

    testWidgets('accès suspendu pendant l’utilisation : l’activité affichée disparaît', (tester) async {
      final repo = _Suspended();
      final h = await pumpApp(tester, repoOverride: repo);
      final c = h.container.read(togetherActivityProvider.notifier);
      await c.refresh(force: true);
      expect(h.container.read(togetherActivityProvider)!.items, hasLength(1));
      repo.suspended = true;
      await c.refresh(force: true);
      expect(h.container.read(togetherActivityProvider), isNull);
      repo.suspended = false;
      await c.refresh(force: true);
      expect(h.alerts.shown, isEmpty); // Pas de rafale au retour.
    });
  });

  group('âge et règles', () {
    testWidgets('mineur : pas d’annuaire, expliqué avant l’envoi', (tester) async {
      final repo = FakeRepository();
      await pumpApp(tester, location: '/together/edit', repoOverride: repo);
      await tester.enterText(find.byType(TextField).first, 'Ado');
      await enterBirth(tester, 'Janvier', '${DateTime.now().year - 16}');
      expect(find.byType(SwitchListTile), findsNothing);
      await reveal(tester, find.textContaining('Avant 18 ans, votre profil n’apparaît pas'));
      repo.togetherData = const TogetherDashboard(me: mine, ageDeclared: true, minor: true);
    });

    testWidgets('mineur : l’annuaire n’est pas proposé dans Together', (tester) async {
      await pumpApp(tester, location: '/together', repoOverride: FakeRepository()..togetherData = const TogetherDashboard(me: mine, ageDeclared: true, minor: true));
      await reveal(tester, find.text('Mes groupes privés'));
      expect(find.text('Découvrir des membres'), findsNothing);
    });

    testWidgets('moins de 15 ans : explication, aucun formulaire', (tester) async {
      final repo = FakeRepository()..togetherData = const TogetherDashboard(ageDeclared: true, tooYoung: true);
      final h = await pumpApp(tester, location: '/together', repoOverride: repo);
      expect(find.text('Together ouvre à 15 ans'), findsOneWidget);
      expect(find.text('Créer mon profil Together'), findsNothing);
      h.router.go('/together/edit');
      await tester.pumpAndSettle();
      expect(find.text('Together ouvre à 15 ans'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('profil existant : confirmation demandée, contenu masqué', (tester) async {
      await pumpApp(tester, location: '/together', repoOverride: FakeRepository()..togetherData = const TogetherDashboard(me: mine, connections: [_friend], mustConfirm: true));
      expect(find.text('Un point à confirmer'), findsOneWidget);
      expect(find.text('Messages et sorties'), findsNothing);
      await tester.tap(find.text('Confirmer et continuer'));
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Année de naissance'));
    });

    testWidgets('modifier son profil ne redemande ni l’âge ni les règles', (tester) async {
      final repo = FakeRepository()..togetherData = const TogetherDashboard(me: mine, ageDeclared: true);
      await pumpApp(tester, location: '/together/edit', repoOverride: repo);
      expect(find.byKey(const Key('accept-rules')), findsNothing);
      await reveal(tester, find.byKey(const Key('accept-profile')));
      await tester.tap(find.byKey(const Key('accept-profile')));
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Enregistrer mon profil'));
      await tester.tap(find.text('Enregistrer mon profil'));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('saveTogetherConsent:null-null:null'));
    });
  });

  group('modération', () {
    testWidgets('mesure graduée : durée et explication obligatoires, historique visible', (tester) async {
      final repo = FakeRepository()..moderation = {'together': [_report(minor: true)]};
      await pumpApp(tester, location: '/moderation', repoOverride: repo);
      await tester.ensureVisible(find.text('Together'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Together'));
      await tester.pumpAndSettle();
      expect(find.text('Priorité : concerne un mineur'), findsOneWidget);
      expect(find.textContaining('avertissement (2)'), findsOneWidget);
      await tester.tap(find.text('Décider'));
      await tester.pumpAndSettle();
      final save = button('Enregistrer la décision');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await reveal(tester, find.text('Suspendre l’accès'));
      await tester.tap(find.text('Suspendre l’accès'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await reveal(tester, find.text('30 jours'));
      await tester.tap(find.text('30 jours'));
      await tester.pumpAndSettle();
      final why = find.widgetWithText(TextField, 'Explication pour la personne');
      await reveal(tester, why);
      await tester.enterText(why, 'Messages insistants après un refus.');
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Confirmer'));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('decide:r1:suspend:30:Messages insistants après un refus.:null'));
      expect(find.text('Décider'), findsOneWidget); // De retour dans la file.
    });

    testWidgets('réexamen : réponse obligatoire, impossible sur sa propre mesure', (tester) async {
      Map<String, dynamic> appeal(String id, bool can) => {'id': id, 'createdAt': '2026-12-21T10:00:00.000Z', 'message': 'Je conteste $id', 'kind': 'EXCLUSION', 'reason': 'SPAM', 'reportedAlias': 'Sam $id', 'canDecide': can};
      final repo = FakeRepository()..moderation = {'appeals': [appeal('a1', true), appeal('a2', false)]};
      await pumpApp(tester, location: '/moderation', repoOverride: repo);
      await tester.ensureVisible(find.text('Réexamens'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Réexamens'));
      await tester.pumpAndSettle();
      expect(find.text('Réexaminer'), findsOneWidget);
      expect(find.textContaining('une autre personne de la modération doit'), findsOneWidget);
      await tester.tap(find.text('Réexaminer'));
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Annuler la mesure'));
      await tester.tap(find.text('Annuler la mesure'));
      await tester.pumpAndSettle();
      final send = button('Envoyer la réponse');
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      await reveal(tester, find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'Vous aviez raison.');
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(repo.calls, contains('decideAppeal:a1:true:Vous aviez raison.'));
    });
  });
}

class _Suspended extends FakeRepository {
  bool suspended = false;
  @override
  Future<TogetherActivity> togetherActivity() async => suspended
      ? throw ApiException(403, 'together_suspended', 'Accès suspendu')
      : TogetherActivity(items: [TogetherActivityItem(key: 'message:c1', kind: 'MESSAGE', title: 'Sam', count: 1, at: DateTime(2026, 12, 21), connectionId: 'c1')]);
}
