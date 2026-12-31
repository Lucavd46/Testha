import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/settings/app_settings.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'item_export.dart';
import 'life_event_form.dart';
import 'life_providers.dart';

enum LifeView { day, week, month }

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime _monday(DateTime d) => _day(d).subtract(Duration(days: (d.weekday + 6) % 7));
String isoDate(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';
const _monthNames = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];

/// Freedom Life : planning jour / semaine / mois, conflits, points d'attention, consultation hors ligne.
class LifeScreen extends ConsumerStatefulWidget {
  const LifeScreen({super.key});
  @override
  ConsumerState<LifeScreen> createState() => _LifeScreenState();
}

class _LifeScreenState extends ConsumerState<LifeScreen> {
  // Affichage simplifié : une seule journée à la fois.
  late LifeView _view = ref.read(settingsProvider).simplified ? LifeView.day : LifeView.week;
  DateTime _anchor = _day(DateTime.now());

  @override
  void initState() {
    super.initState();
    // Paquet hors ligne (31 jours) et rappels locaux, sans bloquer l'affichage.
    Future.microtask(() => ref.read(offlineSyncProvider.future).catchError((_) {}));
  }

  Range get _range => switch (_view) {
    LifeView.day => (from: _anchor, to: _anchor.add(const Duration(days: 1))),
    LifeView.week => (from: _monday(_anchor), to: _monday(_anchor).add(const Duration(days: 7))),
    LifeView.month => () {
      final first = DateTime(_anchor.year, _anchor.month);
      final start = _monday(first);
      return (from: start, to: start.add(const Duration(days: 42)));
    }(),
  };

  /// Jours de la semaine affichée, à venir puis déjà passés.
  ({List<DateTime> next, List<DateTime> past}) get _weekDays {
    final today = _day(DateTime.now()), first = _range.from;
    final days = [for (var i = 0; i < 7; i++) DateTime(first.year, first.month, first.day + i)];
    if (!days.any((d) => DateUtils.isSameDay(d, today))) return (next: days, past: const []);
    return (next: [for (final d in days) if (!d.isBefore(today)) d], past: [for (final d in days) if (d.isBefore(today)) d]);
  }

  void _shift(int dir) => setState(() {
    _anchor = switch (_view) {
      LifeView.day => _anchor.add(Duration(days: dir)),
      LifeView.week => _anchor.add(Duration(days: 7 * dir)),
      LifeView.month => DateTime(_anchor.year, _anchor.month + dir),
    };
  });

  String get _title {
    final r = _range;
    return switch (_view) {
      LifeView.day => dayLabel(_anchor),
      LifeView.week => 'Semaine du ${r.from.day}/${r.from.month} au ${r.to.subtract(const Duration(days: 1)).day}/${r.to.subtract(const Duration(days: 1)).month}',
      LifeView.month => '${_monthNames[_anchor.month - 1][0].toUpperCase()}${_monthNames[_anchor.month - 1].substring(1)} ${_anchor.year}',
    };
  }

  void reload() {
    ref.invalidate(agendaProvider(_range));
    ref.invalidate(daySummaryProvider);
    ref.invalidate(homeProvider);
    ref.invalidate(offlineSyncProvider);
    Future.microtask(() => ref.read(offlineSyncProvider.future).catchError((_) {}));
  }

  Future<void> _add() async {
    final ok = await showEventForm(context, day: _anchor);
    if (ok == true) reload();
  }

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(agendaProvider(_range));
    final p = context.palette;
    final simple = context.simplified;
    // Texte agrandi : le nom « Organiser » ne tient plus dans la barre, il passe dans la page.
    final big = MediaQuery.textScalerOf(context).scale(14) >= 18;
    final now = DateUtils.isSameDay(_anchor, DateTime.now());
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Planning'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: reload, icon: const Icon(Icons.refresh_rounded)),
        // Rien hors de l'écran : routines, aides, horaires et partage dans un seul menu, avec leur nom écrit.
        if (!simple && !big) Padding(padding: const EdgeInsets.only(right: Space.s), child: TextButton.icon(onPressed: _organize, icon: const Icon(Icons.tune_rounded), label: const Text('Organiser'))),
      ]),
      // Sous la liste et non par-dessus : le bouton ne cache plus aucun élément.
      bottomNavigationBar: BottomActionBar(children: [PrimaryAction(onPressed: _add, icon: Icons.add_rounded, label: 'Ajouter')]),
      // Un seul défilement : en-tête et contenu défilent ensemble (texte 200 %, petits écrans).
      body: RefreshIndicator(
        onRefresh: () async => reload(),
        child: ListView(
          padding: const EdgeInsets.only(bottom: Space.m),
          children: [
            if (!simple && big) Padding(padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.m, Space.s), child: _organizeButton()),
            if (!simple) _views(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.s),
              child: Row(
                children: [
                  IconButton(tooltip: 'Période précédente', icon: const Icon(Icons.chevron_left_rounded), onPressed: () => _shift(-1)),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(_title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
                    ),
                  ),
                  IconButton(tooltip: 'Période suivante', icon: const Icon(Icons.chevron_right_rounded), onPressed: () => _shift(1)),
                ],
              ),
            ),
            // Seulement quand on s'en est éloigné : inutile de proposer d'aller là où l'on est.
            if (!now) Center(child: TextButton.icon(onPressed: () => setState(() => _anchor = _day(DateTime.now())), icon: const Icon(Icons.today_rounded), label: const Text('Revenir à aujourd’hui'))),
            AsyncView<Agenda>(
              value: data,
              onRetry: reload,
              loadingLabel: 'Chargement du planning',
              builder: (agenda) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.m),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (agenda.cachedAt != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Space.s),
                        child: GlassCard(
                          tint: p.declared.withValues(alpha: 0.10),
                          child: Row(
                            children: [
                              Icon(Icons.cloud_off_rounded, color: p.declared),
                              const SizedBox(width: Space.s),
                              Expanded(
                                child: Semantics(
                                  liveRegion: true,
                                  child: Text('Hors ligne : planning enregistré le ${dayLabel(agenda.cachedAt!)} à ${hm(agenda.cachedAt!)}. Les modifications reprendront avec le réseau.'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (_view == LifeView.day) ...[if (!simple) DaySummaryCard(date: isoDate(_anchor)), ..._problems(context, agenda), _DayList(day: _anchor, agenda: agenda, onChanged: reload, showEmpty: true)],
                    if (_view == LifeView.week) ...[
                      ..._problems(context, agenda),
                      for (final d in _weekDays.next) _DayList(day: d, agenda: agenda, onChanged: reload, header: true),
                      // Semaine en cours : aujourd'hui d'abord, les jours déjà passés restent lisibles dessous.
                      if (_weekDays.past.isNotEmpty) ...[
                        const SizedBox(height: Space.l),
                        const Divider(),
                        Padding(
                          padding: const EdgeInsets.only(left: 4, top: Space.s),
                          child: Text('Plus tôt cette semaine', style: TextStyle(color: p.muted, fontWeight: FontWeight.w600)),
                        ),
                        for (final d in _weekDays.past) _DayList(day: d, agenda: agenda, onChanged: reload, header: true),
                      ],
                    ],
                    if (_view == LifeView.month) ...[
                      _MonthGrid(
                        anchor: _anchor,
                        from: _range.from,
                        agenda: agenda,
                        onPick: (d) => setState(() {
                          _anchor = d;
                          _view = LifeView.day;
                        }),
                      ),
                      ..._problems(context, agenda),
                    ],
                  ],
                ),
              ),
            ),
            if (simple)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.m),
                child: MoreContent(about: 'semaine, mois, routines, aides', children: [
                  _views(),
                  const SizedBox(height: Space.s),
                  _organizeButton(),
                ]),
              ),
          ],
        ),
      ),
    );
  }

  Widget _views() => Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, Space.xs, Space.m, Space.xs),
        child: SegmentChoice<LifeView>(
          options: const [(LifeView.day, 'Jour'), (LifeView.week, 'Semaine'), (LifeView.month, 'Mois')],
          selected: _view,
          onChanged: (v) => setState(() => _view = v),
        ),
      );

  Widget _organizeButton() => OutlinedButton.icon(onPressed: _organize, icon: const Icon(Icons.tune_rounded), label: const Text('Organiser'));

  Future<void> _organize() async {
    final a = await showActionSheet<String>(context, title: 'Organiser', actions: const [
      (Icons.repeat_rounded, 'Routines', 'Ce qui revient : soins, passages d’aide, habitudes', 'routines'),
      (Icons.volunteer_activism_rounded, 'Aide humaine', 'Prévoir une aide, demander à quelqu’un, voir ce qui reste à couvrir', 'help'),
      (Icons.handshake_rounded, 'Aides', 'Les personnes qui vous accompagnent et leurs disponibilités', 'helpers'),
      (Icons.notifications_rounded, 'Horaires et rappels', 'Vos heures, vos pauses, vos alertes', 'settings'),
      (Icons.ios_share_rounded, 'Partager et synchroniser', 'Un lien choisi par vous, ou un autre calendrier', 'share'),
    ]);
    if (a == null || !mounted) return;
    await context.push('/life/$a');
    reload();
  }

  List<Widget> _problems(BuildContext context, Agenda a) {
    final p = context.palette;
    if (a.conflicts.isEmpty && a.issues.isEmpty) return const [];
    return [
      if (a.conflicts.isNotEmpty) SectionHeader(plural(a.conflicts.length, 'conflit détecté', 'conflits détectés')),
      for (final c in a.conflicts)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: GlassCard(
            tint: p.declared.withValues(alpha: 0.10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      c.kind == 'prep'
                          ? Icons.hourglass_bottom_rounded
                          : c.kind == 'helper_double_booked'
                          ? Icons.people_alt_rounded
                          : Icons.warning_amber_rounded,
                      color: p.declared,
                    ),
                    const SizedBox(width: Space.s),
                    Expanded(child: Text('${c.aTitle} / ${c.bTitle}', style: Theme.of(context).textTheme.titleSmall)),
                  ],
                ),
                const SizedBox(height: 4),
                Text(c.message),
                if (c.resolution != null)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.s),
                    child: FilledButton.tonal(
                      onPressed: () async {
                        try {
                          await ref.read(repositoryProvider).resolveConflict(c.resolution!);
                          reload();
                          if (context.mounted) showDone(context, '« ${c.resolution!.title} » déplacé à ${hm(c.resolution!.startAt)}');
                        } catch (e) {
                          if (context.mounted) showMessage(context, ApiException.from(e).message);
                        }
                      },
                      child: Text('Appliquer (${hm(c.resolution!.startAt)})', semanticsLabel: 'Appliquer : déplacer « ${c.resolution!.title} » à ${hm(c.resolution!.startAt)}'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      if (a.issues.isNotEmpty) SectionHeader(plural(a.issues.length, 'point d’attention', 'points d’attention')),
      for (final i in a.issues)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: GlassCard(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(i.kind.startsWith('help') ? Icons.person_off_rounded : Icons.schedule_rounded, color: p.muted),
                const SizedBox(width: Space.s),
                Expanded(child: Text(i.message)),
              ],
            ),
          ),
        ),
    ];
  }
}

/// Résumé intelligent de la journée (calculé par le serveur, repli hors ligne).
class DaySummaryCard extends ConsumerWidget {
  final String? date;
  final bool compact;
  final VoidCallback? onTap;
  const DaySummaryCard({super.key, this.date, this.compact = false, this.onTap});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(daySummaryProvider(date));
    final p = context.palette;
    return s.when(
      skipLoadingOnRefresh: true,
      loading: () => const SizedBox(height: 4, child: LinearProgressIndicator()),
      error: (e, _) => const SizedBox.shrink(),
      data: (d) => GlassCard(
        onTap: onTap,
        tint: p.primary.withValues(alpha: 0.07),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.wb_sunny_rounded, color: p.primary),
                const SizedBox(width: Space.s),
                Expanded(
                  child: Semantics(header: true, child: Text('Résumé de la journée', style: Theme.of(context).textTheme.titleMedium)),
                ),
                if (d.cachedAt != null) Icon(Icons.cloud_off_rounded, size: 18, color: p.muted, semanticLabel: 'Résumé hors ligne'),
              ],
            ),
            const SizedBox(height: Space.xs),
            for (final l in compact ? d.lines.take(3) : d.lines) Padding(padding: const EdgeInsets.only(top: 2), child: Text(accord(l))),
          ],
        ),
      ),
    );
  }
}

class _DayList extends ConsumerWidget {
  final DateTime day;
  final Agenda agenda;
  final VoidCallback onChanged;
  final bool header;
  final bool showEmpty;
  const _DayList({required this.day, required this.agenda, required this.onChanged, this.header = false, this.showEmpty = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final items = agenda.on(day);
    final isToday = DateUtils.isSameDay(day, DateTime.now());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header) SectionHeader('${dayLabel(day)}${isToday ? ' · aujourd’hui' : ''}'),
        if (!header) const SizedBox(height: Space.m),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(showEmpty ? 'Rien de prévu ce jour-là.' : 'Libre', style: TextStyle(color: p.muted)),
          )
        else
          GlassCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [for (final e in items) _ItemTile(item: e, onChanged: onChanged)],
            ),
          ),
      ],
    );
  }
}

class _ItemTile extends ConsumerWidget {
  final AgendaItem item;
  final VoidCallback onChanged;
  const _ItemTile({required this.item, required this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final e = item;
    if (e.isPrep) {
      return ListTile(
        dense: true,
        leading: Icon(Icons.hourglass_top_rounded, color: p.muted),
        title: Text(e.title, style: TextStyle(color: p.muted)),
        subtitle: Text('${hm(e.startAt)}–${hm(e.endAt)} · temps de préparation'),
      );
    }
    final tags = <String>[
      '${hm(e.startAt)}–${hm(e.endAt)}',
      eventCategoryLabels[e.category] ?? e.category,
      if (e.prescribed) 'soin prescrit',
      if (e.isFixed && !e.prescribed && e.kind != 'help') 'non déplaçable',
      if (e.kind == 'occurrence') e.moved ? 'routine (déplacée)' : 'routine',
      if (e.kind == 'profile_routine') 'routine du profil',
      if (e.toCover != null) 'à couvrir : ${e.toCover == 'PENDING' ? 'réponse attendue' : e.toCover == 'PROPOSED' ? 'autre horaire proposé' : 'personne pour le moment'}',
      if (e.helperName != null) 'avec ${e.helperName}',
      if (e.reminderMinutes.isNotEmpty) 'rappel',
      if (e.location != null) e.location!,
    ];
    return ListTile(
      leading: Icon(e.toCover != null ? Icons.person_search_rounded : e.prescribed ? Icons.medical_services_rounded : eventCategoryIcons[e.category] ?? Icons.event_rounded, color: e.toCover != null ? p.declared : e.isFixed ? p.accent : p.primary),
      title: Text(e.title),
      // Le jour est écrit dans l'en-tête de la liste ; à l'oreille, chaque ligne doit le dire aussi.
      subtitle: Text.rich(TextSpan(children: [TextSpan(text: tags.first, style: TextStyle(color: p.onSurface, fontWeight: FontWeight.w700)), TextSpan(text: '\n${tags.skip(1).join(' · ')}')]), semanticsLabel: '${dayLabel(e.startAt)}, ${tags.join(', ')}'),
      onTap: () => _open(context, ref),
    );
  }

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    if (item.kind == 'profile_routine') {
      context.push('/profile/needs');
      return;
    }
    if (item.kind == 'help') {
      await context.push('/life/help/${item.needId}');
      onChanged();
      return;
    }
    if (item.kind == 'occurrence') {
      final action = await showActionSheet<String>(context, title: item.title, actions: const [
        (Icons.event_busy_rounded, 'Pas cette fois', 'Annule seulement ce jour-là', 'skip'),
        (Icons.edit_rounded, 'Modifier la routine', null, 'edit'),
        (Icons.event_available_rounded, 'Copier dans un autre agenda', 'Ce jour-là seulement', 'export'),
      ]);
      if (!context.mounted || action == null) return;
      if (action == 'export') return showItemExport(context, id: item.id, startAt: item.startAt);
      if (action == 'edit') {
        await context.push('/life/routines');
        onChanged();
        return;
      }
      final repo = ref.read(repositoryProvider);
      try {
        await repo.skipOccurrence(item.routineId!, item.occurrenceDate!);
      } catch (e) {
        final err = ApiException.from(e);
        if (err.code == 'prescribed_confirmation_required' && context.mounted && await confirmPrescribed(context, err.message)) {
          await repo.skipOccurrence(item.routineId!, item.occurrenceDate!, confirmPrescribed: true);
        } else if (context.mounted) {
          if (err.code != 'prescribed_confirmation_required') showMessage(context, err.message);
          return;
        }
      }
      onChanged();
      if (context.mounted) showDone(context, 'Annulé pour ce jour seulement');
      return;
    }
    final ok = await showEventForm(context, day: item.startAt, existing: item);
    if (ok == true) onChanged();
  }
}

/// Confirmation explicite avant de changer un soin prescrit.
Future<bool> confirmPrescribed(BuildContext context, String message) => confirmAction(context, title: 'Soin prescrit', body: message, action: 'Je confirme', danger: false);

class _MonthGrid extends StatelessWidget {
  final DateTime anchor;
  final DateTime from;
  final Agenda agenda;
  final ValueChanged<DateTime> onPick;
  const _MonthGrid({required this.anchor, required this.from, required this.agenda, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    const heads = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];
    const headNames = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
    return Column(
      children: [
        const SizedBox(height: Space.s),
        Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Semantics(
                  label: headNames[i],
                  excludeSemantics: true,
                  child: Text(
                    heads[i],
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.muted, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
          ],
        ),
        for (var w = 0; w < 6; w++)
          Row(
            children: [
              for (var d = 0; d < 7; d++)
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final day = from.add(Duration(days: w * 7 + d));
                      final items = agenda.on(day).where((i) => !i.isPrep).toList();
                      final inMonth = day.month == anchor.month;
                      final today = DateUtils.isSameDay(day, DateTime.now());
                      final care = items.where((i) => i.prescribed || i.category == 'CARE').length;
                      // Fusion plutôt qu'exclusion : la case garde son focus pour le clavier et le contacteur.
                      return MergeSemantics(
                        child: Semantics(
                        button: true,
                        label: '${dayLabel(day)}, ${items.isEmpty ? 'rien de prévu' : '${plural(items.length, 'élément')}${care > 0 ? ', dont ${plural(care, 'soin')}' : ''}'}',
                        child: InkWell(
                          onTap: () => onPick(day),
                          borderRadius: BorderRadius.circular(12),
                          child: ExcludeSemantics(child: Container(
                            height: 56,
                            margin: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: today ? Border.all(color: p.primary, width: 2) : null,
                              color: items.isEmpty ? null : p.primary.withValues(alpha: inMonth ? 0.10 : 0.04),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  '${day.day}',
                                  style: TextStyle(fontWeight: FontWeight.w700, color: inMonth ? p.onSurface : p.muted),
                                ),
                                if (items.isNotEmpty)
                                  Text(
                                    '${items.length}',
                                    style: TextStyle(fontSize: 12, color: care > 0 ? p.accent : p.primary, fontWeight: FontWeight.w800),
                                  ),
                              ],
                            ),
                          )),
                        ),
                      ));
                    },
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
