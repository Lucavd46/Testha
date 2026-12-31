import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/phrases.dart';
import '../../core/device/local_voice.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../rooms/room_sheets.dart' show SheetSaveBar;
import '../equipment/equipment_screens.dart' show leaveTo;
import 'phrases_controller.dart';

void showPhrase(BuildContext context, Phrase p) => context.push(Uri(path: '/say/show', queryParameters: {'id': p.id}).toString());
/// Ce qui s'écrit dans une liste : jamais le texte d'une phrase masquée.
String phraseTitle(Phrase p) => p.label ?? (p.hidden ? 'Phrase masquée' : p.text);

/// Accueil : les phrases choisies, en un appui. Lisible sans réseau.
class SayPanel extends ConsumerWidget {
  const SayPanel({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(phrasesProvider).value?.board.home ?? const <Phrase>[];
    return Padding(
      padding: const EdgeInsets.only(top: Space.m),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (i, p) in home.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: _BigButton(key: Key('say-home-${p.id}'), label: p.label ?? (p.hidden ? 'Phrase masquée ${i + 1}' : p.text), icon: Icons.record_voice_over_rounded, onTap: () => showPhrase(context, p)),
          ),
        _BigButton(key: const Key('say-open'), label: home.isEmpty ? 'Demander de l’aide' : 'Autres phrases, prévenir un proche', icon: Icons.front_hand_rounded, quiet: true, onTap: () => context.push('/say')),
      ]),
    );
  }
}

class _BigButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool quiet;
  const _BigButton({super.key, required this.label, required this.icon, required this.onTap, this.quiet = false});
  @override
  Widget build(BuildContext context) {
    final style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size.fromHeight(quiet ? context.u.primaryTap : 72)),
      alignment: Alignment.centerLeft,
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s)),
      textStyle: WidgetStatePropertyAll(Theme.of(context).textTheme.titleMedium),
    );
    return quiet ? OutlinedButton.icon(style: style, onPressed: onTap, icon: Icon(icon), label: Text(label)) : FilledButton.tonalIcon(style: style, onPressed: onTap, icon: Icon(icon, size: 28), label: Text(label));
  }
}

/// Toutes les phrases, une phrase libre, et prévenir un proche.
class SayScreen extends ConsumerWidget {
  const SayScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(phrasesProvider);
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Demander de l’aide'), actions: [IconButton(key: const Key('say-manage'), tooltip: 'Modifier mes phrases', onPressed: () => context.push('/say/manage'), icon: const Icon(Icons.edit_rounded))]),
      body: AsyncView<PhrasesView>(
        value: v,
        onRetry: () => ref.invalidate(phrasesProvider),
        builder: (s) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          for (final p in s.board.phrases) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: _BigButton(key: Key('say-${p.id}'), label: phraseTitle(p), icon: Icons.record_voice_over_rounded, onTap: () => showPhrase(context, p))),
          const SizedBox(height: Space.s),
          _BigButton(key: const Key('open-free'), label: 'Écrire une phrase', icon: Icons.keyboard_rounded, quiet: true, onTap: () => _free(context)),
          const SizedBox(height: Space.s),
          _BigButton(key: const Key('open-reach'), label: 'Prévenir un proche', icon: Icons.sms_rounded, quiet: true, onTap: () => context.push('/say/reach')),
          const SizedBox(height: Space.m),
          Text('Ces phrases s’affichent en grand sur ce téléphone, même sans réseau. UNLIMITED ne prévient pas les secours. En danger, appelez le 112, ou envoyez un SMS au 114.', style: TextStyle(color: context.palette.muted)),
        ]),
      ),
    );
  }

  Future<void> _free(BuildContext context) async {
    final t = await showAppSheet<String>(context, title: 'Écrire une phrase', form: true, builder: (_) => const _FreeSheet());
    if (t != null && context.mounted) unawaited(context.push('/say/show', extra: t));
  }
}

class _FreeSheet extends StatefulWidget {
  const _FreeSheet();
  @override
  State<_FreeSheet> createState() => _FreeSheetState();
}

class _FreeSheetState extends State<_FreeSheet> {
  final _c = TextEditingController();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(key: const Key('free-text'), controller: _c, autofocus: true, maxLength: 280, minLines: 2, maxLines: null, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Votre phrase', helperText: 'Elle n’est pas enregistrée.', helperMaxLines: 8)),
        const SizedBox(height: Space.s),
        PrimaryAction(key: const Key('free-show'), label: 'Afficher en grand', onPressed: _c.text.trim().isEmpty ? null : () => Navigator.pop(context, _c.text.trim())),
      ]);
}

/// Une phrase, seule à l'écran : rien d'autre ne se lit par-dessus l'épaule.
class ShowPhraseScreen extends ConsumerStatefulWidget {
  final String? id, text;
  const ShowPhraseScreen({super.key, this.id, this.text});
  @override
  ConsumerState<ShowPhraseScreen> createState() => _ShowPhraseScreenState();
}

class _ShowPhraseScreenState extends ConsumerState<ShowPhraseScreen> {
  String? _voiceMessage;
  bool _auto = false;
  late final LocalVoice _voice;

  @override
  void initState() {
    super.initState();
    // Lue ici : `ref` n'est plus utilisable au moment de quitter.
    _voice = ref.read(localVoiceProvider);
  }

  @override
  void dispose() {
    // Quitter l'écran coupe la voix tout de suite.
    unawaited(_voice.stop());
    super.dispose();
  }

  Future<void> _speak(String text) async {
    setState(() => _voiceMessage = null);
    if (!await _voice.speak(text) && mounted) setState(() => _voiceMessage = 'Pas de voix française installée sur ce téléphone. Montrez l’écran.');
  }

  @override
  Widget build(BuildContext context) {
    final board = ref.watch(phrasesProvider).value?.board;
    final text = widget.text ?? board?.phrases.where((p) => p.id == widget.id).firstOrNull?.text;
    final p = context.palette, voice = board?.voice ?? VoiceMode.ask;
    // Un lecteur d'écran dit déjà la phrase : la voix de l'app ne parle pas par-dessus.
    if (text != null && voice == VoiceMode.auto && !_auto && !MediaQuery.accessibleNavigationOf(context)) {
      _auto = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _speak(text) : null);
    }
    return Scaffold(
      backgroundColor: p.surface,
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: text == null ? Center(child: board == null ? const CircularProgressIndicator(semanticsLabel: 'Chargement') : const Text('Cette phrase n’existe plus.')) : _Fitted(text)),
          Padding(
            padding: const EdgeInsets.all(Space.m),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (_voiceMessage != null) Padding(padding: const EdgeInsets.only(bottom: Space.s), child: Semantics(liveRegion: true, child: Text(_voiceMessage!, key: const Key('voice-missing')))),
              if (text != null && voice != VoiceMode.off) ...[
                // Deux boutons fixes : arrêter reste au même endroit, sans libellé qui change pendant la lecture.
                OutlinedButton.icon(key: const Key('say-speak'), style: OutlinedButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap)), onPressed: () => _speak(text), icon: const Icon(Icons.volume_up_rounded), label: const Text('Lire à voix haute')),
                const SizedBox(height: Space.s),
                OutlinedButton.icon(key: const Key('say-stop'), style: OutlinedButton.styleFrom(minimumSize: Size.fromHeight(context.u.primaryTap)), onPressed: _voice.stop, icon: const Icon(Icons.stop_rounded), label: const Text('Arrêter la voix')),
                const SizedBox(height: Space.s),
              ],
              PrimaryAction(key: const Key('say-close'), label: 'Fermer', icon: Icons.close_rounded, onPressed: () => leaveTo(context, '/home')),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// La plus grande taille qui tient ; si même la plus petite dépasse, le texte défile.
class _Fitted extends StatelessWidget {
  final String text;
  const _Fitted(this.text);
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context), p = context.palette;
        final width = box.maxWidth - 2 * Space.l, height = box.maxHeight - 2 * Space.l;
        TextStyle style(double size) => TextStyle(fontSize: size, height: 1.2, fontWeight: FontWeight.w800, color: p.onSurface);
        bool fits(double size) {
          final longest = TextPainter(text: TextSpan(text: text, style: style(size)), textDirection: TextDirection.ltr, textScaler: scaler)..layout(maxWidth: width);
          // Un mot coupé en deux ne se lit pas : le plus long doit tenir sur une ligne.
          final word = TextPainter(text: TextSpan(text: text.split(RegExp(r'\s+')).reduce((a, b) => a.length >= b.length ? a : b), style: style(size)), textDirection: TextDirection.ltr, textScaler: scaler)..layout();
          final ok = longest.height <= height && word.width <= width;
          longest.dispose();
          word.dispose();
          return ok;
        }

        final size = [72.0, 60.0, 50.0, 42.0, 34.0, 28.0].firstWhere(fits, orElse: () => 24);
        return Center(child: SingleChildScrollView(padding: const EdgeInsets.all(Space.l), child: Semantics(header: true, child: Text(text, key: const Key('say-text'), textAlign: TextAlign.center, style: style(size)))));
      });
}

/// Choisir, ordonner, écrire. Monter et descendre par boutons, jamais par glissement.
class ManagePhrasesScreen extends ConsumerWidget {
  const ManagePhrasesScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final v = ref.watch(phrasesProvider);
    return Scaffold(
      appBar: AppBar(title: const BarTitle('Mes phrases')),
      bottomNavigationBar: v.value == null || v.value!.board.phrases.length >= 40 ? null : BottomActionBar(children: [PrimaryAction(key: const Key('phrase-add'), label: 'Ajouter une phrase', icon: Icons.add_rounded, onPressed: () => _edit(context, ref, v.value!.board, null))]),
      body: AsyncView<PhrasesView>(value: v, onRetry: () => ref.invalidate(phrasesProvider), builder: (s) => _body(context, ref, s)),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, PhraseBoard b, Phrase? p) async {
    final n = await showAppSheet<Phrase>(context, title: p == null ? 'Nouvelle phrase' : 'Modifier la phrase', form: true, builder: (_) => _PhraseSheet(phrase: p));
    if (n == null) return;
    // La liste a pu changer pendant l'écriture (sauvegarde reçue) : on repart de l'actuelle.
    final now = ref.read(phrasesProvider).value?.board ?? b;
    await ref.read(phrasesProvider.notifier).change(now.copyWith(phrases: p == null ? [...now.phrases, n] : [for (final x in now.phrases) x.id == p.id ? n : x]));
  }

  Widget _body(BuildContext context, WidgetRef ref, PhrasesView s) {
    final b = s.board, c = ref.read(phrasesProvider.notifier), p = context.palette;
    void move(int i, int by) {
      final l = [...b.phrases];
      final x = l.removeAt(i);
      l.insert(i + by, x);
      c.change(b.copyWith(phrases: l));
      SemanticsService.sendAnnouncement(View.of(context), '${phraseTitle(x)}, position ${i + by + 1} sur ${l.length}', TextDirection.ltr);
    }

    return ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
      Text(
        switch (s.sync) {
          PhraseSync.saved => 'Gardées sur ce téléphone et sauvegardées dans votre compte.',
          PhraseSync.pending => 'Gardées sur ce téléphone. La sauvegarde se fera avec le réseau.',
          PhraseSync.local => 'Gardées seulement sur ce téléphone. Se déconnecter les efface.',
        },
        key: const Key('phrases-sync'), style: TextStyle(color: p.muted),
      ),
      const SizedBox(height: Space.m),
      for (final (i, x) in b.phrases.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s),
          child: GlassCard(
            key: Key('phrase-${x.id}'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(phraseTitle(x), style: Theme.of(context).textTheme.titleMedium),
              SwitchListTile(key: Key('home-${x.id}'), contentPadding: EdgeInsets.zero, value: x.home, title: Text('Sur l’accueil', semanticsLabel: 'Sur l’accueil : ${phraseTitle(x)}'), onChanged: (v) => c.change(b.copyWith(phrases: [for (final y in b.phrases) y.id == x.id ? y.copyWith(home: v) : y]))),
              Wrap(spacing: Space.xs, children: [
                IconButton(tooltip: 'Monter : ${phraseTitle(x)}', onPressed: i == 0 ? null : () => move(i, -1), icon: const Icon(Icons.arrow_upward_rounded)),
                IconButton(tooltip: 'Descendre : ${phraseTitle(x)}', onPressed: i == b.phrases.length - 1 ? null : () => move(i, 1), icon: const Icon(Icons.arrow_downward_rounded)),
                IconButton(tooltip: 'Modifier : ${phraseTitle(x)}', onPressed: () => _edit(context, ref, b, x), icon: const Icon(Icons.edit_rounded)),
                IconButton(
                  tooltip: 'Supprimer : ${phraseTitle(x)}', color: p.danger, icon: const Icon(Icons.delete_rounded),
                  onPressed: () async {
                    if (await confirmAction(context, title: 'Supprimer cette phrase ?', body: phraseTitle(x), action: 'Supprimer')) {
                      final now = ref.read(phrasesProvider).value?.board ?? b;
                      await c.change(now.copyWith(phrases: [for (final y in now.phrases) if (y.id != x.id) y]));
                    }
                  },
                ),
              ]),
            ]),
          ),
        ),
      const SectionHeader('Voix'),
      const Text('La voix est celle du téléphone, sans réseau. Avec un lecteur d’écran, l’app ne lit jamais toute seule.'),
      const SizedBox(height: Space.s),
      SegmentChoice<VoiceMode>(options: const [(VoiceMode.off, 'Silencieux'), (VoiceMode.ask, 'Sur demande'), (VoiceMode.auto, 'Dès l’affichage')], selected: b.voice, onChanged: (v) => c.change(b.copyWith(voice: v))),
    ]);
  }
}

class _PhraseSheet extends StatefulWidget {
  final Phrase? phrase;
  const _PhraseSheet({required this.phrase});
  @override
  State<_PhraseSheet> createState() => _PhraseSheetState();
}

class _PhraseSheetState extends State<_PhraseSheet> {
  late final _text = TextEditingController(text: widget.phrase?.text), _label = TextEditingController(text: widget.phrase?.label);
  late bool _home = widget.phrase?.home ?? true, _hidden = widget.phrase?.hidden ?? false;
  String? _error;
  @override
  void dispose() {
    _text.dispose();
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(key: const Key('phrase-text'), controller: _text, maxLength: 280, minLines: 2, maxLines: null, decoration: const InputDecoration(labelText: 'Phrase')),
        TextField(key: const Key('phrase-label'), controller: _label, maxLength: 40, decoration: const InputDecoration(labelText: 'Titre court, facultatif', helperText: 'Écrit sur le bouton à la place de la phrase.', helperMaxLines: 8)),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: _home, title: const Text('Sur l’accueil'), onChanged: (v) => setState(() => _home = v)),
        SwitchListTile(key: const Key('phrase-hidden'), contentPadding: EdgeInsets.zero, value: _hidden, title: const Text('Masquer le texte dans les listes'), subtitle: const Text('Il n’apparaît qu’une fois la phrase ouverte.'), onChanged: (v) => setState(() => _hidden = v)),
        SheetSaveBar(error: _error, busy: false, label: 'Enregistrer', onSave: () {
          if (_text.text.trim().isEmpty) return setState(() => _error = 'Écrivez votre phrase.');
          final label = _label.text.trim();
          Navigator.pop(context, Phrase(id: widget.phrase?.id ?? 'p${DateTime.now().microsecondsSinceEpoch}', text: _text.text.trim(), label: label.isEmpty ? null : label, home: _home, hidden: _hidden));
        }),
      ]);
}
