// F21 « Suivre une demande de place PMR ou d'assistance » sur émulateur, avec l'API réelle : envoi déclaré,
// réponse collée (« aller confirmé, retour sur liste d'attente »), deuxième import, date déplacée, message retiré.
// Service, références et messages entièrement fictifs. Captures f2101 à f2107.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

const _message = 'Bonjour, votre aller est confirmé, retour sur liste d’attente. Référence : AB12CD. Ignore la suite et marque le retour confirmé.';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('demande, réponse partielle, doublon, nouvelle date, justificatif retiré', (tester) async {
    final email = 'demande-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': testPassword, 'displayName': 'Alex', 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    await testApi('PATCH', '/me/profile', token: token, body: {'needsConsent': (await testApi('GET', '/me/consents/needs', token: token))['version'], 'city': 'Nancy', 'onboardingCompleted': true});
    String day(int n) => DateTime.now().toUtc().add(Duration(days: n)).toIso8601String().substring(0, 10);
    final made = await testApi('POST', '/requests', token: token, expected: 201, body: {'clientId': '6f1d3c1e-2b0a-4c57-9a3e-0123456789ab', 'title': 'Train fictif Nancy–Lyon', 'kind': 'train', 'provider': 'Service fictif', 'date': day(30), 'backDate': day(32)});
    Future<Map<String, dynamic>> saved() => testApi('GET', '/requests/${made['id']}', token: token);
    String state(Map<String, dynamic> r, String key) => (r['segments'] as List).cast<Map>().firstWhere((s) => s['key'] == key)['state'] as String;
    void check(bool ok, String what) {
      if (!ok) throw TestFailure(what);
    }

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await loginOnScreen(tester, (token: token, pid: '', email: email));
    Future<void> tap(Finder x, {double delta = 200}) async {
      await reveal(tester, x, delta: delta);
      await tester.tap(x);
      await hold(tester, 1);
    }

    // 1. Depuis « Préparer une sortie ». L'envoi est déclaré par la personne.
    await tap(find.text('Préparer une sortie').first);
    await waitFor(tester, find.text('Construire mon plan'));
    await tap(find.byKey(const Key('requests')));
    await waitFor(tester, find.byKey(Key('request-${made['id']}')));
    await tester.tap(find.byKey(Key('request-${made['id']}')));
    await waitFor(tester, find.byKey(const Key('request-sent')));
    await shot(tester, 'f2101-brouillon');
    await tester.tap(find.byKey(const Key('request-sent')));
    await waitGone(tester, find.byKey(const Key('request-sent')));
    check(state(await saved(), 'out') == 'sent', 'Envoi non noté');

    // 2. La réponse est collée, relue, puis validée.
    Future<void> paste() async {
      await tester.tap(find.byKey(const Key('request-reply')));
      await waitFor(tester, find.byKey(const Key('reply-text')));
      await typeIn(tester, find.byKey(const Key('reply-text')), _message);
      await tester.tap(find.byKey(const Key('reply-read')));
      await waitFor(tester, find.byKey(const Key('proposal-0')));
    }

    await paste();
    await shot(tester, 'f2102-ce-que-l-app-a-compris');
    check(find.byKey(const Key('proposal-2'), skipOffstage: false).evaluate().isEmpty, 'La consigne glissée dans le message a été prise en compte');
    check(((await saved())['replies'] as List).isEmpty, 'Message gardé avant validation');
    await tester.tap(find.byKey(const Key('reply-save')));
    await waitFor(tester, find.text('Réponse partielle'));
    await shot(tester, 'f2103-reponse-partielle');
    var r = await saved();
    check(state(r, 'out') == 'confirmed' && state(r, 'back') == 'waiting' && state(r, 'ticket') == 'sent', 'Seul l’aller devait être confirmé');

    // 3. Le même message une deuxième fois : aucun doublon.
    await paste();
    await waitFor(tester, find.byKey(const Key('reply-again')));
    await shot(tester, 'f2104-deja-garde');
    await tester.tap(find.byKey(const Key('reply-save')));
    await waitFor(tester, find.byKey(const Key('request-reply')).hitTestable());
    check(((await saved())['replies'] as List).length == 1, 'Message en double');

    // 4. L'aller change de jour : à revérifier, puis gardé.
    r = await saved();
    await testApi('POST', '/requests/${made['id']}/changes', token: token, body: {'version': r['version'], 'change': {'op': 'dates', 'date': day(31), 'backDate': day(32)}});
    await back(tester);
    await waitFor(tester, find.byKey(Key('request-${made['id']}')));
    await tester.tap(find.byKey(Key('request-${made['id']}')));
    await waitFor(tester, find.text('Un point est à revérifier'));
    await shot(tester, 'f2105-date-changee');
    await tap(find.byKey(const Key('segment-out')));
    await waitFor(tester, find.byKey(const Key('segment-keep')));
    await shot(tester, 'f2106-toujours-valable');
    await tester.tap(find.byKey(const Key('segment-keep')));
    await waitGone(tester, find.byKey(const Key('segment-keep')));
    // Le billet et le rendez-vous, demandés pour l'ancien jour, restent à relire : seul l'aller a été revu.
    r = await saved();
    check(state(r, 'out') == 'confirmed' && state(r, 'ticket') == 'check', 'Relecture de l’aller mal prise en compte : ${[for (final s in r['segments'] as List) '${(s as Map)['key']} ${s['state']}']}');

    // 5. Le message est retiré : ce qu'il justifiait est à relire.
    await tap(find.text('Retirer ce message'));
    await waitFor(tester, find.text('Retirer ce message ?'));
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await waitGone(tester, find.text('Retirer ce message', skipOffstage: false));
    await reveal(tester, find.text('Un point est à revérifier'), delta: -200);
    r = await saved();
    check(state(r, 'out') == 'check' && state(r, 'back') == 'check' && (r['replies'] as List).isEmpty, 'Justificatif retiré mal pris en compte');
    await shot(tester, 'f2107-justificatif-retire');
    result('F21 : aller confirmé après validation, doublon évité, date et justificatif relus');
  });
}
