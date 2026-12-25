import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/repository.dart';
import 'package:unlimited/core/auth/auth_controller.dart';
import 'package:unlimited/core/notifications/push.dart';
import 'package:unlimited/core/settings/app_settings.dart';
import 'package:unlimited/features/together/activity.dart';
import 'helpers.dart';
import 'together_test.dart' show reveal;

const _screen = '/together/notifications';
const _label = 'Même quand UNLIMITED est fermée';
final _start = DateTime(2026, 12, 21, 12);

FakeRepository _repo({bool available = true, bool active = false}) => FakeRepository()
  ..activityData = TogetherActivity(items: [TogetherActivityItem(key: 'message:c1', kind: 'MESSAGE', title: 'Sam', count: 1, at: _start, connectionId: 'c1')])
  ..pushOnServer = PushState(available: available, active: active);

void _newMessage(Harness h) => h.repo.activityData = TogetherActivity(items: [
      TogetherActivityItem(key: 'message:c1', kind: 'MESSAGE', title: 'Sam', count: 2, at: _start.add(const Duration(hours: 1)), connectionId: 'c1'),
    ]);

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('réglage absent si l’application ou le serveur n’est pas configuré', (tester) async {
    final h = await pumpApp(tester, location: _screen, repoOverride: _repo());
    expect(find.text('Alertes sur ce téléphone'), findsOneWidget);
    expect(find.text(_label), findsNothing);
    expect(h.push.calls, isEmpty);
  });

  testWidgets('serveur non configuré : aucun appel à Google', (tester) async {
    final h = await pumpApp(tester, location: _screen, repoOverride: _repo(available: false), pushSupported: true);
    expect(find.text(_label), findsNothing);
    expect(h.push.calls, isEmpty);
  });

  testWidgets('mode essai : jamais proposé', (tester) async {
    final h = await pumpApp(tester, location: _screen, repoOverride: _repo(active: true), pushSupported: true, prefs: {'demo': true});
    expect(find.text(_label), findsNothing);
    expect(h.push.calls, isEmpty);
  });

  testWidgets('rien n’est envoyé à Google avant l’accord ; refus sans effet', (tester) async {
    final h = await pumpApp(tester, location: _screen, repoOverride: _repo(), pushSupported: true);
    await _tap(tester, _label);
    expect(find.text('Passer par Google ?'), findsOneWidget);
    expect(find.textContaining('Jamais un pseudo, un titre, un message ni vos besoins'), findsOneWidget);
    await expectAccessibleScreen(tester);
    await _tap(tester, 'Non merci');
    expect(h.push.calls, isEmpty);
    expect(h.repo.calls.where((c) => c.contains('Push')), isEmpty);
  });

  testWidgets('accepter puis arrêter', (tester) async {
    final h = await pumpApp(tester, location: _screen, repoOverride: _repo(), pushSupported: true);
    await _tap(tester, _label);
    await _tap(tester, 'Accepter');
    expect(h.push.calls, ['register']);
    expect(h.repo.calls, contains('acceptPush:fid-de-test'));
    expect(h.container.read(pushProvider).active, isTrue);
    expect(h.container.read(settingsProvider).togetherAlerts, isTrue);
    await expectAccessibleScreen(tester);
    await _tap(tester, _label);
    expect(h.repo.calls, contains('stopPush'));
    expect(h.push.calls, ['register', 'unregister']);
    expect(h.container.read(pushProvider).active, isFalse);
  });

  testWidgets('couper les alertes du téléphone coupe aussi les notifications push', (tester) async {
    final h = await pumpApp(tester, location: _screen, repoOverride: _repo(active: true), pushSupported: true, prefs: {'togetherAlerts': true});
    await _tap(tester, 'Alertes sur ce téléphone');
    expect(h.repo.calls, contains('stopPush'));
    expect(h.container.read(pushProvider).active, isFalse);
  });

  testWidgets('permission Android refusée : rien n’est inscrit', (tester) async {
    final h = await pumpApp(tester, location: _screen, repoOverride: _repo(), pushSupported: true);
    h.alerts.granted = false;
    await _tap(tester, _label);
    await _tap(tester, 'Accepter');
    expect(h.push.calls, isEmpty);
    expect(h.container.read(pushProvider).active, isFalse);
  });

  testWidgets('le serveur ne répond pas : l’inscription chez Google est annulée', (tester) async {
    final h = await pumpApp(tester, location: _screen, repoOverride: _repo()..failPush = true, pushSupported: true);
    await _tap(tester, _label);
    await _tap(tester, 'Accepter');
    expect(h.push.calls, ['register', 'unregister']);
    expect(h.container.read(pushProvider).active, isFalse);
    expect(find.text('Connexion interrompue'), findsOneWidget);
  });

  testWidgets('déjà accepté : réinscrit au démarrage, retiré à la déconnexion', (tester) async {
    final h = await pumpApp(tester, repoOverride: _repo(active: true), pushSupported: true);
    expect(h.push.calls, ['register']);
    expect(h.repo.calls, contains('acceptPush:fid-de-test'));
    await h.container.read(authProvider.notifier).forget();
    await tester.pumpAndSettle();
    expect(h.push.calls, ['register', 'unregister']);
    expect(h.container.read(pushProvider).active, isFalse);
  });

  testWidgets('application ouverte : le message reçu actualise Together aussitôt', (tester) async {
    final h = await pumpApp(tester, repoOverride: _repo(active: true), pushSupported: true, prefs: {'togetherAlerts': true});
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    _newMessage(h);
    h.push.messages.add(null);
    await tester.pumpAndSettle();
    expect(h.container.read(togetherActivityProvider)!.unreadMessages, 0); // compteur fourni par le serveur, non simulé ici
    expect(h.container.read(togetherActivityProvider)!.items.single.count, 2);
    expect(h.alerts.shown, hasLength(1));
  });

  testWidgets('pas de doublon : ni en arrière-plan, ni au retour dans l’application', (tester) async {
    final h = await pumpApp(tester, repoOverride: _repo(active: true), pushSupported: true, prefs: {'togetherAlerts': true});
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    _newMessage(h);
    await h.container.read(togetherActivityProvider.notifier).refresh();
    expect(h.alerts.shown, isEmpty);
    h.repo.activityData = TogetherActivity(items: [
      TogetherActivityItem(key: 'message:c1', kind: 'MESSAGE', title: 'Sam', count: 3, at: _start.add(const Duration(hours: 2)), connectionId: 'c1'),
    ]);
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    expect(h.alerts.shown, isEmpty);
  });

  testWidgets('texte à 200 % sur petit écran', (tester) async {
    await pumpApp(tester, location: _screen, repoOverride: _repo(), pushSupported: true, textScale: 2, size: const Size(360, 640));
    await reveal(tester, find.text(_label));
    await _tap(tester, _label);
    expect(tester.takeException(), isNull);
    await reveal(tester, find.text('Accepter'));
    expect(tester.takeException(), isNull);
  });
}
