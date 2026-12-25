import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/repository.dart';
import 'helpers.dart';

const mine = TogetherProfile(id: '11111111-1111-4111-8111-111111111111', alias: 'Alex', interests: ['concerts']);
const sam = TogetherProfile(id: '22222222-2222-4222-8222-222222222222', alias: 'Sam', interests: ['musique']);

Future<void> reveal(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isNotEmpty) {
    await tester.ensureVisible(finder);
  } else {
    await tester.scrollUntilVisible(finder, 160, maxScrolls: 30, scrollable: find.byType(Scrollable).first);
  }
  await tester.pumpAndSettle();
}

/// Renseigne le mois et l'année de naissance dans le formulaire de profil Together.
Future<void> enterBirth(WidgetTester tester, String month, String year) async {
  await reveal(tester, find.byType(DropdownButtonFormField<int>));
  await tester.tap(find.byType(DropdownButtonFormField<int>));
  await tester.pumpAndSettle();
  await tester.tap(find.text(month).last);
  await tester.pumpAndSettle();
  final field = find.widgetWithText(TextField, 'Année de naissance');
  await reveal(tester, field);
  await tester.enterText(field, year);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('profil distinct : âge, règles et consentement requis, annuaire désactivé par défaut', (tester) async {
    final h = await pumpApp(tester, location: '/together');
    expect(find.text('Créer mon profil Together'), findsOneWidget);
    await reveal(tester, find.text('Créer mon profil Together'));
    await tester.tap(find.text('Créer mon profil Together'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Alex');
    final save = find.widgetWithText(FilledButton, 'Enregistrer mon profil');
    Future<void> check(Key key) async {
      await reveal(tester, find.byKey(key));
      expect(tester.widget<CheckboxListTile>(find.byKey(key)).value, isFalse);
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
    }
    Future<void> expectSave(bool enabled) async {
      await reveal(tester, save);
      expect(tester.widget<FilledButton>(save).onPressed != null, enabled);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
      await tester.pumpAndSettle();
    }
    await enterBirth(tester, 'Juin', '1990');
    await reveal(tester, find.byType(SwitchListTile));
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
    await expectSave(false);
    await check(const Key('accept-rules'));
    await expectSave(false);
    await check(const Key('accept-profile'));
    await reveal(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(h.repo.calls, contains('saveTogether:Alex:false'));
    expect(h.repo.calls, contains('saveTogetherConsent:1990-6:2026-12-25'));
    expect(h.repo.togetherData.me?.discoverable, isFalse);
  });

  testWidgets('accepter une invitation puis bloquer le contact avec confirmation', (tester) async {
    final repo = FakeRepository()..togetherData = const TogetherDashboard(me: mine, connections: [
      TogetherConnection(id: 'request-1', state: 'INCOMING', profile: sam),
    ]);
    await pumpApp(tester, location: '/together', repoOverride: repo);
    final accept = find.widgetWithText(FilledButton, 'Accepter');
    await reveal(tester, accept);
    await tester.tap(accept);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('acceptTogether:request-1'));
    final options = find.byTooltip('Options pour Sam');
    await reveal(tester, options);
    await tester.tap(options);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Bloquer'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Confirmer'));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('blockTogether:${sam.id}'));
    expect(repo.togetherData.connections, isEmpty);
  });

  testWidgets('annuaire : inviter un profil choisi', (tester) async {
    final repo = FakeRepository()
      ..togetherData = const TogetherDashboard(me: mine)
      ..directoryData = const TogetherDirectory(items: [sam]);
    await pumpApp(tester, location: '/together/discover', repoOverride: repo);
    final invite = find.widgetWithText(FilledButton, 'Inviter');
    await reveal(tester, invite);
    await tester.tap(invite);
    await tester.pumpAndSettle();
    expect(repo.calls, contains('inviteTogether:${sam.id}'));
  });

  for (final loc in ['/together', '/together/edit', '/together/discover']) {
    testWidgets('Together 320 dp, texte 200 % : $loc', (tester) async {
      final repo = FakeRepository()..togetherData = const TogetherDashboard(me: mine);
      await pumpApp(tester, location: loc, repoOverride: repo, textScale: 2, size: const Size(320, 640));
      expect(find.byType(Scaffold), findsWidgets);
      // Parcourir le contenu verticalement, y compris les contrôles sous la ligne de flottaison.
      for (var i = 0; i < 10; i++) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -250));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  }
}
