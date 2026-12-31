import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../core/launch/app_info.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import 'feedback_card.dart';
import 'feedback_labels.dart';

/// Donner un retour sur la bêta, puis voir et supprimer ses envois. Rien n'est joint sans être montré et coché.
class FeedbackScreen extends ConsumerStatefulWidget {
  const FeedbackScreen({super.key});
  @override
  ConsumerState<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends ConsumerState<FeedbackScreen> {
  final _message = TextEditingController();
  String _kind = 'BUG';
  String? _screen;
  bool _app = false, _android = false;
  bool _busy = false;
  String? _error;
  int _sent = 0;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    if (_message.text.trim().length < 5) {
      setState(() => _error = 'Écrivez au moins quelques mots.');
      return;
    }
    final info = ref.read(appInfoProvider).value;
    setState(() => (_busy = true, _error = null));
    try {
      await ref.read(repositoryProvider).sendFeedback({
        'kind': _kind,
        'message': _message.text.trim(),
        'screen': ?_screen,
        if (_app && info != null) 'appVersion': info.app,
        if (_android && info != null) 'androidVersion': info.android,
      });
      ref.invalidate(myFeedbackProvider);
      if (!mounted) return;
      _message.clear();
      setState(() => (_screen = null, _app = false, _android = false, _sent++));
      showMessage(context, 'Merci. Votre retour est envoyé.');
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(BetaFeedback f) async {
    if (!await confirmAction(context, title: 'Supprimer ce retour ?', body: 'Il sera effacé pour vous et pour l’équipe.', action: 'Supprimer') || !mounted) return;
    try {
      await ref.read(repositoryProvider).deleteFeedback(f.id);
      ref.invalidate(myFeedbackProvider);
      if (mounted) showMessage(context, 'Retour supprimé');
    } catch (e) {
      if (mounted) showMessage(context, ApiException.from(e).message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final info = ref.watch(appInfoProvider).value;
    return Scaffold(
      appBar: AppBar(title: const Text('Donner mon avis')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(Space.m),
          child: FilledButton.icon(onPressed: _busy ? null : _send, icon: const Icon(Icons.send_rounded), label: Text(_busy ? 'Envoi…' : 'Envoyer mon retour')),
        ),
      ),
      body: UnsavedGuard(
        key: ValueKey(_sent),
        value: () => '${_message.text}|$_screen',
        child: ListView(padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xl), children: [
          Text('Vos retours améliorent la bêta. Ils sont lus par l’équipe, sans votre nom.', style: t.bodyLarge),
          const SectionHeader('De quoi s’agit-il ?'),
          SegmentChoice<String>(options: [for (final e in feedbackKindLabels.entries) (e.key, e.value)], selected: _kind, onChanged: (v) => setState(() => _kind = v)),
          const SizedBox(height: Space.l),
          TextField(
            key: const Key('feedback-message'),
            controller: _message,
            enabled: !_busy,
            minLines: 4,
            maxLines: null,
            maxLength: 2000,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Votre message', alignLabelWithHint: true),
          ),
          const SizedBox(height: Space.s),
          GlassCard(
            tint: p.declared.withValues(alpha: 0.12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.privacy_tip_rounded, color: p.declared),
              const SizedBox(width: Space.s),
              const Expanded(child: Text('N’écrivez ni information de santé, ni le nom d’une autre personne.')),
            ]),
          ),
          if (_error != null) ...[
            const SizedBox(height: Space.m),
            Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: p.danger, fontWeight: FontWeight.w600))),
          ],
          const SizedBox(height: Space.l),
          DropdownButtonFormField<String?>(
            // Remis à zéro après un envoi.
            key: ValueKey('screen-$_sent'),
            initialValue: _screen,
            isExpanded: true,
            // 48 dp au moins, et la hauteur du texte agrandi.
            itemHeight: null,
            decoration: const InputDecoration(labelText: 'Écran concerné (facultatif)'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Aucun en particulier')),
              for (final e in feedbackScreenLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: _busy ? null : (v) => setState(() => _screen = v),
          ),
          if (info != null) ...[
            const SectionHeader('Joindre des informations techniques ?'),
            Text('Facultatif. Rien d’autre n’est envoyé.', style: TextStyle(color: p.muted)),
            CheckboxListTile(
              key: const Key('attach-app'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _app,
              onChanged: _busy ? null : (v) => setState(() => _app = v ?? false),
              title: Text('Version de l’application : ${info.app}'),
            ),
            CheckboxListTile(
              key: const Key('attach-android'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _android,
              onChanged: _busy ? null : (v) => setState(() => _android = v ?? false),
              title: Text('Version d’Android : ${info.android}'),
            ),
          ],
          const SectionHeader('Mes envois'),
          AsyncView<List<BetaFeedback>>(
            value: ref.watch(myFeedbackProvider),
            onRetry: () => ref.invalidate(myFeedbackProvider),
            builder: (items) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (items.isEmpty) Text('Aucun envoi pour l’instant.', style: TextStyle(color: p.muted)),
              for (final (i, f) in items.indexed)
                FeedbackCard(
                  f,
                  action: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: () => _delete(f),
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: actionLabel('Supprimer', 'envoi ${i + 1}, ${feedbackKindLabels[f.kind] ?? f.kind}, ${FeedbackCard.dateOf(f)}'),
                    ),
                  ),
                ),
              if (items.isNotEmpty) Text('Un envoi traité est effacé après 90 jours, et tout envoi après un an.', style: TextStyle(color: p.muted)),
            ]),
          ),
        ]),
      ),
    );
  }
}
