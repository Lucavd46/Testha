import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/costs.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/repository.dart';

/// Une sortie d'un groupe.
typedef CostKey = ({String g, String o});
String costsPath(CostKey k, [String more = '']) => '/together/groups/${k.g}/outings/${k.o}/costs$more';

final costsProvider = FutureProvider.autoDispose.family<OutingCosts, CostKey>((ref, k) => ref.watch(repositoryProvider).outingCosts(k.g, k.o));

/// Enregistre un changement des comptes. Renvoie le message d'erreur, ou null. L'envoi répété avec le même id ne compte qu'une fois.
Future<String?> changeCosts(WidgetRef ref, CostKey k, Json change) => _save(ref, k, (r) => r.changeOutingCosts(k.g, k.o, change));
Future<String?> saveMyCosts(WidgetRef ref, CostKey k, Json body) => _save(ref, k, (r) => r.saveMyOutingCosts(k.g, k.o, body));

Future<String?> _save(WidgetRef ref, CostKey k, Future<void> Function(Repository) f) async {
  try {
    await f(ref.read(repositoryProvider));
  } catch (e) {
    final err = ApiException.from(e);
    // Les comptes lus ne sont plus les bons : montrer les nouveaux.
    if (err.status == 409) ref.invalidate(costsProvider(k));
    return err.message;
  }
  // Enregistré : une relecture impossible n'est pas un échec de l'enregistrement.
  try {
    ref.invalidate(costsProvider(k));
    await ref.read(costsProvider(k).future);
  } catch (_) {}
  return null;
}

// ─── Montants écrits ─────────────────────────────────────────────

const currencies = [
  ('EUR', 'Euro', '€'), ('CHF', 'Franc suisse', 'CHF'), ('GBP', 'Livre sterling', '£'), ('USD', 'Dollar américain', '\$'), ('DKK', 'Couronne danoise', 'DKK'), ('SEK', 'Couronne suédoise', 'SEK'), ('NOK', 'Couronne norvégienne', 'NOK'),
  ('CZK', 'Couronne tchèque', 'CZK'), ('PLN', 'Zloty polonais', 'PLN'), ('HUF', 'Forint hongrois', 'HUF'), ('RON', 'Leu roumain', 'RON'), ('MAD', 'Dirham marocain', 'MAD'), ('TND', 'Dinar tunisien', 'TND'), ('CAD', 'Dollar canadien', 'CAD'),
];
(String, String, String) currencyOf(String code) => currencies.firstWhere((c) => c.$1 == code, orElse: () => (code, code, code));

/// Centimes d'un montant écrit, sans passer par un nombre à virgule. null : vide ou illisible (« 3,456 » n'est pas arrondi).
int? centsOf(String text) {
  final m = RegExp(r'^(\d{1,7})(?:[.,](\d{0,2}))?$').firstMatch(text.trim().replaceAll(RegExp(r'\s'), ''));
  if (m == null) return null;
  return int.parse(m[1]!) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
}

String centsField(int? cents) => cents == null ? '' : '${cents ~/ 100}${cents % 100 == 0 ? '' : ',${'${cents % 100}'.padLeft(2, '0')}'}';

class MoneyField extends StatelessWidget {
  final TextEditingController controller;
  final String label, currency;
  final String? help;
  final ValueChanged<String>? onChanged;
  const MoneyField({super.key, required this.controller, required this.label, required this.currency, this.help, this.onChanged});
  @override
  Widget build(BuildContext context) => TextField(
        controller: controller, onChanged: onChanged, keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')), LengthLimitingTextInputFormatter(10)],
        decoration: InputDecoration(labelText: label, suffixText: currencyOf(currency).$3, helperText: help, helperMaxLines: 8),
      );
}
