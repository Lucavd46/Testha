import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/models.dart';
import 'helpers.dart';

/// Plan validé dont le lieu a changé, sans trajet calculé : l'écran prévient au lieu de rester rassurant.
class _Changed extends FakeRepository {
  @override
  Future<Plan> plan(String id) async {
    final j = fixture('plan')
      ..['status'] = 'CONFIRMED'
      ..['alerts'] = ['Ascenseur : à confirmer (problème signalé récemment) depuis la validation.'];
    (j['content'] as Map)['travel'] = {
      'method': 'fixed_estimate', 'minutes': 45, 'reason': 'Horaires du réseau TCL non disponibles dans UNLIMITED pour l’instant : aucun trajet calculé.',
      'alternatives': <Map>[], 'obstacles': [{'id': 'o', 'kind': 'STOP_INACCESSIBLE', 'description': null}],
    };
    return Plan.fromJson(j);
  }
}

void main() {
  testWidgets('plan validé puis changé : alerte en tête, obstacles visibles même sans itinéraire', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(tester, location: '/plans/p1', repoOverride: _Changed());
    expect(find.text('Changé depuis votre validation'), findsOneWidget);
    expect(find.textContaining('Ascenseur : à confirmer'), findsOneWidget);
    expect(find.textContaining('n’ont pas été modifiés'), findsOneWidget);
    await expectAccessibleScreen(tester);
    await tester.scrollUntilVisible(find.text('Obstacles signalés à proximité'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Durée de trajet estimée'), findsOneWidget);
    expect(find.text('• Arrêt inaccessible'), findsOneWidget);
    // Lyon sans horaires : choisir un arrêt n'y changerait rien, le bouton n'est pas proposé.
    expect(find.text('Choisir mon arrêt de départ'), findsNothing);
    handle.dispose();
  });

  testWidgets('plan sans changement : aucune alerte', (tester) async {
    await pumpApp(tester, location: '/plans/p1');
    expect(find.text('Changé depuis votre validation'), findsNothing);
  });

  testWidgets('déplacements en fauteuil : la marge réellement comptée est dite', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(tester, location: '/profile/mobility');
    await tester.scrollUntilVisible(find.textContaining('6 min sont comptées'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Marge de correspondance'), findsOneWidget);
    expect(find.text('4 min'), findsOneWidget);
    await expectAccessibleScreen(tester);
    handle.dispose();
  });
}
