import 'package:unlimited/core/api/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unlimited/core/api/models.dart';
import 'package:unlimited/features/explore/place_detail_screen.dart';

void main() {
  test('Les listes d’essai ne promettent pas un accès et conservent les obstacles', () {
    final items = <Map<String, dynamic>>[
      {'accessLevel': 'verified_accessible', 'compatible': true},
      {'accessLevel': 'not_accessible'},
    ];
    clearTrialClaims({'items': items});
    expect(items.first['accessLevel'], 'unknown');
    expect(items.first['compatible'], false);
    expect(items.last['accessLevel'], 'not_accessible');
  });
  final now = DateTime.utc(2026, 12, 30);
  AccessAttribute read([Map<String, dynamic> change = const {}]) => AccessAttribute.fromJson({
    'key': 'ELEVATOR', 'label': 'Ascenseur', 'value': 'yes',
    'status': 'VERIFIED', 'confidence': 'VERIFIED', 'source': 'Relevé de test',
    'verifiedAt': '2026-12-29T00:00:00Z', 'expiresAt': '2027-01-05T00:00:00Z',
    ...change,
  });

  test('Échéance exacte, données manquantes et contradiction', () {
    expect(read().confidenceAt(now), 'VERIFIED');
    expect(read().confidenceAt(DateTime.utc(2027, 1, 5)), 'UNKNOWN');
    for (final change in [
      {'source': ' '}, {'contested': true}, {'verifiedAt': 'invalide'},
      {'verifiedAt': '2027-01-01'}, {'expiresAt': null}, {'value': null},
      {'confidence': 'CONFIRMED'}, {'unknownReason': 'Panne'},
    ]) {
      expect(read(change).confidenceAt(now), 'UNKNOWN');
    }
  });

  test('Une confirmation reste distincte d’une vérification', () {
    expect(read({'collectedAt': '2026-12-29', 'status': 'DECLARED', 'confidence': 'CONFIRMED'}).confidenceAt(now), 'CONFIRMED');
  });

  test('Les marches passent avant une entrée sans justificatif', () {
    final steps = read({'key': 'STEPS_COUNT', 'value': '2', 'verifiedAt': '2020-01-01', 'expiresAt': '2099-01-01'});
    expect(priorityAttributes([read({'source': null}), steps]).first, same(steps));
  });
}
