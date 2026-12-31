import 'dart:convert';
import 'package:unlimited/router.dart';
import 'package:unlimited/core/api/outing_session.dart';
import 'package:unlimited/features/outing/outing_controller.dart';
import 'package:unlimited/features/outing/outing_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:unlimited/core/settings/app_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/main.dart' as app;
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('SEUIL sur Android • accueil, sorties et profil en mode essai', (tester) async {
    await (await SharedPreferences.getInstance()).clear();
    await app.main();
    await waitFor(tester, find.byKey(const Key('choose-calm')));
    await shot(tester, 'seuil-10-horizon');
    await tester.tap(find.byKey(const Key('choose-calm')));
    await waitFor(tester, find.text('Aperçu de Calme Essentiel'));
    await shot(tester, 'seuil-11-calme');
    await tester.tap(find.byKey(const Key('choose-horizon')));
    await hold(tester, 1);
    await tester.tap(find.byKey(const Key('save-day')));
    await waitFor(tester, find.text('Se connecter'));
    await tapText(tester, 'Essayer sans compte');
    await waitFor(tester, find.text('Préparer une sortie'));
    expect(find.byType(NavigationDestination), findsNWidgets(3));

    final scope = ProviderScope.containerOf(tester.element(find.byType(NavigationBar)), listen: false);
    final controller = scope.read(settingsProvider.notifier);
    expect(scope.read(settingsProvider).theme, 'system');
    final day = scope.read(settingsProvider).copyWith(theme: 'light');
    await controller.update(day);
    await shot(tester, 'seuil-01-accueil');
    await controller.update(day.copyWith(theme: 'dark'));
    await shot(tester, 'seuil-04-bleu-heure');
    await controller.update(day.copyWith(calmDay: true));
    await shot(tester, 'seuil-05-calme');
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await shot(tester, 'seuil-06-calme-200');
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await controller.update(day);
    await hold(tester, 1);
    await tester.tap(find.text('Sorties'));
    await waitFor(tester, find.text('Mes sorties'));
    await shot(tester, 'seuil-02-sorties');
    await tester.tap(find.text('Moi'));
    await waitFor(tester, find.text('Mon profil'));
    await shot(tester, 'seuil-03-moi');
    final router = scope.read(routerProvider);
    router.go('/explore');
    await waitFor(tester, find.text('Mode essai · Lieux fictifs'));
    await waitFor(tester, find.text('La Station Lumière'));
    expect(find.text('Accessibilité vérifiée'), findsNothing);
    await shot(tester, 'seuil-13-essai');
    // Préparer une sortie : phrase, reformulation, choix. En essai, l'app dit que la phrase n'est pas analysée.
    router.go('/planner');
    await waitFor(tester, find.byKey(const Key('wish')));
    await shot(tester, 'seuil-15-envie');
    await tester.enterText(find.byKey(const Key('wish')), 'Concert samedi avec deux amis, 45 €, rentré avant 00 h 30');
    FocusManager.instance.primaryFocus?.unfocus();
    await hold(tester, 1);
    await tester.ensureVisible(find.byKey(const Key('wish-next')));
    await tester.tap(find.byKey(const Key('wish-next')));
    await waitFor(tester, find.text('Voilà ce que j’ai compris'));
    expect(find.textContaining('votre phrase n’est pas analysée'), findsOneWidget);
    await shot(tester, 'seuil-16-compris');
    await tester.ensureVisible(find.byKey(const Key('understood-next')));
    await tester.tap(find.byKey(const Key('understood-next')));
    await waitFor(tester, find.text('Vérifier l’aller et le retour'));
    await shot(tester, 'seuil-17-choix');
    router.go('/profile/display');
    await waitFor(tester, find.text('Automatique'));
    await tapText(tester, 'Affichage de jour');
    await waitFor(tester, find.byKey(const Key('choose-calm')));
    await tester.tap(find.byKey(const Key('choose-calm')));
    await hold(tester, 1);
    await tester.tap(find.byKey(const Key('save-day')));
    await waitFor(tester, find.text('Toujours nuit'));
    expect(scope.read(settingsProvider).calm, isTrue);
    await tapText(tester, 'Toujours nuit');
    expect(scope.read(settingsProvider).theme, 'dark');
    await shot(tester, 'seuil-12-reglages');
    await tapText(tester, 'Automatique');
    expect(scope.read(settingsProvider).theme, 'system');
    await controller.update(day);
    await hold(tester, 1);
    router.go('/places/5e406df8-8cba-4782-b108-2aec72e52f33');
    await waitFor(tester, find.text('Avant de partir'));
    await shot(tester, 'seuil-07-lieu');
    final sources = find.text('Sources et dates');
    await tester.ensureVisible(sources);
    await hold(tester, 1);
    await tester.tap(sources);
    await hold(tester, 1);
    await tester.drag(sources, const Offset(0, -300));
    await hold(tester, 1);
    await shot(tester, 'seuil-14-sources');
    router.go('/plans/fd241fba-2fb8-4f87-bca7-ee37573ec7ae');
    await waitFor(tester, find.byKey(const Key('seuil-journey')));
    await shot(tester, 'seuil-08-plan');
    await controller.update(day.copyWith(theme: 'dark'));
    await hold(tester, 1);
    Navigator.of(tester.element(find.byKey(const Key('seuil-journey')))).push(
      MaterialPageRoute<void>(builder: (_) => ProviderScope(
        overrides: [outingProvider.overrideWith(_DemoOuting.new)],
        child: const OutingScreen(),
      )),
    );
    await waitFor(tester, find.text('Je suis bloqué'));
    await shot(tester, 'seuil-09-sortie');
    await tester.tap(find.text('Appeler'));
    await waitFor(tester, find.text('Qui appeler ?'));
    step('fin');
  });
}

// Session du jeu de tests F10 sans contacts. Jamais intégrée à l’APK.
class _DemoOuting extends OutingController {
  @override
  Future<OutingView> build() async => (
    session: OutingSession.fromJson(jsonDecode(r'''{"id":"essai","planId":"test","state":"ACTIVE","step":6,"version":1,"remindersOn":false,"place":"Salle fictive · Essai","reason":"Plan validé","steps":[{"kind":"home_stop","way":"outbound","label":"De chez vous à Domicile fictif","minutes":12,"basis":"declared","from":"2027-01-16T18:45:00+01:00","to":"2027-01-16T18:57:00+01:00","line":null},{"kind":"wait","label":"Attente à Domicile fictif","from":"2027-01-16T18:57:00+01:00","to":"2027-01-16T19:00:00+01:00","basis":"published","way":"outbound","minutes":3,"line":null},{"kind":"ride","label":"Ligne N1, de Domicile fictif à Salle fictive","from":"2027-01-16T19:00:00+01:00","to":"2027-01-16T19:14:00+01:00","basis":"published","way":"outbound","minutes":14,"line":"N1"},{"kind":"walk","label":"De Salle fictive à Salle Fictive","from":"2027-01-16T19:14:00+01:00","to":"2027-01-16T19:24:00+01:00","basis":"estimated","way":"outbound","minutes":10,"line":null},{"kind":"wait","way":"stay","label":"Avance sur place","minutes":21,"basis":"estimated","from":"2027-01-16T19:24:00+01:00","to":"2027-01-16T19:45:00+01:00","line":null},{"kind":"settle","way":"stay","label":"Entrer et s’installer","minutes":15,"basis":"declared","from":"2027-01-16T19:45:00+01:00","to":"2027-01-16T20:00:00+01:00","line":null},{"kind":"activity","way":"stay","label":"Concert","minutes":225,"basis":"declared","from":"2027-01-16T20:00:00+01:00","to":"2027-01-16T23:45:00+01:00","line":null},{"kind":"walk","label":"De Salle Fictive à Salle fictive","from":"2027-01-16T23:45:00+01:00","to":"2027-01-16T23:55:00+01:00","basis":"estimated","way":"inbound","minutes":10,"line":null},{"kind":"wait","label":"Attente à Salle fictive","from":"2027-01-16T23:55:00+01:00","to":"2027-01-16T23:58:00+01:00","basis":"published","way":"inbound","minutes":3,"line":null},{"kind":"ride","label":"Ligne N1, de Salle fictive à Domicile fictif","from":"2027-01-16T23:58:00+01:00","to":"2027-01-17T00:12:00+01:00","basis":"published","way":"inbound","minutes":14,"line":"N1"},{"kind":"stop_home","way":"inbound","label":"De Domicile fictif à chez vous","minutes":12,"basis":"declared","from":"2027-01-17T00:12:00+01:00","to":"2027-01-17T00:24:00+01:00","line":null}],"home":"2027-01-17T00:24:00+01:00","deadline":"2027-01-17T00:30:00+01:00","marginMinutes":6,"returnState":"ok","costEuros":null,"incidents":[],"contacts":[],"elevators":[{"id":"venue","name":"Salle Fictive"},{"id":"tcl:B","name":"Salle fictive"},{"id":"tcl:A","name":"Domicile fictif"}],"data":{"text":"Horaires publiés Réseau fictif","at":"2026-12-27T02:04:58+01:00"},"revisions":[],"servedAt":"2026-12-27T02:04:58+01:00","note":"Aucune surveillance en temps réel : l’app ne reçoit ni retards, ni pannes, ni votre position. Vous dites où vous en êtes."}''') as Map<String, dynamic>),
    cachedAt: null,
  );
}
