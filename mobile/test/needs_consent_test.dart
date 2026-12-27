import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/features/profile/needs_consent.dart';
import 'a11y_audit.dart';
import 'helpers.dart';

/// Accord explicite avant d'enregistrer des besoins d'accessibilité (RGPD, article 9).
Finder get _box => find.byKey(const Key('needs-consent'));
bool _checked(WidgetTester t) => t.widget<CheckboxListTile>(_box).value!;

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

/// Personne qui vient de s'inscrire : aucun accord donné.
Future<Harness> _newcomer(WidgetTester tester) async {
  final h = await pumpApp(tester, location: '/onboarding', repoOverride: FakeRepository()..needsConsent = false);
  await tester.pumpAndSettle();
  return h;
}

void main() {
  group('accueil', () {
    testWidgets('sans accord : ni mobilité, ni besoins, ni routines, et rien n’est envoyé', (tester) async {
      final h = await _newcomer(tester);
      expect(find.text('Étape 1 sur 4'), findsOneWidget);
      expect(find.text('Texte plus grand'), findsOneWidget, reason: 'la lisibilité se règle avant de lire la suite');
      await _tap(tester, find.text('Suivant'));
      expect(_checked(tester), isFalse, reason: 'jamais cochée d’avance');
      await _tap(tester, find.text('Suivant'));
      expect(find.text('Vos envies'), findsOneWidget);
      await _tap(tester, find.text('Suivant'));
      await _tap(tester, find.text('C’est parti'));
      expect(h.repo.calls.where((c) => c.startsWith('updateProfile')), ['updateProfile:onboardingCompleted']);
    });

    testWidgets('avec accord : les étapes apparaissent et la version acceptée est envoyée', (tester) async {
      final h = await _newcomer(tester);
      await _tap(tester, find.text('Suivant'));
      await _tap(tester, _box);
      expect(find.text('Étape 2 sur 5'), findsOneWidget);
      await _tap(tester, find.text('Suivant'));
      expect(h.repo.sent.single, {'needsConsent': fixture('needs_consent')['version']}, reason: 'l’accord part avant tout besoin');
      expect(find.text('Comment vous déplacez-vous ?'), findsOneWidget);
      await _tap(tester, find.text('Scooter'));
      await _tap(tester, find.text('Passer'));
      expect(h.repo.calls.where((c) => c.startsWith('updateProfile')).last, 'updateProfile:mobilityModes,onboardingCompleted');
    });

    testWidgets('accord décoché ensuite : les choix déjà faits ne partent pas', (tester) async {
      final h = await _newcomer(tester);
      await _tap(tester, find.text('Suivant'));
      await _tap(tester, _box);
      await _tap(tester, find.text('Suivant'));
      await _tap(tester, find.text('Scooter'));
      await _tap(tester, find.byTooltip('Précédent'));
      await _tap(tester, _box);
      await _tap(tester, find.text('Retirer et effacer'));
      expect(h.repo.calls, contains('withdrawNeedsConsent'));
      expect(_checked(tester), isFalse);
      await _tap(tester, find.text('Passer'));
      expect(h.repo.sent.any((p) => p.containsKey('mobilityModes')), isFalse);
    });
  });

  testWidgets('modifier ses besoins sans accord : refuser n’enregistre rien, accepter enregistre', (tester) async {
    final h = await pumpApp(tester, location: '/profile/needs');
    h.repo.needsConsent = false;
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Enregistrer'));
    expect(_checked(tester), isFalse);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Accepter et enregistrer')).onPressed, isNull);
    await _tap(tester, find.text('Ne pas accepter'));
    expect(h.repo.calls.where((c) => c.startsWith('updateProfile')), isEmpty);
    expect(find.textContaining('Rien n’a été enregistré'), findsOneWidget);

    ScaffoldMessenger.of(tester.element(find.text('Enregistrer'))).removeCurrentSnackBar();
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Enregistrer'));
    await _tap(tester, _box);
    await _tap(tester, find.text('Accepter et enregistrer'));
    expect(h.repo.calls.where((c) => c.startsWith('updateProfile')), hasLength(2), reason: 'accord, puis besoins');
  });

  test('ce qui révèle un soin ou une aide demande l’accord, pas le reste', () {
    expect(revealsCare({'category': 'CARE'}), isTrue);
    expect(revealsCare({'category': 'HUMAN_AID'}), isTrue);
    expect(revealsCare({'category': 'PERSONAL', 'helperId': 'x'}), isTrue);
    expect(revealsCare({'category': 'PERSONAL', 'prescribed': false, 'helperId': null}), isFalse);
  });

  testWidgets('Consentements : date affichée, retrait après confirmation, puis nouvel accord possible', (tester) async {
    final h = await pumpApp(tester, location: '/profile/consents');
    await tester.pumpAndSettle();
    expect(find.textContaining('Accord donné le 25 décembre 2026'), findsOneWidget);
    await _tap(tester, find.text('Retirer mon accord'));
    await _tap(tester, find.text('Garder'));
    expect(h.repo.calls, isNot(contains('withdrawNeedsConsent')));
    await _tap(tester, find.text('Retirer mon accord'));
    expect(find.textContaining('vos soins et aides du planning, vos démarches'), findsOneWidget);
    await _tap(tester, find.text('Retirer et effacer'));
    expect(h.repo.calls, contains('withdrawNeedsConsent'));
    await tester.scrollUntilVisible(find.text('Lire et donner mon accord'), -60, scrollable: find.byType(Scrollable).first);
    expect(find.text('Lire et donner mon accord'), findsOneWidget);
    await _tap(tester, find.text('Lire et donner mon accord'));
    expect(ambiguousNames(tester), isEmpty);
    await _tap(tester, _box);
    await _tap(tester, find.text('Accepter et enregistrer'));
    expect(find.text('Retirer mon accord'), findsOneWidget);
  });
}
