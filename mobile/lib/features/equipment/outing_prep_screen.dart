import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/equipment.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../accesses/access_screen.dart' show accessLook;
import '../accesses/door_screens.dart' show DateRow;
import '../planner/outing_check_screen.dart' show AnswerRow;
import '../rooms/room_sheets.dart' show SheetSaveBar, SheetSaving;
import 'equipment_screens.dart';

final outingPrepProvider = FutureProvider.autoDispose.family<OutingPrep, String>((ref, id) => ref.watch(repositoryProvider).outingPrep(id));

/// Avant de partir : la liste, la distance connue et celle qui manque, une recharge documentée ou non.
class OutingPrepScreen extends ConsumerStatefulWidget {
  final String planId;
  const OutingPrepScreen({super.key, required this.planId});
  @override
  ConsumerState<OutingPrepScreen> createState() => _OutingPrepScreenState();
}

class _OutingPrepScreenState extends ConsumerState<OutingPrepScreen> {
  bool _busy = false;

  Future<String?> _save(OutingPrep o, Json change) async {
    if (_busy) return null;
    setState(() => _busy = true);
    final e = await saveEquipment(ref, context, o.version, change);
    if (mounted) setState(() => _busy = false);
    ref.invalidate(outingPrepProvider(widget.planId));
    return e;
  }

  Future<void> _do(OutingPrep o, Json patch) async {
    final e = await _save(o, {'op': 'outing', 'planId': o.planId, ...patch});
    if (e != null && mounted) showMessage(context, e);
  }

  Future<void> _km(OutingPrep o, String field, String title, num? value) => showAppSheet<void>(context, title: title, form: true, builder: (_) => _KmSheet(value: value, margin: field == 'marginKm', onSave: (n) => _save(o, {'op': 'outing', 'planId': o.planId, field: n})));

  Future<void> _charge(OutingPrep o, ChargePoint? c) => showAppSheet<void>(context, title: c == null ? 'Prise sur place' : c.label, form: true, builder: (_) => _ChargeSheet(point: c, onSave: (j) => _save(o, {'op': 'charge', 'charge': {...j, 'placeId': o.placeId}}), onRemove: c == null ? null : () => _save(o, {'op': 'removeCharge', 'id': c.id})));

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(outingPrepProvider(widget.planId));
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Préparer mon équipement')),
      body: AsyncView<OutingPrep>(value: v, onRetry: () => ref.invalidate(outingPrepProvider(widget.planId)), builder: _body),
    );
  }

  Widget _body(OutingPrep o) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final (icon, color, _) = accessLook(o.distanceState, p);
    final (chargeIcon, chargeColor, _) = accessLook(o.chargeState, p);
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      Semantics(header: true, child: Text(o.title, style: t.titleLarge)),
      const SizedBox(height: Space.xs),
      if (o.itemName == null) ...[
        const Text('Aucun équipement choisi.'),
        const SizedBox(height: Space.s),
        OutlinedButton(onPressed: () => context.push('/equipment'), child: const Text('Choisir mon équipement')),
      ] else
        Text('Avec ${o.itemName}, ${o.itemKind!.toLowerCase()}'),
      const SectionHeader('Distance'),
      GlassCard(
        key: const Key('distance'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          MergeSemantics(
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, color: color, size: 28),
              const SizedBox(width: Space.s),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(o.distanceTitle, style: t.titleMedium),
                  Text('Connue : ${kmText(o.knownKm)} km${o.rangeKm == null ? '' : '. Votre distance habituelle : ${kmText(o.rangeKm!)} km'}'),
                ]),
              ),
            ]),
          ),
          for (final d in o.parts)
            if (d.field == null)
              AnswerRow(icon: Icons.route_rounded, label: d.label, value: '${kmText(d.km!)} km, estimés', onTap: null)
            else
              AnswerRow(key: Key('km-${d.field}'), icon: Icons.edit_road_rounded, label: d.label, value: d.km == null ? 'À renseigner' : '${kmText(d.km!)} km, selon vous', onTap: _busy ? null : () => _km(o, d.field!, d.label, d.km)),
          AnswerRow(key: const Key('km-marginKm'), icon: Icons.shield_rounded, label: 'Marge que vous gardez', value: o.marginKm == null ? 'À choisir' : '${kmText(o.marginKm!)} km', onTap: _busy ? null : () => _km(o, 'marginKm', 'Marge que vous gardez', o.marginKm)),
          const SizedBox(height: Space.s),
          Text(o.distanceNote, style: TextStyle(color: p.muted)),
        ]),
      ),
      const SectionHeader('Recharge'),
      GlassCard(
        key: const Key('charge'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          MergeSemantics(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(chargeIcon, color: chargeColor, size: 28), const SizedBox(width: Space.s), Expanded(child: Text(o.chargeTitle, style: t.titleMedium))])),
          for (final c in o.points)
            ListRow(
              key: Key('point-${c.id}'),
              onTap: _busy ? null : () => _charge(o, c),
              child: Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(c.label, style: const TextStyle(fontWeight: FontWeight.w700)), Text(c.sourceText, style: TextStyle(color: p.muted)), for (final r in c.reasons) Text('• $r')])),
                const Icon(Icons.chevron_right_rounded),
              ]),
            ),
          if (o.placeId != null) ...[
            const SizedBox(height: Space.s),
            OutlinedButton.icon(key: const Key('charge-add'), onPressed: _busy ? null : () => _charge(o, null), icon: const Icon(Icons.power_rounded), label: const Text('Noter une prise')),
          ],
        ]),
      ),
      SectionHeader(o.left == 0 ? 'Liste prête' : 'Liste, reste ${plural(o.left, 'chose')}'),
      SegmentChoice<String>(options: [for (final k in o.types) (k.type, k.label)], selected: o.kitType, onChanged: (v) => _do(o, {'kit': v})),
      for (final l in o.lines)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading, value: l.done, title: Text(l.text),
          onChanged: _busy ? null : (v) => _do(o, {'done': [for (final x in o.lines) if (x.text == l.text ? v! : x.done) x.text]}),
        ),
      TextButton(onPressed: () => context.push('/equipment/kit?type=${o.kitType}'), child: const Text('Modifier cette liste')),
      const SizedBox(height: Space.s),
      OutlinedButton.icon(onPressed: () => context.push('/equipment/breakdown?planId=${o.planId}'), icon: const Icon(Icons.car_crash_rounded), label: const Text('En cas de panne')),
    ]);
  }
}

class _KmSheet extends StatefulWidget {
  final num? value;
  final bool margin;
  final Future<String?> Function(num? n) onSave;
  const _KmSheet({required this.value, required this.margin, required this.onSave});
  @override
  State<_KmSheet> createState() => _KmSheetState();
}

class _KmSheetState extends State<_KmSheet> with SheetSaving {
  late final _c = TextEditingController(text: widget.value == null ? '' : kmText(widget.value!));
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(key: const Key('km'), controller: _c, autofocus: true, keyboardType: numberKeyboard, inputFormatters: numberInput, decoration: InputDecoration(labelText: 'Distance, en km', helperText: widget.margin ? 'Ce que vous voulez garder en réserve.' : '0 si vous ne roulez pas du tout. Laissez vide si vous ne savez pas.', helperMaxLines: 8)),
        SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () {
          final n = numberIn(_c);
          if (n == null && _c.text.trim().isNotEmpty) return setState(() => error = 'Écrivez un nombre.');
          run(() => widget.onSave(n));
        }),
      ]);
}

const _sources = [('guess', 'Je suppose'), ('phone', 'Le lieu, par téléphone'), ('email', 'Le lieu, par écrit'), ('website', 'Site du lieu'), ('seen', 'Vu sur place'), ('photo', 'Photo ou plan'), ('other', 'Autre source')];

class _ChargeSheet extends StatefulWidget {
  final ChargePoint? point;
  final Future<String?> Function(Json charge) onSave;
  final Future<String?> Function()? onRemove;
  const _ChargeSheet({required this.point, required this.onSave, required this.onRemove});
  @override
  State<_ChargeSheet> createState() => _ChargeSheetState();
}

class _ChargeSheetState extends State<_ChargeSheet> with SheetSaving {
  late final _label = TextEditingController(text: widget.point?.label);
  late String? _available = widget.point?.available, _compatible = widget.point?.compatible, _until = widget.point?.json['validUntil'] as String?;
  late String _source = widget.point?.source ?? 'guess';
  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(key: const Key('charge-label'), controller: _label, maxLength: 80, decoration: const InputDecoration(labelText: 'Où est la prise', helperText: 'Par exemple : vestiaire, à gauche du comptoir', helperMaxLines: 8)),
        const SizedBox(height: Space.s),
        Text('Le lieu accepte-t-il que vous rechargiez ?', style: Theme.of(context).textTheme.titleMedium),
        SegmentChoice<String?>(options: const [('yes', 'Accepté'), ('no', 'Refusé'), (null, 'Accord inconnu')], selected: _available, onChanged: (v) => setState(() => _available = v)),
        const SizedBox(height: Space.s),
        Text('Va-t-elle avec votre chargeur ?', style: Theme.of(context).textTheme.titleMedium),
        SegmentChoice<String?>(options: const [('yes', 'Compatible'), ('no', 'Incompatible'), (null, 'Pas vérifié')], selected: _compatible, onChanged: (v) => setState(() => _compatible = v)),
        const SizedBox(height: Space.m),
        DropdownButtonFormField<String>(
          key: const Key('charge-source'), initialValue: _source, isExpanded: true, itemHeight: null,
          decoration: const InputDecoration(labelText: 'Source', helperText: 'Une supposition ne compte pas comme une recharge.', helperMaxLines: 8),
          items: [for (final (k, n) in _sources) DropdownMenuItem(value: k, child: Text(n))],
          onChanged: (v) => setState(() => _source = v!),
        ),
        DateRow(label: 'Valable jusqu’au', none: 'Six mois au plus', value: _until, onChanged: (v) => setState(() => _until = v)),
        SheetSaveBar(error: error, busy: busy, label: 'Enregistrer', onSave: () {
          if (_label.text.trim().isEmpty) return setState(() => error = 'Dites où est la prise.');
          run(() => widget.onSave({'id': widget.point?.id, 'label': _label.text.trim(), 'available': _available, 'compatible': _compatible, 'source': _source, 'validUntil': _until}));
        }),
        if (widget.onRemove != null) TextButton.icon(style: TextButton.styleFrom(foregroundColor: context.palette.danger), onPressed: busy ? null : () => run(widget.onRemove!), icon: const Icon(Icons.delete_rounded), label: const Text('Effacer cette prise')),
      ]);
}
