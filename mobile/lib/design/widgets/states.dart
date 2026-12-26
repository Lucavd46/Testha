import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/auth_controller.dart';
import '../theme.dart';
import '../tokens.dart';

/// Forme d'attente : ce qui va arriver, à la bonne place. [line] convient à un petit bloc dans une page.
enum SkeletonKind { list, detail, line }

/// Gestion uniforme des états chargement / erreur / contenu.
class AsyncView<T> extends StatelessWidget {
  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback onRetry;
  final String loadingLabel;
  final SkeletonKind skeleton;
  const AsyncView({super.key, required this.value, required this.builder, required this.onRetry, this.loadingLabel = 'Chargement', this.skeleton = SkeletonKind.list});

  @override
  Widget build(BuildContext context) {
    return value.when(
      skipLoadingOnRefresh: true,
      data: builder,
      loading: () => Skeleton(kind: skeleton, label: loadingLabel),
      error: (e, _) => ErrorPanel.from(e, onRetry: onRetry),
    );
  }
}

/// Squelette de chargement : des formes calmes, annoncées une seule fois au lecteur d'écran.
/// Tout est peint en une passe (ni flou, ni ShaderMask : l'émulateur de la CI ne les supporte pas).
/// Immobile quand la personne réduit les animations.
class Skeleton extends StatefulWidget {
  final SkeletonKind kind;
  final String label;
  const Skeleton({super.key, this.kind = SkeletonKind.list, this.label = 'Chargement'});
  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.u.reduceMotion) {
      _pulse
        ..stop()
        ..value = 0.5;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final u = context.u;
    return Semantics(
      container: true,
      liveRegion: true,
      label: widget.label,
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: widget.kind == SkeletonKind.line ? 0 : Space.m, vertical: Space.s),
          child: RepaintBoundary(
            child: CustomPaint(
              size: Size(double.infinity, switch (widget.kind) { SkeletonKind.list => 3 * _card + 2 * Space.s, SkeletonKind.detail => 380, SkeletonKind.line => 52 }),
              painter: _SkeletonPainter(_pulse, widget.kind, u.palette, u.glass),
            ),
          ),
        ),
      ),
    );
  }

  static const _card = 104.0;
}

class _SkeletonPainter extends CustomPainter {
  final Animation<double> t;
  final SkeletonKind kind;
  final Palette p;
  final bool soft;
  _SkeletonPainter(this.t, this.kind, this.p, this.soft) : super(repaint: t);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final bar = Paint()..color = Color.alphaBlend(p.outline.withValues(alpha: 0.16 + 0.14 * t.value), p.surface);
    void rr(double x, double y, double w, double h, [double r = 8]) => canvas.drawRRect(RRect.fromLTRBR(x, y, x + w, y + h, Radius.circular(r)), bar);
    void card(double y, double h) {
      final shape = RRect.fromLTRBR(0, y, size.width, y + h, const Radius.circular(Radii.card)).deflate(soft ? 0 : 1);
      canvas.drawRRect(shape, Paint()..color = p.surface);
      if (!soft) canvas.drawRRect(shape, Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = p.outline);
    }

    final w = size.width;
    switch (kind) {
      case SkeletonKind.line:
        rr(0, 6, w * 0.7, 14);
        rr(0, 32, w * 0.45, 12);
      case SkeletonKind.list:
        for (final (i, k) in const [0.62, 0.48, 0.56].indexed) {
          final y = i * (_SkeletonState._card + Space.s);
          card(y, _SkeletonState._card);
          rr(16, y + 16, 52, 52, 16);
          rr(84, y + 20, (w - 100) * k, 16);
          rr(84, y + 46, (w - 100) * k * 0.7, 12);
          rr(84, y + 70, (w - 100) * 0.36, 16);
        }
      case SkeletonKind.detail:
        rr(0, 4, w * 0.72, 26);
        rr(0, 42, w * 0.46, 14);
        card(74, 132);
        rr(16, 94, w * 0.5, 16);
        rr(16, 124, w * 0.78, 12);
        rr(16, 146, w * 0.66, 12);
        rr(16, 168, w * 0.4, 12);
        card(222, 150);
        rr(16, 242, w * 0.4, 16);
        rr(16, 272, w * 0.74, 12);
        rr(16, 294, w * 0.6, 12);
    }
  }

  @override
  bool shouldRepaint(_SkeletonPainter old) => old.kind != kind || old.p != p || old.soft != soft;
}

/// Petite scène « Horizon » : un soleil, le sujet au centre, et un chemin en pente douce (jamais de marche).
/// Le chemin est interrompu quand quelque chose a échoué. Purement décorative : exclue de la lecture.
class HorizonScene extends StatelessWidget {
  final IconData icon;
  final bool broken;
  const HorizonScene({super.key, required this.icon, this.broken = false});
  @override
  Widget build(BuildContext context) {
    final u = context.u;
    return ExcludeSemantics(
      child: SizedBox(
        width: 176,
        height: 112,
        child: CustomPaint(
          painter: _HorizonPainter(u.palette, soft: u.glass, broken: broken),
          child: Align(alignment: const Alignment(0, -0.24), child: Icon(icon, size: 40, color: broken ? u.palette.declared : u.palette.primary)),
        ),
      ),
    );
  }
}

class _HorizonPainter extends CustomPainter {
  final Palette p;
  final bool soft, broken;
  const _HorizonPainter(this.p, {required this.soft, required this.broken});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, 46);
    final tone = broken ? p.declared : p.primary;
    if (soft) {
      canvas.drawCircle(c, 44, Paint()..color = tone.withValues(alpha: 0.12));
    } else {
      canvas.drawCircle(c, 43, Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = p.outline);
    }
    final line = Paint()..style = PaintingStyle.stroke..strokeWidth = 5..strokeCap = StrokeCap.round..color = p.accent;
    final path = Path()
      ..moveTo(8, 106)
      ..cubicTo(56, 106, 74, 90, 116, 86)
      ..lineTo(168, 86);
    if (!broken) {
      canvas.drawPath(path, line);
    } else {
      final m = path.computeMetrics().first;
      canvas.drawPath(m.extractPath(0, m.length * 0.42), line);
      canvas.drawPath(m.extractPath(m.length * 0.62, m.length), line);
    }
    // Un repère au départ : quelqu'un est attendu sur ce chemin.
    canvas.drawCircle(const Offset(12, 92), 6, Paint()..color = p.accent);
  }

  @override
  bool shouldRepaint(_HorizonPainter old) => old.p != p || old.soft != soft || old.broken != broken;
}

/// Écran ou bloc vide : ce qui manque, puis quoi faire.
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;
  const EmptyState({super.key, required this.icon, required this.title, this.body, this.action});
  @override
  Widget build(BuildContext context) => _Scene(scene: HorizonScene(icon: icon), title: title, body: body, actions: [?action]);
}

class _Scene extends StatelessWidget {
  final Widget scene;
  final String title;
  final String? body;
  final List<Widget> actions;
  final bool live;
  const _Scene({required this.scene, required this.title, required this.body, required this.actions, this.live = false});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.l),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            scene,
            const SizedBox(height: Space.m),
            Semantics(
              liveRegion: live,
              container: live,
              child: Column(children: [
                Text(title, style: t.titleLarge, textAlign: TextAlign.center),
                if (body != null) ...[const SizedBox(height: Space.xs), Text(body!, textAlign: TextAlign.center, style: t.bodyLarge?.copyWith(color: context.palette.muted))],
              ]),
            ),
            for (final (i, a) in actions.indexed) ...[SizedBox(height: i == 0 ? Space.m : Space.s), a],
          ]),
        ),
      ),
    );
    // Posé directement dans une page : centré s'il tient, défilant sinon (texte à 200 % sur petit écran).
    return LayoutBuilder(
      builder: (_, c) => c.hasBoundedHeight
          ? SingleChildScrollView(child: ConstrainedBox(constraints: BoxConstraints(minHeight: c.maxHeight), child: content))
          : content,
    );
  }
}

/// Nature d'un échec : elle décide du titre et de la bonne action.
enum ErrorKind { offline, slow, session, missing, server, other }

ErrorKind errorKindOf(ApiException e) => switch (e) {
      _ when e.code == 'offline' => ErrorKind.offline,
      _ when e.code == 'timeout' => ErrorKind.slow,
      _ when e.status == 401 => ErrorKind.session,
      _ when e.status == 404 => ErrorKind.missing,
      _ when e.code == 'unavailable' || (e.status ?? 0) >= 500 => ErrorKind.server,
      _ => ErrorKind.other,
    };

/// Échec d'un chargement. Hors ligne, session expirée et panne du serveur ne demandent pas la même chose :
/// le titre dit ce qui se passe, le premier bouton est celui qui a une chance de marcher.
class ErrorPanel extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  final ErrorKind kind;
  const ErrorPanel({super.key, required this.message, required this.onRetry, this.kind = ErrorKind.other});

  factory ErrorPanel.from(Object error, {Key? key, required VoidCallback onRetry}) {
    final e = ApiException.from(error);
    return ErrorPanel(key: key, message: e.message, onRetry: onRetry, kind: errorKindOf(e));
  }

  @override
  Widget build(BuildContext context) {
    final (IconData icon, String title) = switch (kind) {
      ErrorKind.offline => (Icons.wifi_off_rounded, 'Pas de connexion'),
      ErrorKind.slow => (Icons.hourglass_bottom_rounded, 'C’est plus long que prévu'),
      ErrorKind.session => (Icons.lock_clock_rounded, 'Votre session a expiré'),
      ErrorKind.missing => (Icons.search_off_rounded, 'Introuvable'),
      ErrorKind.server => (Icons.cloud_off_rounded, 'Le service ne répond pas'),
      ErrorKind.other => (Icons.error_outline_rounded, 'Chargement impossible'),
    };
    final retry = FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: const Text('Réessayer'));
    final quietRetry = TextButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: const Text('Réessayer'));
    final canLeave = Navigator.of(context).canPop();
    return Center(
      child: SingleChildScrollView(
        child: _Scene(
          live: true,
          scene: HorizonScene(icon: icon, broken: true),
          title: title,
          body: message,
          actions: switch (kind) {
            ErrorKind.session => [
                FilledButton.icon(
                  onPressed: () => ProviderScope.containerOf(context, listen: false).read(authProvider.notifier).logout(),
                  icon: const Icon(Icons.login_rounded),
                  label: const Text('Se reconnecter'),
                ),
                quietRetry,
              ],
            ErrorKind.missing when canLeave => [
                FilledButton.icon(onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_back_rounded), label: const Text('Revenir')),
                quietRetry,
              ],
            _ => [retry],
          },
        ),
      ),
    );
  }
}
