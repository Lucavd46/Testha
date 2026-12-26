import 'package:flutter/material.dart';
import '../theme.dart';

/// Repère de focus unique pour toute l'application : un anneau net autour de l'élément actif.
/// Il n'apparaît qu'avec un clavier, un contacteur ou une manette (jamais après un appui du doigt).
/// Les teintes de focus de Material sont trop pâles (moins de 3:1) sur les cartes, les lignes et les puces.
class FocusRing extends StatefulWidget {
  final Widget child;
  const FocusRing({super.key, required this.child});
  @override
  State<FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<FocusRing> {
  final _box = GlobalKey();
  final _rect = ValueNotifier<Rect?>(null);
  bool _following = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_follow);
    FocusManager.instance.addHighlightModeListener(_modeChanged);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_follow);
    FocusManager.instance.removeHighlightModeListener(_modeChanged);
    _rect.dispose();
    super.dispose();
  }

  void _modeChanged(FocusHighlightMode _) => _follow();

  /// Suit l'élément après chaque image dessinée (défilement, transition), sans en demander de nouvelles.
  void _follow() {
    if (_following || !mounted) return;
    _following = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _following = false;
      if (!mounted) return;
      _rect.value = _measure();
      if (_rect.value != null) _follow();
    });
  }

  Rect? _measure() {
    final node = FocusManager.instance.primaryFocus;
    if (FocusManager.instance.highlightMode != FocusHighlightMode.traditional || node == null || node is FocusScopeNode) return null;
    final c = node.context;
    // Un champ de texte dessine déjà son propre contour de 3 px.
    if (c == null || !c.mounted || c.findAncestorWidgetOfExactType<EditableText>() != null || c.widget is EditableText) return null;
    final target = c.findRenderObject(), box = _box.currentContext?.findRenderObject();
    if (target is! RenderBox || box is! RenderBox || !target.attached || !target.hasSize) return null;
    final r = MatrixUtils.transformRect(target.getTransformTo(box), Offset.zero & target.size);
    return r.isFinite && r.overlaps(Offset.zero & box.size) ? r : null;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Stack(key: _box, fit: StackFit.passthrough, children: [
      widget.child,
      Positioned.fill(
        child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(key: const Key('focus-ring'), painter: FocusRingPainter(_rect, p.focus, p.surface)))),
      ),
    ]);
  }
}

@visibleForTesting
class FocusRingPainter extends CustomPainter {
  final ValueNotifier<Rect?> rect;
  final Color color, halo;
  FocusRingPainter(this.rect, this.color, this.halo) : super(repaint: rect);

  @override
  void paint(Canvas canvas, Size size) {
    final r = rect.value;
    if (r == null) return;
    // L'anneau reste entier à l'écran, même autour d'une ligne pleine largeur.
    final shape = RRect.fromRectAndRadius(r.inflate(3).intersect((Offset.zero & size).deflate(2)), const Radius.circular(14));
    // Liseré clair (ou sombre) puis couleur : visible aussi sur un bouton iris ou sur le dégradé.
    canvas.drawRRect(shape, Paint()..style = PaintingStyle.stroke..strokeWidth = 6..color = halo);
    canvas.drawRRect(shape, Paint()..style = PaintingStyle.stroke..strokeWidth = 3..color = color);
  }

  @override
  bool shouldRepaint(FocusRingPainter old) => old.color != color || old.halo != halo || old.rect != rect;
}
