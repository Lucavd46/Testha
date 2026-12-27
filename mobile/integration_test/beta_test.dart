// Bêta privée sur émulateur, avec l'API réelle : une personne arrive, crée son compte à l'écran, répond à l'accueil, passe en
// affichage simplifié, donne son avis, puis oublie son mot de passe et en choisit un autre avec un code. Personne fictive.
// Captures b101 à b111. Le script hôte crée le code comme le ferait l'équipe et le dépose pour le parcours.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

/// L'accueil dit « Bonsoir » à partir de 18 h.
Finder _greeting() => find.textContaining(RegExp(r'^(Bonjour|Bonsoir) Alix$'));

/// Sur l'émulateur, le script hôte connaît cette adresse et la base est neuve. En répétition locale, la base est gardée.
final _email = Platform.isAndroid ? 'oubli-e2e@test.invalid' : 'oubli-${DateTime.now().microsecondsSinceEpoch}@test.invalid';
const _newPassword = 'NouveauTest2027';

/// Code créé hors de l'application, par le même script que l'équipe.
Future<String> _resetCode(WidgetTester tester) async {
  if (!Platform.isAndroid) {
    final r = await tester.runAsync(() => Process.run('node', ['dist/src/scripts/resetCode.js', _email], workingDirectory: '../backend'));
    return RegExp(r'Code : (\S+)').firstMatch('${r!.stdout}')![1]!;
  }
  final file = File('$e2eDir/e2e_code');
  step('cmd-code');
  for (var i = 0; i < 60; i++) {
    await hold(tester, 1);
    if (file.existsSync() && file.readAsStringSync().trim().isNotEmpty) return file.readAsStringSync().trim();
  }
  throw TestFailure('Aucun code reçu du script hôte');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('arriver, régler, donner son avis, retrouver son compte', (tester) async {
    void check(bool ok, String why) => ok ? null : throw TestFailure(why);
    String where() => GoRouter.of(tester.element(find.byType(Scaffold).first)).state.uri.path;
    Future<void> tap(Finder x, {double delta = 200}) async {
      await reveal(tester, x, delta: delta);
      await tester.tap(x);
      await hold(tester, 1);
    }

    Future<void> hideKeyboard() async {
      FocusManager.instance.primaryFocus?.unfocus();
      await hold(tester, 1);
    }

    (await SharedPreferences.getInstance()).clear();
    await app.main();

    // 1. Présentation, avec le confort d'affichage, avant tout compte.
    await waitFor(tester, find.text('Se connecter'));
    await tap(find.text('Découvrir UNLIMITED'));
    await waitFor(tester, find.text('Sortir, à votre façon'));
    await shot(tester, 'b101-bienvenue');
    await tester.tap(find.text('Continuer'));
    await waitFor(tester, find.text('Une sortie préparée'));
    await tester.tap(find.text('Créer un compte'));
    await waitFor(tester, find.widgetWithText(TextField, 'Prénom ou pseudo'));

    // 2. Inscription : sans les deux cases, rien ne part.
    await typeIn(tester, find.widgetWithText(TextField, 'Prénom ou pseudo'), 'Alix');
    await reveal(tester, find.widgetWithText(TextField, 'Adresse e-mail'));
    await typeIn(tester, find.widgetWithText(TextField, 'Adresse e-mail'), _email);
    await reveal(tester, find.widgetWithText(TextField, 'Mot de passe'));
    await typeIn(tester, find.widgetWithText(TextField, 'Mot de passe'), testPassword);
    await hideKeyboard();
    await tap(find.byKey(const Key('accept-privacy')));
    await tap(find.text('Créer mon compte'));
    await reveal(tester, find.textContaining('Cochez la case sur votre âge'), delta: -100);
    await shot(tester, 'b102-age-a-confirmer');
    await tap(find.byKey(const Key('confirm-age')), delta: -100);
    await tap(find.text('Créer mon compte'));

    // 3. Accueil : accords séparés, besoins, première envie. La présentation a déjà réglé l'affichage.
    await waitFor(tester, find.text('Vos accords'));
    await tap(find.byKey(const Key('needs-consent')));
    await shot(tester, 'b103-vos-accords');
    await tester.tap(find.text('Suivant'));
    await waitFor(tester, find.text('Ce qui compte pour vous'));
    await tap(find.text('Fauteuil électrique'));
    await shot(tester, 'b104-ce-qui-compte');
    await tester.tap(find.text('Suivant'));
    await waitFor(tester, find.text('Votre première sortie'));
    await tester.tap(find.text('Suivant'));
    await waitFor(tester, find.text('Sortir à plusieurs'));
    await tester.tap(find.text('C’est parti'));
    await waitFor(tester, _greeting());
    await shot(tester, 'b105-accueil-complet');
    final token = (await testApi('POST', '/auth/login', body: {'email': _email, 'password': testPassword}))['accessToken'] as String;
    final profile = await testApi('GET', '/me/profile', token: token);
    check((profile['mobilityModes'] as List).contains('electric_wheelchair'), 'Déplacement non enregistré : $profile');

    // 4. Affichage simplifié : l'essentiel, puis « Voir plus ».
    final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
    router.push('/profile/autonomy');
    await waitFor(tester, find.text('Affichage simplifié'));
    await tester.tap(find.text('Affichage simplifié'));
    await hold(tester, 2);
    await shot(tester, 'b106-reglage-simplifie');
    router.go('/home');
    await hold(tester, 3);
    await shot(tester, 'b107-accueil-simplifie');
    router.go('/calendar');
    await waitFor(tester, find.text('Ajouter'));
    const more = 'Voir plus : semaine, mois, routines, aides';
    await tap(find.text(more));
    await waitGone(tester, find.text(more));
    await shot(tester, 'b108-voir-plus');

    // 5. Un avis : rien n'est joint sans être coché.
    router.go('/profile');
    await tap(find.text('Donner mon avis'));
    await waitFor(tester, find.byKey(const Key('feedback-message')));
    await reveal(tester, find.byKey(const Key('feedback-message')));
    await typeIn(tester, find.byKey(const Key('feedback-message')), 'Avis fictif : bouton trop loin du pouce');
    await hideKeyboard();
    await shot(tester, 'b109-mon-avis');
    await tester.tap(find.text('Envoyer mon retour'));
    await waitFor(tester, find.textContaining('Votre retour est envoyé'));
    final mine = (await testApi('GET', '/me/export', token: token)).toString();
    check(mine.contains('bouton trop loin du pouce'), 'Avis absent de l’export');
    await reveal(tester, find.textContaining('90 jours'));
    router.go('/home');
    await hold(tester, 2);

    // 6. Mot de passe oublié : le code vient de l'équipe, jamais d'un e-mail.
    router.go('/profile');
    await waitFor(tester, find.byType(Scrollable));
    await tap(find.text('Se déconnecter'));
    await waitFor(tester, find.text('Se déconnecter ?'));
    await tester.tap(find.text('Se déconnecter').last);
    await waitFor(tester, find.text('Se connecter'));
    await tap(find.text('Mot de passe oublié'));
    await waitFor(tester, find.text('Comment avoir un code ?'));
    final code = await _resetCode(tester);
    transition();
    await reveal(tester, find.widgetWithText(TextField, 'Adresse e-mail'));
    await typeIn(tester, find.widgetWithText(TextField, 'Adresse e-mail'), _email);
    await reveal(tester, find.widgetWithText(TextField, 'Code reçu'));
    await typeIn(tester, find.widgetWithText(TextField, 'Code reçu'), 'FAUX-CODE-0000');
    await reveal(tester, find.widgetWithText(TextField, 'Nouveau mot de passe'));
    await typeIn(tester, find.widgetWithText(TextField, 'Nouveau mot de passe'), _newPassword);
    await hideKeyboard();
    await tap(find.text('Changer mon mot de passe'));
    await waitFor(tester, find.textContaining('Ce code ne fonctionne pas', skipOffstage: false));
    await reveal(tester, find.textContaining('Ce code ne fonctionne pas').first, delta: -100);
    await shot(tester, 'b110-code-refuse');
    await reveal(tester, find.widgetWithText(TextField, 'Code reçu'), delta: -100);
    await typeIn(tester, find.widgetWithText(TextField, 'Code reçu'), code);
    await hideKeyboard();
    await tap(find.text('Changer mon mot de passe'));
    await waitFor(tester, find.text('Se connecter'));
    check(where() == '/login', 'Connexion attendue, vu ${where()}');

    // 7. L'ancien mot de passe ne sert plus, l'ancienne session non plus. Le nouveau ouvre le compte.
    await testApi('POST', '/auth/login', expected: 401, body: {'email': _email, 'password': testPassword});
    await testApi('GET', '/me/profile', expected: 401, token: token);
    await reveal(tester, find.widgetWithText(TextField, 'Adresse e-mail'), delta: -100);
    await typeIn(tester, find.widgetWithText(TextField, 'Adresse e-mail'), _email);
    await reveal(tester, find.widgetWithText(TextField, 'Mot de passe'));
    await typeIn(tester, find.widgetWithText(TextField, 'Mot de passe'), _newPassword);
    await hideKeyboard();
    await tap(find.text('Se connecter'));
    await waitFor(tester, _greeting());
    await shot(tester, 'b111-compte-retrouve');
    result('Bêta : compte créé à l’écran, affichage simplifié, avis envoyé, mot de passe changé avec un code');
    step('fin');
  });
}
