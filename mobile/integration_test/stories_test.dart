// F30, trois récits complets sur émulateur, avec l'API réelle. Lancé par mobile/tool/e2e_recette.sh recits, en deux temps
// séparés par un ARRÊT FORCÉ de l'application :
//   1. week-end à trois lu par un autre membre du groupe ; sortie annulée et aide restante ; visite d'appartement commencée réseau coupé ;
//   2. relance sans réseau : la visite reprend à la question exacte, puis part une seule fois ; pièce remplacée ; accès retiré.
// Personnes, lieux, prix et pièces ENTIÈREMENT FICTIFS. Captures f3001 à f3015.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' show Pdfrx;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/features/admin/pieces_store.dart' show scriptedPicker;
import 'package:unlimited/features/together/chat_pane.dart' show newTogetherClientId;
import 'package:unlimited/main.dart' as app;

import 'support.dart';

/// Répétition sans émulateur : ni mode avion, ni arrêt forcé.
final bool _local = Platform.environment['DUO'] != null;
void _check(bool ok, String why) => ok ? null : throw TestFailure(why);
String _two(int n) => '$n'.padLeft(2, '0');
String _day(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

GoRouter _router(WidgetTester tester) => GoRouter.of(tester.element(find.byType(Scaffold).first));
Future<void> _tap(WidgetTester tester, Finder x) async {
  await reveal(tester, x);
  await tester.tap(x);
  await hold(tester, 1);
}

Future<String> _token(String email) async => (await testApi('POST', '/auth/login', body: {'email': email, 'password': testPassword}))['accessToken'] as String;
Future<TestAccount> _join(String name, String tag) async {
  final email = '${name.toLowerCase()}-$tag@test.invalid';
  final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': testPassword, 'displayName': name, 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
  await testApi('PATCH', '/me/profile', token: token, body: {
    'needsConsent': (await testApi('GET', '/me/consents/needs', token: token))['version'], 'city': 'Paris', 'onboardingCompleted': true,
    'mobilityModes': ['electric_wheelchair'], 'transportPrefs': ['taxi'], 'sensitive': {'minDoorWidthCm': 80, 'maxStepCm': 2, 'accessNeeds': ['step_free_entrance', 'elevator']},
  });
  final pid = (await testApi('PUT', '/together/me', token: token, body: {'alias': name, 'interests': <String>[], 'discoverable': false, 'acceptPublicProfile': true, ...togetherConsent}))['id'] as String;
  return (token: token, pid: pid, email: email);
}

Future<void> _first(WidgetTester tester, String tag) async {
  final [mika, bilal, noa] = [for (final n in ['Mika', 'Bilal', 'Noa']) await _join(n, tag)];
  await befriend(mika, bilal);
  await befriend(mika, noa);

  // ── Récit 2 : le week-end de Mika, lu par Bilal. Chambre, assistance et porte sont à Mika seul·e. ──
  final d = DateTime.now().add(const Duration(days: 9)), end = d.add(const Duration(days: 2));
  final group = (await testApi('POST', '/together/groups', token: mika.token, body: {'clientId': newTogetherClientId(), 'name': 'Week-end fictif'}))['id'] as String;
  final g = '/together/groups/$group';
  for (final m in [bilal, noa]) {
    await testApi('POST', '$g/invitations', token: mika.token, expected: 204, body: {'profileId': m.pid});
    await testApi('POST', '$g/accept', token: m.token, expected: 204);
  }
  await testApi('POST', '/lodgings', token: mika.token, expected: 201, body: {'clientId': newTogetherClientId(), 'name': 'Hotel prive fictif'});
  final help = await testApi('POST', '/requests', token: mika.token, expected: 201, body: {'clientId': newTogetherClientId(), 'title': 'Train prive fictif', 'kind': 'train', 'provider': 'Service fictif', 'date': _day(d), 'backDate': _day(end)});
  const said = 'Bonjour,\nVotre aller est confirmé, retour sur liste d’attente.\nCordialement';
  final read = await testApi('POST', '/requests/${help['id']}/read', token: mika.token, body: {'text': said});
  await testApi('POST', '/requests/${help['id']}/changes', token: mika.token, body: {
    'version': help['version'],
    'change': {'op': 'import', 'text': said, 'source': 'email', 'ref': null, 'accepted': [for (final p in (read['proposals'] as List).cast<Map>()) {'segmentId': p['segmentId'], 'key': p['key'], 'state': p['state'], 'detail': p['detail'], 'quote': p['quote']}]},
  });
  final evening = DateTime(d.year, d.month, d.day, 19), outing = (await testApi('POST', '$g/outings', token: mika.token, body: {'clientId': newTogetherClientId(), 'title': 'Concert fictif', 'location': 'Salle fictive', 'startAt': evening.toUtc().toIso8601String()}))['id'] as String;
  for (final m in [mika, bilal, noa]) {
    await testApi('PUT', '$g/outings/$outing/rsvp', token: m.token, expected: 204, body: {'decision': 'GOING'});
  }
  // Le groupe avance la sortie : un oui donné pour le soir ne vaut pas pour l'après-midi.
  final moved = await testApi('PUT', '$g/outings/$outing', token: mika.token, body: {'startAt': evening.subtract(const Duration(hours: 4)).toUtc().toIso8601String()});
  _check((moved['askedAgain'] as int) >= 2, 'Les personnes doivent redire oui : $moved');
  final costs = '$g/outings/$outing/costs';
  final members = (await testApi('GET', costs, token: mika.token))['members'] as List;
  final ledger = await testApi('POST', '$costs/changes', token: mika.token, body: {'change': {'op': 'start', 'memberIds': [for (final m in members) (m as Map)['id']]}});
  final people = (ledger['people'] as List).cast<Map>();
  await testApi('POST', '$costs/changes', token: mika.token, body: {'change': {'op': 'expense', 'id': newTogetherClientId(), 'expense': {
    'kind': 'actual', 'label': 'Chambre partagee fictive', 'cents': 2500, 'currency': 'EUR', 'payerId': people.firstWhere((p) => p['name'] == 'Mika')['id'], 'mode': 'equal', 'shares': [for (final p in people) {'personId': p['id']}]}}});
  await testApi('PUT', '$costs/private', token: mika.token, body: {'capCents': 700, 'items': [{'id': newTogetherClientId(), 'label': 'Taxi prive fictif', 'cents': 1234, 'currency': 'EUR'}]});

  (await SharedPreferences.getInstance()).clear();
  await app.main();
  await loginOnScreen(tester, bilal);
  _router(tester).push('$g/outings/$outing');
  await waitFor(tester, find.text('Concert fictif'));
  await shot(tester, 'f3001-sortie-deplacee-vue-par-un-membre');
  await _tap(tester, find.byKey(const Key('open-costs')));
  await waitFor(tester, find.textContaining('8,33', skipOffstage: false));
  await shot(tester, 'f3002-frais-au-centime');
  final shown = [for (final e in find.byType(Text, skipOffstage: false).evaluate()) (e.widget as Text).data ?? (e.widget as Text).textSpan?.toPlainText() ?? ''].join('\n');
  _check(!RegExp('prive fictif|12,34|liste d’attente').hasMatch(shown), 'Un détail privé de Mika est lisible par Bilal');

  // Changement de compte sur le même téléphone : fermeture de la session, puis connexion de Mika.
  await testApi('POST', '/me/sessions/revoke-others', token: await _token(bilal.email));
  _router(tester).go('/home');
  _router(tester).push('/bilans');
  await loginOnScreen(tester, mika);

  // ── Récit 1 : une sortie de deux heures demain, une aide acceptée, puis un empêchement. ──
  final place = ((await testApi('GET', '/places?q=Lucioles', token: mika.token))['items'] as List).first as Map;
  final t = DateTime.now().add(const Duration(days: 1));
  final ask = {'placeId': place['id'], 'date': _day(t), 'startTime': '19:30', 'door': {'leaveAt': '21:00', 'tripMinutes': 20, 'settleMinutes': 10}};
  final proposal = ((await testApi('POST', '/planner/outing-checks', token: mika.token, body: ask))['proposals'] as List).first as Map;
  final plan = (await testApi('POST', '/planner/outing-checks/save', token: mika.token, expected: 201, body: {...ask, 'proposalId': proposal['id']}))['id'] as String;
  await testApi('POST', '/planner/plans/$plan/confirm', token: mika.token, body: {'acknowledgeWarnings': true});
  final need = (await testApi('POST', '/life/help', token: mika.token, expected: 201, body: {'clientId': newTogetherClientId(), 'mode': 'ASKED', 'title': 'Enfiler mon manteau', 'startsOn': _day(t), 'windowStart': '18:00', 'windowEnd': '18:30', 'durationMinutes': 30, 'planId': plan}))['id'] as String;
  final link = ((await testApi('GET', '/together', token: mika.token))['connections'] as List).cast<Map>().firstWhere((c) => (c['profile'] as Map)['id'] == noa.pid)['id'];
  final sent = (await testApi('POST', '/together/help/asks', token: mika.token, expected: 201, body: {'needId': need, 'connectionId': link}))['id'];
  await testApi('POST', '/together/help/received/$sent/answer', token: noa.token, body: {'answer': 'ACCEPT'});
  Future<List> widgetRows() async => (await testApi('GET', '/life/next-steps', token: mika.token))['items'] as List;
  Future<List> reminders() async => (await testApi('GET', '/life/reminders?from=${_day(DateTime.now())}T00:00:00Z&to=${_day(DateTime.now().add(const Duration(days: 3)))}T00:00:00Z', token: mika.token))['reminders'] as List;
  _check('${await widgetRows()}'.contains(place['name'] as String), 'La sortie doit être dans les prochaines étapes du widget');
  _check((await reminders()).length == 2, 'Un rappel de départ et un rappel d’aide attendus');

  _router(tester).push('/plans/$plan');
  await waitFor(tester, find.text('Annuler'));
  await tester.tap(find.text('Annuler'));
  await waitFor(tester, find.text('Annuler cette sortie ?'));
  await shot(tester, 'f3003-confirmer-l-annulation');
  await tester.tap(find.text('Annuler la sortie'));
  await waitFor(tester, find.text('Une aide reste prévue'));
  await shot(tester, 'f3004-une-aide-reste-prevue');
  _check(!'${await widgetRows()}'.contains(place['name'] as String), 'Le widget montre encore la sortie annulée');
  _check((await reminders()).length == 1, 'Le rappel de départ doit disparaître, pas celui de l’aide');
  await tester.tap(find.text('Voir cette aide'));
  await waitFor(tester, find.text('Cette sortie est annulée'));
  await shot(tester, 'f3005-decider-de-l-aide');
  await _tap(tester, find.byKey(const Key('help-cancel')));
  await waitFor(tester, find.text('Annuler l’aide'));
  await tester.tap(find.text('Annuler l’aide'));
  await waitGone(tester, find.byKey(const Key('help-cancel')));
  await shot(tester, 'f3006-aide-annulee');
  _check((await reminders()).isEmpty, 'Plus aucun rappel attendu');
  final received = ((await testApi('GET', '/together/help/received', token: noa.token))['items'] as List).single as Map;
  _check(received['cancelled'] == true && !'$received'.contains('Lucioles'), 'Noa doit lire « annulée », sans la sortie');

  // ── Récit 3 : visite d'un appartement, commencée réseau coupé. ──
  final home = (await testApi('POST', '/homes', token: mika.token, expected: 201, body: {'clientId': newTogetherClientId(), 'name': 'Rue fictive des Lilas', 'info': {'rentCents': 64000, 'chargesCents': null, 'depositCents': null, 'availableFrom': null, 'floor': 2, 'area': null}}))['id'] as String;
  _router(tester).go('/homes');
  await waitFor(tester, find.text('Rue fictive des Lilas', skipOffstage: false));
  _router(tester).push('/homes/$home');
  await waitFor(tester, find.byKey(const Key('home-visit'), skipOffstage: false));
  if (!_local) await network(tester, on: false);
  await _tap(tester, find.byKey(const Key('home-visit')));
  await waitFor(tester, find.byKey(const Key('visit-start')));
  await _tap(tester, find.byKey(const Key('visit-start')));
  await waitFor(tester, find.byKey(const Key('visit-yes')));
  await _tap(tester, find.byKey(const Key('visit-yes')));
  await _tap(tester, find.byKey(const Key('visit-next')));
  await typeIn(tester, find.byKey(const Key('visit-measure')), '8');
  // La saisie est écrite sur le téléphone une demi-seconde après la dernière lettre.
  await hold(tester, 2);
  await shot(tester, 'f3007-visite-sans-reseau-avant-arret');
}

/// Petit PDF fictif d'une ligne.
Uint8List _pdf(String line) {
  final text = 'BT /F1 18 Tf 40 760 Td ($line) Tj ET';
  final parts = ['<</Type/Catalog/Pages 2 0 R>>', '<</Type/Pages/Kids[3 0 R]/Count 1>>', '<</Type/Page/Parent 2 0 R/MediaBox[0 0 595 842]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>', '<</Length ${text.length}>>stream\n$text\nendstream', '<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>'];
  final b = StringBuffer('%PDF-1.4\n');
  final at = <int>[];
  for (final (i, p) in parts.indexed) {
    at.add(b.length);
    b.write('${i + 1} 0 obj$p endobj\n');
  }
  final x = b.length;
  b.write('xref\n0 6\n0000000000 65535 f \n${at.map((o) => '${'$o'.padLeft(10, '0')} 00000 n \n').join()}trailer<</Size 6/Root 1 0 R>>\nstartxref\n$x\n%%EOF');
  return Uint8List.fromList(latin1.encode('$b'));
}

Future<void> _second(WidgetTester tester, String tag) async {
  await app.main();
  await waitFor(tester, find.text('Accueil'), timeout: const Duration(minutes: 1));
  await hold(tester, 2);

  // Toujours sans réseau, application tuée entre-temps : la liste, la fiche et la question exacte sont là.
  _router(tester).go('/homes');
  await waitFor(tester, find.text('Rue fictive des Lilas', skipOffstage: false), timeout: const Duration(minutes: 1));
  await _tap(tester, find.text('Rue fictive des Lilas'));
  await waitFor(tester, find.byKey(const Key('home-visit'), skipOffstage: false), timeout: const Duration(minutes: 1));
  await shot(tester, 'f3008-fiche-apres-arret-force');
  await _tap(tester, find.byKey(const Key('home-visit')));
  await waitFor(tester, find.byKey(const Key('visit-measure')));
  _check(tester.widget<TextField>(find.byKey(const Key('visit-measure'))).controller!.text == '8', 'Le nombre commencé avant l’arrêt doit être repris');
  await shot(tester, 'f3009-reprise-exacte');
  await typeIn(tester, find.byKey(const Key('visit-measure')), '84');
  for (var i = 0; i < 25 && find.byKey(const Key('visit-save')).evaluate().isEmpty; i++) {
    await _tap(tester, find.byKey(const Key('visit-next')));
  }
  await _tap(tester, find.byKey(const Key('visit-save')));
  if (!_local) {
    await waitFor(tester, find.textContaining('gardée sur ce téléphone'), timeout: const Duration(minutes: 1));
    await shot(tester, 'f3010-gardee-sans-reseau');
    await network(tester, on: true);
  }
  final token = await _token('mika-$tag@test.invalid');
  final home = ((await testApi('GET', '/homes', token: token))['items'] as List).single as Map;
  _router(tester).go('/homes');
  await hold(tester, 2);
  _router(tester).push('/homes/${home['id']}');
  await waitFor(tester, find.byKey(const Key('home-visit'), skipOffstage: false), timeout: const Duration(minutes: 1));
  Map<String, dynamic> seen = const {};
  for (var i = 0; i < 30 && ((seen['visits'] as List?) ?? const []).isEmpty; i++) {
    await hold(tester, 1);
    seen = await testApi('GET', '/homes/${home['id']}', token: token);
  }
  _check((seen['visits'] as List).length == 1, 'Une seule visite attendue');
  _check(((seen['rows'] as List).cast<Map>().firstWhere((r) => r['key'] == 'entrance_width')['cell'] as Map)['text'] == '84 cm', 'Largeur attendue : 84 cm');
  await reveal(tester, find.byKey(const Key('home-message')));
  final questions = tester.widget<TextField>(find.byKey(const Key('home-message'))).controller!.text;
  _check(questions.contains('charges') && !questions.contains('84') && !questions.contains('fauteuil'), 'Questions inattendues : $questions');
  await shot(tester, 'f3011-questions-a-envoyer');

  // Pièce remplacée : l'ancienne reste dans le dépôt déjà noté.
  final dossier = (await testApi('POST', '/admin/cases', token: token, expected: 201, body: {'kind': 'MDPH', 'title': 'Dossier fictif'}))['id'] as String;
  final piece = (await testApi('POST', '/admin/pieces', token: token, expected: 201, body: {'name': 'Carte fictive', 'category': 'identity', 'version': {'id': newTogetherClientId(), 'issuedOn': null, 'validUntil': '2028-01-01'}, 'use': {'caseId': dossier, 'slot': 'id'}}))['id'] as String;
  await testApi('POST', '/admin/cases/$dossier/deposits', token: token, expected: 201, body: {'id': newTogetherClientId(), 'on': _day(DateTime.now().toUtc()), 'how': 'mail', 'reference': null, 'proofId': null});
  scriptedPicker = () async => (name: 'carte-2.pdf', bytes: _pdf('Carte FICTIVE, expire le 25/12/2036'));
  addTearDown(() => scriptedPicker = null);
  _router(tester).go('/admin/pieces/$piece');
  await waitFor(tester, find.byKey(const Key('piece-replace')));
  await _tap(tester, find.byKey(const Key('piece-replace')));
  await waitFor(tester, find.byKey(const Key('piece-pick')));
  await _tap(tester, find.byKey(const Key('piece-pick')));
  await waitFor(tester, find.text('25 décembre 2036', skipOffstage: false));
  await _tap(tester, find.byKey(const Key('piece-save')));
  _router(tester).go('/admin/pieces/$piece');
  await waitFor(tester, find.byKey(const Key('version-2'), skipOffstage: false));
  await shot(tester, 'f3012-piece-remplacee');
  final kept = await testApi('GET', '/admin/cases/$dossier', token: token);
  _check(((((kept['deposits'] as List).single as Map)['pieces'] as List).single as Map)['number'] == 1, 'Le dépôt doit garder la version 1');

  // Accès donné à une personne de confiance, lu par elle, puis retiré à l'écran.
  final at = DateTime.now().add(const Duration(days: 1)).toUtc();
  await testApi('POST', '/calendar', token: token, expected: 201, body: {'title': 'Visite fictive', 'category': 'PERSONAL', 'startAt': at.toIso8601String(), 'endAt': at.add(const Duration(hours: 1)).toIso8601String()});
  final url = (await testApi('POST', '/life/shares', token: token, expected: 201, body: {'kind': 'SCHEDULE', 'categories': ['PERSONAL'], 'detail': 'titles', 'days': 7, 'label': 'Personne de confiance'}))['url'] as String;
  final public = 'http://10.0.2.2:3000/s/${url.split('/s/').last}';
  final open = await httpGet(public);
  _check(open.status == 200 && open.body.contains('Visite fictive'), 'Le destinataire doit lire le partage : ${open.status}');
  _router(tester).go('/life/share');
  await waitFor(tester, find.text('Partager mon planning'));
  await reveal(tester, find.text('Révoquer'));
  await shot(tester, 'f3013-acces-donne');
  await _tap(tester, find.text('Révoquer'));
  await waitFor(tester, find.text('Accès retiré'));
  _check(find.textContaining('reste chez les personnes').evaluate().isNotEmpty, 'La limite des copies doit être dite');
  await shot(tester, 'f3014-acces-retire');
  final gone = await httpGet(public);
  _check(gone.status == 410 && !gone.body.contains('Visite fictive'), 'Accès encore ouvert : ${gone.status}');
  await tester.tap(find.text('Compris'));
  await hold(tester, 1);
  await shot(tester, 'f3015-partage-revoque');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('trois récits, réseau coupé, arrêt forcé et reprise', (tester) async {
    final setup = (Platform.environment['DUO'] ?? File('$e2eDir/phase').readAsStringSync()).trim().split(':');
    if (Platform.isLinux) Pdfrx.pdfiumModulePath = Platform.environment['PDFIUM_PATH'];
    try {
      if (_local || setup.first == '1') await _first(tester, setup.last);
      if (_local) await tester.pumpWidget(const SizedBox());
      if (_local || setup.first == '2') await _second(tester, setup.last);
      result('ok');
    } catch (e) {
      step('f30${setup.first}9-echec');
      await hold(tester, 5);
      final texts = find.byType(Text).evaluate().map((x) => (x.widget as Text).data).whereType<String>().take(40).join(' | ');
      result('ECHEC $e\nÀ l’écran : $texts');
      rethrow;
    } finally {
      step('fin');
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}
