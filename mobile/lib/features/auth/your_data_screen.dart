import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/repository.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

/// « Vos données » : lue avant l'inscription et accessible à tout moment dans Profil. Le texte vient du serveur.
class YourDataScreen extends ConsumerWidget {
  const YourDataScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Vos données')),
      body: AsyncView<PrivacyText>(
        value: ref.watch(privacyTextProvider),
        onRetry: () => ref.invalidate(privacyTextProvider),
        builder: (text) => ListView(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.xl), children: [
          ProvisionalNotice(text.notice),
          const SizedBox(height: Space.m),
          Text(text.intro, style: t.bodyLarge),
          for (final s in text.sections) ...[
            SectionHeader(s.title),
            GlassCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final point in s.points) BulletText(point)])),
          ],
          const SectionHeader('Ce qui manque encore'),
          GlassCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final m in text.missing) MissingField(m.label, m.value),
            ]),
          ),
          const SizedBox(height: Space.l),
          Text(text.emergency, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: Space.s),
          Text('Version du ${text.version}', style: TextStyle(color: p.muted)),
        ]),
      ),
    );
  }
}

/// Bandeau visible sur tout texte juridique provisoire : icône et mots, jamais la couleur seule.
class ProvisionalNotice extends StatelessWidget {
  const ProvisionalNotice(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => GlassCard(
        tint: context.palette.declared.withValues(alpha: 0.12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.edit_note_rounded, color: context.palette.declared),
          const SizedBox(width: Space.s),
          Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700))),
        ]),
      );
}

class BulletText extends StatelessWidget {
  const BulletText(this.text, {super.key, this.icon = Icons.circle, this.size = 8});
  final String text;
  final IconData icon;
  final double size;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.xs),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: EdgeInsets.only(top: size < 12 ? 7 : 0), child: Icon(icon, size: size, color: context.palette.primary)),
          const SizedBox(width: Space.s),
          Expanded(child: Text(text)),
        ]),
      );
}

/// Information obligatoire non fournie : montrée comme manquante, jamais inventée.
class MissingField extends StatelessWidget {
  const MissingField(this.label, this.value, {super.key});
  final String label, value;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s),
        child: MergeSemantics(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(value, style: TextStyle(color: context.palette.muted)),
          ]),
        ),
      );
}
