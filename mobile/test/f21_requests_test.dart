import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// F21 « Suivre une demande de place PMR ou d'assistance ». Fixture : réponses réelles du serveur, service fictif.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

const _tall = Size(412, 5200);
Finder _in(String key, String text) => find.descendant(of: find.byKey(Key(key)), matching: find.textContaining(text, findRichText: true));

Future<FakeRepository> _reply(WidgetTester tester, {String reading = 'read', String state = 'sent', String text = 'Votre aller est confirmé, retour sur liste d’attente.'}) async {
  final repo = FakeRepository()
    ..requestCase = state
    ..readingCase = reading;
  await pumpApp(tester, location: '/requests/r/reply', repoOverride: repo, size: _tall);
  await tester.enterText(find.byKey(const Key('reply-text')), text);
  await _tap(tester, find.byKey(const Key('reply-read')));
  return repo;
}

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  testWidgets('réponse partielle : l’aller confirmé, le retour en attente, le billet pas encore obtenu', (tester) async {
    await pumpApp(tester, location: '/requests/r', repoOverride: FakeRepository(), size: _tall);
    expect(find.text('Réponse partielle'), findsOneWidget);
    expect(_in('segment-out', 'Confirmé'), findsOneWidget);
    expect(_in('segment-out', 'Selon le message gardé'), findsOneWidget);
    expect(_in('segment-back', 'En attente, pas confirmé'), findsOneWidget);
    expect(_in('segment-ticket', 'Demande envoyée, selon vous'), findsOneWidget);
  });

  testWidgets('lire un message n’enregistre rien ; valider envoie seulement les points cochés, avec leur passage', (tester) async {
    final repo = await _reply(tester);
    expect(repo.requestChanges, isEmpty);
    expect(find.text('Aller : confirmé'), findsOneWidget);
    expect(find.text('Retour : en attente, pas confirmé'), findsOneWidget);
    expect(find.text('Valider 2 points'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('proposal-1')));
    expect(find.text('Valider 1 point'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('reply-save')));
    final c = repo.requestChanges.single;
    expect(c['op'], 'import');
    expect([for (final a in c['accepted'] as List) ((a as Map)['segmentId'], a['state'], a['quote'])], [('out', 'confirmed', 'Votre aller est confirmé')]);
    expect(c['ref'], 'AB12CD');
  });

  testWidgets('message flou, autre date : rien de coché ; il faut dire de quoi il s’agit', (tester) async {
    final repo = await _reply(tester, reading: 'unclear');
    expect(find.text('Garder le message seul'), findsOneWidget);
    expect(find.textContaining('ne dit pas clairement'), findsOneWidget);
    expect(find.textContaining('ce n’est pas la date de votre demande'), findsWidgets);
    await _tap(tester, find.byKey(const Key('proposal-0')));
    await _tap(tester, find.byKey(const Key('reply-save')));
    expect(find.byKey(const Key('reply-error')), findsOneWidget);
    expect(repo.requestChanges, isEmpty);
    await _tap(tester, find.byKey(const Key('target-0-ticket')));
    await _tap(tester, find.byKey(const Key('reply-save')));
    expect(((repo.requestChanges.single['accepted'] as List).single as Map)['segmentId'], 'ticket');
  });

  testWidgets('même message collé deux fois : dit clairement', (tester) async {
    await _reply(tester, reading: 'again', state: 'partial');
    expect(find.byKey(const Key('reply-again')), findsOneWidget);
  });

  testWidgets('erreur à la validation : le texte et les choix restent', (tester) async {
    final repo = await _reply(tester);
    repo.requestError = ApiException(409, 'request_changed', 'Cette demande a changé entre-temps : rechargez-la');
    await _tap(tester, find.byKey(const Key('reply-save')));
    expect(find.textContaining('a changé entre-temps'), findsOneWidget);
    expect(find.text('Valider 2 points'), findsOneWidget);
  });

  testWidgets('date changée : point à revérifier, gardé d’un appui', (tester) async {
    final repo = FakeRepository()..requestCase = 'moved';
    await pumpApp(tester, location: '/requests/r', repoOverride: repo, size: _tall);
    expect(_in('segment-out', 'À revérifier'), findsOneWidget);
    expect(_in('segment-out', 'La date a changé'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('segment-out')));
    await _tap(tester, find.byKey(const Key('segment-keep')));
    expect(repo.requestChanges.single, containsPair('op', 'keep'));
  });

  testWidgets('envoi seulement déclaré : ouvrir la messagerie ou copier ne change rien', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String;
      return null;
    });
    final repo = FakeRepository()..requestCase = 'empty';
    await pumpApp(tester, location: '/requests/r', repoOverride: repo, size: _tall);
    expect(find.text('Brouillon, rien d’envoyé'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('request-copy')));
    expect(copied, contains('• l’aller'));
    expect(repo.requestChanges, isEmpty);
    await _tap(tester, find.byKey(const Key('request-sent')));
    expect(repo.requestChanges.single, containsPair('op', 'sent'));
  });

  testWidgets('contact : une adresse de site non chiffrée est refusée avant l’envoi', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/requests/r', repoOverride: repo, size: _tall);
    await _tap(tester, find.byKey(const Key('request-channel')));
    await _tap(tester, find.text('Site'));
    await tester.enterText(find.byKey(const Key('channel-value')), 'http://service.invalid');
    await _tap(tester, find.byKey(const Key('sheet-save')));
    expect(find.text('L’adresse doit commencer par https://.'), findsOneWidget);
    await _tap(tester, find.text('Téléphone'));
    await tester.enterText(find.byKey(const Key('channel-value')), '04 00 00 00 00');
    await _tap(tester, find.byKey(const Key('sheet-save')));
    expect(repo.requestChanges.single['channel'], {'type': 'phone', 'value': '04 00 00 00 00'});
  });

  testWidgets('nouvelle demande depuis une étape de voyage : nom, type, date et lien repris', (tester) async {
    final repo = FakeRepository()..requestCase = 'none';
    await pumpApp(tester, location: '/requests?tripId=t&itemId=aller&title=Train%20fictif&date=2027-03-12&kind=train', repoOverride: repo);
    await _tap(tester, find.byKey(const Key('request-new')));
    await _tap(tester, find.byKey(const Key('request-create')));
    expect(repo.requestChanges.single, allOf(containsPair('kind', 'train'), containsPair('title', 'Train fictif'), containsPair('date', '2027-03-12'), containsPair('itemId', 'aller')));
    expect(find.text('Point par point'), findsOneWidget);
  });

  group('accessibilité', () {
    for (final (route, state, open) in [
      ('/requests', 'partial', ''), ('/requests', 'none', ''), ('/requests/new?date=2027-03-12&backDate=2027-03-14', 'partial', ''), ('/requests/r', 'partial', ''), ('/requests/r', 'moved', ''), ('/requests/r', 'empty', ''),
      ('/requests/r', 'moved', 'segment-out'), ('/requests/r', 'partial', 'request-channel'), ('/requests/r/reply', 'partial', ''), ('/requests/r/reply', 'partial', 'read'), ('/requests/r/reply', 'partial', 'unclear'),
    ]) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %', 'simplifié']) {
        testWidgets('$route, $state, $open, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          final reading = open == 'read' || open == 'unclear';
          await pumpApp(tester, location: route, repoOverride: FakeRepository()..requestCase = state..readingCase = reading ? open : 'read', size: small ? const Size(320, 9000) : const Size(412, 5000), textScale: small ? 2 : 1,
              platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light, prefs: {if (mode == 'contraste élevé') 'highContrast': true, if (mode == 'simplifié') 'simplified': true});
          if (reading) {
            await tester.enterText(find.byKey(const Key('reply-text')), 'Votre demande est confirmée.');
            await _tap(tester, find.byKey(const Key('reply-read')));
          } else if (open.isNotEmpty) {
            await _tap(tester, find.byKey(Key(open)));
          }
          expect(tester.takeException(), isNull);
          expect(ambiguousNames(tester), isEmpty);
          // « Fond » : voile du système derrière une feuille, fermée aussi par Retour.
          expect(unreachable(tester).where((n) => n != 'pas de focus : Fond'), isEmpty);
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          h.dispose();
        });
      }
    }
  });
}
