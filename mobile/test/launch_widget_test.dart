import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/launch/launch_bridge.dart';
import 'package:flutter/widgets.dart';
import 'package:unlimited/features/autonomy/autonomy.dart' show shortcutCatalog;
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

  test('widget et appui long : raccourcis choisis, dans l’ordre, quatre au plus ; sinon ceux d’origine', () {
    expect(systemShortcuts(['pass', 'inconnu', 'admin']).map((s) => s['id']), ['pass', 'admin']);
    expect(systemShortcuts(['pass', 'admin', 'events', 'explore', 'day']), hasLength(4));
    expect(systemShortcuts([]).map((s) => s['id']), ['day', 'planning', 'copilot', 'together']);
    // Tout ce qui est transmis au système doit pouvoir être rouvert.
    expect(systemShortcuts(shortcutCatalog.keys.toList()).every((s) => isAllowedLaunchRoute(s['route'])), isTrue);
  });

  testWidgets('changer l’ordre des raccourcis met à jour le widget', (tester) async {
    final sent = <List>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launchChannel, (call) async {
      if (call.method == 'setShortcuts') sent.add(call.arguments as List);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launchChannel, null));
    await pumpApp(tester, location: '/profile/autonomy');
    expect((sent.single.first as Map)['id'], 'day');
    final down = find.byTooltip('Descendre Ma journée');
    await tester.scrollUntilVisible(down, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(down);
    await tester.pumpAndSettle();
    expect(sent.last.map((s) => (s as Map)['id']).take(2), ['planning', 'day']);
  });

  testWidgets('personne déconnectée : rien ne s’ouvre avant la connexion', (tester) async {
    _mockLaunch(tester, '/calendar');
    final h = await pumpApp(tester, signedIn: false);
    await tester.pumpAndSettle();
    expect(_location(h), '/login');
  });
}
