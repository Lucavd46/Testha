import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/accesses.dart';
import '../../core/api/api_client.dart';
import '../../core/api/outing_check.dart' show Json;
import '../../core/api/repository.dart';
import '../../core/api/trips.dart' show dayKey, dayOf, dayTitle;
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../planner/outing_check_screen.dart' show AnswerRow;
import '../profile/needs_consent.dart';
import '../rooms/room_sheets.dart' show TextSheet;

final accessProvider = FutureProvider.autoDispose.family<Accesses, AccessQuery>((ref, q) => ref.watch(repositoryProvider).accesses(q));

(IconData, Color, String) accessLook(String state, Palette p) => switch (state) {
      'ok' => (Icons.check_circle_rounded, p.verified, 'Convient'),
      'no' => (Icons.block_rounded, p.danger, 'Ne convient pas'),
      _ => (Icons.help_rounded, p.unknown, 'À vérifier'),
    };

/// Enregistre un changement. Renvoie le message d'erreur, ou null.
Future<String?> saveAccess(WidgetRef ref, BuildContext context, Accesses a, Json change) async {
  // Les portes notées disent ce dont la personne a besoin : même accord qu'ailleurs.
  try {
    if (!await ensureNeedsConsent(context, ref)) return 'Rien n’est enregistré sans votre accord.';
    await ref.read(repositoryProvider).changeAccess(a.placeId, a.version, change);
    ref.invalidate(accessProvider);
    return null;
  } catch (e) {
    final err = ApiException.from(e);
    if (err.code == 'access_changed' || err.code == 'access_gone') ref.invalidate(accessProvider);
    return err.message;
  }
}

/// Quelle porte prendre, à l'aller puis au retour. Tout se lit sans carte.
class AccessScreen extends ConsumerStatefulWidget {
  final String placeId;
  final String? planId;
  const AccessScreen({super.key, required this.placeId, this.planId});
  @override
  ConsumerState<AccessScreen> createState() => _AccessScreenState();
}

class _AccessScreenState extends ConsumerState<AccessScreen> {
  String? _date, _out, _back;
  bool _busy = false;
  AccessQuery get _q => (placeId: widget.placeId, planId: widget.planId, date: _date, out: _out, back: _back);

  Future<void> _do(Accesses a, Json change) async {
    if (_busy) return;
    setState(() => _busy = true);
    final error = await saveAccess(ref, context, a, change);
    if (!mounted) return;
    setState(() => _busy = false);
    if (error != null) showMessage(context, error);
  }

  Future<void> _day(Accesses a) async {
    final now = DateTime.now(), first = now.subtract(const Duration(days: 1)), wish = dayOf(a.date);
    final d = await showDatePicker(context: context, initialDate: wish.isBefore(first) ? now : wish, firstDate: first, lastDate: now.add(const Duration(days: 730)), helpText: 'Jour de la sortie');
    if (d != null && mounted) {
      setState(() {
        _date = dayKey(d);
        _out ??= a.outTime;
        _back ??= a.backTime;
      });
    }
  }

  Future<void> _time(Accesses a, {required bool back}) async {
    final p = (back ? a.backTime : a.outTime).split(':').map(int.parse).toList();
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: p[0], minute: p[1]), helpText: back ? 'Heure de départ du lieu' : 'Heure d’arrivée');
    if (t == null || !mounted) return;
    final v = '${'${t.hour}'.padLeft(2, '0')}:${'${t.minute}'.padLeft(2, '0')}';
    setState(() => back ? _back = v : _out = v);
  }

  Future<void> _addStop(Accesses a) async {
    final n = await showAppSheet<String>(context, title: 'Ajouter un arrêt', form: true, builder: (_) => const TextSheet(label: 'Nom de l’arrêt et sens', action: 'Ajouter', max: 80, help: 'Ou un parking, une dépose taxi : l’endroit d’où vous partez à pied ou en fauteuil.'));
    if (n != null && mounted) await _do(a, {'op': 'addStop', 'label': n});
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(accessProvider(_q));
    final a = v.value;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Quelle porte prendre')),
      bottomNavigationBar: a == null ? null : BottomActionBar(children: [PrimaryAction(key: const Key('door-add'), label: 'Ajouter une porte', icon: Icons.add_rounded, onPressed: _busy ? null : () => context.push('/accesses/${a.placeId}/door'))]),
      body: AsyncView<Accesses>(value: v, onRetry: () => ref.invalidate(accessProvider(_q)), builder: _body),
    );
  }

  Widget _body(Accesses a) {
    final p = context.palette;
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      Semantics(header: true, child: Text(a.placeName, style: Theme.of(context).textTheme.headlineSmall)),
      if (a.isDemo) const Padding(padding: EdgeInsets.only(top: Space.xs), child: Align(alignment: Alignment.centerLeft, child: DemoBadge())),
      const SizedBox(height: Space.m),
      _RouteCard(a.out, key: const Key('route-out')),
      const SizedBox(height: Space.s),
      _RouteCard(a.back, key: const Key('route-back')),
      const SizedBox(height: Space.s),
      GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AnswerRow(key: const Key('access-date'), icon: Icons.event_rounded, label: 'Jour', value: dayTitle(a.date), onTap: () => _day(a)),
          AnswerRow(key: const Key('access-out'), icon: Icons.login_rounded, label: 'J’arrive à', value: a.outTime.replaceAll(':', ' h '), onTap: () => _time(a, back: false)),
          AnswerRow(key: const Key('access-back'), icon: Icons.logout_rounded, label: 'Je repars à', value: a.backTime.replaceAll(':', ' h '), onTap: () => _time(a, back: true)),
        ]),
      ),
      const SectionHeader('Portes'),
      if (a.doors.isEmpty) const Text('Aucune porte notée. Commencez par celle que vous utilisez, ou demandez au lieu.'),
      for (final d in a.doors)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: GlassCard(
            key: Key('door-${d.id}'),
            onTap: () => context.push('/accesses/${a.placeId}/door?id=${Uri.encodeQueryComponent(d.id)}'),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(d.label, style: Theme.of(context).textTheme.titleMedium),
                  _Verdict('Aller', d.outState),
                  _Verdict('Retour', d.backState),
                  Text('${d.sourceText}, le ${d.onText}', style: TextStyle(color: p.muted)),
                ]),
              ),
              const Icon(Icons.chevron_right_rounded),
            ]),
          ),
        ),
      const SectionHeader('Arrêts et points de départ'),
      for (final s in a.stops)
        Row(children: [
          Icon(Icons.directions_bus_rounded, color: p.primary),
          const SizedBox(width: Space.m),
          Expanded(child: Text(s.label)),
          if (!s.readOnly)
            IconButton(
              tooltip: 'Retirer l’arrêt ${s.label}', icon: const Icon(Icons.delete_rounded),
              onPressed: _busy
                  ? null
                  : () async {
                      if (await confirmAction(context, title: 'Retirer cet arrêt ?', body: 'Les chemins notés depuis « ${s.label} » seront effacés.', action: 'Retirer') && mounted) await _do(a, {'op': 'removeStop', 'stopId': s.id});
                    },
            ),
        ]),
      OutlinedButton.icon(key: const Key('stop-add'), onPressed: _busy ? null : () => _addStop(a), icon: const Icon(Icons.add_location_alt_rounded), label: const Text('Ajouter un arrêt')),
      if (a.message != null) ...[
        const SectionHeader('Ce qui manque'),
        SelectableText(a.message!),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(
          key: const Key('access-copy'),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: a.message!));
            if (mounted) showMessage(context, 'Texte copié. Rien n’a été envoyé.');
          },
          icon: const Icon(Icons.copy_rounded), label: const Text('Copier ces questions'),
        ),
        if (a.phone != null) ...[
          const SizedBox(height: Space.s),
          OutlinedButton.icon(onPressed: () => launchUrl(Uri(scheme: 'tel', path: a.phone!.replaceAll(RegExp(r'[^+\d]'), ''))), icon: const Icon(Icons.phone_rounded), label: const Text('Appeler le lieu')),
        ],
      ],
      const SizedBox(height: Space.m),
      Text(a.note, style: TextStyle(color: p.muted)),
    ]);
  }
}

class _Verdict extends StatelessWidget {
  final String way, state;
  const _Verdict(this.way, this.state);
  @override
  Widget build(BuildContext context) {
    final (icon, color, word) = accessLook(state, context.palette);
    return Row(children: [Icon(icon, size: 20, color: color), const SizedBox(width: Space.s), Expanded(child: Text('$way : ${word.toLowerCase()}', style: TextStyle(color: color, fontWeight: FontWeight.w700)))]);
  }
}

/// Une suite de consignes numérotées, puis les autres portes avec leur raison.
class _RouteCard extends StatelessWidget {
  final DoorRoute r;
  const _RouteCard(this.r, {super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (icon, color, _) = accessLook(r.state, p);
    final others = r.options.where((o) => o != r.best && !(r.best != null && o.doorId == r.best!.doorId)).toList();
    return GlassCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        MergeSemantics(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: color, size: 28),
            const SizedBox(width: Space.s),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(r.title, style: Theme.of(context).textTheme.titleMedium), Text(r.text)])),
          ]),
        ),
        if (r.best != null) PathLines(r.best!.lines),
        if (others.isNotEmpty)
          MoreContent(always: true, about: '${r.way == 'out' ? 'aller' : 'retour'}, ${r.best == null ? 'porte par porte' : 'autres portes'}', children: [
            for (final o in others)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.m),
                child: MergeSemantics(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _Verdict(o.door, o.state),
                    for (final x in o.reasons) Text('• $x'),
                  ]),
                ),
              ),
          ]),
      ]),
    );
  }
}

class PathLines extends StatelessWidget {
  final List<PathLine> lines;
  const PathLines(this.lines, {super.key});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: Space.s),
        for (final (i, l) in lines.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: MergeSemantics(
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${i + 1}. ', style: const TextStyle(fontWeight: FontWeight.w700)),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${l.text}${l.minutes == null ? '' : ', ${l.minutes} min'}'),
                    if (l.landmark != null) Text(l.kind == 'door' ? l.landmark! : 'Repère : ${l.landmark}', style: TextStyle(color: context.palette.muted)),
                  ]),
                ),
              ]),
            ),
          ),
      ]);
}
