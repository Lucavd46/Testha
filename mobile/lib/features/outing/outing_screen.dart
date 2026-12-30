import '../../seuil.dart';
import '../home/return_clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/outing_check.dart' show DoorSegment;
import '../../core/api/outing_session.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../autonomy/autonomy.dart' show VoiceCommandButton, parseOutingCommand;
import '../planner/outing_check_screen.dart' show clock, minutesText, segmentIcon, DoorTimeline;
import 'outing_controller.dart';

String returnLine(DateTime? home, int? margin, DateTime? deadline) => home == null
    ? 'Heure de retour inconnue'
    : 'Chez vous à ${clock(home)}${margin == null ? '' : margin < 0 ? ', ${minutesText(-margin)} après ${deadline == null ? 'votre heure limite' : clock(deadline)}' : ', ${minutesText(margin)} de marge'}';

String stepTime(DoorSegment s) => s.from == null ? 'Horaire inconnu' : s.to == null ? 'Depuis ${clock(s.from!)}' : '${clock(s.from!)} à ${clock(s.to!)}';

/// Lance la sortie du jour, puis ouvre le mode « En sortie ». Rejouable sans créer de doublon.
class StartOutingButton extends ConsumerStatefulWidget {
  final String planId;
  final String label;
  const StartOutingButton({super.key, required this.planId, this.label = 'Commencer ma sortie'});
  @override
  ConsumerState<StartOutingButton> createState() => _StartOutingButtonState();
}

class _StartOutingButtonState extends ConsumerState<StartOutingButton> {
  bool _busy = false;
  Future<void> _start() async {
    if (_busy) return;
    setState(() => _busy = true);
    // Gardé en vie pendant la demande : le fournisseur se libère sinon entre les deux écrans.
    final keep = ref.listenManual(outingProvider, (_, _) {});
    try {
      await ref.read(outingProvider.notifier).start(widget.planId);
      if (mounted) await context.push('/outing');
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      keep.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PrimaryAction(key: const Key('start-outing'), icon: Icons.play_arrow_rounded, label: widget.label, busy: _busy, onPressed: _start);
}

/// Carte d'accueil : la sortie en cours, ou celle du jour à lancer.
class OutingHomeCard extends StatelessWidget {
  final ({String planId, String place, bool active}) outing;
  const OutingHomeCard({super.key, required this.outing});
  @override
  Widget build(BuildContext context) => GlassCard(
        tint: context.palette.primary.withValues(alpha: 0.10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text(outing.active ? 'Sortie en cours' : 'C’est aujourd’hui', style: Theme.of(context).textTheme.titleMedium)),
          Text(outing.place),
          const SizedBox(height: Space.s),
          if (outing.active)
            PrimaryAction(key: const Key('resume-outing'), icon: Icons.navigation_rounded, label: 'Reprendre ma sortie', onPressed: () => context.push('/outing'))
          else
            StartOutingButton(planId: outing.planId),
        ]),
      );
}

/// Mode « En sortie » : l'étape actuelle, la suivante, le retour. La personne avance elle-même, sans GPS.
class OutingScreen extends ConsumerStatefulWidget {
  const OutingScreen({super.key});
  @override
  ConsumerState<OutingScreen> createState() => _OutingScreenState();
}

class _OutingScreenState extends ConsumerState<OutingScreen> {
  bool _busy = false;

  Future<void> _do(Future<void> Function(OutingController c) f, [String? done]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f(ref.read(outingProvider.notifier));
      if (mounted && done != null) showMessage(context, done);
    } catch (e) {
      final err = ApiException.from(e);
      if (mounted) showMessage(context, err.message);
      if (err.code == 'outdated' || err.code == 'ended') await ref.read(outingProvider.notifier).reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = ref.watch(outingProvider);
    final s = v.value?.session;
    final live = s != null && s.active && !s.finished;
    final offline = v.value?.cachedAt != null;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('En sortie')),
      body: AsyncView<OutingView>(
        value: v,
        onRetry: () => ref.read(outingProvider.notifier).reload(),
        loadingLabel: 'Chargement de votre sortie',
        builder: (view) => view.session == null || !view.session!.active ? _none(context, view.session) : _body(context, view),
      ),
      bottomNavigationBar: !live || ref.watch(seuilProvider)
          ? null
          : BottomActionBar(children: [
              if (s.current!.way != 'inbound')
                PrimaryAction(key: const Key('go-home'), icon: Icons.home_rounded, label: 'Rentrer maintenant', onPressed: _busy || offline ? null : () => context.push('/outing/problem?now=1')),
              OutlinedButton.icon(key: const Key('problem'), onPressed: _busy || offline ? null : () => context.push('/outing/problem'), icon: const Icon(Icons.alt_route_rounded), label: const Text('J’ai un imprévu')),
            ]),
    );
  }

  Widget _none(BuildContext context, OutingSession? s) => Center(
        child: Padding(
          padding: const EdgeInsets.all(Space.l),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(s == null ? 'Aucune sortie en cours.' : 'Sortie terminée.', style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: Space.s),
            Text(s == null ? 'Le jour venu, ouvrez votre plan validé puis « Commencer ma sortie ».' : 'Les rappels de cette sortie sont annulés.', textAlign: TextAlign.center),
            const SizedBox(height: Space.m),
            if (s != null) ...[FilledButton.icon(key: const Key('outing-review'), onPressed: () => context.push('/plans/${s.planId}/bilan'), icon: const Icon(Icons.rate_review_rounded), label: const Text('Faire le bilan')), const SizedBox(height: Space.s)],
            OutlinedButton(onPressed: () => context.go('/home'), child: const Text('Revenir à l’accueil')),
          ]),
        ),
      );

  Widget _body(BuildContext context, OutingView v) {
    final s = v.session!;
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final cur = s.current;
    final beta = ref.watch(seuilProvider);
    final uncertain = s.home == null || s.marginMinutes == null || v.cachedAt != null;
    final late = s.returnState == 'late';
    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
      Text(s.place, style: t.titleLarge),
      if (v.cachedAt != null)
        Padding(
          padding: const EdgeInsets.only(top: Space.s),
          child: GlassCard(
            key: const Key('outing-offline'),
            tint: p.declared.withValues(alpha: 0.12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Sans réseau', style: t.titleMedium),
              Text('Déroulé reçu le ${DateFormat("d MMMM 'à' HH 'h' mm", 'fr_FR').format(v.cachedAt!)}. Vous pouvez changer d’étape. Aucun nouveau trajet ne peut être calculé ni confirmé.'),
              TextButton.icon(onPressed: () => ref.read(outingProvider.notifier).reload(), icon: const Icon(Icons.refresh_rounded), label: const Text('Réessayer')),
            ]),
          ),
        ),
      const SizedBox(height: Space.s),
      if (beta && cur != null) ...[
        LiveActions(session: s, offline: v.cachedAt != null, busy: _busy),
        const SizedBox(height: Space.m),
      ],
      if (cur == null)
        GlassCard(child: Text('Toutes les étapes sont faites.', style: t.titleLarge))
      else
        GlassCard(
          key: const Key('current-step'),
          tint: p.primary.withValues(alpha: 0.10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
              liveRegion: true,
              child: MergeSemantics(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Maintenant, étape ${s.step + 1} sur ${s.steps.length}', style: TextStyle(color: p.muted, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(segmentIcon(cur.kind), color: p.primary, size: 28),
                    const SizedBox(width: Space.s),
                    Expanded(child: Text(cur.label, style: t.titleLarge)),
                  ]),
                  Text(stepTime(cur), style: t.titleMedium),
                ]),
              ),
            ),
            const SizedBox(height: Space.m),
            PrimaryAction(key: const Key('step-done'), icon: Icons.check_rounded, label: 'Étape faite', busy: _busy, onPressed: () => _do((c) => c.goTo(s.step + 1))),
          ]),
        ),
      if (s.next != null)
        Padding(
          padding: const EdgeInsets.only(top: Space.s),
          child: GlassCard(
            child: MergeSemantics(
              child: Row(children: [
                Icon(segmentIcon(s.next!.kind), color: p.muted),
                const SizedBox(width: Space.s),
                Expanded(child: Text('Ensuite, ${stepTime(s.next!)} : ${s.next!.label}')),
              ]),
            ),
          ),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s),
        child: GlassCard(
          key: const Key('outing-return'),
          child: MergeSemantics(
            child: Row(children: [
              Icon(late ? Icons.warning_rounded : uncertain ? Icons.help_outline_rounded : Icons.home_rounded, color: late ? p.danger : uncertain ? p.unknown : p.verified),
              const SizedBox(width: Space.s),
              Expanded(child: Text(returnLine(s.home, s.marginMinutes, s.deadline), style: TextStyle(fontWeight: FontWeight.w700, color: late ? p.danger : null))),
            ]),
          ),
        ),
      ),
      OutlinedButton.icon(
        onPressed: () => showReturnClock(context, deadline: s.deadline),
        icon: const Icon(Icons.schedule_rounded),
        label: const Text('Calculer mon heure de départ'),
      ),
      OutlinedButton.icon(key: const Key('outing-breakdown'), onPressed: () => context.push('/equipment/breakdown?planId=${s.planId}'), icon: const Icon(Icons.car_crash_rounded), label: const Text('Mon équipement est en panne')),
      const SizedBox(height: Space.s),
      if (s.step > 0) OutlinedButton.icon(key: const Key('step-back'), onPressed: _busy ? null : () => _do((c) => c.goTo(s.step - 1)), icon: const Icon(Icons.undo_rounded), label: const Text('Revenir à l’étape précédente')),
      SwitchListTile(
        key: const Key('outing-reminders'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Me rappeler les départs'),
        subtitle: const Text('Rappels à l’heure prévue, sur ce téléphone. Ils ne signalent ni retard ni panne.'),
        value: s.remindersOn,
        onChanged: _busy || v.cachedAt != null
            ? null
            : (on) => _do((c) async {
                  if (!await c.setReminders(on) && mounted) showMessage(this.context, 'Notifications refusées par le téléphone : aucun rappel ne sera affiché.');
                }),
      ),
      MoreContent(always: true, about: 'toutes les étapes', children: [DoorTimeline.steps(s.steps, current: s.step)]),
      if (s.contacts.isNotEmpty) MoreContent(always: true, about: 'numéros utiles', children: [for (final c in s.contacts) ContactButton(c)]),
      if (s.incidents.isNotEmpty) ...[
        const SectionHeader('Ce que vous avez signalé'),
        for (final i in s.incidents) Text('• ${i.text}${i.at == null ? '' : ', dit à ${clock(i.at!)}'}'),
      ],
      if (s.revisions.isNotEmpty) ...[
        const SectionHeader('Déroulés précédents'),
        for (final r in s.revisions)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: GlassCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(r.reason, style: const TextStyle(fontWeight: FontWeight.w700)), Text(r.problem ?? returnLine(r.home, null, null))])),
                if (r.problem == null)
                  TextButton.icon(key: Key('restore-${r.number}'), onPressed: _busy || v.cachedAt != null ? null : () => _do((c) => c.restore(r.number), 'Ancien déroulé repris, après vérification des horaires publiés'), icon: const Icon(Icons.restore_rounded), label: Text('Reprendre ce déroulé', semanticsLabel: 'Reprendre ce déroulé : ${r.reason}')),
              ]),
            ),
          ),
      ],
      const SizedBox(height: Space.s),
      Text('${s.dataText}${s.dataAt == null ? '' : ', lus le ${DateFormat("d MMMM 'à' HH 'h' mm", 'fr_FR').format(s.dataAt!)}'}. ${s.note}', style: TextStyle(color: p.muted)),
      const SizedBox(height: Space.s),
      TextButton.icon(
        key: const Key('end-outing'),
        onPressed: _busy || v.cachedAt != null
            ? null
            : () async {
                if (cur != null && !await confirmAction(context, title: 'Terminer cette sortie ?', body: 'Les rappels et les déroulés précédents seront effacés. Votre plan reste dans le planning.', action: 'Terminer', danger: false)) return;
                await _do((c) => c.end());
              },
        icon: const Icon(Icons.flag_rounded),
        label: const Text('Terminer la sortie'),
      ),
    ]);
  }
}

class ContactButton extends StatelessWidget {
  final Contact c;
  const ContactButton(this.c, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Space.s),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          OutlinedButton.icon(onPressed: () => launchUrl(Uri(scheme: 'tel', path: c.phone.replaceAll(' ', ''))), icon: const Icon(Icons.phone_rounded), label: Text('${c.name} · ${c.phone}', semanticsLabel: 'Appeler ${c.name}, ${c.phone}')),
          Text('Source : ${c.source}', style: TextStyle(color: context.palette.muted, fontSize: 13)),
        ]),
      );
}

class LiveActions extends StatelessWidget {
  final OutingSession session;
  final bool offline;
  final bool busy;
  const LiveActions({super.key, required this.session, required this.offline, required this.busy});

  Future<void> _contacts(BuildContext context) => showModalBottomSheet<void>(
    context: context, useSafeArea: true, isScrollControlled: true,
    builder: (sheet) => SafeArea(child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(20), children: [
      const SectionHeader('Qui appeler ?'),
      if (session.contacts.isEmpty)
        const Text('Aucun numéro enregistré pour ce trajet. Utilisez les contacts de votre téléphone.'),
      for (final contact in session.contacts) ContactButton(contact),
      TextButton(onPressed: () => Navigator.pop(sheet), child: const Text('Fermer')),
    ])),
  );

  @override
  Widget build(BuildContext context) {
    final s = session;
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final inbound = s.current?.way == 'inbound';
    final leave = s.steps.where((step) => step.way == 'inbound').firstOrNull?.from;
    final limit = inbound ? null : s.exitBy;
    final past = limit != null && limit.isBefore(DateTime.now());
    final time = inbound ? s.home : (limit ?? leave);
    final late = s.returnState == 'late' || (s.marginMinutes ?? 0) < 0;
    final actions = <({String title, IconData icon, VoidCallback? tap})>[
      (title: 'Je suis bloqué', icon: Icons.front_hand_outlined, tap: () => context.push('/say')),
      (title: 'Plan B', icon: Icons.alt_route_rounded, tap: offline || busy ? null : () => context.push('/outing/problem')),
      (title: 'Appeler', icon: Icons.phone_outlined, tap: () => _contacts(context)),
      (title: inbound ? 'Voir le retour' : 'Rentrer maintenant', icon: Icons.home_outlined, tap: inbound
          ? () => showModalBottomSheet<void>(context: context, useSafeArea: true, builder: (_) => SafeArea(child: SingleChildScrollView(
              padding: const EdgeInsets.all(16), child: DoorTimeline.steps(s.steps, current: s.step),
            )))
          : offline || busy ? null : () => context.push('/outing/problem?now=1')),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      MergeSemantics(child: Column(children: [
        Text(inbound ? 'Arrivée estimée' : past ? 'Départ limite dépassé' : limit != null ? 'Départ limite du lieu' : 'Départ du lieu prévu', style: t.titleMedium?.copyWith(color: past ? p.danger : null), textAlign: TextAlign.center),
        Text(time == null ? 'Horaire inconnu' : clock(time), textAlign: TextAlign.center,
          style: t.headlineMedium?.copyWith(fontSize: time == null || MediaQuery.textScalerOf(context).scale(16) > 22 ? 34 : 64)),
        if (time != null) Text(DateFormat('EEEE d MMMM', 'fr_FR').format(time), style: t.bodySmall),
        if (!inbound && limit == null) Text('Départ limite inconnu', style: TextStyle(color: p.declared)),
        if (limit != null && leave != null) Text('Départ prévu à ${clock(leave)}'),
        if (past) Text('Touchez « Plan B » pour chercher un autre retour.', style: TextStyle(color: p.danger, fontWeight: FontWeight.w700)),
        if (late || s.marginMinutes == null || s.home == null || offline)
          Text(offline ? 'Horaires enregistrés, à vérifier' : late ? 'Retour tardif prévu' : 'Marge inconnue', style: TextStyle(color: late ? p.danger : p.unknown))
        else
          Text('Marge estimée · ${minutesText(s.marginMinutes!)}', style: t.titleMedium),
      ])),
      const SizedBox(height: 16),
      LayoutBuilder(builder: (context, box) {
        final single = context.simplified || box.maxWidth < 310 || MediaQuery.textScalerOf(context).scale(16) > 20;
        return Wrap(spacing: 10, runSpacing: 10, children: [
          for (final (i, action) in actions.indexed)
            SizedBox(
              width: single ? box.maxWidth : (box.maxWidth - 10) / 2,
              child: FilledButton(
                key: Key('live-$i'),
                onPressed: action.tap,
                style: FilledButton.styleFrom(
                  minimumSize: Size(0, single ? 80 : 118),
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.all(14),
                  backgroundColor: i == 0 ? p.danger : i == 3 ? p.primary : p.surfaceHigh,
                  foregroundColor: i == 0 ? (context.u.isDark ? Colors.black : Colors.white) : i == 3 ? p.onPrimary : p.onSurface,
                ),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(action.icon, size: 28),
                  const SizedBox(height: 6),
                  Text(action.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
        ]);
      }),
      const SizedBox(height: 8),
      Text('« Je suis bloqué » affiche des phrases d’aide. Aucun appel automatique.', style: t.bodySmall),
      if (offline) const Text('Le calcul d’un autre trajet nécessite une connexion.'),
      const SizedBox(height: 8),
      VoiceCommandButton(
        key: const Key('live-voice'),
        label: 'Dire ce qu’il me faut',
        examples: '« je suis bloqué », « plan B », « appeler » ou « rentrer »',
        onSaid: (said) {
          final i = parseOutingCommand(said);
          if (i == null) return false;
          final tap = actions[i].tap;
          if (tap == null) {
            showMessage(context, '« ${actions[i].title} » demande une connexion. « Je suis bloqué » et « Appeler » restent disponibles.');
          } else {
            tap();
          }
          return true;
        },
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: () => context.push(Uri(path: '/assistant', queryParameters: {'planId': s.planId}).toString()),
        icon: const Icon(Icons.mic_none_rounded), label: const Text('Parler ou écrire à SEUIL'),
      ),
    ]);
  }
}
