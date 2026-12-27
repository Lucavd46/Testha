import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/repository.dart';
import 'package:unlimited/core/offline/offline_cache.dart';
import 'package:unlimited/features/outing/outing_controller.dart';
import 'package:unlimited/router.dart';
import 'helpers.dart';

/// F10 « En sortie ». Fixture : réponses réelles du serveur, réseau et lieu fictifs.
Future<void> _to(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 180, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

FakeRepository _active() => FakeRepository()..startOutingJson('p');

/// Lecture partie avant le démarrage de la sortie, réponse arrivée après.
class _SlowRead extends FakeRepository {
  final late = Completer<void>();
  @override
  Future<Map<String, dynamic>?> currentOutingJson() async {
    final before = await super.currentOutingJson();
    await late.future;
    return before;
  }
}

void main() {
  test('réponse de lecture en retard : elle n’efface pas la sortie qui vient de commencer', () async {
    final repo = _SlowRead();
    final c = ProviderContainer(overrides: [repositoryProvider.overrideWithValue(repo), offlineCacheProvider.overrideWithValue(MemoryOfflineCache())]);
    addTearDown(c.dispose);
    c.listen(outingProvider, (_, _) {});
    await c.read(outingProvider.notifier).start('p');
    expect(c.read(outingProvider).value?.session?.active, isTrue);
    repo.late.complete();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(c.read(outingProvider).value?.session?.active, isTrue);
    final kept = (await c.read(offlineCacheProvider).get('outing:current'))?.json as Map?;
    expect(kept?['session'], isNotNull);
  });

  testWidgets('étape actuelle, suivante, retour, et les deux actions toujours là', (tester) async {
    final h = await pumpApp(tester, location: '/outing', repoOverride: _active());
    expect(find.text('Maintenant, étape 7 sur 11'), findsOneWidget);
    expect(find.text('Concert'), findsOneWidget);
    expect(find.textContaining('Ensuite, 23 h 45 à 23 h 55'), findsOneWidget);
    expect(find.text('Chez vous à 00 h 24, 6 min de marge'), findsOneWidget);
    expect(find.byKey(const Key('go-home')), findsOneWidget);
    expect(find.byKey(const Key('problem')), findsOneWidget);
    await expectAccessibleScreen(tester);
    await tester.tap(find.byKey(const Key('step-done')));
    await tester.pumpAndSettle();
    expect(find.text('Maintenant, étape 8 sur 11'), findsOneWidget);
    await _to(tester, find.byKey(const Key('step-back')));
    await tester.tap(find.byKey(const Key('step-back')));
    await tester.pumpAndSettle();
    expect(h.repo.calls.where((c) => c.startsWith('outingStep')), ['outingStep 7', 'outingStep 6']);
  });

  testWidgets('15 min de retard : aucune solution, puis un taxi plus cher à comparer, puis un seul choix', (tester) async {
    final h = await pumpApp(tester, location: '/outing', repoOverride: _active());
    await tester.tap(find.byKey(const Key('problem')));
    await tester.pumpAndSettle();
    await expectAccessibleScreen(tester);
    await tester.tap(find.byKey(const Key('issue-delay')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('delay-15')));
    await tester.pumpAndSettle();
    expect(h.repo.replanBodies.single, {'issue': 'delay', 'minutes': 15, 'version': 1});
    expect(find.byKey(const Key('no-solution')), findsOneWidget);
    expect(find.textContaining('23 h 58'), findsNothing);
    await _to(tester, find.byKey(const Key('add-road')));
    await tester.tap(find.byKey(const Key('add-road')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('road-cost')), '38');
    await tester.tap(find.byKey(const Key('save-road')));
    await tester.pumpAndSettle();
    expect(h.repo.replanBodies.last, {'issue': 'delay', 'minutes': 15, 'tripMinutes': 20, 'costEuros': 38, 'version': 1});
    await _to(tester, find.textContaining('Prix du trajet prévu : inconnu'));
    expect(find.text('1 min plus tard que prévu'), findsOneWidget);
    expect(h.repo.calls.where((c) => c.startsWith('outingApply')), isEmpty);
    await _to(tester, find.byKey(const Key('choose-taxi')));
    await tester.tap(find.byKey(const Key('choose-taxi')));
    await tester.tap(find.byKey(const Key('choose-taxi')), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(h.repo.calls.where((c) => c.startsWith('outingApply')), hasLength(1));
    expect(find.text('Chez vous à 00 h 25, 5 min de marge'), findsOneWidget);
    await _to(tester, find.byKey(const Key('restore-1')));
    await tester.tap(find.byKey(const Key('restore-1')));
    await tester.pumpAndSettle();
    expect(h.repo.calls, contains('outingRestore 1'));
  });

  testWidgets('sans réseau : étapes possibles, données datées, aucun calcul ; l’étape part au retour du réseau', (tester) async {
    final h = await pumpApp(tester, location: '/outing', repoOverride: _active());
    h.repo.outingOffline = true;
    await tester.tap(find.byKey(const Key('step-done')));
    await tester.pumpAndSettle();
    expect(find.text('Maintenant, étape 8 sur 11'), findsOneWidget);
    expect(find.textContaining('Déroulé reçu le'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('problem'))).onPressed, isNull);
    // L'app est fermée puis rouverte, toujours sans réseau : l'étape est gardée.
    h.container.invalidate(outingProvider);
    await tester.pumpAndSettle();
    expect(find.text('Maintenant, étape 8 sur 11'), findsOneWidget);
    h.repo.outingOffline = false;
    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();
    expect(h.repo.calls.where((c) => c.startsWith('outingStep')), ['outingStep 7']);
    expect(find.byKey(const Key('outing-offline')), findsNothing);
  });

  testWidgets('terminer demande confirmation, puis plus rien n’est en cours', (tester) async {
    await pumpApp(tester, location: '/outing', repoOverride: _active());
    await _to(tester, find.byKey(const Key('end-outing')));
    await tester.tap(find.byKey(const Key('end-outing')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Terminer'));
    await tester.pumpAndSettle();
    expect(find.text('Sortie terminée.'), findsOneWidget);
    expect(find.byKey(const Key('problem')), findsNothing);
  });

  testWidgets('mode essai ou aucune sortie : dit comment commencer', (tester) async {
    await pumpApp(tester, location: '/outing');
    expect(find.text('Aucune sortie en cours.'), findsOneWidget);
  });

  testWidgets('appli relancée sans réseau : l’accueil mène à la sortie gardée sur le téléphone', (tester) async {
    final h = await pumpApp(tester, location: '/outing', repoOverride: _active());
    h.repo
      ..outingOffline = true
      ..failHome = true;
    h.container.invalidate(outingProvider);
    h.container.read(routerProvider).go('/home');
    await tester.pumpAndSettle();
    expect(find.text('Pas de connexion'), findsOneWidget);
    await tester.tap(find.byKey(const Key('resume-outing')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('outing-offline')), findsOneWidget);
    expect(find.byKey(const Key('current-step')), findsOneWidget);
  });

  testWidgets('accueil sans réseau et sans sortie : seulement l’erreur', (tester) async {
    final repo = FakeRepository()
      ..outingOffline = true
      ..failHome = true;
    await pumpApp(tester, location: '/home', repoOverride: repo);
    expect(find.text('Pas de connexion'), findsOneWidget);
    expect(find.byKey(const Key('resume-outing')), findsNothing);
  });
}
