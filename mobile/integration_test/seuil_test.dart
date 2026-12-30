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
    await (await SharedPreferences.getInstance()).setString('theme', 'light');
    await app.main();
    await waitFor(tester, find.text('Se connecter'));
    await tapText(tester, 'Essayer sans compte');
    await waitFor(tester, find.text('Préparer une sortie'));
    expect(find.byType(NavigationDestination), findsNWidgets(3));
    await shot(tester, 'seuil-01-accueil');
    final scope = ProviderScope.containerOf(tester.element(find.byType(NavigationBar)), listen: false);
    final day = scope.read(settingsProvider);
    final controller = scope.read(settingsProvider.notifier);
    await controller.update(day.copyWith(theme: 'dark'));
    await shot(tester, 'seuil-04-bleu-heure');
    await controller.update(day.copyWith(autonomy: true, simpleView: true));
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
    step('fin');
  });
}
