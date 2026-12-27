import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'life_providers.dart';

/// Partage sélectif du planning, abonnement de calendrier, export et import iCalendar.
class ShareScheduleScreen extends ConsumerStatefulWidget {
  const ShareScheduleScreen({super.key});
  @override
  ConsumerState<ShareScheduleScreen> createState() => _ShareScheduleScreenState();
}

class _ShareScheduleScreenState extends ConsumerState<ShareScheduleScreen> {
  final _label = TextEditingController();
  final Set<String> _cats = {'OUTING', 'APPOINTMENT'};
  String _detail = 'busy';
  bool _location = false;
  int _days = 7;
  int _hours = 72;
  bool _busy = false;

  Future<void> _create(String kind) async {
    if (_busy) return;
    if (_cats.isEmpty) return showMessage(context, 'Choisissez au moins une catégorie à partager.');
    setState(() => _busy = true);
    try {
      final s = await ref.read(repositoryProvider).createLifeShare({
        'kind': kind,
        'label': _label.text.trim().isEmpty ? null : _label.text.trim(),
        'categories': _cats.toList(),
        'detail': _detail,
        if (kind == 'SCHEDULE') ...{'includeLocation': _detail == 'titles' && _location, 'days': _days, 'expiresInHours': _hours} else 'expiresInDays': 90,
      });
      ref.invalidate(lifeSharesProvider);
      if (mounted) await showDialog<void>(context: context, builder: (_) => ShareLinkDialog(url: s.url, expiresAt: s.expiresAt, title: kind == 'SCHEDULE' ? 'Lien de partage créé' : 'Adresse d’abonnement créée'));
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    try {
      final ics = await ref.read(repositoryProvider).exportIcs(detail: _detail == 'busy' ? 'busy' : 'titles');
      await SharePlus.instance.share(ShareParams(files: [XFile.fromData(Uint8List.fromList(utf8.encode(ics)), mimeType: 'text/calendar', name: 'unlimited-planning.ics')], fileNameOverrides: ['unlimited-planning.ics']));
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    }
  }

  Future<void> _import() async {
    final files = await FilePicker.pickFiles(dialogTitle: 'Choisir un fichier .ics');
    if (files.isEmpty || !mounted) return;
    final text = utf8.decode(await files.first.readAsBytes(), allowMalformed: true);
    final repo = ref.read(repositoryProvider);
    try {
      final dry = await repo.importIcs(text, dryRun: true);
      if (!mounted) return;
      final toImport = dry['toImport'] as num;
      final notes = [
        '${plural(toImport, 'événement')} à importer.',
        if ((dry['alreadyImported'] as num) > 0) '${plural(dry['alreadyImported'] as num, 'événement déjà importé, ignoré', 'événements déjà importés, ignorés')}.',
        if ((dry['skippedRecurring'] as num) > 0) '${plural(dry['skippedRecurring'] as num, 'événement répété non importé', 'événements répétés non importés')} : à créer comme routine.',
        if ((dry['invalid'] as num) > 0) '${plural(dry['invalid'] as num, 'événement illisible', 'événements illisibles')}.',
      ];
      if (toImport == 0) return showMessage(context, 'Rien à importer. ${notes.skip(1).join(' ')}');
      if (!await confirmAction(context, title: 'Importer ce calendrier ?', body: notes.join('\n'), action: 'Importer', danger: false)) return;
      final r = await repo.importIcs(text, dryRun: false);
      if (mounted) showDone(context, plural(r['toImport'] as num, 'événement importé', 'événements importés'));
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final shares = ref.watch(lifeSharesProvider);
    final p = context.palette;
    final cats = {...eventCategoryLabels}..remove('ROUTINE');
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Partager et synchroniser')),
      body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        const SectionHeader('Partager mon planning'),
        Text('Vous choisissez ce qui est visible. Le lien expire automatiquement et peut être révoqué à tout moment. Révoquer n’efface pas ce qui a déjà été lu ou copié. Notes, aides humaines et détails ne sont jamais partagés.', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.s),
        TextField(controller: _label, decoration: const InputDecoration(labelText: 'Pour qui ?', helperText: 'Facultatif. Exemple : pour maman')),
        const SizedBox(height: Space.s),
        Text('Catégories visibles', style: Theme.of(context).textTheme.titleSmall),
        Wrap(spacing: Space.s, runSpacing: Space.xs, children: [
          for (final e in cats.entries)
            FilterChip(
              label: Text(e.key == 'CARE' ? '${e.value} (sensible)' : e.value),
              selected: _cats.contains(e.key),
              labelStyle: TextStyle(color: _cats.contains(e.key) ? context.palette.onPrimary : context.palette.onSurface),
              onSelected: (on) => setState(() => on ? _cats.add(e.key) : _cats.remove(e.key)),
            ),
        ]),
        RadioGroup<String>(
          groupValue: _detail,
          onChanged: (v) => setState(() => _detail = v ?? 'busy'),
          child: const Column(children: [
            RadioListTile(contentPadding: EdgeInsets.zero, value: 'busy', title: Text('Seulement « occupé »'), subtitle: Text('Les horaires, sans titre')),
            RadioListTile(contentPadding: EdgeInsets.zero, value: 'titles', title: Text('Avec les titres')),
          ]),
        ),
        if (_detail == 'titles')
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _location, onChanged: (v) => setState(() => _location = v), title: const Text('Inclure les lieux')),
        // Champs empilés : lisibles à 200 % et sur écran étroit.
        Column(children: [
          SizedBox(
            child: DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: _days,
              decoration: const InputDecoration(labelText: 'Période'),
              items: const [DropdownMenuItem(value: 1, child: Text('Aujourd’hui')), DropdownMenuItem(value: 7, child: Text('7 jours')), DropdownMenuItem(value: 14, child: Text('14 jours')), DropdownMenuItem(value: 31, child: Text('31 jours'))],
              onChanged: (v) => setState(() => _days = v ?? 7),
            ),
          ),
          const SizedBox(height: Space.s),
          SizedBox(
            child: DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: _hours,
              decoration: const InputDecoration(labelText: 'Expire dans'),
              items: const [DropdownMenuItem(value: 1, child: Text('1 heure')), DropdownMenuItem(value: 24, child: Text('24 heures')), DropdownMenuItem(value: 72, child: Text('3 jours')), DropdownMenuItem(value: 168, child: Text('7 jours')), DropdownMenuItem(value: 720, child: Text('30 jours'))],
              onChanged: (v) => setState(() => _hours = v ?? 72),
            ),
          ),
        ]),
        const SizedBox(height: Space.s),
        FilledButton.icon(icon: const Icon(Icons.link_rounded), label: const Text('Créer le lien de partage'), onPressed: _busy ? null : () => _create('SCHEDULE')),
        MoreContent(about: 'autre calendrier, import, export', children: [
        const SectionHeader('Synchroniser avec un autre calendrier'),
        Text('Abonnement (Google Agenda, Outlook…) : ce service lira les catégories choisies ci-dessus pendant 90 jours, au niveau de détail choisi. Révocable à tout moment.', style: TextStyle(color: p.muted)),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(icon: const Icon(Icons.sync_rounded), label: const Text('Créer une adresse d’abonnement'), onPressed: _busy ? null : () => _create('ICS_FEED')),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(icon: const Icon(Icons.file_download_rounded), label: const Text('Exporter un fichier .ics (31 jours)'), onPressed: _export),
        const SizedBox(height: Space.s),
        OutlinedButton.icon(icon: const Icon(Icons.file_upload_rounded), label: const Text('Importer un fichier .ics'), onPressed: _import),
        ]),
        const SectionHeader('Mes partages'),
        AsyncView<List<ShareInfo>>(
          value: shares,
          skeleton: SkeletonKind.line,
          onRetry: () => ref.invalidate(lifeSharesProvider),
          builder: (items) => Column(children: [
            if (items.isEmpty) Text('Aucun partage.', style: TextStyle(color: p.muted)),
            for (final s in items)
              ShareTile(
                share: s,
                title: s.label ?? (s.kind == 'SCHEDULE' ? 'Planning partagé' : 'Abonnement calendrier'),
                onRevoke: () async {
                  await ref.read(repositoryProvider).revokeLifeShare(s.id);
                  ref.invalidate(lifeSharesProvider);
                  if (context.mounted) await showRevoked(context);
                },
              ),
          ]),
        ),
      ]),
    );
  }
}

/// Limite dite au moment où elle compte : révoquer ferme l'accès au serveur, pas ce qui en est déjà sorti.
const copiesRemain = 'Ce qui a déjà été lu, copié, imprimé ou enregistré reste chez les personnes qui avaient le lien : UNLIMITED ne peut pas l’effacer.';

/// Confirme la révocation et rappelle sa limite. Reste à l'écran jusqu'à ce que la personne ferme.
Future<void> showRevoked(BuildContext context) => showDialog<void>(
      context: context,
      animationStyle: context.motionStyle,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Accès retiré'),
        content: const Text('Le lien ne fonctionne plus.\n\n$copiesRemain'),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Compris'))],
      ),
    );

/// Une ligne de partage (planning, abonnement, Freedom Pass) avec révocation immédiate.
class ShareTile extends StatelessWidget {
  final ShareInfo share;
  final String title;
  /// Un échec est dit clairement : la personne ne doit pas croire son lien coupé alors qu'il marche encore.
  final Future<void> Function() onRevoke;
  const ShareTile({super.key, required this.share, required this.title, required this.onRevoke});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final state = switch (share.state) { 'active' => 'actif', 'revoked' => 'révoqué', _ => 'expiré' };
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: Icon(share.active ? Icons.link_rounded : Icons.link_off_rounded, color: share.active ? p.primary : p.muted),
          title: Text(title),
          subtitle: Text([
            state,
            if (share.active && share.expiresAt != null) 'jusqu’au ${dayLabel(share.expiresAt!)} ${hm(share.expiresAt!)}',
            plural(share.accessCount, 'consultation'),
          ].join(' · ')),
          trailing: share.active
              ? TextButton(
                  onPressed: () async {
                    try {
                      await onRevoke();
                    } catch (e) {
                      if (context.mounted) showMessage(context, 'Le lien fonctionne encore. ${ApiException.from(e).message}');
                    }
                  },
                  child: actionLabel('Révoquer', title),
                )
              : null,
        ),
      ),
    );
  }
}

class ShareLinkDialog extends StatelessWidget {
  final String url;
  final DateTime expiresAt;
  final String title;
  const ShareLinkDialog({super.key, required this.url, required this.expiresAt, required this.title});
  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(8),
              child: Semantics(label: 'QR code du lien', image: true, child: QrImageView(data: url, size: 200, backgroundColor: Colors.white)),
            ),
            const SizedBox(height: Space.s),
            SelectableText(url, style: const TextStyle(fontSize: 12)),
            const SizedBox(height: Space.s),
            Text('Valable jusqu’au ${dayLabel(expiresAt)} à ${hm(expiresAt)}. Ce lien n’est affiché qu’une fois.'),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: url));
              if (context.mounted) showDone(context, 'Lien copié');
            },
            child: const Text('Copier'),
          ),
          TextButton(onPressed: () => SharePlus.instance.share(ShareParams(text: url)), child: const Text('Envoyer')),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Fermer')),
        ],
      );
}
