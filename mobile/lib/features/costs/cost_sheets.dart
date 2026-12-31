import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/costs.dart';
import '../../core/api/trips.dart' show dayKey, dayOf, dayTitle;
import '../../design/tokens.dart';
import '../../design/widgets/forms.dart';
import '../planner/outing_check_screen.dart' show AnswerRow;
import '../rooms/room_sheets.dart' show SheetSaveBar, SheetSaving;
import '../together/chat_pane.dart' show newTogetherClientId;
import 'costs_store.dart';

const badAmount = 'Écrivez un montant, par exemple 12,50.';

/// Remboursement déclaré. Aucune transaction : l'app note seulement ce que la personne a fait ou reçu.
class PaymentSheet extends ConsumerStatefulWidget {
  final CostKey at;
  final CostTransfer transfer;
  final bool sent;
  const PaymentSheet({super.key, required this.at, required this.transfer, required this.sent});
  @override
  ConsumerState<PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends ConsumerState<PaymentSheet> with SheetSaving {
  final _id = newTogetherClientId();
  late final _c = TextEditingController(text: centsField(widget.transfer.cents));
  String _on = dayKey(DateTime.now());
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<String?> _save() async {
    final n = centsOf(_c.text), t = widget.transfer;
    if (n == null || n == 0) return badAmount;
    return changeCosts(ref, widget.at, {'op': 'payment', 'id': _id, 'fromId': t.fromId, 'toId': t.toId, 'cents': n, 'currency': t.currency, 'on': _on});
  }

  @override
  Widget build(BuildContext context) => UnsavedGuard(
        value: () => '${_c.text}|$_on',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.sent ? 'UNLIMITED n’envoie pas d’argent. ${widget.transfer.to} devra confirmer avant que ce soit compté.' : 'UNLIMITED ne reçoit pas d’argent. Notez ce que vous avez déjà reçu : ce sera compté tout de suite.'),
          const SizedBox(height: Space.m),
          MoneyField(key: const Key('amount'), controller: _c, label: 'Montant', currency: widget.transfer.currency),
          AnswerRow(icon: Icons.event_rounded, label: 'Date', value: dayTitle(_on), onTap: () async {
            final now = DateTime.now();
            final d = await showDatePicker(context: context, initialDate: dayOf(_on), firstDate: now.subtract(const Duration(days: 365)), lastDate: now);
            if (d != null && mounted) setState(() => _on = dayKey(d));
          }),
          SheetSaveBar(error: error, busy: busy, label: 'Noter le remboursement', onSave: () => run(_save)),
        ]),
      );
}

class CapSheet extends ConsumerStatefulWidget {
  final CostKey at;
  final CostPrivate own;
  const CapSheet({super.key, required this.at, required this.own});
  @override
  ConsumerState<CapSheet> createState() => _CapSheetState();
}

class _CapSheetState extends ConsumerState<CapSheet> with SheetSaving {
  late final _c = TextEditingController(text: centsField(widget.own.capCents));
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<String?> _save() async {
    final n = centsOf(_c.text);
    return n == null ? badAmount : saveMyCosts(ref, widget.at, widget.own.body(cap: (n,)));
  }

  @override
  Widget build(BuildContext context) => UnsavedGuard(
        value: () => _c.text,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          MoneyField(key: const Key('amount'), controller: _c, label: 'Je ne veux pas dépasser', currency: 'EUR', help: 'Vos parts et vos frais personnels, prévus compris. Le groupe ne saura ni ce plafond, ni qu’il est dépassé.'),
          SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () => run(_save)),
          if (widget.own.capCents != null) TextButton(key: const Key('cap-remove'), onPressed: busy ? null : () => run(() => saveMyCosts(ref, widget.at, widget.own.body(cap: (null,)))), child: const Text('Retirer mon plafond')),
        ]),
      );
}

/// Frais que la personne garde pour elle.
class ItemSheet extends ConsumerStatefulWidget {
  final CostKey at;
  final CostPrivate own;
  const ItemSheet({super.key, required this.at, required this.own});
  @override
  ConsumerState<ItemSheet> createState() => _ItemSheetState();
}

class _ItemSheetState extends ConsumerState<ItemSheet> with SheetSaving {
  final _id = newTogetherClientId(), _label = TextEditingController(), _c = TextEditingController();
  String _currency = 'EUR';
  @override
  void dispose() {
    _label.dispose();
    _c.dispose();
    super.dispose();
  }

  Future<String?> _save() async {
    final n = centsOf(_c.text), own = widget.own, label = _label.text.trim();
    if (label.isEmpty) return 'Écrivez de quoi il s’agit.';
    if (n == null || n == 0) return badAmount;
    return saveMyCosts(ref, widget.at, own.body(items: [for (final i in own.items) CostPrivate.itemJson(i.id, i.label, i.cents, i.currency), CostPrivate.itemJson(_id, label, n, _currency)]));
  }

  @override
  Widget build(BuildContext context) => UnsavedGuard(
        value: () => '${_label.text}|${_c.text}|$_currency',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(key: const Key('item-label'), controller: _label, maxLength: 80, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Pour quoi')),
          MoneyField(key: const Key('amount'), controller: _c, label: 'Montant', currency: _currency),
          CurrencyRow(value: _currency, onChanged: (v) => setState(() => _currency = v)),
          SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () => run(_save)),
        ]),
      );
}

class CurrencyRow extends StatelessWidget {
  final String value, label;
  final Set<String> except;
  final ValueChanged<String> onChanged;
  const CurrencyRow({super.key, required this.value, required this.onChanged, this.label = 'Devise', this.except = const {}});
  @override
  Widget build(BuildContext context) => AnswerRow(
        icon: Icons.payments_rounded, label: label, value: currencyOf(value).$2,
        onTap: () async {
          final v = await showActionSheet<String>(context, title: label, actions: [for (final (code, name, _) in currencies) if (!except.contains(code)) (Icons.payments_rounded, name, code, code)]);
          if (v != null) onChanged(v);
        },
      );
}
