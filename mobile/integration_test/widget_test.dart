// F28 « Rendre le planning utilisable depuis Android » sur émulateur : le vrai widget, posé par la boîte d'Android que le script hôte valide.
// Discret puis détaillé, sortie déplacée après minuit, fuseau changé, annulation, déconnexion, raccourci d'un autre compte.
// Compte et événement fictifs, captures f2801 à f2809. Le redémarrage du téléphone n'est pas essayé ici.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unlimited/core/auth/auth_controller.dart';
import 'package:unlimited/core/launch/launch_bridge.dart';
import 'package:unlimited/core/launch/next_step.dart';
import 'package:unlimited/main.dart' as app;
import 'package:unlimited/router.dart';
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('widget « Prochaine étape » et copie d’un événement', (tester) async {
    void check(bool ok, String why) {
      if (!ok) throw TestFailure(why);
    }

    String two(int n) => n.toString().padLeft(2, '0');
    final ana = await joinTogether('Ana');
    final now = DateTime.now(), evening = DateTime(now.year, now.month, now.day + 1, 23, 30), late = evening.add(const Duration(hours: 1));
    Map<String, Object?> body(DateTime at) => {'title': 'Concert fictif', 'category': 'PERSONAL', 'location': 'Salle fictive', 'notes': 'note que personne ne doit lire', 'startAt': at.toUtc().toIso8601String(), 'endAt': at.add(const Duration(hours: 2)).toUtc().toIso8601String()};
    final event = (await testApi('POST', '/calendar', token: ana.token, expected: 201, body: body(evening)))['id'] as String;

    (await SharedPreferences.getInstance()).clear();
    await app.main();
    await loginOnScreen(tester, ana);
    final c = ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));
    void push(String path) => c.read(routerProvider).push(path);
    String where() => c.read(routerProvider).routerDelegate.currentConfiguration.matches.last.matchedLocation;
    Future<void> sync() => c.read(nextStepWidgetProvider).sync();
    /// Textes du vrai dessin Android du widget, à l'heure donnée.
    Future<List<String>> texts([DateTime? at]) async => (await launchChannel.invokeListMethod<String>('nextStepTexts', at?.millisecondsSinceEpoch))!;
    Future<void> tap(Finder f) async {
      await reveal(tester, f);
      await tester.tap(f);
      await hold(tester, 1);
    }

    // 1. Le réglage : discret tant que la personne ne choisit pas autre chose.
    push('/profile/widget');
    await waitFor(tester, find.text('Ce que le cadre montre'));
    await shot(tester, 'f2801-reglage');

    if (Platform.isAndroid) {
      // 2. Poser le widget : la personne confirme dans la boîte d'Android.
      await tap(find.byKey(const Key('widget-pin')));
      step('cmd-confirmer-widget');
      await waitFor(tester, find.byKey(const Key('widget-on')), timeout: const Duration(seconds: 90));
      await shot(tester, 'f2802-widget-pose');
      await sync();
      var t = await texts();
      check(t[0] == 'Demain à 23 h 30' && t[1] == 'Prochaine étape' && t[2].isEmpty && t[3].startsWith('Mis à jour à'), 'Widget discret inattendu : $t');
      check((await texts(evening.add(const Duration(minutes: 5))))[0] == 'En cours, jusqu’à 1 h 30', 'Étape en cours inattendue');

      // 3. Détails, sur choix explicite. Puis la sortie passe après minuit : l'app est quittée, le widget se met à jour, un appui la rouvre.
      await tap(find.byKey(const Key('detail-place')));
      await hold(tester, 2);
      t = await texts();
      check(t[1] == 'Concert fictif' && t[2] == 'Salle fictive', 'Widget détaillé inattendu : $t');
      await testApi('PATCH', '/calendar/$event', token: ana.token, body: body(late));
      step('cmd-accueil-widget');
      // L'application passe derrière, puis le script appuie sur le widget : le planning s'ouvre.
      for (var i = 0; i < 60 && where() != '/calendar'; i++) {
        await hold(tester, 1);
      }
      check(where() == '/calendar', 'L’appui sur le widget n’a pas ouvert le planning');
      await shot(tester, 'f2804-ouvert-depuis-le-widget');
      t = await texts();
      final day = (await texts(late.subtract(const Duration(minutes: 20))))[0];
      check(t[0] == '${const ['Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche'][late.weekday - 1]} à 0 h 30' && day == 'Aujourd’hui à 0 h 30', 'Après minuit inattendu : $t, puis $day');

      // 4. Autre fuseau : la même étape, à l'heure de là-bas.
      step('cmd-fuseau-tokyo');
      final there = late.toUtc().add(const Duration(hours: 9)), wanted = 'à ${there.hour} h ${two(there.minute)}';
      for (var i = 0; i < 30 && !(await texts())[0].endsWith(wanted); i++) {
        await hold(tester, 1);
      }
      t = await texts();
      check(t[0].endsWith(wanted), 'Fuseau inattendu : $t, attendu $wanted');
      step('cmd-fuseau-retour');
      await hold(tester, 4);

      // 5. Annulée : elle disparaît du widget.
      await testApi('DELETE', '/calendar/$event', token: ana.token, expected: 204);
      await sync();
      t = await texts();
      check(t[0] == 'Rien de prévu dans les prochains jours' && !t.join().contains('Concert'), 'Annulation inattendue : $t');
    }

    final tonight = DateTime(now.year, now.month, now.day, now.hour < 20 ? 20 : 23, 30);
    // 6. Copier un élément du planning : aperçu, sans rien envoyer.
    final again = (await testApi('POST', '/calendar', token: ana.token, expected: 201, body: body(tonight)))['id'] as String;
    final copy = await testApi('POST', '/life/export/item', token: ana.token, body: {'id': again, 'startAt': body(tonight)['startAt'], 'detail': 'title'});
    check('${copy['ics']}'.contains('UID:$again@unlimited') && !'${copy['ics']}'.contains('note que') && !'${copy['ics']}'.contains('Salle'), 'Copie inattendue');
    c.read(routerProvider).go('/calendar');
    await waitFor(tester, find.byTooltip('Actualiser'));
    await tester.tap(find.byTooltip('Actualiser'));
    await hold(tester, 2);
    await reveal(tester, find.text('Concert fictif'));
    await tester.tap(find.text('Concert fictif').first);
    await waitFor(tester, find.byKey(const Key('item-export'), skipOffstage: false));
    await tester.ensureVisible(find.byKey(const Key('item-export')));
    await hold(tester, 1);
    await tester.tap(find.byKey(const Key('item-export')));
    await waitFor(tester, find.byKey(const Key('export-preview')));
    await shot(tester, 'f2806-copie-apercu');
    await back(tester);
    await back(tester);

    if (Platform.isAndroid) {
      // 7. Déconnexion : le widget est vide tout de suite, et l'ancien raccourci n'ouvre rien pour le compte suivant.
      await sync();
      check((await texts()).contains('Concert fictif'), 'Le widget devrait montrer le nouvel événement');
      await c.read(authProvider.notifier).logout();
      await hold(tester, 2);
      final t = await texts();
      check(t[1] == 'Ouvrez UNLIMITED pour l’afficher' && !t.join().contains('Concert') && t[3].isEmpty, 'Widget après déconnexion inattendu : $t');
      step('cmd-voir-accueil');
      await hold(tester, 12);
      final ben = await joinTogether('Ben');
      await loginOnScreen(tester, ben);
      final old = const StandardMethodCodec().encodeMethodCall(const MethodCall('route', {'route': '/plans/00000000-0000-4000-8000-000000000001', 'account': 'compte-d-avant'}));
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(launchChannel.name, old, (_) {});
      await waitFor(tester, find.textContaining('Ce raccourci venait d’un autre compte'));
      await shot(tester, 'f2809-autre-compte');
      check(where() == '/home', 'Un ancien raccourci a ouvert un écran');
    }
    result('F28 : widget discret puis détaillé, après minuit, autre fuseau, annulation, déconnexion et autre compte');
    step('fin');
  });
}
