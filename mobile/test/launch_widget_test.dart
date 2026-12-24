import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/launch/launch_bridge.dart';
import 'helpers.dart';

/// Widget Android d'écran d'accueil : l'activité transmet l'écran demandé par le canal
/// `app.unlimited/launch` ; Flutter le vérifie (liste blanche) et l'ouvre après connexion.
String _location(Harness h) => h.router.routerDelegate.currentConfiguration.matches.last.matchedLocation;

void _mockLaunch(WidgetTester tester, String? route) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launchChannel, (call) async => call.method == 'takeRoute' ? route : null);
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launchChannel, null));
}

Future<void> _sendRoute(WidgetTester tester, String route) async {
  final data = const StandardMethodCodec().encodeMethodCall(MethodCall('route', route));
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(launchChannel.name, data, (_) {});
  await tester.pumpAndSettle();
}

void main() {
  test('liste blanche : seuls les écrans du catalogue de raccourcis', () {
    expect(isAllowedLaunchRoute('/calendar'), isTrue);
    expect(isAllowedLaunchRoute('/assistant/briefing'), isTrue);
    expect(isAllowedLaunchRoute('/assistant'), isTrue);
    expect(isAllowedLaunchRoute('/moderation'), isFalse);
    expect(isAllowedLaunchRoute('/profile/privacy'), isFalse);
    expect(isAllowedLaunchRoute('https://exemple.org'), isFalse);
    expect(isAllowedLaunchRoute(null), isFalse);
  });

  testWidgets('démarrage depuis le widget : « Planning » ouvre le planning', (tester) async {
    _mockLaunch(tester, '/calendar');
    final h = await pumpApp(tester);
    await tester.pumpAndSettle();
    expect(_location(h), '/calendar');
  });

  testWidgets('démarrage depuis le widget : « Ma journée » empile le résumé (retour possible)', (tester) async {
    _mockLaunch(tester, '/assistant/briefing');
    final h = await pumpApp(tester);
    await tester.pumpAndSettle();
    expect(_location(h), '/assistant/briefing');
    expect(h.router.canPop(), isTrue);
  });

  testWidgets('écran hors catalogue envoyé par une autre application : ignoré', (tester) async {
    _mockLaunch(tester, '/moderation');
    final h = await pumpApp(tester);
    await tester.pumpAndSettle();
    expect(_location(h), '/home');
  });

  testWidgets('application déjà ouverte : un appui sur le widget ouvre l’écran', (tester) async {
    _mockLaunch(tester, null);
    final h = await pumpApp(tester);
    expect(_location(h), '/home');
    await _sendRoute(tester, '/assistant');
    expect(_location(h), '/assistant');
  });

  testWidgets('personne déconnectée : rien ne s’ouvre avant la connexion', (tester) async {
    _mockLaunch(tester, '/calendar');
    final h = await pumpApp(tester, signedIn: false);
    await tester.pumpAndSettle();
    expect(_location(h), '/login');
  });
}
