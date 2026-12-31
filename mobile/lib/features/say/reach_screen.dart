import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/device/locator.dart';
import '../../core/offline/offline_cache.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_providers.dart' show isOfflineError;
import '../trips/trip_dossier.dart' show dossierPatience;

typedef Relative = ({String name, String phone});

/// Les aides qui ont un numéro. La liste est gardée sur le téléphone pour le jour où le réseau manque.
final relativesProvider = FutureProvider.autoDispose<List<Relative>>((ref) async {
  const key = 'contacts';
  final cache = ref.watch(offlineCacheProvider), mark = cache.session, repo = ref.watch(repositoryProvider);
  final old = (await cache.get(key))?.json as List?;
  try {
    final asked = repo.helpers();
    final list = await (old == null ? asked : asked.timeout(dossierPatience, onTimeout: () => throw ApiException(null, 'timeout', 'Le serveur ne répond pas.')));
    final found = <Relative>[for (final h in list) if (h.phone != null) (name: h.name, phone: h.phone!)];
    await cache.put(key, [for (final r in found) {'name': r.name, 'phone': r.phone}], session: mark);
    return found;
  } catch (e) {
    if (old == null || !isOfflineError(ApiException.from(e))) rethrow;
    return [for (final r in old) (name: (r as Map)['name'] as String, phone: r['phone'] as String)];
  }
});

/// Ouvre l'application de messages avec un texte prêt. Remplacé dans les tests.
final openMessagesProvider = Provider<Future<bool> Function(String? phone, String text)>((ref) => (phone, text) async {
      try {
        return await launchUrl(Uri.parse('sms:${phone?.replaceAll(RegExp(r'[^+\d]'), '') ?? ''}?body=${Uri.encodeComponent(text)}'));
      } catch (_) {
        return false;
      }
    });
final shareTextProvider = Provider<Future<void> Function(String text)>((ref) => (text) => SharePlus.instance.share(ShareParams(text: text)));

/// Prévenir un proche. Tout est montré ici ; l'envoi se fait ensuite dans l'application de messages, par la personne.
class ReachScreen extends ConsumerStatefulWidget {
  const ReachScreen({super.key});
  @override
  ConsumerState<ReachScreen> createState() => _ReachScreenState();
}

class _ReachScreenState extends ConsumerState<ReachScreen> {
  final _text = TextEditingController(text: 'J’ai besoin d’aide. Peux-tu me rappeler ?'), _where = TextEditingController();
  Relative? _to;
  Fix? _fix;
  NoFix? _why;
  bool _finding = false;
  String? _message;

  @override
  void dispose() {
    _text.dispose();
    _where.dispose();
    super.dispose();
  }

  String get _full => [
        _text.text.trim(),
        if (_where.text.trim().isNotEmpty) 'Je suis ici : ${_where.text.trim()}',
        if (_fix case final f?) 'Ma position, à ${_accuracy(f)} près, à ${_hour(f.at)} : https://www.openstreetmap.org/?mlat=${f.lat.toStringAsFixed(5)}&mlon=${f.lon.toStringAsFixed(5)}',
      ].join('\n');

  static String _accuracy(Fix f) => f.accuracyM >= 1000 ? '${(f.accuracyM / 1000).toStringAsFixed(1).replaceAll('.', ',')} km' : '${f.accuracyM.ceil()} m';
  static String _hour(DateTime d) => '${d.hour} h ${'${d.minute}'.padLeft(2, '0')}';

  Future<void> _locate() async {
    setState(() {
      _finding = true;
      _why = null;
    });
    final (fix, why) = await ref.read(locatorProvider).once();
    if (!mounted) return;
    setState(() {
      _finding = false;
      _fix = fix;
      _why = why;
    });
  }

  Future<void> _open({required bool share}) async {
    if (_text.text.trim().isEmpty) return setState(() => _message = 'Écrivez votre message.');
    setState(() => _message = null);
    if (share) return ref.read(shareTextProvider)(_full);
    if (!await ref.read(openMessagesProvider)(_to?.phone, _full) && mounted) setState(() => _message = 'Aucune application de messages ne s’ouvre. Essayez « Partager autrement ».');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette, t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Prévenir un proche')),
      bottomNavigationBar: BottomActionBar(children: [
        if (_message != null) Semantics(liveRegion: true, child: Text(_message!, key: const Key('reach-error'), style: TextStyle(color: p.danger, fontWeight: FontWeight.w600))),
        PrimaryAction(key: const Key('reach-open'), label: 'Ouvrir Messages', icon: Icons.sms_rounded, onPressed: () => _open(share: false)),
        TextButton(key: const Key('reach-share'), onPressed: () => _open(share: true), child: const Text('Partager autrement')),
      ]),
      body: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
        const SectionHeader('À qui'),
        AsyncView<List<Relative>>(
          value: ref.watch(relativesProvider),
          onRetry: () => ref.invalidate(relativesProvider),
          builder: (list) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            RadioGroup<Relative?>(
              groupValue: _to,
              onChanged: (v) => setState(() => _to = v),
              child: Column(children: [
                for (final r in list) RadioListTile<Relative?>(key: Key('to-${r.name}'), contentPadding: EdgeInsets.zero, value: r, title: Text(r.name), subtitle: Text(r.phone)),
                const RadioListTile<Relative?>(contentPadding: EdgeInsets.zero, value: null, title: Text('Choisir dans Messages')),
              ]),
            ),
            if (list.isEmpty) TextButton(onPressed: () => context.push('/life/helpers'), child: const Text('Enregistrer un proche avec son numéro')),
          ]),
        ),
        const SectionHeader('Message'),
        TextField(key: const Key('reach-text'), controller: _text, maxLength: 280, minLines: 2, maxLines: null, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Texte')),
        const SectionHeader('Où je suis, facultatif'),
        TextField(key: const Key('reach-where'), controller: _where, maxLength: 120, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Un repère', helperText: 'Par exemple : devant la mairie, côté parc', helperMaxLines: 8)),
        const SizedBox(height: Space.s),
        if (_fix case final f?) ...[
          Semantics(liveRegion: true, child: Text('Position ajoutée, à ${_accuracy(f)} près, relevée à ${_hour(f.at)}.', key: const Key('fix'), style: const TextStyle(fontWeight: FontWeight.w700))),
          if (f.accuracyM > 100) const Text('Cette position est peu précise. Ajoutez un repère.'),
          TextButton(key: const Key('fix-remove'), onPressed: () => setState(() => _fix = null), child: const Text('Retirer ma position')),
        ] else
          OutlinedButton.icon(key: const Key('fix-add'), onPressed: _finding ? null : _locate, icon: _finding ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.my_location_rounded), label: Text(_finding ? 'Recherche de la position' : 'Ajouter ma position')),
        if (_why != null)
          Semantics(
            liveRegion: true,
            child: Text(
              switch (_why!) {
                NoFix.off => 'La position du téléphone est désactivée. Écrivez un repère, ou activez-la dans les réglages.',
                NoFix.denied => 'Position non autorisée. Écrivez un repère à la place.',
                NoFix.forever => 'Position refusée pour UNLIMITED dans les réglages du téléphone. Écrivez un repère à la place.',
                NoFix.timeout => 'Position introuvable ici. Écrivez un repère à la place.',
              },
              key: const Key('no-fix'),
            ),
          ),
        Text('Demandée une seule fois, pour ce message. UNLIMITED ne la garde pas.', style: TextStyle(color: p.muted)),
        const SectionHeader('Ce qui sera préparé'),
        GlassCard(
          key: const Key('reach-preview'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_to == null ? 'Destinataire à choisir dans Messages' : 'Pour ${_to!.name}, ${_to!.phone}', style: t.titleMedium),
            const SizedBox(height: Space.s),
            Text(_full),
          ]),
        ),
        const SizedBox(height: Space.s),
        Text('Rien n’est envoyé par UNLIMITED. Vous relisez et envoyez depuis Messages, et l’app ne sait pas si le message est reçu. Ce n’est pas un service de secours : en danger, appelez le 112 ou envoyez un SMS au 114.', style: TextStyle(color: p.muted)),
      ]),
    );
  }
}
