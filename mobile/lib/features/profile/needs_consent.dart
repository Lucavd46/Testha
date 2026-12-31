import '../say/phrases_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/models.dart';
import '../../core/api/repository.dart';
import '../../core/notifications/reminders.dart';
import '../../core/offline/offline_cache.dart';
import '../../core/offline/private_files.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';
import '../life/life_providers.dart';

/// Texte de l'accord et case à cocher, jamais cochée d'avance.
/// [onChanged] reçoit la version du texte acceptée, ou null quand la case est décochée.
class NeedsConsentForm extends ConsumerWidget {
  const NeedsConsentForm({super.key, required this.accepted, required this.onChanged, this.showTitle = true});
  final String? accepted;
  final ValueChanged<String?> onChanged;
  final bool showTitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    return AsyncView<NeedsConsentText>(
      value: ref.watch(needsConsentTextProvider),
      onRetry: () => ref.invalidate(needsConsentTextProvider),
      builder: (text) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (showTitle) ...[
          Semantics(header: true, child: Text(text.title, style: t.headlineSmall)),
          const SizedBox(height: Space.xs),
        ],
        Text(text.intro, style: TextStyle(color: context.palette.muted)),
        const SizedBox(height: Space.m),
        for (final p in text.points)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s),
            child: MergeSemantics(
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                ExcludeSemantics(child: Icon(Icons.check_circle_outline_rounded, size: 20, color: context.palette.primary)),
                const SizedBox(width: Space.s),
                Expanded(child: Text(p)),
              ]),
            ),
          ),
        CheckboxListTile(
          key: const Key('needs-consent'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: accepted == text.version,
          onChanged: (v) => onChanged(v == true ? text.version : null),
          title: Text(text.checkbox, style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }
}

/// Texte de l'accord séparé pour l'IA externe (accueil et Consentements).
const aiConsentText = 'Désactivé, le Copilot fonctionne entièrement sur le serveur UNLIMITED (mode local). '
    'Activé, et seulement si le serveur est configuré pour cela, les questions générales peuvent être envoyées à un fournisseur d’IA. '
    'Une conversation qui contient une information de santé ou une autre donnée sensible reste toujours locale.';

const _covered = {'accessNeeds', 'essentialNeeds', 'minDoorWidthCm', 'maxStepCm', 'needsCompanion', 'companionNotes', 'routines', 'prepTimeMinutes', 'homeStopId', 'returnBy'};
bool _filled(Object? v) => v is List ? v.isNotEmpty : v != null && v != false;

/// Vrai si [patch] enregistre une information couverte par l'accord (même règle que le serveur, qui reste juge).
bool writesNeeds(Map<String, dynamic> patch) =>
    _filled(patch['mobilityModes']) ||
    _filled(patch['transportPrefs']) ||
    _covered.any((k) => _filled((patch['sensitive'] as Map?)?[k])) ||
    // 10 minutes est la valeur d'origine, pas une information sur la personne.
    ((patch['sensitive'] as Map?)?['maxWalkMinutes'] ?? 10) != 10;

/// Élément de planning ou routine qui révèle un soin ou une aide humaine (même règle que le serveur).
bool revealsCare(Map<String, dynamic> item) => item['category'] == 'CARE' || item['category'] == 'HUMAN_AID' || item['prescribed'] == true || item['helperId'] != null;

const consentMissing = 'Rien n’a été enregistré : votre accord est nécessaire pour vos soins, vos aides et vos démarches.';

/// Demande l'accord s'il manque. Vrai si l'enregistrement peut continuer.
Future<bool> ensureNeedsConsent(BuildContext context, WidgetRef ref) async {
  final repo = ref.read(repositoryProvider);
  if ((await repo.profile()).needsConsent) return true;
  if (!context.mounted) return false;
  final version = await showModalBottomSheet<String>(context: context, isScrollControlled: true, useSafeArea: true, showDragHandle: true, builder: (_) => const _ConsentSheet());
  if (version == null) return false;
  await repo.updateProfile({'needsConsent': version});
  ref.invalidate(profileProvider);
  ref.invalidate(phrasesProvider);
  ref.invalidate(consentHistoryProvider);
  return true;
}

/// Comme [ensureNeedsConsent], hors d'un bloc qui traite les erreurs : sans réseau, dit pourquoi et renvoie faux.
Future<bool> askNeedsConsent(BuildContext context, WidgetRef ref) async {
  try {
    return await ensureNeedsConsent(context, ref);
  } catch (e) {
    if (context.mounted) showMessage(context, ApiException.from(e).message);
    return false;
  }
}

/// Demande confirmation, retire l'accord et efface tout ce qu'il couvrait. Vrai si c'est fait. Laisse remonter les erreurs réseau.
Future<bool> withdrawNeeds(BuildContext context, WidgetRef ref) async {
  final ok = await confirmAction(context,
      title: 'Retirer votre accord ?',
      body: 'Seront effacés tout de suite : vos besoins, vos moyens de déplacement, votre marche maximale, votre temps de préparation, votre arrêt habituel, votre heure de retour, votre accompagnement, vos routines du profil, votre Freedom Pass, vos soins et aides du planning, vos démarches et vos pièces, vos équipements, vos fiches de chambres et de logements, les accès et demandes que vous avez notés et vos liens de partage. '
          'Votre compte et le reste de votre planning sont gardés. La date du retrait reste dans l’historique de vos accords.',
      action: 'Retirer et effacer',
      cancel: 'Garder');
  if (!ok || !context.mounted) return false;
  await ref.read(repositoryProvider).withdrawNeedsConsent();
  await needsErased(ref);
  return true;
}

/// Après un effacement : ni copie hors ligne, ni rappel déjà programmé d'un soin ne doit survivre sur le téléphone.
Future<void> needsErased(WidgetRef ref) async {
  final repo = ref.read(repositoryProvider);
  final scheduler = ref.read(reminderSchedulerProvider);
  await ref.read(offlineCacheProvider).clear();
  // Un dossier de voyage peut contenir des aides : la copie est à reprendre depuis le serveur.
  await ref.read(privateFilesProvider).clear();
  ref.invalidate(profileProvider);
  ref.invalidate(consentHistoryProvider);
  ref.invalidate(homeProvider);
  ref.invalidate(passProvider);
  ref.invalidate(agendaProvider);
  ref.invalidate(daySummaryProvider);
  ref.invalidate(routinesProvider);
  ref.invalidate(helpersProvider);
  ref.invalidate(lifeSharesProvider);
  ref.invalidate(adminCasesProvider);
  ref.invalidate(briefingProvider);
  await syncReminders(repo, scheduler);
}

class _ConsentSheet extends StatefulWidget {
  const _ConsentSheet();
  @override
  State<_ConsentSheet> createState() => _ConsentSheetState();
}

class _ConsentSheetState extends State<_ConsentSheet> {
  String? _accepted;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.m),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          NeedsConsentForm(accepted: _accepted, onChanged: (v) => setState(() => _accepted = v)),
          const SizedBox(height: Space.m),
          FilledButton(onPressed: _accepted == null ? null : () => Navigator.pop(context, _accepted), child: const Text('Accepter et enregistrer')),
          const SizedBox(height: Space.s),
          OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Ne pas accepter')),
        ]),
      );
}
