import '../../seuil.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'report_screen.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/outing_check.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../profile/account_screens.dart';
import '../../design/widgets/place_visuals.dart';

class PlaceDetailScreen extends ConsumerWidget {
  final String id;
  const PlaceDetailScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(placeDetailProvider(id));
    return Scaffold(
      appBar: AppBar(
        title: const BarTitle('Fiche du lieu'),
        actions: [
          if (detail.hasValue)
            IconButton(
              tooltip: detail.value!.isFavorite ? 'Retirer des favoris' : 'Ajouter aux favoris',
              icon: Icon(detail.value!.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: context.palette.accent),
              onPressed: () async {
                try {
                  await ref.read(repositoryProvider).setFavorite(id, !detail.value!.isFavorite);
                  ref.invalidate(placeDetailProvider(id));
                  ref.invalidate(favoritesProvider);
                  if (context.mounted) showDone(context, detail.value!.isFavorite ? 'Retiré des favoris' : 'Ajouté aux favoris');
                } catch (e) {
                  if (context.mounted) showMessage(context, ApiException.from(e).message);
                }
              },
            ),
        ],
      ),
      bottomNavigationBar: detail.value == null
          ? null
          : BottomActionBar(children: [
              PrimaryAction(
                key: const Key('check-outing'),
                icon: Icons.fact_check_rounded,
                label: 'Vérifier ma sortie',
                onPressed: () => context.push(OutingSubject.route(placeId: detail.value!.summary.id)),
              ),
              if (!ref.watch(seuilProvider)) OutlinedButton.icon(
                icon: const Icon(Icons.auto_awesome_rounded),
                label: const Text('Planifier une sortie ici'),
                onPressed: () => context.push('/planner?q=${Uri.encodeQueryComponent('${categoryLabels[detail.value!.summary.category] ?? 'sortie'} samedi soir')}&placeId=${detail.value!.summary.id}'),
              ),
            ]),
      body: AsyncView<PlaceDetail>(
        value: detail,
        skeleton: SkeletonKind.detail,
        loadingLabel: 'Chargement de la fiche',
        onRetry: () => ref.invalidate(placeDetailProvider(id)),
        builder: (d) => _Body(d: d, refresh: () => ref.invalidate(placeDetailProvider(id))),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  final PlaceDetail d;
  final VoidCallback refresh;
  const _Body({required this.d, required this.refresh});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final s = d.summary;
    final beta = ref.watch(seuilProvider);
    final ordered = beta ? priorityAttributes(d.attributes) : d.attributes;
    return ListView(
      padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl),
      children: [
        if (!beta || (!context.simplified && d.photoUrls.isNotEmpty)) PlaceHero(category: s.category, photoUrl: d.photoUrls.isNotEmpty ? d.photoUrls.first : null, credit: d.photoCredit, height: 210),
        const SizedBox(height: Space.m),
        if (beta) ...[
          ProvenanceBadge(provenance: s.provenance),
          const SizedBox(height: 10),
          Semantics(header: true, child: Text(s.name, style: t.headlineMedium)),
        ] else Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // « container » : le titre reste un en-tête à part, sans avaler la pastille de provenance.
          Expanded(child: Semantics(header: true, container: true, child: Text(s.name, style: t.headlineMedium))),
          const SizedBox(width: Space.s),
          Padding(padding: const EdgeInsets.only(top: 8), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 140), child: ProvenanceBadge(provenance: s.provenance))),
        ]),
        Text('${categoryLabels[s.category] ?? s.category} · ${s.address}', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.m),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (!beta) AccessBadge(level: s.accessLevel),
          if (d.rating != null) Chip(avatar: const Icon(Icons.star_rounded, size: 18), label: Text('${d.rating} · ${d.reviewCount} avis')),
        ]),
        if (s.isDemo) ...[
          const SizedBox(height: Space.s),
          Text('Lieu fictif de démonstration : ces informations ne décrivent aucun lieu réel.', style: TextStyle(color: p.muted, fontStyle: FontStyle.italic)),
        ],
        if (beta) ...[
          const SizedBox(height: Space.m),
          VenueChecks(attributes: ordered, needs: s.needs),
        ],
        if (!beta && s.freedomScore != null) ...[
          const SizedBox(height: Space.m),
          _FreedomScoreCard(score: s.freedomScore!),
        ],
        if (d.description != null) ...[const SizedBox(height: Space.m), Text(d.description!, style: t.bodyLarge)],
        const SizedBox(height: Space.m),
        // Actions rapides : grandes zones tactiles, libellées (jamais une icône seule).
        Wrap(spacing: Space.s, runSpacing: Space.s, children: [
          if (d.phone != null)
            _QuickAction(icon: Icons.call_rounded, label: 'Appeler', onTap: () => launchUrl(Uri(scheme: 'tel', path: d.phone!.replaceAll(' ', '')))),
          _QuickAction(
            icon: Icons.directions_rounded,
            label: 'Itinéraire',
            onTap: () => launchUrl(Uri.parse('geo:${s.latitude},${s.longitude}?q=${s.latitude},${s.longitude}(${Uri.encodeComponent(s.name)})'), mode: LaunchMode.externalApplication),
          ),
          _QuickAction(icon: Icons.door_front_door_rounded, label: 'Quelle porte prendre', onTap: () => context.push('/accesses/${s.id}')),
          if (!beta && s.category == 'HOTEL')
            _QuickAction(
              icon: Icons.bed_rounded,
              label: 'Vérifier une chambre',
              onTap: () => context.push(Uri(path: '/rooms', queryParameters: {'placeId': s.id, 'name': s.name}).toString()),
            ),
          _QuickAction(
            icon: Icons.chat_bubble_rounded,
            label: 'Demander au Copilot',
            onTap: () => context.push('/assistant?q=${Uri.encodeQueryComponent(beta ? 'Quels points vérifier pour ${s.name} ?' : 'Explique le score de ${s.name}')}'),
          ),
          _QuickAction(
            icon: Icons.report_gmailerrorred_rounded,
            label: 'Obstacle aux abords',
            onTap: () => showObstacleSheet(context, lat: s.latitude, lon: s.longitude, placeName: s.name),
          ),
        ]),
        if (d.openReports.isNotEmpty) ...[
          const SectionHeader('Signalements récents'),
          for (final r in d.openReports) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: _ReportCard(r, onDeny: () => _deny(context, ref, r))),
        ],
        if (!beta && s.needs.isNotEmpty) ...[
          const SectionHeader('Pour vous'),
          GlassCard(
            padding: const EdgeInsets.symmetric(vertical: Space.s),
            child: Column(children: [
              for (final n in s.needs)
                ListTile(
                  leading: Icon(
                    switch (n.result) { 'met' => Icons.check_circle_rounded, 'unmet' => Icons.cancel_rounded, _ => Icons.help_rounded },
                    color: switch (n.result) { 'met' => p.verified, 'unmet' => p.danger, _ => p.unknown },
                  ),
                  title: Text(n.label),
                  subtitle: Text(switch (n.result) { 'met' => 'Satisfait', 'unmet' => 'Non satisfait', _ => 'Inconnu : à confirmer' } +
                      (n.status != null ? ' · ${n.status == 'VERIFIED' ? 'vérifié' : 'déclaré'}' : '')),
                ),
            ]),
          ),
        ],
        MoreContent(about: 'tous les détails d’accessibilité', children: [
        SectionHeader('Accessibilité en détail', trailing: TextButton(onPressed: () => _report(context), child: const Text('Signaler'))),
        GlassCard(
          padding: const EdgeInsets.symmetric(vertical: Space.s),
          child: Column(children: [
            for (final a in ordered) _AttributeTile(a: a, placeId: s.id, onChanged: refresh),
          ]),
        ),
        const SectionHeader('D’où viennent ces informations ?'),
        ProvenancePanel(provenance: s.provenance, photoCredit: d.photoCredit),
        if (d.history.isNotEmpty) ...[
          SectionHeader(beta ? 'Modifications récentes (10 maximum)' : 'Historique des modifications'),
          GlassCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final h in d.history)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    '${h.changedAt.day}/${h.changedAt.month}/${h.changedAt.year} · ${d.attributes.where((a) => a.key == h.key).firstOrNull?.label ?? h.key} : '
                    '${h.oldValue == null ? 'ajouté' : '${_v(h.oldValue!)} → ${_v(h.newValue)}'}'
                    '${h.oldValue == null ? ' (${_v(h.newValue)})' : ''} · ${_cause(h.cause)}',
                  ),
                ),
            ]),
          ),
        ],
        ]),
        if (d.upcomingEvents.isNotEmpty) ...[
          const SectionHeader('Événements à venir'),
          for (final e in d.upcomingEvents)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: GlassCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(e['title'] as String, style: t.titleMedium),
                  Text('${dayLabel(DateTime.parse(e['startsAt'] as String).toLocal())} · ${hm(DateTime.parse(e['startsAt'] as String).toLocal())}', style: TextStyle(color: p.muted)),
                  if (e['pmrInfo'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('PMR : ${e['pmrInfo']}')),
                  if (e['organizerContact'] != null) Text('Contact : ${e['organizerContact']}', style: TextStyle(color: p.muted)),
                  TextButton.icon(
                    onPressed: () => context.push(OutingSubject.route(placeId: s.id, eventId: e['id'] as String)),
                    icon: const Icon(Icons.fact_check_rounded),
                    label: Text('Vérifier cette sortie', semanticsLabel: 'Vérifier ma sortie : ${e['title']}'),
                  ),
                ]),
              ),
            ),
        ],
        if (d.phone != null || d.website != null) ...[
          const SectionHeader('Contact'),
          Wrap(spacing: Space.s, runSpacing: Space.s, children: [
            if (d.phone != null)
              OutlinedButton.icon(icon: const Icon(Icons.call_rounded), label: Text(d.phone!), onPressed: () => launchUrl(Uri(scheme: 'tel', path: d.phone!.replaceAll(' ', '')))),
            if (d.website != null)
              OutlinedButton.icon(icon: const Icon(Icons.open_in_new_rounded), label: const Text('Site web'), onPressed: () => launchUrl(Uri.parse(d.website!))),
          ]),
        ],
        SectionHeader('Avis (${d.reviewCount})', trailing: TextButton(onPressed: () => _review(context, ref), child: const Text('Donner mon avis'))),
        if (d.reviews.isEmpty)
          const GlassCard(child: Text('Pas encore d’avis. Soyez la première personne à partager votre expérience.'))
        else
          for (final r in d.reviews)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: GlassCard(
                semanticLabel: 'Avis de ${r.author}, ${r.rating} sur 5${r.accessibilityRating != null ? ', accessibilité ${r.accessibilityRating} sur 5' : ''}. ${r.comment ?? ''}${_textState(r.textStatus, r.textReason) == null ? '' : '. ${_textState(r.textStatus, r.textReason)}'}',
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text(r.mine ? '${r.author} (vous)' : r.author, style: t.titleSmall)),
                    Text('${r.rating}/5', style: const TextStyle(fontWeight: FontWeight.w700)),
                  ]),
                  if (r.accessibilityRating != null) Text('Accessibilité : ${r.accessibilityRating}/5', style: TextStyle(color: p.muted)),
                  if (r.comment != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(r.comment!)),
                  if (_textState(r.textStatus, r.textReason) case final state?) Text(state, style: TextStyle(color: p.muted)),
                ]),
              ),
            ),
      ],
    );
  }

  Future<void> _review(BuildContext context, WidgetRef ref) async {
    final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, showDragHandle: true, builder: (_) => _ReviewSheet(placeId: d.summary.id));
    if (ok == true) refresh();
  }

  Future<void> _report(BuildContext context) => context.push(reportRoute(d.summary.id, d.summary.name));

  Future<void> _deny(BuildContext context, WidgetRef ref, Map<String, dynamic> r) async {
    final denied = r['deniedByMe'] != true;
    try {
      await ref.read(repositoryProvider).denyReport(r['id'] as String, denied: denied);
      if (context.mounted) showDone(context, denied ? 'Merci. Les deux avis sont montrés, à vérifier.' : 'Votre avis est retiré.');
      refresh();
    } catch (e) {
      if (context.mounted) showMessage(context, ApiException.from(e).message);
    }
  }
}

/// État de mon propre texte ; rien pour un texte publié ou celui d'une autre personne.
String? _textState(String? status, String? reason) => switch (status) {
  'PENDING' => 'Votre texte est en attente de relecture. Les autres ne le voient pas encore.',
  'REJECTED' => 'Votre texte n’est pas publié${reason == null ? '' : ' : $reason'}',
  _ => null,
};
String _v(String v) => switch (v) { 'yes' => 'oui', 'no' => 'non', 'partial' => 'partiel', _ => v };
String _cause(String c) => c.startsWith('import:') ? 'import ${c.substring(7) == 'acceslibre' ? 'Acceslibre' : 'OpenStreetMap'}' : c == 'moderation' ? 'contribution modérée' : c;

/// Freedom Score : deux mesures distinctes, jamais fusionnées (compatibilité ≠ fiabilité des données).
class _FreedomScoreCard extends StatelessWidget {
  final FreedomScore score;
  const _FreedomScoreCard({required this.score});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final (Color c, IconData i, String l) = switch (score.compatibility) {
      'compatible' => (p.verified, Icons.check_circle_rounded, 'Compatible'),
      'uncertain' => (p.declared, Icons.pending_rounded, 'À confirmer'),
      'incompatible' => (p.danger, Icons.block_rounded, 'Incompatible'),
      _ => (p.muted, Icons.tune_rounded, 'Besoins non renseignés'),
    };
    return GlassCard(
      semanticLabel: 'Freedom Score. $l${score.compatibilityScore != null ? ', ${score.compatibilityScore} sur 100' : ''}. Confiance dans les données : ${score.confidenceLabel}, ${score.confidence} sur 100. ${accord(score.summary)}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Freedom Score', style: t.titleMedium),
        const SizedBox(height: Space.s),
        // Text.rich + WidgetSpan : retour à la ligne possible (écrans étroits, texte 200 %).
        Text.rich(TextSpan(children: [
          WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(padding: const EdgeInsets.only(right: 6), child: Icon(i, color: c, size: 20))),
          TextSpan(text: score.compatibilityScore != null ? '$l · ${score.compatibilityScore}/100' : l, style: TextStyle(color: c, fontWeight: FontWeight.w800)),
        ])),
        const SizedBox(height: 4),
        Text.rich(TextSpan(children: [
          WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(padding: const EdgeInsets.only(right: 6), child: Icon(Icons.shield_moon_rounded, color: p.primary, size: 20))),
          TextSpan(text: 'Confiance dans les données : ${score.confidenceLabel} · ${score.confidence}/100', style: TextStyle(color: p.primary, fontWeight: FontWeight.w700)),
        ])),
        const SizedBox(height: Space.s),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(value: score.confidence / 100, minHeight: 8, color: p.primary, backgroundColor: p.surfaceHigh),
        ),
        const SizedBox(height: Space.s),
        Text(accord(score.summary), style: TextStyle(color: p.muted)),
      ]),
    );
  }
}

class _AttributeTile extends ConsumerWidget {
  final AccessAttribute a;
  final String placeId;
  final VoidCallback onChanged;
  const _AttributeTile({required this.a, required this.placeId, required this.onChanged});

  String _value() {
    if (a.value == null) return 'Information inconnue';
    return switch (a.value) { 'yes' => 'Oui', 'no' => 'Non', 'partial' => 'Partiel', _ => a.value! };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final beta = ref.watch(seuilProvider);
    final unknown = beta && doubtful(a);
    final sub = beta ? _evidence(a) : [
      if (a.verifiedAt != null) '${unknown ? 'Dernier relevé' : 'Vérifié'} le ${a.verifiedAt!.day}/${a.verifiedAt!.month}/${a.verifiedAt!.year}',
      if (a.unknownReason != null && a.unknownReason != 'information manquante') a.unknownReason!
      else if (a.stale) 'à revérifier',
      if (a.source != null && a.verifiedAt == null) a.source!,
    ].join(' · ');
    return MergeSemantics(
      child: ListTile(
        title: Text(a.label),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(unknown ? 'À confirmer' : _value(), style: TextStyle(color: a.value == null ? p.muted : p.onSurface, fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          InfoStatusChip(status: beta ? a.confidenceAt(DateTime.now()) : a.status),
          if (sub.isNotEmpty) Text(sub, style: TextStyle(color: p.muted, fontSize: 12)),
        ]),
        isThreeLine: true,
        trailing: a.status == 'VERIFIED'
            ? null
            : IconButton(
                tooltip: 'Compléter : ${a.label}',
                icon: const Icon(Icons.edit_note_rounded),
                onPressed: () async {
                  final v = await showDialog<String>(context: context, builder: (_) => _ContributionDialog(attr: a));
                  if (v == null) return;
                  try {
                    final outcome = await ref.read(repositoryProvider).contribute(placeId, a.key, v);
                    if (context.mounted) {
                      showMessage(
                        context,
                        outcome == 'pending_contested'
                            ? 'Merci ! Votre information contredit la fiche : elle passe « à revérifier » en attendant la modération.'
                            : 'Merci ! Votre contribution sera relue par la modération avant d’être affichée.',
                      );
                    }
                    onChanged();
                  } catch (e) {
                    if (context.mounted) showMessage(context, ApiException.from(e).message);
                  }
                },
              ),
      ),
    );
  }
}

class _ContributionDialog extends StatefulWidget {
  final AccessAttribute attr;
  const _ContributionDialog({required this.attr});
  @override
  State<_ContributionDialog> createState() => _ContributionDialogState();
}

class _ContributionDialogState extends State<_ContributionDialog> {
  String? _choice;
  final _text = TextEditingController();
  bool get _numeric => widget.attr.key == 'DOOR_WIDTH_CM' || widget.attr.key == 'STEPS_COUNT';
  bool get _free => widget.attr.key == 'COMPANION_POLICY';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.attr.label),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Votre contribution est relue par la modération, puis affichée comme « déclarée » (jamais « vérifiée »).'),
        const SizedBox(height: Space.m),
        if (_numeric || _free)
          TextField(controller: _text, keyboardType: _numeric ? TextInputType.number : TextInputType.text, decoration: InputDecoration(labelText: _numeric ? 'Valeur' : 'Description'))
        else
          RadioGroup<String>(
            groupValue: _choice,
            onChanged: (v) => setState(() => _choice = v),
            child: const Column(children: [
              RadioListTile(value: 'yes', title: Text('Oui')),
              RadioListTile(value: 'partial', title: Text('Partiellement')),
              RadioListTile(value: 'no', title: Text('Non')),
            ]),
          ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: () {
            final v = (_numeric || _free) ? _text.text.trim() : _choice;
            if (v == null || v.isEmpty) return;
            Navigator.pop(context, v);
          },
          child: const Text('Envoyer'),
        ),
      ],
    );
  }
}

class _ReviewSheet extends ConsumerStatefulWidget {
  final String placeId;
  const _ReviewSheet({required this.placeId});
  @override
  ConsumerState<_ReviewSheet> createState() => _ReviewSheetState();
}

class _ReviewSheetState extends ConsumerState<_ReviewSheet> {
  int _rating = 0;
  int? _access;
  final _comment = TextEditingController();
  bool _busy = false;

  Widget _scale(String label, int? value, ValueChanged<int> onPick) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: Space.s),
        Wrap(spacing: 6, children: [
          for (var i = 1; i <= 5; i++)
            ChoiceChip(label: Text('$i'), tooltip: '$i sur 5', selected: value == i, onSelected: (_) => onPick(i)),
        ]),
      ]);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(Space.m, 0, Space.m, MediaQuery.viewInsetsOf(context).bottom + Space.m),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text('Votre avis', style: Theme.of(context).textTheme.titleLarge)),
          const SizedBox(height: Space.m),
          _scale('Note globale', _rating == 0 ? null : _rating, (v) => setState(() => _rating = v)),
          const SizedBox(height: Space.m),
          _scale('Accessibilité vécue (facultatif)', _access, (v) => setState(() => _access = v)),
          const SizedBox(height: Space.m),
          TextField(controller: _comment, maxLines: 3, maxLength: 1000, decoration: const InputDecoration(labelText: 'Commentaire (facultatif)', helperText: 'Votre nom et vos notes sont visibles tout de suite. Le commentaire, après relecture.', helperMaxLines: 4)),
          FilledButton(
            onPressed: _busy || _rating == 0
                ? null
                : () async {
                    setState(() => _busy = true);
                    try {
                      await ref.read(repositoryProvider).review(widget.placeId,
                          rating: _rating, accessibilityRating: _access, comment: _comment.text.trim().isEmpty ? null : _comment.text.trim());
                      if (context.mounted) Navigator.pop(context, true);
                    } catch (e) {
                      if (context.mounted) showMessage(context, ApiException.from(e).message);
                      if (mounted) setState(() => _busy = false);
                    }
                  },
            child: const Text('Publier'),
          ),
        ]),
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _QuickAction({required this.icon, required this.label, required this.onTap});
  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 52)),
        icon: Icon(icon),
        label: Text(label),
        onPressed: onTap,
      );
}

/// Un témoignage daté, avec sa fin prévue. Jamais présenté comme vérifié.
class _ReportCard extends StatelessWidget {
  final Map<String, dynamic> r;
  final VoidCallback onDeny;
  const _ReportCard(this.r, {required this.onDeny});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final type = reportTypeLabels[r['type']] ?? '${r['type']}';
    final zone = reportZoneLabels[r['zone']];
    final people = r['people'] as int? ?? 1;
    final contested = r['contested'] == true;
    final state = _textState(r['textStatus'] as String?, r['textReason'] as String?);
    return GlassCard(
      tint: p.declared.withValues(alpha: 0.10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        MergeSemantics(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(contested ? Icons.compare_arrows_rounded : Icons.report_rounded, color: p.declared),
            const SizedBox(width: Space.s),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text([type, ?zone].join(', '), style: const TextStyle(fontWeight: FontWeight.w700)),
              if (r['description'] != null) Text('${r['description']}'),
              if (r['observedOn'] != null)
                Text('Vu ${observedLabel(r['observedOn'] as String)}${people > 1 ? ', signalé par $people personnes' : ', par une seule personne'}. Non vérifié.', style: TextStyle(color: p.muted)),
              if (contested) const Text('Une autre personne ne l’a pas vu depuis : à vérifier avant de partir.', style: TextStyle(fontWeight: FontWeight.w600)),
              if (state != null) Text(state),
            ])),
          ]),
        ),
        // Le mien se règle ou se retire dans « Mes signalements ».
        if (r['observedOn'] != null)
          Align(
            alignment: Alignment.centerLeft,
            child: r['mine'] == true
                ? TextButton.icon(onPressed: () => context.push('/together/reports'), icon: const Icon(Icons.edit_note_rounded), label: Text('C’est le mien : régler ou retirer', semanticsLabel: 'C’est le mien, régler ou retirer : $type'))
                : TextButton.icon(key: Key('deny-${r['id']}'), onPressed: onDeny, icon: Icon(r['deniedByMe'] == true ? Icons.undo_rounded : Icons.visibility_off_rounded), label: Text(r['deniedByMe'] == true ? 'Retirer mon avis contraire' : 'Je n’ai pas vu ce problème', semanticsLabel: r['deniedByMe'] == true ? 'Retirer mon avis contraire : $type' : 'Je n’ai pas vu ce problème : $type')),
          ),
      ]),
    );
  }
}

bool doubtful(AccessAttribute a) => a.confidenceAt(DateTime.now()) == 'UNKNOWN';

String _evidence(AccessAttribute a) {
  String day(DateTime d) => '${d.day}/${d.month}/${d.year}';
  final now = DateTime.now();
  return [
    if (a.contested) 'Contesté' else if (a.expiredAt(now)) 'Périmé'
    else if (a.evidenceReason != null) a.evidenceReason!
    else if (doubtful(a)) 'Preuve insuffisante',
    a.source?.trim().isNotEmpty == true ? 'Source · ${a.source}' : 'Source inconnue',
    if (a.verifiedAt != null && a.status == 'VERIFIED') 'Observation du ${day(a.verifiedAt!)}'
    else if (a.collectedAt != null) 'Collecte du ${day(a.collectedAt!)}'
    else 'Information non datée par la source',
    if (a.expiresAt != null) 'Réexamen le ${day(a.expiresAt!)}',
    if (a.confidenceAt(now) == 'CONFIRMED') 'Au moins deux comptes distincts ont donné la même réponse après modération.',
  ].join(' · ');
}

int _rank(AccessAttribute a) {
  if (doubtful(a)) return 1;
  if (a.value == 'no' || a.value == 'partial' || (a.key == 'STEPS_COUNT' && (int.tryParse(a.value ?? '') ?? 0) > 0)) return 0;
  return switch (a.confidenceAt(DateTime.now())) { 'DECLARED' => 2, 'CONFIRMED' => 3, _ => 4 };
}

List<AccessAttribute> priorityAttributes(List<AccessAttribute> items) => [
  for (var level = 0; level <= 4; level++)
    for (final item in items)
      if (_rank(item) == level) item,
];

class VenueChecks extends StatelessWidget {
  final List<AccessAttribute> attributes;
  final List<NeedCheck> needs;
  const VenueChecks({super.key, required this.attributes, required this.needs});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final blockers = needs.where((n) => n.result != 'met' || n.status != 'VERIFIED');
    return GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text('Avant de partir', style: t.titleLarge)),
      for (final n in blockers)
        Padding(padding: const EdgeInsets.only(top: 10), child: Text(
          '${n.label} · ${n.result == 'unmet' ? 'Besoin non satisfait' : n.essential ? 'Indispensable, à vérifier' : 'À confirmer'}',
          style: TextStyle(color: p.danger, fontWeight: FontWeight.bold),
        )),
      if (attributes.isEmpty) const Text('Aucun détail d’accès disponible. Contactez le lieu.'),
      for (final a in attributes.take(4)) _row(context, a),
      if (attributes.isNotEmpty)
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Sources et dates'),
          children: [
            for (final a in attributes)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(a.label),
                subtitle: Text(_evidence(a)),
              ),
          ],
        ),
    ]));
  }

  Widget _row(BuildContext context, AccessAttribute a) {
    final p = context.palette;
    final unknown = doubtful(a);
    final color = unknown ? p.unknown : _rank(a) == 0 ? p.danger : a.status == 'DECLARED' ? p.declared : p.primary;
    final status = switch (a.confidenceAt(DateTime.now())) { 'VERIFIED' => 'Vérifié', 'CONFIRMED' => 'Confirmé', _ => 'Déclaré' };
    final value = switch (a.value) { 'yes' => 'Oui', 'no' => 'Non', 'partial' => 'Partiel', _ => a.value };
    return MergeSemantics(child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ExcludeSemantics(child: Icon(unknown ? Icons.help_outline_rounded : Icons.info_outline, color: color)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(a.label, style: const TextStyle(fontWeight: FontWeight.bold)),
          Text(unknown ? (a.contested ? 'Contesté · à vérifier' : a.expiredAt(DateTime.now()) ? 'Périmé · à vérifier' : 'Inconnu · à vérifier') : '$value · $status', style: TextStyle(color: color)),
        ])),
      ]),
    ));
  }
}
