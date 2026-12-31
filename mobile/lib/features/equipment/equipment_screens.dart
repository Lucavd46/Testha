import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/equipment.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/repository.dart';
import '../../core/api/trips.dart' show dayKey, dayOf, dayTitle;
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../planner/outing_check_screen.dart' show AnswerRow;
import '../profile/needs_consent.dart';
import '../rooms/room_sheets.dart' show TextSheet;
import 'breakdown_screen.dart' show keepBreakdown;

final equipmentProvider = FutureProvider.autoDispose<Equipment>((ref) async {
  final e = await ref.watch(repositoryProvider).equipment();
  // Une panne arrive souvent là où le réseau manque : la fiche est gardée d'avance.
  if (e.items.isNotEmpty) unawaited(keepBreakdown(ref.read));
  return e;
});
final _previewProvider = FutureProvider.autoDispose.family<EquipmentPreview, String>((ref, id) => ref.watch(repositoryProvider).equipmentPreview(id));

/// Enregistre un changement. Renvoie le message d'erreur, ou null.
Future<String?> saveEquipment(WidgetRef ref, BuildContext context, int version, Json change) async {
  try {
    if (!await ensureNeedsConsent(context, ref)) return 'Rien n’est enregistré sans votre accord.';
    await ref.read(repositoryProvider).changeEquipment(version, change);
    ref.invalidate(equipmentProvider);
    return null;
  } catch (e) {
    final err = ApiException.from(e);
    if (err.code == 'equipment_changed' || err.code == 'equipment_gone') ref.invalidate(equipmentProvider);
    return err.message;
  }
}

/// Écran ouvert directement par un lien : pas d'écran précédent.
void leaveTo(BuildContext context, String path) => context.canPop() ? context.pop() : context.go(path);
String kmText(num n) => '${n == n.roundToDouble() ? n.round() : n}'.replaceAll('.', ',');
num? numberIn(TextEditingController c) => num.tryParse(c.text.trim().replaceAll(',', '.'));
final numberInput = [FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')), LengthLimitingTextInputFormatter(6)];
const numberKeyboard = TextInputType.numberWithOptions(decimal: true);
Widget saveError(BuildContext context, String? e) => e == null ? const SizedBox.shrink() : Semantics(liveRegion: true, child: Text(e, key: const Key('equipment-error'), style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w600)));

IconData kindIcon(String kind) => switch (kind) {
      'electric_wheelchair' || 'manual_wheelchair' => Icons.accessible_rounded,
      'scooter' => Icons.electric_moped_rounded,
      'walking_aid' => Icons.assist_walker_rounded,
      _ => Icons.handyman_rounded,
    };

class EquipmentScreen extends ConsumerWidget {
  const EquipmentScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(equipmentProvider);
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Mes équipements')),
      bottomNavigationBar: v.value == null ? null : BottomActionBar(children: [PrimaryAction(key: const Key('equipment-add'), label: 'Ajouter un équipement', icon: Icons.add_rounded, onPressed: () => context.push('/equipment/item'))]),
      body: AsyncView<Equipment>(value: v, onRetry: () => ref.invalidate(equipmentProvider), builder: (e) => _body(context, e)),
    );
  }

  Widget _body(BuildContext context, Equipment e) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final cur = e.item(e.currentId);
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      Text('Inventaire privé. Les mesures sont celles que vous donnez.', style: TextStyle(color: p.muted)),
      const SizedBox(height: Space.m),
      if (e.items.isEmpty) const Text('Aucun équipement noté. Ajoutez celui que vous utilisez pour sortir.'),
      if (e.outOfSync && cur != null)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: GlassCard(
            key: const Key('out-of-sync'),
            tint: p.declared.withValues(alpha: 0.12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Vos critères ne suivent plus « ${cur.name} »', style: t.titleMedium),
              const Text('L’équipement ou votre profil a changé. Rien n’est modifié sans vous.'),
              const SizedBox(height: Space.s),
              OutlinedButton(onPressed: () => context.push('/equipment/use?id=${cur.id}'), child: const Text('Voir ce qui changerait')),
            ]),
          ),
        ),
      for (final i in e.items) _item(context, i, i.id == e.currentId),
      const SizedBox(height: Space.s),
      OutlinedButton.icon(key: const Key('open-breakdown'), onPressed: () => context.push('/equipment/breakdown'), icon: const Icon(Icons.car_crash_rounded), label: const Text('En cas de panne')),
      const SectionHeader('Listes à préparer'),
      GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final k in e.kits) AnswerRow(key: Key('kit-${k.type}'), icon: Icons.checklist_rounded, label: k.label, value: k.lines.isEmpty ? 'Liste vide' : plural(k.lines.length, 'chose'), onTap: () => context.push('/equipment/kit?type=${k.type}')),
        ]),
      ),
    ]);
  }

  Widget _item(BuildContext context, EquipmentItem i, bool used) {
    final p = context.palette;
    final next = i.dates.where((d) => !d.past).firstOrNull;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(
        key: Key('item-${i.id}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          MergeSemantics(
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(kindIcon(i.kind), color: p.primary, size: 28),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(i.name, style: Theme.of(context).textTheme.titleMedium),
                  Text([i.kindText, ?i.model].join(', ')),
                  if (used) Text('Utilisé en ce moment', style: TextStyle(color: p.verified, fontWeight: FontWeight.w700)),
                  Text(i.passageCm == null ? 'Passage nécessaire non renseigné' : 'Passage nécessaire : ${i.passageCm} cm', style: TextStyle(color: p.muted)),
                  if (next != null) Text('${next.label} : ${next.onText}', style: TextStyle(color: p.muted)),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: Space.s),
          Wrap(spacing: Space.s, runSpacing: Space.xs, children: [
            if (!used) FilledButton.tonal(key: Key('use-${i.id}'), onPressed: () => context.push('/equipment/use?id=${i.id}'), child: Text('Utiliser cet équipement', semanticsLabel: 'Utiliser ${i.name}. Vous verrez d’abord ce qui change')),
            OutlinedButton(key: Key('edit-${i.id}'), onPressed: () => context.push('/equipment/item?id=${i.id}'), child: Text('Voir et modifier', semanticsLabel: 'Voir et modifier ${i.name}')),
          ]),
        ]),
      ),
    );
  }
}

/// Aperçu avant de changer d'équipement : critères, puis plans à venir touchés.
class EquipmentUseScreen extends ConsumerStatefulWidget {
  final String id;
  const EquipmentUseScreen({super.key, required this.id});
  @override
  ConsumerState<EquipmentUseScreen> createState() => _EquipmentUseScreenState();
}

class _EquipmentUseScreenState extends ConsumerState<EquipmentUseScreen> {
  bool _busy = false;
  String? _message;

  Future<void> _use(EquipmentPreview e) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await ref.read(repositoryProvider).useEquipment(e);
      ref.invalidate(equipmentProvider);
      ref.invalidate(profileProvider);
      ref.invalidate(plansProvider);
      ref.invalidate(planProvider);
      if (!mounted) return;
      showDone(context, 'Vous utilisez ${e.name}');
      leaveTo(context, '/equipment');
    } catch (x) {
      final err = ApiException.from(x);
      if (err.code == 'preview_changed' || err.code == 'equipment_changed') ref.invalidate(_previewProvider(widget.id));
      if (mounted) setState(() => _message = err.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(_previewProvider(widget.id)), e = v.value;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Avant de changer')),
      bottomNavigationBar: e == null ? null : BottomActionBar(children: [saveError(context, _message), PrimaryAction(key: const Key('equipment-use'), label: 'Utiliser cet équipement', busy: _busy, onPressed: () => _use(e))]),
      body: AsyncView<EquipmentPreview>(value: v, onRetry: () => ref.invalidate(_previewProvider(widget.id)), builder: _body),
    );
  }

  Widget _body(EquipmentPreview e) {
    final p = context.palette, t = Theme.of(context).textTheme;
    final worse = e.plans.where((x) => x.worse).length;
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      Semantics(header: true, child: Text(e.name, style: t.headlineSmall)),
      Text(e.kindText),
      const SectionHeader('Vos critères'),
      for (final c in e.criteria)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: GlassCard(
            child: MergeSemantics(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.label, style: TextStyle(color: p.muted, fontWeight: FontWeight.w600)),
                Text(c.changed ? '${c.after}, au lieu de ${c.before}' : '${c.after}, sans changement', style: t.titleMedium),
                if (c.note != null) Text(c.note!),
              ]),
            ),
          ),
        ),
      const SectionHeader('Plans à venir'),
      Text(
        e.checked == 0
            ? 'Aucun plan à venir à relire.'
            : e.plans.isEmpty
                ? '${plural(e.checked, 'plan')} relu${e.checked > 1 ? 's' : ''} : rien ne change.'
                : worse == 0
                    ? 'Aucun plan ne devient plus difficile.'
                    : '${plural(worse, 'plan')} sur ${e.checked} ${worse > 1 ? 'deviennent plus difficiles' : 'devient plus difficile'}.',
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: Space.s),
      for (final x in e.plans)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: GlassCard(
            key: Key('effect-${x.id}'),
            onTap: () => context.push('/plans/${x.id}'),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(x.worse ? Icons.warning_rounded : Icons.check_circle_rounded, color: x.worse ? p.danger : p.verified),
              const SizedBox(width: Space.s),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(x.place, style: t.titleMedium),
                  Text('${x.dateText}, ${x.confirmed ? 'plan validé' : 'brouillon'}', style: TextStyle(color: p.muted)),
                  for (final l in x.lines) Text(l),
                ]),
              ),
              const Icon(Icons.chevron_right_rounded),
            ]),
          ),
        ),
      Text(e.note, style: TextStyle(color: p.muted)),
    ]);
  }
}

/// Créer ou modifier un équipement. Seuls le type et le nom sont demandés.
class EquipmentItemScreen extends ConsumerWidget {
  final String? id;
  const EquipmentItemScreen({super.key, this.id});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(equipmentProvider), e = v.value, item = e?.item(id);
    if (e == null || (id != null && item == null)) {
      return Scaffold(appBar: AppBar(title: const BarTitle('Équipement')), body: AsyncView<Equipment>(value: v, onRetry: () => ref.invalidate(equipmentProvider), builder: (_) => const EmptyState(icon: Icons.accessible_rounded, title: 'Cet équipement n’est plus dans votre liste', body: 'Revenez à vos équipements.')));
    }
    return _ItemForm(version: e.version, item: item);
  }
}

class _ItemForm extends ConsumerStatefulWidget {
  final int version;
  final EquipmentItem? item;
  const _ItemForm({required this.version, required this.item});
  @override
  ConsumerState<_ItemForm> createState() => _ItemFormState();
}

class _ItemFormState extends ConsumerState<_ItemForm> {
  late final EquipmentItem? _i = widget.item;
  static String _n(num? v) => v == null ? '' : kmText(v);
  late final Map<String, TextEditingController> _c = {
    'name': TextEditingController(text: _i?.name), 'model': TextEditingController(text: _i?.model), 'charger': TextEditingController(text: _i?.charger),
    'passageCm': TextEditingController(text: _n(_i?.passageCm)), 'stepCm': TextEditingController(text: _n(_i?.stepCm)), 'rangeKm': TextEditingController(text: _n(_i?.rangeKm)),
    'widthCm': TextEditingController(text: _n(_i?.widthCm)), 'lengthCm': TextEditingController(text: _n(_i?.lengthCm)), 'heightCm': TextEditingController(text: _n(_i?.heightCm)), 'weightKg': TextEditingController(text: _n(_i?.weightKg)),
    'pName': TextEditingController(text: _i?.provider?.name), 'pPhone': TextEditingController(text: _i?.provider?.phone), 'pHours': TextEditingController(text: _i?.provider?.hours),
  };
  late String _kind = _i?.kind ?? 'electric_wheelchair';
  late final List<String> _accessories = [...?_i?.accessories];
  late final List<({String label, String? where})> _documents = [...?_i?.documents];
  late final List<({String label, String on})> _dates = [for (final d in _i?.dates ?? const <ItemDate>[]) (label: d.label, on: d.on)];
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  String? _t(String k) => _c[k]!.text.trim().isEmpty ? null : _c[k]!.text.trim();
  String _snapshot() => [_kind, for (final c in _c.values) c.text, _accessories, _documents, _dates].join('|');

  Future<void> _send(Json change) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final e = await saveEquipment(ref, context, widget.version, change);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = e;
    });
    if (e == null) leaveTo(context, '/equipment');
  }

  void _save() {
    if (_t('name') == null) return setState(() => _message = 'Donnez un nom à cet équipement.');
    for (final (k, what) in [('passageCm', 'Le passage'), ('stepCm', 'La marche')]) {
      final n = numberIn(_c[k]!);
      if (_t(k) != null && (n == null || n != n.roundToDouble())) return setState(() => _message = '$what se note en centimètres entiers.');
    }
    if ((_t('pPhone') ?? _t('pHours')) != null && _t('pName') == null) return setState(() => _message = 'Donnez le nom du prestataire.');
    _send({
      'op': 'item',
      'item': {
        'id': _i?.id, 'kind': _kind, 'name': _t('name'), 'model': _t('model'), 'charger': _t('charger'),
        for (final k in ['widthCm', 'lengthCm', 'heightCm', 'weightKg', 'rangeKm']) k: numberIn(_c[k]!),
        for (final k in ['passageCm', 'stepCm']) k: numberIn(_c[k]!)?.round(),
        'accessories': _accessories,
        'documents': [for (final d in _documents) {'label': d.label, 'where': d.where}],
        'provider': _t('pName') == null ? null : {'name': _t('pName'), 'phone': _t('pPhone'), 'hours': _t('pHours')},
        'dates': [for (final d in _dates) {'label': d.label, 'on': d.on}],
      },
    });
  }

  Future<void> _addText(String title, String label, void Function(String) add, {String? help}) async {
    final v = await showAppSheet<String>(context, title: title, form: true, builder: (_) => TextSheet(label: label, action: 'Ajouter', max: 80, help: help));
    if (v != null && mounted) setState(() => add(v));
  }

  Future<void> _addDate() async {
    final label = await showAppSheet<String>(context, title: 'Date de suivi', form: true, builder: (_) => const TextSheet(label: 'De quoi s’agit-il', action: 'Choisir le jour', max: 80, help: 'Par exemple : révision, fin de garantie. Aucune notification n’est envoyée.'));
    if (label == null || !mounted) return;
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: now, firstDate: now.subtract(const Duration(days: 3650)), lastDate: now.add(const Duration(days: 3650)), helpText: label);
    if (d != null && mounted) setState(() => _dates.add((label: label, on: dayKey(d))));
  }

  Widget _field(String k, String label, {bool number = false, String? help, int? max, TextInputType? keyboard}) => Padding(
        padding: const EdgeInsets.only(bottom: Space.s),
        child: TextField(key: Key('field-$k'), controller: _c[k], maxLength: max, keyboardType: number ? numberKeyboard : keyboard, inputFormatters: number ? numberInput : null, decoration: InputDecoration(labelText: label, helperText: help, helperMaxLines: 8)),
      );

  Widget _removable(String text, String what, VoidCallback remove) => Row(children: [
        Expanded(child: Text(text)),
        IconButton(tooltip: 'Retirer $what', onPressed: () => setState(remove), icon: const Icon(Icons.close_rounded)),
      ]);

  @override
  Widget build(BuildContext context) {
    final p = context.palette, i = _i;
    return UnsavedGuard(
      value: _snapshot,
      child: Scaffold(
        appBar: AppBar(title: BarTitle(i?.name ?? 'Nouvel équipement')),
        bottomNavigationBar: BottomActionBar(children: [saveError(context, _message), PrimaryAction(key: const Key('item-save'), label: i == null ? 'Ajouter cet équipement' : 'Enregistrer', busy: _busy, onPressed: _save)]),
        body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          DropdownButtonFormField<String>(
            key: const Key('item-kind'), initialValue: _kind, isExpanded: true, itemHeight: null, decoration: const InputDecoration(labelText: 'Type'),
            items: [for (final k in equipmentKinds.entries) DropdownMenuItem(value: k.key, child: Text(k.value))],
            onChanged: (v) => setState(() => _kind = v!),
          ),
          const SizedBox(height: Space.s),
          _field('name', 'Nom', max: 60, help: 'Celui que vous lui donnez, par exemple : fauteuil de ville'),
          const SectionHeader('Pour juger les lieux'),
          _field('passageCm', 'Passage, en cm', number: true, help: 'Largeur de la plus petite porte où vous passez vraiment. Vide : votre critère actuel est gardé.'),
          _field('stepCm', 'Marche, en cm', number: true, help: 'La plus haute que vous franchissez, 0 si aucune. Vide : votre critère actuel est gardé.'),
          _field('rangeKm', 'Distance, en km', number: true, help: 'Celle que vous faites d’habitude, pas celle de la publicité. L’app ne la garantit pas.'),
          const SectionHeader('Prestataire'),
          _field('pName', 'Nom du prestataire', max: 80),
          _field('pPhone', 'Téléphone', max: 30, keyboard: TextInputType.phone),
          _field('pHours', 'Horaires', max: 80, help: 'Par exemple : en semaine, de 9 h à 18 h'),
          MoreContent(always: true, about: 'modèle, dimensions, chargeur', children: [
            _field('model', 'Modèle', max: 80),
            Text('Dimensions prêtes pour le transport', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: Space.s),
            _field('widthCm', 'Largeur, en cm', number: true),
            _field('lengthCm', 'Longueur, en cm', number: true),
            _field('heightCm', 'Hauteur, en cm', number: true),
            _field('weightKg', 'Poids, en kg', number: true),
            _field('charger', 'Chargeur compatible', max: 120, help: 'Comme écrit sur votre chargeur ou sa notice'),
          ]),
          MoreContent(always: true, about: 'accessoires, documents, dates', children: [
            for (final a in _accessories) _removable(a, 'l’accessoire $a', () => _accessories.remove(a)),
            OutlinedButton.icon(onPressed: () => _addText('Accessoire', 'Nom de l’accessoire', _accessories.add), icon: const Icon(Icons.add_rounded), label: const Text('Ajouter un accessoire')),
            const SizedBox(height: Space.m),
            for (final d in _documents) _removable([d.label, ?d.where].join(', '), 'le document ${d.label}', () => _documents.remove(d)),
            OutlinedButton.icon(onPressed: () => _addText('Document', 'Quel document, et où il est rangé', (v) => _documents.add((label: v, where: null)), help: 'Par exemple : notice, dans le tiroir de l’entrée. Le fichier n’est pas importé.'), icon: const Icon(Icons.add_rounded), label: const Text('Noter un document')),
            const SizedBox(height: Space.m),
            for (final d in _dates) _removable('${d.label} : ${dayTitle(d.on)} ${dayOf(d.on).year}', 'la date ${d.label}', () => _dates.remove(d)),
            OutlinedButton.icon(key: const Key('date-add'), onPressed: _addDate, icon: const Icon(Icons.event_rounded), label: const Text('Noter une date de suivi')),
          ]),
          if (i != null)
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: p.danger),
              onPressed: _busy
                  ? null
                  : () async {
                      if (await confirmAction(context, title: 'Retirer cet équipement ?', body: 'Sa fiche sera effacée. Vos critères et vos plans ne changent pas.', action: 'Retirer') && mounted) await _send({'op': 'removeItem', 'id': i.id});
                    },
              icon: const Icon(Icons.delete_rounded), label: const Text('Retirer cet équipement'),
            ),
        ]),
      ),
    );
  }
}

/// Liste de préparation d'un type de sortie.
class KitScreen extends ConsumerStatefulWidget {
  final String type;
  const KitScreen({super.key, required this.type});
  @override
  ConsumerState<KitScreen> createState() => _KitScreenState();
}

class _KitScreenState extends ConsumerState<KitScreen> {
  bool _busy = false;
  Future<void> _set(Equipment e, List<String>? lines) async {
    if (_busy) return;
    setState(() => _busy = true);
    final error = await saveEquipment(ref, context, e.version, {'op': 'kit', 'type': widget.type, 'lines': lines});
    if (!mounted) return;
    setState(() => _busy = false);
    if (error != null) showMessage(context, error);
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(equipmentProvider);
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Liste à préparer')),
      body: AsyncView<Equipment>(
        value: v,
        onRetry: () => ref.invalidate(equipmentProvider),
        builder: (e) {
          final k = e.kits.where((k) => k.type == widget.type).firstOrNull ?? e.kits.first;
          return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
            Semantics(header: true, child: Text(k.label, style: Theme.of(context).textTheme.headlineSmall)),
            const Text('Les accessoires et le chargeur de l’équipement utilisé s’ajoutent tout seuls dans la sortie.'),
            const SizedBox(height: Space.m),
            for (final l in k.lines)
              Row(children: [
                Expanded(child: Text(l)),
                IconButton(tooltip: 'Retirer : $l', onPressed: _busy ? null : () => _set(e, [for (final x in k.lines) if (x != l) x]), icon: const Icon(Icons.close_rounded)),
              ]),
            const SizedBox(height: Space.s),
            OutlinedButton.icon(
              key: const Key('kit-add'),
              onPressed: _busy
                  ? null
                  : () async {
                      final n = await showAppSheet<String>(context, title: 'Ajouter à la liste', form: true, builder: (_) => const TextSheet(label: 'À emporter ou à vérifier', action: 'Ajouter'));
                      if (n != null && mounted) await _set(e, [...k.lines, n]);
                    },
              icon: const Icon(Icons.add_rounded), label: const Text('Ajouter une ligne'),
            ),
            if (k.custom) TextButton(onPressed: _busy ? null : () => _set(e, null), child: const Text('Revenir à la liste proposée')),
          ]);
        },
      ),
    );
  }
}
