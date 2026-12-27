import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/launch/launch_bridge.dart';
import 'package:unlimited/features/homes/home_store.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

/// F26 « Comparer des logements pendant une visite ». Réponses réelles du serveur, tout est fictif.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await reveal(tester, f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

const _tall = Size(412, 5200);
final _offline = ApiException(null, 'offline', 'Pas de réseau');
Finder _in(String key, String text) => find.descendant(of: find.byKey(Key(key)), matching: find.textContaining(text));
Map<String, dynamic> _draft(Harness h) => jsonDecode(utf8.decode(h.files.data['homevisit-home']!.bytes)) as Map<String, dynamic>;
Future<void> _wait(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  testWidgets('liste : raisons de chaque exclusion, montant incomplet gardé, filtre dit', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/homes', repoOverride: repo, size: _tall);
    expect(_in('home-good', 'Vos indispensables sont respectés'), findsOneWidget);
    expect(_in('home-home', 'À vérifier : Profondeur de l’ascenseur.'), findsOneWidget);
    expect(_in('home-blocked', 'Seuil de l’entrée de l’immeuble : 15 cm. 13 cm de trop.'), findsOneWidget);
    expect(_in('home-home', '650 € par mois, charges inconnues'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('home-filter')));
    await tester.enterText(find.byKey(const Key('amount')), '700');
    await _tap(tester, find.byKey(const Key('sheet-save')));
    expect(repo.homeCalls.last, ('list', 70000));
    expect(find.textContaining('1 logement masqué : au-dessus de 700 €'), findsOneWidget);
    // Le moins cher reste bloqué : son prix ne cache pas la marche.
    expect(_in('home-blocked', 'Un indispensable manque'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('home-filter-off')));
    expect(repo.homeCalls.last, ('list', null));
  });

  testWidgets('fiche : questions partagées sans note ni repère', (tester) async {
    final repo = FakeRepository(), sent = <String>[];
    await pumpApp(tester, location: '/homes/home', repoOverride: repo, size: _tall, sharedTexts: sent);
    expect(find.textContaining('agence pressée'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('home-share')));
    expect(sent.single, contains('profondeur intérieure de l’ascenseur'));
    expect(sent.single, isNot(contains('pressée')));
    expect(sent.single, isNot(contains('120')));
  });

  testWidgets('travaux envisagés : cités, sans lever le point bloquant', (tester) async {
    final repo = FakeRepository();
    repo.homeEdit = (j) => ((j['blocked'] as List).first as Map)['works'] = ['Rampe amovible (350 €)'];
    await pumpApp(tester, location: '/homes/blocked', repoOverride: repo, size: _tall);
    expect(find.textContaining('Travaux envisagés : Rampe amovible (350 €). Le point reste bloquant'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('work-add')));
    await tester.enterText(find.byKey(const Key('work-label')), 'Barre d’appui');
    await tester.enterText(find.byKey(const Key('work-cost')), '45,50');
    await _tap(tester, find.byKey(const Key('sheet-save')));
    final w = repo.homeCalls.last.$2! as Map;
    expect((w['op'], w['label'], w['costCents'], w['ask']), ('work', 'Barre d’appui', 4550, false));
  });

  testWidgets('annonce : rien n’est rempli sans appui, le lien reste du texte', (tester) async {
    final repo = FakeRepository()
      ..found = const [(field: 'rent', value: 72050, text: '720,50 €', excerpt: 'Loyer 720,50 €'), (field: 'charges', value: 0, text: 'Comprises dans le loyer', excerpt: 'CC'), (field: 'lift', value: 'yes', text: 'Ascenseur', excerpt: 'avec ascenseur')];
    final h = await pumpApp(tester, location: '/homes/new', repoOverride: repo, size: _tall);
    await tester.enterText(find.byKey(const Key('home-ad')), 'https://exemple.invalid Loyer 720,50 € CC avec ascenseur');
    await _tap(tester, find.byKey(const Key('ad-read')));
    TextField field(String k) => tester.widget(find.descendant(of: find.byKey(Key(k)), matching: find.byType(TextField)));
    expect(field('home-rent').controller!.text, '');
    for (final f in ['rent', 'charges', 'lift']) {
      await _tap(tester, find.byKey(Key('found-$f')));
    }
    expect(field('home-rent').controller!.text, '720,50');
    await _tap(tester, find.byKey(const Key('home-save')));
    expect(find.text('Donnez un nom à ce logement.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('home-name')), 'Fictif');
    await _tap(tester, find.byKey(const Key('home-save')));
    final b = repo.homeCalls.lastWhere((c) => c.$1 == 'create').$2! as Map;
    expect(((b['info'] as Map)['rentCents'], (b['info'] as Map)['chargesCents'], (b['info'] as Map)['floor']), (72050, 0, null));
    expect(b['adFacts'], [{'key': 'lift', 'value': 'yes'}]);
    expect(h.router.routerDelegate.currentConfiguration.matches.last.matchedLocation, '/homes/home');
  });

  testWidgets('texte partagé par une autre app : montré, jamais enregistré seul', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, repoOverride: repo, size: _tall);
    final data = const StandardMethodCodec().encodeMethodCall(const MethodCall('text', 'Annonce fictive, loyer 600 €'));
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(launchChannel.name, data, (_) {});
    await tester.pumpAndSettle();
    expect(find.text('Annonce fictive, loyer 600 €'), findsOneWidget);
    expect(repo.homeCalls, isEmpty);
  });

  testWidgets('sans réseau : la liste gardée mène à la visite commencée ; un filtre n’y cache rien', (tester) async {
    final repo = FakeRepository()..homeDetail = 'home';
    final h = await pumpApp(tester, location: '/homes', repoOverride: repo, size: _tall);
    expect(find.byKey(const Key('homes-saved')), findsNothing);
    final names = [for (final i in FakeRepository.homeFixture('list')['items'] as List) (i as Map)['name'] as String];
    h.router.go('/profile');
    await tester.pumpAndSettle();
    repo.homeReadError = _offline;
    h.container.read(homeFilterProvider.notifier).set(50000);
    h.router.go('/homes');
    await tester.pumpAndSettle();
    expect(find.textContaining('Le filtre n’est pas appliqué'), findsOneWidget);
    expect(find.text('Tous vos logements sont affichés.'), findsOneWidget);
    for (final n in names) {
      expect(find.text(n), findsOneWidget);
    }
    // Déconnexion : plus aucune copie.
    await h.files.clear();
    h.router.go('/profile');
    await tester.pumpAndSettle();
    h.router.go('/homes');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('homes-saved')), findsNothing);
    expect(find.text(names.first), findsNothing);
  });

  testWidgets('visite sans réseau, app fermée au milieu d’un nombre : même question, même saisie, envoi au retour', (tester) async {
    final repo = FakeRepository()..homeDetail = 'home';
    repo.homeEdit = (j) => j['facts'] = [];
    final h = await pumpApp(tester, location: '/homes/home', repoOverride: repo, size: _tall);
    repo.homeReadError = _offline;
    repo.homeError = _offline;
    h.router.go('/homes');
    await tester.pumpAndSettle();
    h.router.go('/homes/home');
    await tester.pumpAndSettle();
    expect(find.textContaining('Sans réseau : copie du'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('home-visit')));
    await _tap(tester, find.byKey(const Key('visit-start')));
    expect(find.text('Question 1 sur 14'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('visit-yes')));
    await _tap(tester, find.byKey(const Key('visit-next')));
    await tester.enterText(find.byKey(const Key('visit-measure')), '9');
    await tester.enterText(find.byKey(const Key('visit-note')), 'Porte lourde');
    await _wait(tester);
    expect(((_draft(h)['answers'] as Map)['entrance_width'] as Map)['typed'], '9');
    // Écran quitté puis rouvert : tout est là.
    h.router.go('/homes');
    await tester.pumpAndSettle();
    h.router.go('/homes/home');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Reprendre la visite'));
    expect(find.text('Question 2 sur 14'), findsOneWidget);
    expect(find.text('9'), findsOneWidget);
    // 9 cm : unité ou nombre faux, dit sur place.
    await _tap(tester, find.byKey(const Key('visit-next')));
    expect(find.textContaining('9 cm : cette mesure semble impossible'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('visit-measure')), '92,5');
    for (var i = 0; i < 13; i++) {
      await _tap(tester, find.byKey(const Key('visit-next')));
    }
    expect(find.text('2 réponses sur 14'), findsOneWidget);
    expect(_in('sum-entrance_width', '92,5 cm. Porte lourde'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('visit-save')));
    expect(find.textContaining('Votre visite est gardée sur ce téléphone'), findsOneWidget);
    expect(_draft(h)['finished'], isTrue);
    // Réseau revenu : la visite part à l'ouverture de la fiche, une seule fois.
    repo.homeReadError = null;
    repo.homeError = null;
    h.router.go('/homes');
    await tester.pumpAndSettle();
    h.router.go('/homes/home');
    await tester.pumpAndSettle();
    final sent = repo.homeCalls.where((c) => c.$1 == 'visit').toList();
    expect(sent, hasLength(1));
    expect(((sent.single.$2! as Map)['answers'] as List).last, {'key': 'entrance_width', 'label': 'Largeur de l’entrée de l’immeuble', 'value': {'value': 92.5, 'unit': 'cm'}, 'note': 'Porte lourde'});
    expect(h.files.data.containsKey('homevisit-home'), isFalse);
    expect(find.text('Commencer une visite'), findsOneWidget);
  });

  testWidgets('photo : sur le téléphone seulement, liée au point visité, effacée avec la fiche', (tester) async {
    final repo = FakeRepository();
    repo.homeEdit = (j) => j['facts'] = [];
    final h = await pumpApp(tester, location: '/homes/home/visit', repoOverride: repo, size: _tall, photoPicker: () async => Uint8List.fromList(utf8.encode('photo fictive')));
    await _tap(tester, find.byKey(const Key('visit-start')));
    await _tap(tester, find.byKey(const Key('visit-photo')));
    expect(find.text('Ajouter une photo (1)'), findsOneWidget);
    expect(repo.homeCalls, isEmpty);
    h.router.go('/homes/home');
    await tester.pumpAndSettle();
    await reveal(tester, find.text('Photo 1, Chemin sans marche depuis la rue'));
    await _tap(tester, find.byKey(const Key('home-more')));
    await _tap(tester, find.text('Supprimer'));
    await _tap(tester, find.text('Supprimer').last);
    // Seule la liste, relue du serveur juste après, reste gardée.
    expect(h.files.data.keys.where((k) => k.startsWith('home') && k != 'homelist'), isEmpty);
    expect(repo.homeCalls, contains(('delete', 'home')));
  });

  testWidgets('critères : largeur changée, niveau choisi, refus du serveur montré', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/homes/search', repoOverride: repo, size: _tall);
    expect(_in('criterion-door_width', 'Indispensable, au moins 80 cm'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('criterion-door_width')));
    await tester.enterText(find.byKey(const Key('measure')), '86');
    await _tap(tester, find.byKey(const Key('sheet-save')));
    expect(repo.homeCalls.last.$2, {'op': 'criterion', 'key': 'door_width', 'level': 'must', 'want': {'value': 86, 'unit': 'cm'}});
    repo.homeError = ApiException(422, 'want_first', 'Choisissez d’abord votre mesure');
    await _tap(tester, find.byKey(const Key('criterion-turning')));
    await _tap(tester, find.text('Indispensable').last);
    await _tap(tester, find.byKey(const Key('sheet-save')));
    expect(find.text('Choisissez d’abord votre mesure'), findsOneWidget);
  });

  testWidgets('sans réseau, un enregistrement dit pourquoi et ne reste pas bloqué', (tester) async {
    final repo = FakeRepository();
    await pumpApp(tester, location: '/homes/home', repoOverride: repo, size: _tall);
    repo.homeError = _offline;
    await _tap(tester, find.byKey(const Key('home-notes')));
    await tester.enterText(find.byKey(const Key('notes')), 'Autre note');
    await _tap(tester, find.byKey(const Key('sheet-save')));
    expect(find.text('Pas de réseau'), findsOneWidget);
  });

  for (final (path, scale) in [('/homes', 1.0), ('/homes', 2.0), ('/homes/new', 2.0), ('/homes/search', 2.0), ('/homes/home', 1.0), ('/homes/home', 2.0), ('/homes/home/visit', 2.0)]) {
    testWidgets('accessibilité : $path à ${(scale * 100).round()} %', (tester) async {
      await pumpApp(tester, location: path, textScale: scale);
      await expectAccessibleScreen(tester);
    });
  }

  testWidgets('accessibilité : une question de visite à 200 %', (tester) async {
    final repo = FakeRepository();
    repo.homeEdit = (j) => j['facts'] = [];
    await pumpApp(tester, location: '/homes/home/visit', repoOverride: repo, textScale: 2);
    await _tap(tester, find.byKey(const Key('visit-start')));
    await expectAccessibleScreen(tester);
    await _tap(tester, find.byKey(const Key('visit-next')));
    await expectAccessibleScreen(tester);
  });
}
