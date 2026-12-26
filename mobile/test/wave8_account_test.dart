import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';
import 'package:unlimited/core/api/api_client.dart';
import 'package:unlimited/core/api/models.dart';
import 'package:unlimited/core/auth/auth_controller.dart';
import 'package:unlimited/core/auth/onboarding_progress.dart';
import 'package:unlimited/core/export/export_file.dart';
import 'package:unlimited/core/settings/app_settings.dart';
import 'package:unlimited/features/profile/needs_consent.dart';
import 'a11y_audit.dart';
import 'helpers.dart';

/// Vague 8 : inscription, mot de passe, premier lancement, retours de bêta, export.
Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> _fill(WidgetTester tester, String label, String text) async {
  final f = find.widgetWithText(TextField, label);
  await tester.scrollUntilVisible(f, 120, scrollable: find.byType(Scrollable).first);
  await tester.enterText(f, text);
  await tester.pumpAndSettle();
}

Map<String, dynamic> _feedback(String id, {String status = 'RECEIVED', String kind = 'BUG'}) => {
      'id': id, 'kind': kind, 'message': 'Le bouton ne répond pas ($id)', 'screen': 'PLANNER', 'appVersion': null, 'androidVersion': null, //
      'status': status, 'statusAt': null, 'createdAt': '2026-12-26T09:00:00.000Z',
    };

class _Offline extends FakeRepository {
  @override
  Future<Profile> updateProfile(Map<String, dynamic> patch) async => throw ApiException(null, 'offline', 'Impossible de joindre le serveur.');
}

/// Le vrai contrôleur sans réseau : on garde seulement ce que l'écran lui demande.
class _Auth extends AuthController {
  final asked = <Map<String, Object?>>[];
  ApiException? refuse;
  @override
  Future<void> register({required String email, required String password, required String displayName, required int minAge, String? privacyVersion, String? inviteCode}) async {
    asked.add({'minAge': minAge, 'privacyVersion': privacyVersion, 'inviteCode': inviteCode});
    if (refuse != null) throw refuse!;
    state = const AuthState(AuthStatus.signedIn, needsOnboarding: true);
  }
}

void main() {
  group('inscription', () {
    testWidgets('« Vos données » se lit avant, les deux cases sont exigées, version et seuil partent', (tester) async {
      final auth = _Auth();
      final h = await pumpApp(tester, signedIn: false, location: '/register', minAge: 18, authOverride: () => auth);
      expect(find.text('J’ai au moins 18 ans'), findsOneWidget);
      await _tap(tester, find.text('Lire « Vos données »'));
      expect(find.text('Texte provisoire, pas encore relu par un juriste.'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Hébergeur du service'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('À compléter avant l’ouverture de la bêta'), findsWidgets);
      h.router.pop();
      await tester.pumpAndSettle();

      final boxes = tester.widgetList<CheckboxListTile>(find.byType(CheckboxListTile));
      expect(boxes.map((b) => b.value), [false, false], reason: 'jamais cochées d’avance');
      await _tap(tester, find.byKey(const Key('accept-privacy')));
      await _tap(tester, find.text('Créer mon compte'));
      expect(find.text('Cochez la case sur votre âge pour continuer.'), findsOneWidget);
      expect(auth.asked, isEmpty);
      await _tap(tester, find.byKey(const Key('confirm-age')));
      await _tap(tester, find.text('Créer mon compte'));
      expect(auth.asked.single, {'minAge': 18, 'privacyVersion': fixture('privacy')['version'], 'inviteCode': ''});
      expect(find.textContaining('Étape 1 sur'), findsOneWidget);
    });

    testWidgets('texte changé entre-temps : la case se décoche', (tester) async {
      final auth = _Auth()..refuse = ApiException(409, 'privacy_changed', 'Le texte « Vos données » a changé. Relisez-le.');
      await pumpApp(tester, signedIn: false, location: '/register', authOverride: () => auth);
      await _tap(tester, find.byKey(const Key('accept-privacy')));
      await _tap(tester, find.byKey(const Key('confirm-age')));
      await _tap(tester, find.text('Créer mon compte'));
      expect(find.textContaining('Relisez-le'), findsOneWidget);
      expect(tester.widget<CheckboxListTile>(find.byKey(const Key('accept-privacy'))).value, isFalse);
      expect(tester.widget<CheckboxListTile>(find.byKey(const Key('confirm-age'))).value, isTrue);
    });
  });

  group('mot de passe', () {
    testWidgets('oublié : explique le code, envoie, revient à la connexion', (tester) async {
      final h = await pumpApp(tester, signedIn: false, location: '/login');
      await _tap(tester, find.text('Mot de passe oublié'));
      expect(find.textContaining('la personne qui vous a envoyé votre invitation'), findsOneWidget);
      await _fill(tester, 'Adresse e-mail', 'a@test.invalid');
      await _fill(tester, 'Code reçu', 'ABCD-EFGH-JKLM');
      await _tap(tester, find.text('Changer mon mot de passe'));
      expect(find.text('Remplissez les trois champs.'), findsOneWidget);
      await _fill(tester, 'Nouveau mot de passe', 'nouveau2026ok');
      await _tap(tester, find.text('Changer mon mot de passe'));
      expect(h.repo.calls, contains('resetPassword:a@test.invalid:ABCD-EFGH-JKLM'));
      expect(find.text('Connexion'), findsOneWidget);
    });

    testWidgets('changer : ancien exigé', (tester) async {
      final h = await pumpApp(tester, location: '/profile');
      h.router.push('/profile/password');
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Nouveau mot de passe'), 'nouveau2026ok');
      await _tap(tester, find.text('Changer mon mot de passe'));
      expect(h.repo.calls, isNot(contains('changePassword')));
      await tester.enterText(find.widgetWithText(TextField, 'Mot de passe actuel'), 'ancien2026ok');
      await _tap(tester, find.text('Changer mon mot de passe'));
      expect(h.repo.calls, contains('changePassword'));
      expect(find.text('Changer mon mot de passe'), findsNothing);
    });
  });

  group('premier lancement', () {
    testWidgets('présentation : confort, bénéfices, essai sans compte, inscription', (tester) async {
      final h = await pumpApp(tester, signedIn: false, location: '/login');
      await _tap(tester, find.text('Découvrir UNLIMITED'));
      await _tap(tester, find.text('Contraste élevé'));
      expect(h.container.read(settingsProvider).highContrast, isTrue);
      await _tap(tester, find.text('Continuer'));
      expect(find.text('Une sortie préparée'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Essayer sans compte'), 200, scrollable: find.byType(Scrollable).first);
      expect(h.container.read(onboardingProgressProvider).welcomeSeen, isTrue);
      await _tap(tester, find.text('Créer un compte'));
      expect(find.text('Créer mon compte'), findsOneWidget);
    });

    testWidgets('confort déjà réglé : on commence par les accords', (tester) async {
      await pumpApp(tester, location: '/onboarding', prefs: {'welcomeSeen': true}, repoOverride: FakeRepository()..needsConsent = false);
      expect(find.text('Étape 1 sur 3'), findsOneWidget);
      expect(find.text('Vos accords'), findsOneWidget);
    });

    testWidgets('accords distincts : l’IA seule n’entraîne pas l’accord sur les besoins', (tester) async {
      final h = await pumpApp(tester, location: '/onboarding', prefs: {'welcomeSeen': true}, repoOverride: FakeRepository()..needsConsent = false);
      await _tap(tester, find.byKey(const Key('ai-consent')));
      await _tap(tester, find.text('Suivant'));
      expect(h.repo.sent, [{'aiExternalConsent': true}]);
      expect(find.text('Votre première sortie'), findsOneWidget);
    });

    testWidgets('fermée puis rouverte : reprise à l’étape, sans aucune réponse sur le téléphone', (tester) async {
      final h = await pumpApp(tester, prefs: {'onboardingStep': 'outing', 'welcomeSeen': true}, repoOverride: FakeRepository()..needsConsent = false);
      expect(find.text('Votre première sortie'), findsOneWidget);
      await _tap(tester, find.text('Culture'));
      await _tap(tester, find.text('Suivant'));
      final sp = h.container.read(sharedPrefsProvider);
      expect(sp.getString('onboardingStep'), 'together');
      expect({for (final k in sp.getKeys()) if (k.startsWith('onboarding')) k}, {'onboardingStep'});
      await _tap(tester, find.text('C’est parti'));
      expect(sp.getString('onboardingStep'), isNull);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(h.container.read(authProvider).needsOnboarding, isFalse);
    });

    testWidgets('reprise sur les besoins après un retrait : étape suivante, pas d’écran vide', (tester) async {
      await pumpApp(tester, prefs: {'onboardingStep': 'needs', 'welcomeSeen': true}, repoOverride: FakeRepository()..needsConsent = false);
      expect(find.text('Votre première sortie'), findsOneWidget);
    });

    testWidgets('première sortie : ouvre le Planner, puis on retrouve Together', (tester) async {
      final h = await pumpApp(tester, location: '/onboarding', prefs: {'welcomeSeen': true}, repoOverride: FakeRepository()..needsConsent = false);
      await _tap(tester, find.text('Suivant'));
      await _tap(tester, find.text('Cinéma vendredi soir'));
      await _tap(tester, find.text('Préparer ma sortie'));
      expect(h.router.state.matchedLocation, startsWith('/plan'));
      h.router.pop();
      await tester.pumpAndSettle();
      expect(find.text('Sortir à plusieurs'), findsOneWidget);
      await _tap(tester, find.text('Découvrir Together'));
      expect(h.router.state.matchedLocation, '/together');
      expect(h.repo.calls.where((c) => c.startsWith('saveTogether')), isEmpty, reason: 'aucun profil créé d’office');
    });

    testWidgets('serveur injoignable : « Passer » mène quand même à l’accueil', (tester) async {
      await pumpApp(tester, location: '/onboarding', repoOverride: _Offline());
      await _tap(tester, find.text('Passer'));
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.textContaining('n’ont pas été enregistrés'), findsOneWidget);
    });
  });

  group('accords', () {
    test('mêmes champs couverts que le serveur', () {
      for (final f in [{'prepTimeMinutes': 30}, {'homeStopId': 'x'}, {'returnBy': '22:00'}, {'maxWalkMinutes': 5}]) {
        expect(writesNeeds({'sensitive': f}), isTrue, reason: '$f');
      }
      expect(writesNeeds({'sensitive': {'maxWalkMinutes': 10, 'transferBufferMinutes': 8, 'homeStopId': null}}), isFalse);
    });

    testWidgets('déplacements sans accord : refuser n’enregistre rien', (tester) async {
      final h = await pumpApp(tester, location: '/profile/mobility', repoOverride: FakeRepository()..needsConsent = false);
      await tester.drag(find.byKey(const Key('max-walk')), const Offset(120, 0));
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const Key('save-mobility')));
      await _tap(tester, find.text('Ne pas accepter'));
      expect(h.repo.sent, isEmpty);
      expect(find.textContaining('Rien n’a été enregistré'), findsOneWidget);
    });

    testWidgets('historique : donné, retiré, version', (tester) async {
      await pumpApp(tester, location: '/profile/consents');
      await tester.scrollUntilVisible(find.textContaining('version 2026-12-25-2'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('Donné le 25 décembre 2026'), findsOneWidget);
      expect(find.textContaining('Retiré le 26 décembre 2026'), findsOneWidget);
    });
  });

  group('retours de bêta', () {
    testWidgets('informations techniques décochées par défaut, seul ce qui est coché part', (tester) async {
      final h = await pumpApp(tester, location: '/beta/feedback', appInfo: (app: '1.0.0', android: '16'));
      await tester.enterText(find.byKey(const Key('feedback-message')), 'Le bouton est trop petit');
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(find.byKey(const Key('attach-app'), skipOffstage: false)).value, isFalse);
      expect(tester.widget<CheckboxListTile>(find.byKey(const Key('attach-android'), skipOffstage: false)).value, isFalse);
      await _tap(tester, find.text('Envoyer mon retour'));
      expect(h.repo.sent.single, {'kind': 'BUG', 'message': 'Le bouton est trop petit'});

      await tester.enterText(find.byKey(const Key('feedback-message')), 'Encore un souci');
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const Key('attach-android'), skipOffstage: false));
      await _tap(tester, find.text('Envoyer mon retour'));
      expect(h.repo.sent.last, {'kind': 'BUG', 'message': 'Encore un souci', 'androidVersion': '16'});
    });

    testWidgets('voir et supprimer un envoi', (tester) async {
      final h = await pumpApp(tester, location: '/beta/feedback', repoOverride: FakeRepository()..feedback = [_feedback('f1', status: 'IN_PROGRESS')]);
      await tester.scrollUntilVisible(find.text('En cours'), 200, scrollable: find.byType(Scrollable).first);
      await _tap(tester, find.text('Supprimer'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Supprimer'));
      expect(h.repo.calls, contains('deleteFeedback:f1'));
      expect(find.text('En cours'), findsNothing);
    });

    testWidgets('boîte de l’équipe : changer l’état', (tester) async {
      final h = await pumpApp(tester, location: '/beta/inbox', repoOverride: FakeRepository()..feedback = [_feedback('f1'), _feedback('f2', kind: 'IDEA')]);
      expect(find.text('Reçu (2)'), findsOneWidget);
      await _tap(tester, find.text('Marquer : traité').first);
      expect(h.repo.calls, contains('feedbackStatus:f1:DONE'));
      expect(find.text('Reçu (1)'), findsOneWidget);
    });
  });

  group('export', () {
    test('fichier lisible pendant le partage, effacé ensuite, même en cas d’échec', () async {
      late String path;
      await shareTextFile((f, name) async {
        path = f.path;
        expect(name, 'x.json');
        expect(jsonDecode(File(path).readAsStringSync()), {'é': 1});
      }, name: 'x.json', mimeType: 'application/json', text: '{"é":1}');
      expect(File(path).parent.existsSync(), isFalse);
      await expectLater(shareTextFile((XFile f, _) async {
        path = f.path;
        throw StateError('refus');
      }, name: 'x.json', mimeType: 'application/json', text: '{}'), throwsStateError);
      expect(File(path).parent.existsSync(), isFalse);
    });
  });

  group('accessibilité', () {
    const signedOut = ['/login', '/register', '/welcome', '/forgot-password', '/your-data'];
    const signedIn = ['/onboarding', '/your-data', '/profile', '/profile/password', '/profile/legal', '/profile/consents', '/beta/feedback', '/beta/inbox'];
    for (final (loc, inside) in [for (final l in signedOut) (l, false), for (final l in signedIn) (l, true)]) {
      testWidgets('$loc (${inside ? 'connecté' : 'déconnecté'}) : noms uniques, clavier, cibles, contraste', (tester) async {
        final handle = tester.ensureSemantics();
        for (final (dark, contrast) in [(false, false), (true, false), (false, true), (true, true)]) {
          await pumpApp(tester,
              signedIn: inside, location: loc, prefs: {'highContrast': contrast}, platformBrightness: dark ? Brightness.dark : Brightness.light, //
              repoOverride: FakeRepository()..feedback = [_feedback('f1'), _feedback('f2')], appInfo: (app: '1.0.0', android: '16'));
          expect(ambiguousNames(tester), isEmpty, reason: loc);
          expect(unreachable(tester), isEmpty, reason: loc);
          await expectAccessibleScreen(tester);
          await tester.pumpWidget(const SizedBox());
        }
        handle.dispose();
      });

      testWidgets('$loc (${inside ? 'connecté' : 'déconnecté'}) : texte 200 % sur 320 dp', (tester) async {
        await pumpApp(tester, signedIn: inside, location: loc, textScale: 2, size: const Size(320, 640), //
            repoOverride: FakeRepository()..feedback = [_feedback('f1'), _feedback('f2')], appInfo: (app: '1.0.0', android: '16'));
        final list = find.byType(Scrollable).first;
        for (var i = 0; i < 25; i++) {
          await tester.drag(list, const Offset(0, -400), warnIfMissed: false);
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('premier lancement : chaque étape à 200 % sur 320 dp, action principale atteignable', (tester) async {
      await pumpApp(tester, location: '/onboarding', textScale: 2, size: const Size(320, 640));
      for (var i = 0; i < 4; i++) {
        expect(tester.takeException(), isNull);
        expect(tester.getRect(find.byType(FilledButton).last).bottom, lessThanOrEqualTo(640));
        await _tap(tester, find.text('Suivant'));
      }
      expect(find.text('C’est parti'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
