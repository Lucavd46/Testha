import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'needs_consent.dart';

const obstacleKindLabels = {
  'ELEVATOR_OUT_OF_ORDER': 'Ascenseur en panne',
  'SIDEWALK_BLOCKED': 'Trottoir encombré',
  'WORKS': 'Travaux',
  'MISSING_RAMP': 'Rampe absente',
  'STEP_OR_CURB': 'Marche ou bordure haute',
  'STOP_INACCESSIBLE': 'Arrêt inaccessible',
  'OTHER': 'Autre obstacle',
};

const obstacleStatusLabels = {
  'PENDING': 'En attente de modération',
  'PUBLISHED': 'Publié',
  'REJECTED': 'Refusé',
  'RESOLVED': 'Levé',
};

String stopAccessLabel(String a) => switch (a) {
      'declared_accessible_gtfs' => 'Accessibilité déclarée par le réseau',
      'declared_accessible_osm' => 'Déclaré accessible (OpenStreetMap)',
      'declared_limited_osm' => 'Accessibilité limitée (OpenStreetMap)',
      'declared_not_accessible' => 'Déclaré non accessible',
      _ => 'Accessibilité non renseignée',
    };

/// Recherche d'un arrêt dans les réseaux du serveur (horaires réels publiés).
Future<TransitStop?> pickStop(BuildContext context, WidgetRef ref) => showModalBottomSheet<TransitStop>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _StopPicker(),
    );

class _StopPicker extends ConsumerStatefulWidget {
  const _StopPicker();
  @override
  ConsumerState<_StopPicker> createState() => _StopPickerState();
}

class _StopPickerState extends ConsumerState<_StopPicker> {
  final _q = TextEditingController();
  Timer? _debounce;
  List<TransitStop> _items = [];
  String? _error;
  bool _loading = false;
  /// Dernier nom réellement cherché : sans lui, « aucun arrêt » s'afficherait pendant la frappe.
  String? _searched;

  int _run = 0;

  void _search(String v) {
    _debounce?.cancel();
    // Une réponse lente à une saisie précédente ne remplace jamais la recherche en cours.
    final run = ++_run;
    bool current() => mounted && run == _run;
    if (v.trim().length < 2) {
      setState(() => (_items = [], _searched = null, _loading = false));
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      setState(() => _loading = true);
      try {
        final r = await ref.read(repositoryProvider).searchStops(v.trim());
        if (current()) setState(() => (_items = r, _error = null, _searched = v.trim()));
      } catch (e) {
        if (current()) setState(() => _error = ApiException.from(e).message);
      } finally {
        if (current()) setState(() => _loading = false);
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: EdgeInsets.only(left: Space.m, right: Space.m, bottom: MediaQuery.viewInsetsOf(context).bottom + Space.m),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(header: true, child: Text('Choisir un arrêt', style: Theme.of(context).textTheme.titleLarge)),
          const SizedBox(height: Space.s),
          TextField(
            key: const Key('stop-search'),
            controller: _q,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nom de l’arrêt', prefixIcon: Icon(Icons.search_rounded)),
            onChanged: _search,
          ),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null) Padding(padding: const EdgeInsets.all(Space.s), child: Text(_error!, style: TextStyle(color: p.danger))),
          Expanded(
            child: ListView(children: [
              if (_items.isEmpty && _searched != null && !_loading && _error == null)
                Semantics(
                  liveRegion: true,
                  child: EmptyState(icon: Icons.search_off_rounded, title: 'Aucun arrêt trouvé pour « $_searched »', body: 'Vérifiez l’orthographe, ou essayez avec un seul mot du nom.'),
                ),
              for (final s in _items)
                ListTile(
                  minVerticalPadding: 12,
                  leading: Icon(Icons.directions_bus_rounded, color: p.primary),
                  title: Text(s.name),
                  subtitle: Text([?s.network, stopAccessLabel(s.accessibility)].join(' · ')),
                  onTap: () => Navigator.pop(context, s),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Préférences de déplacement : arrêt de domicile, marche, heure de retour, marge de correspondance.
class MobilityScreen extends ConsumerStatefulWidget {
  const MobilityScreen({super.key});
  @override
  ConsumerState<MobilityScreen> createState() => _MobilityScreenState();
}

class _MobilityScreenState extends ConsumerState<MobilityScreen> {
  Profile? _loaded;
  String? _homeStopId;
  String? _homeStopName;
  double _walk = 10;
  double _buffer = 4;
  String? _returnBy;
  bool _saving = false;
  int _saves = 0;
  Future<List<Map<String, dynamic>>>? _obstacles;

  void _init(Profile p) {
    if (_loaded != null) return;
    _loaded = p;
    _homeStopId = p.homeStopId;
    _walk = p.maxWalkMinutes.toDouble();
    _buffer = p.transferBufferMinutes.toDouble();
    _returnBy = p.returnBy;
  }

  @override
  void initState() {
    super.initState();
    _obstacles = ref.read(repositoryProvider).myObstacles();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final patch = {
        'sensitive': {
          'homeStopId': _homeStopId,
          'maxWalkMinutes': _walk.round(),
          'transferBufferMinutes': _buffer.round(),
          'returnBy': _returnBy,
        },
      };
      if (writesNeeds(patch) && !await ensureNeedsConsent(context, ref)) {
        if (mounted) showMessage(context, 'Rien n’a été enregistré : votre accord est nécessaire pour vos déplacements.');
        return;
      }
      await ref.read(repositoryProvider).updateProfile(patch);
      ref.invalidate(profileProvider);
      ref.invalidate(homeProvider);
      if (!mounted) return;
      setState(() => _saves++);
      showMessage(context, 'Préférences de déplacement enregistrées');
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(profileProvider);
    final home = ref.watch(homeProvider).value;
    final src = ref.watch(moveSourceProvider);
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const Text('Déplacements')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(Space.m),
          child: FilledButton.icon(
            key: const Key('save-mobility'),
            onPressed: _saving || !profile.hasValue ? null : _save,
            icon: const Icon(Icons.check_rounded),
            label: Text(_saving ? 'Enregistrement…' : 'Enregistrer'),
          ),
        ),
      ),
      body: AsyncView<Profile>(
        value: profile,
        onRetry: () => ref.invalidate(profileProvider),
        builder: (pr) {
          _init(pr);
          final stopLabel = _homeStopName ?? (_homeStopId == pr.homeStopId ? home?.homeStopName : null) ?? _homeStopId;
          return UnsavedGuard(key: ValueKey(_saves), value: () => '$_homeStopId|$_walk|$_buffer|$_returnBy', child: ListView(padding: const EdgeInsets.all(Space.m), children: [
            Text('Ces réglages sont privés et chiffrés. Ils servent à calculer vos trajets sur les horaires publiés de votre réseau.', style: TextStyle(color: p.muted)),
            const SectionHeader('Arrêt proche de chez vous'),
            GlassCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                key: const Key('home-stop'),
                minVerticalPadding: 14,
                leading: Icon(Icons.home_rounded, color: p.primary),
                title: Text(stopLabel ?? 'Aucun arrêt choisi'),
                subtitle: const Text('Sert de point de départ et de retour'),
                trailing: _homeStopId == null
                    ? const Icon(Icons.chevron_right_rounded)
                    : IconButton(
                        tooltip: 'Retirer l’arrêt',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => setState(() => (_homeStopId = null, _homeStopName = null)),
                      ),
                onTap: () async {
                  final s = await pickStop(context, ref);
                  if (s != null && mounted) setState(() => (_homeStopId = s.id, _homeStopName = s.name));
                },
              ),
            ),
            const SectionHeader('Marche ou fauteuil'),
            StepperField(label: 'Trajet à pied maximal', value: _walk.round(), min: 2, max: 30, format: (v) => '$v min', onChanged: (v) => setState(() => _walk = v.toDouble())),
            Slider(
              key: const Key('max-walk'),
              value: _walk,
              min: 2,
              max: 30,
              divisions: 28,
              label: '${_walk.round()} min',
              semanticFormatterCallback: (v) => '${v.round()} minutes',
              onChanged: (v) => setState(() => _walk = v),
            ),
            StepperField(label: 'Marge de correspondance', value: _buffer.round(), min: 1, max: 20, format: (v) => '$v min', onChanged: (v) => setState(() => _buffer = v.toDouble())),
            Slider(
              value: _buffer,
              min: 1,
              max: 20,
              divisions: 19,
              label: '${_buffer.round()} min',
              semanticFormatterCallback: (v) => '${v.round()} minutes',
              onChanged: (v) => setState(() => _buffer = v),
            ),
            // Même règle que le serveur (move/service.ts) : 4 min est la valeur d'origine, pas un choix.
            if (_buffer.round() == 4 && pr.mobilityModes.any((m) => m != 'walking'))
              Text('En fauteuil ou avec une aide à la marche, 6 min sont comptées tant que ce réglage reste sur 4 min.', style: TextStyle(color: p.muted)),
            const SectionHeader('Heure limite de retour'),
            GlassCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                key: const Key('return-by'),
                minVerticalPadding: 14,
                leading: Icon(Icons.nightlight_round, color: p.primary),
                title: Text(_returnBy == null ? 'Pas d’heure limite' : 'Être rentré avant $_returnBy'),
                subtitle: const Text('Le planificateur vous prévient si le retour la dépasse'),
                trailing: _returnBy == null
                    ? const Icon(Icons.schedule_rounded)
                    : IconButton(tooltip: 'Retirer l’heure limite', icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _returnBy = null)),
                onTap: () async {
                  final parts = (_returnBy ?? '23:00').split(':');
                  final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1])));
                  if (t != null) setState(() => _returnBy = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
                },
              ),
            ),
            const SectionHeader('Source des horaires'),
            AsyncView<Map<String, dynamic>>(
              value: src,
              onRetry: () => ref.invalidate(moveSourceProvider),
              builder: (m) => _SourceCard(data: m),
            ),
            const SectionHeader('Mes signalements d’obstacles'),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _obstacles,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
                if (snap.hasError) return Text(ApiException.from(snap.error!).message, style: TextStyle(color: p.danger));
                final items = snap.data ?? [];
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (items.isEmpty) Text('Aucun signalement pour l’instant.', style: TextStyle(color: p.muted)),
                  for (final o in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.s),
                      child: GlassCard(
                        padding: EdgeInsets.zero,
                        child: ListTile(
                          title: Text(obstacleKindLabels[o['kind']] ?? '${o['kind']}'),
                          subtitle: Text([
                            obstacleStatusLabels[o['status']] ?? '${o['status']}',
                            if ((o['description'] as String?)?.isNotEmpty ?? false) o['description'] as String,
                          ].join(' · ')),
                          trailing: (o['status'] == 'PENDING' || o['status'] == 'PUBLISHED')
                              ? TextButton(
                                  onPressed: () async {
                                    try {
                                      await ref.read(repositoryProvider).resolveObstacle(o['id'] as String);
                                      if (mounted) setState(() { _obstacles = ref.read(repositoryProvider).myObstacles(); });
                                    } catch (e) {
                                      if (context.mounted) showMessage(context, ApiException.from(e).message);
                                    }
                                  },
                                  child: actionLabel('Levé', obstacleKindLabels[o['kind']] ?? '${o['kind']}'),
                                )
                              : null,
                        ),
                      ),
                    ),
                  OutlinedButton.icon(
                    key: const Key('report-obstacle'),
                    icon: const Icon(Icons.report_gmailerrorred_rounded),
                    label: const Text('Signaler un obstacle'),
                    onPressed: () async {
                      final ok = await showObstacleSheet(context);
                      if (ok == true) setState(() { _obstacles = ref.read(repositoryProvider).myObstacles(); });
                    },
                  ),
                ]);
              },
            ),
          ]));
        },
      ),
    );
  }
}

class _SourceCard extends StatelessWidget {
  final Map<String, dynamic> data;
  const _SourceCard({required this.data});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final networks = ((data['networks'] as List?) ?? [?data['transit']]).cast<Map>();
    final alts = (data['alternatives'] as List? ?? []).cast<Map>();
    String d(String? iso) => iso == null ? '?' : DateFormat('d MMM yyyy', 'fr_FR').format(DateTime.parse(iso));
    return GlassCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (networks.isEmpty)
          Text('Horaires indisponibles sur ce serveur : les durées de trajet restent des estimations forfaitaires.', style: TextStyle(color: p.danger)),
        for (final (i, t) in networks.indexed) ...[
          if (i > 0) const SizedBox(height: Space.m),
          Text('${t['name']} · ${t['agency']}', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: Space.xs),
          Text('Horaires théoriques valables du ${d(t['validFrom'] as String?)} au ${d(t['validTo'] as String?)}. Licence : ${t['licence']}.'),
          const SizedBox(height: Space.xs),
          Text(
            'Accessibilité : ${t['stopsWithDeclaredAccessibility']} arrêts sur ${t['stopsTotal']} ont une information déclarée, '
            '${plural((t['vehiclesWithDeclaredAccessibility'] as num?) ?? 0, 'course déclarée accessible', 'courses déclarées accessibles')}. Un trajet calculé n’est donc pas un trajet dont l’accessibilité est confirmée.',
            style: TextStyle(color: p.muted),
          ),
        ],
        if (alts.isNotEmpty) ...[
          const SizedBox(height: Space.s),
          for (final a in alts)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.phone_rounded, color: p.primary),
              title: Text('${a['name']}'),
              subtitle: Text('${a['phone'] ?? ''} · ${a['details'] ?? ''}'),
              onTap: a['phone'] == null ? null : () => launchUrl(Uri(scheme: 'tel', path: (a['phone'] as String).replaceAll(' ', ''))),
            ),
        ],
      ]),
    );
  }
}

/// Feuille de signalement d'un obstacle sur un arrêt (ou une position connue).
Future<bool?> showObstacleSheet(BuildContext context, {double? lat, double? lon, String? placeName, ({String id, String name})? stop}) => showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ObstacleSheet(lat: lat, lon: lon, placeName: placeName, stop: stop),
    );

class _ObstacleSheet extends ConsumerStatefulWidget {
  final double? lat, lon;
  final String? placeName;
  /// Arrêt déjà connu, d'un trajet terminé par exemple.
  final ({String id, String name})? stop;
  const _ObstacleSheet({this.lat, this.lon, this.placeName, this.stop});
  @override
  ConsumerState<_ObstacleSheet> createState() => _ObstacleSheetState();
}

class _ObstacleSheetState extends ConsumerState<_ObstacleSheet> {
  String _kind = 'ELEVATOR_OUT_OF_ORDER';
  late ({String id, String name})? _stop = widget.stop;
  int _days = 7;
  final _desc = TextEditingController();
  bool _sending = false;

  bool get _hasLocation => _stop != null || (widget.lat != null && widget.lon != null);

  @override
  void dispose() {
    _desc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: EdgeInsets.only(left: Space.m, right: Space.m, bottom: MediaQuery.viewInsetsOf(context).bottom + Space.m),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Semantics(header: true, child: Text('Signaler un obstacle', style: Theme.of(context).textTheme.titleLarge)),
          Text('Visible par les autres après vérification par la modération. Adresses, numéros, heures et phrases sur vos habitudes sont retirés.', style: TextStyle(color: p.muted)),
          const SizedBox(height: Space.m),
          Wrap(spacing: Space.s, runSpacing: Space.s, children: [
            for (final e in obstacleKindLabels.entries)
              ChoiceChip(label: Text(e.value), selected: _kind == e.key, onSelected: (_) => setState(() => _kind = e.key)),
          ]),
          const SizedBox(height: Space.m),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.place_rounded, color: p.primary),
            title: Text(_stop?.name ?? (widget.placeName != null ? 'Près de ${widget.placeName}' : 'Choisir un arrêt')),
            subtitle: Text(_stop == null && widget.placeName != null ? 'Ou choisir un arrêt précis' : 'Arrêt concerné'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () async {
              final s = await pickStop(context, ref);
              if (s != null) setState(() => _stop = (id: s.id, name: s.name));
            },
          ),
          TextField(controller: _desc, maxLength: 500, maxLines: 3, decoration: const InputDecoration(labelText: 'Précisions (facultatif)')),
          StepperField(label: 'Durée prévue', value: _days, min: 1, max: 90, step: 5, format: (v) => plural(v, 'jour'), onChanged: (v) => setState(() => _days = v)),
          Slider(value: _days.toDouble(), min: 1, max: 90, divisions: 89, label: '$_days j', onChanged: (v) => setState(() => _days = v.round())),
          if (!_hasLocation) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: Text('Choisissez d’abord l’arrêt concerné.', style: TextStyle(color: p.muted))),
          FilledButton(
            key: const Key('send-obstacle'),
            onPressed: !_hasLocation || _sending
                ? null
                : () async {
                    setState(() => _sending = true);
                    try {
                      await ref.read(repositoryProvider).reportObstacle({
                        'kind': _kind,
                        if (_desc.text.trim().isNotEmpty) 'description': _desc.text.trim(),
                        if (_stop != null) 'stopId': _stop!.id else ...{'lat': widget.lat, 'lon': widget.lon},
                        'durationDays': _days,
                      });
                      if (context.mounted) {
                        showMessage(context, 'Merci : le signalement sera visible après modération.');
                        Navigator.pop(context, true);
                      }
                    } catch (e) {
                      if (context.mounted) showMessage(context, ApiException.from(e).message);
                    } finally {
                      if (mounted) setState(() => _sending = false);
                    }
                  },
            child: Text(_sending ? 'Envoi…' : 'Envoyer le signalement'),
          ),
        ]),
      ),
    );
  }
}

/// Appareils connectés : révoquer une session ou toutes les autres.
class SessionsScreen extends ConsumerWidget {
  const SessionsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(sessionsProvider);
    final p = context.palette;
    final fmt = DateFormat("d MMM yyyy 'à' HH:mm", 'fr_FR');
    return Scaffold(
      appBar: AppBar(title: const Text('Sessions et appareils')),
      body: AsyncView<List<SessionInfo>>(
        value: sessions,
        onRetry: () => ref.invalidate(sessionsProvider),
        builder: (items) => ListView(padding: const EdgeInsets.all(Space.m), children: [
          Text('Chaque appareil connecté à votre compte apparaît ici. Révoquez ceux que vous ne reconnaissez pas.', style: TextStyle(color: p.muted)),
          const SizedBox(height: Space.m),
          for (final (i, s) in items.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s),
              child: GlassCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  minVerticalPadding: 14,
                  leading: Icon(s.current ? Icons.smartphone_rounded : Icons.devices_other_rounded, color: p.primary),
                  title: Text(s.device),
                  subtitle: Text('${s.current ? 'Cet appareil · ' : ''}Dernière activité le ${fmt.format(s.lastUsedAt.toLocal())}'),
                  trailing: s.current
                      ? null
                      : TextButton(
                          onPressed: () async {
                            try {
                              await ref.read(repositoryProvider).revokeSession(s.id);
                              ref.invalidate(sessionsProvider);
                            } catch (e) {
                              if (context.mounted) showMessage(context, ApiException.from(e).message);
                            }
                          },
                          child: actionLabel('Révoquer', 'appareil ${i + 1}, ${s.device}, activité du ${fmt.format(s.lastUsedAt.toLocal())}'),
                        ),
                ),
              ),
            ),
          if (items.where((s) => !s.current).isNotEmpty) ...[
            const SizedBox(height: Space.m),
            OutlinedButton.icon(
              key: const Key('revoke-others'),
              icon: const Icon(Icons.logout_rounded),
              label: const Text('Déconnecter tous les autres appareils'),
              onPressed: () async {
                try {
                  await ref.read(repositoryProvider).revokeOtherSessions();
                  ref.invalidate(sessionsProvider);
                  if (context.mounted) showMessage(context, 'Les autres appareils ont été déconnectés');
                } catch (e) {
                  if (context.mounted) showMessage(context, ApiException.from(e).message);
                }
              },
            ),
          ],
        ]),
      ),
    );
  }
}

/// Consentements : politique de confidentialité, IA externe, voix.
class ConsentsScreen extends ConsumerStatefulWidget {
  const ConsentsScreen({super.key});
  @override
  ConsumerState<ConsentsScreen> createState() => _ConsentsScreenState();
}

class _ConsentsScreenState extends ConsumerState<ConsentsScreen> {
  bool _busy = false;

  Future<void> _run(Future<bool> Function() action, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (await action() && mounted) showMessage(context, done);
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _give() => _run(() => ensureNeedsConsent(context, ref), 'Accord enregistré');

  Future<void> _withdraw() => _run(() => withdrawNeeds(context, ref), 'Accord retiré et informations effacées');

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(profileProvider);
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const Text('Consentements')),
      body: AsyncView<Profile>(
        value: profile,
        onRetry: () => ref.invalidate(profileProvider),
        builder: (pr) => ListView(padding: const EdgeInsets.all(Space.m), children: [
          GlassCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Vos données', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: Space.xs),
              Text(pr.privacyAcceptedAt == null
                  ? 'Date de lecture non enregistrée.'
                  : 'Texte lu le ${DateFormat('d MMMM yyyy', 'fr_FR').format(pr.privacyAcceptedAt!.toLocal())}${pr.privacyVersion == null ? '' : ', version du ${pr.privacyVersion}'}.'),
              if (pr.ageThreshold != null) Text('Vous avez déclaré avoir au moins ${pr.ageThreshold} ans.'),
              TextButton.icon(onPressed: () => context.push('/your-data'), icon: const Icon(Icons.shield_rounded), label: const Text('Relire « Vos données »')),
            ]),
          ),
          const SizedBox(height: Space.m),
          GlassCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Besoins, soins et démarches', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: Space.xs),
              Text(pr.needsConsent
                  ? 'Accord donné${pr.needsConsentAt == null ? '' : ' le ${DateFormat('d MMMM yyyy', 'fr_FR').format(pr.needsConsentAt!.toLocal())}'}. Il couvre vos besoins, vos moyens et préférences de déplacement, votre accompagnement, vos routines, votre Freedom Pass, vos soins, vos aides et vos démarches.'
                  : 'Aucun accord donné. Il vous sera demandé avant d’enregistrer des besoins, un Freedom Pass, un soin, une aide ou une démarche.'),
              const SizedBox(height: Space.s),
              pr.needsConsent
                  ? OutlinedButton(onPressed: _busy ? null : _withdraw, child: const Text('Retirer mon accord'))
                  : OutlinedButton(onPressed: _busy ? null : _give, child: const Text('Lire et donner mon accord')),
            ]),
          ),
          const SizedBox(height: Space.m),
          GlassCard(
            padding: EdgeInsets.zero,
            child: SwitchListTile(
              key: const Key('ai-consent'),
              contentPadding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
              title: const Text('Copilot : autoriser une IA externe'),
              subtitle: const Text(aiConsentText),
              value: pr.aiExternalConsent,
              onChanged: _busy
                  ? null
                  : (v) async {
                      setState(() => _busy = true);
                      try {
                        await ref.read(repositoryProvider).updateProfile({'aiExternalConsent': v});
                        ref.invalidate(profileProvider);
                        ref.invalidate(consentHistoryProvider);
                      } catch (e) {
                        if (context.mounted) showMessage(context, ApiException.from(e).message);
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
            ),
          ),
          const SizedBox(height: Space.m),
          GlassCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Saisie vocale', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: Space.xs),
              Text(
                'Facultative. Le micro n’est utilisé que lorsque vous appuyez sur le bouton micro du Copilot. '
                'La reconnaissance est demandée en mode « sur l’appareil » : si votre téléphone ne la propose pas, la saisie vocale est désactivée plutôt que d’envoyer votre voix à un service tiers.',
                style: TextStyle(color: p.muted),
              ),
            ]),
          ),
          const SectionHeader('Historique de vos accords'),
          AsyncView<List<ConsentRecord>>(
            value: ref.watch(consentHistoryProvider),
            onRetry: () => ref.invalidate(consentHistoryProvider),
            builder: (items) => items.isEmpty
                ? Text('Aucun accord enregistré pour l’instant.', style: TextStyle(color: p.muted))
                : GlassCard(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (final r in items)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: Space.s),
                          child: MergeSemantics(
                            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Icon(r.granted ? Icons.check_circle_rounded : Icons.do_not_disturb_on_rounded, color: r.granted ? p.verified : p.muted),
                              const SizedBox(width: Space.s),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(consentTypeLabels[r.type] ?? r.type, style: const TextStyle(fontWeight: FontWeight.w700)),
                                  Text('${_consentVerb(r)} le ${DateFormat("d MMMM yyyy 'à' HH:mm", 'fr_FR').format(r.createdAt.toLocal())} · version ${r.version}', style: TextStyle(color: p.muted)),
                                ]),
                              ),
                            ]),
                          ),
                        ),
                    ]),
                  ),
          ),
        ]),
      ),
    );
  }
}

const consentTypeLabels = {
  'NEEDS': 'Besoins, soins et démarches',
  'AI_EXTERNAL': 'IA externe',
  'PRIVACY': 'Vos données',
  'TOGETHER_RULES': 'Règles de Together',
};

String _consentVerb(ConsentRecord r) => switch (r.type) {
      'PRIVACY' => 'Lu',
      'TOGETHER_RULES' => 'Acceptées',
      _ => r.granted ? 'Donné' : 'Retiré',
    };

const _timeZones = [
  ('Europe/Paris', 'France métropolitaine (Paris)'),
  ('Europe/Brussels', 'Belgique (Bruxelles)'),
  ('Europe/Luxembourg', 'Luxembourg'),
  ('Europe/Zurich', 'Suisse (Zurich)'),
  ('Europe/London', 'Royaume-Uni (Londres)'),
  ('America/Guadeloupe', 'Guadeloupe'),
  ('America/Martinique', 'Martinique'),
  ('America/Cayenne', 'Guyane'),
  ('Indian/Reunion', 'La Réunion'),
  ('Indian/Mayotte', 'Mayotte'),
  ('Pacific/Noumea', 'Nouvelle-Calédonie'),
  ('Pacific/Tahiti', 'Polynésie française (Tahiti)'),
  ('America/Montreal', 'Québec (Montréal)'),
  ('UTC', 'UTC'),
];

/// Fuseau horaire utilisé pour le planning et le planificateur.
class RegionScreen extends ConsumerWidget {
  const RegionScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider);
    final p = context.palette;
    return Scaffold(
      appBar: AppBar(title: const Text('Fuseau horaire')),
      body: AsyncView<Profile>(
        value: profile,
        onRetry: () => ref.invalidate(profileProvider),
        builder: (pr) => RadioGroup<String>(
          groupValue: pr.timeZone,
          onChanged: (v) async {
            if (v == null) return;
            try {
              await ref.read(repositoryProvider).updateProfile({'timeZone': v});
              ref.invalidate(profileProvider);
              if (context.mounted) showMessage(context, 'Fuseau horaire enregistré');
            } catch (e) {
              if (context.mounted) showMessage(context, ApiException.from(e).message);
            }
          },
          child: ListView(padding: const EdgeInsets.all(Space.m), children: [
            Text('Les heures de votre planning, de vos routines et des plans sont interprétées dans ce fuseau.', style: TextStyle(color: p.muted)),
            const SizedBox(height: Space.s),
            if (!_timeZones.any((t) => t.$1 == pr.timeZone)) RadioListTile<String>(value: pr.timeZone, title: Text(pr.timeZone)),
            for (final t in _timeZones) RadioListTile<String>(key: Key('tz-${t.$1}'), value: t.$1, title: Text(t.$2), subtitle: Text(t.$1)),
          ]),
        ),
      ),
    );
  }
}
