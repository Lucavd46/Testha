import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Filtre les appuis involontaires (tremblements, spasmes), au choix de la personne :
/// - [repeatDelay] : après un appui, le suivant est ignoré pendant ce délai ;
/// - [holdDelay] : un effleurement plus court que ce délai ne compte pas.
///
/// Il ne regarde que le doigt posé sur l'écran. TalkBack, un contacteur, Voice Access et le clavier passent
/// par les actions sémantiques ou le focus : ils ne sont jamais ralentis. Faire défiler reste libre.
class TouchFilter extends SingleChildRenderObjectWidget {
  final int repeatDelay, holdDelay;
  const TouchFilter({super.key, this.repeatDelay = 0, this.holdDelay = 0, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTouchFilter(repeatDelay, holdDelay);
  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) => (renderObject as _RenderTouchFilter)
    ..repeatDelay = repeatDelay
    ..holdDelay = holdDelay;
}

class _RenderTouchFilter extends RenderProxyBox {
  _RenderTouchFilter(this.repeatDelay, this.holdDelay);
  int repeatDelay, holdDelay;
  Timer? _quiet;
  final _downs = <int, PointerDownEvent>{};

  bool get _on => repeatDelay > 0 || holdDelay > 0;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    // Pendant le délai, l'écran ne reçoit pas l'appui ; l'arbre sémantique, lui, ne change pas.
    if (_quiet?.isActive ?? false) return size.contains(position);
    final hit = super.hitTest(result, position: position);
    if (_on && size.contains(position)) result.add(BoxHitTestEntry(this, position));
    return hit;
  }

  @override
  void handleEvent(PointerEvent event, covariant HitTestEntry entry) {
    if (event is PointerDownEvent && event.kind == PointerDeviceKind.touch) _downs[event.pointer] = event;
    if (event is PointerCancelEvent) _downs.remove(event.pointer);
    if (event is! PointerUpEvent) return;
    final down = _downs.remove(event.pointer);
    // Un geste de défilement n'est pas un appui.
    if (down == null || (event.position - down.position).distance > kTouchSlop) return;
    if ((event.timeStamp - down.timeStamp).inMilliseconds < holdDelay) {
      // Les boutons lisent cet événement juste après nous : ils voient d'abord un appui annulé.
      GestureBinding.instance.pointerRouter.route(PointerCancelEvent(viewId: event.viewId, timeStamp: event.timeStamp, pointer: event.pointer, kind: event.kind, device: event.device, position: event.position));
      return;
    }
    if (repeatDelay > 0) _quiet = Timer(Duration(milliseconds: repeatDelay), () {});
  }

  @override
  void detach() {
    _quiet?.cancel();
    _downs.clear();
    super.detach();
  }
}
