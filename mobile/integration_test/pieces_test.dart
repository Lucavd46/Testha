// F25 « Dossier administratif réutilisable » sur émulateur, avec l'API et le moteur PDF réels : une pièce dans deux dossiers,
// PDF illisible, date ambiguë, dépôt noté, pièce remplacée, envoi assemblé puis annulé, session suivante sans copie.
// Documents fabriqués par le parcours, tout est fictif. Captures f2501 à f2508. Le choix du fichier est simulé.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart' show Pdfrx;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/features/admin/pieces_store.dart' show scriptedPicker;
import 'package:unlimited/main.dart' as app;
import 'support.dart';

/// Un vrai PDF d'une page, avec du texte lisible par une machine.
Uint8List pdfOf(List<String> lines) {
  final text = [for (final (i, l) in lines.indexed) 'BT /F1 20 Tf 50 ${760 - 40 * i} Td ($l) Tj ET'].join('\n');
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('une pièce, deux dossiers : le dépôt garde l’ancienne version', (tester) async {
    if (Platform.isLinux) Pdfrx.pdfiumModulePath = Platform.environment['PDFIUM_PATH'];
    final email = 'pieces-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
    final token = (await testApi('POST', '/auth/register', expected: 201, body: {'email': email, 'password': testPassword, 'displayName': 'Alex', 'acceptPrivacy': true, 'confirmMinAge': 15}))['accessToken'] as String;
    await testApi('PATCH', '/me/profile', token: token, body: {'needsConsent': (await testApi('GET', '/me/consents/needs', token: token))['version'], 'city': 'Paris', 'onboardingCompleted': true});
    Future<String> dossier(String title) async => (await testApi('POST', '/admin/cases', token: token, expected: 201, body: {'kind': 'MDPH', 'title': title}))['id'] as String;
    final sent = await dossier('Dossier fictif A'), next = await dossier('Dossier fictif B');
    Future<Map<String, dynamic>> read(String id) => testApi('GET', '/admin/cases/$id', token: token);
    void check(bool ok, String why) => ok ? null : throw TestFailure(why);
    var file = (name: 'carte-1.pdf', bytes: Uint8List.fromList(utf8.encode('%PDF-1.4 fichier coupe')));
    scriptedPicker = () async => file;
    addTearDown(() => scriptedPicker = null);

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await loginOnScreen(tester, (token: token, pid: '', email: email));
    void go(String path) => GoRouter.of(tester.element(find.byType(Scaffold).first)).go(path);
    Future<void> tap(Finder x, {double delta = 200}) async {
      await reveal(tester, x, delta: delta);
      await tester.tap(x);
      await hold(tester, 1);
    }

    final attach = find.byWidgetPredicate((w) => w is IconButton && (w.tooltip ?? '').endsWith('pièce d’identité ou d’un titre de séjour en cours de validité'));
    // 1. Fichier illisible, puis carte dont la date se lit de deux façons.
    go('/admin/cases/$sent');
    await waitFor(tester, find.text('Statut'));
    await tap(attach);
    await tap(find.text('Ajouter une nouvelle pièce'));
    await waitFor(tester, find.byKey(const Key('piece-pick')));
    await tap(find.byKey(const Key('piece-pick')));
    await waitFor(tester, find.textContaining('abîmé ou incomplet'));
    await shot(tester, 'f2501-pdf-illisible');
    file = (name: 'carte-1.pdf', bytes: pdfOf(["Carte nationale d'identite FICTIVE", 'Valable jusqu au 03/04/2030', 'expire le 03/04/2030']));
    await tap(find.byKey(const Key('piece-pick')));
    await waitFor(tester, find.byKey(const Key('piece-reading'), skipOffstage: false));
    await reveal(tester, find.byKey(const Key('read-until-2030-04-03')));
    check(find.textContaining('4 mars 2030').evaluate().isNotEmpty, 'Les deux lectures doivent être proposées');
    await shot(tester, 'f2502-date-a-choisir');
    await tap(find.byKey(const Key('read-until-2030-04-03')));
    await tap(find.byKey(const Key('piece-save')));
    await waitFor(tester, find.textContaining('version 1', skipOffstage: false));
    await reveal(tester, find.textContaining('version 1'));
    await shot(tester, 'f2503-dossier-a');
    final piece = (((await testApi('GET', '/admin/pieces', token: token))['items'] as List).single as Map);
    check(((piece['versions'] as List).single as Map)['validUntil'] == '2030-04-03', 'Date choisie non enregistrée');

    // 2. La même pièce dans le deuxième dossier.
    go('/admin/cases/$next');
    await waitFor(tester, find.text('Dossier fictif B'));
    await tap(attach);
    await tap(find.textContaining('Utiliser « '));
    await waitFor(tester, find.textContaining('version 1', skipOffstage: false));

    // 3. Dépôt du premier dossier.
    go('/admin/cases/$sent/deposit');
    await waitFor(tester, find.byKey(const Key('deposit-save')));
    await tap(find.byKey(const Key('how-mail')));
    await shot(tester, 'f2504-noter-un-depot');
    await tap(find.byKey(const Key('deposit-save')));
    await waitFor(tester, find.text('Statut'));
    final frozen = jsonEncode((await read(sent))['deposits']);
    check(frozen.contains('"number":1'), 'Dépôt non enregistré');

    // 4. Pièce remplacée : le dossier à préparer suit, le dépôt ne bouge pas.
    file = (name: 'carte-2.pdf', bytes: pdfOf(["Carte nationale d'identite FICTIVE, nouvelle", 'expire le 25/12/2036']));
    go('/admin/pieces/${piece['id']}');
    await waitFor(tester, find.byKey(const Key('piece-replace')));
    await tap(find.byKey(const Key('piece-replace')));
    await waitFor(tester, find.byKey(const Key('piece-pick')));
    await tap(find.byKey(const Key('piece-pick')));
    await waitFor(tester, find.text('25 décembre 2036', skipOffstage: false));
    await tap(find.byKey(const Key('piece-save')));
    go('/admin/pieces/${piece['id']}');
    await waitFor(tester, find.byKey(const Key('version-2'), skipOffstage: false));
    await waitFor(tester, find.textContaining('Copie chiffrée sur ce téléphone', skipOffstage: false));
    await shot(tester, 'f2505-deux-versions');
    check(jsonEncode((await read(sent))['deposits']) == frozen, 'Le dépôt a changé');
    final b = (((await read(next))['checklist'] as List).firstWhere((i) => (i as Map)['key'] == 'id') as Map)['piece'] as Map;
    check((b['version'] as Map)['number'] == 2, 'Le dossier à préparer doit suivre');
    go('/admin/cases/$sent');
    await waitFor(tester, find.text('Dossier'));
    await tap(find.text('Dossier'));
    await waitFor(tester, find.textContaining('version 1', skipOffstage: false));
    await reveal(tester, find.textContaining('version 1'));
    await shot(tester, 'f2506-depot-inchange');

    // 5. Envoi assemblé, montré en entier, puis annulé.
    go('/admin/cases/$next/export');
    await waitFor(tester, find.byKey(const Key('export-build')));
    await hold(tester, 1);
    await tap(find.byKey(const Key('export-build')));
    await waitFor(tester, find.text('Page 1 sur 1', skipOffstage: false));
    await hold(tester, 2);
    await shot(tester, 'f2507-apercu-avant-envoi');
    await tap(find.byKey(const Key('export-cancel')));
    await waitFor(tester, find.byKey(const Key('export-build')));

    // 6. Session suivante sur ce téléphone : la fiche revient du compte, pas la copie.
    go('/profile');
    await waitFor(tester, find.text('Mon profil'));
    await tap(find.text('Se déconnecter'));
    await tester.tap(find.text('Se déconnecter').last);
    await loginOnScreen(tester, (token: token, pid: '', email: email));
    go('/admin/pieces');
    await waitFor(tester, find.textContaining('Copie absente de ce téléphone', skipOffstage: false));
    await shot(tester, 'f2508-session-suivante');
    result('F25 réussi');
  });
}
