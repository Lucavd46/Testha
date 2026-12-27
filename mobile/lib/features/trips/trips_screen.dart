import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/api/trips.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../planner/outing_check_screen.dart' show AnswerRow;
import '../together/chat_pane.dart' show newTogetherClientId;
import 'trip_change.dart';

/// Voyages de plusieurs jours.
class TripsScreen extends ConsumerWidget {
  const TripsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = dayKey(DateTime.now());
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Mes voyages')),
      bottomNavigationBar: BottomActionBar(children: [PrimaryAction(key: const Key('trip-new'), label: 'Préparer un voyage', icon: Icons.add_rounded, onPressed: () => context.push('/trips/new'))]),
      body: AsyncView<List<TripBrief>>(
        value: ref.watch(tripsProvider),
        onRetry: () => ref.invalidate(tripsProvider),
        builder: (items) {
          final next = items.where((t) => t.endsOn.compareTo(today) >= 0).toList().reversed.toList();
          final past = items.where((t) => t.endsOn.compareTo(today) < 0).toList();
          Widget card(TripBrief t) => Padding(
                padding: const EdgeInsets.only(bottom: Space.s),
                child: GlassCard(
                  key: Key('trip-${t.id}'),
                  onTap: () => context.push('/trips/${t.id}'),
                  child: Row(children: [
                    Icon(Icons.luggage_rounded, color: context.palette.primary, size: 28),
                    const SizedBox(width: Space.m),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(t.title, style: Theme.of(context).textTheme.titleMedium), Text(spanDays(t.startsOn, t.endsOn), style: TextStyle(color: context.palette.muted))])),
                    const Icon(Icons.chevron_right_rounded),
                  ]),
                ),
              );
          if (items.isEmpty) {
            return ListView(padding: const EdgeInsets.all(Space.m), children: const [
              EmptyState(icon: Icons.luggage_rounded, title: 'Aucun voyage pour l’instant', body: 'Réunissez trajets, nuits et sorties de plusieurs jours. UNLIMITED signale ce qui ne s’enchaîne pas. Rien n’est réservé.'),
            ]);
          }
          return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
            for (final t in next) card(t),
            if (past.isNotEmpty) ...[const SectionHeader('Terminés'), for (final t in past) card(t)],
          ]);
        },
      ),
    );
  }
}

/// Un nom et deux dates suffisent pour commencer.
class NewTripScreen extends ConsumerStatefulWidget {
  final String? planId, title, startsOn, endsOn;
  const NewTripScreen({super.key, this.planId, this.title, this.startsOn, this.endsOn});
  @override
  ConsumerState<NewTripScreen> createState() => _NewTripScreenState();
}

class _NewTripScreenState extends ConsumerState<NewTripScreen> {
  // Le même identifiant à chaque essai : un double appui ne crée pas deux voyages.
  final _clientId = newTogetherClientId();
  late final _title = TextEditingController(text: widget.title);
  late String? _from = widget.startsOn, _to = widget.endsOn;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _pick({required bool end}) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final first = end && _from != null ? dayOf(_from!) : today;
    final last = end && _from != null ? dayOf(nextDay(_from!, 20)) : today.add(const Duration(days: 730));
    final wish = dayOf((end ? _to ?? _from : _from) ?? dayKey(today));
    final d = await showDatePicker(context: context, initialDate: wish.isBefore(first) ? first : wish.isAfter(last) ? last : wish, firstDate: first, lastDate: last, helpText: end ? 'Dernier jour' : 'Premier jour');
    if (d == null || !mounted) return;
    setState(() {
      if (end) {
        _to = dayKey(d);
      } else {
        _from = dayKey(d);
        // Un retour avant le départ, ou trop loin, n'a plus de sens.
        if (_to != null && (_to!.compareTo(_from!) < 0 || _to!.compareTo(nextDay(_from!, 20)) > 0)) _to = null;
      }
    });
  }

  Future<void> _create() async {
    if (_title.text.trim().isEmpty) return setState(() => _error = 'Donnez un nom à ce voyage.');
    if (_from == null || _to == null) return setState(() => _error = 'Choisissez le premier et le dernier jour.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final t = await ref.read(repositoryProvider).createTrip({'clientId': _clientId, 'title': _title.text.trim(), 'startsOn': _from, 'endsOn': _to, 'planId': widget.planId});
      if (!mounted) return;
      ref.invalidate(tripsProvider);
      context.pushReplacement('/trips/${t.id}');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = ApiException.from(e).message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const BarTitle('Nouveau voyage')),
        bottomNavigationBar: BottomActionBar(children: [
          if (_error != null) Semantics(liveRegion: true, child: Text(_error!, key: const Key('trip-error'), style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w600))),
          PrimaryAction(key: const Key('trip-create'), label: 'Créer ce voyage', busy: _busy, onPressed: _create),
        ]),
        body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          TextField(key: const Key('trip-title'), controller: _title, maxLength: 120, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Nom', hintText: 'Week-end à Lyon')),
          GlassCard(
            padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              AnswerRow(key: const Key('trip-from'), icon: Icons.flight_takeoff_rounded, label: 'Premier jour', value: _from == null ? 'À choisir' : dayTitle(_from!), onTap: () => _pick(end: false)),
              AnswerRow(key: const Key('trip-to'), icon: Icons.home_rounded, label: 'Dernier jour', value: _to == null ? 'À choisir' : dayTitle(_to!), onTap: () => _pick(end: true)),
            ]),
          ),
          const SizedBox(height: Space.m),
          Text(widget.planId == null ? 'Ensuite, vous ajoutez vos trajets, vos nuits et vos sorties, dans l’ordre que vous voulez.' : 'Votre plan devient la première étape. Le plan d’origine ne change pas.', style: TextStyle(color: context.palette.muted)),
        ]),
      );
}
