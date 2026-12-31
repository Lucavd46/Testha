import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/phrases.dart';
import 'package:unlimited/core/offline/offline_cache.dart';
import 'a11y_audit.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// F24 « Faire une demande d'aide avec très peu de gestes ». Phrases, personnes et positions fictives.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

const _tall = Size(412, 3200);
final _offline = ApiException(null, 'offline', 'Impossible de joindre le serveur.');
const _board = PhraseBoard(phrases: [
  Phrase(id: 'a', text: 'Pouvez-vous ouvrir la porte ?', home: true),
  Phrase(id: 'b', text: 'Texte privé fictif', home: true, hidden: true),
  Phrase(id: 'c', text: 'Laissez-moi le temps de répondre'),
]);
Future<MemoryOfflineCache> _phone([PhraseBoard b = _board, bool dirty = false, int version = 1]) async {
  final c = MemoryOfflineCache();
  await c.put('phrases', {'version': version, 'dirty': dirty, 'board': b.toJson()});
  return c;
}

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  testWidgets('recette : sans réseau, sans GPS, sans voix, une phrase favorite en un appui depuis l’accueil', (tester) async {
    final repo = FakeRepository()..failHome = true..phrasesError = _offline;
    await pumpApp(tester, repoOverride: repo, offline: await _phone(), voice: FakeVoice(ready: false), size: _tall);
    // Une phrase masquée ne montre pas son texte sur l'accueil.
    expect(find.text('Texte privé fictif'), findsNothing);
    expect(find.text('Phrase masquée 2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('say-home-a')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('say-text')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('say-text'))).style!.fontSize, greaterThanOrEqualTo(28));
    await tester.tap(find.byKey(const Key('say-speak')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('voice-missing')), findsOneWidget);
    await tester.tap(find.byKey(const Key('say-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('say-home-a')), findsOneWidget);
  });

  testWidgets('accueil jamais configuré : deux appuis', (tester) async {
    await pumpApp(tester, repoOverride: FakeRepository()..failHome = true..phrasesError = _offline, size: _tall);
    await tester.tap(find.byKey(const Key('say-open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('say-door')));
    await tester.pumpAndSettle();
    expect(find.text('Pouvez-vous ouvrir la porte ?'), findsOneWidget);
  });

  testWidgets('voix : lue sur demande, arrêtée tout de suite, coupée en quittant', (tester) async {
    final voice = FakeVoice();
    final h = await pumpApp(tester, location: '/say/show?id=a', offline: await _phone(), voice: voice);
    expect(voice.said, isEmpty);
    await tester.tap(find.byKey(const Key('say-speak')));
    await tester.pumpAndSettle();
    expect(voice.said, ['Pouvez-vous ouvrir la porte ?']);
    await tester.tap(find.byKey(const Key('say-stop')));
    expect(voice.stops, 1);
    h.router.go('/home');
    await tester.pumpAndSettle();
    expect(voice.stops, greaterThan(1));
  });

  for (final reader in [false, true]) {
    testWidgets('lecture dès l’affichage, lecteur d’écran ${reader ? 'actif : l’app se tait' : 'absent : une seule fois'}', (tester) async {
      final voice = FakeVoice();
      tester.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(accessibleNavigation: reader);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await pumpApp(tester, location: '/say/show?id=a', offline: await _phone(_board.copyWith(voice: VoiceMode.auto)), voice: voice);
      await tester.pumpAndSettle();
      expect(voice.said.length, reader ? 0 : 1);
      // Dite une seule fois par le lecteur d'écran : un seul nœud porte la phrase, sans zone annoncée.
      final h = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Pouvez-vous ouvrir la porte ?'), findsOneWidget);
      expect(tester.getSemantics(find.byKey(const Key('say-text'))).flagsCollection.isLiveRegion, isFalse);
      h.dispose();
    });
  }

  testWidgets('mode silencieux : aucun bouton de voix', (tester) async {
    await pumpApp(tester, location: '/say/show?id=a', offline: await _phone(_board.copyWith(voice: VoiceMode.off)));
    expect(find.byKey(const Key('say-speak')), findsNothing);
  });

  testWidgets('ordonner par boutons, écrire, sauvegarder ; hors réseau la copie du téléphone suffit', (tester) async {
    final repo = FakeRepository()..savedBoard = (version: 1, board: _board);
    final phone = await _phone();
    await pumpApp(tester, location: '/say/manage', repoOverride: repo, offline: phone, size: _tall);
    await _tap(tester, find.byTooltip('Descendre : Pouvez-vous ouvrir la porte ?'));
    expect(repo.phraseSaves.single.board.phrases.map((p) => p.id), ['b', 'a', 'c']);
    expect(find.textContaining('sauvegardées dans votre compte'), findsOneWidget);
    repo.phrasesError = _offline;
    await _tap(tester, find.byKey(const Key('phrase-add')));
    await tester.enterText(find.byKey(const Key('phrase-text')), 'Où est l’ascenseur ?');
    await _tap(tester, find.byKey(const Key('sheet-save')));
    expect(find.textContaining('La sauvegarde se fera avec le réseau'), findsOneWidget);
    final kept = (await phone.get('phrases'))!.json as Map;
    expect([kept['dirty'], ((kept['board'] as Map)['phrases'] as List).length], [true, 4]);
  });

  testWidgets('modifiées sur deux appareils : aucune phrase perdue', (tester) async {
    final theirs = PhraseBoard(phrases: [_board.phrases.first, const Phrase(id: 'z', text: 'Écrite sur l’autre téléphone')]);
    final repo = FakeRepository()..phrasesError = ApiException(409, 'phrases_changed', 'Vos phrases ont changé', const {}, {'version': 5, 'board': theirs.toJson()});
    await pumpApp(tester, location: '/say/manage', repoOverride: repo, offline: await _phone(_board, true), size: _tall);
    await tester.pumpAndSettle();
    expect(repo.phraseSaves.single.version, 5);
    expect(repo.phraseSaves.single.board.phrases.map((p) => p.id), ['a', 'b', 'c', 'z']);
  });

  testWidgets('sans accord sur les besoins : seulement sur ce téléphone, et dit', (tester) async {
    final repo = FakeRepository()..phrasesError = ApiException(403, 'needs_consent_required', 'Accord nécessaire');
    await pumpApp(tester, location: '/say/manage', repoOverride: repo, offline: await _phone(_board, true, 0), size: _tall);
    await tester.pumpAndSettle();
    expect(find.textContaining('Gardées seulement sur ce téléphone'), findsOneWidget);
  });

  testWidgets('prévenir un proche : destinataire, texte et position montrés avant ; revenir n’envoie rien', (tester) async {
    final sent = <(String?, String)>[];
    final gps = FakeLocator(fix: (lat: 48.12345678, lon: 2.5, accuracyM: 24.2, at: DateTime(2027, 1, 5, 14, 5)));
    final repo = FakeRepository();
    final h = await pumpApp(tester, location: '/say', repoOverride: repo, size: _tall, locator: gps, openMessages: (p, t) async {
      sent.add((p, t));
      return true;
    });
    await _tap(tester, find.byKey(const Key('open-reach')));
    expect(gps.asked, 0);
    final who = (await repo.helpers()).firstWhere((x) => x.phone != null);
    await _tap(tester, find.byKey(Key('to-${who.name}')));
    await _tap(tester, find.byKey(const Key('fix-add')));
    expect(find.text('Position ajoutée, à 25 m près, relevée à 14 h 05.'), findsOneWidget);
    final preview = find.descendant(of: find.byKey(const Key('reach-preview')), matching: find.textContaining('mlat=48.12346'));
    expect(preview, findsOneWidget);
    // Retour avant l'ouverture : rien n'est parti.
    h.router.pop();
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    await _tap(tester, find.byKey(const Key('open-reach')));
    expect(find.byKey(const Key('fix')), findsNothing);
    await _tap(tester, find.byKey(const Key('reach-open')));
    expect(sent.single, (null, 'J’ai besoin d’aide. Peux-tu me rappeler ?'));
  });

  testWidgets('sans GPS : la raison est dite, un repère écrit la remplace', (tester) async {
    await pumpApp(tester, location: '/say/reach', size: _tall, openMessages: (_, _) async => false);
    await _tap(tester, find.byKey(const Key('fix-add')));
    expect(find.byKey(const Key('no-fix')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('reach-where')), 'Devant la mairie');
    await tester.pumpAndSettle();
    expect(find.textContaining('Je suis ici : Devant la mairie'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('reach-open')));
    expect(find.byKey(const Key('reach-error')), findsOneWidget);
  });

  testWidgets('phrase libre : affichée, jamais enregistrée', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/say', repoOverride: repo, size: _tall);
    await _tap(tester, find.byKey(const Key('open-free')));
    await tester.enterText(find.byKey(const Key('free-text')), 'Je cherche la sortie');
    await tester.pump();
    await _tap(tester, find.byKey(const Key('free-show')));
    expect(find.text('Je cherche la sortie'), findsOneWidget);
    expect(repo.phraseSaves, isEmpty);
  });

  test('ces copies ne vieillissent pas', () async {
    final c = await _phone();
    c.data['agenda'] = (json: const {}, at: DateTime(2020));
    c.data['phrases'] = (json: c.data['phrases']!.json, at: DateTime(2020));
    await c.prune(const Duration(days: 31));
    expect(c.data.keys, ['phrases']);
  });

  group('accessibilité', () {
    for (final route in ['/say', '/say/show?id=a', '/say/manage', '/say/reach', '/home']) {
      for (final mode in ['clair', 'sombre', 'contraste élevé', '320 dp et 200 %', 'simplifié']) {
        testWidgets('$route, $mode', (tester) async {
          final small = mode.startsWith('320');
          final h = tester.ensureSemantics();
          await pumpApp(tester, location: route, offline: await _phone(), size: small ? const Size(320, 9000) : const Size(412, 5000), textScale: small ? 2 : 1,
              platformBrightness: mode == 'sombre' ? Brightness.dark : Brightness.light, prefs: {if (mode == 'contraste élevé') 'highContrast': true, if (mode == 'simplifié') 'simplified': true});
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
