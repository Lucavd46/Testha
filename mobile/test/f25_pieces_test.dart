import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/auth/auth_controller.dart';
import 'package:unlimited/features/admin/pieces_store.dart';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// F25 « Dossier administratif réutilisable ». Réponses réelles du serveur, tout est fictif.
/// « v1 » a été remise dans le dossier « sent » ; « v2 » la remplace dans « next ».
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

const _tall = Size(412, 5200);
Uint8List _doc(String s) => Uint8List.fromList(utf8.encode('%PDF $s'));
PiecePicker _pick(String name, String text) => () async => (name: name, bytes: _doc(text));
Finder _in(String key, String text) => find.descendant(of: find.byKey(Key(key)), matching: find.textContaining(text));

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  testWidgets('recette : le dossier déposé garde la version 1, celui à préparer prend la version 2', (tester) async {
    final h = await pumpApp(tester, location: '/admin/cases/sent', size: _tall);
    h.router.go('/admin/cases/next');
    await tester.pumpAndSettle();
    expect(_in('slot-id', 'version 2'), findsOneWidget);
    h.router.go('/admin/cases/sent');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Dossier'));
    expect(find.text('Carte d’identité fictive, version 1'), findsOneWidget);
    expect(find.textContaining('Manquait : Formulaire'), findsOneWidget);
    h.router.go('/admin/pieces/card');
    await tester.pumpAndSettle();
    expect(_in('version-1', 'Copie retirée'), findsOneWidget);
    expect(_in('version-1', 'pour Dossier fictif A'), findsOneWidget);
    expect(_in('version-2', 'Copie absente de ce téléphone'), findsOneWidget);
  });

  testWidgets('remplacer : même identifiant pour la fiche et la copie, contenu jamais envoyé', (tester) async {
    final repo = FakeRepository();
    final h = await pumpApp(tester, location: '/admin/pieces/card', repoOverride: repo, size: _tall, piecePicker: _pick('nouvelle.pdf', 'Carte nationale d’identité valable jusqu’au 13/03/2034'));
    await _tap(tester, find.byKey(const Key('piece-replace')));
    await _tap(tester, find.byKey(const Key('piece-pick')));
    expect(find.text('13 mars 2034'), findsOneWidget);
    repo.pieceError = ApiException(null, 'offline', 'Pas de réseau');
    await _tap(tester, find.byKey(const Key('piece-save')));
    expect(find.text('Pas de réseau'), findsOneWidget);
    expect(h.files.data, isEmpty);
    repo.pieceError = null;
    await _tap(tester, find.byKey(const Key('piece-save')));
    final v = repo.pieceCalls.single.$2! as Map;
    expect(v['validUntil'], '2034-03-13');
    expect((v['file'] as Map).keys, ['name', 'mime', 'size']);
    expect(h.files.data.keys.single, 'piece-${v['id']}');
    expect(jsonEncode(v), isNot(contains('nationale')));
  });

  testWidgets('PDF illisible ou protégé : raison dite, rien d’enregistré ; accès retiré aussi', (tester) async {
    final repo = FakeRepository();
    var text = 'abîmé';
    await pumpApp(tester, location: '/admin/pieces/add', repoOverride: repo, size: _tall, piecePicker: () async => text == 'révoqué' ? throw const FileSystemException('Permission denied') : (name: 'x.pdf', bytes: _doc(text)));
    for (final (t, why) in [('abîmé', 'abîmé ou incomplet'), ('verrou', 'mot de passe'), ('révoqué', 'l’accès a été retiré')]) {
      text = t;
      await _tap(tester, find.byKey(const Key('piece-pick')));
      expect(find.textContaining(why), findsOneWidget);
      expect(find.byKey(const Key('piece-file')), findsNothing);
    }
    // Sans copie, la fiche reste possible.
    await tester.enterText(find.byKey(const Key('piece-name')), 'Attestation');
    await _tap(tester, find.byKey(const Key('piece-save')));
    expect((((repo.pieceCalls.single.$2! as Map)['version']) as Map)['file'], isNull);
  });

  testWidgets('date ambiguë : rien n’est choisi d’avance, la personne choisit', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/admin/pieces/add?caseId=next&slot=id', repoOverride: repo, size: _tall, piecePicker: _pick('a.pdf', 'Passeport valable jusqu’au 03/04/2027'));
    await _tap(tester, find.byKey(const Key('piece-pick')));
    expect(find.byKey(const Key('doubt-until')), findsOneWidget);
    expect(find.text('non renseignée'), findsNWidgets(2));
    await _tap(tester, find.byKey(const Key('read-until-2027-03-04')));
    expect(find.text('4 mars 2027'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('piece-save')));
    final b = repo.pieceCalls.single.$2! as Map;
    expect((b['category'], b['name'], (b['version'] as Map)['validUntil']), ('identity', 'Pièce d’identité', '2027-03-04'));
    expect(b['use'], {'caseId': 'next', 'slot': 'id'});
  });

  testWidgets('envoi : aperçu du fichier exact, annulation sans partage, puis partage du même contenu', (tester) async {
    final sent = <String>[];
    final papers = FakePapers();
    final h = await pumpApp(tester, location: '/admin/pieces', size: _tall, papers: papers, sharer: (file, name) async => sent.add('$name ${await file.length()}'));
    await h.files.put('piece-v2', _doc('carte'));
    h.router.go('/admin/cases/next/export');
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const Key('export-build')));
    expect(_in('export-fields', 'dossier.pdf'), findsOneWidget);
    expect(find.text('Page 2 sur 2'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('export-cancel')));
    expect(sent, isEmpty);
    expect(papers.bound.single.single.text, contains('carte'));
    await tester.enterText(find.byKey(const Key('export-name')), 'a/b');
    await _tap(tester, find.byKey(const Key('export-build')));
    await reveal(tester, find.byKey(const Key('export-send')));
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('export-send')));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    expect(sent, ['a b.pdf ${utf8.encode('%PDF assemblé 1').length}']);
  });

  testWidgets('protection : verrouillée, refusée, puis plus de code sur le téléphone', (tester) async {
    final lock = FakeLock();
    final h = await pumpApp(tester, location: '/admin/pieces', size: _tall, lock: lock);
    await h.files.put('piece-v2', _doc('carte'));
    await _tap(tester, find.byKey(const Key('piece-lock')));
    expect(lock.asked, 1);
    h.router.go('/admin/cases/next/export');
    await tester.pumpAndSettle();
    lock.opens = false;
    await _tap(tester, find.byKey(const Key('export-build')));
    expect(find.byKey(const Key('export-send')), findsNothing);
    // Le bouton tourne tant que la question est ouverte : pas de repos à attendre.
    Future<void> ask() async {
      await tester.tap(find.byKey(const Key('export-build')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    lock.present = false;
    await ask();
    expect(find.text('Ce téléphone n’a plus de verrouillage'), findsOneWidget);
    await tester.tap(find.text('Garder les copies fermées'));
    await tester.pumpAndSettle();
    expect(h.files.data, hasLength(1));
    await ask();
    await tester.tap(find.text('Effacer les copies et retirer la protection'));
    await tester.pumpAndSettle();
    expect(h.files.data, isEmpty);
    expect(find.byKey(const Key('export-send')), findsNothing);
  });

  testWidgets('session suivante : aucun justificatif, la protection aussi est oubliée', (tester) async {
    final h = await pumpApp(tester, location: '/admin/pieces', size: _tall);
    await h.files.put('piece-v2', _doc('carte'));
    await _tap(tester, find.byKey(const Key('piece-lock')));
    final out = h.container.read(authProvider.notifier).logout();
    await tester.pumpAndSettle();
    await out;
    expect(h.files.data, isEmpty);
    expect(await h.container.read(pieceLockProvider.future), isFalse);
  });

  testWidgets('dépôt : la manière est demandée, la liste est montrée avant', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/admin/cases/next/deposit', repoOverride: repo, size: _tall);
    expect(find.textContaining('n’envoie rien à l’administration'), findsOneWidget);
    expect(find.text('Carte d’identité fictive, version 2'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('deposit-save')));
    expect(find.text('Dites comment vous l’avez déposé.'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('how-mail')));
    await _tap(tester, find.byKey(const Key('deposit-save')));
    expect((repo.pieceCalls.single.$2! as Map)['how'], 'mail');
  });

  testWidgets('liste personnelle : pièce en plus, et pièce existante choisie pour une ligne', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/admin/cases/next', repoOverride: repo, size: _tall);
    expect(find.textContaining('Relue par UNLIMITED le'), findsWidgets);
    await _tap(tester, find.byKey(const Key('item-add')));
    await _tap(tester, find.text('Une pièce'));
    await tester.enterText(find.byType(TextField), 'Attestation fictive');
    await tester.pump();
    await _tap(tester, find.text('Ajouter'));
    await _tap(tester, find.byTooltip(RegExp('Choisir une pièce : Formulaire')));
    await _tap(tester, find.text('Utiliser « Carte d’identité fictive »'));
    expect(repo.pieceCalls, [('item', ('piece', 'Attestation fictive')), ('slot', ('form', 'card'))]);
  });

  group('accessibilité', () {
    for (final route in ['/admin/cases/next', '/admin/cases/next/deposit', '/admin/cases/next/export', '/admin/pieces', '/admin/pieces/card', '/admin/pieces/add']) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %', 'simplifié']) {
        testWidgets('$route, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          await pumpApp(tester, location: route, size: small ? const Size(320, 9000) : const Size(412, 5000), textScale: small ? 2 : 1, piecePicker: _pick('a.pdf', 'Passeport valable jusqu’au 03/04/2027'),
              platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light, prefs: {if (mode == 'contraste élevé') 'highContrast': true, if (mode == 'simplifié') 'simplified': true});
          if (route.endsWith('add')) await _tap(tester, find.byKey(const Key('piece-pick')));
          expect(tester.takeException(), isNull);
          expect(ambiguousNames(tester), isEmpty);
          expect(unreachable(tester), isEmpty);
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          h.dispose();
        });
      }
    }
  });
}
