import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/api/repository.dart';
import '../../design/labels.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets/common.dart';

/// Composants partagés par les écrans Freedom Together.

const togetherInterests = {
  'concerts': 'Concerts', 'restaurants': 'Restaurants', 'cinema': 'Cinéma',
  'culture': 'Culture', 'sport': 'Sport', 'shopping': 'Shopping', 'voyage': 'Voyage',
  'jeux': 'Jeux', 'musique': 'Musique',
};

String togetherDate(DateTime d) => '${dayLabel(d.toLocal())} à ${hm(d.toLocal())}';

/// Donnée rechargeable qui garde le dernier contenu affiché en cas de coupure réseau.
/// Un accès retiré (403/404) efface au contraire immédiatement ce qui était affiché.
class Live<T> extends ChangeNotifier {
  Live(this._fetch);
  final Future<T> Function() _fetch;
  T? data;
  ApiException? error;
  DateTime? at;
  bool loading = false;
  int _run = 0;
  bool _disposed = false;

  Future<void> reload({bool quiet = false}) async {
    final run = ++_run;
    loading = !quiet || data == null;
    notifyListeners();
    T? value;
    ApiException? failure;
    try {
      value = await _fetch();
    } catch (e) {
      failure = ApiException.from(e);
    }
    if (_disposed || run != _run) return;
    loading = false;
    error = failure;
    if (failure == null) {
      data = value;
      at = DateTime.now();
    } else if (failure.status == 404 || failure.status == 403) {
      data = null;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// États chargement / erreur / hors ligne d'une donnée [Live].
class LiveView<T extends Object> extends StatelessWidget {
  final Live<T> live;
  final String loadingLabel;
  final Widget Function(BuildContext context, T data) builder;
  const LiveView({super.key, required this.live, required this.builder, required this.loadingLabel});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: live,
        builder: (context, _) {
          final data = live.data;
          if (data == null) {
            if (live.error != null && !live.loading) return Center(child: SingleChildScrollView(child: ErrorPanel(message: live.error!.message, onRetry: live.reload)));
            return Center(child: CircularProgressIndicator(semanticsLabel: loadingLabel));
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (live.error != null) StaleBanner(message: live.error!.message, at: live.at, onRetry: live.reload),
            Expanded(child: builder(context, data)),
          ]);
        },
      );
}

/// Bandeau « contenu pas à jour » : l'écran reste lisible hors ligne.
class StaleBanner extends StatelessWidget {
  final String message;
  final DateTime? at;
  final VoidCallback onRetry;
  const StaleBanner({super.key, required this.message, this.at, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.3),
      child: SingleChildScrollView(
        child: Container(
          color: Color.alphaBlend(p.declared.withValues(alpha: 0.10), p.surface),
          padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
          child: Row(children: [
            Icon(Icons.cloud_off_rounded, color: p.declared),
            const SizedBox(width: Space.s),
            Expanded(child: Semantics(liveRegion: true, child: Text(at == null ? message : 'Pas à jour : contenu de ${hm(at!)}. $message'))),
            IconButton(tooltip: 'Réessayer', onPressed: onRetry, icon: const Icon(Icons.refresh_rounded)),
          ]),
        ),
      ),
    );
  }
}

/// Exécute une action à la fois, affiche l'erreur de l'API et laisse remonter les erreurs de programmation.
mixin BusyAction<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  bool busy = false;

  Future<bool> run(Future<void> Function(Repository repo) action, {String? success, void Function(ApiException e)? onError}) async {
    if (busy) return false;
    setState(() => busy = true);
    ApiException? failure;
    try {
      await action(ref.read(repositoryProvider));
    } catch (e) {
      failure = ApiException.from(e);
    }
    if (!mounted) return false;
    setState(() => busy = false);
    if (failure != null) {
      if (onError != null) {
        onError(failure);
      } else {
        showMessage(context, failure.message);
      }
      return false;
    }
    if (success != null) showMessage(context, success);
    return true;
  }
}

Future<bool> confirmTogether(BuildContext context, String title, String body) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title), content: Text(body), scrollable: true,
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirmer')),
        ],
      ),
    ) ?? false;

/// Motif d'un signalement ou d'une mesure, tel qu'il est écrit partout dans l'application.
const reportReasonLabels = {
  'HARASSMENT': 'Harcèlement', 'INAPPROPRIATE_ALIAS': 'Pseudo inapproprié', 'SPAM': 'Spam', 'MINOR_SAFETY': 'Protection des mineurs', 'OTHER': 'Autre',
};
const sanctionLabels = {
  'WARNING': 'Avertissement', 'RESTRICTION': 'Écriture suspendue', 'SUSPENSION': 'Accès suspendu', 'EXCLUSION': 'Exclusion',
};

typedef TogetherOption<T> = ({IconData icon, String label, T value, bool danger});

/// Menu d'options en bas de l'écran : grandes lignes (56 dp ou plus), atteignables à une main, sans geste obligatoire.
Future<T?> showOptions<T>(BuildContext context, {required String title, String? body, required List<TogetherOption<T>> options}) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final p = ctx.palette;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Space.s, 0, Space.s, Space.m),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.xs),
                child: Semantics(header: true, child: Text(title, style: Theme.of(ctx).textTheme.titleLarge)),
              ),
              if (body != null) Padding(padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.m, Space.s), child: Text(body)),
              for (final o in options)
                ListTile(
                  minTileHeight: kPrimaryTap,
                  leading: Icon(o.icon, color: o.danger ? p.danger : p.primary),
                  title: Text(o.label, style: TextStyle(color: o.danger ? p.danger : p.onSurface, fontWeight: FontWeight.w600)),
                  onTap: () => Navigator.pop(ctx, o.value),
                ),
              ListTile(
                minTileHeight: kPrimaryTap,
                leading: Icon(Icons.close_rounded, color: p.muted),
                title: const Text('Annuler'),
                onTap: () => Navigator.pop(ctx),
              ),
            ]),
          ),
        );
      },
    );

/// Motif d'un signalement. Pour un message, seule la copie de ce message est transmise.
Future<String?> askReportReason(BuildContext context, {bool message = false}) => showOptions<String>(
      context,
      title: message ? 'Signaler ce message' : 'Motif du signalement',
      body: message ? 'Ce message seul sera transmis à la modération et pourra être conservé après un blocage. Choisissez un motif :' : null,
      options: [
        (icon: Icons.report_rounded, label: 'Harcèlement', value: 'HARASSMENT', danger: false),
        if (!message) (icon: Icons.badge_outlined, label: 'Pseudo inapproprié', value: 'INAPPROPRIATE_ALIAS', danger: false),
        (icon: Icons.mark_email_unread_outlined, label: 'Spam', value: 'SPAM', danger: false),
        (icon: Icons.child_care_rounded, label: 'Un mineur est en danger ou ment sur son âge', value: 'MINOR_SAFETY', danger: false),
        (icon: Icons.more_horiz_rounded, label: 'Autre', value: 'OTHER', danger: false),
      ],
    );

/// Pastille à initiale, décorative : le pseudo est toujours écrit à côté.
class AliasAvatar extends StatelessWidget {
  final String alias;
  final double size;
  const AliasAvatar(this.alias, {super.key, this.size = 44});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = alias.codeUnits.fold(0, (a, b) => a + b).isEven ? p.primary : p.accent;
    return ExcludeSemantics(
      child: Container(
        width: size, height: size, alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: Color.alphaBlend(color.withValues(alpha: 0.12), p.surface), border: Border.all(color: color, width: 1.5)),
        child: Text(alias.isEmpty ? '?' : alias.characters.first.toUpperCase(),
            textScaler: TextScaler.noScaling, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: size * 0.42)),
      ),
    );
  }
}

/// Compteur de non lus : chiffre et libellé lisible, jamais la couleur seule.
class UnreadBadge extends StatelessWidget {
  final int count;
  /// Faux : le compteur mélange messages, invitations et sorties.
  final bool messages;
  const UnreadBadge(this.count, {super.key, this.messages = true});
  @override
  Widget build(BuildContext context) {
    if (count == 0) return const SizedBox.shrink();
    final p = context.palette;
    return Semantics(
      label: messages ? '$count non lu${count > 1 ? 's' : ''}' : '$count à voir',
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: p.primary, borderRadius: BorderRadius.circular(99)),
        // Pas d'« alignment » sur le Container : il prendrait toute la largeur d'une ligne.
        child: Text(count > 99 ? '99+' : '$count', textAlign: TextAlign.center, style: TextStyle(color: p.onPrimary, fontWeight: FontWeight.w800, fontSize: 13)),
      ),
    );
  }
}

/// En-tête « Horizon » : dégradé iris → lagon, ou fond uni et contour net en contraste élevé.
class HorizonPanel extends StatelessWidget {
  final Widget Function(BuildContext context, Color ink) builder;
  const HorizonPanel({super.key, required this.builder});
  @override
  Widget build(BuildContext context) {
    final u = context.u;
    final ink = u.glass ? Colors.white : u.palette.onSurface;
    return Container(
      padding: const EdgeInsets.all(Space.l - 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.card + 4),
        gradient: u.glass ? u.signature : null,
        color: u.glass ? null : u.palette.surface,
        border: u.glass ? null : Border.all(color: u.palette.outline, width: 2),
      ),
      child: DefaultTextStyle.merge(style: TextStyle(color: ink), child: builder(context, ink)),
    );
  }
}

/// Bouton principal posé sur un [HorizonPanel].
class HorizonButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  const HorizonButton({super.key, required this.icon, required this.label, required this.onPressed});
  @override
  Widget build(BuildContext context) => FilledButton.icon(
        style: context.u.glass ? FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: const Color(0xFF2B2370), minimumSize: const Size(kMinTap, kPrimaryTap)) : null,
        onPressed: onPressed,
        icon: Icon(icon),
        label: Text(label),
      );
}

/// Action principale toujours au même endroit, en bas de l'écran (utilisation à une main).
class BottomAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  const BottomAction({super.key, required this.icon, required this.label, required this.onPressed});
  @override
  Widget build(BuildContext context) => Material(
        color: context.palette.surface,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.s),
            child: SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: onPressed, icon: Icon(icon), label: Text(label))),
          ),
        ),
      );
}

/// Grande tuile d'accès : icône, titre, explication, compteur éventuel.
class ActionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final int count;
  final bool messages;
  final VoidCallback? onTap;
  const ActionTile({super.key, required this.icon, required this.title, this.subtitle, this.count = 0, this.messages = true, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: GlassCard(
        padding: EdgeInsets.zero,
        child: ListTile(
          minTileHeight: 68,
          contentPadding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 6),
          leading: Icon(icon, color: p.primary, size: 28),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: subtitle == null ? null : Text(subtitle!, style: TextStyle(color: p.muted)),
          trailing: count > 0 ? UnreadBadge(count, messages: messages) : const Icon(Icons.chevron_right_rounded),
          onTap: onTap,
        ),
      ),
    );
  }
}

/// Repère de date très lisible pour une sortie. Le texte complet est écrit à côté.
class DateBlock extends StatelessWidget {
  final DateTime date;
  const DateBlock(this.date, {super.key});
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final d = date.toLocal();
    const months = ['JANV', 'FÉVR', 'MARS', 'AVR', 'MAI', 'JUIN', 'JUIL', 'AOÛT', 'SEPT', 'OCT', 'NOV', 'DÉC'];
    return ExcludeSemantics(
      child: Container(
        width: 56, padding: const EdgeInsets.symmetric(vertical: 8), alignment: Alignment.center,
        decoration: BoxDecoration(color: Color.alphaBlend(p.accent.withValues(alpha: 0.10), p.surface), borderRadius: BorderRadius.circular(16), border: context.u.glass ? null : Border.all(color: p.accent, width: 1.5)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('${d.day}', textScaler: TextScaler.noScaling, style: TextStyle(color: p.accent, fontSize: 24, fontWeight: FontWeight.w800, height: 1.1)),
          Text(months[d.month - 1], textScaler: TextScaler.noScaling, style: TextStyle(color: p.accent, fontSize: 12, fontWeight: FontWeight.w800)),
        ]),
      ),
    );
  }
}

/// Ligne d'interrupteur dans une carte.
class SettingSwitch extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  const SettingSwitch({super.key, required this.title, this.subtitle, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) => SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: 4),
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle!, style: TextStyle(color: context.palette.muted)),
        value: value,
        onChanged: onChanged,
      );
}

/// Message d'erreur annoncé par le lecteur d'écran.
class InlineError extends StatelessWidget {
  final String message;
  const InlineError(this.message, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s),
        child: Semantics(liveRegion: true, child: Text(message, style: TextStyle(color: context.palette.danger, fontWeight: FontWeight.w600))),
      );
}
